# Contributing to Cue

## Setup

```sh
./build.sh --run
```

Only the Xcode Command Line Tools are needed. The app is a Swift package that `build.sh` wraps into `build/Cue.app`.

## Tips

- macOS asks for microphone and speech permission again after every rebuild, because local builds are ad-hoc signed.
- `Cue --share` starts a helper session and prints the link, which makes the helper page easy to test with `curl`.
- `Cue --tab settings --hide-prompter` opens straight to a tab, handy for screenshots.
- The main window uses standard macOS controls and system colors. Please keep it that way; only the notch overlay has its own colors (`Theme.swift`).

## Pull requests

- Keep changes focused and describe how you tested them (which Mac, notch or not, which mode).
- Run `swift build -c release` before opening the PR; CI runs the same build.
