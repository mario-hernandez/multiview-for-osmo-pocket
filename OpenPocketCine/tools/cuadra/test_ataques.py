"""Cases meant to break it: repeated names, mute mics, songs, broken lists. Run: python3 -B -m unittest -v test_ataques"""

import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from fractions import Fraction
from pathlib import Path
from unittest import mock

import cuadra
import numpy as np
import volcar
from camaras import Camaras
from fcpxml import DTD, escribir, validar
from inventario import Grabacion, Trozo, codigo_a_fotogramas, fecha_del_nombre, inventariar, leer_trozo, programa, unir
from scipy.signal import fftconvolve
from sincronia import Sonido, grueso, medir
from sinteticos import HZ, EnMemoria, clip, oir, voz
from test_cuadra import T0, ConCarpeta, codigo, ejecutar, en, segundos
from tomas import Colocada, Cuadre, Nodo, Toma, huecos_que_importan, repartir_en_fotogramas

TMP = os.environ.get("CUADRA_TMP")


class Copia(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=TMP)
        self.addCleanup(tmp.cleanup)
        self.d = Path(tmp.name).resolve()
        self.dicho = []
        libre = mock.patch.object(volcar, "libre", lambda ruta: 1e12)
        libre.start()
        self.addCleanup(libre.stop)

    def poner(self, ruta: str, dato: bytes, fecha: float = 1.79e9) -> Path:
        p = self.d / ruta
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(dato)
        os.utime(p, (fecha, fecha))
        return p

    def volcar(self, origen: str, destino: str = "rodaje", letras: str | None = None) -> bool:
        return volcar.volcar(self.d / origen, self.d / destino, Camaras(self.d / "camaras.json"), letras, self.dicho.append)

    def test_dos_microfonos_con_el_mismo_nombre_tamano_y_hora(self):
        """It said that the second one was already copied, and it was not."""
        for x in "ab":
            self.poner(f"micro-{x}/TX01/DJI_01_20261223_184012.WAV", b"RIFF" + x.encode() * 90000)
        for x in "abab":
            self.assertTrue(self.volcar(f"micro-{x}"))
        copias = {p.read_bytes()[4:5] for p in (self.d / "rodaje").rglob("*.WAV")}
        self.assertEqual(copias, {b"a", b"b"})
        self.assertEqual(len(list((self.d / "rodaje").rglob("*.WAV"))), 2)

    def test_repetir_la_letra_de_la_camara_anterior(self):
        for s in "AB":
            clip(self.d / f"tarjeta-{s}" / "DCIM" / "DJI_001" / "DJI_0001.MP4", None, 5, serie=f"SERIE-{s}")
        self.assertTrue(self.volcar("tarjeta-A", letras="A"))
        with self.assertRaisesRegex(volcar.Parada, "otra cámara"):
            self.volcar("tarjeta-B", letras="A")
        self.assertEqual(len(list((self.d / "rodaje").rglob("*.MP4"))), 1)
        self.assertTrue(self.volcar("tarjeta-B", letras="B"))
        self.assertTrue(self.volcar("tarjeta-A"))  # and the letter of the first one is still its own
        self.assertEqual(sorted(p.name for p in (self.d / "rodaje").glob("Cam-*")), ["Cam-A", "Cam-B"])

    def test_solo_fotos_con_letra_y_algo_fuera_de_dcim(self):
        self.poner("t/DCIM/DJI_001/DJI_0001.JPG", b"foto")
        self.poner("t/AUDIO/nota.WAV", b"voz")
        self.assertTrue(self.volcar("t", letras="A"))
        self.assertTrue((self.d / "rodaje" / "Cam-A" / "DJI_001" / "DJI_0001.JPG").exists())
        self.assertIn("fuera de la carpeta DCIM", self.dicho[-1])
        self.assertIn("AUDIO/nota.WAV", self.dicho[-1])

    def test_ningun_camino_escribe_en_la_tarjeta(self):
        foto = self.poner("t/DCIM/DJI_001/DJI_0001.JPG", b"foto")
        antes = sorted((self.d / "t").rglob("*"))
        (self.d / "rodaje").mkdir()
        os.symlink(self.d / "t" / "DCIM", self.d / "rodaje" / "Sin-identificar")
        for destino in ("rodaje", "t/copia", "t"):
            with self.subTest(destino), self.assertRaises(volcar.Parada):
                self.volcar("t", destino)
        with mock.patch.object(os.path, "ismount", lambda p: Path(p) == self.d / "t"), self.assertRaises(volcar.Parada):
            self.volcar("t/DCIM", "t/otro sitio")  # on the card, though not inside what is copied
        with self.assertRaises(volcar.Parada):
            self.volcar("t/DCIM", ".")  # the source inside the destination
        parcial = self.d / "limpio" / "Sin-identificar" / "DJI_001" / "DJI_0001.JPG.parcial"
        parcial.parent.mkdir(parents=True)
        os.symlink(foto, parcial)
        self.assertFalse(self.volcar("t", "limpio"))
        self.assertEqual((sorted((self.d / "t").rglob("*")), foto.read_bytes()), (antes, b"foto"))

    def test_lista_rota_y_huellas_de_otro_programa(self):
        self.poner("t/DCIM/DJI_001/DJI_0001.JPG", b"foto")
        self.poner("rodaje/HUELLAS.sha256", b"aaaa  mio.mov\n")
        self.assertTrue(self.volcar("t"))
        (self.d / "rodaje" / "volcado.json").write_text('{"formato')
        with mock.patch.object(volcar, "copiar") as copiar:
            self.assertTrue(self.volcar("t"))
        copiar.assert_not_called()  # it compares again and sees that it was all there
        self.assertEqual((self.d / "rodaje" / "volcado-ilegible.json").read_text(), '{"formato')
        lineas = (self.d / "rodaje" / "HUELLAS.sha256").read_text().splitlines()
        self.assertEqual((lineas[0], len(lineas)), ("aaaa  mio.mov", 2))

    def test_dos_camaras_a_la_vez_al_mismo_rodaje(self):
        for x in "12":
            self.poner(f"t{x}/DCIM/DJI_001/{x}.JPG", x.encode() * 50)
        copiar = volcar.copiar

        def cruzada(origen, destino, avance=None):
            if origen.name == "1.JPG":  # the second camera starts and ends while the first one is copying
                self.assertTrue(self.volcar("t2"))
            return copiar(origen, destino)
        with mock.patch.object(volcar, "copiar", cruzada):
            self.assertTrue(self.volcar("t1"))
        r = subprocess.run(["shasum", "-a", "256", "-c", "HUELLAS.sha256"], cwd=self.d / "rodaje", capture_output=True,
                           text=True, check=False)
        self.assertEqual((r.returncode, r.stdout.count("OK")), (0, 2))

    def test_dos_ventanas_comparten_la_memoria_de_letras(self):
        fichero = self.d / "c" / "camaras.json"
        una, otra = Camaras(fichero), Camaras(fichero)  # both start when there is nothing yet
        una.estrenar()
        otra.estrenar()
        una, otra = Camaras(fichero), Camaras(fichero)
        una.apuntar("k1", letra="A")
        otra.apuntar("k2", letra="B")
        una.guardar()
        otra.guardar()
        self.assertEqual((Camaras(fichero).letra("k1"), Camaras(fichero).letra("k2")), ("A", "B"))
        self.assertEqual(len(list(fichero.parent.iterdir())), 1)
        orden = ("import sys; from pathlib import Path; from camaras import Camaras; m = Camaras(Path(sys.argv[1]));\n"
                 "for i in range(40): m.apuntar(sys.argv[2] + str(i), letra=sys.argv[2]); m.guardar()")
        hijos = [subprocess.Popen([sys.executable, "-B", "-c", orden, str(fichero), x], cwd=Path(volcar.__file__).parent)
                 for x in "XYZ"]  # three real windows writing at once: one letter used to get lost
        self.assertEqual([h.wait() for h in hijos], [0, 0, 0])
        self.assertEqual(len(Camaras(fichero).datos["camaras"]), 2 + 120)
        fichero.write_text("{")
        with self.assertRaisesRegex(SystemExit, "estropeado"):
            Camaras(fichero)
        self.assertEqual(fichero.read_text(), "{")


