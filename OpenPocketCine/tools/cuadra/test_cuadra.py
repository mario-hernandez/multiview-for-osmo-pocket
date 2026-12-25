"""Lines up tiny made-up clips whose shifts are known. Run with: python3 -B -m unittest -v test_cuadra"""

import contextlib
import datetime
import io
import json
import os
import tempfile
import unittest
import unittest.mock
import xml.etree.ElementTree as ET
from fractions import Fraction
from pathlib import Path

import cuadra
import numpy as np
import parte as partes
from camaras import Camaras, leer_letras, repartir
from fcpxml import DTD, validar
from inventario import Grabacion, Trozo, codigo_a_fotogramas, inventariar, leer_trozo, unir
from sincronia import Sonido, grueso, medir
from sinteticos import EnMemoria, clip, oir, voz
from tomas import Colocada, Cuadre, Nodo, Toma, repartir_en_fotogramas

AQUI = Path(__file__).parent
MEDIO_FOTOGRAMA = 0.020  # at 25 fps
T0 = datetime.datetime(2026, 12, 23, 18, 0, 0, tzinfo=datetime.timezone.utc)


def en(segundos: float) -> str:
    return (T0 + datetime.timedelta(seconds=segundos)).strftime("%Y-%m-%dT%H:%M:%SZ")


def codigo(segundos: float, fps: int = 25) -> str:
    f = round(segundos * fps) % (86400 * fps)
    s = f // fps
    return f"{s // 3600:02d}:{s // 60 % 60:02d}:{s % 60:02d}:{f % fps:02d}"


def ejecutar(*orden: str) -> tuple[int, str]:
    salida = io.StringIO()
    with contextlib.redirect_stdout(salida), contextlib.redirect_stderr(salida):
        r = cuadra.principal([str(x) for x in orden])
    return r, salida.getvalue()


def segundos(texto: str) -> Fraction:
    return Fraction(texto.rstrip("s"))


