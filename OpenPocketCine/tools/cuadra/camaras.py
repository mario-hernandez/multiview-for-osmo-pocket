"""Remembers which camera is A, B or C. Keeps a salted fingerprint, never the serial number."""

import contextlib
import copy
import fcntl
import hashlib
import json
import os
import string
import sys
from pathlib import Path

from idioma import di


def fichero_por_defecto() -> Path:
    dado = os.environ.get("CUADRA_CAMARAS")
    return Path(dado) if dado else Path.home() / ".config" / "multiview-cuadra" / "camaras.json"


class Camaras:
    def __init__(self, fichero: Path | None = None):
        self.fichero = fichero or fichero_por_defecto()
        self.datos = self._en_disco() or {"version": 1, "sal": os.urandom(16).hex(), "camaras": {}}
        self._leidas = copy.deepcopy(self.datos["camaras"])

    def _en_disco(self) -> dict | None:
        try:
            d = json.loads(self.fichero.read_text(encoding="utf-8"))
            if isinstance(d["sal"], str) and isinstance(d["camaras"], dict):
                return d
        except FileNotFoundError:
            return None
        except (ValueError, KeyError, TypeError):
            pass
        raise SystemExit(di(f"The file that remembers the letters of the cameras is damaged: {self.fichero}\n"
                            "Move it somewhere else and run this again. You will only have to give the letters once more.",
                            f"El fichero que recuerda las letras de las cámaras está estropeado: {self.fichero}\n"
                            "Quítalo de ahí y repite. Solo tendrás que volver a decir las letras."))

    def huella(self, serie: str) -> str:
        return hashlib.sha256((self.datos["sal"] + serie).encode()).hexdigest()[:12]

    def letra(self, clave: str) -> str | None:
        return self.datos["camaras"].get(clave, {}).get("letra")

    def nombre_parte(self, clave: str) -> str | None:
        return self.datos["camaras"].get(clave, {}).get("nombre_parte")

    def apuntar(self, clave: str, **datos) -> None:
        self.datos["camaras"].setdefault(clave, {}).update({k: v for k, v in datos.items() if v})

    def estrenar(self) -> None:
        """First time ever: three copies started together have to share the salt, so the first one to arrive writes it."""
        if self.fichero.exists():
            return
        propio = Camaras(self.fichero.with_suffix(f".{os.getpid()}.nuevo"))
        propio.guardar()
        with contextlib.suppress(FileExistsError):
            os.link(propio.fichero, self.fichero)  # whole or not at all, and never on top
        propio.fichero.unlink()

    def guardar(self) -> None:
        """Writes only what this order has changed: another one may have learnt a letter meanwhile."""
        self.fichero.parent.mkdir(parents=True, exist_ok=True)
        turno = os.open(self.fichero.parent, os.O_RDONLY)
        try:
            fcntl.flock(turno, fcntl.LOCK_EX)
            disco = self._en_disco()
            if disco and disco["sal"] == self.datos["sal"]:
                disco["camaras"].update({c: v for c, v in self.datos["camaras"].items() if v != self._leidas.get(c)})
                self.datos = disco
            self._leidas = copy.deepcopy(self.datos["camaras"])
            tmp = self.fichero.with_suffix(f".{os.getpid()}.tmp")
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(self.datos, f, ensure_ascii=False, indent=1)
            os.replace(tmp, self.fichero)
        finally:
            os.close(turno)


def leer_letras(texto: str, n: int) -> list[str]:
    """A,C,B or 1=A,2=C,3=B, in the order in which "look" lists the cameras."""
    partes = [p.strip().upper() for p in texto.split(",") if p.strip()]
    if partes and all("=" in p for p in partes):
        pares = dict(p.split("=", 1) for p in partes)
        partes = [pares.get(str(i + 1), "") for i in range(n)]
    if len(partes) != n or len(set(partes)) != n or any(len(p) != 1 or p not in string.ascii_uppercase for p in partes):
        ejemplo = ",".join(string.ascii_uppercase[:n])
        raise SystemExit(di(f"--letters has to give {n} different letter{'s' if n != 1 else ''}, in the order in which \"look\" "
                            f"lists the cameras. For example: --letters {ejemplo}",
                            f"--letras tiene que dar {n} letras distintas, en el orden en que «mirar» enseña las cámaras. "
                            f"Por ejemplo: --letras {ejemplo}"))
    return partes


def repartir(grabs: dict, memoria: Camaras, letras: str | None, preguntar=None) -> tuple[dict[str, str], bool]:
    """Letter per camera and whether they are provisional (nobody has confirmed them)."""
    claves = list(grabs)
    if letras:
        dadas = dict(zip(claves, leer_letras(letras, len(claves))))
    else:
        dadas = {c: memoria.letra(c) for c in claves if memoria.letra(c)}
        if len(set(dadas.values())) < len(dadas):
            dadas = {}
        faltan = [c for c in claves if c not in dadas]
        if not faltan:
            return dadas, False
        libres = [x for x in string.ascii_uppercase if x not in dadas.values()]
        if preguntar is None:
            dadas.update(zip(faltan, libres))
            return dadas, True
        for c in faltan:
            i = claves.index(c)
            while True:
                r = (preguntar(i, c, grabs[c], libres[0]) or libres[0]).strip().upper()
                if r in libres:
                    break
                print(di("  That letter is not valid or is already taken. Free: ",
                         "  Esa letra no vale o ya está usada. Libres: ") + ", ".join(libres[:6]))
            dadas[c] = r
            libres.remove(r)
    for c, letra in dadas.items():
        if c.startswith("carpeta:"):
            continue
        for otra, v in memoria.datos["camaras"].items():  # one letter, one camera
            if otra != c and v.get("letra") == letra:
                v.pop("letra")
        memoria.apuntar(c, letra=letra, modelo=grabs[c][0].trozos[0].modelo)
    memoria.guardar()
    return dadas, False


def preguntar_en_terminal(i: int, _clave: str, grabs: list, propuesta: str) -> str:
    t = grabs[0].trozos[0]
    print(di(f"\nCamera {i + 1}: {t.modelo}, lens {t.lente}. To see which one it is, open its first clip:",
             f"\nCámara {i + 1}: {t.modelo}, lente {t.lente}. Para reconocerla, abre su primer vídeo:"))
    print(f'  open "{t.ruta}"')
    return input(di(f"  Which letter does it get? [{propuesta}] ", f"  ¿Qué letra le pones? [{propuesta}] "))


def hay_terminal() -> bool:
    return sys.stdin.isatty() and sys.stdout.isatty()