class Tarjetas(ConCarpeta):
    """Same file name, time code and date in the three cameras; the wireless mic of C was off."""

    def test_mismo_codigo_en_las_tres_y_un_micro_apagado(self):
        c, m = self.d / "iguales", voz(40, 61)
        fuera = {"serie": "A", "codigo": "10:00:00:00", "creado": en(0)}
        a = clip(c / "Cam-A" / "DJI_0001.MP4", oir(m, 1.0, 28), 700, **fuera)
        clip(c / "Cam-B" / "DJI_0001.MP4", oir(m, 2.5, 26, ruido=0.2, semilla=2), 650, **fuera | {"serie": "B"})
        sala = clip(self.d / "sala.MP4", oir(m, 4.2, 24, eco=1.2, semilla=3), 600)
        (c / "Cam-C").mkdir()
        subprocess.run([programa("ffmpeg"), "-v", "error", "-nostdin", "-i", str(sala), "-f", "lavfi", "-t", "24", "-i",
                        "anoisesrc=r=48000:a=0.0005", "-map", "0:v", "-map", "1:a", "-map", "0:a", "-c:v", "copy", "-c:a", "aac",
                        "-movflags", "use_metadata_tags", "-timecode", "10:00:00:00", "-metadata",
                        "com.dji.camera.CameraSerialNumber=C", str(c / "Cam-C" / "DJI_0001.MP4")], check=True)
        (c / "Cam-A" / "DJI_0001.LRF").write_bytes(a.read_bytes())
        (c / "Cam-A" / "DJI_0001.WAV").write_bytes(b"RIFF")
        (c / "Cam-A" / "DJI_0002.JPG").write_bytes(b"x")
        (c / "Cam-B" / "DJI_0002.MP4.parcial").write_bytes(b"a medias")
        (c / "otra copia").mkdir()
        shutil.copy2(a, c / "otra copia" / "DJI_0001.MP4")
        r, texto = ejecutar("cuadrar", c, "--salida", self.d / "s1", "--letras", "A,B,C")
        self.assertEqual(r, 0, texto)
        j = json.loads((self.d / "s1" / "desfases.json").read_text())
        f = {x["letra"]: x for x in j["tomas"][0]["ficheros"]}
        self.assertEqual((len(j["tomas"]), len(j["tomas"][0]["ficheros"]), j["sin_colocar"]), (1, 3, []))
        self.assertAlmostEqual(f["B"]["inicio_s"], 1.5, delta=0.004)
        self.assertAlmostEqual(f["C"]["inicio_s"], 3.2, delta=0.004)
        self.assertEqual((f["C"]["estado"], j["tomas"][0]["sonido"]), ("SEGURO", "A"))
        self.assertIn("¿micrófono apagado?", texto)
        self.assertIn("es una copia a medias", texto)
        self.assertIn("es el mismo vídeo que", (self.d / "s1" / "INFORME.txt").read_text())

    def test_el_sonido_que_empieza_tarde_no_mueve_la_imagen(self):
        m = voz(30, 62)
        v, a = clip(self.d / "v.MP4", None, 500), clip(self.d / "a.MP4", oir(m, 2.6, 19.4), 485)
        ruta = self.d / "tarde.MP4"
        subprocess.run([programa("ffmpeg"), "-v", "error", "-nostdin", "-i", str(v), "-itsoffset", "0.6", "-i", str(a), "-map", "0:v",
                        "-map", "1:a", "-c", "copy", str(ruta)], check=True)
        y = Sonido(Grabacion([leer_trozo(ruta, str)[0]], [0.0]))
        x = EnMemoria(oir(m, 0, 29))
        d, _ = grueso(x, y)[0]
        medida = medir(x, y, d)
        self.assertTrue(medida.seguro, medida.motivo)
        self.assertAlmostEqual(medida.desfase, 2.0, delta=0.004)

    def test_un_parte_que_no_es_de_este_rodaje(self):
        c, m = self.d / "ajeno", voz(34, 63)
        clip(c / "a.MP4", oir(m, 0, 30), 750, serie="PA", codigo=codigo(36000), creado=en(0))
        clip(c / "b.MP4", oir(m, 2, 28, ruido=0.1, semilla=1), 700, serie="PB", codigo=codigo(40002), creado=en(2))

        def parte(nombre, dia, *camaras):
            def iso(s):
                return (T0 + cuadra.datetime.timedelta(days=dia, seconds=s)).isoformat()
            (c / nombre).write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
                {"numero": 7, "inicio": iso(0), "fin": iso(60), "marcas": [{"hora": iso(9), "nota": "ajena"}], "camaras": [
                    {"letra": x, "nombre": x, "tramos": [{"inicio": iso(i), "fin": iso(i + n)}]} for x, i, n in camaras]}]}))
        casos = (("another day", -20, (("A", 0, 30), ("B", 2, 28)), "parece de otro rodaje y no lo uso"),
                 ("another talk", 0, (("A", 900, 1800), ("B", 901, 1799)), "no encaja con ninguno"),
                 ("almost as long", 0, (("A", 0, 31), ("B", 9, 30)), "no cuadra con lo que se oye"),
                 ("the right one", 0, (("A", 0.4, 30), ("B", 2.1, 28)), "Nada: todo ha cuadrado"))
        for i, (nombre, dia, camaras, dice) in enumerate(casos):
            with self.subTest(nombre):
                parte("parte.json", dia, *camaras)
                r, texto = ejecutar("cuadrar", c, "--salida", self.d / f"p{i}", "--letras", "A,B")
                self.assertEqual(r, 0, texto)
                self.assertIn(dice, texto)
                toma, = json.loads((self.d / f"p{i}" / "desfases.json").read_text())["tomas"]
                self.assertEqual(any("ajena" in x["texto"] for x in toma["marcadores"]), nombre == "the right one")
                self.assertAlmostEqual(toma["ficheros"][1]["inicio_s"], 2.0, delta=0.004)
        parte("parte-2.json", 0, ("A", 0, 30))
        self.assertIn("Hay 2 partes", ejecutar("cuadrar", c, "--salida", self.d / "p9", "--letras", "A,B")[1])


