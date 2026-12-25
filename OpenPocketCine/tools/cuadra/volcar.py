"""Copies a camera's card and proves the copy is identical. There is no code here that deletes or overwrites a clip."""

import contextlib
import datetime
import fcntl
import hashlib
import json
import os
import shutil
import string
import sys
from pathlib import Path

from camaras import Camaras, hay_terminal, leer_letras, preguntar_en_terminal
from idioma import di
from inventario import VIDEO, Grabacion, coma, leer_trozo

BLOQUE = 8 << 20
MUESTRA = 1 << 20
RESERVA_INTERNO = 150e9  # nothing is written to the Mac's own disk if it would be left with less than this
RESERVA = 5e9
LISTA = "volcado.json"
HUELLAS = "HUELLAS.sha256"


class Parada(Exception):
    """Something the operator has to know; the copy stops cleanly."""


def libre(ruta: Path) -> float:
    return shutil.disk_usage(ruta).free


def es_interno(ruta: Path) -> bool:
    return os.stat(ruta).st_dev in {os.stat(p).st_dev for p in ("/", str(Path.home()))}


def comprobar_sitio(destino: Path, falta: int) -> None:
    padre = destino
    while not padre.exists():
        padre = padre.parent
    queda = libre(padre) - falta
    if es_interno(padre) and (queda < RESERVA_INTERNO):
        quedaria, minimo = coma(max(queda, 0) / 1e9, 0), coma(RESERVA_INTERNO / 1e9, 0)
        raise Parada(di(f"Nothing is copied to the internal disk: it would be left with {quedaria} GB free and the minimum is "
                        f"{minimo}. Choose an external disk or a network one (something inside /Volumes).",
                        f"No copio en el disco interno: se quedaría con {quedaria} GB libres y el mínimo "
                        f"son {minimo}. Elige un disco externo o uno de red (algo dentro de /Volumes)."))
    if queda < RESERVA:
        hacen, hay = coma(falta / 1e9, 1), coma(libre(padre) / 1e9, 1)
        raise Parada(di(f"It does not fit: it needs {hacen} GB and the destination has {hay} GB free.",
                        f"No cabe: hacen falta {hacen} GB y en el destino hay {hay} GB libres."))


def _sin_cache(fd: int) -> None:
    """So that reading back tests the disk and not the memory."""
    if sys.platform == "darwin":
        fcntl.fcntl(fd, getattr(fcntl, "F_NOCACHE", 48), 1)


def huella(ruta: Path) -> str:
    h = hashlib.sha256()
    with open(ruta, "rb", buffering=0) as f:
        _sin_cache(f.fileno())
        while b := f.read(BLOQUE):
            h.update(b)
    return h.hexdigest()


def muestra(ruta: Path) -> str:
    """Fingerprint of the size and three stretches. Name, size and date are not enough to say two files are the same:
    two wireless mics started together write the same three."""
    tam = ruta.stat().st_size
    h = hashlib.sha256(str(tam).encode())
    with open(ruta, "rb", buffering=0) as f:
        for sitio in (0, max(0, tam // 2 - MUESTRA // 2), max(0, tam - MUESTRA)):
            f.seek(sitio)
            h.update(f.read(MUESTRA))
    return h.hexdigest()[:32]


@contextlib.contextmanager
def _turno(ruta: Path, aviso: str = ""):
    """One copy at a time on this. Without a message it waits; with one it stops and says so."""
    fd = os.open(ruta, os.O_RDONLY)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | (fcntl.LOCK_NB if aviso else 0))
        except BlockingIOError as e:
            raise Parada(aviso) from e
        except OSError:
            pass  # some network disks have no locks
        yield
    finally:
        os.close(fd)


def copiar(origen: Path, destino: Path, avance=lambda n: None) -> str:
    """Temporary name, sha256 of what is read, read back, and only then the final name. Returns the sha256."""
    tmp = destino.with_name(destino.name + ".parcial")
    os.close(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o644))  # a link could lead to somebody's original
    with _turno(tmp, di(f"Another copy is already writing {destino.name}. Wait until it ends and run this again.",
                        f"Ya hay otra copia escribiendo {destino.name}. Espera a que acabe y repite la orden.")):
        return _copiar(origen, tmp, destino, avance)


