# Cuadra

(In English: [README.md](README.md).)

Coge los vídeos de las tres Pocket y te prepara en Final Cut un multicámara por toma, con las cámaras A, B y C ya
cuadradas por el sonido. No hace falta que los relojes de las cámaras estén en hora. Los vídeos no los toca.

## Tres órdenes

**1. Copiar cada cámara al disco.** Enchufa la A, lanza la orden y repite con la B y la C cambiando la letra:

```bash
cd OpenPocketCine/tools/cuadra
python3 cuadra.py volcar /Volumes/NOMBRE-DE-LA-TARJETA "/Volumes/MI-DISCO/Rodajes/Charla del 23" --letras A
```

Copia, vuelve a leer lo copiado y comprueba que es idéntico. Si se corta, repite la misma orden y sigue donde iba. Nunca
borra ni pisa nada: la tarjeta la vacías tú. No copia en el disco interno si va a quedar con menos de 150 GB libres. Si la
cámara sale como dos discos (memoria interna y tarjeta), copia los dos. Puedes copiar las tres cámaras a la vez, en tres
ventanas. Si repites sin querer la letra de otra cámara, se para y te lo dice. Copia lo que hay en la carpeta DCIM; si la
tarjeta lleva algo más, te lo avisa al acabar.

**2. Ver qué hay**, sin escribir nada:

```bash
python3 cuadra.py mirar "/Volumes/MI-DISCO/Rodajes/Charla del 23"
```

**3. Cuadrar:**

```bash
python3 cuadra.py cuadrar "/Volumes/MI-DISCO/Rodajes/Charla del 23"
```

Las letras las recuerda de la primera vez. Si aún no las sabe, añade `--letras A,B,C` en el orden en que «mirar» enseña las
cámaras. Si metes en la carpeta el parte de rodaje del iPhone, lo encuentra solo: pone tus marcas y las paradas, y avisa de
los vídeos que falten. Si una cámara cambió de letra de una toma a otra, lleva en todo el rodaje la de su primera toma. Si el
parte trae también las tomas de otro rodaje del mismo día, te lo dice en una línea. Si hay varios partes, o el que hay es de
otro día o no cuadra con lo que se oye, no lo usa y te lo dice.

**¿Se puede vaciar cada tarjeta?** El iPhone apunta en el parte lo que ocupó cada toma en cada cámara. «cuadrar» lo compara
con lo copiado y dice, cámara por cámara, «se puede vaciar» o «NO vaciar», con el motivo. Solo dice que sí si están todas las
tomas del parte, si pesan lo que apuntó el iPhone y si la copia la hizo y la comprobó «volcar». Dice que no si una cámara
dejó de contestar en una toma y el iPhone no la vio grabar. La letra es la que tenía en el iPhone, y a su lado van su nombre y
su carpeta: si la carpeta es de otra letra, o la letra no es segura, te pide que confirmes cuál es. Al final dice hasta qué
toma llega el parte: lo que grabaras después, o sin la app, no lo ha mirado. Con un parte de antes, que no trae los gigas, no
dice nada.

**Los nombres de la escaleta** llegan a Final Cut en cada marca («Marca 3 · Ana García»). Si se corrieron, arréglalos antes en
el iPhone (Ajustes, partes de rodaje, toca la marca) y vuelve a compartir el parte.

El resultado queda en la carpeta `_cuadra`, al lado de los vídeos: el proyecto de Final Cut (doble clic), `INFORME.txt` y
`desfases.json`, con los números exactos.

**El idioma.** Habla en castellano si el Mac está en castellano, y en inglés si no. Para pedirle uno, añade `--lang es` o
`--lang en` a cualquier orden. En inglés el informe se llama `REPORT.txt`. Las órdenes tienen también nombre inglés: `copy`,
`look` y `line-up`.

## Qué mirar

- **El apartado «Qué tienes que mirar» del informe.** Si dice «Nada», todo ha cuadrado.
- **DUDOSO.** El sonido no lo confirma: esa cámara no lo grabó, un rato del vídeo no coincide con el resto, o lo que suena se
  repite (música en bucle, la misma canción en dos tomas, un pitido) y encaja en más de un sitio. Si sabe más o menos dónde
  va, lo pone ahí y te dice el margen de error. Si no, lo deja suelto en el evento. Cuádralo tú con una palmada o con los
  labios.
- **Los marcadores rojos** de Final Cut son paradas, huecos y dudas. Los azules, tus marcas.
- **El sonido** del montaje es el de la cámara con micrófono inalámbrico o, si no hay ninguna, el de la A. Si el micrófono
  estaba apagado, cuadra con el sonido de la propia cámara y avisa.

## Lo que aún no está comprobado

- Abrir el proyecto en Final Cut. Cumple la definición de Apple (FCPXML 1.11), pero falta importarlo una vez.
- Tres cámaras de verdad. Haz una toma de tres minutos con tres palmadas: tienen que caer en el mismo fotograma.
- Una toma de más de 16 GB, para ver si DJI pierde fotogramas al cambiar de fichero. Si pasa, el informe lo dice.

## Lo que necesita

Un Mac con Python 3.10 o posterior, numpy, scipy y ffmpeg. Si el `python3` de siempre no tiene numpy y scipy, busca otro en el
Mac que los tenga (también el de conda, en tu carpeta) y sigue con él. En el README está cómo instalarlo todo desde cero.

Las pruebas, desde esta carpeta y con un Python que tenga numpy y scipy: `python3 -B -m unittest`. Son cinco ficheros
(`test_volcar`, `test_cuadra`, `test_ataques`, `test_tarjetas` y `test_idioma`) y tardan unos minutos.
