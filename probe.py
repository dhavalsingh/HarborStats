"""One read-only Linux sample. Run with python3 - over SSH."""
import json
import os
from pathlib import Path
import shutil
import time


def snapshot():
    with open("/proc/stat") as stats:
        # Guest time is already included in user and nice.
        ticks = list(map(int, stats.readline().split()[1:9]))
    processes = {}
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        try:
            # comm may include spaces and closing parentheses. Never read cmdline.
            raw = (Path(entry.path) / "stat").read_text(errors="replace")
            head, _, rest = raw.rpartition(")")
            fields = rest.split()  # Starts at field 3, state.
            name = " ".join(head.partition("(")[2].split()) or "?"
            key = (int(entry.name), fields[19])  # PID and start time
            processes[key] = (name, int(fields[11]) + int(fields[12]), int(fields[21]))
        except (OSError, IndexError, ValueError):
            continue  # Exited or inaccessible.
    return sum(ticks), ticks[3] + ticks[4], processes


def read_number(path):
    try:
        return int(path.read_text())
    except (OSError, ValueError):
        return None


def graphics():
    labels = []
    utilization = None
    for card in sorted(Path("/sys/class/drm").glob("card[0-9]*")):
        if not card.name[4:].isdigit():
            continue
        device = card / "device"
        driver = (device / "driver").resolve().name
        label = {"i915": "Intel", "xe": "Intel", "amdgpu": "AMD",
                 "radeon": "AMD", "nouveau": "NVIDIA", "nvidia": "NVIDIA",
                 "driver": "GPU"}.get(driver, driver)
        # A telemetry read can wake a discrete GPU. Skip unknown states too.
        try:
            state = (device / "power/runtime_status").read_text().strip()
        except OSError:
            state = "unknown"
        if state != "active":
            labels.append(label + " asleep" if state == "suspended" else label)
            continue
        busy = read_number(device / "gpu_busy_percent")
        if busy is not None and 0 <= busy <= 100 and utilization is None:
            utilization = busy
            labels.insert(0, label)
            continue
        # Frequency is useful on older Intel GPUs, but isn't utilization.
        clock = read_number(card / "gt_act_freq_mhz") if driver == "i915" else None
        labels.append(f"{label} {clock} MHz" if clock is not None else label)
    return " · ".join(labels) or "GPU", utilization


def leaders(rows):
    # Keep both rankings available without transmitting the full process list.
    rows.sort(key=lambda row: (row["cpu"], row["ram"]), reverse=True)
    largest = sorted(rows, key=lambda row: row["ram"], reverse=True)[:50]
    pids = {row["pid"] for row in largest}
    return rows[:50] + [row for row in rows[50:] if row["pid"] in pids]


def sample():
    start = time.monotonic()
    total, idle, before = snapshot()
    time.sleep(0.7)
    end = time.monotonic()
    total2, idle2, after = snapshot()
    delta = max(1, total2 - total)
    cpu = 100 * (1 - (idle2 - idle) / delta)
    ticks = (end - start) * os.sysconf("SC_CLK_TCK")
    page_size = os.sysconf("SC_PAGE_SIZE")
    rows = []
    for key, (name, runtime, pages) in after.items():
        if pages <= 0:
            continue
        previous = before[key][1] if key in before else runtime
        rows.append(dict(pid=key[0], name=name, ram=pages * page_size,
                         cpu=round(100 * max(0, runtime - previous) / ticks, 1)))
    memory = {}
    with open("/proc/meminfo") as info:
        for line in info:
            key, value, *_ = line.split()
            memory[key] = int(value) * 1024
    disk = shutil.disk_usage("/")
    gpu_name, gpu = graphics()
    return dict(cpu=round(min(100, max(0, cpu)), 1),
                ramUsed=memory["MemTotal:"] - memory["MemAvailable:"],
                ramTotal=memory["MemTotal:"], diskUsed=disk.used, diskTotal=disk.total,
                uptime=float(Path("/proc/uptime").read_text().split()[0]),
                gpu=gpu, gpuName=gpu_name, processes=leaders(rows))


if __name__ == "__main__":
    print(json.dumps(sample()))
