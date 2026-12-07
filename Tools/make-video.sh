#!/bin/bash
# Records the walkthrough, renders docs/cue-walkthrough.mp4 and docs/walkthrough.gif, and adds narration.
# Needs Screen Recording permission for your terminal. Takes about two minutes, and Cue
# takes over the screen for one of them, so leave the keyboard alone while it plays.
set -euo pipefail
cd "$(dirname "$0")/.."

./build.sh
WORK=$(mktemp -d)
mkdir -p "$WORK/home" .build/tools
swiftc -O -o .build/tools/tour-video Tools/tour-video.swift

pkill -x Cue 2>/dev/null && sleep 1 || true
.build/tools/tour-video record "$WORK" build/Cue.app/Contents/MacOS/Cue
.build/tools/tour-video render "$WORK" docs/cue-walkthrough.mp4 docs/walkthrough.gif 28.6 38.4 --icon docs/icon.png
# Spoken narration from Tools/voiceover.txt. VOICE picks a macOS voice, e.g. VOICE="Evan (Premium)",
# or the Kokoro model with VOICE=kokoro:am_michael once it's set up (see Tools/kokoro-speak.py).
VOICE=${VOICE:-Daniel}
.build/tools/tour-video narrate docs/cue-walkthrough.mp4 Tools/voiceover.txt --voice "$VOICE"
rm -rf "$WORK"
