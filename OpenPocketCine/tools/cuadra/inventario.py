"""Reads clip headers with ffprobe, groups files by camera and joins the pieces of one recording."""

import datetime
import json
import os
import re
import shutil
import subprocess
from dataclasses import dataclass, field
from fractions import Fraction
from pathlib import Path

from idioma import di

VIDEO = {".mp4", ".mov"}
FILE_LIMIT = 15e9  # DJI splits a recording at 16 GB
SPLIT_MIN = 3.5e9  # and no camera does it below 4 GB
JOIN_FRAMES = 5  # nobody stops and starts a camera in five frames
CLOCK_SLACK = 5.0  # seconds the camera clock may add between two pieces of one recording


def programa(nombre: str) -> str:
    """Path of ffmpeg or ffprobe, never the first random one if ours is there."""
    dirs = [os.environ.get("CUADRA_FFMPEG", ""), "/usr/local/opt/ffmpeg/bin", "/opt/homebrew/opt/ffmpeg/bin"]
    for d in dirs:
        if d and os.access(os.path.join(d, nombre), os.X_OK):
            return os.path.join(d, nombre)
    hallado = shutil.which(nombre)
    if not hallado:
        raise SystemExit(di(f"{nombre} is missing. Install it with: brew install ffmpeg",
                            f"Falta {nombre}. Instálalo con: brew install ffmpeg"))
    return hallado


