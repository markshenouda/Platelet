# pilot + platelet — a local computer-use agent in Blood

A fully local macOS computer-use agent:

- **`pilot`** (CLI): reads the frontmost app's Accessibility tree, asks **Qwen3.5-2B** (Q8_0, local
  `llama-server`) for one tool call at a time, and acts through macOS Accessibility + CGEvent.
- **`platelet`** (UI, in `../platelet`): the floating kawaii blood-cell blob at top-center. **Hold ⌥Space** to talk and
  release to run: it records while held, transcribes with **Qwen3-ASR-0.6B** (MLX) on release,
  runs `pilot voice-run`, and shows progress in a speech bubble under the blob. While the agent
  acts, a soft virtual cursor glides to each click target (rippling on the click) and the blob's
  eyes follow it — otherwise the eyes follow your real mouse pointer.

Everything except the model runtimes (llama.cpp / mlx-stt) is Blood.

## Prerequisites

```sh
brew install llama.cpp                      # llama-server
uv tool install git+https://github.com/nachoal/mlx-stt && stt setup --download-models core
```

Models (in `pilot/models/`): `Qwen3.5-2B-Q8_0.gguf` + `mmproj-F16.gguf` from
`unsloth/Qwen3.5-2B-GGUF`.

```sh
# LLM server (OpenAI-compatible, tool calling on)
llama-server -m models/Qwen3.5-2B-Q8_0.gguf --mmproj models/mmproj-F16.gguf \
  --host 127.0.0.1 --port 8080 --jinja -c 32768 -fa on -ngl 99 --temp 0.1
```

Permissions: Accessibility, Screen Recording and Microphone for the terminal/app that launches
`pilot` (`pilot doctor --prompt` asks; `pilot doctor` shows status).

## Build & run

```sh
export PATH="$HOME/.blood/bin:$PATH"
cd pilot && blood check && blood test && blood build pilot.main -o ./pilot
cd ../platelet && blood check && blood test && blood build platelet.main -o ./platelet
```

```sh
./pilot doctor
./pilot inspect                    # frontmost app AX outline + windows
./pilot run "Replace all text in the TextEdit document with: hello world"
./pilot voice-run /tmp/pilot-voice.wav   # transcribe → run agent
./platelet &                       # blob + bubble; ⌥Space push-to-talk; pkill platelet to quit
```

CLI actions: `windows`, `tree [pid] [depth] [nodes]`, `click x y [button] [count]`,
`click-id id`, `set-value id text`, `type text`, `key combo`, `scroll dy [dx]`, `launch app`,
`capture x y w h path`, `voice [secs]`, `listen [secs]`, `ask prompt`, `status`.

## How it works

| File | Role |
|---|---|
| `mac/shim.m` | ObjC shim (C ABI): AX snapshot/actions, CGEvent input, window list, app launch, mic recording (`AVAudioEngine` → 16 kHz WAV), clipboard, file/spawn helpers |
| `mac.blood` | FFI wrappers, JSON views (`AxSnap`/`AxNode`/`WinInfo`), snapshot formatter, keycode/combo parser |
| `llm.blood` | OpenAI-compatible chat client over `pkg/http`, tool-call JSON build/parse |
| `agent.blood` | System prompt, 8-tool schema, observe → think → act loop, stuck-loop guard, step budget |
| `status.blood` | `/tmp/pilot-status.json` shared by CLI (writer) and Platelet (reader); `write_status_at` adds `cx`/`cy` so Platelet can place the virtual cursor |
| `main.blood` | CLI entry (`pilot.main`) |
| `../platelet/main.blood` | Platelet UI (`ui` + `ui.app`): biconcave blood-cell blob, bubble and virtual-cursor windows (NoKey, cursor ignores mouse), hold-⌥Space push-to-talk (Carbon hotkey press/release counts polled each tick), state expressions, eye tracking, cursor glide + click ripple |

Agent tools: `click(id)`, `click_xy(x,y)`, `set_value(id,text)`, `type_text(text)`, `key(combo)`,
`scroll(direction,amount)`, `launch_app(name)`, `open_url(url)`, `done(summary)`.

Order-following safeguards:
- Simple commands are routed deterministically before the LLM: `open <app>` → `launch_app`,
  `open <website|domain>` → `open_url` (known sites map, e.g. YouTube → https://youtube.com),
  `search [the web] for <query>` → Google search URL. No model call needed.
- In the LLM loop, `launch_app` is guarded: website names and browser launches for a website
  task are converted into `open_url`, and errors tell the model not to repeat the same call.
- The system prompt states apps vs websites, cmd shortcuts, error handling, and when to call `done`.

Notes:
- `type_text` uses clipboard + Cmd+V and restores the previous clipboard (Unicode key events were
  unreliable in TextEdit).
- Platelet windows use `PanelFocus.NoKey` so showing the bubble never steals keyboard focus from the
  app being controlled.
- Platelet is built from the workspace (`../workspace.blood` has members `pilot`, `platelet`); the shim is
  duplicated at `platelet/mac/shim.m` because FFI C sources are per-package.
