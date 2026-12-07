<p align="center"><img src="docs/icon.png" width="112" alt="Cue icon"></p>

<h1 align="center">Cue</h1>

<p align="center">A small teleprompter that sits in the MacBook notch, right under the camera.</p>

<p align="center"><img src="docs/prompter.png" width="620" alt="The prompter under the notch"></p>

When you read notes on a call, your eyes go wherever the notes are and people notice. Cue puts the text
just below the camera, in a black strip that hangs down from the notch, so reading looks a lot more like
eye contact.

<p align="center"><img src="docs/walkthrough.gif" width="760" alt="A helper types a note on their phone and it shows up next to the script in the notch"></p>

<p align="center"><a href="docs/cue-walkthrough.mp4">Watch the full walkthrough with narration (50 seconds)</a></p>

## What it does

- Shows your script under the notch. The words you've read go grey and the current one stays white.
- Two ways to scroll:
  - Automatic keeps moving at the speed you set. A short pace test finds a good starting speed, and you
    can nudge it with ⌃⌥← and ⌃⌥→ while you read.
  - AI listening (beta) follows the words you say, using Apple's on-device speech recognition. It's
    handy but less reliable, especially with names or a noisy room.
- Lets you pick the font, weight, size, line spacing and an optional glow in a few colors. A live
  preview at the top of Settings scrolls while you change them.
- Keeps a list of scripts. Each one remembers where you stopped.
- Lets someone help from their phone. More on that below.
- Asks macOS to keep the prompter out of screen shares and recordings.

<p align="center"><img src="docs/window.png" width="760" alt="The Cue window with a script open"></p>

## Helper sessions

A friend or producer can follow along on their phone while you read.

Open the Helper tab and click Start Session. They scan the QR code or open the link, then type the
6 character code. You both need to be on the same Wi-Fi.

- Their phone shows your whole script and scrolls along as you read. If they scroll it, your prompter
  moves to the same spot.
- Whatever they type shows up next to your script while they're typing. Clear takes it away.
- While someone is connected, the prompter gets a bit smaller to make room for their note.
- They can also start and pause, change the speed or swap the script.

<p align="center"><img src="docs/helper-note.png" width="660" alt="A helper's note next to the script"></p>

Cue serves the helper page itself, so nothing goes through a server and nobody needs an account. Every
request has to carry the code, and New Code disconnects everyone.

## Install

macOS 14 or later. It runs on any Mac but it's made for the ones with a notch.

Build it with the Xcode Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/opixdown/cue.git
cd cue
./build.sh --run
```

The app ends up in `build/Cue.app`. Drag it to Applications if you want to keep it.

## Shortcuts

These work from any app, so you can stay in Zoom, Meet or OBS.

| Keys | Action |
|---|---|
| ⌃⌥Space | Start or pause |
| ⌃⌥R | Back to the top |
| ⌃⌥↑ / ⌃⌥↓ | Previous or next line |
| ⌃⌥← / ⌃⌥→ | 5 wpm slower or faster |
| ⌃⌥X | Hide the helper's note |
| ⌃⌥H | Hide or show the prompter |
| ⌃⌥E | Open the Cue window |

You can also scroll with two fingers over the prompter. The small × in its corner hides it, and so does
Hide Prompter at the top of the window. ⌃⌥H or starting to read brings it back.

## Settings

The preview at the top runs on its own at your current speed, so you can see a change before you use it.

<p align="center"><img src="docs/settings.png" width="760" alt="Cue settings"></p>

## Privacy

Automatic mode doesn't touch the microphone. AI listening uses it, and the audio stays on your Mac. Scripts are saved in `~/Library/Application Support/Cue/scripts.json`. There's no analytics.

## Code

| File | |
|---|---|
| `PrompterModel.swift` | Script, line wrapping, scrolling, pace, notes |
| `Matcher.swift` | Matches recognized words to the script for AI listening |
| `SpeechTracker.swift` | Microphone level and speech recognition |
| `NotchViews.swift` | The notch overlay |
| `MainWindow.swift` | The main window and the pace test |
| `RemoteServer.swift` | Local HTTP server for helper sessions |
| `Resources/remote.html` | The helper page |
| `Tools/make-icon.swift` | Draws the app icon |
| `DemoTour.swift`, `Tools/tour-video.swift` | The scripted walkthrough and the tool that records and edits it |

`Cue --share` starts a helper session without opening the window and prints the link.

`Tools/make-video.sh` rebuilds the walkthrough video. Cue plays a scripted tour in a throwaway home
folder, so your own scripts and settings aren't touched. Other apps are left out of the recording, and the zooms
and captions are added afterwards. The soundtrack is narration from `Tools/voiceover.txt`, read by
`am_puck` from Kokoro, an open-source voice model that runs offline (setup steps are in
`Tools/kokoro-speak.py`; without it the macOS voice Daniel is used). Quiet music sits under the voice,
and there are soft sounds for clicks, typing and each new shot. The music and effects in `Tools/audio`
were synthesized from scratch, so there's nothing to license. Your terminal needs Screen Recording permission, and Cue takes over
the screen for about a minute while it plays.

## Not done yet

- Helper sessions over the internet, not only on the same Wi-Fi
- Mirrored text for glass teleprompter rigs
- Importing from Google Docs or Markdown files
- Signed and notarized downloads

Issues and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). MIT licensed.
