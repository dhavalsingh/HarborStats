"""Feed the real collector synthetic Linux counters, then send JSON to Swift."""
import io
import json
from types import SimpleNamespace
from unittest.mock import Mock

import probe

stats = iter(["cpu 10 0 0 90 0 0 0 0 5 0", "cpu 35 0 0 165 0 0 0 0 18 0"])
runtime = iter([5, 45])


def fake_open(path):
    if path == "/proc/stat":
        return io.StringIO(next(stats))
    assert path == "/proc/meminfo"
    return io.StringIO("MemTotal: 8000 kB\nMemAvailable: 3000 kB\n")


def fake_read(path, **kwargs):
    if str(path) == "/proc/uptime":
        return "800 1600"
    assert str(path) == "/proc/45/stat"
    fields = ["S"] + ["0"] * 21
    fields[11] = str(next(runtime))
    fields[21] = "8"
    return "45 (test ) worker) " + " ".join(fields)


probe.open = fake_open
probe.Path.read_text = fake_read
probe.Path.glob = lambda *_: []
probe.os = Mock()
probe.os.scandir.return_value = [SimpleNamespace(name="45", path="/proc/45")]
probe.os.sysconf.side_effect = {"SC_CLK_TCK": 100, "SC_PAGE_SIZE": 4096}.__getitem__
probe.time = Mock()
probe.time.monotonic.side_effect = [0, 1]
probe.shutil = Mock()
probe.shutil.disk_usage.return_value = SimpleNamespace(total=100000, used=20000)

sample = probe.sample()
assert set(sample["processes"][0]) == {"pid", "name", "cpu", "ram"}
print(json.dumps(sample))

rows = [dict(pid=i, cpu=100-i, ram=i) for i in range(100)]
leaders = probe.leaders(rows)
assert [r["pid"] for r in leaders[:50]] == list(range(50))
assert max(r["ram"] for r in leaders) == 99

cards = [probe.Path("/sys/class/drm/card0"), probe.Path("/sys/class/drm/card1")]
probe.Path.glob = lambda *_: cards
probe.Path.resolve = lambda path: probe.Path("i915" if cards[0] in path.parents else "amdgpu")


def gpu_read(path):
    if path == cards[1] / "device/power/runtime_status":
        if state is None:
            raise PermissionError
        return state
    assert cards[0] in path.parents, "Polled an inactive GPU"
    if path.name == "runtime_status":
        return "active"
    if path.name == "gt_act_freq_mhz":
        return "300"
    raise FileNotFoundError


probe.Path.read_text = gpu_read
for state in ("suspended", "suspending", None):
    label, busy = probe.graphics()
    assert busy is None and label.startswith("Intel 300 MHz · AMD")
    assert label.endswith("asleep") == (state == "suspended")
