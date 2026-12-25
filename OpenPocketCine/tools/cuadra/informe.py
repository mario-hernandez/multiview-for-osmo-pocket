"""The report for people (REPORT.txt or INFORME.txt) and desfases.json for scripts."""

import datetime

from fcpxml import camara_del_sonido
from idioma import di
from inventario import coma, por_segundo, reloj
from tomas import Toma, cuanto, en_palabras, huecos, huecos_que_importan


def plural(n: int, uno: str, varios: str) -> str:
    return f"{n} {uno if n == 1 else varios}"


def _como(c, p, fps: float) -> str:
    if c.medida:
        m = c.medida
        ms, ppm, lejos = coma(max(m.margen, 0.001) * 1000, 0), coma(c.deriva * 1e6, 0), coma(p.error * fps, 1)
        texto = di(f"by sound: {m.motivo}, within ±{ms} ms", f"por el sonido: {m.motivo}, con ±{ms} ms")
        if c.deriva_medida:
            texto += di(f"; its clock drifts {ppm} ppm", f"; su reloj deriva {ppm} ppm")
        if p.error * fps >= 0.25:
            texto += di(f", which at the ends of this clip is {lejos} frames",
                        f", que en las puntas de este vídeo son {lejos} fotogramas")
    else:
        texto = c.metodo + (f" ({di('margin', 'margen')} ±{coma(c.margen, 1)} s)" if c.estado == "DUDOSO" else "")
    if p.duda:
        texto += f". {di('Careful', 'Ojo')}: {p.duda}"
    return texto + (f". {p.nota[0].upper()}{p.nota[1:]}" if p.nota else "")


def pendientes(tomas: list[Toma], sueltas: list, avisos: list[str], malos: list) -> list[str]:
    """What the operator has to look at, most serious first."""
    lista = []
    dudoso, tr = en_palabras("DUDOSO"), di("take", "toma")
    for n, porque in sueltas:
        lista.append(f"{dudoso} · {n.letra} · {n.g.nombre}: {porque}. " + di(
            "It is not in any take. It is on its own in the Final Cut event, with DOUBTFUL in front of its name.",
            "No lo he puesto en ninguna toma; está suelto en el evento de Final Cut, con «DUDOSO» delante."))
    for t in tomas:
        for c in t.colocadas:
            if c.estado == "DUDOSO" and not c.duda:
                lista.append(f"{dudoso} · {tr} {t.numero} · {c.nodo.letra} · {c.nodo.g.nombre}: " + di(
                    f"placed {c.metodo}. It may be off by ±{coma(c.margen, 1)} s: line it up with a clap or by the lips.",
                    f"colocado {c.metodo}. Puede bailar ±{coma(c.margen, 1)} s: cuádralo con una palmada o con los labios."))
            lista += [f"{dudoso} · {tr} {t.numero} · {c.nodo.letra} · {p.trozo.nombre}: {p.duda}." for p in c.piezas if p.duda]
    lista += [di(f"Cannot read {n}: {porque}.", f"No se puede leer: {n}. Motivo: {porque}.") for n, porque in malos]
    for t in tomas:
        esta = f"{di('Take', 'Toma')} {t.numero}"
        lista += [f"{esta}: {a}" for a in t.avisos]
        if t.cruce and abs(t.cruce[1]) * float(t.fps) > 0.5:
            ms = coma(abs(t.cruce[1]) * 1000, 0)
            lista.append(f"{esta}: " + di(
                f"{t.cruce[0]} compared with each other do not agree with what {t.ref.letra} says ({ms} ms). "
                "Watch the lips in all three.",
                f"{t.cruce[0]} comparadas entre sí no dan lo mismo que con {t.ref.letra} ({ms} ms). "
                "Mira los labios en las tres."))
        for c in t.colocadas:
            peor = max((p.error for p in c.piezas), default=0) * float(t.fps)
            if peor > 0.5:
                lista.append(f"{esta} · {c.nodo.letra}: " + di(
                    f"its clock drifts, so the ends of the clip are {coma(peor, 1)} frames off. If you can see it, cut the clip "
                    "in half and move it by one frame.",
                    f"por la deriva de su reloj, en las puntas del vídeo hay {coma(peor, 1)} fotogramas de error. Si se nota, "
                    "corta por la mitad y mueve un fotograma."))
    return lista + avisos


