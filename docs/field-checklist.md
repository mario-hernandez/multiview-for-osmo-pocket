# Field checklist

For anyone recording an event with two, three or four Osmo Pocket 4 Pro (DJI's manual calls it Osmo Pocket 4P). These
settings live on the camera itself, and a few in DJI Mimo. They can stop, move or spoil a take, and Multiview cannot change
them for you.

Go through the list once on every camera, at home, some days before the event. It has 21 points. ISO, shutter, white balance,
format, color and focus are not here, because you set those from Multiview.

[Two minutes](#only-two-minutes) · [The list](#the-list) · [On the day](#on-the-day) ·
[Not checked yet](#nobody-has-checked-these-yet) · [45-minute rehearsal](#a-45-minute-rehearsal)

> [!NOTE]
> Each setting links to the document it comes from, read on 24 December 2026. Nobody has gone through the whole list with a
> camera in hand yet. If a name or a place does not match your camera, [tell us](../README.md#tested-so-far).

| Tag | What you risk |
| --- | --- |
| `CUTS` | The take stops, never starts or is never saved |
| `MOVES` | The framing changes by itself |
| `SPOILS` | The picture or the sound comes out wrong |
| `DRAINS` | Battery and heat |

## Only two minutes?

Do these five on every camera. If one of them is wrong, you can end up with no take at all.

- [ ] **Gesture Control**: off (3)
- [ ] **Rotate screen to power off**: Never, if the menu offers it (5)
- [ ] **Auto Power Off**: Never, or the longest time (6)
- [ ] **Screen Rotate & Capture**: off (10)
- [ ] **Storage**: the one you mean to use, with room for the whole event (14)

## The list

On GitHub the boxes are only drawn. To tick them, copy this part into your notes app, once per camera.

### First, in DJI Mimo

- [ ] **1** · `SPOILS` · **The same firmware on every camera, and no updates on the day**<br>
  On 24 December 2026 the latest was v01.03.25.54, from the 15th. The updates of November and December changed the ISO in
  D-Log2, the zoom and the color. [Release notes, p. 1 and 3][rn]
- [ ] **2** · `DRAINS` · **Auto Media Transfer: off. The automatic cloud backup, too**<br>
  Auto Media Transfer comes switched off. With it on, the camera connects to the phone by itself when its screen goes off,
  and Instant Transfer uses more battery and makes more heat. DJI does not say where the cloud backup is turned on.
  [DJI FAQ][faq]

### Control Center, first page

*On the camera, swipe down from the top of the screen.*

- [ ] **3** · `CUTS` · **Gesture Control: off**<br>
  The waving hand, top right. A V sign starts or stops the recording, and an open palm makes the camera follow somebody.
  At 3× its range is about 8 to 15 m, so a hand on the stage can do it. [Manual, p. 23][m23] · [DJI FAQ][faq]
- [ ] **4** · `CUTS` · **Wireless Microphone: only the transmitters you are going to use**<br>
  Second on the top row. On a DJI Mic 3, one press of the linking button starts or stops the camera. The two
  manuals give no way to turn that off, so tell whoever wears it, and switch off the spare ones. [Manual, p. 22][m22] ·
  [DJI Mic 3 manual, p. 22][mic3]

### Settings

*Still on the first page, tap the hexagonal icon, bottom left.*

- [ ] **5** · `CUTS` · **Rotate screen to power off: Never, if the menu offers it**<br>
  Otherwise the camera switches off when somebody turns its screen while you wait. [Manual, p. 16][m16]
- [ ] **6** · `CUTS` · **Auto Power Off: Never, or the longest time**<br>
  So that it does not switch itself off during a wait or in the interval. [Manual, p. 23][m23]
- [ ] **7** · `SPOILS` · **Anti-Flicker: 50 Hz or 60 Hz, the same as the mains where you are**<br>
  It comes on Auto, and it is meant for fluorescent tubes and TV screens. The manual says nothing about LED stage lights, so
  record ten seconds in the room and look at them. [Manual, p. 24][m24]<br>
  On 60 Hz mains, set the shutter camera by camera: **All** only offers 1/50 and 1/100, and **Ready?** will say that 1/60
  may flicker, because it only knows 50 Hz.
- [ ] **8** · `DRAINS` · **Scrn Off When Rec: 15 s**<br>
  It saves battery and takes one more light out of a dark room. You can choose from 3 s to 10 min, or never. Fifteen seconds
  is this project's choice: time enough to see that the camera is rolling. [DJI FAQ][faq]
- [ ] **9** · `SPOILS` · **Audio Backup: on, in the camera that uses a DJI Mic**<br>
  The camera records with its own microphones too, and you have something left if the transmitter fails.
  [Manual, p. 23][m23]

### Control Center, second page

*Go back and swipe left.*

- [ ] **10** · `CUTS` · **Screen Rotate & Capture: off**<br>
  Third on the top row. With it on, turning the screen in the middle of a horizontal take stops the recording, and two seconds
  later the camera switches off. It also switches off if it sits idle for two seconds after a take. [Manual, p. 24][m24]
- [ ] **11** · `MOVES` · **Shooting orientation: Landscape**<br>
  Second on the top row. It comes on Auto-Rotation, where the position of the screen decides, and you cannot change it
  once the recording has started. [Manual, p. 24][m24] · [DJI FAQ][faq]
- [ ] **12** · `MOVES` · **FT (Selfie): off**<br>
  First on the bottom row. When the camera is in its selfie position, looking to the screen side, it follows whoever fills
  most of the frame. [Manual, p. 24 and 25][m24]
- [ ] **13** · `SPOILS` · **Selfie Flip: off. Sounds: zero**<br>
  Second and third on the bottom row. In the selfie position, Selfie Flip records the picture mirrored. With Sounds at zero,
  the room should not hear the camera beep. [Manual, p. 25][m25]

### Control Center, third page

*Swipe left once more.*

- [ ] **14** · `CUTS` · **Storage: the one you mean to use, with room for the whole event**<br>
  Choose between the internal 103 GB and the microSD card. Format the card in the camera, and only when its takes are copied
  and checked ([Cuadra](../OpenPocketCine/tools/cuadra/README.md) tells you when). Never take it out during a recording. DJI
  recommends Lexar Silver Plus and Kingston Canvas Go! Plus, V30, up to 1 TB. [Manual, p. 32 and 33][m32] ·
  [DJI specs][specs]

### Back at the picture

- [ ] **15** · `MOVES` · **Smart Gimbal: out of it**<br>
  Tap its icon, on the left of the picture, and then **Exit**. **Spotlight Follow** goes after somebody as soon as the
  recording starts, and **Multi-Person Tracking** changes the framing when another person walks in.
  [Manual, p. 30 and 31][m30] · [DJI FAQ][faq]
- [ ] **16** · `SPOILS` · **Scene Preset: off, also Stage**<br>
  With it on, the camera chooses its own settings. In Stage you cannot adjust the sound, and DJI's own FAQ explains
  why the picture looks dark indoors when it is not a concert. DJI does not say which menu it is in.
  [Release notes, p. 3][rn3] · [DJI FAQ][faq]
- [ ] **17** · `SPOILS` · **Film Tone and Beautify: off**<br>
  Swipe left. They have to be the same on every camera, and Multiview cannot see them. [Manual, p. 21][m21]
- [ ] **18** · `SPOILS` · **Image Adjustment: the same numbers on every camera**<br>
  Swipe left and turn PRO on. It holds **Texture** and **Noise Reduction**, and each color profile keeps its own. Leeming
  Color, which makes LUTs for this camera, uses −2 and −2 in D-Log and in D-Log2.
  [Leeming Color guide, p. 3 and 4][leeming]
- [ ] **19** · **Custom Mode: save it**<br>
  Swipe down: it is the first one on the first page. It keeps the shooting settings as you have left them. DJI does not say
  whether that includes the gestures, the power-off or the ISO ceiling. [Manual, p. 22][m22]

### Put these away

- [ ] **20** · `CUTS` · **DJI Mimo: force quit on every phone near the cameras**<br>
  It can hold a camera and keep Multiview from connecting. [OpenPocketCine guide][guide]
- [ ] **21** · `CUTS` · **Osmo FrameTap remote: switched off**<br>
  It has a record button and a joystick that moves the camera, and while it is on, no app can connect.
  [Manual, p. 25 and 26][m25] · [OpenPocketCine guide][guide]

## On the day

There is no menu for these.

- **Ask whether there will be lasers.** A laser show can damage the sensor, and DJI says not to expose the lens to one.
  [Manual, p. 35][m35]
- **Keep hands off the cameras.** One tap on the screen changes focus and exposure, two start tracking, and two presses of the
  joystick recenter the gimbal. The manual describes no touch lock. Its **Input Lock** is another thing: it evens out the
  speed of the joystick. [Manual, p. 18][m18] · [p. 20][m20]
- **Leave each camera at its 1× or its 3×.** In D-Log2, tapping 3× while it is not recording changes that camera to D-Log. The
  zoom also changes the gain of the built-in microphones. [Release notes, p. 1][rn] · [DJI FAQ][faq]
- **Hold it still while it switches on, and check the framing every time.** If it moves, it may fail to start. In Follow and in
  Tilt Locked it comes back facing forward or backward, not where you had aimed it. [Manual, p. 35][m35] · [p. 23][m23]
- **Start with full batteries.** While it records, a plugged-in camera runs from the cable, and the battery only charges when you
  stop. [DJI FAQ][faq]
- **Plug it into a charger, not into a computer.** The computer brings up a file transfer message, and the camera cannot record
  while it transfers. [Manual, p. 34][m34]
- **Give it air.** If it overheats, it stops recording. The ProVideo Coalition reviewer recorded for over an hour plugged in,
  and for about four hours in 4K at 25 fps with the battery handle. [Manual, p. 34][m34] · [review][pvc]
- **Expect several files from a long take.** It starts a new one every 16 GB. In one owner's test that was 46 minutes of 4K at
  30 fps, or 31 minutes at 60 fps. Copy all the pieces. [DJI FAQ][faq] · [test][split]

## Nobody has checked these yet

The documents do not answer these. Look for them when you do the list and, if you find out, [open an
issue](../README.md#tested-so-far) with the camera model and its firmware.

- **Automatic low light. Look for this one first.** The plain Pocket 4 changes to its low-light mode by itself when the room gets
  dark. It does so unless you turn it off in the shooting settings. DJI does not mention it for the Pocket 4 Pro, but a
  third-party guide lists a “Low-light enhancement” setting. If yours has it, turn it off on every camera: Low-Light Video
  stops at 30 fps. [Pocket 4 release notes][p4rn] · [Freewell guide][freewell] · [DJI specs][specs]
- **Which times Auto Power Off offers**, and whether a connected app keeps the camera awake. The Pocket 3 has had **Never**
  since May 2024. [Pocket 3 release notes, p. 1][p3rn]
- **What Rotate screen to power off offers.** On the Pocket 3 it is **Now**, **2s** or **Never**. [Pocket 3 manual, p. 11][p3m11]
- **Whether gestures come switched on.**
- **Whether you can turn off the light that blinks red while it records.** The Pocket 3 has a setting for it, **LEDs**.
  [Manual, p. 7][m7] · [Pocket 3 manual, p. 18][p3m18]
- **Whether it beeps when it starts recording**, and whether the beep gets into the clip.
- **Whether plugging in or pulling out the cable during a take cuts anything.**
- **Whether Auto Media Transfer gets in the way of Multiview's Wi-Fi.**

## A 45-minute rehearsal

At home, with all your cameras, before the first event. The waits are put to use: while the cameras roll you check one thing, and
while the iPhone is locked, another. It uses the Apple Watch app too. Without a watch, skip what happens on the wrist.

**The day before**

- Connect every camera once, so that Multiview remembers them.
- Go through the list on all of them, with one exception: on **C**, leave Auto Power Off at the shortest time it offers.

**Before you start the clock**

- Full batteries, room on the cards, and the iPhone unplugged. The watch on your wrist, in silent mode.
- A laptop showing a clock with seconds, where every camera can see it.
- The network you use at events, and a way to cut it: the router's plug, or the switch of the iPhone's hotspot.
- The cameras set differently on purpose, all in 4K at 25 fps or at your usual frame rate:

| Camera | Where | How |
| --- | --- | --- |
| **A** | One meter from you, with the DJI Mic if you have one | D-Log2, 1×, automatic exposure with an ISO range |
| **B** | Three meters away | D-Log, 3×, manual exposure with automatic ISO |
| **C** | At the back, on your weakest charger | Normal, 1×, automatic exposure |
| **D** | Next to C, on a good charger | The same as C, to compare, with Auto Power Off at its longest |

With two cameras, B also does what the list below asks of C: give it the weak charger and the short Auto Power Off.

During the takes, say out loud what you are doing and the time on the laptop. The cameras take the notes for you. If C switches
itself off, you have your answer: switch it on, give it the longest time and carry on. If a button is slow or needs a second
tap, write down the time, because you cannot provoke a lost command on purpose.

- **Minute 0.** Switch on A only. Open Multiview and, under *Go on as last time*, tap **Go on**. After 30 seconds, switch on
  the others. Turn the iPhone sideways and choose **2 × 2** in **LAYOUT**.<br>
  *Write down:* seconds until you see each picture. Any picture that stutters.
- **Minute 4.** Open **Ready?**. Then open **CAMERA**, choose **All**, set *Automatic, up to* 1600 and 4000 K, and send.
  Look at the screen of each camera. Do not touch C.<br>
  *Write down:* whether *Ready?* says that the colors differ. Whether its card minutes are the ones each camera shows. What
  each camera answered, and whether its own screen says 1600 and 4000.
- **Minute 6.** Turn off the lights for half a minute.<br>
  *Write down:* the highest ISO you see on each camera. If it took the ceiling, it should not go over 1600.
- **Minute 7.** On A, look at the highest values its ISO range offers in D-Log2. Then tap 3× on its screen, wait ten seconds
  and go back to 1×.<br>
  *Write down:* those values. The color, the ISO and the ceiling after 3×, and again back at 1×.
- **Minute 9.** In *Ready?*, tap **Match the cameras** and copy from B. Turn off **Fix what B has on automatic**, which comes
  switched on: with it, the ISO is fixed on every camera and the ceiling of minute 13 does nothing. Leave the rest on. Tap the
  button at the bottom, which says **Match** and the letters of the cameras that will change. Open *Ready?* again.<br>
  *Write down:* seconds until the picture comes back. Anything else that moved: zoom, sound, framing. The ceilings it shows
  now. If C has switched itself off, when, and whether the app told you.
- **Minute 11.** **Take 1.** Start all the cameras from the iPhone. Clap three times where they can all see you.<br>
  *Write down:* how many taps you feel on your wrist: it should be one per camera. The exact words on the iPhone.
- **Minute 12.** Tap **Mark** on the watch while you say “mark” and the time on the laptop. Lower your arm.<br>
  *Write down:* nothing. The clip will have it.
- **Minute 13.** **All** again: up to 800 and 5600 K. Tap **Send while they record**, then **Change now**. Half a minute
  later, send 1600 and 4000 K again.<br>
  *Write down:* whether each camera takes it. Whether its recording time keeps running.
- **Minute 14.** Hold **DISP** until the screen goes dark. Talk for ten minutes, with one full minute of silence. Touch
  nothing.<br>
  *Write down:* any alert, which one and when, because here it is a false one. At the end, slide to see the cameras: whether
  the pictures still arrive with the camera screens off, the batteries, how hot the iPhone is, and whether C lost charge
  while it said it was charging.
- **Minute 24.** Cut the network for two minutes, with your arm down. Put it back.<br>
  *Write down:* seconds until your wrist buzzes. Whether the red lights keep blinking on the cameras. Seconds until each
  camera is back.
- **Minute 27.** Stop B with its own button, with your arm down. Then tap **Record the missing cameras**.<br>
  *Write down:* seconds until the buzz and the red band. Whether B starts at the first try.
- **Minute 28.** Switch off A's transmitter, if it has one, and talk for 20 seconds. Then shout right next to C.<br>
  *Write down:* whether the app says that A has stopped hearing, and when. When you shout, whether C's meter fills up or
  drops at once.
- **Minute 29.** On B, double-tap yourself, take two steps and press the joystick to let go. Turn C's tripod a little. Half
  a minute later, push C's joystick to one side.<br>
  *Write down:* the three times. Afterwards, the take log should report a single move, at the time of the joystick.
- **Minute 30.** Clap three times and stop all the cameras. Tap **10** on *Tell me if nothing records*, which goes away
  after ten seconds. Keep quiet for fifteen seconds, then talk for half a minute.<br>
  *Write down:* how much each camera says it saved, and how long that takes to appear. Whether the app says that it sounds
  like the last take and no camera is recording. In *Ready?*, until what time the cameras last.
- **Minute 31.** **Break.** Lock the iPhone and put it in your pocket. Leave B and C alone. Switch A off and on again.<br>
  *Write down:* whether A kept 1600 and 4000 K. Whether it aims at the same place.
- **Minute 33.** On A, in manual, look at the shutter speeds at 24, 25, 30 and 50 fps, first at 1× and then at 3×.<br>
  *Write down:* where 1/50 or 1/100 is missing. On 60 Hz mains, 1/60 or 1/120.
- **Minute 35.** On A, look for what [nobody has checked](#nobody-has-checked-these-yet). Save a Custom Mode, change the
  white balance and the ceiling, and go back to it.<br>
  *Write down:* the menu and the values of each thing. What the Custom Mode brought back, and what it did not.
- **Minute 40.** Wait for the notice, without taking the iPhone out.<br>
  *Write down:* whether it comes on time, on the iPhone and on the watch. Whether B and C are still on.
- **Minute 41.** Put A in the Stage preset. From **All**, send 4400 K.<br>
  *Write down:* whether A takes it in that preset.
- **Minute 42.** Take Stage off, and switch C on if it had gone off. **Take 2.** Start all the cameras and leave the app.
  Come back after two minutes.<br>
  *Write down:* whether the notices come at 20 seconds and at two minutes, also on the watch. What the app says when you
  come back.
- **Minute 44.** With all the cameras recording, force quit Multiview. Open it and tap **Go on**. When they are all back,
  stop them.<br>
  *Write down:* seconds until it finds each one. Whether any of them stops recording.

**Afterwards, on the Mac.** Copy the cards with [Cuadra](../OpenPocketCine/tools/cuadra/README.md), put the take log beside
them and open the result in Final Cut Pro.

- [ ] The six claps fall on the same frame in every camera.
- [ ] The first frame of each clip shows the laptop's clock: that is how far apart the cameras started.
- [ ] Your voice saying “mark” and the mark itself: the gap between them is the watch's delay.
- [ ] The clips are whole at minutes 13 and 24, and all through take 2.
- [ ] The first two seconds of each clip have no beep.
- [ ] The gigabytes in the take log are the ones you copied.

**What 45 minutes cannot tell you**

- **Heat and batteries.** One evening, record 75 minutes without a break in 4K at 60 fps, and look for lost frames where the camera
  changes files.
- **The light of a real room.** Record ten seconds per camera with the LED lights at their lowest and the stage screen on. That is
  where you see whether 1600 is a good ceiling, and whether anything flickers.

---

DJI's FAQ and specs open in your country's version. From the United States they may say “Page not found”: DJI's site has no page
for this camera there.

[m7]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=7
[m16]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=16
[m18]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=18
[m20]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=20
[m21]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=21
[m22]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=22
[m23]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=23
[m24]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=24
[m25]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=25
[m30]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=30
[m32]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=32
[m34]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=34
[m35]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/UM/v1.02/OSMO_POCKET_4P_User_Manual_v1.0_en.pdf#page=35
[faq]: https://www.dji.com/osmo-pocket-4p/faq
[specs]: https://www.dji.com/osmo-pocket-4p/specs
[rn]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/RN/20261215/DJI_Osmo_Pocket_4P_Release_Notes_en.pdf
[rn3]: https://terra-1-g.djicdn.com/6189933d30024fc1b331bffe4fe41837/osmo-pocket-4p/RN/20261215/DJI_Osmo_Pocket_4P_Release_Notes_en.pdf#page=3
[mic3]: https://dl.djicdn.com/downloads/DJI%20Mic%203/20250828/UM/DJI_Mic_3_User_Manual_EN.pdf#page=22
[p3rn]: https://dl.djicdn.com/downloads/DJI_Osmo_Pocket_3/RN/20240515/DJI_Osmo_Pocket_3_Release_Notes_en.pdf
[p3m11]: https://dl.djicdn.com/downloads/DJI_Osmo_Pocket_3/UM/20250826/DJI_Osmo_Pocket_3_User_Manual_v1.0_en.pdf#page=11
[p3m18]: https://dl.djicdn.com/downloads/DJI_Osmo_Pocket_3/UM/20250826/DJI_Osmo_Pocket_3_User_Manual_v1.0_en.pdf#page=18
[p4rn]: https://dl.djicdn.com/downloads/DJI_Osmo_Pocket_4/RN/DJI_Osmo_Pocket_4_Release_Notes_en11.pdf
[leeming]: https://leemingcolor.com/guides/Leeming-Color-DJI-Osmo-Pocket-4P-Setup-Guide.pdf#page=3
[guide]: https://opencapture.org/openpocketcine/docs/guides/troubleshooting/#before-pairing
[pvc]: https://www.provideocoalition.com/review-osmo-pocket-4p/
[split]: https://note.com/nice_dog9512/n/n8f3957478de5?hl=en
[freewell]: https://freewellgear.com/blogs/news/dji-pocket-4p-settings-best-setup-for-cinematic-video