def _copiar(origen: Path, tmp: Path, destino: Path, avance) -> str:
    antes = origen.stat()
    h = hashlib.sha256()
    with open(origen, "rb", buffering=0) as fo, open(tmp, "wb", buffering=0) as fd:
        _sin_cache(fd.fileno())
        while b := fo.read(BLOQUE):
            h.update(b)
            vista = memoryview(b)
            while vista:
                vista = vista[fd.write(vista):]
            avance(len(b))
        os.fsync(fd.fileno())
    ahora = origen.stat()
    if (antes.st_size, antes.st_mtime_ns) != (ahora.st_size, ahora.st_mtime_ns):
        raise Parada(di(f"{origen.name} changed while it was being copied. Is the camera still recording?",
                        f"{origen.name} ha cambiado mientras lo copiaba. ¿La cámara sigue grabando?"))
    if tmp.stat().st_size != antes.st_size or huella(tmp) != h.hexdigest():
        raise OSError(di(f"the copy of {origen.name} is not identical to the original",
                         f"la copia de {origen.name} no es idéntica al original"))
    if destino.exists():
        raise Parada(di(f"{destino} appeared during the copy, and it is not written over.",
                        f"{destino} ha aparecido mientras copiaba; no lo piso."))
    os.utime(tmp, ns=(antes.st_atime_ns, antes.st_mtime_ns))
    os.rename(tmp, destino)
    return h.hexdigest()


def _ficheros(origen: Path) -> list[Path]:
    raices = sorted(p for g in ("DCIM", "*/DCIM") for p in origen.glob(g) if p.is_dir()) or [origen]
    return sorted({p for r in raices for p in r.rglob("*")
                   if p.is_file() and not p.is_symlink() and not p.name.endswith(".parcial")
                   and not any(x.startswith((".", "$")) for x in p.relative_to(origen).parts)})


def _fuera(origen: Path, ficheros: list[Path]) -> list[str]:
    """What the card has outside DCIM, which is not copied."""
    if not any("DCIM" in p.relative_to(origen).parts for p in ficheros):
        return []
    return sorted(str(p.relative_to(origen)) for p in origen.rglob("*") if p.is_file() and not p.is_symlink()
                  and "DCIM" not in p.relative_to(origen).parts
                  and not any(x.startswith((".", "$")) or x == "System Volume Information"
                              for x in p.relative_to(origen).parts))


def _dentro(hijo: Path, padre: Path) -> bool:
    """By what the disk says, not by how the path is written: there are links, and capitals do not count."""
    hijo = hijo.resolve()
    return padre.exists() and any(p.exists() and os.path.samefile(p, padre) for p in (hijo, *hijo.parents))


def _en_la_tarjeta(destino: Path, origen: Path) -> bool:
    """Whether the destination is on the card itself, even outside what is being copied."""
    disco = next((p for p in (origen, *origen.parents) if os.path.ismount(p)), Path("/"))
    sitio = next(p for p in (destino, *destino.parents) if p.exists())
    return (disco / "DCIM").is_dir() and os.stat(sitio).st_dev == os.stat(disco).st_dev


def _repartir(ficheros: list[Path], memoria: Camaras) -> tuple[dict[Path, str], dict[str, list[Grabacion]]]:
    """Camera of every file: by the serial number inside the video; photos and proxies go with their neighbours."""
    clave, ejemplo = {}, {}
    for p in ficheros:
        if p.suffix.lower() in VIDEO:
            t, _ = leer_trozo(p, memoria.huella)
            if t and t.con_serie:
                clave[p] = t.clave
                ejemplo.setdefault(t.clave, [Grabacion([t], [0.0])])
    por_raiz = {(p.parent, p.stem): c for p, c in clave.items()}
    cuentas = sorted(ejemplo, key=lambda c: -sum(x == c for x in clave.values()))
    for p in ficheros:
        clave.setdefault(p, por_raiz.get((p.parent, p.stem), cuentas[0] if cuentas else ""))
    return clave, ejemplo


