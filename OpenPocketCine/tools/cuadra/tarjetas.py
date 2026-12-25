"""Whether each camera's card may be emptied. It only says yes when everything adds up: a wrong yes loses a take."""

import datetime
import json
import re
from itertools import groupby
from pathlib import Path

from idioma import di
from inventario import Grabacion, coma
from volcar import LISTA

ENTERO = 0.85  # the card also counts the low-resolution copy, which may not be here


def _suyos(ruta: Path) -> list[Path]:
    """A clip and what the camera wrote with it under the same name: the low-resolution copy, the sound."""
    return [p for p in ruta.parent.iterdir()
            if p.stem == ruta.stem and p.is_file() and not p.name.startswith(".")]


def copiado(g: Grabacion) -> int:
    """Bytes here of one recording, with its companions."""
    return sum(p.stat().st_size for p in {p for t in g.trozos for p in _suyos(t.ruta)})


def _comprobados(carpeta: Path) -> dict[str, int]:
    """Clips that `copy` copied and read back, with their size."""
    try:
        d = json.loads((carpeta / LISTA).read_text(encoding="utf-8"))
        return {k: v["bytes"] for k, v in d["ficheros"].items() if v["sha256"]}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return {}


def _gb(x: float) -> str:
    return f"{coma(x / 1e9, 1)} GB" if x >= 1e8 else f"{coma(x / 1e6, 1)} MB"


def _hasta_donde(el_parte) -> str:
    """The take log may be of half the night: this says up to which take it counts."""
    hasta = ""
    if el_parte.tomas:
        n, (inicio, _) = max(el_parte.tomas.items(), key=lambda x: x[1][0])
        empezo = datetime.datetime.fromtimestamp(inicio)
        hasta = di(f", up to take {n}, which started at {empezo:%H:%M}", f", hasta la {n}, de las {empezo:%H:%M}")
    return di(f"This counts the takes in the take log{hasta}. Anything recorded later, or without the app, has not been looked "
              "at: copy it before you wipe.",
              f"Cuento las tomas del parte{hasta}. Lo que grabaras después, o sin la app, no lo he mirado: cópialo antes de "
              "vaciar.")


