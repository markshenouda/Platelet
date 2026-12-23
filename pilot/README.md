# Pilot CLI

Pilot is the command-line agent behind [Platelet](../README.md). Follow the [setup guide](../README.md#get-started) to build it, start the local server, and grant permissions. Run the examples below from the **repository root**. The overlay is optional.

## Check the connection

```sh
./pilot/pilot doctor
./pilot/pilot ask "What is the keyboard shortcut for Find on a Mac?"
```

`ask` sends a prompt to the local model with no desktop tools. `run` **acts on your Mac**. For example, these commands open an app and run a Google search in your default browser.

```sh
./pilot/pilot run "Open TextEdit"
./pilot/pilot run "Search for sunset cruises on the Nile in Cairo"
```

Pilot checks the server before routing a task. It handles recognized app names, sites, domains, and search phrases directly. Other requests go through the [agent loop](agent.blood).

## Inspect an app

Running a command often puts Terminal in front. To inspect a different app, start the delay below and switch to the target window within three seconds.

```sh
sleep 3 && ./pilot/pilot inspect
```

The output includes the active app’s Accessibility tree and a window list. Element IDs belong to a single snapshot. Check them again after a page loads or the interface changes.

## Test speech recognition

Supply an explicit output path for `voice`. The current defaults for `voice` and `listen` point to a machine-specific temporary directory.

```sh
recording_dir=$(mktemp -d)
./pilot/pilot voice 4 "$recording_dir/command.wav"
stt transcribe "$recording_dir/command.wav" --backend qwen3-asr-0.6b
```

That records four seconds and prints the transcript. To **execute** the spoken task, run `./pilot/pilot voice-run "$recording_dir/command.wav"`. The recording remains in the temporary directory.

## Command reference

Append these arguments to `./pilot/pilot`. Commands that send input act on the current desktop immediately.

| Arguments | Effect |
| --- | --- |
| `doctor [--prompt]` | Check permissions, the active app, and model health. The flag requests Accessibility and Microphone access. |
| `status` | Read the last task state shared with Platelet. |
| `windows`, `inspect`, `raw` | List windows, inspect the active app, or print its raw Accessibility snapshot. |
| `tree [pid] [depth] [nodes]` | Inspect a particular process, optionally limiting the traversal. |
| `launch app`, `open-url url` | Activate an app or open a URL through macOS. |
| `click x y [button] [count]`, `mouse x y` | Click or move the pointer. Coordinates are in screen points from the top left. |
| `click-id id`, `set-value id text` | Press an accessible control or set its value. |
| `type text`, `paste text` | Paste into the focused field. Only `type` attempts to restore previous plain text. Both can replace other clipboard formats. |
| `key combo`, `key-down combo`, `key-up combo` | Send a shortcut such as `cmd+f`, or send its press and release separately. |
| `scroll dy [dx]` | Scroll by a number of lines. Positive `dy` scrolls down. |
| `capture x y w h path` | Save a screen region as a PNG. Requires Screen Recording access. |
| `voice [seconds] [path]`, `listen [seconds]` | Record a WAV, or record and transcribe. Both default to four seconds. |
| `ask prompt`, `run task`, `voice-run path` | Ask the local model, execute a typed task, or transcribe and execute a WAV. |

## Implementation

[main.blood](main.blood) dispatches commands. [mac.blood](mac.blood) formats snapshots and parses shortcuts. [llm.blood](llm.blood) builds OpenAI-compatible requests for the local server.

The model can request `click`, `click_xy`, `set_value`, `type_text`, `key`, `scroll`, `launch_app`, `open_url`, or `done`. [status.blood](status.blood) writes progress and click coordinates to `/tmp/pilot-status.json` for the [overlay](../platelet/main.blood).

Blood links native sources per package. Keep [Pilot’s Objective-C bridge](mac/shim.m) and [Platelet’s copy](../platelet/mac/shim.m) in sync.
