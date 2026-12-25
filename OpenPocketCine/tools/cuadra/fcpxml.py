"""Writes the Final Cut project: one multicam per take, one angle per camera, and checks it with Final Cut's own rules."""

import math
import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from fractions import Fraction
from pathlib import Path

from idioma import di
from inventario import Trozo
from tomas import Toma, en_palabras, huecos

DTD = Path("/Applications/Final Cut Pro.app/Contents/Frameworks/Interchange.framework/Versions/A/Resources/"
           "FCPXMLv1_11.dtd")
TAMANOS = {(3840, 2160): "3840x2160", (1920, 1080): "1080", (4096, 2160): "4096x2160", (1280, 720): "720"}
RITMOS = {Fraction(24000, 1001): "2398", Fraction(24): "24", Fraction(25): "25", Fraction(30000, 1001): "2997",
          Fraction(30): "30", Fraction(50): "50", Fraction(60000, 1001): "5994", Fraction(60): "60"}
CONFORMA = {Fraction(24000, 1001): "23.98", Fraction(24): "24", Fraction(25): "25", Fraction(30000, 1001): "29.97",
            Fraction(30): "30", Fraction(60): "60", Fraction(48000, 1001): "47.95", Fraction(48): "48", Fraction(50): "50",
            Fraction(60000, 1001): "59.94"}


def seg(x: Fraction | int) -> str:
    x = Fraction(x)
    return f"{x.numerator}s" if x.denominator == 1 else f"{x.numerator}/{x.denominator}s"


def limpio(texto: str) -> str:
    """Drops what XML does not allow."""
    return "".join(c if c in "\t\n" or ord(c) >= 32 else " " for c in texto)


class _Recursos:
    def __init__(self):
        self.nodo = ET.Element("resources")
        self.formatos: dict[tuple, str] = {}
        self.ficheros: dict[Path, str] = {}
        self.n = 0

    def id(self) -> str:
        self.n += 1
        return f"r{self.n}"

    def formato(self, t: Trozo, fps: Fraction | None = None) -> str:
        fps = fps or t.fps
        llave = (t.ancho, t.alto, fps, t.espacio_color)
        if llave not in self.formatos:
            i = self.formatos[llave] = self.id()
            e = ET.SubElement(self.nodo, "format", id=i)
            if llave[:2] in TAMANOS and fps in RITMOS and t.espacio_color in ("", "1-1-1 (Rec. 709)"):
                e.set("name", f"FFVideoFormat{TAMANOS[llave[:2]]}p{RITMOS[fps]}")
            e.set("frameDuration", seg(1 / fps))
            e.set("width", str(t.ancho))
            e.set("height", str(t.alto))
            if t.espacio_color:
                e.set("colorSpace", t.espacio_color)
        return self.formatos[llave]

    def fichero(self, t: Trozo) -> str:
        if t.ruta not in self.ficheros:
            formato = self.formato(t)
            i = self.ficheros[t.ruta] = self.id()
            e = ET.SubElement(self.nodo, "asset", id=i, name=limpio(t.ruta.stem), start=seg(t.inicio_codigo),
                              duration=seg(t.dur), hasVideo="1", format=formato, videoSources="1")
            if t.pistas_audio:
                e.set("hasAudio", "1")
                e.set("audioSources", str(t.pistas_audio))
                e.set("audioChannels", str(t.canales))
                e.set("audioRate", str(t.hz))
            ET.SubElement(e, "media-rep", kind="original-media", src=t.ruta.resolve().as_uri())
        return self.ficheros[t.ruta]


def _clip(rec: _Recursos, t: Trozo, fps: Fraction, **mas) -> ET.Element:
    e = ET.Element("asset-clip", ref=rec.fichero(t), name=limpio(t.ruta.stem), format=rec.formato(t),
                   tcFormat="DF" if t.drop else "NDF", **mas)
    if t.pistas_audio:
        e.set("audioRole", "dialogue")
    if t.fps != fps:
        ET.SubElement(e, "conform-rate", scaleEnabled="0")
        if t.fps in CONFORMA:
            e[-1].set("srcFrameRate", CONFORMA[t.fps])
    return e


def _hueco(desde: int, hasta: int, fps: Fraction) -> ET.Element:
    return ET.Element("gap", name=di("No picture", "Sin imagen"), offset=seg(desde / fps), start="0s",
                      duration=seg((hasta - desde) / fps))


def camara_del_sonido(toma: Toma) -> str:
    """The one with a wireless mic (two tracks) if there is one; otherwise the first."""
    con_micro = sorted(c.nodo.letra for c in toma.colocadas  # a camera lined up by its second track has a mute mic
                       if c.nodo.g.trozos[0].pistas_audio > 1 and c.nodo.son.pista == 0)
    con_sonido = sorted(c.nodo.letra for c in toma.colocadas if c.nodo.g.trozos[0].pistas_audio)
    return (con_micro or con_sonido or toma.letras)[0]


