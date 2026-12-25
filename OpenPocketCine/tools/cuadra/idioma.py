"""English or Spanish. Every text is written in both, side by side, at the place where it is said: di("Take", "Toma").

Spanish if the Mac is in Spanish and English if not. `--lang en|es` decides for one order and CUADRA_LANG for all of them.
What other programs read stays as it is in both: the keys of the JSON files, and SEGURO and DUDOSO inside them.
"""

import functools
import os
import re
import shutil
import subprocess
import sys
import textwrap

_dada = None  # what --lang said


def elegir(lengua) -> None:
    global _dada
    _dada = lengua


@functools.lru_cache(maxsize=None)
def _del_mac() -> str:
    """The first of the Mac's languages that is one of these two, which is how macOS chooses for an app."""
    try:
        lista = subprocess.run(["defaults", "read", "-g", "AppleLanguages"], capture_output=True, text=True, timeout=2,
                               check=False).stdout
    except (OSError, subprocess.SubprocessError):
        lista = ""
    lista = lista or os.environ.get("LC_ALL") or os.environ.get("LANG") or ""
    return next((x for x in re.findall(r"\b([a-z]{2,3})(?![a-z])", lista) if x in ("en", "es")), "en")


def di(ingles, castellano):
    """The one of the two that is spoken now."""
    pedida = _dada or (os.environ.get("CUADRA_LANG") or "")[:2].lower()  # es, ES or es_ES.UTF-8
    return castellano if (pedida if pedida in ("en", "es") else _del_mac()) == "es" else ingles


def a_lo_ancho(texto: str) -> str:
    """For a window: long lines go on below, broken between words. What goes to a file stays as it is."""
    if not sys.stdout.isatty():
        return texto
    ancho = max(40, shutil.get_terminal_size().columns)
    return "\n".join(textwrap.fill(x, ancho, subsequent_indent=" " * (len(x) - len(x.lstrip()) + 2), break_long_words=False,
                                   break_on_hyphens=False) if len(x) > ancho else x for x in texto.split("\n"))
