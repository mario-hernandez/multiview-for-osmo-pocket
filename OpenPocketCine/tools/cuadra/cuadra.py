#!/usr/bin/env python3
"""From the cards of several cameras to a Final Cut multicam lined up by sound. See README.md."""

import argparse
import datetime
import json
import os
import statistics
import subprocess
import sys
from pathlib import Path

from idioma import a_lo_ancho, di, elegir

PYTHON = (3, 10)


def separar_idioma(argv: list) -> tuple:
    """Takes --lang out of the command, wherever it is. Returns the parser that explains it, and the rest of the command."""
    p = argparse.ArgumentParser(prog="cuadra.py", add_help=False, allow_abbrev=False)
    lang = p.add_argument("--lang", choices=("en", "es"))
    dicho, resto = p.parse_known_args(argv)
    elegir(dicho.lang)
    lang.help = di("language of everything it writes (if you leave it out, the Mac's)",
                   "idioma de todo lo que escribe (si no lo dices, el del Mac)")
    return p, resto


def otro_python() -> str:
    """Another Python of this Mac that has what this one lacks, or "": the ones in the PATH and conda's, often outside it.

    Apple's is left out: it is too old, and on a Mac without the developer tools just asking for it opens a window.
    """
    prueba = f"import sys, numpy, scipy; sys.exit(sys.version_info < {PYTHON})"
    hallados = [Path(d) / "python3" for d in os.get_exec_path() if os.path.isabs(d) and d != "/usr/bin"]
    hallados += [p for g in ("*conda*", "*forge*") for p in sorted(Path.home().glob(f"{g}/bin/python3"))]
    for p in dict.fromkeys(str(p) for p in hallados if os.access(p, os.X_OK) and not p.samefile(sys.executable)):
        if subprocess.run([p, "-c", prueba], stdin=subprocess.DEVNULL, capture_output=True, check=False).returncode == 0:
            return p
    return ""


try:
    if sys.version_info < PYTHON:
        raise ImportError
    import numpy  # noqa: F401
    import scipy  # noqa: F401
except ImportError:
    separar_idioma(sys.argv[1:])
    if __name__ == "__main__" and (mejor := otro_python()):
        os.execv(mejor, [mejor, *sys.argv])
    if sys.version_info < PYTHON:
        sys.exit(di("Cuadra needs Python 3.10 or later, with numpy and scipy.",
                    "Hace falta Python 3.10 o posterior, con numpy y scipy."))
    sys.exit(di("numpy and scipy are missing. Install them with: python3 -m pip install numpy scipy",
                "Faltan numpy y scipy. Instálalos con: python3 -m pip install numpy scipy"))

import parte as partes
import volcar as copia
from camaras import Camaras, hay_terminal, preguntar_en_terminal, repartir
from fcpxml import escribir, validar
from informe import desfases, informe, pendientes, plural
from inventario import coma, inventariar, por_segundo, reloj, reloj_adelantado
from sincronia import Sonido
from tarjetas import se_puede_vaciar
from tomas import Cuadre, Nodo, Toma, cuanto, en_palabras, huecos_que_importan, repartir_en_fotogramas

PARTE_CERCA = 5.0  # seconds: twice what a note of the iPhone may be late


