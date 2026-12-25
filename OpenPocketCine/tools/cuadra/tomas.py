"""Works out the takes: which recordings happened at the same time, and exactly where each one goes."""

from dataclasses import dataclass, field
from fractions import Fraction

from idioma import di
from inventario import Grabacion, Trozo, coma, por_segundo, reloj
from sincronia import Medida, Sonido, grueso, medir, se_repite

CLARO = 5.5  # a coarse peak this tall is worth checking wherever it is
PARECIDO = 0.7  # a second peak this close to the best one may be the same sound again


def en_palabras(estado: str) -> str:
    """The state of a clip as people read it. In desfases.json it is always SEGURO or DUDOSO."""
    return di({"SEGURO": "SURE", "DUDOSO": "DOUBTFUL"}[estado], estado)


def _repetido(donde: str) -> str:
    return di(f"its sound repeats itself and {donde}. Check it by the lips",
              f"su sonido se repite y {donde}. Compruébalo con los labios")


def _se_repite_a(salto: float) -> str:
    s = coma(abs(salto), 1)
    return _repetido(di(f"it also fits {s} s {'later' if salto > 0 else 'earlier'}",
                        f"también encaja {s} s {'después' if salto > 0 else 'antes'}"))


@dataclass(eq=False)
class Nodo:
    letra: str
    clave: str
    g: Grabacion
    son: Sonido
    hora: float | None = None  # iPhone time, from the take log


@dataclass
class Pieza:
    """One file on the timeline."""

    trozo: Trozo
    pos: float  # seconds on the timeline, exact
    estado: str
    nota: str
    error: float = 0.0  # what drift leaves at each end, seconds
    duda: str = ""  # why it is DUDOSO although the sound placed it
    fotograma: int = 0
    recorte: int = 0
    largo: int = 0


@dataclass
class Colocada:
    nodo: Nodo
    desfase: float  # start, on the reference's clock
    deriva: float = 0.0
    deriva_medida: bool = False
    estado: str = "DUDOSO"
    metodo: str = ""
    margen: float = 0.0
    medida: Medida | None = None
    duda: str = ""  # why it is DUDOSO although the sound agrees
    piezas: list[Pieza] = field(default_factory=list)

    @property
    def fin(self) -> float:
        return self.desfase + (1 + self.deriva) * self.nodo.g.dur


@dataclass
class Toma:
    ref: Nodo
    colocadas: list[Colocada]
    numero: int = 0
    del_parte: int | None = None
    fps: Fraction = Fraction(25)
    origen: float = 0.0
    fotogramas: int = 0
    cruce: tuple[str, float] | None = None
    marcas: list[tuple[int, str, bool]] = field(default_factory=list)  # frame, text, needs attention
    avisos: list[str] = field(default_factory=list)

    @property
    def letras(self) -> list[str]:
        return sorted({c.nodo.letra for c in self.colocadas})

    @property
    def dur(self) -> float:
        return float(self.fotogramas / self.fps)