class ConCarpeta(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP"))
        cls.addClassCleanup(cls._tmp.cleanup)
        cls.d = Path(cls._tmp.name).resolve()
        antes = os.environ.get("CUADRA_CAMARAS")
        os.environ["CUADRA_CAMARAS"] = str(cls.d / "camaras.json")
        cls.addClassCleanup(lambda: os.environ.pop("CUADRA_CAMARAS") if antes is None
                            else os.environ.update(CUADRA_CAMARAS=antes))


class Rodaje(ConCarpeta):
    """Two takes an hour apart, three cameras with clocks hours apart.

    Take 1: A in two pieces; B hears echo, drifts 300 ppm, and stops 6 s; C is quiet and noisy.
    Take 2: A and B; C records something else.
    """

    # letter: (file, world second at its start, frames, drift)
    VERDAD = {
        "DJI_A_0001.MP4": ("A", 1.0, 480, 0.0), "DJI_A_0002.MP4": ("A", 20.2, 470, 0.0),
        "DJI_B_0001.MP4": ("B", 3.437, 340, 300e-6), "DJI_B_0002.MP4": ("B", 23.213, 380, 300e-6),
        "DJI_C_0001.MP4": ("C", 0.583, 950, 0.0),
        "DJI_A_0003.MP4": ("A", 3601.0, 600, 0.0), "DJI_B_0003.MP4": ("B", 3602.871, 560, 300e-6),
        "DJI_C_0002.MP4": ("C", 3601.4, 580, 0.0)}
    RELOJ = {"A": 0.0, "B": -7 * 3600.0, "C": 3 * 3600.0 + 1234}  # what each camera thinks the time is
    CODIGO = {"A": 36000.0, "B": 5500.4, "C": 71.2}  # time code when the world starts

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.carpeta = cls.d / "Charla de prueba"
        mundos = {0: voz(45, 1), 3600: voz(32, 2)}
        ajeno = voz(32, 99)
        oidos = {"A": {}, "B": {"eco": 1.2, "ruido": 0.15, "volumen": 0.5}, "C": {"ruido": 0.6, "volumen": 0.12}}
        for i, (nombre, (letra, desde, n, deriva)) in enumerate(cls.VERDAD.items()):
            base = 3600 if desde >= 3600 else 0
            mundo = ajeno if nombre == "DJI_C_0002.MP4" else mundos[base]
            clip(cls.carpeta / letra / nombre, oir(mundo, desde - base, n / 25, deriva, semilla=i, **oidos[letra]), n,
                 serie=f"SERIE-SECRETA-{letra}", codigo=codigo(cls.CODIGO[letra] + desde), creado=en(cls.RELOJ[letra] + desde))
        cls.r, cls.texto = ejecutar("cuadrar", cls.carpeta, "--salida", cls.d / "salida", "--letras", "A,B,C")
        cls.json = json.loads((cls.d / "salida" / "desfases.json").read_text())
        cls.xml = (cls.d / "salida" / "Charla de prueba.fcpxml").read_bytes()
        cls.informe = (cls.d / "salida" / "INFORME.txt").read_text()
        if os.environ.get("CUADRA_VER"):
            print(cls.texto, cls.informe)

    def ficheros(self, toma: int) -> dict[str, dict]:
        return {Path(f["fichero"]).name: f for f in self.json["tomas"][toma]["ficheros"]}

    def centro(self, nombre: str) -> float:
        _, desde, n, deriva = self.VERDAD[nombre]
        return desde + (1 + deriva) * n / 50

    def test_dos_tomas_y_todo_menos_uno_seguro(self):
        self.assertEqual(self.r, 0, self.texto)
        self.assertEqual([t["numero"] for t in self.json["tomas"]], [1, 2])
        self.assertEqual(self.json["sin_colocar"], [])
        dudosos = [n for t in (0, 1) for n, f in self.ficheros(t).items() if f["estado"] == "DUDOSO"]
        self.assertEqual(dudosos, ["DJI_C_0002.MP4"])

    def test_acierta_por_debajo_de_medio_fotograma(self):
        for toma, ref in ((0, "DJI_A_0001.MP4"), (1, "DJI_A_0003.MP4")):
            f = self.ficheros(toma)
            cero = self.centro(ref) - (f[ref]["inicio_s"] + self.VERDAD[ref][2] / 50)
            for nombre, x in f.items():
                if x["estado"] != "SEGURO":
                    continue
                medido = x["inicio_s"] + self.VERDAD[nombre][2] / 50 + cero
                error = medido - self.centro(nombre)
                with self.subTest(nombre):
                    self.assertLess(abs(error), 0.004, f"{error * 1000:.2f} ms")
                    en_linea = x["inicio_fotograma"] / 25 + self.VERDAD[nombre][2] / 50 + cero
                    self.assertLess(abs(en_linea - self.centro(nombre)), MEDIO_FOTOGRAMA + 0.004)

    def test_une_los_dos_trozos_sin_hueco(self):
        f = self.ficheros(0)
        a1, a2 = f["DJI_A_0001.MP4"], f["DJI_A_0002.MP4"]
        self.assertEqual(a2["inicio_fotograma"], a1["inicio_fotograma"] + 480)

    def test_hueco_donde_se_paro_la_b(self):
        medio = [h for h in self.json["tomas"][0]["sin_imagen"] if h["letra"] == "B" and h["de"] > 300]
        self.assertEqual(len(medio), 2)  # while it was stopped, and the tail
        self.assertIn("B · sin imagen durante 0:06,2", self.xml.decode())
        self.assertAlmostEqual((medio[0]["a"] - medio[0]["de"]) / 25, 23.213 - 3.437 - 13.6, delta=0.06)

    def test_el_audio_ajeno_sale_dudoso_y_dice_por_que(self):
        c = self.ficheros(1)["DJI_C_0002.MP4"]
        self.assertIn("su sonido no confirma el sitio", c["metodo"])
        self.assertIn("DUDOSO · toma 2 · C · DJI_C_0002.MP4", self.informe)
        self.assertLess(abs(c["inicio_s"] - self.ficheros(1)["DJI_A_0003.MP4"]["inicio_s"] - 0.4), 0.7)

    def test_nada_ensena_el_numero_de_serie(self):
        todo = self.texto + self.informe + self.xml.decode() + json.dumps(self.json) + (self.d / "camaras.json").read_text()
        self.assertNotIn("SECRETA", todo)

    def test_el_proyecto_cumple_la_definicion_de_apple(self):
        if not DTD.exists():
            self.skipTest("Final Cut Pro is not on this Mac")
        self.assertEqual(validar(self.xml), (True, ""))

    def test_angulos_huecos_y_fotogramas_enteros(self):
        raiz = ET.fromstring(self.xml)
        multis = raiz.findall(".//multicam")
        self.assertEqual(len(multis), 2)
        self.assertEqual([a.get("name") for a in multis[0]], ["A", "B", "C"])
        self.assertEqual([a.get("name") for a in multis[1]], ["A", "B", "C · DUDOSO"])
        for m in multis:
            for angulo in m:
                sitio = Fraction(0)
                for x in angulo:  # one thing after another, no holes and no overlaps
                    self.assertEqual(segundos(x.get("offset")), sitio)
                    self.assertEqual((segundos(x.get("duration")) * 25).denominator, 1)
                    sitio += segundos(x.get("duration"))
        self.assertEqual([x.tag for x in multis[0][1]], ["gap", "asset-clip", "gap", "asset-clip"])
        for asset in raiz.iter("asset"):
            self.assertGreater(segundos(asset.get("start")), 0)  # the file's own time code, never zero

    def test_no_pisa_un_resultado_anterior(self):
        antes = (self.d / "salida" / "INFORME.txt").read_bytes()
        r, _ = ejecutar("cuadrar", self.carpeta, "--salida", self.d / "salida")
        self.assertEqual(r, 0)
        self.assertEqual((self.d / "salida" / "INFORME.txt").read_bytes(), antes)
        self.assertTrue((self.d / "salida-2" / "INFORME.txt").exists())

    def test_con_parte_usa_sus_letras_sus_marcas_y_dice_lo_que_falta(self):
        def iso(s):
            return (T0 + datetime.timedelta(seconds=s, milliseconds=300)).isoformat(timespec="milliseconds")

        def tramo(nombre):
            letra, desde, n, _ = self.VERDAD[nombre]
            return {"inicio": iso(desde), "fin": iso(desde + n / 25), "fin_motivo": "orden",
                    "codigo_inicio": codigo(self.CODIGO[letra] + desde), "codigo_fin": None}
        a = tramo("DJI_A_0001.MP4") | {"fin": iso(39.0)}
        # On screen the cameras were in another order: B was C and C was B.
        dato = {"formato": "multiview-take-log", "version": 1, "algo_nuevo": 7, "tomas": [
            {"numero": 5, "inicio": iso(0.5), "fin": iso(39), "camaras": [
                {"letra": "A", "nombre": "Osmo-1", "tramos": [a]},
                {"letra": "C", "nombre": "Osmo-2", "tramos": [tramo("DJI_B_0001.MP4"), tramo("DJI_B_0002.MP4")]},
                {"letra": "B", "nombre": "Osmo-3", "tramos": [tramo("DJI_C_0001.MP4")]}],
             "incidencias": [{"hora": iso(17.1), "letra": "C", "tipo": "parada", "texto": "parada sola"}],
             "marcas": [{"hora": iso(11.0), "origen": "reloj", "nota": "buena"}, {"hora": "ayer"}]},
            {"numero": 6, "inicio": iso(3601), "fin": iso(3625), "camaras": [
                {"letra": "A", "nombre": "Osmo-1", "tramos": [tramo("DJI_A_0003.MP4")]},
                {"letra": "C", "nombre": "Osmo-2", "tramos": [tramo("DJI_B_0003.MP4")]},
                {"letra": "B", "nombre": "Osmo-3", "tramos": [tramo("DJI_C_0002.MP4"), {
                    "inicio": iso(4000), "fin": iso(4060)}]}]}]}
        ruta = self.d / "parte.json"
        ruta.write_text(json.dumps(dato))
        r, texto = ejecutar("cuadrar", self.carpeta, "--parte", ruta, "--salida", self.d / "con-parte")
        self.assertEqual(r, 0, texto)
        j = json.loads((self.d / "con-parte" / "desfases.json").read_text())
        self.assertEqual([t["numero"] for t in j["tomas"]], [5, 6])
        letra = {Path(f["fichero"]).name: f["letra"] for t in j["tomas"] for f in t["ficheros"]}
        self.assertEqual((letra["DJI_A_0001.MP4"], letra["DJI_B_0001.MP4"], letra["DJI_C_0001.MP4"]), ("A", "C", "B"))
        marcas = {m["texto"]: m["fotograma"] / 25 for m in j["tomas"][0]["marcadores"]}
        cero = 0.583  # the first camera to start
        self.assertAlmostEqual(marcas["Marca 1 · buena"], 11.0 - cero, delta=0.5)
        self.assertAlmostEqual(marcas["C · se paró · parada sola"], 17.1 - cero, delta=0.5)
        self.assertIn("El parte dice que B grabó en la toma 6", texto)


class Sueltos(ConCarpeta):
    def test_sin_relojes_ni_codigo_y_con_un_audio_que_no_es(self):
        mundo = voz(30, 5)
        carpeta = self.d / "sin datos"
        clip(carpeta / "uno" / "a.MP4", oir(mundo, 0.4, 26), 650)
        clip(carpeta / "dos" / "b.MP4", oir(mundo, 12.0, 17, eco=1.5, ruido=0.3, semilla=3), 425)
        clip(carpeta / "tres" / "c.MP4", oir(voz(30, 77), 0, 26), 650)
        clip(carpeta / "cuatro" / "d.MP4", None, 500)
        r, texto = ejecutar("cuadrar", carpeta, "--salida", self.d / "s")
        self.assertEqual(r, 0, texto)
        j = json.loads((self.d / "s" / "desfases.json").read_text())
        self.assertEqual(len(j["tomas"]), 1)
        f = {Path(x["fichero"]).name: x for x in j["tomas"][0]["ficheros"]}
        self.assertEqual(set(f), {"a.MP4", "b.MP4"})
        self.assertAlmostEqual(f["b.MP4"]["inicio_s"] - f["a.MP4"]["inicio_s"], 11.6, delta=0.004)
        self.assertEqual({Path(x["ficheros"][0]).name: x["motivo"] for x in j["sin_colocar"]}, {
            "c.MP4": "su sonido no coincide con el de ninguna otra cámara", "d.MP4": "no tiene sonido"})
        xml = (self.d / "s" / "sin datos.fcpxml").read_bytes()
        self.assertIn("DUDOSO · ".encode(), xml)
        if DTD.exists():
            self.assertEqual(validar(xml), (True, ""))
        self.assertIn("Letras sin confirmar", texto)

    def test_a_59_94_con_salto_y_un_fichero_roto(self):
        mundo = voz(24, 8)
        carpeta = self.d / "ntsc"
        fps = Fraction(60000, 1001)
        clip(carpeta / "a.MP4", oir(mundo, 0.0, 1200 / float(fps)), 1200, fps="60000/1001", serie="S-A", codigo="00:59:50;02",
             creado=en(0))
        clip(carpeta / "b.MP4", oir(mundo, 2.5, 1100 / float(fps), ruido=0.2), 1100, fps="60000/1001", serie="S-B",
             codigo="07:10:00;00", creado=en(-20000))
        clip(carpeta / "c.MP4", oir(mundo, 1.2, 20, ruido=0.1, semilla=9), 500, serie="S-C", codigo="12:00:00:00", creado=en(9000))
        (carpeta / "roto.MP4").write_bytes((carpeta / "a.MP4").read_bytes()[:4000])
        r, texto = ejecutar("cuadrar", carpeta, "--salida", self.d / "n", "--letras", "A,B,C")
        self.assertEqual(r, 0, texto)
        j = json.loads((self.d / "n" / "desfases.json").read_text())
        b = next(x for x in j["tomas"][0]["ficheros"] if x["letra"] == "B")
        self.assertAlmostEqual(b["inicio_s"], 2.5, delta=0.004)
        self.assertIn("distintos fotogramas por segundo (25, 59,94)", texto)
        if DTD.exists():
            self.assertEqual(validar((self.d / "n" / "ntsc.fcpxml").read_bytes()), (True, ""))
        self.assertIn("No se puede leer: roto.MP4", texto)
        raiz = ET.parse(self.d / "n" / "ntsc.fcpxml").getroot()
        a = next(x for x in raiz.iter("asset") if x.get("name") == "a")
        f, _ = codigo_a_fotogramas("00:59:50;02", fps)
        self.assertEqual(segundos(a.get("start")), f / fps)
        self.assertEqual({x.get("name"): x.get("tcFormat") for x in raiz.iter("asset-clip")},
                         {"a": "DF", "b": "DF", "c": "NDF"})


    def test_sin_sonido_coloca_por_el_parte_y_lo_dice(self):
        carpeta = self.d / "mudas"
        clip(carpeta / "a.MP4", None, 500, serie="M-A", creado=en(0))
        clip(carpeta / "b.MP4", None, 400, serie="M-B", creado=en(-9000))

        def camara(letra, ini, dura):
            return {"letra": letra, "nombre": f"Osmo-{letra}", "tramos": [
                {"inicio": (T0 + datetime.timedelta(seconds=ini)).isoformat(),
                 "fin": (T0 + datetime.timedelta(seconds=ini + dura)).isoformat()}]}
        (carpeta / "parte-1.json").write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
            {"numero": 1, "inicio": T0.isoformat(), "fin": None, "camaras": [camara("A", 0, 20), camara("B", 2.5, 16)]}]}))
        r, texto = ejecutar("cuadrar", carpeta, "--salida", self.d / "m", "--letras", "A,B")
        self.assertEqual(r, 0, texto)
        self.assertIn("Uso el parte parte-1.json", texto)
        f = {x["letra"]: x for x in json.loads((self.d / "m" / "desfases.json").read_text())["tomas"][0]["ficheros"]}
        self.assertAlmostEqual(f["B"]["inicio_s"], 2.5, delta=0.01)
        self.assertEqual(f["B"]["estado"], "DUDOSO")
        self.assertIn("por el parte del iPhone; no tiene sonido", texto)