def escribir(tomas: list[Toma], sueltas: list, titulo: str) -> bytes:
    rec = _Recursos()
    evento = ET.Element("event", name=limpio(titulo))
    for toma in tomas:
        fps, dur = toma.fps, seg(toma.fotogramas / toma.fps)
        nombre_toma = f"{di('Take', 'Toma')} {toma.numero}"
        modelo = max((t for c in toma.colocadas for t in c.nodo.g.trozos if t.fps == fps),
                     key=lambda t: (t.ancho * t.alto, t.dur))
        formato = rec.formato(modelo)
        medio = ET.Element("media", id=rec.id(), name=f"{nombre_toma} · {di('multicam', 'multicámara')}")
        multi = ET.SubElement(medio, "multicam", format=formato, tcStart="0s", tcFormat="NDF")
        for letra in toma.letras:
            suyas = [c for c in toma.colocadas if c.nodo.letra == letra]
            dudoso = any(p.estado == "DUDOSO" for c in suyas for p in c.piezas)
            angulo = ET.SubElement(multi, "mc-angle", name=f"{letra} · {en_palabras('DUDOSO')}" if dudoso else letra,
                                   angleID=f"toma{toma.numero}-{letra}")
            partes = [(p.fotograma, p) for c in suyas for p in c.piezas if p.largo > 0]
            partes += [(a, (a, b)) for a, b in huecos(toma, letra) if b < toma.fotogramas]
            for _, p in sorted(partes, key=lambda x: x[0]):
                if isinstance(p, tuple):
                    angulo.append(_hueco(*p, fps))
                else:
                    t = p.trozo  # the cut has to fall on one of the file's own frames, and leave enough of them
                    dentro = min(round(Fraction(p.recorte) / fps * t.fps), math.floor((t.dur - Fraction(p.largo) / fps) * t.fps))
                    dentro = t.inicio_codigo + dentro / t.fps
                    angulo.append(_clip(rec, p.trozo, fps, offset=seg(p.fotograma / fps), start=seg(dentro),
                                        duration=seg(p.largo / fps)))
        rec.nodo.append(medio)

        def multiclip(nombre, medio=medio, toma=toma, dur=dur, **mas):
            e = ET.Element("mc-clip", ref=medio.get("id"), name=nombre, start="0s", duration=dur, **mas)
            imagen, sonido = toma.letras[0], camara_del_sonido(toma)
            if imagen == sonido:
                ET.SubElement(e, "mc-source", angleID=f"toma{toma.numero}-{imagen}", srcEnable="all")
            else:
                ET.SubElement(e, "mc-source", angleID=f"toma{toma.numero}-{imagen}", srcEnable="video")
                ET.SubElement(e, "mc-source", angleID=f"toma{toma.numero}-{sonido}", srcEnable="audio")
            for f, texto, atender in sorted(toma.marcas):
                m = ET.SubElement(e, "marker", start=seg(f / toma.fps), duration=seg(1 / toma.fps), value=limpio(texto))
                if atender:
                    m.set("completed", "0")
            return e

        evento.append(multiclip(nombre_toma))
        proyecto = ET.SubElement(evento, "project", name=f"{nombre_toma} · {di('to edit', 'para montar')}")
        sec = ET.SubElement(proyecto, "sequence", format=formato, duration=dur, tcStart="0s", tcFormat="NDF",
                            audioLayout="stereo", audioRate="48k")
        ET.SubElement(sec, "spine").append(multiclip(nombre_toma, offset="0s"))
    for nodo, _ in sueltas:
        for t in nodo.g.trozos:
            e = _clip(rec, t, t.fps, start=seg(t.inicio_codigo), duration=seg(t.dur))
            e.set("name", f"{en_palabras('DUDOSO')} · {nodo.letra} · {limpio(t.ruta.stem)}")
            evento.append(e)
    raiz = ET.Element("fcpxml", version="1.11")
    raiz.append(rec.nodo)
    raiz.append(evento)
    ET.indent(raiz, " ")
    return b'<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE fcpxml>\n' + ET.tostring(raiz, "utf-8") + b"\n"


def validar(xml: bytes, dtd: Path = DTD) -> tuple[bool | None, str]:
    """(True, "") if it follows Final Cut's definition, (False, why) if not, (None, why) if it cannot be checked."""
    if not dtd.exists() or not shutil.which("xmllint"):
        return None, di("Final Cut Pro or xmllint is not on this Mac", "no encuentro Final Cut Pro o xmllint en este Mac")
    with tempfile.TemporaryDirectory() as d:  # the application path has spaces, which --dtdvalid does not like
        copia, doc = Path(d) / "f.dtd", Path(d) / "f.fcpxml"
        copia.write_bytes(dtd.read_bytes())
        doc.write_bytes(xml)
        r = subprocess.run(["xmllint", "--noout", "--nonet", "--dtdvalid", copia.name, doc.name], cwd=d,
                           capture_output=True, text=True, check=False, env={"PATH": os.environ["PATH"]})
    return r.returncode == 0, r.stderr.strip()[:2000]
