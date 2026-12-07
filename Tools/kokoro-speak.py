# Speaks one line with Kokoro, an open-source voice model that runs on your Mac.
# Used by `tour-video narrate --kokoro <voice>`. Setup (once, about 350 MB):
#
#   python3.13 -m venv .build/voice
#   .build/voice/bin/pip install kokoro-onnx soundfile
#   curl -L -o .build/voice/kokoro-v1.0.onnx \
#     https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx
#   curl -L -o .build/voice/voices-v1.0.bin \
#     https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin
#
# Male voices include am_michael, am_fenrir, am_onyx, am_adam and bm_george (British).

import sys
from pathlib import Path

import soundfile as sf
from kokoro_onnx import Kokoro

voice, out, text = sys.argv[1], sys.argv[2], sys.argv[3]
here = Path(__file__).resolve().parent.parent / ".build" / "voice"
kokoro = Kokoro(str(here / "kokoro-v1.0.onnx"), str(here / "voices-v1.0.bin"))
samples, rate = kokoro.create(text, voice=voice, speed=1.0, lang="en-us" if voice.startswith("a") else "en-gb")
sf.write(out, samples, rate)
