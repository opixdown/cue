<p align="center"><img src="docs/icon.png" width="112" alt="Cue icon"></p>

<h1 align="center">Cue</h1>

<p align="center">A small teleprompter that sits in the MacBook notch, right under the camera.</p>

When you read notes on a call, your eyes go wherever the notes are and people notice. Cue puts the text
just below the camera, in a black strip that extends down from the notch, so reading looks a lot more like
eye contact.

## What it does

- Shows your script under the notch. The current line is bright and the lines you've read fade out.
- Scrolls at your reading speed. A short pace test measures your words per minute. By default Cue also
  pauses when you stop talking.
- AI listening (beta) follows the words you say, using Apple's on-device speech recognition. It's handy
  but less reliable than steady scrolling, especially with names or background noise.
- Manual mode, if you'd rather scroll yourself.
- Keeps a list of scripts. Each one remembers where you stopped.
- Lets someone else help from their phone. They open a link and type a 6 character code. Their phone
  shows your script and follows along as you read. If they scroll it, your prompter scrolls with them.
  Whatever they type shows up next to your text while they're typing, and the prompter gets a bit
  smaller to make room.
- Asks macOS to keep the prompter out of screen shares and recordings.

## Install

macOS 14 or later. It works on any Mac, but it's made for the ones with a notch.

Build it yourself with the Xcode Command Line Tools (`xcode-select --install`):

```sh
git clone https://github.com/opixdown/cue.git
cd cue
./build.sh --run
```

The app ends up in `build/Cue.app`. Move it to Applications if you want to keep it.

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

You can also scroll with two fingers over the prompter. The small × in its corner hides it, and so does Hide Prompter at the top of the Cue window. Either way, ⌃⌥H or starting to read brings it back.

## Helper sessions

Open the Helper tab and click Start Session. The other person scans the QR code (or opens the link) and
types the code. They need to be on the same Wi-Fi.

Cue serves the helper page itself, so nothing passes through a server and there's no account. Every
request has to include the code, and New Code disconnects everyone.

`Cue --share` starts a session without opening the window and prints the link.

## Privacy

Audio stays on your Mac. In steady mode Cue only checks how loud the mic is, to tell when you've stopped
talking. Scripts are saved in `~/Library/Application Support/Cue/scripts.json`. There's no analytics.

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

## Not done yet

- Helper sessions over the internet, not only on the same Wi-Fi
- Mirrored text for glass teleprompter rigs
- Importing from Google Docs or Markdown files
- Signed and notarized downloads

Issues and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). MIT licensed.
