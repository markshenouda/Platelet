# Platelet

**Control your Mac by voice.** Hold <kbd>⌥ Option</kbd> + <kbd>Space</kbd>, say “Open TextEdit,” then release. Once you have a blank document, ask Platelet to turn your travel plans into a numbered list.

Platelet is a macOS agent built in [Blood](https://github.com/anomalyco/blood). It can type, click, press shortcuts, and search the web. **Speech recognition and action planning run locally** on your Mac. No API key is required.

**The entire app is under 4 MB**, excluding AI models and runtimes. The Platelet and Pilot binaries total 3.55 MB on Apple silicon.

[Get started](#get-started) · [Try it](#try-it) · [How it works](#how-it-works) · [Troubleshooting](#troubleshooting) · [Pilot CLI](pilot/README.md)

![Platelet opens TextEdit and writes a numbered Cairo trip list with the Giza Pyramids, the Egyptian Museum, and a sunset cruise on the Nile.](docs/platelet-cairo.webp)

*Two voice commands in TextEdit. The captions, zooms, and postcards are video edits. Pauses and retries have been cut.*

## Get started

You’ll need an Apple silicon Mac running macOS 15 or later, the Xcode Command Line Tools, and [Homebrew](https://brew.sh/). Run the commands below from the repository root.

### 1. Install the tools and models

The workspace uses [Blood 0.0.19](https://github.com/anomalyco/blood/releases/tag/v0.0.19). If you already have that version, skip the installer.

```sh
installer=$(mktemp)
curl -fsSL https://raw.githubusercontent.com/anomalyco/blood/v0.0.19/tools/install/install.sh -o "$installer" &&
  sh "$installer" --version 0.0.19
```

Install [llama.cpp](https://github.com/ggml-org/llama.cpp) for action planning and [mlx-stt](https://github.com/nachoal/mlx-stt) for speech recognition.

```sh
brew install llama.cpp uv ffmpeg
uv tool install git+https://github.com/nachoal/mlx-stt
export PATH="$HOME/.blood/bin:$(uv tool dir --bin):$PATH"
stt setup --download-models core
```

Download the [Qwen3.5-2B files](https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/tree/main) used by the demo, about 2.7 GB in total. Git ignores `pilot/models/`.

```sh
mkdir -p pilot/models
base=https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main
for file in Qwen3.5-2B-Q8_0.gguf mmproj-F16.gguf; do
  curl -fL --retry 3 "$base/$file" -o "pilot/models/$file"
done
```

### 2. Build Pilot and Platelet

**Set the path before building.** Platelet starts the Pilot executable by absolute path. The first command updates `PILOT_BIN` in [platelet/main.blood](platelet/main.blood) for your checkout. Repeat this step if you move the repo, and keep that machine-specific change out of commits.

```sh
sed -i '' "s|^const PILOT_BIN: str = .*|const PILOT_BIN: str = \"$PWD/pilot/pilot\"|" platelet/main.blood
blood check
blood build pilot.main -o ./pilot/pilot
blood build platelet.main -o ./platelet/platelet
```

### 3. Start the local model

Leave this running in the first terminal.

```sh
llama-server -m pilot/models/Qwen3.5-2B-Q8_0.gguf \
  --mmproj pilot/models/mmproj-F16.gguf \
  --host 127.0.0.1 --port 8080 --jinja -c 32768 -fa on -ngl 99 --temp 0.1
```

### 4. Check permissions and launch

Open a second terminal in the repository root. Request **Accessibility** for reading and controlling apps and **Microphone** for push-to-talk.

```sh
export PATH="$HOME/.blood/bin:$(uv tool dir --bin):$PATH"
./pilot/pilot doctor --prompt
```

Allow the app that launches Platelet in **System Settings → Privacy & Security**. Reopen it if macOS asks. Run `doctor` again and look for `trusted` next to Accessibility and Microphone, and `up` next to the model. The voice agent reads the Accessibility tree. The separate `capture` command needs **Screen Recording** access.

```sh
./pilot/pilot doctor
./platelet/platelet
```

To stop Platelet, press <kbd>Control</kbd> + <kbd>C</kbd> in its terminal. Stop the model server separately in the first terminal.

## Try it

The pink character appears at the top of your screen. Hold <kbd>⌥</kbd> + <kbd>Space</kbd> for each command. Release the keys and wait for Platelet to finish before giving the next one.

> [!IMPORTANT]
> Platelet is experimental. It can click, paste, or press keys in the active app without asking for confirmation. Start with a disposable document and keep the target window in front. If a command times out, check what changed before repeating it.

1. **“Open TextEdit.”** Create a new document with <kbd>⌘</kbd> + <kbd>N</kbd> if you don’t already have a blank one.
2. **“Make a numbered list for my Cairo trip. The Giza Pyramids, the Egyptian Museum, and a sunset cruise on the Nile.”** Watch the list appear at the insertion point.
3. **“Open Wikipedia.”** Once the page loads, make sure the search field has focus.
4. **“Type Great Pyramid of Giza and press Enter.”** Wait for the article to load.
5. **“Press Command F and type height.”** The browser highlights matches on the page.
6. **“Search for the Egyptian Museum in Cairo.”**
7. **“Search for sunset cruises on the Nile in Cairo.”**

## How it works

| Component | What it does |
| --- | --- |
| [Platelet](platelet/main.blood) | Records while the shortcut is held, then starts `pilot voice-run`. A speech bubble shows progress and the character’s eyes follow the virtual cursor. |
| [Pilot](pilot/main.blood) | Transcribes the recording with Qwen3-ASR-0.6B via MLX. Recognized app launches, websites, and Google searches take a direct path after a server health check. |
| [Agent loop](pilot/agent.blood) | Reads the frontmost app’s Accessibility tree, asks Qwen3.5-2B for an action, and reads the updated interface. The loop stops after ten rounds or before a third identical consecutive action. |
| [macOS bridge](pilot/mac/shim.m) | Connects Blood to native Accessibility controls, keyboard and mouse events, audio recording, and the clipboard. |

**What stays local?** Pilot sends the task and interface text to [the server on `127.0.0.1:8080`](pilot/llm.blood). Opening a site or searching the web still sends the URL or query through your browser. The latest recording, task status, and command output can remain in `/tmp/pilot-voice.wav`, `/tmp/pilot-status.json`, and `/tmp/pilot-spawn.log`. Review them before sharing logs.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| The shortcut does nothing | Check whether another app uses Option + Space. Run `./pilot/pilot doctor` from the terminal that launches Platelet. |
| “Could not start pilot” | Check that `PILOT_BIN` points to the built executable. Rebuild Platelet after changing the path. |
| “Could not transcribe audio” | Run `command -v stt` and `stt doctor` in the same shell. Check Microphone access and the speech model download. |
| The model shows `DOWN` | Wait for `llama-server` to finish loading, then run `curl -fsS http://127.0.0.1:8080/health`. Even direct commands check this endpoint. |
| A command repeats or misses a field | Check the focused control. Try a shorter instruction or a keyboard shortcut. Some apps expose very little through Accessibility. |

## Development

Run `blood check` and `blood test` from the root to check both [workspace members](workspace.blood). The tests cover command routing, keyboard shortcuts, Accessibility snapshots, and the overlay. [Nova](agent-overlay/) is a separate prototype.

For typed commands, inspecting an app, or debugging a single action, see the [Pilot CLI reference](pilot/README.md).