class Cuadre:
    def __init__(self, nodos: list[Nodo], avisar=lambda _: None):
        self.nodos, self.avisar = sorted(nodos, key=lambda n: n.letra), avisar
        self.camaras = sorted({n.letra for n in nodos})
        self.comp = {n: {n: (0.0, 1.0)} for n in nodos}  # recordings tied by sound: position (a, m) of each
        self.enlaces: dict[tuple[str, str], float] = {}  # clock of camera 1 = clock of camera 2 + K
        self.probadas: dict[tuple, Medida] = {}
        self.pares: list[tuple[Nodo, Nodo, list[tuple[float, float]]]] = []
        self.repite: dict[frozenset, str] = {}  # two recordings whose sound fits in more than one place, and where
        self.avisos: list[str] = []

    # --- what is known before listening

    def reloj_entre(self, c1: str, c2: str) -> float | None:
        if c1 == c2:
            return 0.0
        vistos, cola = {c1: 0.0}, [c1]
        while cola:
            u = cola.pop(0)
            for (p, q), k in self.enlaces.items():
                for de, a, paso in ((p, q, k), (q, p, -k)):
                    if de == u and a not in vistos:
                        vistos[a] = vistos[u] + paso
                        cola.append(a)
        return vistos.get(c2)

    def previsto(self, x: Nodo, y: Nodo) -> tuple[float, str, float] | None:
        """Shift of y over x without its sound: (shift, how, margin)."""
        k = self.reloj_entre(x.letra, y.letra)
        if k is not None and x.g.reloj is not None and y.g.reloj is not None:
            return y.g.reloj + k - x.g.reloj, di("the camera clock", "el reloj de la cámara"), x.g.margen_reloj + y.g.margen_reloj
        if x.hora is not None and y.hora is not None:
            return y.hora - x.hora, di("the take log", "el parte del iPhone"), 1.0
        return None

    # --- listening

    def _probar(self, x: Nodo, y: Nodo, d: float, margen: float) -> Medida:
        llave = (id(x), x.son.pista, id(y), y.son.pista, round(d), round(margen, 1))
        if llave not in self.probadas:
            self.probadas[llave] = medir(x.son, y.son, d, margen)
        return self.probadas[llave]

    def _atar(self, x: Nodo, y: Nodo, m: Medida) -> None:
        cx, cy = self.comp[x], self.comp[y]
        ax, mx = cx[x]
        ay, my = cy[y]
        for n, (a, k) in list(cy.items()):  # n -> clock of y -> clock of x -> component of x
            en_y, ritmo = (a - ay) / my, k / my
            en_x, ritmo_x = m.x_de(en_y), (1 + m.deriva) * ritmo
            cx[n] = (ax + mx * en_x, mx * ritmo_x)
            self.comp[n] = cx
        if x.g.reloj is not None and y.g.reloj is not None and x.letra != y.letra:
            k = x.g.reloj + m.desfase - y.g.reloj
            antes = self.reloj_entre(x.letra, y.letra)
            if antes is None:
                self.enlaces[x.letra, y.letra] = k
            elif abs(antes - k) > 3:
                self.avisos.append(di(f"The clock of {x.letra} or of {y.letra} changed between takes ({coma(k - antes, 0)} s). "
                                      "The sound decides.",
                                      f"El reloj de {x.letra} o el de {y.letra} cambió entre tomas ({coma(k - antes, 0)} s). "
                                      "Manda el sonido."))

    def _sitio(self, x: Nodo, y: Nodo) -> float:
        """Where y starts on the clock of x. Only for two recordings already tied."""
        (ax, mx), (ay, _) = self.comp[x][x], self.comp[x][y]
        return (ay - ax) / mx

    def _cabe(self, x: Nodo, y: Nodo, m: Medida) -> bool:
        """One camera cannot record twice at the same time: if tying them would say so, the sound is a repeated one."""
        def tramos(nodo, comp):
            a0, m0 = comp[nodo]
            return [(n.letra, (a - a0) / m0, (a - a0) / m0 + k / m0 * n.g.dur) for n, (a, k) in comp.items()]
        suyos = [(letra, m.x_de(ini), m.x_de(fin)) for letra, ini, fin in tramos(y, self.comp[y])]
        return all(letra != otra or min(fin, f) - max(ini, i) < 1
                   for letra, ini, fin in tramos(x, self.comp[x]) for otra, i, f in suyos)

    def escuchar(self) -> None:
        self._oir([n for n in self.nodos if n.son.hay])
        self._enlazar()
        # A camera with a wireless mic has two tracks: if the first is mute or alone says nothing, the other one is tried.
        solos = [n for n in self.nodos if len(self.comp[n]) == 1 and n.son.otra_pista]
        if solos and len(self.camaras) > 1:
            primeras = {n: n.son for n in solos}
            for n in solos:
                n.son = n.son.otra_pista
            self._oir(solos)
            self._enlazar()
            for n, son in primeras.items():
                if len(self.comp[n]) == 1:
                    n.son = son
                else:
                    self.avisos.append(f"{n.letra} · {n.g.nombre}: " + di(
                        "its first sound track does not match the other cameras (microphone off?). "
                        "It has been lined up by the second one.",
                        "la primera pista de sonido no coincide con las otras cámaras (¿micrófono apagado?). "
                        "Lo he cuadrado con la segunda."))
        self._buscar_repetidos()

    def _oir(self, nuevos: list[Nodo]) -> None:
        for i, n in enumerate(nuevos, 1):
            self.avisar(di(f"Listening to {i} of {len(nuevos)}", f"Escuchando {i} de {len(nuevos)}")
                        + f": {n.letra} · {n.g.nombre}" + (di(" (second track)", " (segunda pista)") if n.son.pista else ""))
            n.son.env
        pares = [p for p in self.pares if p[0] not in nuevos and p[1] not in nuevos]
        con_sonido = [n for n in self.nodos if n.son.hay]
        for i, x in enumerate(con_sonido):
            for y in con_sonido[i + 1:]:
                if x.letra != y.letra and (x in nuevos or y in nuevos):
                    pares.append((x, y, grueso(x.son, y.son)))
        self.pares = sorted(pares, key=lambda p: (self._apoyos(p, pares), p[2][0][1] if p[2] else 0), reverse=True)

    def _enlazar(self) -> None:
        mejor = {}
        for x, y, picos in self.pares:
            mejor.setdefault(x, (x, y))
            mejor.setdefault(y, (x, y))
        fase, cambios = 1, True
        while cambios or fase == 1:
            if not cambios:
                fase = 2  # only now listen to what the clocks deny: the same music can sound in two takes
            cambios = False
            for x, y, picos in self.pares:
                if self.comp[x] is self.comp[y]:
                    continue
                pistas = []
                if (p := self.previsto(x, y)) and min(x.g.dur, p[0] + y.g.dur) - max(0, p[0]) >= 5:
                    pistas.append((p[0], max(1.0, p[2] + 0.5)))
                solo = (x, y) in (mejor[x], mejor[y]) and p is None
                if p is None or (fase == 2 and min(len(self.comp[x]), len(self.comp[y])) == 1):
                    pistas += [(d, 1.0) for d, z in picos
                               if (z >= CLARO or solo) and not (pistas and abs(d - pistas[0][0]) < pistas[0][1])]
                for d, margen in pistas:
                    m = self._probar(x, y, d, margen)
                    if m.seguro and self._cabe(x, y, m):
                        self._atar(x, y, m)
                        cambios = True
                        break

    def _buscar_repetidos(self) -> None:
        """The same song in two takes, a loop or an alarm fit in more than one place: then the sound alone proves nothing."""
        for x, y, picos in self.pares:
            if self.comp[x] is self.comp[y]:
                u, v = x, y
            else:  # y already sits with another recording of the camera of x, or the other way round
                u, v = next(((o, y) for o in self.comp[y] if o.letra == x.letra),
                            next(((x, o) for o in self.comp[x] if o.letra == y.letra), (None, None)))
            if u is None:
                continue
            aqui = self._sitio(u, v)
            for d, z in picos:
                mismos = u is x and v is y
                if z < (min(CLARO, PARECIDO * picos[0][1]) if mismos else CLARO) or (mismos and abs(d - aqui) < 0.5):
                    continue
                m = self._probar(x, y, d, 1.0)
                if not m.seguro or (mismos and abs(m.desfase - aqui) < 0.25):
                    continue
                if self._descartado(x, y, m.desfase, self._veces(u, v, aqui)):
                    continue
                otro = x if u is not x else y
                self.repite.setdefault(frozenset((u, v)), _se_repite_a(m.desfase - aqui) if mismos else
                                       _repetido(di("fits just as well with", "encaja igual de bien con")
                                                 + f" {otro.letra} · {otro.g.nombre}"))
                break

    def _descartado(self, x: Nodo, y: Nodo, otro: float, veces: int) -> bool:
        """Whether the take log or the clocks of more takes rule out that other place."""
        if x.hora is not None and y.hora is not None and abs(y.hora - x.hora - otro) > 4:
            return True
        return veces > max(1, self._veces(x, y, otro))  # one take does not back itself up

    def _cerca_igual(self, x: Nodo, y: Nodo, m: Medida) -> str:
        salto = se_repite(x.son, y.son, m)
        if salto is None or (abs(salto) > 3 and self._descartado(x, y, m.desfase + salto, self._veces(x, y, m.desfase))):
            return ""
        return _se_repite_a(salto)

    def _veces(self, x: Nodo, y: Nodo, d: float) -> int:
        """How many pairs of recordings of these two cameras would give the difference of clocks that this place means."""
        if x.g.reloj is None or y.g.reloj is None:
            return 1
        if x.letra > y.letra:  # the pairs go in the order of the letters
            x, y, d = y, x, -d
        k = x.g.reloj + d - y.g.reloj
        return sum(any((z >= CLARO or z >= PARECIDO * picos[0][1]) and abs(u.g.reloj + e - v.g.reloj - k) < 3
                       for e, z in picos)
                   for u, v, picos in self.pares if (u.letra, v.letra) == (x.letra, y.letra)
                   and u.g.reloj is not None and v.g.reloj is not None)

    @staticmethod
    def _apoyos(par: tuple, pares: list) -> int:
        """How many pairs of the same two cameras give the same difference of clocks."""
        def reloj(x, y, picos):
            if not picos or picos[0][1] < CLARO or x.g.reloj is None or y.g.reloj is None:
                return None
            return x.g.reloj + picos[0][0] - y.g.reloj
        k = reloj(*par)
        if k is None:
            return 0
        return sum((o := reloj(*q)) is not None and abs(o - k) < 3 for q in pares
                   if (q[0].letra, q[1].letra) == (par[0].letra, par[1].letra))

    # --- takes

    def tomas(self) -> tuple[list[Toma], list[tuple[Nodo, str]]]:
        """Takes in order, and the recordings nobody can place."""
        grupos = []
        for n in self.nodos:
            if not any(self.comp[n] is g for g in grupos):
                grupos.append(self.comp[n])
        grupos.sort(key=lambda g: (len(g), max(n.g.dur for n in g)), reverse=True)
        hechas: list[Toma] = []
        sueltas: list[tuple[Nodo, str]] = []
        for g in grupos:
            sitio = self._sitio_por_reloj(g, hechas) if hechas else None
            if sitio:
                toma, mov, como, margen, ancla = sitio
                a0, m0 = g[ancla]
                for n, (a, _) in g.items():
                    porque = (di("its sound does not confirm it", "su sonido no confirma el sitio") if n.son.hay
                              else di("it has no sound", "no tiene sonido"))
                    toma.colocadas.append(Colocada(n, mov + (a - a0) / m0, metodo=f"{di('by', 'por')} {como}; {porque}",
                                                   margen=margen))
                continue
            if len(g) == 1 and len(self.camaras) > 1:
                n = next(iter(g))
                situada = any(self.previsto(o, n) for o in self.nodos if o.letra != n.letra)
                if not situada:
                    sueltas.append((n, di("it has no sound", "no tiene sonido") if not n.son.hay else
                                    di("it lasts less than 5 seconds, too little to line it up by sound",
                                       "dura menos de 5 segundos, muy poco para cuadrarlo por el sonido") if n.g.dur < 5 else
                                    di("its sound does not match any other camera",
                                       "su sonido no coincide con el de ninguna otra cámara")))
                    continue
            hechas.append(self._toma_de(g))
        for t in hechas:
            if len(t.colocadas) == 1 and len(self.camaras) > 1:
                t.colocadas[0].metodo = di("only this camera was recording at that time", "a esa hora solo grababa esta cámara")
        for hora in (self._hora_parte, self._hora_reloj, lambda t: t.ref.g.trozos[0].creado or 0.0):
            if all(hora(t) is not None for t in hechas):
                hechas.sort(key=hora)
                break
        return hechas, sueltas

    @staticmethod
    def _hora_parte(t: Toma) -> float | None:
        return next((c.nodo.hora - c.desfase for c in t.colocadas if c.nodo.hora is not None), None)

    def _hora_reloj(self, t: Toma) -> float | None:
        k = self.reloj_entre(self.camaras[0], t.ref.letra)
        return None if k is None or t.ref.g.reloj is None else t.ref.g.reloj + k

    def _sitio_por_reloj(self, g: dict, hechas: list[Toma]):
        for toma in hechas:
            for n in sorted(g, key=lambda n: -n.g.dur):
                for c in toma.colocadas:
                    if c.estado == "DUDOSO" or c.nodo.letra == n.letra or not (p := self.previsto(c.nodo, n)):
                        continue
                    ini = c.desfase + p[0]
                    if min(c.fin, ini + n.g.dur) - max(c.desfase, ini) > 1:
                        return toma, ini, p[1], p[2], n
        return None

    def _toma_de(self, g: dict) -> Toma:
        largo = max(n.g.dur for n in g)
        ref = min((n for n in g if n.g.dur >= 0.95 * largo), key=lambda n: (n.letra, n.g.nombre))
        a0, m0 = g[ref]
        toma = Toma(ref, [Colocada(ref, 0.0, estado="SEGURO",
                                   metodo=di("it is the reference of the take", "es la referencia de la toma"))])
        for n, (a, k) in sorted(g.items(), key=lambda x: (x[0].letra, x[1][0])):
            if n is ref:
                continue
            d, ritmo = (a - a0) / m0, k / m0
            m = self._probar_fino(ref, n, d)
            duda = self.repite.get(frozenset((ref, n)), "") or (self._cerca_igual(ref, n, m) if m else "")
            if not m and not duda:
                duda = next((t for par, t in self.repite.items() if n in par), "")
            estado = "DUDOSO" if duda else "SEGURO"
            if m:
                toma.colocadas.append(Colocada(n, m.desfase, m.deriva, m.deriva_medida, estado, di("by sound", "por el sonido"),
                                               m.margen, m, duda))
            else:  # does not overlap the reference enough: goes through another camera
                toma.colocadas.append(Colocada(n, d, ritmo - 1, abs(ritmo - 1) > 0, estado,
                                               di("by sound, through another camera", "por el sonido, a través de otra cámara"),
                                               0.012, duda=duda))
        return toma

    def _probar_fino(self, ref: Nodo, n: Nodo, d: float) -> Medida | None:
        for llave, m in self.probadas.items():
            if llave[:4] == (id(ref), ref.son.pista, id(n), n.son.pista) and m.seguro and abs(m.desfase - d) < 0.1:
                return m
        m = medir(ref.son, n.son, d, 0.5)
        return m if m.seguro else None

    def cruzar(self, toma: Toma) -> None:
        """Compares two cameras that are not the reference. If their sound agrees too, the three are right."""
        otras = [c for c in toma.colocadas if c.medida and c.estado == "SEGURO"]
        for i, u in enumerate(otras):
            for v in otras[i + 1:]:
                if u.nodo.letra == v.nodo.letra or min(u.fin, v.fin) - max(u.desfase, v.desfase) < 10:
                    continue
                m = medir(u.nodo.son, v.nodo.son, v.desfase - u.desfase, 0.3)
                if not m.seguro:
                    continue
                medio = sum(p.y for p in m.puntos) / len(m.puntos)
                directo = u.medida.x_de(m.x_de(medio))
                toma.cruce = (f"{u.nodo.letra} {di('and', 'y')} {v.nodo.letra}", directo - v.medida.x_de(medio))
                return


