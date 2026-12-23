# HarborStats

A native Mac app for running local model experiments and monitoring a Linux server over SSH.

[![Download for Mac](.github/download-mac.svg)](https://github.com/dhavalsingh/HarborStats/releases/latest/download/HarborStats.dmg)

**macOS 14+ · Apple silicon and Intel** · [Release notes](https://github.com/dhavalsingh/HarborStats/releases/latest) · [SHA-256 checksum](https://github.com/dhavalsingh/HarborStats/releases/latest/download/HarborStats.dmg.sha256)

> **First launch** · HarborStats v1.4 is ad hoc signed and hasn’t been notarized by Apple. If macOS can’t verify the developer, review [Apple’s guidance](https://support.apple.com/en-us/102445). Only if you trust the download, go to **System Settings → Privacy & Security → Open Anyway** after the first launch attempt. Stop if macOS reports malware or a damaged app.

## Why I built it

I had an old Dell laptop lying around and wanted to see what local models I could run on it. I also wanted to leave the lid closed and do everything from my Mac. So I built HarborStats for myself.

Now I can ask Pi a question, watch what happens to GPU and memory usage as it answers, and check how much disk space the logs are taking up, all from the same app.

![Inference Lab showing GPU activity over time, memory use, and separate prompt and decode speeds](lab.png)

[Setup](#setup) · [Inference Lab](#inference-lab) · [Log storage](#log-storage) · [Server and model controls](#server-and-model-controls) · [Shortcuts](#shortcuts)

## Setup

1. [Download HarborStats.dmg](https://github.com/dhavalsingh/HarborStats/releases/latest/download/HarborStats.dmg), open it and drag **HarborStats** into **Applications**. Eject the disk image.
2. On your Mac, connect once in Terminal and verify the Linux server’s SSH host key. HarborStats needs IPv4, key-based SSH access and Python 3.8+ on the server. Check access with your own user, host and port.

   ```sh
   ssh -4 -oBatchMode=yes -p 22 viewer@studio.example python3 --version
   ```

3. Open HarborStats from Applications. Click **Add server**, enter the same details and click **Connect**. Leave **Address override** blank unless you need a specific IP for a known host.

The download contains no saved connections, keys or model settings. The server monitor and shell work without an inference setup. Add [remote launchers](#shortcuts) and [model helpers](#optional-model-helpers) in Settings (⌘,).

<details>
<summary>Build from source with Swift 6.2</summary>

```sh
git clone https://github.com/dhavalsingh/HarborStats.git
cd HarborStats
./build.sh
open .build/HarborStats.app
```

</details>

## Inference Lab

Open **Lab** (⌘6) alongside Pi. Select the model Pi is using, click **Before**, then ask Pi a question. When **Last timing** updates, click **After** to compare the two samples.

- **Live** charts GPU activity, VRAM and RAM. **Prompt** measures how quickly the model reads input. **Decode** measures how quickly it generates new tokens.
- **Memory** separates measured usage from estimates for weights and the key/value cache. A startup report can show historical buffer allocations. The last completed request’s token count gives an estimate of cache use. Live occupancy is unavailable.
- **Tensors** lets you pick a layer or search by name to see each tensor’s shape, quantization and estimated size.
- **What if** estimates how context length and GPU offload affect memory use. Move the sliders freely. The simulation runs on your Mac and leaves the server settings alone.

![Tensor browser showing an attention query tensor, its dimensions and its quantization](.github/screenshots/tensors.png)

<details>
<summary>See the memory breakdown and offload simulator</summary>

![Memory view separating measured usage, GGUF estimates and historical startup data](.github/screenshots/memory.png)

![What if simulator estimating the split between host and GPU memory](.github/screenshots/simulator.png)

</details>

### Lab data sources

The lab uses the [Model control helper](#optional-model-helpers) in read-only mode. It keeps up to 180 samples in memory and clears them when you switch models. Under **Sources**, you can add three optional inputs per model.

| Input | What it adds |
|---|---|
| GGUF file | A remote model path for the tensor browser and simulator. Sizes use [GGML block sizes](https://github.com/ggml-org/llama.cpp/blob/master/gguf-py/gguf/constants.py) and exclude padding. |
| User service | The systemd unit name without `.service`. For llama-server, this enables per-process AMD GPU memory readings and the last completed slot count when logged. |
| Startup report | A verbose llama.cpp log for that model, up to 512 KiB. The context length must match for historical allocations to appear. |

## Log storage

Press **⌘7** or click **Log storage** in the lab. See how much space API traces and Pi sessions use, when each last wrote a file, whether recording is paused and how much disk space remains.

![Log storage showing disk use by API traces and Pi sessions, free space and weekly trace totals](.github/screenshots/log-storage.png)

The [storage probe](storage.py) checks two folders on the Linux host. It only reads file metadata. File names, requests and conversations stay on the server.

| Folder | What HarborStats counts |
|---|---|
| `~/.local/share/pi-local/traces/` | JSON request files, trace volume today and over the last seven UTC days, and a `paused` marker |
| `~/.local/opt/pi-local/agent/sessions/` | JSONL session files and their sizes |

Disk usage includes folder overhead. Daily totals use file modification times. The window refreshes every 30 seconds while active, or immediately with **⌘R**. HarborStats doesn’t install a recorder.

## Server and model controls

**Stats** shows uptime, CPU, RAM, disk, GPU and the top 50 processes. Click **CPU** or **Memory** to sort. One fully occupied core counts as 100% for a process.

![Server stats with resource usage, uptime and a sortable process list](preview.png)

**Models** shows each model’s backend, state, context size, memory and throughput. With Model control configured, use **Manage** to start, stop, restart, enable or disable a model, or choose the default for future Pi launches.

![Models with example throughput and memory readings](models.png)

## After a restart

With Pi and Model control configured, click **Start workspace**. HarborStats starts the default model if stopped and opens Pi. Running services stay up. For persistent conversations, use a Pi launcher that attaches to an existing session or creates one with the configured default.

## Shortcuts

| Key | Tab | Setup |
|---|---|---|
| ⌘1 | Pi | Set its remote executable in Settings (⌘,). Pi opens by default when configured. |
| ⌘2 | Terminal | Leave the launcher blank for a shell. The arrow button opens Apple Terminal. |
| ⌘3 | Codex | Set its remote executable in Settings. |
| ⌘4 | Stats | Click CPU or Memory to sort. Per-process CPU counts 100% per core. |
| ⌘5 | Models | Configure one of the helpers below. |
| ⌘6 | Lab | Open the inference lab alongside Pi. Requires Model control. |
| ⌘7 | Log storage | Check disk usage for API traces and Pi sessions. |

Use paths like `~/bin/chat` without arguments. To keep sessions across reconnects, point each tab at a remote executable script that attaches to its own tmux session, e.g. `exec tmux new-session -A -s chat pi` inside a shell script.

**Power** asks for confirmation before sleep or shutdown. The server must support systemd and may ask for authorization. Closing the app disconnects SSH without powering off the server.

## Optional model helpers

The app calls executables you provide on the Linux host. Use **Model stats** for a single read-only model or **Model control** for multiple models and Inference Lab.

**Model stats** runs a remote executable with no arguments. It should print one JSON object. Use `null` for missing numbers. Speeds are tokens per second, time is Unix seconds and memory is in bytes.

```json
{"model":"Atlas 3B","backend":"CPU","state":"idle","context":8192,
 "rssBytes":1500000000,"vramBytes":null,"promptTps":48,"generationTps":12,
 "sampleEpoch":1767340800,"generatedTokens":98,"promptTokens":320}
```

**Model control** takes precedence. Its `list` command returns an array of those objects, each with the extra fields `"id":"atlas", "enabled":true, "installed":true, "default":false`. Accept `start`, `stop`, `restart`, `enable`, `disable` or `default` followed by a model ID. Return the updated array on success or exit nonzero on failure. Disabling also stops the model. Default applies to future Pi launches.

## Privacy

Settings stay in macOS preferences. The [monitor](probe.py) runs over SSH without a server install. It skips inactive GPUs and reads process names without command-line arguments. The GPU percentage belongs to the first device listed. The screenshots use synthetic data.

See [how Mac releases are built and signed](.github/RELEASING.md). Run `./tests/run.sh` with local Python 3. Embedded terminals use [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). Its license ships in the app.