def diferencias(grabs: dict, letras: dict[str, str]) -> list[str]:
    """What is not the same in all cameras, and clocks that are wrong."""
    notas = []

    def valores(que):
        return {letras[c]: sorted({que(t) for g in lista for t in g.trozos}) for c, lista in grabs.items()}

    for frase, que in (
            (di("The frame rate is not the same", "Los fotogramas por segundo no coinciden"), lambda t: por_segundo(t.fps)),
            (di("The resolution is not the same", "La resolución no coincide"), lambda t: t.resolucion),
            (di("The color is not the same", "El color no coincide"), lambda t: t.color),
            (di("The white balance is not the same", "El balance de blancos no coincide"), lambda t: t.balance)):
        v = valores(que)
        if len({x for xs in v.values() for x in xs}) > 1:
            notas.append(f"{frase}: " + "; ".join(f"{k}: {', '.join(xs)}" for k, xs in sorted(v.items())) + ".")
    for c, lista in grabs.items():
        horas = max(reloj_adelantado(t) for g in lista for t in g.trozos)
        if horas:
            notas.append(di(f"The clock of {letras[c]} is at least {coma(horas, 1)} hours fast. It does not change how the clips "
                            "line up, only the time in their file names.",
                            f"El reloj de {letras[c]} va al menos {coma(horas, 1)} horas adelantado. No afecta al cuadre, "
                            "solo a la hora que lleva el nombre de los vídeos."))
        for g in lista:
            for t in g.trozos:
                notas += [f"{letras[c]} · {t.nombre}: {a}." for a in t.avisos]
    return notas


def orden_mirar(a) -> int:
    memoria = Camaras()
    grabs, malos, uniones = inventariar(a.carpeta, memoria.huella)
    if not grabs:
        print(di(f"There are no clips in {a.carpeta} that can be read.", f"En {a.carpeta} no hay vídeos que pueda leer."))
        for n, porque in malos:
            print(f"  {n}: {porque}")
        return 1
    todos = [t for lista in grabs.values() for g in lista for t in g.trozos]
    dura, gb = reloj(sum(float(t.dur) for t in todos)), coma(sum(t.bytes for t in todos) / 1e9, 1)
    print(di(f"{plural(len(grabs), 'camera', 'cameras')}, {plural(len(todos), 'clip', 'clips')}, {dura} in all, {gb} GB",
             f"{plural(len(grabs), 'cámara', 'cámaras')}, {plural(len(todos), 'vídeo', 'vídeos')}, {dura} en total, {gb} GB"))
    rotulos = {}
    for i, (c, lista) in enumerate(grabs.items(), 1):
        letra = memoria.letra(c)
        rotulos[c] = letra or di(f"camera {i}", f"cámara {i}")
        quien = di(f"letter {letra}", f"letra {letra}") if letra else di("no letter yet", "aún sin letra")
        if c.startswith("carpeta:"):
            quien += di("; the clip does not say which camera made it, so its folder tells it apart",
                        "; el vídeo no dice de qué cámara es, la distingo por su carpeta")
        cuantas = di(plural(len(lista), "take", "takes"), plural(len(lista), "toma", "tomas"))
        print(f"\n{di('CAMERA', 'CÁMARA')} {i} · {lista[0].trozos[0].modelo} · {quien} · {cuantas}")
        for n, g in enumerate(lista, 1):
            en = di(f" in {len(g.trozos)} pieces", f" en {len(g.trozos)} trozos") if len(g.trozos) > 1 else ""
            print(f"  {di('Take', 'Toma')} {n} · {reloj(g.dur)}{en}")
            for t in g.trozos:
                sonido = {0: di("NO SOUND", "SIN SONIDO"), 1: di("with sound", "con sonido")}.get(
                    t.pistas_audio, di(f"{t.pistas_audio} sound tracks", f"{t.pistas_audio} pistas de sonido"))
                codigo = di(f"timecode {t.codigo or 'none'}", f"código {t.codigo or 'no lleva'}")
                print(f"    {t.nombre}  {reloj(float(t.dur), 1)}  {t.resolucion} {di('at', 'a')} {por_segundo(t.fps)}  "
                      f"{t.color}  {t.balance}  {t.lente}  {sonido}  {codigo}")
    avisos = [di(f"Cannot read {n}: {porque}.", f"No se puede leer {n}: {porque}.") for n, porque in malos]
    avisos += [x for v in uniones.values() for x in v] + diferencias(grabs, rotulos)
    if len(grabs) == 1:
        avisos.append(di("All the clips are from one camera: there is nothing to line up.",
                         "Solo hay vídeos de una cámara: no hay nada que cuadrar."))
    print(di("\nNOTES", "\nAVISOS"))
    for x in avisos or [di("none", "ninguno")]:
        print(f"  - {x}")
    return 0


