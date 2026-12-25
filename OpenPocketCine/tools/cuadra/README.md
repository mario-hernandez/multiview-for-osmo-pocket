# Cuadra

You come home with three cards and three cameras that never agreed on the time. Cuadra copies the cards, listens to the
clips and gives you a Final Cut Pro project with one multicam clip per take, with the angles already lined up by their
sound. If you leave the take log of the iPhone app next to the clips, it adds your marks and tells you which cards you can
wipe. It never changes a clip and never erases anything.

It runs in the Terminal, and it speaks English, or Spanish if your Mac does. The name is Spanish: *cuadrar* is to make
things line up.

**In short:** [install it](#install-it) · [three commands](#three-commands) · [read the report](#read-the-report) ·
[wipe a card](#when-can-you-wipe-a-card) · [what is still to be checked](#what-is-still-to-be-checked)

## Install it

You need a Mac, Python 3.10 or later with NumPy and SciPy, and FFmpeg. With [Homebrew](https://brew.sh):

```bash
brew install ffmpeg python
python3 -m venv ~/cuadra-python
source ~/cuadra-python/bin/activate
pip install numpy scipy
```

Every time you open a new Terminal window, run the `source` line again before you use Cuadra. If another Python on your Mac
already has NumPy and SciPy, conda's for example, Cuadra looks for it and uses it.

It passes its tests with Python 3.10 and 3.14, NumPy 1.23 and 2.5, SciPy 1.9 and 1.18, and FFmpeg 9.0. You also need Final Cut
Pro to open the result. If it is on the same Mac, Cuadra checks each project against Final Cut's own definition of the format.

## Three commands

Run them from this folder:

```bash
cd OpenPocketCine/tools/cuadra
```

### 1. Copy each card

Plug in the first camera, or its card, and say where the shoot goes and which letter the camera had:

```bash
python3 cuadra.py copy /Volumes/NAME-OF-THE-CARD "/Volumes/My disk/Spring concert" --letters A
```

Do the same for the others with `--letters B` and `--letters C`. You can copy the three at the same time, in three windows.
Each camera gets its own folder: `Cam-A`, `Cam-B`, `Cam-C`.

- It copies every file in the card's DCIM folder, reads the copy back from the disk and compares the two. If the card has
  something outside DCIM, it tells you that it was not copied.
- If it gets interrupted, run the same command again. Files that were copied and checked are skipped.
- It never writes over a file and never erases one. You wipe the card yourself, in the camera.
- If a camera shows up as two disks, its internal storage and its card, copy both with the same letter.
- If you give a camera the letter of another one by mistake, it stops and says so.
- It does not copy to the Mac's internal disk if that would leave less than 150 GB free. Use an external disk, or change
  `RESERVA_INTERNO` in `volcar.py`.

### 2. See what is there

```bash
python3 cuadra.py look "/Volumes/My disk/Spring concert"
```

It lists the cameras, their takes and anything that does not match between them: frame rate, resolution, color, white
balance. It writes nothing.

### 3. Line it all up

Put the [take log](#the-take-log) in the folder of the shoot, if you have one, and run:

```bash
python3 cuadra.py line-up "/Volumes/My disk/Spring concert"
```

It remembers the letter of each camera from the first time. If you copied the cards some other way, tell it with
`--letters A,B,C`, in the order in which `look` lists the cameras.

The result goes to a new folder inside `_cuadra`, next to the clips:

| File | What it is |
| --- | --- |
| `Spring concert.fcpxml` | The Final Cut Pro project. Double-click it. Each take is a multicam clip with one angle per camera, and comes with a timeline ready to edit |
| `REPORT.txt` | What it did, how sure it is and what you should look at |
| `desfases.json` | The exact numbers, for scripts |

The multicam plays the sound of the camera that has a wireless microphone. If none has one, it plays the sound of A.

## The take log

The iPhone app writes down when each camera rolled, what went wrong and the moments you marked. Open Shoot reports in the
settings of the app, choose the shoot and tap Share. You get two files. Cuadra reads the one that ends in `.json`, and finds
it by itself if it is in the folder of the shoot.

With the log, your marks become markers in Final Cut, with their names if you used a run sheet, and the stops of each camera
are marked too. If a name ended up on the wrong mark, fix it on the iPhone before you share: open the shoot and tap the mark.
Cuadra also tells you if a clip that the iPhone saw being recorded is not in the folder. A camera that changed letter between
takes keeps the letter of its first one.

If there are several logs in the folder, or the log is from another day, or it does not agree with the sound, Cuadra does not
use it and tells you why. To choose one yourself, add `--take-log FILE`.

## Read the report

This is the start of a report as Cuadra wrote it. The concert is invented: a script made the clips and their sound. In the
second take, camera B stopped by itself for a few seconds, and one clip of C was left on its card.

```text
2 takes, 3 cameras, 6 clips: 6 sure and 0 doubtful.

WHAT TO CHECK
  1. The take log says that C recorded in take 2 from 20:40:14 for 0:55, and no clip in the folder matches it. Check whether it still has to be copied.

CAN THE CARDS BE WIPED?
  A · OsmoPocket4P-4A17 · folder Cam-A · safe to wipe: its 2 takes in the take log are here and checked, 1.1 MB.
  B · OsmoPocket4P-7C2E · folder Cam-B · safe to wipe: its 2 takes in the take log are here and checked, 1.8 MB.
  C · OsmoPocket4P-B903 · folder Cam-C · DO NOT WIPE: one clip of take 2 is missing.
```

Then comes each take, clip by clip:

```text
  Camera B
    DJI_20261223203321_0002_D.MP4  starts at 0:00.32  lasts 0:24  SURE
      by sound: 5 of 5 points agree, within ±1 ms
    DJI_20261223203352_0003_D.MP4  starts at 0:31.12  lasts 0:25  SURE
      by sound: 5 of 5 points agree, within ±1 ms
    No picture from 0:24.3 to 0:31.1 (0:06.8)
```

- **Start with “What to check”.** If it says “Nothing”, everything lined up.
- **SURE** means that the sound agrees at several points of the clip.
- **DOUBTFUL** means that the sound does not confirm the place. That camera may not have heard the same thing, part of the
  clip may disagree with the rest, or the sound may repeat itself (a loop, the same song in two takes, a beep) and fit in more
  than one place. If Cuadra knows roughly where the clip goes, it puts it there and tells you how far off it may be. If not, it
  leaves the clip on its own in the Final Cut event. Line it up with a clap or by the lips.
- **Red markers** in Final Cut are stops, holes and doubts. Your own marks are blue.
- **Sound takes time to travel.** A camera 10 meters (33 feet) farther from the stage hears everything 29 ms late. That is less
  than one frame at 25p.

## When can you wipe a card?

**Not on its word alone yet.** This check has only been tested with made-up clips. Until it has been through real shoots, keep each
card until you have opened the project and seen its clips play.

Only when the report says **safe to wipe** next to its name. The iPhone notes in the take log how much space each take used on
each card, and Cuadra compares that with what you copied. It says yes only if all of this is true:

- every clip that the log has for that camera is in the folder and can be read;
- each take weighs what the iPhone noted, though the camera's low-resolution copies may be missing;
- the copy was made and checked by `copy`;
- there is no doubt about which camera it is.

It says **DO NOT WIPE** in any other case, with the reason. That includes a camera that stopped answering during a take: the
iPhone did not see it record, but it may have.

The letter is the one the camera had on the iPhone, with its name and its folder beside it, so check that you are holding the
right card. The last line says up to which take the log counts. Anything you recorded after that, or without the app, has not
been looked at. Without a take log, or with one from an older version of the app that has no sizes, this part does not appear.

## What is still to be checked

- **Opening the project in Final Cut.** The file follows Apple's definition (FCPXML 1.11), but nobody has imported one yet.
- **Three real cameras.** Its tests use made-up clips. The test still to do: a three-minute take with three claps, which should
  fall on the same frame in every angle.
- **A take of more than 16 GB.** DJI cameras split it into several files. Cuadra joins them, and if the camera loses frames
  between one file and the next, the report says so. No real one has gone through it yet.

Until then, keep your cards until you have opened the project and seen the clips play.

## Options

| | |
| --- | --- |
| `--lang en`, `--lang es` | The language of everything it writes. Without it, the language of your Mac |
| `--letters A,C,B` | The letter of each camera, in the order in which `look` lists them |
| `--take-log FILE` | The take log to use |
| `--out FOLDER` | Where to leave the result, instead of `_cuadra` |

The commands also answer to their Spanish names: `volcar`, `mirar` and `cuadrar`.

The letters are kept in `~/.config/multiview-cuadra/camaras.json`, with a fingerprint of each camera. The serial number is
never written down.

## Tests

They make their own clips and take a few minutes. From this folder, with the same Python:

```bash
python3 -B -m unittest
```

On a Mac without Final Cut Pro, the ones that need its definition of the format are skipped.

## Find your way around the code

The names in the code are in Spanish and the comments are in English. Every text that you can read on screen is written in both
languages, side by side: `di("Take", "Toma")`.

| File | What it does |
| --- | --- |
| `cuadra.py` | The three commands |
| `volcar.py` | Copies a card and proves that the copy is identical |
| `inventario.py` | Reads the header of each clip, groups the clips by camera and joins the pieces of one recording |
| `sincronia.py` | Compares two recordings by their sound and says how sure it is |
| `tomas.py` | Works out the takes, and turns seconds into frames |
| `parte.py` | Reads the take log |
| `tarjetas.py` | Decides whether a card can be wiped |
| `fcpxml.py` | Writes the Final Cut Pro project and checks it |
| `informe.py` | Writes the report and `desfases.json` |
| `camaras.py` | Remembers the letter of each camera |
| `idioma.py` | English or Spanish |
| `sinteticos.py` | Makes the clips for the tests |

The keys of `desfases.json` are in Spanish whatever the language, so that scripts can count on them: `tomas` are the takes,
`ficheros` their files, `inicio_s` the second at which each one starts, and `estado` is `SEGURO` (sure) or `DUDOSO` (doubtful).
The `convencion` field explains how to use the numbers.
