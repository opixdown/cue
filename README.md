<p align="center"><img src="docs/icon.png" width="96" alt="Cue icon"></p>

<h1 align="center">Cue</h1>

<p align="center">A teleprompter that sits in your MacBook's notch, right under the camera.</p>

<p align="center">
  <a href="https://github.com/opixdown/cue/releases/latest/download/Cue.dmg"><b>Download for Mac</b></a> ·
  <a href="https://getcueapp.vercel.app">Website</a> ·
  <a href="https://getcueapp.vercel.app/#video">Watch the video</a>
</p>

<p align="center"><img src="docs/walkthrough.gif" width="760" alt="A helper types a note on their phone and it shows up next to the script in the notch"></p>

Your script scrolls just below the camera, so reading on a call looks like eye contact.

- **Scrolls by itself** at the speed you set, or follows your voice with AI listening (beta).
- **A helper can join from their phone.** Their note shows up next to your script while they type, and scrolling their copy moves your prompter.
- **Your look:** font, weight, size and an optional glow, with a live preview.
- **Stays out of screen shares and recordings**, and the × or ⌃⌥H hides it.

## Install

Download [Cue.dmg](https://github.com/opixdown/cue/releases/latest/download/Cue.dmg) and drag Cue to Applications. It needs macOS 14 or later and works on Apple Silicon and Intel.

Cue isn't notarized yet, so the first time macOS says it can't check it. Right click Cue in Applications, choose Open, then Open again. You only do this once.

## Shortcuts

| Keys | |
|---|---|
| ⌃⌥Space | Start or pause |
| ⌃⌥← ⌃⌥→ | Slower or faster |
| ⌃⌥↑ ⌃⌥↓ | Previous or next line |
| ⌃⌥R | Back to the top |
| ⌃⌥H | Hide or show the prompter |
| ⌃⌥X | Hide the helper's note |
| ⌃⌥E | Open the Cue window |

## Build it yourself

```sh
git clone https://github.com/opixdown/cue.git && cd cue
./build.sh --run
```

`Tools/make-dmg.sh` builds the DMG and `Tools/make-video.sh` remakes the demo video.

## Privacy

No account, no analytics. Automatic mode never touches the microphone. AI listening and helper sessions stay on your Mac and your Wi-Fi.

MIT licensed. Issues and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md).