# --- frames


def repartir_en_fotogramas(toma: Toma) -> None:
    """Turns seconds into frames. Whole files are placed by their centre, so drift splits evenly between both ends."""
    trozos = [t for c in toma.colocadas for t in c.nodo.g.trozos]
    cuenta: dict[Fraction, int] = {}
    for t in trozos:
        cuenta[t.fps] = cuenta.get(t.fps, 0) + t.dur
    toma.fps = max(cuenta, key=lambda f: (cuenta[f], f))
    if len(cuenta) > 1:
        ritmos = ", ".join(por_segundo(f) for f in sorted(cuenta))
        toma.avisos.append(di(f"The cameras run at different frame rates ({ritmos}). Final Cut adapts them, but the motion will "
                              "not look the same.",
                              f"Hay cámaras con distintos fotogramas por segundo ({ritmos}). Final Cut las adapta, pero el "
                              "movimiento no será igual."))
    fps = float(toma.fps)
    for c in toma.colocadas:
        g = c.nodo.g
        c.piezas = []
        for k, (t, ini) in enumerate(zip(g.trozos, g.inicios)):
            extra = c.medida.por_trozo.get(k, 0.0) if c.medida else 0.0
            extra = extra if abs(extra) > 0.008 else 0.0
            dur = float(t.dur)
            centro = c.desfase + (1 + c.deriva) * (ini + dur / 2) + extra
            estado, nota = c.estado, ""
            if c.medida and len(g.trozos) > 1:
                suyos = [p for p in c.medida.puntos if p.trozo == k and p.bueno]
                nota = (di(f"{len(suyos)} sound point{'s' if len(suyos) != 1 else ''} in this piece",
                           f"{len(suyos)} puntos de sonido en este trozo") if suyos else
                        di("no sound of its own to compare: it follows the previous piece by timecode",
                           "sin sonido propio que comparar: va detrás del anterior por código de tiempo"))
            if extra and len(g.trozos) > 1:
                nota += di(f"; corrected by {coma(extra * 1000, 0)} ms against the previous piece",
                           f"; corregido {coma(extra * 1000, 0)} ms respecto al trozo anterior")
            p = Pieza(t, centro - dur / 2, estado, nota, abs(c.deriva) * dur / 2, c.duda)
            if c.medida and len(otros := [q for q in c.medida.aparte if q.trozo == k]) > 1:
                salto = max((q.desfase - c.desfase - c.deriva * q.y for q in otros), key=abs)
                p.estado = "DUDOSO"
                desde, hasta, lejos = reloj(otros[0].y - ini), reloj(otros[-1].y - ini), coma(abs(salto) * fps, 1)
                p.duda = di(f"almost all its sound agrees, but between {desde} and {hasta} of that clip it is {lejos} frames off. "
                            "Watch the lips there",
                            f"casi todo su sonido coincide, pero entre {desde} y {hasta} de ese vídeo va {lejos} fotogramas "
                            "aparte. Mira los labios ahí")
            c.piezas.append(p)
    piezas = [p for c in toma.colocadas for p in c.piezas]
    toma.origen = round(min(p.pos for p in piezas) * fps) / fps  # after drift; the first picture falls on frame zero
    for p in piezas:
        p.pos -= toma.origen
    for letra in toma.letras:
        _alinear_angulo(toma, letra)
    toma.fotogramas = max(p.fotograma + p.largo for c in toma.colocadas for p in c.piezas)