class Oido(unittest.TestCase):
    """The listening itself, without files."""

    def test_cada_ventana_empieza_en_su_sitio(self):
        """ffmpeg drops the first AAC block after some jumps: 21 ms, half a frame, and it says nothing."""
        with tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP")) as d:
            ruta = clip(Path(d) / "v.MP4", oir(voz(24, 13), 0, 24), 600)
            son = Sonido(Grabacion([leer_trozo(ruta, str)[0]], [0.0]))
            todo = son.ventana(0, 24)
            for t in (0.0, 0.01, 0.5, 1.0, 1.005, 7.77, 20.0):
                i = round(t * 8000)
                with self.subTest(t):
                    trozo = son.ventana(t, 3)
                    self.assertGreater(np.corrcoef(trozo[80:-80], todo[i + 80:i + 24000 - 80])[0, 1], 0.99)
            self.assertAlmostEqual(np.argmax(np.correlate(oir(voz(24, 13), 0, 24)[:96000:6], todo[800:8800], "valid")), 800, delta=2)

    def test_mide_la_deriva_en_una_toma_larga(self):
        mundo = voz(330, 11)
        x = EnMemoria(oir(mundo, 0.0, 320))
        y = EnMemoria(oir(mundo, 4.321, 300, deriva=40e-6, ruido=0.3, eco=0.8, volumen=0.3, semilla=4))
        m = medir(x, y, grueso(x, y)[0][0])
        self.assertTrue(m.seguro, m.motivo)
        self.assertTrue(m.deriva_medida)
        self.assertAlmostEqual(m.deriva * 1e6, 40, delta=5)
        self.assertAlmostEqual(m.x_de(150), 4.321 + 150 * (1 + 40e-6), delta=0.002)

    def test_nunca_da_por_seguro_un_sonido_ajeno(self):
        ajenos = [EnMemoria(oir(voz(40, 500 + i), 0, 40, ruido=0.05, semilla=i)) for i in range(5)]
        for i, x in enumerate(ajenos):
            for y in ajenos[i + 1:]:
                for d, _ in grueso(x, y):
                    self.assertFalse(medir(x, y, d).seguro)

    def test_si_un_trozo_dice_otra_cosa_no_lo_da_por_bueno(self):
        """Seen in a real recording: ten points agree and four in a row are 130 ms away."""
        mundo = voz(130, 31)
        y = oir(mundo, 1.0, 120, ruido=0.2, semilla=6)
        y[30 * 48000:62 * 48000] = oir(mundo, 31.13, 32, ruido=0.2, semilla=7)
        x, y = EnMemoria(oir(mundo, 0.0, 128)), EnMemoria(y)
        m = medir(x, y, 1.0)
        self.assertEqual((m.seguro, len(m.aparte)), (True, 2))
        self.assertAlmostEqual(m.desfase, 1.0, delta=0.002)
        toma = Toma(Nodo("A", "A", x.grab, x), [Colocada(Nodo("A", "A", x.grab, x), 0.0, estado="SEGURO"), Colocada(
            Nodo("B", "B", y.grab, y), m.desfase, estado="SEGURO", medida=m)])
        repartir_en_fotogramas(toma)
        b = toma.colocadas[1].piezas[0]
        self.assertEqual(b.estado, "DUDOSO")
        self.assertIn("3,3 fotogramas aparte", b.duda)

    def cuadre(self, *tomas) -> list[set[str]]:
        """Each one: (letter, world, second in it, length, camera clock)."""
        nodos = []
        for i, (letra, mundo, desde, dura, reloj) in enumerate(tomas):
            son = EnMemoria(oir(mundo, desde, dura, ruido=0.2, semilla=i))
            son.grab.trozos[0].nombre = f"{letra}{i}"
            son.grab.reloj = reloj
            nodos.append(Nodo(letra, letra, son.grab, son))
        c = Cuadre(nodos)
        c.escuchar()
        hechas, sueltas = c.tomas()
        self.assertEqual(sueltas, [])
        self.assertTrue(all(x.estado == "SEGURO" for t in hechas for x in t.colocadas))
        return [{x.nodo.g.nombre for x in t.colocadas} for t in hechas]

    def test_la_misma_musica_en_dos_tomas_no_las_mezcla(self):
        m = voz(40, 21)
        tomas = ("A", m, 1, 30, 100), ("A", m, 2, 30, 700), ("B", m, 3, 30, 5102), ("B", m, 1, 30, 5699)
        self.assertEqual(self.cuadre(*tomas), [{"A0", "B2"}, {"A1", "B3"}])

    def test_una_camara_que_se_para_y_otra_que_solo_coincide_con_la_tercera(self):
        m = voz(75, 22)  # B covers everything; A stops; C starts when A is no longer there
        tomas = ("A", m, 0, 25, None), ("B", m, 5, 65, None), ("C", m, 40, 28, None)
        self.assertEqual(self.cuadre(*tomas), [{"A0", "B1", "C2"}])

    def test_un_silencio_no_cuadra_con_nada(self):
        x, y = EnMemoria(oir(voz(30, 3), 0, 30)), EnMemoria(oir(voz(30, 3) * 0, 0, 30))
        self.assertEqual(grueso(x, y), [])
        self.assertFalse(medir(x, y, 0.0).seguro)


