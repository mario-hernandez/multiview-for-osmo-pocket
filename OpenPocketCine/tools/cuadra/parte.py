"""Reads the take log the app writes (see pruebas/parte-v1.json). Unknown fields are ignored; a missing one means unknown."""

import datetime
import itertools
import json
import string
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from idioma import di
from inventario import Grabacion, codigo_a_fotogramas

INICIO_CERCA = 2.5  # seconds between the iPhone's note and the file
DURACION_CERCA = 4.0
MISMO_INICIO = 5.0  # the second note of one clip comes from the camera's own count, in whole seconds
DIAS_CERCA = 1.5  # a camera clock may be hours off; a take log of another day is another shoot
QUE_PASO = {
    "parada": ("stopped", "se paró"), "no_arranco": ("did not start", "no arrancó"),
    "sin_respuesta": ("stopped answering", "dejó de contestar"), "volvio": ("came back", "volvió"),
    "tarjeta": ("card almost full", "tarjeta casi llena"), "bateria": ("battery low", "batería baja"),
    "sin_sonido": ("no sound", "sin sonido"), "sin_datos": ("the iPhone was not looking", "el iPhone no miraba"),
    "no_llega": ("may not last", "puede no llegar"), "movida": ("moved", "se movió")}


def que_paso(tipo: str) -> str:
    return di(*QUE_PASO.get(tipo, (tipo, tipo)))


