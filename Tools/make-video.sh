#!/bin/bash
# Records the walkthrough, renders build/cue-walkthrough.mp4 and docs/walkthrough.gif, and adds narration.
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
.build/tools/tour-video render "$WORK" build/cue-walkthrough.mp4 docs/walkthrough.gif 11.0 21.0 --icon docs/icon.png
# Soundtrack: narration from Tools/voiceover.txt, music and sound effects from Tools/audio.
# The voice is Kokoro's am_puck when it's set up (see Tools/kokoro-speak.py), otherwise the macOS
# voice Daniel. Set VOICE to choose, e.g. VOICE=kokoro:am_michael or VOICE="Evan (Premium)".
if [[ -z "${VOICE:-}" ]]; then
  if [[ -x .build/voice/.venv/bin/python ]]; then VOICE=kokoro:am_puck; else VOICE=Daniel; fi
fi
.build/tools/tour-video narrate build/cue-walkthrough.mp4 Tools/voiceover.txt --voice "$VOICE" \
  --timeline "$WORK/timeline.json" --sounds Tools/audio
rm -rf "$WORK"