class Reglas(unittest.TestCase):
    def trozo(self, nombre, inicio, n, creado, codigo_f=None, fps=Fraction(25)):
        return Trozo(Path(nombre), nombre, 0, "k", fps=fps, fotogramas=n, ancho=320, alto=180, codigo="x",
                     codigo_f=codigo_f if codigo_f is not None else round(inicio * fps), codigo_fps=fps, creado=creado)

    def test_codigo_con_salto_como_el_de_un_clip_real(self):
        self.assertEqual(codigo_a_fotogramas("01:31:40;40", Fraction(60000, 1001)), (329712, True))
        self.assertEqual(codigo_a_fotogramas("01:00:00:00", Fraction(25)), (90000, False))

    def test_dos_tomas_reales_no_se_unen(self):
        """0006 and 0007 of 2 December: 37.3 s between them."""
        fps = Fraction(60000, 1001)
        a, b = self.trozo("6", 0, 19518, 0, 329712, fps), self.trozo("7", 0, 12938, 363, 329712 + 21754, fps)
        grabs, _ = unir([a, b])
        self.assertEqual(len(grabs), 2)
        self.assertAlmostEqual(grabs[1].reloj - grabs[0].reloj, 362.93, delta=0.02)

    def test_codigo_que_solo_corre_al_grabar_no_junta_dos_tomas(self):
        grabs, avisos = unir([self.trozo("1", 0, 2500, 0), self.trozo("2", 100, 2500, 400)])
        self.assertEqual(len(grabs), 2)
        self.assertIn("no corre seguido", " ".join(avisos))
        self.assertEqual(grabs[1].reloj - grabs[0].reloj, 400)

    def test_une_al_pasar_la_medianoche_del_codigo(self):
        grabs, _ = unir([self.trozo("1", 86390, 500, 0), self.trozo("2", 10, 500, 20)])
        self.assertEqual([len(g.trozos) for g in grabs], [2])
        self.assertEqual(grabs[0].inicios, [0.0, 20.0])

    def test_dice_los_fotogramas_perdidos_entre_trozos(self):
        grabs, avisos = unir([self.trozo("1", 0, 500, 0), self.trozo("2", 20.08, 500, 20)])
        self.assertAlmostEqual(grabs[0].inicios[1], 20.08)
        self.assertIn("perdió 2 fotogramas", avisos[0])

    def test_letras(self):
        self.assertEqual(leer_letras("a, c,B", 3), ["A", "C", "B"])
        self.assertEqual(leer_letras("2=A,1=B", 2), ["B", "A"])
        for malo in ("A,A", "A", "A,B,C", "AB,C"):
            with self.assertRaises(SystemExit):
                leer_letras(malo, 2)

    def test_la_memoria_no_guarda_el_numero_de_serie(self):
        with tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP")) as d:
            m = Camaras(Path(d) / "c" / "camaras.json")
            m.apuntar(m.huella("1581F-NUMERO"), letra="B")
            m.guardar()
            otra = Camaras(m.fichero)
            self.assertEqual(otra.letra(otra.huella("1581F-NUMERO")), "B")
            self.assertNotIn("1581F", m.fichero.read_text())
            self.assertEqual(m.fichero.stat().st_mode & 0o777, 0o600)

    def test_pregunta_una_vez_y_luego_se_acuerda(self):
        with tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP")) as d:
            fichero = Path(d) / "camaras.json"
            grabs = {k: [Grabacion([self.trozo(k, 0, 25, 0)], [0.0])] for k in ("k1", "k2")}
            respuestas = iter(["b", "", "a"])  # the second camera answers nothing, which means the proposed letter
            letras, _ = repartir(grabs, Camaras(fichero), None, lambda *x: next(respuestas))
            self.assertEqual(letras, {"k1": "B", "k2": "A"})
            nunca = unittest.mock.Mock(side_effect=AssertionError)
            self.assertEqual(repartir(grabs, Camaras(fichero), None, nunca), (letras, False))
            repartir({"k3": grabs["k1"]}, Camaras(fichero), "A")  # a new camera takes a letter: the old one loses it
            self.assertIsNone(Camaras(fichero).letra("k2"))
            self.assertEqual(repartir({"k9": grabs["k1"]}, Camaras(fichero), None), ({"k9": "A"}, True))

    def test_el_parte_no_elige_si_hay_dos_respuestas_iguales(self):
        tramos = [partes.Tramo(1, x, x, 1000.0, 1060.0, None) for x in "AB"]
        p = partes.Parte.__new__(partes.Parte)
        p.tramos, p.avisos = tramos, []
        t = self.trozo("1", 0, 1500, 0)
        self.assertEqual(partes.quien_es_quien(p, {"k1": [Grabacion([t], [0.0], 5.0)], "k2": [Grabacion([t], [0.0], 9.0)]}), {})

    def test_lee_el_parte_de_ejemplo_que_escribe_la_app(self):
        ruta = AQUI / "pruebas" / "parte-v1.json"
        if not ruta.exists():
            self.skipTest("pruebas/parte-v1.json is missing")
        p = partes.Parte(ruta)
        self.assertEqual(p.avisos, [])
        self.assertEqual(p.letras(), ["A", "B", "C"])
        self.assertEqual(len(p.tomas), 2)
        self.assertEqual(len(p.marcas), 2)
        self.assertTrue(p.incidencias)
        self.assertTrue(all(t.fin is None or t.fin > t.inicio for t in p.tramos))

    def test_mirar_una_carpeta_vacia(self):
        with tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP")) as d:
            self.assertEqual(inventariar(Path(d), str), ({}, [], {}))
            self.assertEqual(ejecutar("mirar", d)[0], 1)


