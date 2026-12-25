<div align="center">

<img src="docs/images/hero.jpg" alt="Small cameras on stands around a stage, and an iPhone with all their pictures on its screen" width="100%">

# Multiview for Osmo Pocket

**Run several DJI Osmo Pocket cameras from one iPhone.**<br>
For one person filming a concert, a play or a talk. See every picture, set the cameras together, start them together, and
know at once when one of them stops.

![iOS and iPadOS 17 or later](https://img.shields.io/badge/iOS_%26_iPadOS-17%2B-0D96F6?style=flat-square&logo=apple&logoColor=white)
![watchOS 10 or later](https://img.shields.io/badge/watchOS-10%2B-0D96F6?style=flat-square&logo=apple&logoColor=white)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache_2.0-3DA639?style=flat-square)](LICENSE)

[Features](#features) · [Specs](#specs) · [Tested so far](#tested-so-far) · [Build it](#build-it) · [Quick start](#quick-start) · [Credits](#credits)

</div>

You put three small cameras around a stage and stand at the back of the room. One is on 30p while the others are on 25p.
One has nine minutes of card left. Halfway through the second song, one stops by itself. This app is for finding all of
that out while you can still do something about it.

It is a modified version of [OpenPocketCine](https://github.com/erik-sutton95/OpenPocketCine), Erik Sutton's open field
monitor for DJI Osmo cameras. That app already had the live pictures, the scopes and an experimental Multiview, with up to
four cameras and one record button for all of them. This version adds what you need to cover a live event alone.

> [!IMPORTANT]
> **Where it stands: before its first event.** Two Osmo Pocket 4 Pro ran together from a real iPhone on 21 December 2026.
> Most of what this version adds was written after that day. Our private copy builds, and its iPhone screens have been walked
> through in the simulator, but none of it has been tried with a real camera yet. This public copy is the same code under
> another name, and nobody has built it with Xcode yet. [Tested so far](#tested-so-far) goes through it line by line.
> Rehearse with your own cameras first, and keep an eye on the red light on each body.
>
> There is no app to download. You [build it](#build-it) yourself with Xcode.

## Features

### See every camera

<img src="docs/images/stage.jpg" alt="The Multiview stage on an iPhone held sideways" width="100%">

One large picture with the rest beside it, or a grid. Each camera gets a letter, from A to D. Its tile carries the timecode,
battery, card space and format, and shows whether it is recording. Tap a tile to bring it forward. Double-tap it for the
full monitor, with waveform, parade, false color, zebras and peaking.

All of that comes from OpenPocketCine. This version also turns on, on the iPhone, the sound meter that OpenCine already had for
each tile, and says so when a camera is not in plain video.

<sub>Full-size screens: [portrait](docs/images/screens/01-stage-portrait.jpg) · [landscape](docs/images/screens/11-stage-landscape.jpg)</sub>

### Set them all at once

<img src="docs/images/all.jpg" alt="Two iPhone screens: matching the cameras, and one setting for all of them" width="100%">

**All** sends the same ISO, shutter and white balance to every camera. The ISO can sit at each camera's native value, or run
on automatic with a ceiling, so that a dark song does not end up full of noise. **Match** copies format, color, exposure,
white balance and focus from one camera to the rest. A setting only counts as done when the camera itself says that it has
it.

You will find All under *CAMERA* on the stage, and Match inside *Ready?*.

<sub>Full-size screens: [Match](docs/images/screens/05-match.jpg) · [All](docs/images/screens/06-all.jpg) · [All, landscape](docs/images/screens/13-all-landscape.jpg)</sub>

### Ask if they are ready

<img src="docs/images/ready.jpg" alt="The ready check on two iPhone screens: with the cameras matched, and with things to fix" width="100%">

Tap **Ready?** and say how long the take will be. The app compares the cameras: mode, frame rate, resolution, orientation,
color, white balance, exposure, ISO, shutter, card, battery and sound. Red would spoil the take. Amber might. If something
is red when you press Record, the app tells you and lets you record anyway.

It also tells you until what time they will last, and what runs out first. For a battery, it first has to see that camera
record in the same format, without a charger, for ten minutes or more and until the charge has dropped a few points. Until
then it says that it does not know.

<sub>Full-size screens: [ready](docs/images/screens/02-ready.jpg) · [not ready](docs/images/screens/04-not-ready.jpg)</sub>

### Roll, and know that they rolled

<img src="docs/images/rolling.jpg" alt="The stage during a take, on an iPhone" width="100%">

One button starts them all, as in OpenPocketCine. They do not start on the same frame, because each camera answers in its own
time: [Cuadra](#line-up-the-angles-for-final-cut) lines the clips up afterwards. This version answers in words: “All 3 are recording”, or which camera to
look at. A record command that gets lost on the way is sent again. If a camera cannot start, the app says which one and
offers to record with the others.

While they roll, *Ready?* turns into **Mark**, to note a good moment without touching a camera.

<sub>Full-size screens: [portrait](docs/images/screens/21-rolling-portrait.jpg) · [landscape](docs/images/screens/21-rolling-landscape.jpg) · [after a mark](docs/images/screens/22-mark-portrait.jpg)</sub>

### Find out while the take is still running

<img src="docs/images/alarm.jpg" alt="Two iPhone screens: a camera that has stopped, and an amber warning" width="100%">

You get a red band and a vibration when a camera stops, does not start or no longer answers. One press starts the ones
that are not recording. Amber notes tell you about a card or a battery running low, a microphone that went dead or a phone that is too
hot. If something turns a camera that was still, or changes its zoom, its tile says so and the take log keeps it.

On the iPhone the alarms and the amber notes vibrate, and nothing beeps, because the cameras are listening. An iPad cannot
vibrate, so there you have to look.

If a camera drops off the network, the app keeps looking for it for the whole take and ten more minutes, without touching its
recording.

**Keep Multiview on the screen.** If you leave the app during a take, iOS puts it to sleep and nobody watches the cameras.
They go on recording. If you let the app send notifications, the iPhone reminds you after 20 seconds, 2 minutes and
5 minutes. When you come back, it tells you how long you were away.

<sub>Full-size screens: [a camera has stopped](docs/images/screens/23-stopped-portrait.jpg) · [amber warning](docs/images/screens/24-warning-portrait.jpg)</sub>

### Work in the dark

<img src="docs/images/dark-room.jpg" alt="The black screen for a dark room, on an iPhone" width="100%">

Hold **DISP** and the screen goes black, with the take time and one dim red letter for each camera that is recording. Slide
to see the pictures again. Amber notes still show over the black, and a red alarm brings the stage back by itself.

<sub>Full-size screen: [dark room](docs/images/screens/25-dark-room.jpg)</sub>

### Keep it on your wrist

OpenPocketCine's Apple Watch app follows one camera. This version makes it start and stop all of them, and mark moments. When a
take begins, it taps your wrist once for each camera that is rolling. Start and stop are two different commands, so a late second tap can never undo the first.

Lower your arm and it keeps watching, one hour at a time. After the first half hour, one look at the watch starts a new
hour, and it taps you before the time runs out. The iPhone has to have Multiview open.

**Put the watch in silent mode.** Otherwise every tap also sounds, and the cameras record it. Before the first take, the app
gives you one tap and asks if it beeped. None of this has been on a real watch yet.

### Go home with a record of the shoot

<img src="docs/images/take-log.jpg" alt="Two iPhone screens: what a take left on the cards, and the report of a shoot" width="100%">

Every take writes itself down: when each camera rolled, how it was set, what went wrong and your marks. Paste a run sheet in
*Ready?*, one song or speaker per line, and each mark takes the next name on it. After each take, a receipt says how much
every camera saved to its card.

You will find it all in the app's settings, under *Shoot reports*.

<sub>Full-size screens: [run sheet](docs/images/screens/03-run-sheet.jpg) · [receipt](docs/images/screens/31-receipt.jpg) · [break between takes](docs/images/screens/32-pause.jpg) · [list of shoots](docs/images/screens/41-reports.jpg) · [one shoot](docs/images/screens/42-report.jpg)</sub>

### Line up the angles for Final Cut

<img src="docs/images/cuadra.jpg" alt="Memory cards and a small camera on a table after the show, and what Cuadra writes in the Terminal" width="100%">

[**Cuadra**](OpenPocketCine/tools/cuadra/README.md) is the companion for the Mac. It copies the cards and reads every copy
back, lines up the cameras by their sound and writes a Final Cut Pro project with one multicam clip per take, your marks
included. Then it tells you, card by card, whether it is safe to wipe.

**Keep your cards for now.** Cuadra has only been tested with made-up clips, and nobody has opened one of its projects in Final
Cut yet. Do not wipe a card on its word alone.

## Specs

### Cameras

| Camera | What to expect |
| --- | --- |
| **Osmo Pocket 4 Pro** | The one this version is made for, and the only one we have tried it with |
| **Osmo Pocket 3** | OpenPocketCine has watched it and recorded with it in Multiview |
| **Osmo Nano** | The same. Join it over WPA2. It has no gimbal and sends no timecode |
| **Osmo Pocket 4** | Works in OpenPocketCine on its own. In its Multiview, two owners have reported trouble ([688](https://github.com/erik-sutton95/OpenPocketCine/issues/688), [749](https://github.com/erik-sutton95/OpenPocketCine/issues/749)). We have not tried it |

Up to **four cameras** on one stage, over your Wi-Fi or the iPhone's own hotspot. Two is the most we have run.

Camera control is reverse-engineered, as in OpenPocketCine, and can be incomplete.

### What you can set on all of them

| Setting | Choices |
| --- | --- |
| **ISO** | Native, which is 400 in D-Log and 1600 in D-Log2. Or automatic, up to 800, 1600, 3200 or 6400 (3200 at most in D-Log2) |
| **Shutter** | 1/50 or 1/100, the two that suit lamps on 50 Hz mains |
| **White balance** | 3200, 4000, 4400 or 5600 K, and from there in steps of 100. Or the one camera A is using, tint included |
| **Match from one camera** | Format, color, exposure, white balance and focus |

- The shutter only goes to cameras on manual exposure, and so does the native ISO, except in D-Log2. The app tells you
  which cameras it left out, and why.
- You can send **All** during a take. The app asks first, because the change will be seen in the clips. **Match** waits until
  nothing is recording.
- **On 60 Hz mains**, as in the United States, set the shutter camera by camera. *Ready?* will still say that 1/60 may
  flicker, because it only knows 50 Hz.

### What it watches

**Red: a camera may be missing the take**

| | When |
| --- | --- |
| **Stopped** | It was recording and, for 1 s, it says that it is not |
| **Not started** | It was told to record and it says that it is not recording |
| **Not answering** | 6 s without a word from it. It may still be recording |

**Amber: have a look**

| | When |
| --- | --- |
| **Card** | 10 and 3 minutes left |
| **Battery** | 20, 10 and 5 % without enough charge |
| **Will not reach the end** | From minute 5 of the take, if its card or its battery will run out before the end you planned |
| **Sound** | A camera that was hearing misses 10 s of speech that another one hears |
| **iPhone** | Too hot, or its battery at 20 and 10 % without enough charge |
| **Waiting for the next take** | A camera that was answering goes quiet for 30 s, or falls under 30 % without a charger |
| **Nobody pressed Record** | For 20 s two cameras hear something as loud as the last take, and nothing is rolling. It takes a minute if the sound never died down |

**Without a vibration.** When a camera that had been still for 30 s turns more than 4° on its gimbal, or its zoom changes, you
see it on its tile and in the take log. If the whole tripod turns with the camera on it, the app does not notice.

**As an iPhone notification.** You left the app during a take: after 20 s, 2 min and 5 min. And after a take of more than five
minutes, the app offers to remind you, in 10, 15 or 30 minutes, if nothing is rolling.

### When a camera drops out

- First come the quick repairs that OpenPocketCine already had.
- If they fail during a take, the app keeps looking for the camera. It waits 10, 20 and 40 s between tries, and 60 s from
  there on.
- It goes on for the whole take and ten minutes more.
- It looks only over Wi-Fi, and checks that it is the same camera. Setting it up again over Bluetooth could cut its clip.

### Platforms

| | |
| --- | --- |
| **iPhone and iPad** | iOS and iPadOS 17 or later |
| **Apple Watch** | watchOS 10 or later |
| **Cuadra** | A Mac with Python 3.10 or later, NumPy, SciPy and FFmpeg. Writes FCPXML 1.11 |
| **Languages** | English and Spanish: Multiview on the iPhone, the watch, the take log and Cuadra. Part of the settings, some connection errors and the legal pages are only in English |
| **Your data** | No account, no analytics, no crash reports. Nothing leaves your devices unless you share it or stream it yourself |

## Tested so far

✅ with real cameras · 🧪 in automated tests or in the simulator, with its first event ahead

| What | State |
| --- | --- |
| **Two Osmo Pocket 4 Pro**, picture and control, over the iPhone's hotspot and over home Wi-Fi. iPhone 18 Pro Max, camera firmware 01.03.25.54 | ✅ 21 Dec 2026. That was the app of that day, before *Ready?*, All, Match, the take log and most of the alarms |
| **A Pocket 4 Pro, a Pocket 3 and a Nano** together, picture and recording | ✅ by OpenPocketCine, in [its Multiview guide](https://opencapture.org/openpocketcine/docs/guides/multiview-prototype/) |
| **Three Pocket 4 Pro** at once | Not tried yet. It is the next rehearsal |
| **Four cameras** | Not tried yet |
| **iPad** with cameras | Not tried yet |
| **The logic** behind *Ready?*, All, Match, the alarms, the marks, the take log, the run sheet, the receipt, the dark room and the watch | 🧪 1,968 of 1,971 tests on 24 Dec 2026, OpenCine's own included. The other three check how the whole package is put together, and the test machine had only part of it |
| **The screens** of *Ready?*, Match, All, the alarms, the marks, the run sheet, the receipt, the dark room and the take log | 🧪 17 of 17 walkthroughs in the iPhone simulator on 25 Dec 2026, with made-up cameras |
| **The iPhone app's own tests**, its Multiview side | 🧪 172 of 180 on 25 Dec 2026. We have corrected what we think made the other eight fail, and they have not run again yet |
| **Apple Watch app** | Our private copy builds it with the iPhone app. We saw an earlier version in the simulator, and none on a real watch yet |
| **Cuadra** | 🧪 91 tests with made-up clips. Nobody has opened one of its projects in Final Cut Pro yet |

If you try it with your cameras, [open an issue](https://github.com/mario-hernandez/multiview-for-osmo-pocket/issues) with
the camera model, its firmware and what happened. Good news helps as much as bugs.

## Build it

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a paid Apple Developer account, because the
app uses the Hotspot Configuration capability. We build our private copy with Xcode 27 and have not tried older ones. If this
one does not build, [open an issue](https://github.com/mario-hernandez/multiview-for-osmo-pocket/issues).

```bash
brew install xcodegen
git clone https://github.com/mario-hernandez/multiview-for-osmo-pocket.git
cd multiview-for-osmo-pocket
./setup.sh com.yourname.multiview YOURTEAMID     # your bundle identifier and your Apple team
open OpenPocketCine/ios/OpenPocketCine.xcodeproj
```

Choose the **OpenPocketCine** scheme and your iPhone, and run. The watch app goes inside it. On the iPhone, the app is called
Multiview.

The script writes your identifier and your team into `project.yml` and the watch's `Info.plist`, which are in git. Leave both
out if you send a change.

### Look around without cameras

Run it in the simulator with these two variables in the scheme:

```text
OPV_UI_REVIEW_MULTIVIEW=1
OPV_UI_REVIEW_MULTIVIEW_SCENARIO=matching
```

The second one chooses what the made-up cameras do. You can join several words with `+`:

- `matching`: the cameras match.
- `fps+vertical+card`: a camera on another frame rate and short of card, and another one upright.
- `rolling+card+battery`: a take that goes wrong.

<details>
<summary><strong>How the code is laid out, and how to test it</strong></summary>

<br>

- `OpenPocketCine/ios/OpenPocketCine/`: the iPhone and iPad app.
- `OpenPocketCine/ios/OpenPocketCineWatch/`: the Apple Watch app.
- `OpenPocketCine/tools/cuadra/`: Cuadra, in Python.
- `OpenCine/Sources/OpenCineMulticam/`: the rules of a take. The ready check, the alarms, the forecasts, the receipts and the
  log. It has no screens and no radio, so it can be tested without a phone.
- `OpenCine/Sources/OpenCineDJI/`: DJI's protocol.
- `OpenCine/Sources/OpenCineAppKit/`: the Multiview coordinator and its screens.
- `OpenCine/Sources/OpenCineRelay/` and `OpenCine/Sources/OpenCineWatch/`: the conversation between the iPhone and the watch.

A few files have Spanish names: `sellar-revision.sh` stamps the commit in the app, a `parte` is a take log and a `camara` is a
camera.

[CHANGES.md](CHANGES.md) says which files are new and which ones are changed. The first commit is the original code, so this
shows what this version does to it:

```bash
git diff $(git rev-list --max-parents=0 HEAD) HEAD --stat
```

These tests need no phone. Cuadra's take a few minutes and need NumPy, SciPy and FFmpeg
([how to install them](OpenPocketCine/tools/cuadra/README.md#install-it)):

```bash
(cd OpenCine && swift test --filter 'OpenCineMulticamTests|OpenCineAppKitTests|OpenCineDJITests|OpenCineRelayTests')
(cd OpenPocketCine/tools/cuadra && python3 -B -m unittest)
```

`swift test` without a filter runs OpenCine's own tests too. A few Android files are in the repository only because some of them
compare both versions.

</details>

## Quick start

1. **Give everyone the same network.** Use your own router, or the iPhone's hotspot with *Allow Others to Join* and *Maximize
   Compatibility* on. A guest network that keeps devices apart will not work.
2. **Turn the cameras on** in Video mode and not recording: connecting a camera can cut the clip it is making. Close DJI Mimo
   on every phone nearby.
3. **Open the stage.** In the app, tap the grid icon above your cameras, choose the network and enter its password.
4. **Tap Add camera** in an empty tile, pick one and accept on its screen. Repeat for the others.
5. **Tap Ready?**, say how long the take will be and fix what it shows in red.
6. **Record**, and read what the app answers.

Next time, *Go on as last time* brings the same cameras back as they appear.

Before an event, go through the [field checklist](docs/field-checklist.md). It has the camera settings that can cut, move or
spoil a take and that this app cannot change for you, and a 45-minute rehearsal.

## One camera? Start with the original

For a single camera, install [OpenPocketCine](https://github.com/erik-sutton95/OpenPocketCine). It is on the
[App Store](https://apps.apple.com/us/app/openpocketcine/id6802099526) and on
[Google Play](https://play.google.com/store/apps/details?id=com.opencapture.openpocketcine), and that is where the monitor
grows. This repository follows it and adds what a multicamera event needs.

## Credits

- **[Erik Sutton](https://github.com/erik-sutton95) and the OpenPocketCine contributors** wrote OpenPocketCine and OpenCine, the
  base of everything here.
- **[0047ol](https://github.com/0047ol)** wrote five Multiview fixes that this version was built on: OpenPocketCine
  [740](https://github.com/erik-sutton95/OpenPocketCine/pull/740),
  [743](https://github.com/erik-sutton95/OpenPocketCine/pull/743) and
  [746](https://github.com/erik-sutton95/OpenPocketCine/pull/746), and OpenCine
  [574](https://github.com/erik-sutton95/OpenCine/pull/574) and
  [575](https://github.com/erik-sutton95/OpenCine/pull/575). They are now in the originals too.
- **[Konrad Iturbe](https://github.com/KonradIT)** and [Osmosis](https://github.com/KonradIT/osmosis) opened the path to pairing
  Osmo cameras.
- **The pictures on this page.** The photographs were made with AI, including the ones that stand in for the cameras' pictures. The
  screens are the app itself, captured in the iPhone simulator with made-up cameras. We only added the outline of the phone and
  the black island, which the simulator does not draw. The Terminal window is drawn, and what it says is what Cuadra wrote.

## License

[Apache 2.0](LICENSE), like the original. [CHANGES.md](CHANGES.md) lists the files that changed. The original notices are
in [OpenPocketCine/NOTICE](OpenPocketCine/NOTICE) and [OpenCine/NOTICE](OpenCine/NOTICE), and ours in [NOTICE](NOTICE). Third-party
licenses are in
[OpenPocketCine/THIRD-PARTY-NOTICES.md](OpenPocketCine/THIRD-PARTY-NOTICES.md) and
[OpenCine/THIRD-PARTY-NOTICES.md](OpenCine/THIRD-PARTY-NOTICES.md).

The `DJI_Official_…` color tables in the app are DJI's own conversions from D-Log to Rec.709. They come with the original project,
and the Apache license does not cover them.

This is an independent project, not affiliated with or endorsed by SZ DJI Technology Co., Ltd. “DJI”, “Osmo”, “Osmo Pocket”,
“Osmo Nano” and “Mimo” are its trademarks, used here only to say which cameras the app works with. No DJI SDK or proprietary
documentation is included.
