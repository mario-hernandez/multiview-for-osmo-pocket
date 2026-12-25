"""Tiny clips that look like a Pocket's, with shifts known to the sample. Only for the tests."""

import os
import subprocess
import wave
from pathlib import Path

import numpy as np
from inventario import Grabacion, Trozo, programa
from scipy.ndimage import uniform_filter1d
from scipy.signal import butter, fftconvolve, resample_poly, sosfilt
from sincronia import PASO, VOZ, Sonido
from sincronia import HZ as BAJO

HZ = 48000
os.environ["CUADRA_LANG"] = "es"  # the tests read its Spanish, whatever this Mac speaks; test_idioma.py reads its English


def voz(segundos: float, semilla: int) -> np.ndarray:
    """Noise shaped like speech: syllables, formants that move and pauses."""
    azar = np.random.default_rng(semilla)
    n = int(segundos * HZ)
    salida, i = np.zeros(n), 0
    while i < n:
        if azar.random() < 0.2:
            i += int(azar.uniform(0.3, 1.1) * HZ)
            continue
        largo = int(azar.uniform(0.09, 0.28) * HZ)
        x = azar.standard_normal(largo)
        silaba = np.zeros(largo)
        for f, peso in ((azar.uniform(300, 800), 1.0), (azar.uniform(900, 2300), 0.6), (azar.uniform(2400, 3300), 0.3)):
            silaba += peso * sosfilt(butter(2, [f * 0.85, f * 1.15], "band", fs=HZ, output="sos"), x)
        silaba *= np.hanning(largo) * azar.uniform(0.3, 1.0)
        j = min(n, i + largo)
        salida[i:j] += silaba[: j - i]
        i += int(largo * azar.uniform(0.7, 1.1))
    return salida / np.abs(salida).max() * 0.7


def oir(mundo: np.ndarray, desde: float, dura: float, deriva: float = 0.0, eco: float = 0.0, ruido: float = 0.0,
        volumen: float = 1.0, semilla: int = 0) -> np.ndarray:
    """What a camera records from that second of the world: world = desde + (1 + deriva) * its own time."""
    azar = np.random.default_rng(semilla)
    if eco:
        k = int(0.6 * HZ)
        cola = azar.standard_normal(k) * np.exp(-6.9 * np.arange(k) / k)
        cola[: int(0.004 * HZ)] = 0
        cola *= eco / np.linalg.norm(cola)
        cola[0] = 1.0
        mundo = fftconvolve(mundo, cola)[: len(mundo)]
    t = desde + (1 + deriva) * np.arange(int(dura * HZ)) / HZ
    x = np.interp(t * HZ, np.arange(len(mundo)), mundo, left=0, right=0)
    x += ruido * np.sqrt(np.mean(mundo ** 2)) * azar.standard_normal(len(x))
    return np.clip(x * volumen, -1, 1)


def clip(ruta: Path, sonido: np.ndarray | None, fotogramas: int, fps: str = "25", serie: str | None = None,
         codigo: str | None = None, creado: str | None = None, color: str = "D-Log", tamano: str = "320x180") -> Path:
    ruta.parent.mkdir(parents=True, exist_ok=True)
    orden = [programa("ffmpeg"), "-v", "error", "-nostdin", "-y", "-f", "lavfi", "-i", f"color=c=gray:s={tamano}:r={fps}"]
    wav = ruta.with_suffix(".wav")
    if sonido is not None:
        with wave.open(str(wav), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(HZ)
            w.writeframes((sonido * 32767).astype("<i2").tobytes())
        orden += ["-i", str(wav), "-c:a", "aac", "-b:a", "128k", "-ac", "2"]
    orden += ["-frames:v", str(fotogramas), "-c:v", "libx264", "-preset", "ultrafast", "-crf", "45", "-pix_fmt", "yuv420p",
              "-threads", "1", "-movflags", "use_metadata_tags", "-write_tmcd", "1"]
    etiquetas = {"com.dji.camera.CameraSerialNumber": serie, "com.dji.camera.ColorGammaSxS": color,
                 "com.dji.camera.WhiteBalanceKelvin": "5600", "com.dji.camera.LensType": "20mm F2",
                 "creation_time": creado}
    for k, v in etiquetas.items():
        if v:
            orden += ["-metadata", f"{k}={v}"]
    if codigo:
        orden += ["-timecode", codigo]
    subprocess.run([*orden, str(ruta)], check=True, stdin=subprocess.DEVNULL)
    if sonido is not None:
        wav.unlink()
    return ruta


class EnMemoria(Sonido):
    """A recording without a file, to try long takes and many pairs quickly."""

    def __init__(self, x: np.ndarray, hz: int = HZ):
        self.x = resample_poly(x, BAJO, hz) if hz != BAJO else x
        t = Trozo(Path("m"), "m", 0, fotogramas=int(len(self.x) / BAJO * 25), pistas_audio=1)
        super().__init__(Grabacion([t], [0.0]))
        k = int(PASO * BAJO)
        f = sosfilt(VOZ, self.x)
        m = len(f) // k
        e = 10 * np.log10(np.mean(f[: m * k].reshape(m, k) ** 2, axis=1) + 1e-9)
        e = uniform_filter1d(np.clip(e - uniform_filter1d(e, int(4 / PASO), mode="nearest"), -15, 15), 3)
        self._env = e, np.ones(m)

    def ventana(self, t0: float, dur: float) -> np.ndarray:
        n, i = round(dur * BAJO), round(t0 * BAJO)
        salida = np.zeros(n)
        a, b = max(i, 0), min(i + n, len(self.x))
        if b > a:
            salida[a - i:b - i] = self.x[a:b]
        return salida