def _de_otra(carpeta: Path, clave: str, memoria: Camaras) -> bool:
    """Whether this folder already has the videos of another camera."""
    for p in sorted(carpeta.rglob("*")) if carpeta.is_dir() else []:
        if p.suffix.lower() in VIDEO and not p.name.startswith("."):
            t, _ = leer_trozo(p, memoria.huella)
            if t and t.con_serie:
                return t.clave != clave
    return False


def _nombre_de_carpeta(destino: Path, ingles: str, castellano: str) -> str:
    """A shoot that began in one language goes on in it: the same camera is never copied to two folders."""
    return next((x for x in (castellano, ingles) if (destino / x).exists()), di(ingles, castellano))


def _carpetas(ejemplo: dict, memoria: Camaras, letras: str | None, destino: Path, decir) -> dict[str, str]:
    nombres = {"": _nombre_de_carpeta(destino, "Unidentified", "Sin-identificar")}
    if letras and not ejemplo:  # only photos or sound: nothing inside says the camera, but the operator does
        nombres[""] = f"Cam-{leer_letras(letras, 1)[0]}"
    dadas = dict(zip(ejemplo, leer_letras(letras, len(ejemplo)))) if letras and ejemplo else {}
    for i, (c, g) in enumerate(ejemplo.items()):
        sin_letra = _nombre_de_carpeta(destino, f"Cam-no-letter-{c[:4]}", f"Cam-sin-letra-{c[:4]}")
        letra = dadas.get(c) or memoria.letra(c)
        if not letra and hay_terminal() and not (destino / sin_letra).exists():
            ocupadas = {v.get("letra") for v in memoria.datos["camaras"].values()} | {n[-1] for n in nombres.values()}
            propuesta = next((x for x in string.ascii_uppercase if x not in ocupadas), "A")
            while not letra or letra not in string.ascii_uppercase or f"Cam-{letra}" in nombres.values():
                letra = (preguntar_en_terminal(i, c, g, propuesta) or propuesta).strip().upper()[:1]
        nombres[c] = f"Cam-{letra}" if letra else sin_letra
        if letra and _de_otra(destino / nombres[c], c, memoria):
            raise Parada(di(f"In {destino.name}, the folder {nombres[c]} already has the clips of another camera. Did you repeat "
                            "the letter of the last one? Run this again with the letter of this camera.",
                            f"En {destino.name}, la carpeta {nombres[c]} ya tiene los vídeos de otra cámara. ¿Has repetido la "
                            "letra de la anterior? Lanza la orden otra vez con la letra de esta."))
        if letra:
            for v in memoria.datos["camaras"].values():
                if v.get("letra") == letra:
                    v.pop("letra")
            memoria.apuntar(c, letra=letra, modelo=g[0].trozos[0].modelo)
        if (destino / sin_letra).exists() and nombres[c] != sin_letra:  # started before it had a letter: same folder
            decir(di(f"This camera already had the folder {sin_letra} here, so the copy goes on in it. The letter {letra} is noted.",
                     f"Esta cámara ya tenía aquí la carpeta {sin_letra}: sigo en ella. La letra {letra} queda apuntada."))
            nombres[c] = sin_letra
    memoria.guardar()  # keeps the salt too, so that the folder is the same next time
    return nombres


def _nombres(d: Path):
    """The name, and the ones to use when there is something else under it: never on top."""
    yield d
    for n in range(2, 1000):
        yield d.with_name(f"{d.stem} ({n}){d.suffix}")


