"""It says everything in English and in Spanish, and never mixes them. Run with: python3 -B -m unittest -v test_idioma"""

import ast
import builtins
import json
import os
import re
import subprocess
import unittest
import unittest.mock
from pathlib import Path

import idioma
import parte as partes
from sinteticos import clip, oir, voz
from test_cuadra import AQUI, ConCarpeta, codigo, ejecutar, en
from test_tarjetas import iso

CASTELLANO = re.compile(r"[áéíóúñü¿¡«»]|\b(el|la|los|las|un|una|de|del|que|con|por|para|en|y|se|su|sus|lo|ya|está|toma|tomas|parte|letra"
                        r"|sonido|carpeta|vídeos?|fotogramas?|dudosos?|seguros?|marca|copia|repite|sin)\b", re.I)


def textos(nodo):
    """The strings under a node, leaving out docstrings and the Spanish half of every di()."""
    for x in ast.iter_child_nodes(nodo):
        if isinstance(x, ast.Expr) and isinstance(x.value, ast.Constant) or x is getattr(nodo, "returns", None):
            continue
        if isinstance(x, ast.Assign) and getattr(x.targets[0], "id", "") == "QUE_PASO":  # pairs too, looked at apart
            continue
        if isinstance(x, ast.Call) and getattr(x.func, "id", "") == "di" and len(x.args) == 2:
            yield from textos(ast.Expression(x.args[0]))
        elif isinstance(x, ast.Constant) and isinstance(x.value, str):
            yield x.value
        else:
            yield from textos(x)


def datos(nodo) -> set[str]:
    """The variables a text shows. The functions around them may differ: plurals are not the same in both languages."""
    funciones = {id(x.func) for x in ast.walk(nodo) if isinstance(x, ast.Call)}
    return {x.id for x in ast.walk(nodo) if isinstance(x, ast.Name) and id(x) not in funciones} - set(dir(builtins))


class Codigo(unittest.TestCase):
    ARBOLES = {p.name: ast.parse(p.read_text(encoding="utf-8")) for p in sorted(AQUI.glob("*.py"))
               if not p.name.startswith("test_") and p.name != "sinteticos.py"}

    def test_cada_texto_esta_en_los_dos_idiomas_y_ensena_lo_mismo(self):
        pares = [(f, x) for f, arbol in self.ARBOLES.items() for x in ast.walk(arbol)
                 if isinstance(x, ast.Call) and getattr(x.func, "id", "") == "di"
                 and any(isinstance(y, ast.Constant) for y in ast.walk(x.args[0]))]
        self.assertGreater(len(pares), 150)
        for fichero, x in pares:
            with self.subTest(f"{fichero}:{x.lineno}"):
                ingles, castellano = x.args
                self.assertNotEqual(ast.unparse(ingles), ast.unparse(castellano))
                self.assertEqual(datos(ingles), datos(castellano))
        for ingles, castellano in partes.QUE_PASO.values():
            self.assertTrue(ingles and castellano and ingles != castellano)

    def test_en_una_ventana_las_lineas_largas_se_parten_por_palabras(self):
        largo = "WHAT TO CHECK\n  1. " + "word " * 30 + "end"
        self.assertEqual(idioma.a_lo_ancho(largo), largo)  # a file or another program
        with unittest.mock.patch("sys.stdout.isatty", return_value=True, create=True), \
                unittest.mock.patch("shutil.get_terminal_size", return_value=os.terminal_size((60, 24))):
            lineas = idioma.a_lo_ancho(largo).split("\n")
        self.assertTrue(len(lineas) > 3 and all(len(x) <= 60 for x in lineas), lineas)
        self.assertEqual(" ".join(" ".join(lineas).split()), " ".join(largo.split()))
        self.assertTrue(all(x.startswith("    word") or x.strip() == "end" for x in lineas[2:]), lineas)

    def test_ningun_texto_castellano_se_dice_sin_su_ingles(self):
        for fichero, arbol in self.ARBOLES.items():
            for texto in textos(arbol):
                if " " in texto or not texto.isascii():  # a single word is a key of a file, not something it says
                    with self.subTest(f"{fichero}: {texto}"):
                        self.assertIsNone(CASTELLANO.search(re.sub(r"%-?\w", "", texto)))  # but for dates: %d %b %Y


class Idioma(unittest.TestCase):
    def setUp(self):
        idioma._del_mac.cache_clear()
        self.addCleanup(idioma._del_mac.cache_clear)

    def test_habla_como_el_mac(self):
        for lista, lang, sale in (('(\n    "es-ES",\n    en\n)\n', "", "es"),
                                  ('(\n    "en-US",\n    "es-US"\n)\n', "es_ES.UTF-8", "en"),
                                  ('(\n    "zh-Hans-US",\n    "ca-ES",\n    "es-419"\n)\n', "", "es"),
                                  ('(\n    "fr-FR"\n)\n', "", "en"), ("", "es_ES.UTF-8", "es"), ("", "C.UTF-8", "en"), ("", "", "en")):
            idioma._del_mac.cache_clear()
            dicho = subprocess.CompletedProcess([], 0, stdout=lista)
            with self.subTest(lista + lang), unittest.mock.patch.object(subprocess, "run", return_value=dicho), \
                    unittest.mock.patch.dict("os.environ", {"LC_ALL": "", "LANG": lang}):
                self.assertEqual(idioma._del_mac(), sale)
        idioma._del_mac.cache_clear()
        with unittest.mock.patch.object(subprocess, "run", side_effect=FileNotFoundError), \
                unittest.mock.patch.dict("os.environ", {"LC_ALL": "", "LANG": ""}):
            self.assertEqual(idioma._del_mac(), "en")