def poner_letras(a, grabs: dict, memoria: Camaras, el_parte, notas: list[str], graves: list[str]
                 ) -> tuple[dict[str, str], set[str]]:
    """Letter of each camera, and the letters that may be another camera's: no card is called empty on those."""
    nombres = {el_parte.nombre(x): x for x in el_parte.letras() if el_parte.nombre(x)} if el_parte else {}
    preguntar = preguntar_en_terminal if hay_terminal() else None
    if el_parte and not a.letras:
        del_parte = partes.quien_es_quien(el_parte, grabs)
        if not del_parte:
            conocidas = {c: nombres.get(memoria.nombre_parte(c) or "") for c in grabs}
            del_parte = conocidas if all(conocidas.values()) else {}
        if del_parte:
            for c, letra in del_parte.items():
                if memoria.letra(c) not in (None, letra):
                    notas.append(di(f"In this shoot, the camera that is usually {memoria.letra(c)} was {letra} on the iPhone. "
                                    f"It is {letra} here, as in the take log.",
                                    f"En este rodaje la cámara {memoria.letra(c)} de siempre salía como {letra} en el iPhone. "
                                    f"Uso {letra}, como en el parte."))
                memoria.apuntar(c, nombre_parte=el_parte.nombre(letra), modelo=grabs[c][0].trozos[0].modelo)
                if not memoria.letra(c) and letra not in {v.get("letra") for v in memoria.datos["camaras"].values()}:
                    memoria.apuntar(c, letra=letra)
            # Remembered at the end, once the sound has not denied the take log.
            return del_parte, {x for c, x in del_parte.items() if not c.startswith("carpeta:") and memoria.letra(c) != x}
    letras, provisionales = repartir(grabs, memoria, a.letras, preguntar)
    dudosas = {x for c, x in letras.items() if provisionales or nombres.get(memoria.nombre_parte(c) or "", x) != x}
    if provisionales:
        orden = ", ".join(di(f"{letras[c]} = the one with {g[0].nombre}", f"{letras[c]} = la de {g[0].nombre}")
                          for c, g in grabs.items())
        graves.append(di(f"Letters not confirmed: {orden}. If that is wrong, run this again with --letters and they will be "
                         "remembered.",
                         f"Letras sin confirmar: {orden}. Si no es así, repite con --letras; las recordaré."))
    elif el_parte:
        for c, letra in letras.items():
            if not c.startswith("carpeta:"):
                memoria.apuntar(c, nombre_parte=el_parte.nombre(letra))
    return letras, dudosas


def leer_parte(a, grabs: dict, notas: list[str], graves: list[str]):
    """The take log of this shoot, or None. One that does not belong is worse than none: it moves marks and letters."""
    ruta = a.parte
    if not ruta:
        hallados = partes.buscar_partes(a.carpeta)
        if len(hallados) > 1:
            cuales = ", ".join(p.name for p in hallados)
            graves.append(di(f"There are {len(hallados)} take logs in the folder ({cuales}), so none is used. Run this again with "
                             "--take-log and the right one.",
                             f"Hay {len(hallados)} partes de rodaje en la carpeta ({cuales}) y no elijo: "
                             "no uso ninguno. Repite con --parte y el que toque."))
        if len(hallados) != 1:
            return None
        ruta = hallados[0]
    try:
        el_parte = partes.Parte(ruta)
    except (OSError, ValueError, AttributeError, TypeError) as e:
        print(di(f"Cannot read the take log {ruta}: {e}. Going on without it.", f"No puedo leer el parte {ruta}: {e}. Sigo sin él."))
        notas.append(di(f"The take log {ruta.name} cannot be read, so there are no marks and no incidents.",
                        f"El parte {ruta.name} no se puede leer; no hay marcas ni incidencias."))
        return None
    if porque := partes.es_de_otro_dia(el_parte, grabs):
        if not a.parte:
            graves.append(di(f"The take log {ruta.name} {porque}: it looks like another shoot, so it is not used. If it is the "
                             f"right one, run this again with --take-log \"{ruta}\".",
                             f"El parte {ruta.name} {porque}: parece de otro rodaje y no lo uso. Si es el suyo, repite con "
                             f"--parte \"{ruta}\"."))
            return None
        graves.append(di(f"The take log {ruta.name} {porque}. It is used because you asked for it: check the letters and the marks.",
                         f"El parte {ruta.name} {porque}. Lo uso porque me lo has pedido: comprueba las letras y las marcas."))
    print(di(f"Using the take log {ruta.name}.", f"Uso el parte {ruta.name}."))
    return el_parte