def cuadre(*tomas) -> tuple[list[Toma], list]:
    """Each one: (letter, world, second in it, length, camera clock)."""
    nodos = []
    for i, (letra, mundo, desde, dura, reloj) in enumerate(tomas):
        son = EnMemoria(oir(mundo, desde, dura, ruido=0.1, semilla=i))
        son.grab.trozos[0].nombre, son.grab.reloj = f"{letra}{i}", reloj
        nodos.append(Nodo(letra, letra, son.grab, son))
    c = Cuadre(nodos)
    c.escuchar()
    return c.tomas()


class Repetidos(unittest.TestCase):
    """A sound that fits in two places proves nothing. All these came out as SEGURO, several seconds away."""

    def dudas(self, *tomas) -> dict[str, str]:
        return {c.nodo.g.nombre: c.duda for t in cuadre(*tomas)[0] for c in t.colocadas if c.estado == "DUDOSO"}

    def test_musica_en_bucle(self):
        for largo in (2.0, 8.0):
            bucle = np.tile(voz(largo, 78), int(130 / largo))
            with self.subTest(largo):
                self.assertIn("su sonido se repite", self.dudas(("A", bucle, 0, 100, 0), ("B", bucle, 20, 70, 20))["B1"])

    def test_la_misma_cancion_en_dos_tomas_y_una_sola_vez_en_la_otra_camara(self):
        m = voz(40, 21)
        tomas, _ = cuadre(("A", m, 1, 30, 100), ("A", m, 2, 30, 700), ("B", m, 3, 30, 5699))
        self.assertTrue(all(len({c.nodo.letra for c in t.colocadas}) == len(t.colocadas) for t in tomas))  # A0 and A1 apart
        self.assertIn("encaja igual de bien con A", self.dudas(("A", m, 1, 30, 100), ("A", m, 2, 30, 700), ("B", m, 3, 30, 5699))["B2"])

    def test_un_pitido_comun_no_une_dos_voces_distintas(self):
        t = np.arange(HZ // 5) / HZ
        for i, cada in enumerate((3, 4, 5, 7)):
            pito = np.zeros(40 * HZ)
            for s in range(0, 40, cada):
                pito[s * HZ:s * HZ + HZ // 5] = np.sin(2 * np.pi * 1000 * t) * 0.3
            a, b = (np.clip(voz(40, 2000 + 2 * i + j) * 0.5 + pito, -1, 1) for j in (0, 1))
            with self.subTest(cada):
                tomas, _ = cuadre(("A", a, 0, 30, 0), ("B", b, 1.3, 30, 0))
                for c in (c for t in tomas for c in t.colocadas[1:]):
                    self.assertTrue(c.estado == "DUDOSO" or abs(c.desfase - 1.3) < 0.02, c.desfase)

    def test_una_charla_con_pitido_si_se_da_por_buena(self):
        mundo, t = voz(90, 9), np.arange(HZ // 5) / HZ
        for s in range(0, 90, 5):
            mundo[s * HZ:s * HZ + HZ // 5] += np.sin(2 * np.pi * 1000 * t) * 0.3
        tomas, sueltas = cuadre(("A", mundo * 0.7, 0, 85, 0), ("B", mundo * 0.7, 6, 70, 9), ("C", mundo * 0.7, 2, 80, 1))
        self.assertEqual((len(tomas), sueltas, [c.estado for c in tomas[0].colocadas]), (1, [], ["SEGURO"] * 3))


class Sala(unittest.TestCase):
    def test_micro_de_solapa_contra_sonido_de_sala(self):
        mundo = voz(70, 41)
        k = HZ
        cola = np.random.default_rng(5).standard_normal(k) * np.exp(-6.9 * np.arange(k) / k)
        cola[: int(0.02 * HZ)] = 0
        cola /= np.linalg.norm(cola)
        solapa = EnMemoria(oir(mundo, 0, 65, ruido=0.01))
        for directo in (0.7, 0.2, 0.0):  # the last one hears only the echo: there is no telling to the frame
            cola[0] = directo
            y = EnMemoria(oir(fftconvolve(mundo, cola)[: len(mundo)], 3.0, 60, ruido=0.2, semilla=3))
            m = medir(solapa, y, grueso(solapa, y)[0][0])
            with self.subTest(directo):
                self.assertEqual(m.seguro, directo > 0, m.motivo)
                if m.seguro:
                    self.assertAlmostEqual(m.desfase, 3.0, delta=0.003)

    def test_un_silencio_largo_ni_suma_ni_resta(self):
        def con_silencio(hasta):
            x = voz(130, 41)
            x[20 * HZ:hasta * HZ] = 0
            return x + 0.0007 * np.random.default_rng(1).standard_normal(len(x))
        x = EnMemoria(con_silencio(95)[: 125 * HZ])
        y = EnMemoria(con_silencio(95)[3 * HZ: 118 * HZ] + 0.0007 * np.random.default_rng(2).standard_normal(115 * HZ))
        m = medir(x, y, 3.0)
        self.assertTrue(m.seguro, m.motivo)
        self.assertLess(len(m.puntos), 5)
        hablan = EnMemoria(voz(130, 41)[: 125 * HZ])  # but if one camera hears a voice and the other nothing, it counts against
        self.assertGreater(len(medir(hablan, y, 3.0).puntos), len(m.puntos))


class Cuentas(unittest.TestCase):
    RITMOS = [Fraction(n) for n in (24, 25, 30, 50, 60, 100)] + [Fraction(n * 1000, 1001) for n in (24, 30, 60, 120)]

    def trozo(self, nombre="a.MP4", inicio=0.0, n=500, creado=None, fps=Fraction(25), **k):
        return Trozo(Path("/x") / nombre, nombre, k.pop("bytes", 0), "k", fps=fps, fotogramas=n, ancho=320, alto=180, codigo="x",
                     codigo_f=round(inicio * fps), codigo_fps=fps, creado=creado, **k)

    def toma(self, *camaras) -> Toma:
        """Each one: (letter, pieces, starts, shift, drift)."""
        cols = [Colocada(Nodo(x, x, g := Grabacion(ts, ini), Sonido(g)), d, deriva, estado="SEGURO")
                for x, ts, ini, d, deriva in camaras]
        toma = Toma(cols[0].nodo, cols, 1)
        repartir_en_fotogramas(toma)
        return toma

    def revisar(self, xml: bytes) -> None:
        """Every time is a whole number of frames, nothing overlaps, and no clip asks for what its file does not have."""
        raiz = ET.fromstring(xml)
        paso = {f.get("id"): segundos(f.get("frameDuration")) for f in raiz.iter("format")}
        ficheros = {a.get("id"): a for a in raiz.iter("asset")}
        for a in ficheros.values():
            for x in ("start", "duration"):
                self.assertEqual((segundos(a.get(x)) / paso[a.get("format")]).denominator, 1, a.attrib)
        for m in raiz.iter("multicam"):
            for angulo in m:
                sitio = Fraction(0)
                for x in angulo:
                    dura = segundos(x.get("duration"))
                    self.assertEqual(segundos(x.get("offset")), sitio)
                    self.assertGreater(dura, 0)
                    self.assertEqual((dura / paso[m.get("format")]).denominator, 1)
                    sitio += dura
                    if x.tag == "asset-clip":
                        a = ficheros[x.get("ref")]
                        dentro = segundos(x.get("start")) - segundos(a.get("start"))
                        self.assertGreaterEqual(dentro, 0)
                        self.assertEqual((dentro / paso[a.get("format")]).denominator, 1, "cuts in the middle of a frame")
                        self.assertLessEqual(dentro + dura, segundos(a.get("duration")))

    def test_proyectos_al_azar(self):
        """Mixed rates, drift, overlaps, one-frame clips, drop frame: 50 of 400 had a cut in the middle of a frame."""
        azar = random.Random(7)
        for vuelta in range(120):
            camaras = []
            for letra in "ABC"[: azar.randint(1, 3)]:
                desde, ritmo = azar.uniform(-30, 30), azar.choice(self.RITMOS)
                for toma in range(azar.randint(1, 3)):
                    trozos, inicios, sitio = [], [], 0.0
                    for i in range(azar.randint(1, 3)):
                        fps = ritmo if azar.random() < 0.9 else azar.choice(self.RITMOS)
                        t = self.trozo(f"{letra}{toma}{i} ñ&<.MP4", azar.randint(0, 86399), fps=fps, pistas_audio=azar.randint(0, 2),
                                       canales=2, hz=48000, drop=fps.denominator == 1001 and round(fps) % 30 == 0,
                                       n=azar.choice([1, 2, azar.randint(3, 40), azar.randint(100, 9000)]))
                        trozos.append(t)
                        inicios.append(sitio)
                        sitio += float(t.dur) + azar.choice([0, 0, azar.randint(-3, 5) / float(fps)])
                    camaras.append((letra, trozos, inicios, desde, azar.choice([0, azar.uniform(-5e-4, 5e-4)])))
                    desde += sitio + azar.choice([0, -1.7, azar.uniform(-0.1, 0.1), 40])
            with self.subTest(vuelta):
                xml = escribir([self.toma(*camaras)], [], "azar")
                self.revisar(xml)
                if vuelta % 20 == 0 and DTD.exists():
                    self.assertEqual(validar(xml), (True, ""))

    def test_la_primera_camara_cae_en_su_sitio_aunque_derive(self):
        """The start was worked out before the drift, so the first clip was pushed up to a frame and a half."""
        for deriva in (-40e-6, 40e-6):
            t = self.toma(("A", [self.trozo(n=90000)], [0.0], 0.0, 0.0), ("B", [self.trozo("b", n=90000)], [0.0], -0.5, deriva))
            for c in t.colocadas:
                self.assertLessEqual(abs(c.piezas[0].pos * 25 - c.piezas[0].fotograma), 0.5)

    def test_avisa_hasta_de_un_fotograma_negro_entre_trozos(self):
        largo = [self.trozo(str(i), n=32000) for i in range(4)]
        t = self.toma(("A", [self.trozo("r", n=128250)], [0.0], 0.0, 0.0), ("B", largo, [0.0, 1280.0, 2560.0, 3840.0], 0.5, 40e-6))
        medios = [(a, b) for a, b in huecos_que_importan(t, "B") if b < 128000]
        self.assertTrue(medios)
        t.colocadas[0].nodo.hora = None
        cuadra.poner_marcas(t, None)
        self.assertIn("B · sin imagen durante 1 fotograma", [x for _, x, _ in t.marcas])

    def test_un_video_tapado_por_otro_de_su_camara(self):
        t = self.toma(("A", [self.trozo("uno", n=500)], [0.0], 0.0, 0.0), ("A", [self.trozo("dos", n=50)], [0.0], 5.0, 0.0))
        dos = t.colocadas[1].piezas[0]
        self.assertEqual((t.fotogramas, dos.largo, dos.estado), (500, 0, "DUDOSO"))
        self.assertIn("queda tapado entero", dos.duda)

    def test_codigos_ritmos_y_fechas_raras(self):
        self.assertEqual(codigo_a_fotogramas("00:10:00;00", Fraction(24000, 1001)), (14400, False))  # no drop frame at 23.976
        self.assertEqual(codigo_a_fotogramas("00:10:00;00", Fraction(30000, 1001)), (17982, True))
        self.assertIsNone(fecha_del_nombre("VID_99999999999999.MP4"))  # it stopped the whole folder
        self.assertIsNone(fecha_del_nombre("DJI_20261399184012_0001_D.MP4"))
        self.assertEqual(str(fecha_del_nombre("DJI_20261223184012_0001_D.MP4")), "2026-12-23 18:40:12")

    def test_un_clip_con_un_fotograma_largo_no_recibe_un_ritmo_inventado(self):
        with tempfile.TemporaryDirectory(dir=TMP) as d:
            p = clip(Path(d) / "p.MP4", oir(voz(8, 3), 0, 8), 200)
            r = Path(d) / "r.MP4"
            subprocess.run([programa("ffmpeg"), "-v", "error", "-nostdin", "-i", str(p), "-vf", "setpts='if(gte(N,199),PTS+6/25/TB,PTS)'",
                            "-fps_mode", "vfr", "-c:v", "libx264", "-preset", "ultrafast", "-threads", "1", "-c:a", "copy", str(r)],
                           check=True)
            t, _ = leer_trozo(r, str)
            self.assertEqual(t.fps, 25)
            self.assertIn("no lleva un ritmo fijo", " ".join(t.avisos))
            (Path(d) / "VID_99999999999999.MP4").write_bytes(p.read_bytes())
            self.assertEqual(sum(len(g.trozos) for v in inventariar(Path(d), str)[0].values() for g in v), 3)

    def test_camara_sin_la_fecha_puesta(self):
        """All its takes carry the same date. It used to place them one on top of the other."""
        cero = -2082844800.0
        grabs, _ = unir([self.trozo("1", 100, 250, cero), self.trozo("2", 700, 250, cero), self.trozo("3", 1500, 250, cero)])
        self.assertEqual([g.reloj for g in grabs], [100, 700, 1500])
        grabs, _ = unir([self.trozo("1", 0, 250, cero), self.trozo("2", 10, 250, cero)])  # code that only runs while recording
        self.assertEqual(len(grabs), 2)
        grabs, _ = unir([self.trozo("1", 0, 250, cero, bytes=int(16e9)), self.trozo("2", 10, 250, cero)])
        self.assertEqual(len(grabs), 1)


if __name__ == "__main__":
    unittest.main()