def _alinear_angulo(toma: Toma, letra: str) -> None:
    """One angle cannot hold two clips at once: trims overlaps and closes the holes of under a frame between pieces."""
    fps = toma.fps
    fin, previa, previa_g = 0, None, None
    lista = sorted(((c, p) for c in toma.colocadas if c.nodo.letra == letra for p in c.piezas), key=lambda x: x[1].pos)
    for c, p in lista:
        exacto = p.pos * float(fps)
        p.fotograma = max(0, round(exacto))
        p.largo = p.trozo.fotogramas if p.trozo.fps == fps else int(p.trozo.dur * fps)
        if previa is not None:
            if c.nodo.g is previa_g and abs(exacto - fin) <= 0.75:
                p.fotograma = fin
            elif p.fotograma < fin:
                p.recorte = min(fin - p.fotograma, p.largo)
                p.fotograma, p.largo = p.fotograma + p.recorte, p.largo - p.recorte
                if p.recorte > 3:
                    p.estado = "DUDOSO"
                    s = coma(p.recorte / float(fps), 1)
                    p.duda = di(
                        f"it overlaps the previous clip of its own camera by {s} s; "
                        + ("its start has been trimmed on the timeline" if p.largo
                           else "it is covered completely and does not appear on the timeline"),
                        f"pisa {s} s al vídeo anterior de su misma cámara; "
                        + ("le he quitado el principio en la línea de tiempo" if p.largo
                           else "queda tapado entero y no sale en ella"))
        fin, previa, previa_g = max(fin, p.fotograma + p.largo), p, c.nodo.g


def huecos(toma: Toma, letra: str) -> list[tuple[int, int]]:
    """Frames of the take in which this camera has nothing: (from, to)."""
    piezas = sorted((p for c in toma.colocadas if c.nodo.letra == letra for p in c.piezas if p.largo > 0),
                    key=lambda p: p.fotograma)
    salida, fin = [], 0
    for p in piezas:
        if p.fotograma > fin:
            salida.append((fin, p.fotograma))
        fin = p.fotograma + p.largo
    if fin < toma.fotogramas:
        salida.append((fin, toma.fotogramas))
    return salida


def huecos_que_importan(toma: Toma, letra: str) -> list[tuple[int, int]]:
    """Leaves out the few seconds between one camera and the next when starting and stopping. In the middle every
    frame matters: a single one is a black flash."""
    return [(a, b) for a, b in huecos(toma, letra) if (b - a) > (5 * toma.fps if a == 0 or b == toma.fotogramas else 0)]


def cuanto(a: int, b: int, fps: Fraction) -> str:
    """Length of a hole, in words."""
    if b - a < fps:
        return f"{b - a} {di('frame', 'fotograma')}{'s' if b - a > 1 else ''}"
    return reloj((b - a) / float(fps), 1)
