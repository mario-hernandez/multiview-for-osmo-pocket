"""When a card may be emptied, and above all when it may not. Run with: python3 -B -m unittest -v test_tarjetas"""

import json
import os
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import parte as partes
from inventario import Grabacion, Trozo
from sinteticos import clip
from tarjetas import se_puede_vaciar
from test_cuadra import AQUI, T0, ConCarpeta, datetime, ejecutar, en

HASTA = "Cuento las tomas del parte, hasta la {}, de las {:%H:%M}. Lo que grabaras después, o sin la app, no lo he mirado: cópialo antes de vaciar."


def iso(s):
    return None if s is None else (T0 + datetime.timedelta(seconds=s)).isoformat(timespec="milliseconds")


class Vaciar(unittest.TestCase):
    """Two cameras and two takes; the clips are files of a few bytes."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP"))
        self.addCleanup(tmp.cleanup)
        self.d = Path(tmp.name).resolve()
        self.grabs, lista = {}, {}
        for x in "AB":
            self.grabs[x] = []
            (self.d / f"Cam-{x}").mkdir()
            for i in (1, 2):
                ruta = self.d / f"Cam-{x}" / f"{x}{i}.MP4"
                ruta.write_bytes(b"v" * 900)
                ruta.with_suffix(".LRF").write_bytes(b"l" * 100)
                lista[f"Cam-{x}/{ruta.name}"] = {"sha256": "0", "bytes": 900}
                self.grabs[x].append(Grabacion([Trozo(ruta, ruta.name, 900, x)], [0.0]))
        self.volcado = self.d / "volcado.json"
        self.volcado.write_text(json.dumps({"formato": "multiview-offload", "version": 1, "ficheros": lista}))

    def parte(self, guardado=1000, cerrada=True) -> partes.Parte:
        def camara(letra, inicio):
            c = {"letra": letra, "nombre": f"Osmo-{letra}",
                 "tramos": [{"inicio": iso(inicio), "fin": iso(inicio + 60) if cerrada else None}]}
            return c if guardado is None else c | {"guardado_bytes": guardado}
        ruta = self.d / "parte.json"
        ruta.write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
            {"numero": n, "inicio": iso(n * 100), "camaras": [camara("A", n * 100), camara("B", n * 100)]} for n in (1, 2)]}))
        p = partes.Parte(ruta)
        for t in p.tramos:
            t.grab = self.grabs[t.letra][t.toma - 1]
        return p

    def lineas(self, p, malos=()) -> dict[str, str]:
        *camaras, fin = se_puede_vaciar(p, self.grabs, {"A": "A", "B": "B"}, list(malos), self.d)
        self.assertEqual(fin, HASTA.format(2, (T0 + datetime.timedelta(seconds=200)).astimezone()))
        for x in camaras:  # the letter is the iPhone's: which camera it is goes with it
            self.assertTrue(x.startswith(f"{x[0]} · Osmo-{x[0]} · " + (f"carpeta Cam-{x[0]} · " if x[0] in self.grabs else "")), x)
        return {x[0]: x.split(" · ", 3 if x[0] in self.grabs else 2)[-1] for x in camaras}

    def test_todo_copiado_y_comprobado(self):
        for x in self.lineas(self.parte()).values():
            self.assertRegex(x, r"^se puede vaciar: sus 2 tomas del parte están aquí y comprobadas, 0,\d MB\.$")

    def test_un_parte_de_antes_no_dice_nada(self):
        self.assertEqual(se_puede_vaciar(self.parte(None), self.grabs, {"A": "A", "B": "B"}, [], self.d), [])
        p = partes.Parte(AQUI / "pruebas" / "parte-v1.json")
        self.assertEqual(p.guardado, {(1, "A"): 49210720256, (1, "B"): 48956964864})

    def test_faltan_gigas(self):
        p = self.parte()
        p.guardado[2, "B"] = 6_200_000_000
        lineas = self.lineas(p)
        self.assertRegex(lineas["B"], r"^NO vaciar: en la toma 2 guardó 6,2 GB y aquí hay 0,\d MB\.$")
        self.assertIn("se puede vaciar", lineas["A"])

    def test_la_copia_ligera_puede_faltar(self):
        for p in self.d.rglob("*.LRF"):
            p.unlink()
        self.assertIn("se puede vaciar", self.lineas(self.parte())["A"])

    def test_falta_un_video_o_una_toma_entera(self):
        p = self.parte()
        for t in p.tramos:
            if (t.toma, t.letra) == (2, "B"):
                t.grab = None
        lineas = self.lineas(p)
        self.assertEqual(lineas["B"], "NO vaciar: de la toma 2 falta un vídeo.")
        self.assertIn("se puede vaciar", lineas["A"])
        for t in p.tramos:
            if t.toma == 2:
                t.grab = None
        self.assertEqual(set(self.lineas(p).values()), {"NO vaciar: la toma 2 no está en esta carpeta."})

    def test_sin_gigas_de_una_toma_vale_lo_que_dura(self):
        p = self.parte()
        del p.guardado[1, "A"]
        self.assertIn("se puede vaciar", self.lineas(p)["A"])
        p = self.parte(cerrada=False)
        del p.guardado[1, "A"]
        self.assertIn("NO vaciar: de la toma 1 el iPhone no supo", self.lineas(p)["A"])

    def test_un_fichero_roto_es_de_su_carpeta_o_de_todas(self):
        lineas = self.lineas(self.parte(), [("Cam-B/B3.MP4.parcial", "es una copia a medias")])
        self.assertEqual(lineas["B"], "NO vaciar: no puedo leer B3.MP4.parcial.")
        self.assertIn("se puede vaciar", lineas["A"])
        lineas = self.lineas(self.parte(), [("otra/x.MP4", "está vacío")])
        self.assertTrue(all(x.startswith("NO vaciar") for x in lineas.values()))

    def test_una_copia_hecha_a_mano_no_basta(self):
        self.volcado.write_text("{")
        self.assertTrue(all(x.startswith("NO vaciar todavía") for x in self.lineas(self.parte()).values()))

    def test_una_camara_sin_nada_aqui(self):
        p = self.parte()
        del self.grabs["B"]
        self.assertEqual(self.lineas(p)["B"], "NO vaciar: en esta carpeta no hay ningún vídeo suyo.")

    def test_una_camara_que_dejo_de_contestar_puede_haber_grabado(self):
        """The iPhone sent it to record and never heard from it again: the take log has it in the take, with no clip."""
        self.parte()
        ruta = self.d / "parte.json"
        d = json.loads(ruta.read_text())
        d["tomas"][1]["camaras"][1] = {"letra": "B", "nombre": "Osmo-B", "tramos": []}
        for tipo, sale in (("sin_respuesta", r"^NO vaciar: en la toma 2 dejó de contestar y no sé si grabó\.$"),
                           ("no_arranco", r"^se puede vaciar: su toma del parte está aquí y comprobada, 0,\d MB\.$")):
            d["tomas"][1]["incidencias"] = [{"hora": iso(201), "letra": "B", "tipo": tipo, "texto": ""}]
            ruta.write_text(json.dumps(d))
            p = partes.Parte(ruta)
            for t in p.tramos:
                t.grab = self.grabs[t.letra][t.toma - 1]
            lineas = self.lineas(p)
            self.assertRegex(lineas["B"], sale)
            self.assertIn("se puede vaciar", lineas["A"])

    def test_una_camara_que_nunca_contesto_tambien_sale(self):
        p = self.parte()
        p.tramos = [t for t in p.tramos if t.letra == "A"]
        p.sin_saber[1, "B"] = "Osmo-B"
        self.assertEqual(self.lineas(p)["B"], "NO vaciar: en la toma 1 dejó de contestar y no sé si grabó.")

    def test_la_letra_del_iphone_no_es_la_de_la_carpeta(self):
        """Only the camera of Cam-A is here, and on the iPhone it was B: the B of always has not been copied."""
        p = self.parte()
        de_a = self.grabs["A"]
        for t in p.tramos:
            t.grab = de_a[t.toma - 1] if t.letra == "B" else None
        a, b, _ = se_puede_vaciar(p, {"x": de_a}, {"x": "B"}, [], self.d)
        self.assertEqual(a, "A · Osmo-A · NO vaciar: en esta carpeta no hay ningún vídeo suyo.")
        self.assertEqual(b, "B · Osmo-B · carpeta Cam-A · NO vaciar: confirma antes qué cámara es: en el iPhone era la B y está "
                            "en la carpeta de la A. Lo demás está bien.")

    def test_con_letras_sin_confirmar_no_dice_que_si(self):
        a, b, _ = se_puede_vaciar(self.parte(), self.grabs, {"A": "A", "B": "B"}, [], self.d, {"A"})
        self.assertIn("NO vaciar: confirma antes qué cámara es: su letra no es segura. Lo demás está bien.", a)
        self.assertIn("se puede vaciar", b)


class DePrincipioAFin(ConCarpeta):
    def test_volcar_y_cuadrar_dicen_que_tarjeta_se_puede_vaciar(self):
        rodaje, pesos = self.d / "bolo", {}
        for x, desde in (("A", 0), ("B", 2)):
            v = clip(self.d / f"tarjeta-{x}" / "DCIM" / "100MEDIA" / f"DJI_{x}_0001.MP4", None, 500, serie=f"S-{x}", creado=en(desde))
            pesos[x] = v.stat().st_size
            with unittest.mock.patch("volcar.es_interno", return_value=False):  # a few kilobytes, in a temporary folder
                r, texto = ejecutar("volcar", self.d / f"tarjeta-{x}", rodaje, "--letras", x)
            self.assertEqual(r, 0, texto)
        pesos["B"] *= 3  # the iPhone saw B take far more than what was copied
        (rodaje / "parte.json").write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
            {"numero": 1, "inicio": iso(0), "fin": iso(22), "camaras": [
                {"letra": x, "nombre": f"Osmo-{x}", "guardado_bytes": pesos[x],
                 "tramos": [{"inicio": iso(i), "fin": iso(i + 20)}]} for x, i in (("A", 0), ("B", 2))],
             "incidencias": [{"hora": iso(5), "letra": "B", "tipo": "movida", "texto": "B · Osmo-B se ha movido"}],
             "marcas": [{"hora": iso(8), "origen": "iphone", "nota": "Ana García"}]}]}))
        r, texto = ejecutar("cuadrar", rodaje, "--salida", self.d / "s")
        self.assertEqual(r, 0, texto)
        self.assertIn("¿SE PUEDEN VACIAR LAS TARJETAS?\n  A · Osmo-A · carpeta Cam-A · se puede vaciar: su toma del parte está aquí y comprobada", texto)
        self.assertIn("  B · Osmo-B · carpeta Cam-B · NO vaciar: en la toma 1 guardó", texto)
        xml = (self.d / "s" / "bolo.fcpxml").read_text()
        self.assertIn("Marca 1 · Ana García", xml)
        self.assertIn("B · se movió", xml)

    def test_otro_dia_con_las_casillas_cambiadas(self):
        """The first shoot teaches the names. In the second the tiles are the other way round and only one card is copied."""
        for dia, copiadas, casillas in (("uno", "AB", "AB"), ("dos", "A", "BA")):
            rodaje, desde = self.d / dia, 0 if dia == "uno" else 7200
            for i, x in enumerate(copiadas):
                clip(self.d / dia / x / "DCIM" / "100MEDIA" / f"DJI_{x}_0001.MP4", None, 500, serie=f"S-{x}",
                     creado=en(desde + 2 * i))
                with unittest.mock.patch("volcar.es_interno", return_value=False):
                    r, texto = ejecutar("volcar", self.d / dia / x, rodaje / "copia", "--letras", x)
                self.assertEqual(r, 0, texto)
            (rodaje / "copia" / "parte.json").write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
                {"numero": 1, "inicio": iso(desde), "camaras": [
                    {"letra": letra, "nombre": f"Osmo-{x}", "guardado_bytes": 1,
                     "tramos": [{"inicio": iso(desde + 2 * i), "fin": iso(desde + 2 * i + 20)}]}
                    for i, (x, letra) in enumerate(zip("AB", casillas))]}]}))
            r, texto = ejecutar("cuadrar", rodaje / "copia", "--salida", self.d / f"s-{dia}")
            self.assertEqual(r, 0, texto)
        self.assertIn("  A · Osmo-B · NO vaciar: en esta carpeta no hay ningún vídeo suyo.", texto)
        self.assertIn("  B · Osmo-A · carpeta Cam-A · NO vaciar: confirma antes qué cámara es: en el iPhone era la B", texto)


if __name__ == "__main__":
    unittest.main()
