"""Finds how two recordings line up by their sound, and says how sure it is.

Coarse: the whole sound of each file is streamed once, mono at 8 kHz, and reduced to a 20 Hz envelope; two envelopes
are compared at every possible shift, so camera clocks do not matter. Fine: short windows of the waveform are compared
at several points. Only points that agree with each other count. Convention: x = shift + (1 + drift) * y.
"""

import subprocess
from dataclasses import dataclass, field

import numpy as np
from idioma import di
from inventario import Grabacion, programa
from scipy.fft import irfft, next_fast_len, rfft
from scipy.ndimage import maximum_filter1d, uniform_filter1d
from scipy.signal import butter, sosfilt, sosfiltfilt

HZ = 8000
PASO = 0.05
BLOQUE = 30 * HZ * 2
VOZ = butter(4, [250, 3400], btype="band", fs=HZ, output="sos")
VENTANA = 12.0
DERIVA_MAX = 500e-6
ACUERDO = 0.012  # seconds two points may differ and still say the same thing
SE_NOTA = 0.02  # half a frame at 25 fps
R_MIN = 0.06
DESTACA = 1.35
IGUAL = 0.5  # another place that fits this well against the best one: a repeated sound gives 0.9 and a voice 0.05
VIVO = 0.6  # dB the loudness has to move for somebody to be talking; background noise alone moves 0.2


def _ffmpeg(ruta, pista: int, desde: float | None = None, dura: float = 0.0) -> list[str]:
    """Sound as mono 8 kHz. After a jump ffmpeg may drop the first AAC block (21 ms) without saying so, so it jumps
    one second early and cuts by the time stamps. If the sound starts after the picture, the start is silence."""
    en_hora = "aresample=async=1:first_pts=0"
    salto, corte = [], ["-af", en_hora]
    if desde is not None:
        previo = min(desde, 1.0)
        salto = ["-ss", f"{desde - previo:.6f}"] if desde > previo else []
        salto += ["-t", f"{previo + dura + 0.1:.6f}"]
        corte = ["-af", f"{en_hora},atrim=start={previo:.6f}:duration={dura:.6f}"]
    return [programa("ffmpeg"), "-v", "error", "-nostdin", "-threads", "1", *salto, "-i", str(ruta), "-map",
            f"0:a:{pista}", "-vn", "-sn", "-dn", *corte, "-ac", "1", "-ar", str(HZ), "-f", "s16le", "-"]