def informe(tomas: list[Toma], sueltas: list, carpeta, ahora: datetime.datetime, por_mirar: list[str],
            notas: list[str], validado: str, vaciar: list[str] | None = None) -> str:
    piezas = [(t, c, p) for t in tomas for c in t.colocadas for p in c.piezas]
    seguros = sum(p.estado == "SEGURO" for *_, p in piezas)
    sin_sitio = sum(len(n.g.trozos) for n, _ in sueltas)
    dudosos = len(piezas) - seguros + sin_sitio
    camaras = len({c.nodo.letra for _, c, _ in piezas} | {n.letra for n, _ in sueltas})
    videos = len(piezas) + sin_sitio
    li = [f"CUADRA · {di(f'{ahora:%-d %b %Y %H:%M}', f'{ahora:%d/%m/%Y %H:%M}')}", f"{di('Folder', 'Carpeta')}: {carpeta}", "",
          di(f"{plural(len(tomas), 'take', 'takes')}, {plural(camaras, 'camera', 'cameras')}, {plural(videos, 'clip', 'clips')}: "
             f"{seguros} sure and {dudosos} doubtful.",
             f"{plural(len(tomas), 'toma', 'tomas')}, {plural(camaras, 'cámara', 'cámaras')}, {plural(videos, 'vídeo', 'vídeos')}: "
             f"{plural(seguros, 'seguro', 'seguros')} y {plural(dudosos, 'dudoso', 'dudosos')}."), ""]
    li += [di("WHAT TO CHECK", "QUÉ TIENES QUE MIRAR")]
    li += [f"  {i}. {x}" for i, x in enumerate(por_mirar, 1)] or [
        di("  Nothing: everything has lined up by sound.", "  Nada: todo ha cuadrado por el sonido.")]
    if vaciar:
        li += ["", di("CAN THE CARDS BE WIPED?", "¿SE PUEDEN VACIAR LAS TARJETAS?")] + [f"  {x}" for x in vaciar]
    for t in tomas:
        fps = float(t.fps)
        extra = (di(f" (take {t.del_parte} in the take log)", f" (toma {t.del_parte} del parte)")
                 if t.del_parte and t.del_parte != t.numero else "")
        li += ["", di(f"TAKE {t.numero}{extra} · lasts {reloj(t.dur)} · {por_segundo(fps)} frames per second · "
                      f"reference {t.ref.letra} · sound from {camara_del_sonido(t)}",
                      f"TOMA {t.numero}{extra} · dura {reloj(t.dur)} · {por_segundo(fps)} fotogramas por segundo · "
                      f"referencia {t.ref.letra} · sonido de {camara_del_sonido(t)}")]
        for letra in t.letras:
            li.append(f"  {di('Camera', 'Cámara')} {letra}")
            suyas = [(c, p) for c in t.colocadas if c.nodo.letra == letra for p in c.piezas]
            for c, p in sorted(suyas, key=lambda x: x[1].fotograma):
                li.append(f"    {p.trozo.nombre}  {di('starts at', 'entra en')} {reloj(p.fotograma / fps, 2)}  "
                          f"{di('lasts', 'dura')} {reloj(p.largo / fps)}  {en_palabras(p.estado)}")
                li.append(f"      {_como(c, p, fps)}")
            for a, b in huecos_que_importan(t, letra):
                desde, hasta, dura = reloj(a / fps, 1), reloj(b / fps, 1), cuanto(a, b, t.fps)
                li.append(di(f"    No picture from {desde} to {hasta} ({dura})", f"    Sin imagen de {desde} a {hasta} ({dura})"))
        if t.cruce:
            ms = coma(abs(t.cruce[1]) * 1000, 1)
            li.append(di(f"  Cross-check: {t.cruce[0]} compared with each other are {ms} ms away from what {t.ref.letra} says.",
                         f"  Comprobación: {t.cruce[0]} comparadas entre sí se separan {ms} ms de lo calculado con {t.ref.letra}."))
        if t.marcas:
            li.append(di("  Markers", "  Marcadores"))
            li += [f"    {reloj(f / fps, 1)}  {texto}" for f, texto, _ in sorted(t.marcas)]
    if notas:
        li += ["", di("OTHER THINGS ABOUT THE CAMERAS", "OTRAS COSAS DE LAS CÁMARAS")] + [f"  - {x}" for x in notas]
    li += ["", di("HOW TO READ THIS", "CÓMO LEERLO"),
           di("  - SURE: the sound agrees at several points of the clip. DOUBTFUL: the sound does not fully confirm it.",
              "  - SEGURO: el sonido coincide en varios puntos del vídeo. DUDOSO: el sonido no lo confirma del todo."),
           di("  - What lines up is the sound, and sound takes time: a camera 10 meters (33 feet) farther away hears it 29 ms late "
              "(less than one frame at 25).",
              "  - Se cuadra el sonido, que tarda: una cámara 10 metros más lejos lo oye 29 ms tarde (menos de un fotograma a 25)."),
           f"  - {validado}",
           di("  - The clips have not been touched. The exact numbers are in desfases.json.",
              "  - Los vídeos no se han tocado. Los números exactos están en desfases.json.")]
    return "\n".join(li) + "\n"