class DelParte(unittest.TestCase):
    """What a take log says of cameras that change tile, get lost or belong to another shoot. No sound, no files."""

    RELOJ = {"4A17": -7 * 3600.0, "7C2E": 1234.0, "B903": 90000.0}  # what each camera thinks the time is

    def parte(self, *tomas) -> partes.Parte:
        """Each one: {letter: (camera, (from, to), ...)}, in seconds, and its incidents (second, letter, what)."""
        def iso(s):
            return None if s is None else (T0 + datetime.timedelta(seconds=s)).isoformat(timespec="milliseconds")

        dato = {"formato": "multiview-take-log", "version": 1, "tomas": []}
        for n, (camaras, *incidencias) in enumerate(tomas, 1):
            inicio = min(a for _, *tramos in camaras.values() for a, _ in tramos)
            dato["tomas"].append({
                "numero": n, "inicio": iso(inicio), "fin": None,
                "camaras": [{"letra": x, "nombre": nombre, "tramos": [{"inicio": iso(a), "fin": iso(b)} for a, b in tramos]}
                            for x, (nombre, *tramos) in camaras.items()],
                "incidencias": [{"hora": iso(s), "letra": x, "tipo": "parada", "texto": f"{x} · {que}" if x else que}
                                for s, x, que in incidencias]})
        with tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP")) as d:
            ruta = Path(d) / "parte.json"
            ruta.write_text(json.dumps(dato))
            return partes.Parte(ruta)

    def videos(self, camara: str, *tramos) -> list[Grabacion]:
        return [Grabacion([Trozo(Path(f"{camara}-{i}"), f"{camara}-{i}", 0, camara, fotogramas=round((b - a) * 25))], [0.0],
                          a + self.RELOJ[camara]) for i, (a, b) in enumerate(tramos)]

    def test_una_camara_perdida_que_vuelve_en_la_toma_siguiente_es_un_solo_video(self):
        """C is lost, A and B end the take and begin another, and C comes back still in its first clip."""
        p = self.parte(({"A": ("4A17", (0, 3000)), "B": ("7C2E", (0.4, 3000.3)), "C": ("B903", (0.9, None))},),
                       ({"A": ("4A17", (3120, 6720)), "B": ("7C2E", (3120.3, 6721)), "C": ("B903", (3.9, 6700))},))
        grabs = {"4A17": self.videos("4A17", (0, 3000), (3120, 6720)), "7C2E": self.videos("7C2E", (0.4, 3000.3), (3120.3, 6721)),
                 "B903": self.videos("B903", (0.9, 6700))}
        c, = [t for t in p.tramos if t.letra == "C"]
        self.assertAlmostEqual(c.fin - c.inicio, 6699.1, delta=0.01)
        partes.poner_hora(p, grabs, {"4A17": "A", "7C2E": "B", "B903": "C"})
        self.assertEqual(cuadra.comparar_con_parte([], p), [])

    def test_dos_videos_de_una_camara_no_se_juntan(self):
        p = self.parte(({"A": ("4A17", (0, None)), "B": ("7C2E", (0.4, 60))},), ({"A": ("4A17", (70, 130)), "B": ("7C2E", (71, 130))},))
        self.assertEqual(len(p.tramos), 4)

    def test_una_camara_que_cambia_de_letra_entre_tomas_sigue_siendo_la_misma(self):
        p = self.parte(({"A": ("4A17", (0, 3600)), "B": ("7C2E", (0.3, 480), (492, 3600.2))}, (480, "B", "7C2E se ha parado sola")),
                       ({"A": ("7C2E", (4000, 4600), (4612, 7000)), "B": ("4A17", (4000.2, 7000.4))},
                        (4600, "A", "7C2E se ha parado sola"), (4601, None, "El iPhone no miraba")))
        self.assertEqual({(t.letra, t.nombre) for t in p.tramos}, {("A", "4A17"), ("B", "7C2E")})
        self.assertEqual([x[1:4:2] for x in p.incidencias], [
            ("B", "B · 7C2E se ha parado sola"), ("B", "B · 7C2E se ha parado sola"), (None, "El iPhone no miraba")])
        grabs = {"4A17": self.videos("4A17", (0, 3600), (4000.2, 7000.4)),
                 "7C2E": self.videos("7C2E", (0.3, 480), (492, 3600.2), (4000, 4600), (4612, 7000))}
        letras = partes.quien_es_quien(p, grabs)
        self.assertEqual(letras, {"4A17": "A", "7C2E": "B"})
        partes.poner_hora(p, grabs, letras)
        self.assertEqual(cuadra.comparar_con_parte([], p), [])

    def test_una_camara_nueva_no_se_queda_con_la_letra_de_otra(self):
        p = self.parte(({"A": ("4A17", (0, 60)), "B": ("7C2E", (0, 60))},), ({"A": ("B903", (100, 160)), "B": ("7C2E", (100, 160))},))
        self.assertEqual([(t.toma, t.letra, t.nombre) for t in p.tramos], [
            (1, "A", "4A17"), (1, "B", "7C2E"), (2, "C", "B903"), (2, "B", "7C2E")])

    def test_dos_camaras_con_el_mismo_nombre_no_se_juntan(self):
        p = self.parte(({"A": ("Osmo", (0, 60)), "B": ("Osmo", (1, 61))},), ({"A": ("Osmo", (100, 160)), "B": ("Osmo", (101, 161))},))
        self.assertEqual([(t.toma, t.letra) for t in p.tramos], [(1, "A"), (1, "B"), (2, "A"), (2, "B")])

    def test_de_dos_camaras_con_el_mismo_nombre_cada_una_sigue_con_su_letra_y_su_video(self):
        """Both are lost and only B comes back. Later there is a take with A alone."""
        p = self.parte(({"A": ("Osmo", (0, None)), "B": ("Osmo", (1, None))},), ({"B": ("Osmo", (1, 160)), "C": ("4A17", (100, 160))},),
                       ({"A": ("Osmo", (200, 260))},))
        self.assertEqual([(t.toma, t.letra, t.fin is None) for t in p.tramos], [
            (1, "A", True), (1, "B", False), (2, "C", False), (3, "A", False)])

    def test_las_tomas_de_otro_rodaje_son_una_sola_linea(self):
        """In the morning, another client. In the afternoon C's second clip was not copied: that one has to be seen."""
        def toma(desde, dura):
            return ({x: (camara, (desde + i, desde + i + dura)) for i, (x, camara) in enumerate(
                (("A", "4A17"), ("B", "7C2E"), ("C", "B903")))},)
        p = self.parte(toma(0, 3000), toma(3600, 2400), toma(18000, 1500), toma(20000, 900))
        grabs = {"4A17": self.videos("4A17", (18000, 19500), (20000, 20900)), "7C2E": self.videos("7C2E", (18001, 19501), (20001, 20901)),
                 "B903": self.videos("B903", (18002, 19502))}
        partes.poner_hora(p, grabs, {"4A17": "A", "7C2E": "B", "B903": "C"})
        falta, otras = cuadra.comparar_con_parte([], p)
        self.assertIn("El parte dice que C grabó en la toma 4", falta)
        horas = [f"{(T0 + datetime.timedelta(seconds=s)).astimezone():%H:%M}" for s in (0, 6002)]
        self.assertIn(f"El parte trae también las tomas 1 y 2 ({horas[0]}-{horas[1]})", otras)


if __name__ == "__main__":
    unittest.main()