def parte_desmentido(tomas: list[Toma]) -> str:
    """The sound knows how the cameras sit between them. If the take log says otherwise, it is from another shoot."""
    peor, donde = 0.0, None
    for t in tomas:
        horas = [c.nodo.hora - c.desfase for c in t.colocadas if c.nodo.hora is not None and c.estado == "SEGURO"]
        if len(horas) > 1 and (d := max(horas) - min(horas)) > max(peor, PARTE_CERCA):
            peor, donde = d, t
    return "" if donde is None else di(
        f"The take log does not agree with the sound: in take {donde.numero} it puts the cameras {coma(peor, 1)} s away from "
        "where they are. It looks like another shoot, so its marks are left out. Check the letters of the cameras too.",
        f"El parte no cuadra con lo que se oye: en la toma {donde.numero} separa las cámaras {coma(peor, 1)} s de donde están. "
        "Parece de otro rodaje: no pongo sus marcas. Comprueba también las letras de las cámaras.")


def poner_marcas(toma: Toma, el_parte) -> None:
    """Marks and incidents from the take log, plus gaps and doubts found here, as Final Cut markers."""
    def fotograma(s: float) -> int:
        return min(max(0, round(s * float(toma.fps))), toma.fotogramas - 1)

    anclas = [c.nodo.hora - c.desfase for c in toma.colocadas if c.nodo.hora is not None]
    contadas = []
    if anclas:
        cero = statistics.median(anclas) + toma.origen
        for i, (h, nota, _) in enumerate([m for m in el_parte.marcas if -5 <= m[0] - cero <= toma.dur + 5], 1):
            toma.marcas.append((fotograma(h - cero), f"{di('Mark', 'Marca')} {i}" + (f" · {nota}" if nota else ""), False))
        for h, letra, tipo, texto, _ in el_parte.incidencias:
            if -5 <= h - cero <= toma.dur + 5:
                toma.marcas.append((fotograma(h - cero), " · ".join(filter(None, (letra, partes.que_paso(tipo), texto))), True))
                contadas.append((letra, h - cero))
    for letra in toma.letras:
        for a, b in huecos_que_importan(toma, letra):
            s = a / float(toma.fps)
            if not any(x == letra and abs(h - s) < 5 for x, h in contadas):
                toma.marcas.append((min(a, toma.fotogramas - 1), f"{letra} · {di('no picture for', 'sin imagen durante')} "
                                    f"{cuanto(a, b, toma.fps)}", True))
    for c in toma.colocadas:
        for p in c.piezas:
            if p.estado == "DUDOSO":
                toma.marcas.append((min(p.fotograma, toma.fotogramas - 1),
                                    f"{en_palabras('DUDOSO')} · {c.nodo.letra} · {p.trozo.nombre}: "
                                    + di("check that it lines up", "comprueba el cuadre"), True))