def hora(texto) -> float | None:
    try:
        return datetime.datetime.fromisoformat(str(texto).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


@dataclass
class Tramo:
    toma: int
    letra: str
    nombre: str
    inicio: float
    fin: float | None
    codigo: str | None
    motivo: str = "desconocido"
    grab: Grabacion | None = None


def _nombres_repetidos(tomas: list[dict]) -> set[str]:
    """Names two cameras share in some take: neither can be followed, not even where there is only one of them."""
    return {x for t in tomas for x, n in Counter(str(c.get("nombre") or "") for c in t.get("camaras") or []).items() if n > 1}


def _letras_fijas(camaras: list[dict], de: dict[str, str], repetidos: set[str]) -> dict[str, str]:
    """Letter in this take -> letter in the whole take log. On the iPhone it goes with the tile, and tiles get moved.

    `de`: name of each camera -> its letter, from the first take it is in.
    """
    fijas = {}
    for c in camaras:
        letra, nombre = str(c.get("letra")), str(c.get("nombre") or "")
        fija = letra
        if nombre and nombre not in repetidos:
            if nombre not in de:
                usadas = set(de.values())
                de[nombre] = letra if letra not in usadas else next(
                    (x for x in string.ascii_uppercase if x not in usadas), letra)
            fija = de[nombre]
        fijas[letra] = fija
    return fijas if len(set(fijas.values())) == len(fijas) else {}  # never two cameras of a take in one


def _sin_repetir(tramos: list[Tramo]) -> list[Tramo]:
    """A camera lost at the end of a take that comes back during the next is noted in both, with one start: one clip."""
    quedan: list[Tramo] = []
    for t in tramos:
        iguales = [u for u in quedan if u.nombre and u.nombre == t.nombre and u.toma != t.toma
                   and u.fin is None and abs(u.inicio - t.inicio) <= MISMO_INICIO]
        igual = min(iguales, key=lambda u: u.letra != t.letra, default=None)  # of two with one name, the one with its letter
        if igual is None:
            quedan.append(t)
        else:
            igual.fin, igual.motivo = t.fin, t.motivo
    return quedan


class Parte:
    def __init__(self, ruta: Path):
        d = json.loads(Path(ruta).read_text(encoding="utf-8"))
        if d.get("formato") != "multiview-take-log":
            raise ValueError(di("it is not a take log from Multiview", "no es un parte de Multiview"))
        self.ruta, self.avisos = Path(ruta), []
        if d.get("version") != 1:
            self.avisos.append(di(f"The take log is version {d.get('version')} and Cuadra knows version 1: it reads what it can.",
                                  f"El parte es de la versión {d.get('version')} y yo conozco la 1: leo lo que entiendo."))
        self.tramos: list[Tramo] = []
        self.marcas: list[tuple[float, str, int]] = []
        self.incidencias: list[tuple[float, str | None, str, str, int]] = []
        self.tomas: dict[int, tuple[float, float | None]] = {}
        self.guardado: dict[tuple[int, str], int] = {}  # bytes a take took from a card, by take and letter
        # Cameras that went quiet in a take before anybody saw them record: they may have. Take and letter -> name.
        self.sin_saber: dict[tuple[int, str], str] = {}
        tomas = d.get("tomas") or []
        de: dict[str, str] = {}
        repetidos = _nombres_repetidos(tomas)
        for i, t in enumerate(tomas, 1):
            n = t.get("numero") or i
            if (ini := hora(t.get("inicio"))) is not None:
                self.tomas[n] = (ini, hora(t.get("fin")))
            camaras = t.get("camaras") or []
            fijas = _letras_fijas(camaras, de, repetidos)
            calladas = {x.get("letra") for x in t.get("incidencias") or [] if x.get("tipo") == "sin_respuesta"}
            for c in camaras:
                letra = str(c.get("letra"))
                if isinstance(b := c.get("guardado_bytes"), int) and b >= 0:
                    self.guardado[n, fijas.get(letra, letra)] = b
                if letra in calladas and not c.get("tramos"):
                    self.sin_saber[n, fijas.get(letra, letra)] = str(c.get("nombre") or "")
                for tr in c.get("tramos") or []:
                    if (ini := hora(tr.get("inicio"))) is not None:
                        self.tramos.append(Tramo(n, fijas.get(letra, letra), str(c.get("nombre") or ""), ini,
                                                 hora(tr.get("fin")), tr.get("codigo_inicio"),
                                                 tr.get("fin_motivo") or "desconocido"))
            for x in t.get("incidencias") or []:
                if (h := hora(x.get("hora"))) is not None:
                    letra, texto = x.get("letra"), x.get("texto") or ""
                    fija = fijas.get(letra, letra)
                    if texto.startswith(f"{letra} · "):  # the app writes the letter in the text too
                        texto = f"{fija}{texto[len(str(letra)):]}"
                    self.incidencias.append((h, fija, x.get("tipo") or "?", texto, n))
            for m in t.get("marcas") or []:
                if (h := hora(m.get("hora"))) is not None:
                    self.marcas.append((h, m.get("nota") or "", n))
        self.tramos = _sin_repetir(self.tramos)
        self.marcas.sort()
        self.incidencias.sort(key=lambda x: x[0])

    def letras(self) -> list[str]:
        return sorted({t.letra for t in self.tramos})

    def nombre(self, letra: str) -> str:
        return next((t.nombre for t in self.tramos if t.letra == letra and t.nombre), "")


def _encaje(tramos: list[Tramo], grabs: list[Grabacion]) -> tuple[tuple, float | None, list, bool]:
    """Best way to lay one camera's files over one letter's notes: (score, clock shift, pairs, is it the only one)."""
    con_reloj = [g for g in grabs if g.reloj is not None]
    opciones = {}
    for g, t in itertools.product(con_reloj, tramos):
        s = t.inicio - g.reloj
        pares, coste, codigos = [], 0.0, 0
        libres = list(tramos)
        for h in con_reloj:
            cerca = [u for u in libres if abs(h.reloj + s - u.inicio) <= INICIO_CERCA
                     and (u.fin is None or abs(u.fin - u.inicio - h.dur) <= DURACION_CERCA)]
            if not cerca:
                continue
            u = min(cerca, key=lambda u: abs(h.reloj + s - u.inicio))
            libres.remove(u)
            pares.append((h, u))
            coste += abs(h.reloj + s - u.inicio) + (abs(u.fin - u.inicio - h.dur) if u.fin is not None else 0.5)
            codigos += _mismo_codigo(h, u)
        opciones[round(s)] = max(opciones.get(round(s), ((-1,), 0, [])),
                                 ((codigos, len(pares), -coste / max(1, len(pares))), s, pares), key=lambda x: x[0])
    if not opciones:
        return (0, 0, 0.0), None, [], False
    orden = sorted(opciones.values(), key=lambda x: x[0], reverse=True)
    nota, _, pares = orden[0]
    if not pares:
        return (0, 0, 0.0), None, [], False
    s = sum(u.inicio - h.reloj for h, u in pares) / len(pares)
    otras = [o for o in orden[1:] if abs(o[1] - s) > 5]
    unica = not otras or otras[0][0][:2] < nota[:2] or otras[0][0][2] < nota[2] - 1.0
    return nota, s, pares, unica


def _mismo_codigo(g: Grabacion, t: Tramo) -> bool:
    """Whether the code the camera sent the iPhone is the one written in the file."""
    primero = g.trozos[0]
    if not t.codigo or primero.codigo_f is None:
        return False
    try:
        f, _ = codigo_a_fotogramas(t.codigo, primero.codigo_fps)
    except ValueError:
        return False
    return abs(f - primero.codigo_f) <= 3 * primero.codigo_fps


def es_de_otro_dia(parte: Parte, grabs: dict[str, list[Grabacion]]) -> str:
    """Why this take log is not the one of these clips, or "". A camera whose clock was never set says nothing."""
    dias = [t.inicio for t in parte.tramos]
    fechas = [g.trozos[0].creado for lista in grabs.values() for g in lista if g.trozos[0].creado is not None]
    fechas = [f for f in fechas if f > 1.7e9]  # November 2023: before that, nobody has set the date
    if not dias or not fechas or min(abs(d - f) for d in dias for f in fechas) < DIAS_CERCA * 86400:
        return ""
    if any(_mismo_codigo(g, t) for lista in grabs.values() for g in lista for t in parte.tramos
           if t.fin is not None and abs(t.fin - t.inicio - g.dur) <= DURACION_CERCA):
        return ""
    del_parte, de_los_videos = (datetime.datetime.fromtimestamp(min(x)) for x in (dias, fechas))
    return di(f"is from {del_parte:%-d %b %Y} and the clips are dated {de_los_videos:%-d %b %Y}",
              f"es del {del_parte:%d/%m/%Y} y los vídeos llevan fecha del {de_los_videos:%d/%m/%Y}")


def quien_es_quien(parte: Parte, grabs: dict[str, list[Grabacion]]) -> dict[str, str]:
    """Letter of each camera if the take log settles it alone; empty if two answers are just as good."""
    claves, letras = list(grabs), parte.letras()
    if not claves or len(claves) > len(letras) or len(letras) > 6:
        return {}
    nota = {(c, x): _encaje([t for t in parte.tramos if t.letra == x], grabs[c])[0] for c in claves for x in letras}
    total = []
    for orden in itertools.permutations(letras, len(claves)):
        notas = [nota[c, x] for c, x in zip(claves, orden)]
        total.append((tuple(sum(v) for v in zip(*notas)), orden))
    total.sort(reverse=True)
    mejor = total[0]
    if mejor[0][1] < len(claves):
        return {}
    if len(total) > 1:
        otra = total[1]
        if otra[0][:2] == mejor[0][:2] and otra[0][2] > mejor[0][2] - 1.0:
            return {}
    return dict(zip(claves, mejor[1]))


def poner_hora(parte: Parte, grabs: dict[str, list[Grabacion]], letras: dict[str, str]) -> dict[int, float]:
    """iPhone time at which each recording starts, by id(recording). Only where there is a single answer."""
    horas = {}
    for clave, lista in grabs.items():
        tramos = [t for t in parte.tramos if t.letra == letras[clave]]
        _, s, pares, unica = _encaje(tramos, lista)
        if s is None:
            continue
        if not unica:
            parte.avisos.append(di(f"Camera {letras[clave]}: the take log fits its clips in more than one way, so none is chosen.",
                                   f"Cámara {letras[clave]}: el parte admite varias tomas para sus vídeos y no elijo."))
            continue
        for g, t in pares:
            t.grab = g
        for g in lista:
            if g.reloj is not None:
                horas[id(g)] = g.reloj + s
    return horas


def buscar_partes(carpeta: Path) -> list[Path]:
    """The take logs somebody left next to the clips."""
    hallados = []
    for p in sorted(carpeta.glob("*.json")):
        try:
            if p.stat().st_size < 50e6 and json.loads(p.read_text(encoding="utf-8")).get("formato") == "multiview-take-log":
                hallados.append(p)
        except (OSError, ValueError, AttributeError):
            continue
    return hallados