def _envolvente_trozo(ruta, pista: int) -> np.ndarray:
    """Loudness in dB every 50 ms. Streams the sound: it is never whole in memory."""
    k = int(PASO * HZ)
    estado = np.zeros((VOZ.shape[0], 2))
    resto, salida = np.zeros(0), []
    with subprocess.Popen(_ffmpeg(ruta, pista), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as p:
        while datos := p.stdout.read(BLOQUE):
            x = np.frombuffer(datos[: len(datos) // 2 * 2], "<i2").astype(np.float64) / 32768
            x, estado = sosfilt(VOZ, x, zi=estado)
            x = np.concatenate([resto, x])
            n = len(x) // k
            salida.append(np.mean(x[: n * k].reshape(n, k) ** 2, axis=1))
            resto = x[n * k:]
    e = np.concatenate(salida) if salida else np.zeros(0)
    return 10 * np.log10(e + 1e-9)


class Sonido:
    """Sound of one recording, with its pieces already in line."""

    def __init__(self, grab: Grabacion, pista: int = 0):
        self.grab, self.pista = grab, pista
        self.dur = grab.dur
        self._env = None

    @property
    def hay(self) -> bool:
        return all(t.pistas_audio > self.pista for t in self.grab.trozos)

    @property
    def otra_pista(self) -> "Sonido | None":
        """The second track, if this is the first and there is one."""
        otra = Sonido(self.grab, 1)
        return otra if self.pista == 0 and otra.hay else None

    @property
    def env(self) -> tuple[np.ndarray, np.ndarray]:
        """(envelope without slow changes, 1 where there is sound)."""
        if self._env is None:
            n = int(self.dur / PASO) + 1
            e, w = np.zeros(n), np.zeros(n)
            for t, ini in zip(self.grab.trozos, self.grab.inicios):
                x = _envolvente_trozo(t.ruta, self.pista)
                i = round(ini / PASO)
                x = x[: max(0, n - i)]
                if len(x) < 4:
                    continue
                x = np.clip(x - uniform_filter1d(x, int(4 / PASO), mode="nearest"), -15, 15)
                e[i:i + len(x)] = uniform_filter1d(x, 3)
                w[i:i + len(x)] = 1
            self._env = e, w
        return self._env

    def ventana(self, t0: float, dur: float) -> np.ndarray:
        """Exactly dur seconds from t0 of the recording; silence where there is nothing."""
        n = round(dur * HZ)
        salida = np.zeros(n)
        for t, ini in zip(self.grab.trozos, self.grab.inicios):
            a, b = max(t0, ini), min(t0 + dur, ini + float(t.dur))
            if b - a < 0.02:
                continue
            r = subprocess.run(_ffmpeg(t.ruta, self.pista, a - ini, b - a), stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, check=False)
            x = np.frombuffer(r.stdout[: len(r.stdout) // 2 * 2], "<i2").astype(np.float64) / 32768
            i = round((a - t0) * HZ)
            x = x[: n - i]
            salida[i:i + len(x)] = x
        return salida


def grueso(x: Sonido, y: Sonido, cuantos: int = 3) -> list[tuple[float, float]]:
    """Best shifts of y over x at any distance, as (shift, how much it stands out). 5 or more is a clear peak."""
    (ex, wx), (ey, wy) = x.env, y.env
    if not (ex.any() and ey.any()):
        return []
    n = next_fast_len(len(ex) + len(ey), real=True)

    def corr(a, b):
        return irfft(rfft(a, n) * np.conj(rfft(b, n)), n)

    solape = corr(wx, wy)
    energia = np.maximum(corr(ex ** 2, wy), 0) * np.maximum(corr(wx, ey ** 2), 0)
    minimo = min(15 / PASO, 0.4 * min(wx.sum(), wy.sum()))
    vale = (solape >= minimo) & (energia > 1e-3)
    if vale.sum() < 100:
        return []
    nota = np.zeros(n)
    nota[vale] = corr(ex, ey)[vale] / np.sqrt(energia[vale]) * np.sqrt(solape[vale])
    escala = 1.4826 * np.median(np.abs(nota[vale] - np.median(nota[vale]))) + 1e-9
    nota = np.where(vale, nota / escala, -np.inf)
    picos, borde = [], int(1 / PASO)
    for _ in range(cuantos):
        i = int(np.argmax(nota))
        if not np.isfinite(nota[i]) or nota[i] <= 0:
            break
        picos.append(((i if i < len(ex) else i - n) * PASO, float(nota[i])))
        nota[np.arange(i - borde, i + borde + 1) % n] = -np.inf
    return picos


@dataclass
class Punto:
    y: float  # seconds in y, centre of the window
    desfase: float
    r: float
    destaca: float  # best peak against the second one
    trozo: int
    cuenta: bool = False  # agrees with the others

    @property
    def bueno(self) -> bool:
        return self.r >= R_MIN and self.destaca >= DESTACA


def _curva(x: Sonido, y: Sonido, ty: float, desfase: float, ventana: float, margen: float):
    """(how well one window of y fits at every shift within the margin, that window, the stretch of x)."""
    borde = 0.25
    a = y.ventana(ty - borde, ventana + 2 * borde)
    x0 = ty + desfase - margen
    b = x.ventana(x0 - borde, ventana + 2 * margen + 2 * borde)
    q = round(borde * HZ)
    a, b = sosfiltfilt(VOZ, a)[q:-q], sosfiltfilt(VOZ, b)[q:-q]
    if a.std() < 1e-5 or b.std() < 1e-5:
        return None
    n = next_fast_len(len(a) + len(b), real=True)
    cruz = rfft(b, n) * np.conj(rfft(a, n))
    peso = np.abs(cruz)
    return irfft(cruz / (peso + 1e-3 * peso.mean() + 1e-20) ** 0.5, n)[: len(b) - len(a) + 1], a, b


def medir_punto(x: Sonido, y: Sonido, ty: float, desfase: float, ventana: float, margen: float) -> Punto | None:
    """Compares one window. Whitening the spectrum halfway keeps the peak sharp in rooms with echo."""
    curva = _curva(x, y, ty, desfase, ventana, margen)
    if curva is None:
        return None
    c, a, b = curva
    x0 = ty + desfase - margen
    i = int(np.argmax(c))
    d = 0.0
    if 0 < i < len(c) - 1:
        d = (c[i - 1] - c[i + 1]) / (2 * (c[i - 1] - 2 * c[i] + c[i + 1]) - 1e-20)
    lejos = np.abs(np.arange(len(c)) - i) > 0.02 * HZ
    trozo_b = b[i:i + len(a)]
    r = float(np.dot(a, trozo_b) / (np.linalg.norm(a) * np.linalg.norm(trozo_b) + 1e-20))
    segundo = float(c[lejos].max()) if lejos.any() else 0.0
    centro = ty + ventana / 2
    cual = max((k for k, ini in enumerate(y.grab.inicios) if ini <= centro), default=0)
    return Punto(centro, x0 + (i + d) / HZ - ty, r, float(c[i]) / max(segundo, 1e-20), cual)


@dataclass
class Medida:
    """How y sits on x."""

    seguro: bool
    motivo: str
    desfase: float = 0.0
    deriva: float = 0.0
    deriva_medida: bool = False
    margen: float = 0.0  # worst disagreement between the points that count, seconds
    puntos: list[Punto] = field(default_factory=list)
    por_trozo: dict[int, float] = field(default_factory=dict)  # extra shift of a piece, measured
    aparte: list[Punto] = field(default_factory=list)  # clear points that say something else

    def x_de(self, y: float) -> float:
        return self.desfase + (1 + self.deriva) * y


def se_repite(x: Sonido, y: Sonido, m: Medida, alcance: float = 20.0) -> float | None:
    """Seconds to another place where the same sound fits as well (a loop, an alarm), or None if there is only one.

    The curves of several windows are laid over each other on their own peak: what is chance fades and what repeats stays."""
    ventana = _ventana(x, y, m.desfase)
    buenos = [p for p in m.puntos if p.cuenta]
    buenos = [buenos[i] for i in sorted({0, len(buenos) // 2, len(buenos) - 1})] if buenos else []
    saltos = np.arange(-round(alcance * HZ), round(alcance * HZ) + 1) / HZ
    suma, veces = np.zeros(len(saltos)), np.zeros(len(saltos))
    for p in buenos:
        ty = p.y - ventana / 2
        curva = _curva(x, y, ty, p.desfase, ventana, alcance)
        if curva is None:
            continue
        c = curva[0][: len(saltos)]
        cima = c[np.abs(saltos[: len(c)]) < 0.002].max()
        c = np.pad(maximum_filter1d(c, 17), (0, len(saltos) - len(c)))  # one millisecond of play
        dentro = (ty + p.desfase + saltos >= 0) & (ty + p.desfase + saltos + ventana <= x.dur)
        suma += np.where(dentro, c / max(cima, 1e-20), 0)
        veces += dentro
    vale = (veces >= 2) & (np.abs(saltos) > 0.25)
    if not vale.any():
        return None
    nota = np.where(vale, suma / np.maximum(veces, 1), 0)
    i = int(np.argmax(nota))
    return float(saltos[i]) if nota[i] >= IGUAL else None


def _ventana(x: Sonido, y: Sonido, desfase: float) -> float:
    return min(VENTANA, (min(x.dur, y.dur + desfase) - max(0.0, desfase)) / 2.2)


def _momentos(x: Sonido, y: Sonido, desfase: float, ventana: float, veces: int) -> list[float]:
    """Where to measure: the liveliest window of each stretch, at least three per piece of y. A stretch in which both
    cameras hear nothing says neither yes nor no, so it is left out; if only one is silent, it counts against."""
    (ex, _), (ey, _) = x.env, y.env
    momentos = []
    for t, ini in zip(y.grab.trozos, y.grab.inicios):
        a = max(ini, -desfase, 0.0)
        b = min(ini + float(t.dur), x.dur - desfase)
        hueco = b - a - ventana
        if hueco < 0:
            continue
        cuantos = veces * (3 if len(y.grab.trozos) > 2 else 5 if b - a < 1200 else 7)
        cortes = np.linspace(a, b - ventana, cuantos + 1)
        for u, v in zip(cortes[:-1], cortes[1:]):
            opciones = np.arange(u, v, max(1.0, (v - u) / 40)) if v - u > 1 else np.array([(u + v) / 2])
            vida = []
            for o in opciones:
                i, j, k = int(o / PASO), int((o + desfase) / PASO), int(ventana / PASO)
                suya, otra = (e[n:n + k].std() if e[n:n + k].size else 0.0 for e, n in ((ey, i), (ex, j)))
                vida.append((min(suya, otra), max(suya, otra)))
            mejor = max(range(len(vida)), key=vida.__getitem__)
            if max(alta for _, alta in vida) >= VIVO:
                momentos.append(float(opciones[mejor]))
    return momentos


def medir(x: Sonido, y: Sonido, desfase: float, margen: float = 1.0) -> Medida:
    """Checks a possible shift at several points and keeps it only if they agree. In doubt, it looks at twice as many."""
    m = _medir(x, y, desfase, margen, 1)
    if (not m.seguro and sum(p.bueno for p in m.puntos) >= 2) or (m.seguro and len(m.aparte) == 1):
        m = _medir(x, y, desfase, margen, 2)
    return m


def _medir(x: Sonido, y: Sonido, desfase: float, margen: float, veces: int) -> Medida:
    solape = min(x.dur, y.dur + desfase) - max(0.0, desfase)
    if solape < 5:
        return Medida(False, di("they overlap for less than 5 seconds", "coinciden menos de 5 segundos"))
    ventana = _ventana(x, y, desfase)
    puntos = [p for ty in _momentos(x, y, desfase, ventana, veces)
              if (p := medir_punto(x, y, ty, desfase, ventana, margen)) is not None]
    if not puntos:
        return Medida(False, di("there is no sound to compare", "no hay sonido que comparar"))
    buenos = [p for p in puntos if p.bueno]
    if len(buenos) < 2:
        return Medida(False, di("the sound is not alike", "el sonido no se parece"), puntos=puntos)

    ys, ds = np.array([p.y for p in buenos]), np.array([p.desfase for p in buenos])
    mejor, recta = np.zeros(len(ys), bool), (0.0, 0.0)
    for i in range(len(ys)):  # every line through two points, and every flat one
        for j in range(i, len(ys)):
            m = (ds[j] - ds[i]) / (ys[j] - ys[i]) if ys[j] - ys[i] > 20 else 0.0
            if abs(m) > DERIVA_MAX:
                continue
            c = ds[i] - m * ys[i]
            dentro = np.abs(ds - (c + m * ys)) <= ACUERDO
            if (dentro.sum(), -abs(m)) > (mejor.sum(), -abs(recta[0])):
                mejor, recta = dentro, (m, c)
    yb, db = ys[mejor], ds[mejor]
    deriva, medida = 0.0, False
    if len(yb) >= 4 and np.ptp(yb) > 15:
        m, c = np.polyfit(yb, db, 1)
        error = np.sqrt(np.sum((db - (m * yb + c)) ** 2) / (len(yb) - 2) / np.sum((yb - yb.mean()) ** 2))
        if abs(m) > 3 * error and abs(m) <= DERIVA_MAX:
            deriva = float(m)
        medida = bool(3 * error < 20e-6 or deriva)
    desplaza = float(np.median(db - deriva * yb))
    for p, d in zip(buenos, mejor):
        p.cuenta = bool(d)
    sobras = np.abs(db - (desplaza + deriva * yb))
    res = Medida(False, "", desplaza, deriva, medida, float(sobras.max()), puntos)
    for k in {p.trozo for p in buenos}:  # frames lost between pieces show up as a step
        suyos = [p.desfase - (desplaza + deriva * p.y) for p in buenos if p.trozo == k]
        if len(suyos) >= 2 and np.ptp(suyos) <= ACUERDO:
            res.por_trozo[k] = float(np.median(suyos))
    res.aparte = [p for p in buenos if not p.cuenta and p.trozo not in res.por_trozo
                  and abs(p.desfase - res.desfase - res.deriva * p.y) > SE_NOTA]
    total = len(puntos)
    conformes = sum(any(q is p for q in buenos) and (p.cuenta or p.trozo in res.por_trozo) for p in puntos)
    if conformes >= 3 and conformes >= 0.6 * total:
        res.seguro = True
        res.motivo = di(f"{conformes} of {total} points agree", f"{conformes} de {total} puntos coinciden")
    else:
        res.motivo = di(f"only {conformes} of {total} points agree", f"solo coinciden {conformes} de {total} puntos")
    return res