def comparar_con_parte(tomas: list[Toma], el_parte) -> list[str]:
    """Numbers the takes as in the take log and says which files are missing."""
    del_nodo = {id(t.grab): t.toma for t in el_parte.tramos if t.grab}
    for t in tomas:
        suyas = sorted({del_nodo[id(c.nodo.g)] for c in t.colocadas if id(c.nodo.g) in del_nodo})
        t.del_parte = suyas[0] if suyas else None
    numeros = [t.del_parte for t in tomas]
    if all(numeros) and len(set(numeros)) == len(numeros):
        for t in tomas:
            t.numero = t.del_parte
    if el_parte.tramos and not del_nodo:
        return [di("The take log does not fit any of these clips, neither by time nor by length, so its marks are left out. "
                   "Check that it is the one of this shoot.",
                   "El parte no encaja con ninguno de estos vídeos, ni por la hora ni por lo que duran: no pongo sus marcas. "
                   "Mira si es el de este rodaje.")]
    con_video = {t.toma for t in el_parte.tramos if t.grab}
    avisos = []
    for t in el_parte.tramos:
        if t.grab is None and t.toma in con_video:
            dura = f"{di(' for', ',')} {reloj(t.fin - t.inicio)}" if t.fin else ""
            cuando = datetime.datetime.fromtimestamp(t.inicio)
            avisos.append(di(f"The take log says that {t.letra} recorded in take {t.toma} from {cuando:%H:%M:%S}{dura}, and no clip "
                             "in the folder matches it. Check whether it still has to be copied.",
                             f"El parte dice que {t.letra} grabó en la toma {t.toma} desde las {cuando:%H:%M:%S}{dura}, y no "
                             "reconozco ese vídeo en la carpeta. Mira si falta por copiar."))
    # Two shoots of one day may share a take log: a take with no clip here is one line, not one per camera.
    if otras := [t for t in el_parte.tramos if t.toma not in con_video]:
        n = sorted({t.toma for t in otras})
        varias = f"{', '.join(map(str, n[:-1]))} {di('and', 'y')} {n[-1]}"
        cuales = di(f"take {n[0]}", f"la toma {n[0]}") if len(n) == 1 else di(f"takes {varias}", f"las tomas {varias}")
        de = datetime.datetime.fromtimestamp(min(t.inicio for t in otras))
        a = datetime.datetime.fromtimestamp(max(t.fin or t.inicio for t in otras))
        avisos.append(di(f"The take log also has {cuales} ({de:%H:%M}-{a:%H:%M}), and no clip in the folder is from then. If that "
                         "is part of this shoot too, check whether it still has to be copied.",
                         f"El parte trae también {cuales} ({de:%H:%M}-{a:%H:%M}) y no reconozco en la carpeta ningún vídeo "
                         "de entonces. Si eso también es de este rodaje, mira si falta por copiar."))
    return avisos


def sitio_de_salida(a, ahora: datetime.datetime) -> Path:
    base = a.salida or a.carpeta / "_cuadra" / f"{ahora:%Y-%m-%d_%H%M}"
    d, n = base, 2
    while d.exists() and any(d.iterdir()):  # never on top of an earlier result
        d, n = base.with_name(f"{base.name}-{n}"), n + 1
    d.mkdir(parents=True, exist_ok=True)
    return d


def colocar(nodos: list[Nodo]) -> tuple[Cuadre, list[Toma], list]:
    cuadre = Cuadre(nodos, lambda x: print(x, flush=True))
    cuadre.escuchar()
    print(di("Placing the takes…", "Colocando las tomas…"), flush=True)
    tomas, sueltas = cuadre.tomas()
    for i, t in enumerate(tomas, 1):
        t.numero = i
        cuadre.cruzar(t)
        repartir_en_fotogramas(t)
    return cuadre, tomas, sueltas


