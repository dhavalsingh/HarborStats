# HarborStats

Monitor a Linux server and use Pi, a shell and Codex in separate SSH tabs on your Mac.

![Stats with example processes and resource usage](preview.png)

## Setup

1. On a Mac running macOS 14 or later with Swift 6.2, build and open the app.

   ```sh
   git clone https://github.com/dhavalsingh/HarborStats.git
   cd HarborStats
   ./build.sh
   open .build/HarborStats.app
   ```

2. Connect to your IPv4 host in Terminal, verify its SSH host key, then check key access and Python 3.8+ with your own details.

   ```sh
   ssh -4 -oBatchMode=yes -p 22 viewer@studio.example python3 --version
   ```

3. Click **Add server**, enter the host, user and port, then **Connect**. Leave the address override blank unless you need a specific IP for a known host.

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

## Log storage

Open **Log storage** from the Lab or press **⌘7**. The window refreshes every 30 seconds while active. Press **⌘R** to refresh immediately.

The optional Linux storage probe checks `~/.local/share/pi-local/traces/` for JSON requests and `~/.local/opt/pi-local/agent/sessions/` for JSONL sessions. It reports allocated blocks for both folders, file sizes and counts, last writes, available space and the recorder’s `paused` marker. Daily and weekly trace totals use file modification dates in UTC. The probe reads metadata only. It neither installs a recorder nor transfers file names or conversation content.

## Inference Lab

![Inference Lab with a synthetic GPU history](lab.png)

Click **Lab** and select the model Pi uses. Capture **Before**, ask Pi a question, then capture **After** when the timing changes. **Compare** shows the differences. The lab samples while open, keeps up to 180 readings in memory and resets them when you switch models. It only uses the helper’s `list` command.

Under **Sources**, add any of these per model on your Mac.

- **GGUF file** reads tensor names, dimensions and encodings from the remote file directory. **Tensors** groups them by layer. Byte counts use [GGML block sizes](https://github.com/ggml-org/llama.cpp/blob/master/gguf-py/gguf/constants.py) and exclude padding.
- **User service** takes the systemd name without `.service`. For llama-server this enables per-process AMD memory readings and the last completed slot count when recorded in the journal.
- **Startup report** takes a verbose llama.cpp startup log for that service and model, up to 512 KiB. Buffer totals are historical and require a matching context length.

**Memory** separates counters, estimates and historical allocations. Live KV occupancy and neuron activations are unavailable. **What if** estimates weight and FP16 cache placement locally for supported attention layouts. Neither slider changes the server.

## Optional model helpers

![Models with synthetic throughput and memory readings](models.png)

**Model stats** runs a remote executable with no arguments. It should print one JSON object. Use `null` for missing numbers. Speeds are tokens per second, time is Unix seconds and memory is in bytes.

```json
{"model":"Atlas 3B","backend":"CPU","state":"idle","context":8192,
 "rssBytes":1500000000,"vramBytes":null,"promptTps":48,"generationTps":12,
 "sampleEpoch":1767340800,"generatedTokens":98,"promptTokens":320}
```

**Model control** takes precedence. Its `list` command returns an array of those objects, each with the extra fields `"id":"atlas", "enabled":true, "installed":true, "default":false`. Accept `start`, `stop`, `restart`, `enable`, `disable` or `default` followed by a model ID. Return the updated array on success or exit nonzero on failure. Disabling also stops the model. Default applies to future Pi launches.

## Privacy

Settings stay in macOS preferences. The [monitor](probe.py) runs over SSH without a server install. It skips inactive GPUs, reads process names without arguments and keeps no history. The GPU percentage belongs to the first device listed. The screenshots use synthetic data.

Run `./tests/run.sh` with local Python 3. Embedded terminals use [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). Its license ships in the app.
