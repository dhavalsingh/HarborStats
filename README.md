# HarborStats

A native Mac app for checking a Linux server over SSH.

![HarborStats showing synthetic server metrics and processes](preview.png)

Check uptime, CPU, memory and root disk usage. Click **CPU** or **Memory** to see the top 50 processes by that measure. Process CPU uses 100% per core. The GPU panel shows utilization when the driver exposes it, or clock speed on supported Intel hardware. A dash means utilization is unavailable.

## Run it

You need macOS 14 or later, recent Xcode Command Line Tools, and a Linux host with Python 3.8 or later and key-based SSH access over IPv4.

```sh
git clone https://github.com/dhavalsingh/HarborStats.git
cd HarborStats
./build.sh
open .build/HarborStats.app
```

Connect in Terminal first and verify the server’s SSH host key. Check that `ssh -4 -oBatchMode=yes -p 22 viewer@studio.example python3 --version` works with your own port, username and host. Choose **Add server** and enter those details. Leave the address override blank unless you need to connect to a specific IP while verifying the original host key.

The app waits 10 seconds between samples while active and a minute in the background. **⌘R** refreshes immediately. **Terminal** opens a separate interactive SSH session in Apple Terminal.

## Privacy

HarborStats saves connection settings in macOS preferences and uses the system SSH client. Each refresh streams [a read-only script](probe.py) to Python over SSH. It reads process names and counters without collecting command-line arguments. No remote installation, analytics or metrics history. The screenshot uses synthetic data.

Run `./tests/run.sh` with local Python 3 to check the collector, Swift decoding and SSH options without connecting to a server.
