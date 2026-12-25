# Voices

## Which voice you start with

Until you choose one, Verso takes the best Russian voice it finds installed: Silero, then Piper,
then macOS. The only Russian voice macOS ships with is **Milena (Compact)**, Apple's lowest
quality tier, so if books sound rough, that is the one reading. Three ways out, cheapest first.

The neural voices live in a `.tools/` folder: in the project the app was built from, or, on a Mac
without the project, in `~/Library/Application Support/ListrDesktop/.tools/`. It does not come with
Verso: each neural voice below is installed with a few commands in Terminal, once. They need
[uv](https://docs.astral.sh/uv/) (`brew install uv`). Go to the folder that is to hold `.tools/` first:

```bash
cd ~/"Library/Application Support/ListrDesktop"   # or the project folder, if you built Verso yourself
```

Then restart Verso, and the voice is in Settings → **Voice**.

Whatever the engine writes, WAV and AIFF are kept as AAC (`.m4a`, about 30 MB an hour instead of
350). Commands that write `mp3` or `m4a` keep their own file.

## 1. Better system voice (no tooling)

System Settings → Accessibility → Spoken Content → System Voice → Manage Voices → Russian.
Install **Milena (Enhanced)** or **(Premium)** if offered, then pick it in Settings → Voice.
Still not neural, but a clear step up from Compact.

## 2. Piper (local, offline)

Install it with its four Russian voices from
[rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices):

```bash
uv venv --python 3.12 .tools/piper-venv
uv pip install -p .tools/piper-venv piper-tts
for v in irina denis dmitri ruslan; do
  folder=".tools/piper-voices/ru_RU-$v-medium"
  mkdir -p "$folder"
  base="https://huggingface.co/rhasspy/piper-voices/resolve/main/ru/ru_RU/$v/medium/ru_RU-$v-medium.onnx"
  curl -fL "$base"      -o "$folder/ru_RU-$v-medium.onnx"
  curl -fL "$base.json" -o "$folder/ru_RU-$v-medium.onnx.json"
done
```

Pick one under **Piper** in Settings → **Voice**. Any `*.onnx` + `*.onnx.json` pair dropped into the
voices folder shows up in that menu automatically.

Piper now lives at [OHF-Voice/piper1-gpl](https://github.com/OHF-Voice/piper1-gpl) (GPL-3; the old
`rhasspy/piper` repo is archived). Update it with
`uv pip install -U -p .tools/piper-venv piper-tts` — existing `.onnx` voices keep working.

Quality: clearly better than Milena Compact, roughly "good podcast" level. Fully offline, ~1× realtime on Apple silicon.

## 3. Command engine (anything with a CLI)

Settings → Voice → **Custom command…** runs a shell command per chapter:

- `{text_file}` — path to a UTF-8 file holding the chapter text
- `{output}` — path the command must write audio to

Set **Audio format** to the container the command writes (`wav`, `mp3`, `m4a`…). The chapter text is passed as a file, never on the command line.

### edge-tts — natural Russian, needs network, unreliable

Microsoft's neural voices. Two presets are one click away in Settings.

```bash
pipx install edge-tts   # or: uv tool install edge-tts
```

```
edge-tts --voice ru-RU-SvetlanaNeural --file {text_file} --write-media {output}
```

Audio format: `mp3`. Voices: `ru-RU-SvetlanaNeural` (female), `ru-RU-DmitryNeural` (male).
This is a cloud call — the only engine here that leaves the machine.

Needs edge-tts **7.3.1 or newer**: older versions are rejected by Microsoft with `403`
(`pip install -U edge-tts`). It is an unofficial endpoint that often drops requests with
"No audio was received". Verso tries a chapter five times before marking it failed and moving on;
press **Convert** again to retry the failed ones.

### Silero v5.6 — best choice for Russian books

Built for Russian; it places stress and resolves homographs by itself: 34 of 40 test phrases like
«замок закрыт на замок» right, against 22 for Piper. Non-commercial license. Latin-script words (English names, titles) are skipped, not read.

```bash
uv venv --python 3.12 .tools/silero-venv
uv pip install -p .tools/silero-venv silero scipy num2words  # num2words: Silero reads no digits, so numbers are spelled out
```

Once that folder exists, the Silero voices appear in Settings → **Voice**. They run [`script/silero_tts.py`](../script/silero_tts.py):

```
.tools/silero-venv/bin/python script/silero_tts.py {text_file} {output} xenia
```

Audio format: `wav`. Other speakers: `baya`, `kseniya`, `eugene`, `aidar`. The first run downloads the model (148 MB);
after that it needs no network.

### Qwen3-TTS — most natural offline voice, Apple silicon only

Runs through [mlx-audio](https://github.com/Blaizzy/mlx-audio). Apache-2.0. Reads Russian and
English in the same text. Slower than Piper: about 1.7× faster than real time on an M-series Mac
(a 75-second chapter took 44 seconds here), so a long book takes hours.

```bash
uv venv --python 3.12 .tools/mlx-venv
uv pip install -p .tools/mlx-venv mlx-audio
```

Once that folder exists, the Qwen3-TTS voices appear in Settings → **Voice**. They run [`script/qwen_tts.py`](../script/qwen_tts.py):

```
.tools/mlx-venv/bin/python script/qwen_tts.py {text_file} {output} serena
```

Audio format: `wav`. The first run downloads the model (about 1 GB).

### Other models that speak Russian (checked November 2026, not tested in this app)

| Model | Runs | License | Notes |
| --- | --- | --- | --- |
| Chatterbox Multilingual | local, wants a GPU | MIT | 23 languages incl. Russian, voice cloning |
| F5-TTS Russian fine-tunes (ESpeech) | local, wants a GPU | varies | highest-rated open Russian quality in roundups |
| XTTS-v2 (`coqui-tts` fork) | local, slow on CPU | non-commercial | original Coqui is shut down |

Kokoro does **not** support Russian. Anything above works as a custom command as long as
you wrap it in a command that reads a text file and writes an audio file.

## Word highlight accuracy

The highlight follows timings saved next to each chapter's audio:

| Engine | Timing | How |
| --- | --- | --- |
| System | exact per word | the voice reports where every word starts |
| Piper | exact per sentence or clause | Verso synthesizes piece by piece through Piper's Python API |
| Silero and Qwen3-TTS presets | exact per sentence or clause | the scripts write `{output}.segments.json` |
| Other commands | estimated | spread over the whole chapter by word length and punctuation |

A custom command can opt in by writing `{output}.segments.json`: a JSON array of
`{"location", "length", "start", "end"}` — UTF-16 offsets into the text file, seconds in the audio.
Chapters converted before this existed keep their estimated timings until you regenerate the audio.

## Comparing voices

Settings → **Play a sample sentence** reads one sentence with the chosen voice. Use it to compare
voices before committing to a long book. To redo a book in another voice, open it and press
**Regenerate audio** under “This book” on the right (View → Show Sidebar). Each chapter keeps its old audio until the new one is ready.
