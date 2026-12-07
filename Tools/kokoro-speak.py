# Speaks one line with Kokoro, an open-source voice model that runs on your Mac
# (no account, nothing sent anywhere). Used by `tour-video narrate --voice kokoro:<voice>`.
#
# One-time setup, from the repo folder (about 340 MB):
#   mkdir -p .build/voice && cd .build/voice
#   uv venv --python 3.12 && uv pip install --python .venv/bin/python kokoro-onnx soundfile
#   curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx
#   curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin
#
# The video uses am_puck, a calm male voice. Others: am_michael, am_fenrir, am_onyx, bm_george.

import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from kokoro_onnx import Kokoro

voice, out, text = sys.argv[1], sys.argv[2], sys.argv[3]
speed = float(sys.argv[4]) if len(sys.argv) > 4 else 1.05
models = Path(__file__).resolve().parent.parent / ".build" / "voice"
kokoro = Kokoro(str(models / "kokoro-v1.0.onnx"), str(models / "voices-v1.0.bin"))
samples, rate = kokoro.create(text, voice=voice, speed=speed, lang="en-gb" if voice.startswith("b") else "en-us")
samples = samples / max(1.0, float(np.abs(samples).max()) / 0.95)
sf.write(out, samples, rate, subtype="PCM_16")
