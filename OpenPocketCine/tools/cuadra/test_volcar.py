"""The copy must be identical, resumable, and never on top of anything. Run: python3 -B -m unittest -v test_volcar"""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import volcar
from camaras import Camaras
from sinteticos import clip


class Volcado(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(dir=os.environ.get("CUADRA_TMP"))
        cls.addClassCleanup(tmp.cleanup)
        cls.base = Path(tmp.name).resolve()
        cls.clips = {s: clip(cls.base / "clips" / s / "v.MP4", None, 5, serie=f"SERIE-{s}").read_bytes() for s in "AB"}

    def setUp(self):
        self.d = Path(tempfile.mkdtemp(dir=self.base))
        self.memoria = Camaras(self.d / "camaras.json")
        self.dicho = []
        libre = mock.patch.object(volcar, "libre", lambda ruta: 1e12)
        libre.start()
        self.addCleanup(libre.stop)

    def tarjeta(self, camara: str) -> Path:
        d = self.d / f"tarjeta-{camara}" / "DCIM" / "DJI_001"
        d.mkdir(parents=True)
        (d / "DJI_0001.MP4").write_bytes(self.clips[camara])
        (d / "DJI_0001.LRF").write_bytes(b"copia ligera " + camara.encode())
        (d / "DJI_0002.JPG").write_bytes(os.urandom(5000))
        (d / "._DJI_0001.MP4").write_bytes(b"basura")
        return d.parents[1]

    def volcar(self, origen: Path, letras: str | None = None) -> bool:
        return volcar.volcar(origen, self.d / "destino", self.memoria, letras, self.dicho.append)

    def test_copia_identica_por_camara_aunque_se_llamen_igual(self):
        a, b = self.tarjeta("A"), self.tarjeta("B")
        antes = {p: (p.read_bytes(), p.stat().st_mtime_ns) for t in (a, b) for p in t.rglob("*") if p.is_file()}
        self.assertTrue(self.volcar(a, "A"))
        self.assertTrue(self.volcar(b, "B"))
        d = self.d / "destino"
        for x, t in (("A", a), ("B", b)):
            for n in ("DJI_0001.MP4", "DJI_0001.LRF", "DJI_0002.JPG"):
                copia, original = d / f"Cam-{x}" / "DJI_001" / n, t / "DCIM" / "DJI_001" / n
                self.assertEqual(copia.read_bytes(), original.read_bytes())
                self.assertEqual(copia.stat().st_mtime_ns // 1000, original.stat().st_mtime_ns // 1000)
        self.assertEqual(len([p for p in d.rglob("*") if p.is_file()]), 6 + 2)
        self.assertEqual({p: (p.read_bytes(), p.stat().st_mtime_ns) for p in antes}, antes)
        r = subprocess.run(["shasum", "-a", "256", "-c", "HUELLAS.sha256"], cwd=d, capture_output=True, text=True, check=False)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("la tarjeta la vacías tú", self.dicho[-1])
        self.assertNotIn("SERIE", " ".join(self.dicho) + (d / "volcado.json").read_text())

    def test_se_corta_y_sigue_donde_iba(self):
        a, copiar, veces = self.tarjeta("A"), volcar.copiar, []

        def corte(origen, destino, avance=lambda n: None):
            veces.append(origen.name)
            if len(veces) == 2:
                destino.with_name(destino.name + ".parcial").write_bytes(b"a medias")
                raise KeyboardInterrupt
            return copiar(origen, destino)
        with mock.patch.object(volcar, "copiar", corte), self.assertRaises(KeyboardInterrupt):
            self.volcar(a, "A")
        self.assertEqual(len(list((self.d / "destino").rglob("DJI_*"))), 3)  # folder, one file and one half
        with mock.patch.object(volcar, "copiar", side_effect=copiar) as segunda:
            self.assertTrue(self.volcar(a))
        self.assertEqual(segunda.call_count, 2)
        self.assertEqual(list((self.d / "destino").rglob("*.parcial")), [])
        with mock.patch.object(volcar, "copiar", side_effect=copiar) as tercera:
            self.assertTrue(self.volcar(a))
        self.assertEqual(tercera.call_count, 0)

    def test_una_copia_danada_no_recibe_el_nombre_bueno(self):
        a, huella = self.tarjeta("A"), volcar.huella
        with mock.patch.object(volcar, "huella", lambda p: "mal" if "JPG" in p.name else huella(p)):
            self.assertFalse(self.volcar(a, "A"))
        self.assertFalse((self.d / "destino" / "Cam-A" / "DJI_001" / "DJI_0002.JPG").exists())
        self.assertIn("NO borres la tarjeta", self.dicho[-1])
        self.assertTrue(self.volcar(a))

    def test_nunca_pisa_un_fichero_que_ya_estaba(self):
        a = self.tarjeta("A")
        ya = self.d / "destino" / "Cam-A" / "DJI_001"
        ya.mkdir(parents=True)
        for n, dato in (("DJI_0002.JPG", b"otra foto distinta"), ("DJI_0001.LRF", b"copia ligerA A")):
            (ya / n).write_bytes(dato)  # the second one even has the same size
        self.assertTrue(self.volcar(a, "A"))
        self.assertEqual((ya / "DJI_0002.JPG").read_bytes(), b"otra foto distinta")
        self.assertEqual((ya / "DJI_0001.LRF").read_bytes(), b"copia ligerA A")
        self.assertEqual((ya / "DJI_0002 (2).JPG").read_bytes(), (a / "DCIM" / "DJI_001" / "DJI_0002.JPG").read_bytes())
        self.assertEqual((ya / "DJI_0001 (2).LRF").read_bytes(), b"copia ligera A")
        self.assertEqual(len(json.loads((self.d / "destino" / "volcado.json").read_text())["ficheros"]), 3)
        with mock.patch.object(volcar, "copiar") as otra:
            self.assertTrue(self.volcar(a))
        self.assertEqual(otra.call_count, 0)

    def test_se_niega_a_llenar_el_disco_interno(self):
        a = self.tarjeta("A")
        with mock.patch.object(volcar, "libre", lambda ruta: 149e9), mock.patch.object(volcar, "es_interno", lambda r: True):
            with self.assertRaisesRegex(volcar.Parada, "disco interno"):
                self.volcar(a, "A")
        self.assertFalse((self.d / "destino").exists())
        with mock.patch.object(volcar, "libre", lambda ruta: 1e9), mock.patch.object(volcar, "es_interno", lambda r: False):
            with self.assertRaisesRegex(volcar.Parada, "No cabe"):
                self.volcar(a, "A")
        self.assertTrue(volcar.es_interno(Path.home()))

    def test_no_copia_dentro_de_la_propia_tarjeta(self):
        a = self.tarjeta("A")
        with self.assertRaises(volcar.Parada):
            volcar.volcar(a, a / "copia", self.memoria, "A", self.dicho.append)

    def test_no_hay_ninguna_orden_de_borrar(self):
        texto = Path(volcar.__file__).read_text()
        for malo in ("unlink", "os.remove", "rmtree", "rmdir", "truncate"):
            self.assertNotIn(malo, texto)


if __name__ == "__main__":
    unittest.main()