def _leer_lista(destino: Path) -> dict:
    """What earlier copies wrote down. If it is broken or somebody else's, it is put aside and everything is compared again."""
    ruta = destino / LISTA
    if not ruta.exists():
        return {}
    try:
        d = json.loads(ruta.read_text(encoding="utf-8"))
        if d["formato"] == "multiview-offload":
            return {k: v for k, v in d["ficheros"].items() if v["sha256"] and v["bytes"] >= 0}
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    os.rename(ruta, next(p for p in _nombres(destino / "volcado-ilegible.json") if not p.exists()))
    return {}


def _guardar(destino: Path, nuevos: dict) -> None:
    """Adds to the list and to the fingerprints what this copy has done, keeping what others wrote there."""
    def escribir(nombre: str, texto: str) -> None:
        tmp = destino / f"{nombre}.{os.getpid()}.tmp"
        tmp.write_text(texto, encoding="utf-8")
        os.replace(tmp, destino / nombre)

    with _turno(destino):
        hechos = _leer_lista(destino) | nuevos
        escribir(LISTA, json.dumps({"formato": "multiview-offload", "version": 1, "ficheros": hechos},
                                   ensure_ascii=False, indent=1))
        ruta = destino / HUELLAS
        ajenas = [x for x in ruta.read_text(encoding="utf-8", errors="replace").splitlines()
                  if x.strip() and x.split("  ", 1)[-1] not in hechos] if ruta.exists() else []
        escribir(HUELLAS, "\n".join([*ajenas, *(f"{v['sha256']}  {k}" for k, v in sorted(hechos.items()))]) + "\n")