def se_puede_vaciar(el_parte, grabs: dict[str, list[Grabacion]], letras: dict[str, str], malos: list[tuple[str, str]],
                    carpeta: Path, dudosas: frozenset[str] | set[str] = frozenset()) -> list[str]:
    """One line per camera of the take log. Nothing if the take log brings no sizes: an older app wrote it.

    The letter is the one it had on the iPhone, so its name and its folder go with it. `dudosas`: letters that may be
    another camera's.
    """
    if not el_parte.guardado:
        return []
    comprobados = _comprobados(carpeta)
    de = {letra: lista for clave, lista in grabs.items() if (letra := letras.get(clave))}
    sitios = {letra: {t.ruta.relative_to(carpeta).parent for g in lista for t in g.trozos} for letra, lista in de.items()}
    con_video = {t.toma for t in el_parte.tramos if t.grab}
    lineas = []
    sin_saber = {x: nombre for (_, x), nombre in el_parte.sin_saber.items()}
    for letra in sorted({*el_parte.letras(), *sin_saber}):
        carpetas = sorted({p.parts[0] for p in sitios.get(letra, ()) if p.parts})
        quien = " · ".join(filter(None, (letra, el_parte.nombre(letra) or sin_saber.get(letra),
                                         f"{di('folder', 'carpeta')} {', '.join(carpetas)}" if carpetas else "")))
        if letra not in de:
            lineas.append(f"{quien} · " + di("DO NOT WIPE: none of its clips are in this folder.",
                                             "NO vaciar: en esta carpeta no hay ningún vídeo suyo."))
            continue
        peros, total, tomas = [], 0, 0
        rotos = [n for n, _ in malos if Path(n).parent in sitios[letra]
                 or not any(Path(n).parent in s for s in sitios.values())]
        if rotos:
            peros.append(f"{di('cannot read', 'no puedo leer')} {', '.join(Path(n).name for n in rotos[:3])}"
                         f"{'…' if len(rotos) > 3 else ''}")
        suyos = sorted((t for t in el_parte.tramos if t.letra == letra), key=lambda t: t.toma)
        for toma, grupo in groupby(suyos, key=lambda t: t.toma):
            tramos, tomas = list(grupo), tomas + 1
            aqui = sum(copiado(g) for g in {id(t.grab): t.grab for t in tramos if t.grab}.values())
            total += aqui
            guardado = el_parte.guardado.get((toma, letra))
            if toma not in con_video:
                peros.append(di(f"take {toma} is not in this folder", f"la toma {toma} no está en esta carpeta"))
            elif sin := sum(t.grab is None for t in tramos):
                peros.append(di(f"{'one clip' if sin == 1 else f'{sin} clips'} of take {toma} {'is' if sin == 1 else 'are'} missing",
                                f"de la toma {toma} {'falta un vídeo' if sin == 1 else f'faltan {sin} vídeos'}"))
            elif guardado is None and any(t.fin is None for t in tramos):
                peros.append(di(f"the iPhone never knew the size or the length of take {toma}",
                                f"de la toma {toma} el iPhone no supo ni lo que ocupó ni lo que duró"))
            elif guardado is not None and aqui < ENTERO * guardado:
                peros.append(di(f"take {toma} took {_gb(guardado)} on the card and there is {_gb(aqui)} here",
                                f"en la toma {toma} guardó {_gb(guardado)} y aquí hay {_gb(aqui)}"))
        peros += [di(f"it stopped answering in take {n} and may have recorded", f"en la toma {n} dejó de contestar y no sé si grabó")
                  for n, x in sorted(el_parte.sin_saber) if x == letra]
        sin_comprobar = [t for g in de[letra] for t in g.trozos
                         if comprobados.get(str(t.ruta.relative_to(carpeta))) != t.bytes]
        ajenas = [m[1] for p in carpetas if (m := re.fullmatch(r"Cam-([A-Z])", p)) and m[1] != letra]
        if ajenas or letra in dudosas:
            peros.append(di("check first which camera it is: ", "confirma antes qué cámara es: ") + (
                di(f"it was {letra} on the iPhone and it is in the folder of {ajenas[0]}",
                   f"en el iPhone era la {letra} y está en la carpeta de la {ajenas[0]}") if ajenas
                else di("its letter is not certain", "su letra no es segura"))
                + ("" if peros or sin_comprobar else di(". The rest is fine", ". Lo demás está bien")))
        if peros:
            lineas.append(f"{quien} · {di('DO NOT WIPE', 'NO vaciar')}: {'; '.join(peros)}.")
        elif sin_comprobar:
            lineas.append(f"{quien} · " + di(
                'DO NOT WIPE yet: everything is here, but Cuadra has not checked that copy. Plug the camera in and run "copy" into '
                "this folder: what is already identical is not copied again.",
                "NO vaciar todavía: está todo, pero esa copia no la he comprobado yo. Enchufa la cámara y lanza «volcar» hacia "
                "esta carpeta: lo que sea idéntico no lo copia otra vez."))
        else:
            lineas.append(f"{quien} · " + di(
                f"safe to wipe: its {'take' if tomas == 1 else f'{tomas} takes'} in the take log {'is' if tomas == 1 else 'are'} "
                f"here and checked, {_gb(total)}.",
                f"se puede vaciar: {'su toma' if tomas == 1 else f'sus {tomas} tomas'} del parte {'está' if tomas == 1 else 'están'} "
                f"aquí y {'comprobada' if tomas == 1 else 'comprobadas'}, {_gb(total)}."))
    return [*lineas, _hasta_donde(el_parte)]