def orden_cuadrar(a) -> int:
    ahora = datetime.datetime.now().astimezone()
    memoria, notas, graves = Camaras(), [], []
    print(di("Reading the headers of the clips…", "Leyendo las cabeceras de los vídeos…"), flush=True)
    grabs, malos, uniones = inventariar(a.carpeta, memoria.huella)
    if not grabs:
        print(di(f"There are no clips in {a.carpeta} that can be read.", f"En {a.carpeta} no hay vídeos que pueda leer."))
        return 1
    try:
        salida = sitio_de_salida(a, ahora)
    except OSError as e:
        print(di(f"Cannot write the result ({e.strerror or e}). Say where with --out FOLDER.",
                 f"No puedo escribir el resultado ({e.strerror or e}). Dime dónde con --salida CARPETA."))
        return 2
    el_parte = leer_parte(a, grabs, notas, graves)
    letras, dudosas = poner_letras(a, grabs, memoria, el_parte, notas, graves)
    horas = partes.poner_hora(el_parte, grabs, letras) if el_parte else {}
    nodos = [Nodo(letras[c], c, g, Sonido(g), horas.get(id(g))) for c, lista in grabs.items() for g in lista]
    nodos.sort(key=lambda n: (n.letra, n.g.trozos[0].creado or 0, n.g.nombre))

    cuadre, tomas, sueltas = colocar(nodos)
    if el_parte and (no_es := parte_desmentido(tomas)):
        graves.append(no_es)
        for n in nodos:
            n.hora = None
        cuadre, tomas, sueltas = colocar(nodos)  # again, without what the take log said
        el_parte = None
    elif el_parte:
        memoria.guardar()
    faltan = comparar_con_parte(tomas, el_parte) if el_parte else []
    for t in tomas:
        poner_marcas(t, el_parte)

    xml = escribir(tomas, sueltas, f"Multiview · {a.carpeta.name}")
    vale, porque = validar(xml)
    validado = {True: di("The Final Cut project follows Apple's FCPXML 1.11 definition.",
                         "El proyecto de Final Cut cumple la definición FCPXML 1.11 de Apple."),
                False: di("WARNING: the Final Cut project does not follow Apple's definition and may not open.",
                          "ATENCIÓN: el proyecto de Final Cut no cumple la definición de Apple y puede no abrirse."),
                None: di(f"The Final Cut project could not be checked: {porque}.",
                         f"No he podido comprobar el proyecto de Final Cut: {porque}.")}[vale]
    if len(grabs) == 1:
        notas.insert(0, di("All the clips are from one camera: there was nothing to line up.",
                           "Solo hay vídeos de una cámara: no había nada que cuadrar."))
    por_mirar = pendientes(tomas, sueltas, graves + faltan + cuadre.avisos + (el_parte.avisos if el_parte else []), malos)
    if vale is False:
        por_mirar.insert(0, validado)
        print(porque, file=sys.stderr)
    notas += [x for v in uniones.values() for x in v] + diferencias(grabs, letras)
    vaciar = se_puede_vaciar(el_parte, grabs, letras, malos, a.carpeta, dudosas) if el_parte else []
    texto = informe(tomas, sueltas, a.carpeta, ahora, por_mirar, notas, validado, vaciar)

    (salida / f"{a.carpeta.name}.fcpxml").write_bytes(xml)
    (salida / "desfases.json").write_text(
        json.dumps(desfases(tomas, sueltas, a.carpeta, ahora), ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    completo = salida / di("REPORT.txt", "INFORME.txt")
    completo.write_text(texto, encoding="utf-8")
    print("\n" + a_lo_ancho(texto.split(di("\nTAKE ", "\nTOMA "))[0].split(di("\nHOW TO READ THIS", "\nCÓMO LEERLO"))[0].rstrip()))
    print(di("\nTo open it in Final Cut:  ", "\nPara abrirlo en Final Cut:  ") + f"open \"{salida / (a.carpeta.name + '.fcpxml')}\"")
    print(di("The whole report:         ", "El informe entero:          ") + f"open \"{completo}\"")
    return 0 if vale is not False else 1


def orden_volcar(a) -> int:
    try:
        Camaras().estrenar()
        return 0 if copia.volcar(a.origen, a.destino, Camaras(), a.letras) else 3
    except copia.Parada as e:
        print(f"\n{e}")
        return 2
    except OSError as e:
        print(di(f"\nCannot write there: {e.strerror or e}. The card has not been touched.",
                 f"\nNo puedo escribir ahí: {e.strerror or e}. No se ha tocado la tarjeta."))
        return 2


def principal(argv=None) -> int:
    idioma, argv = separar_idioma(argv)
    p = argparse.ArgumentParser(prog="cuadra.py", parents=[idioma], allow_abbrev=False, description=di(
        "From the cards to a Final Cut multicam lined up by sound.",
        "De las tarjetas a un multicámara de Final Cut cuadrado por el sonido."))
    sub = p.add_subparsers(dest="orden", required=True, metavar=di("COMMAND", "ORDEN"))

    def carpeta(x: str) -> Path:
        ruta = Path(x).expanduser().resolve()
        if not ruta.is_dir():
            raise argparse.ArgumentTypeError(di(f"cannot find the folder {ruta}", f"no encuentro la carpeta {ruta}"))
        return ruta

    def ruta(x: str) -> Path:
        return Path(x).expanduser().resolve()

    def orden(ingles: str, castellano: str, hace, ayuda: str):
        """Both names work in both languages; the help puts first the one of the language that is spoken."""
        este, otro = di((ingles, castellano), (castellano, ingles))
        s = sub.add_parser(este, aliases=[otro], parents=[idioma], allow_abbrev=False, help=ayuda)
        s.set_defaults(hace=hace)
        return s

    def opcion(s, ingles: str, castellano: str, valor: str, ayuda: str, **mas) -> None:
        s.add_argument(*di((ingles, castellano), (castellano, ingles)), dest=castellano[2:],
                       metavar=di(valor, castellano[2:].upper()), help=ayuda, **mas)

    v = orden("copy", "volcar", orden_volcar, di("copy the card of one camera and check that the copy is identical",
                                                 "copiar la tarjeta de una cámara y comprobar que la copia es idéntica"))
    v.add_argument("origen", type=ruta, metavar=di("card", "origen"))
    v.add_argument("destino", type=ruta, metavar=di("shoot", "destino"))
    opcion(v, "--letters", "--letras", "LETTER", di("letter of that camera, for example A", "letra de esa cámara, por ejemplo A"))
    m = orden("look", "mirar", orden_mirar, di("what is in a folder, without writing anything",
                                               "qué hay en una carpeta, sin escribir nada"))
    m.add_argument("carpeta", type=carpeta, metavar=di("folder", "carpeta"))
    c = orden("line-up", "cuadrar", orden_cuadrar, di("line the clips up by sound and prepare the multicam",
                                                      "cuadrar por el sonido y preparar el multicámara"))
    c.add_argument("carpeta", type=carpeta, metavar=di("folder", "carpeta"))
    opcion(c, "--take-log", "--parte", "FILE", di("take log of the iPhone (if it is in the folder, it is found by itself)",
                                                  "parte de rodaje del iPhone (si está en la carpeta, lo encuentra solo)"), type=ruta)
    opcion(c, "--out", "--salida", "FOLDER", di("where to leave the result (if not, in _cuadra inside the folder)",
                                                "dónde dejar el resultado (si no, en _cuadra dentro de la carpeta)"), type=ruta)
    opcion(c, "--letters", "--letras", "LETTERS", di('letters of the cameras in the order "look" shows them, for example A,C,B',
                                                     "letras de las cámaras en el orden de «mirar», por ejemplo A,C,B"))
    a = p.parse_args(argv)
    try:
        return a.hace(a)
    except KeyboardInterrupt:
        print(di("\nStopped. You can run the same command again: nothing has been lost or touched.",
                 "\nParado. Puedes repetir la misma orden: no se ha perdido ni tocado nada."))
        return 130


if __name__ == "__main__":
    if os.nice(0) < 10:
        os.nice(10)  # the Mac stays usable meanwhile
    sys.exit(principal())