def volcar(origen: Path, destino: Path, memoria: Camaras, letras: str | None = None, decir=print) -> bool:
    """True if everything in the source is in the destination, identical."""
    origen, destino = origen.resolve(), destino.resolve()
    if not origen.is_dir():
        raise Parada(di(f"Cannot find {origen}. Is the camera plugged in?", f"No encuentro {origen}. ¿Está enchufada la cámara?"))
    if destino.parts[:2] == ("/", "Volumes") and not os.path.ismount(Path(*destino.parts[:3])):
        disco = destino.parts[2] if len(destino.parts) > 2 else ""
        raise Parada(di(f"The disk {disco} is not connected.", f"El disco {disco} no está enchufado."))
    if _dentro(destino, origen) or _en_la_tarjeta(destino, origen):
        raise Parada(di("The destination is inside the card (or the folder) that you want to copy.",
                        "El destino está dentro de la tarjeta (o de la carpeta) que quieres copiar."))
    if _dentro(origen, destino):
        raise Parada(di("What you want to copy is already inside the destination. Give the card first and the shoot second.",
                        "Lo que quieres copiar ya está dentro del destino. Pon primero la tarjeta y después el rodaje."))
    ficheros = _ficheros(origen)
    if not ficheros:
        raise Parada(di(f"There is nothing to copy in {origen}.", f"En {origen} no hay nada que copiar."))
    clave, ejemplo = _repartir(ficheros, memoria)
    fuera = _fuera(origen, ficheros)
    nombres = _carpetas(ejemplo, memoria, letras, destino, decir)
    hechos, nuevos = _leer_lista(destino), {}
    plan, ya = [], 0
    for p in ficheros:
        rel = p.relative_to(origen)
        partes = rel.parts[rel.parts.index("DCIM") + 1:] if "DCIM" in rel.parts else rel.parts
        d = destino.joinpath(nombres[clave[p]], *partes)
        st = p.stat()
        iguales = [c for c in _nombres(d) if (nota := hechos.get(str(c.relative_to(destino)))) and c.exists()
                   and (nota["bytes"], nota.get("fecha")) == (st.st_size, st.st_mtime_ns // 10 ** 9)]
        if iguales and (suya := muestra(p)) and any(muestra(c) == suya for c in iguales):
            ya += 1
        else:
            plan.append((p, d, st.st_size))
    for d in {d.parent for _, d, _ in plan}:
        if _dentro(d, origen):
            raise Parada(di(f"{d} leads back to the card itself. Remove that link or choose another folder.",
                            f"{d} lleva a la propia tarjeta. Quita ese enlace o elige otra carpeta."))
    falta = sum(b for _, d, b in plan if not d.exists() or d.stat().st_size != b)
    if plan:
        comprobar_sitio(destino, falta)
        destino.mkdir(parents=True, exist_ok=True)
    gb = coma(falta / 1e9, 1)
    decir(di(f"{len(ficheros)} file{'s' if len(ficheros) != 1 else ''} on the camera; {ya} already copied and checked; "
             f"{len(plan)} to go ({gb} GB).",
             f"{len(ficheros)} ficheros en la cámara; {ya} ya estaban copiados y comprobados; faltan {len(plan)} ({gb} GB)."))

    malos, llevo = [], 0
    for i, (p, d, tam) in enumerate(plan, 1):
        decir(f"  {i} {di('of', 'de')} {len(plan)}  {d.relative_to(destino)}  {coma(tam / 1e9, 2)} GB")
        try:
            d.parent.mkdir(parents=True, exist_ok=True)
            propia = huella(p) if d.exists() else ""
            for c in _nombres(d):
                if not c.exists():
                    h = copiar(p, c)
                    break
                if c.stat().st_size == tam and huella(c) == propia:  # copied by hand, or the list was lost
                    h = propia
                    break
            if c != d:
                decir(di(f"     There was a different file with that name: this one is kept as {c.name}",
                         f"     Ya había otro distinto con ese nombre: este se queda como {c.name}"))
                d = c
        except OSError as e:
            if not destino.exists() or not origen.exists():
                raise Parada(di("A disk has been disconnected. Connect it and run the same command: it carries on from there.",
                                "Se ha desconectado un disco. Vuelve a enchufarlo y repite la misma orden: sigue donde iba.")) from e
            malos.append(p.name)
            decir(f"     {di('FAILED', 'MAL')}: {e}")
            continue
        llevo += tam
        st = p.stat()
        nuevos[str(d.relative_to(destino))] = {
            "sha256": h, "bytes": st.st_size, "fecha": st.st_mtime_ns // 10 ** 9,
            "copiado": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}
        _guardar(destino, nuevos)
    cuales = f"{', '.join(fuera[:5])}{'…' if len(fuera) > 5 else ''}"
    aparte = di(f"\nNOTE: outside its DCIM folder the card has {len(fuera)} more file{'s' if len(fuera) != 1 else ''}, not copied: "
                f"{cuales}.",
                f"\nOJO: en la tarjeta hay {len(fuera)} ficheros fuera de la carpeta DCIM y no los he copiado: "
                f"{cuales}.") if fuera else ""
    if malos:
        decir(di(f"\nWARNING: {len(malos)} not copied properly: {', '.join(malos)}.\nDO NOT wipe the card. "
                 "Run this again; if it fails again, try another cable or another disk.",
                 f"\nATENCIÓN: {len(malos)} sin copiar bien: {', '.join(malos)}.\nNO borres la tarjeta. "
                 "Repite la orden; si vuelve a fallar, prueba con otro cable o con otro disco.") + aparte)
        return False
    quien = ", ".join(sorted({nombres[c] for c in clave.values()}))
    decir(di(f"\nEVERYTHING COPIED AND CHECKED: {quien}, {len(ficheros)} file{'s' if len(ficheros) != 1 else ''}. The copy is "
             "identical to the original.\nNothing is erased here: you wipe the card yourself, in the camera, when you want to.",
             f"\nTODO COPIADO Y COMPROBADO: {quien}, {len(ficheros)} ficheros. La copia es idéntica al original.\n"
             "Aquí no se borra nada: la tarjeta la vacías tú desde la cámara cuando quieras.") + aparte)
    return True