@dataclass
class Trozo:
    """One file as the camera wrote it."""

    ruta: Path
    nombre: str
    bytes: int
    clave: str = ""  # salted fingerprint of the serial number, or "carpeta:…" when there is none
    con_serie: bool = False
    modelo: str = "?"
    fps: Fraction = Fraction(25)
    fotogramas: int = 0
    ancho: int = 0
    alto: int = 0
    color: str = "?"
    espacio_color: str = ""
    balance: str = "?"
    lente: str = "?"
    codigo: str | None = None
    codigo_f: int | None = None
    codigo_fps: Fraction = Fraction(25)
    drop: bool = False
    creado: float | None = None  # camera clock, seconds; only differences mean anything
    pistas_audio: int = 0
    canales: int = 0
    hz: int = 0
    dur_audio: float = 0.0
    avisos: list[str] = field(default_factory=list)

    @property
    def dur(self) -> Fraction:
        return Fraction(self.fotogramas) / self.fps

    @property
    def vertical(self) -> bool:
        return self.alto > self.ancho

    @property
    def inicio_codigo(self) -> Fraction:
        """Time code of the first frame, in real seconds."""
        return Fraction(self.codigo_f or 0) / self.codigo_fps

    @property
    def dia_codigo(self) -> int:
        """Frames after which the time code starts again at zero."""
        base = round(self.codigo_fps)
        return 24 * (3600 * base - (54 * (base // 15) if self.drop else 0))

    @property
    def resolucion(self) -> str:
        lado = {3840: "4K", 1920: "1080p", 2688: di("2.7K", "2,7K")}.get(max(self.ancho, self.alto))
        return f"{lado or f'{self.ancho}x{self.alto}'}{' vertical' if self.vertical else ''}"


@dataclass
class Grabacion:
    """One press of the record button: one or more pieces that follow each other."""

    trozos: list[Trozo]
    inicios: list[float]  # start of each piece inside the recording
    reloj: float | None = None  # start on the camera's own clock, seconds
    margen_reloj: float = 0.1

    @property
    def clave(self) -> str:
        return self.trozos[0].clave

    @property
    def dur(self) -> float:
        return self.inicios[-1] + float(self.trozos[-1].dur)

    @property
    def nombre(self) -> str:
        return self.trozos[0].nombre


def codigo_a_fotogramas(texto: str, fps: Fraction) -> tuple[int, bool]:
    """HH:MM:SS:FF (or ;FF for drop frame) to a frame count."""
    m = re.fullmatch(r"(\d+):(\d+):(\d+)([:;.])(\d+)", texto.strip())
    if not m:
        raise ValueError(texto)
    h, mi, s, sep, f = int(m[1]), int(m[2]), int(m[3]), m[4], int(m[5])
    base = round(fps)
    total = (h * 3600 + mi * 60 + s) * base + f
    drop = sep != ":" and fps.denominator == 1001 and base % 30 == 0  # 23.976 has no drop frame
    if drop:
        salto = base // 15
        minutos = h * 60 + mi
        total -= salto * (minutos - minutos // 10)
    return total, drop


def _fraccion(texto: str | None) -> Fraction | None:
    try:
        f = Fraction(texto or "")
    except (ValueError, ZeroDivisionError):
        return None
    return f if f > 0 else None


def _espacio(v: dict) -> str:
    """Colour space the way FCPXML wants it."""
    prim = {"bt709": 1, "bt2020": 9}.get(v.get("color_primaries", ""))
    trans = {"bt709": 1, "bt2020-10": 14, "smpte2084": 16, "arib-std-b67": 18}.get(v.get("color_transfer", ""))
    mat = {"bt709": 1, "bt2020nc": 9}.get(v.get("color_space", ""))
    if None in (prim, trans, mat):
        return ""
    nombres = {(1, 1, 1): "Rec. 709", (9, 1, 9): "Rec. 2020", (9, 14, 9): "Rec. 2020",
               (9, 16, 9): "Rec. 2020 PQ", (9, 18, 9): "Rec. 2020 HLG"}
    nombre = nombres.get((prim, trans, mat))
    return f"{prim}-{trans}-{mat} ({nombre})" if nombre else ""


def _ritmo(v: dict) -> tuple[Fraction, bool]:
    """Frame rate and whether it is steady. ffprobe averages: a clip with one odd frame must not get an odd rate."""
    media, nominal = _fraccion(v.get("avg_frame_rate")), _fraccion(v.get("r_frame_rate"))

    def normal(x: Fraction | None, tope: Fraction) -> Fraction | None:
        exactos = [f for n in (24, 25, 30, 48, 50, 60, 100, 120, 200, 240) for f in (Fraction(n), Fraction(n * 1000, 1001))]
        cerca = min(exactos, key=lambda f: abs(f - x)) if x else None
        return cerca if x and abs(x - cerca) / cerca < tope else None

    if f := normal(media, Fraction(1, 3000)):
        return f, True
    f = normal(nominal, Fraction(1, 3000))
    if f and (media is None or abs(media - f) / f < Fraction(1, 10)):
        return f, media is None
    return media or nominal or Fraction(25), False


def fecha_del_nombre(nombre: str) -> datetime.datetime | None:
    """DJI writes the camera clock in the name (DJI_20261223184012_0001_D.MP4). Fourteen other digits are not a date."""
    m = re.search(r"(?<!\d)(20\d{12})(?!\d)", nombre)
    try:
        return datetime.datetime.strptime(m[1], "%Y%m%d%H%M%S") if m else None
    except ValueError:
        return None


def leer_trozo(ruta: Path, huella) -> tuple[Trozo | None, str | None]:
    """Header of one clip. Returns (clip, None) or (None, why it cannot be used)."""
    tam = ruta.stat().st_size
    r = subprocess.run(
        [programa("ffprobe"), "-v", "error", "-print_format", "json", "-show_format", "-show_streams", str(ruta)],
        capture_output=True, text=True, stdin=subprocess.DEVNULL, check=False)
    try:
        d = json.loads(r.stdout or "{}")
    except json.JSONDecodeError:
        d = {}
    pistas = d.get("streams", [])
    videos = [s for s in pistas if s.get("codec_type") == "video" and s.get("codec_name") != "mjpeg"]
    if not videos:
        return None, di("it is empty, was never closed or is only half copied",
                        "no se puede leer: está vacío, sin cerrar o a medio copiar")
    v = videos[0]
    etiquetas = {k.lower(): str(x).strip() for k, x in d.get("format", {}).get("tags", {}).items()}
    dji = {k.rsplit(".", 1)[-1]: x for k, x in etiquetas.items() if k.startswith("com.dji.camera.")}
    t = Trozo(ruta=ruta, nombre=ruta.name, bytes=tam)
    t.fps, constante = _ritmo(v)
    if not constante:
        t.avisos.append(di("its frame rate is not steady, so its picture may slip against its own sound",
                           "no lleva un ritmo fijo de fotogramas: su imagen puede bailar respecto a su sonido"))
    dur_v = float(v.get("duration") or d.get("format", {}).get("duration") or 0)
    t.fotogramas = int(v.get("nb_frames") or round(dur_v * t.fps))
    t.ancho, t.alto = int(v.get("width", 0)), int(v.get("height", 0))
    giro = next((int(x.get("rotation", 0)) for x in v.get("side_data_list", []) if "rotation" in x), 0)
    if giro % 180:
        t.ancho, t.alto = t.alto, t.ancho
    t.modelo = etiquetas.get("encoder", dji.get("cameramodel", "?")).replace("DJI ", "")
    t.color = dji.get("colorgammasxs") or v.get("color_transfer", "?")
    t.espacio_color = _espacio(v)
    if dji.get("whitebalancekelvin"):
        t.balance = f"{dji['whitebalancekelvin']}K {di('tint', 'tinte')} {dji.get('whitebalancetintcc', '?')}"
    t.lente = dji.get("lenstype") or "?"
    serie = dji.get("cameraserialnumber")
    t.con_serie = bool(serie)
    t.clave = huella(serie) if serie else f"carpeta:{ruta.parent}"

    tmcd = next((s for s in pistas if s.get("codec_tag_string") == "tmcd"), None)
    codigo = (tmcd or {}).get("tags", {}).get("timecode") or v.get("tags", {}).get("timecode")
    if codigo:
        t.codigo_fps = _fraccion((tmcd or {}).get("avg_frame_rate")) or t.fps
        if abs(t.codigo_fps - t.fps) / t.fps < Fraction(1, 1000):
            t.codigo_fps = t.fps
        try:
            t.codigo_f, t.drop = codigo_a_fotogramas(codigo, t.codigo_fps)
            t.codigo = codigo
        except ValueError:
            pass
    if t.codigo is None:
        t.avisos.append(di("no timecode", "sin código de tiempo"))

    creado = v.get("tags", {}).get("creation_time") or etiquetas.get("creation_time")
    try:
        t.creado = datetime.datetime.fromisoformat(creado.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        if del_nombre := fecha_del_nombre(ruta.name):
            t.creado = del_nombre.replace(tzinfo=datetime.timezone.utc).timestamp()

    audio = [s for s in pistas if s.get("codec_type") == "audio"]
    t.pistas_audio = len(audio)
    if audio:
        t.canales, t.hz = int(audio[0].get("channels", 1)), int(audio[0].get("sample_rate", 48000))
        t.dur_audio = float(audio[0].get("duration") or dur_v)
        if abs(sobra := t.dur_audio - dur_v) > 0.5:
            t.avisos.append(di(f"its sound is {coma(abs(sobra), 1)} s {'longer' if sobra > 0 else 'shorter'} than its picture",
                               f"el sonido dura {coma(sobra, 1)} s distinto que la imagen"))
    else:
        t.avisos.append(di("no sound", "sin sonido"))
    if t.fps > 60:
        t.avisos.append(di("it runs at more than 60 frames per second", "va a más de 60 fotogramas por segundo"))
    return t, None


def coma(x: float, dec: int = 2) -> str:
    """A number with its decimals: a point in English, a comma in Spanish."""
    return f"{x:.{dec}f}".replace(".", di(".", ","))


def por_segundo(fps) -> str:
    """A frame rate as people write it: 25, 59.94."""
    return coma(float(fps)).removesuffix(di(".00", ",00"))


def reloj_adelantado(t: Trozo) -> float:
    """Hours the camera clock is ahead for sure: a file cannot reach this disk before it was recorded."""
    nombre = fecha_del_nombre(t.nombre)
    if not nombre:
        return 0.0
    horas = (nombre.timestamp() - t.ruta.stat().st_ctime) / 3600
    return horas if horas > 0.25 else 0.0


def reloj(s: float, dec: int = 0) -> str:
    """Seconds as 1:02:03.4."""
    unidad = 10 ** dec
    n = round(s * unidad)
    h, resto = divmod(n, 3600 * unidad)
    m, resto = divmod(resto, 60 * unidad)
    cola = f"{resto // unidad:02d}" + (f"{di('.', ',')}{resto % unidad:0{dec}d}" if dec else "")
    return f"{h}:{m:02d}:{cola}" if h else f"{m}:{cola}"


def buscar_videos(carpeta: Path) -> list[Path]:
    return sorted(p for p in carpeta.rglob("*")
                  if p.suffix.lower() in VIDEO and not any(x.startswith(".") for x in p.relative_to(carpeta).parts)
                  and p.is_file())


def unir(trozos: list[Trozo]) -> tuple[list[Grabacion], list[str]]:
    """Joins the pieces of one camera into recordings, by time code. The clock can only veto."""
    trozos = sorted(trozos, key=lambda t: (t.creado if t.creado is not None else 0, t.nombre))
    grabs: list[Grabacion] = []
    avisos: list[str] = []
    for t in trozos:
        previo = grabs[-1].trozos[-1] if grabs else None
        hueco = _hueco(previo, t) if previo else None
        if hueco is None:
            grabs.append(Grabacion([t], [0.0]))
            continue
        g = grabs[-1]
        g.inicios.append(g.inicios[-1] + float(previo.dur) + hueco)
        g.trozos.append(t)
        if abs(hueco) > 1e-6:
            n = abs(round(hueco * float(t.fps)))
            avisos.append(di(f"Between {previo.nombre} and {t.nombre} the camera {'lost' if hueco > 0 else 'repeated'} "
                             f"{n} frame{'s' if n != 1 else ''} when it changed files.",
                             f"Entre {previo.nombre} y {t.nombre} la cámara {'perdió' if hueco > 0 else 'repitió'} "
                             f"{n} fotogramas al cambiar de fichero."))
    avisos += _poner_reloj(grabs)
    return grabs, avisos


def _hueco(a: Trozo, b: Trozo) -> float | None:
    """Seconds lost between two pieces of the same recording, or None if they are two recordings."""
    if (a.fps, a.ancho, a.alto) != (b.fps, b.ancho, b.alto):
        return None
    pausa = None
    if a.creado is not None and b.creado is not None:
        pausa = b.creado - a.creado - float(a.dur)
        if pausa > CLOCK_SLACK:  # record-run time code looks continuous across two takes
            return None
    if (pausa is None or pausa < -CLOCK_SLACK) and a.bytes < SPLIT_MIN:  # no date to deny it, and too small to be a piece
        return None
    if a.codigo_f is not None and b.codigo_f is not None:
        dia = a.dia_codigo
        falta = b.codigo_f - a.codigo_f - round(a.dur * a.codigo_fps)
        falta = (falta + dia // 2) % dia - dia // 2
        return float(falta / a.codigo_fps) if abs(falta) <= JOIN_FRAMES else None
    if pausa is not None and abs(pausa) <= 2 and a.bytes > FILE_LIMIT:
        return 0.0
    return None


def _poner_reloj(grabs: list[Grabacion]) -> list[str]:
    """Places the recordings of one camera on its own clock: time code if it runs free, else the date."""
    codigos = [float(g.trozos[0].inicio_codigo) if g.trozos[0].codigo_f is not None else None for g in grabs]
    fechas = [g.trozos[0].creado for g in grabs]
    if any(a is not None and b is not None and b - a < g.dur - CLOCK_SLACK for a, b, g in zip(fechas, fechas[1:], grabs)):
        fechas = [None] * len(grabs)  # a camera cannot start again before it stops: its date was never set
    if all(c is not None for c in codigos):
        corridos, libre = [codigos[0]], True
        for i in range(1, len(grabs)):
            dia = float(grabs[i].trozos[0].dia_codigo / grabs[i].trozos[0].codigo_fps)
            paso = (codigos[i] - codigos[i - 1]) % dia
            if fechas[i] is not None and fechas[i - 1] is not None:
                real = fechas[i] - fechas[i - 1]
                paso += dia * round((real - paso) / dia)
                libre &= abs(paso - real) <= 3
            corridos.append(corridos[-1] + paso)
        if libre:
            for g, c in zip(grabs, corridos):
                g.reloj, g.margen_reloj = c, 0.3
            return []
    if all(f is not None for f in fechas):
        for g, f in zip(grabs, fechas):
            g.reloj, g.margen_reloj = f, 1.5
        if all(c is not None for c in codigos) and len(grabs) > 1:
            return [di("The timecode of this camera does not run on between takes, so its clock is used instead, good to ±1 s.",
                       "El código de tiempo de esta cámara no corre seguido entre tomas; uso su hora, que da ±1 s.")]
    return []


def _sin_repetidos(trozos: list[Trozo], carpeta: Path) -> tuple[list[Trozo], list[str]]:
    """The same file twice in the folder (copied by hand and with `copy`) is one clip, not two takes."""
    vistos, avisos = {}, []
    for t in trozos:
        fijo = t.codigo_f is not None and t.creado is not None
        llave = (t.bytes, t.fotogramas, t.codigo_f, t.creado, "" if fijo else t.nombre)
        if llave in vistos:
            este, otro = t.ruta.relative_to(carpeta), vistos[llave].ruta.relative_to(carpeta)
            avisos.append(di(f"{este} is the same clip as {otro}, so it is left out.",
                             f"{este} es el mismo vídeo que {otro}: uso solo ese."))
        else:
            vistos[llave] = t
    return list(vistos.values()), avisos


def inventariar(carpeta: Path, huella) -> tuple[dict[str, list[Grabacion]], list[tuple[str, str]], dict[str, list[str]]]:
    """Whole folder: recordings per camera, unreadable files, and notes per camera."""
    por_camara: dict[str, list[Trozo]] = {}
    malos = []
    for ruta in buscar_videos(carpeta):
        t, motivo = leer_trozo(ruta, huella)
        if t is None:
            malos.append((str(ruta.relative_to(carpeta)), motivo))
        elif t.fotogramas == 0:
            malos.append((str(ruta.relative_to(carpeta)), di("it has no frames", "no tiene ningún fotograma")))
        else:
            por_camara.setdefault(t.clave, []).append(t)
    for p in sorted(carpeta.rglob("*.parcial")):
        malos.append((str(p.relative_to(carpeta)), di('it is a half-finished copy; run "copy" again and it carries on from there',
                                                      "es una copia a medias; repite «volcar» y seguirá donde iba")))
    grabs, notas = {}, {}
    for clave in sorted(por_camara, key=lambda c: min((t.nombre, str(t.ruta)) for t in por_camara[c])):
        unicos, repetidos = _sin_repetidos(por_camara[clave], carpeta)
        grabs[clave], notas[clave] = unir(unicos)
        notas[clave] = repetidos + notas[clave]
    return grabs, malos, notas