def desfases(tomas: list[Toma], sueltas: list, carpeta, ahora: datetime.datetime) -> dict:
    def pieza(c, p, fps):
        return {"letra": c.nodo.letra, "fichero": str(p.trozo.ruta.relative_to(carpeta)), "estado": p.estado,
                "inicio_s": round(p.pos, 5), "inicio_fotograma": p.fotograma, "recorte_fotogramas": p.recorte,
                "dura_fotogramas": p.largo, "deriva_ppm": round(c.deriva * 1e6, 2), "deriva_medida": c.deriva_medida,
                "error_en_puntas_fotogramas": round(p.error * fps, 3), "margen_ms": round(c.margen * 1000, 2),
                "metodo": c.metodo, "duda": p.duda, "codigo_inicio": p.trozo.codigo}

    def puntos(c):
        return [{"segundo": round(q.y, 2), "desfase_s": round(q.desfase, 5), "parecido": round(q.r, 3),
                 "destaca": round(min(q.destaca, 99), 2), "cuenta": q.cuenta} for q in c.medida.puntos] if c.medida else []

    return {
        "formato": "multiview-offsets", "version": 1, "creado": ahora.isoformat(timespec="seconds"),
        "carpeta": str(carpeta),
        "convencion": di("inicio_s: second of the take's timeline at which the file starts. "
                         "Second of the take = inicio_s + (1 + deriva_ppm/1e6) * second of the file, centered on its middle.",
                         "inicio_s: segundo de la línea de tiempo de la toma en el que empieza el fichero. "
                         "Segundo de la toma = inicio_s + (1 + deriva_ppm/1e6) * segundo del fichero, centrado en su mitad."),
        "tomas": [{"numero": t.numero, "toma_del_parte": t.del_parte, "referencia": t.ref.letra,
                   "sonido": camara_del_sonido(t), "fps": str(t.fps), "dura_fotogramas": t.fotogramas,
                   "ficheros": [pieza(c, p, float(t.fps)) for c in t.colocadas for p in c.piezas],
                   "puntos": [{"letra": c.nodo.letra, "grabacion": c.nodo.g.nombre, "medidas": puntos(c)}
                              for c in t.colocadas if c.medida],
                   "sin_imagen": [{"letra": x, "de": a, "a": b} for x in t.letras for a, b in huecos(t, x)],
                   "marcadores": [{"fotograma": f, "texto": x, "atender": q} for f, x, q in sorted(t.marcas)]}
                  for t in tomas],
        "sin_colocar": [{"letra": n.letra, "ficheros": [str(x.ruta.relative_to(carpeta)) for x in n.g.trozos],
                         "motivo": porque} for n, porque in sueltas]}