class EnIngles(ConCarpeta):
    """A whole shoot with --lang en: two cards copied, one folder looked at, and a report with something of everything."""

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.addClassCleanup(idioma.elegir, None)
        cls.shoot, mundo, tramos = cls.d / "Show", voz(40, 71), {}
        for x, desde, n, mas in (("A", 1.0, 500, {}), ("B", 2.5, 700, {"ruido": 0.2}), ("C", 1.4, 600, {})):
            oido = oir(voz(40, 72) if x == "C" else mundo, desde, n / 25, **mas)
            clip(cls.d / f"card-{x}" / "DCIM" / "DJI_001" / f"DJI_{x}_0001.MP4", oido, n, serie=f"S-{x}", codigo=codigo(36000 + desde),
                 creado=en(desde))
            tramos[x] = [{"inicio": iso(desde), "fin": iso(desde + n / 25)}]
        clip(cls.d / "card-A" / "DCIM" / "DJI_001" / "DJI_A_0002.MP4", oir(mundo, 26.0, 13), 325, serie="S-A", codigo=codigo(36026),
             creado=en(26))
        tramos["A"].append({"inicio": iso(26), "fin": iso(39)})
        (cls.d / "card-B" / "NOTES.TXT").write_text("x")
        cls.dicho = []
        for x in "ABC":
            with unittest.mock.patch("volcar.es_interno", return_value=False):
                cls.dicho.append(ejecutar("copy", cls.d / f"card-{x}", cls.shoot, "--letters", x, "--lang", "en"))
        (cls.shoot / "Cam-C" / "DJI_001" / "broken.MP4").write_bytes(b"x")
        (cls.shoot / "log.json").write_text(json.dumps({"formato": "multiview-take-log", "version": 1, "tomas": [
            {"numero": 1, "inicio": iso(1), "fin": iso(39), "marcas": [{"hora": iso(9), "nota": "Second song"}],
             "camaras": [{"letra": x, "nombre": f"Osmo-{x}", "guardado_bytes": 5_000_000_000 if x == "B" else 1, "tramos": t}
                         for x, t in tramos.items()],
             "incidencias": [{"hora": iso(21), "letra": "A", "tipo": t, "texto": ""} for t in partes.QUE_PASO]},
            {"numero": 2, "inicio": iso(9000), "camaras": [{"letra": "B", "nombre": "Osmo-B", "tramos": [
                {"inicio": iso(9000), "fin": iso(9900)}]}]}]}))
        cls.dicho.append(ejecutar("--lang", "en", "look", cls.shoot))
        cls.dicho.append(ejecutar("line-up", cls.shoot, "--out", cls.d / "result", "--lang", "en"))
        cls.dicho.append(ejecutar("look", cls.d / "result", "--lang", "en"))

    def test_no_se_escapa_nada_en_castellano(self):
        self.assertEqual([r for r, _ in self.dicho], [0, 0, 0, 0, 0, 1], self.dicho)
        self.assertEqual(sorted(p.name for p in (self.d / "result").iterdir()), ["REPORT.txt", "Show.fcpxml", "desfases.json"])
        informe = (self.d / "result" / "REPORT.txt").read_text()
        xml = (self.d / "result" / "Show.fcpxml").read_text()
        nombres = "\n".join(re.findall(r'(?:name|value)="([^"]*)"', xml))
        for linea in "\n".join([*(t for _, t in self.dicho), informe, nombres]).replace(str(self.d), "").splitlines():
            with self.subTest(linea):
                self.assertIsNone(CASTELLANO.search(linea))
        consola = self.dicho[4][1]
        self.assertIn(informe.split("\nTAKE ")[0].strip(), consola)
        for dice in ("A · Osmo-A · folder Cam-A · safe to wipe: its take in the take log is here and checked, 0.",
                     "B · Osmo-B · folder Cam-B · DO NOT WIPE: take 1 took 5.0 GB on the card", "DOUBTFUL · take 1 · C · DJI_C_0001.MP4: "):
            self.assertIn(dice, consola)
        for dice in ("Mark 1 · Second song", "B · no picture for 0:08.5", "C · DOUBTFUL", "Take 1 · to edit"):
            self.assertIn(dice, nombres)
        self.assertIn("NOTE: outside its DCIM folder the card has 1 more file, not copied: NOTES.TXT.", self.dicho[1][1])

    def test_lo_que_leen_otros_programas_no_cambia(self):
        j = json.loads((self.d / "result" / "desfases.json").read_text())
        self.assertEqual({f["estado"] for t in j["tomas"] for f in t["ficheros"]}, {"SEGURO", "DUDOSO"})
        self.assertEqual(j["tomas"][0]["ficheros"][0]["metodo"], "it is the reference of the take")

    def test_los_nombres_de_antes_siguen_valiendo(self):
        self.assertEqual(ejecutar("mirar", self.shoot), ejecutar("look", self.shoot, "--lang", "es"))
        self.assertIn(" · letra A · ", ejecutar("mirar", self.shoot)[1])

    def test_un_rodaje_empezado_en_castellano_sigue_en_su_carpeta(self):
        foto = self.d / "photos" / "DCIM" / "a.JPG"
        foto.parent.mkdir(parents=True)
        foto.write_bytes(b"a")
        with unittest.mock.patch("volcar.es_interno", return_value=False):
            for nombre, lengua in (("a", "es"), ("b", "en")):
                (foto.parent / f"{nombre}.JPG").write_bytes(nombre.encode())
                ejecutar("copy", self.d / "photos", self.d / "both", "--lang", lengua)
        self.assertEqual(sorted(p.name for p in (self.d / "both").glob("*/*")), ["a.JPG", "b.JPG"])
        self.assertEqual([p.name for p in (self.d / "both").iterdir() if p.is_dir()], ["Sin-identificar"])


if __name__ == "__main__":
    unittest.main()
