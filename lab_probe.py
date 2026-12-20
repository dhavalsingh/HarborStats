"""One aggregate-only lab sample, streamed on stdin. No model API calls."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def number(path):
    try:
        return int(path.read_text())
    except (OSError, ValueError):
        return None


def gpu_stats(out, proc, drm=Path('/sys/class/drm')):
    for card in sorted(drm.glob('card[0-9]*')):
        device = card / 'device'
        if not card.name[4:].isdigit() or (device / 'driver').resolve().name != 'amdgpu':
            continue
        # Even querying a counter can wake a powered-down adapter.
        try:
            state = (device / 'power/runtime_status').read_text().strip()
        except OSError:
            return
        out['gpuState'] = state if state in ('active', 'suspended', 'suspending', 'resuming') else 'unknown'
        if state != 'active':
            return
        out.update(gpu=number(device / 'gpu_busy_percent'),
                   vramUsed=number(device / 'mem_info_vram_used'),
                   vramTotal=number(device / 'mem_info_vram_total'))
        if proc:
            client_memory(out, proc / 'fdinfo', device.resolve().name)
        return


def client_memory(out, folder, pci):
    # Duplicated file descriptors can refer to the same DRM client.
    clients = {}
    for path in folder.glob('[0-9]*'):
        try:
            fields = dict(line.split(':', 1) for line in path.read_text().splitlines()
                          if line.startswith('drm-') and ':' in line)
        except OSError:
            continue
        client = fields.get('drm-client-id', '').strip()
        if (fields.get('drm-pdev', '').strip() != pci or not client.isdigit()
                or fields.get('drm-driver', '').strip() != 'amdgpu'):
            continue
        clients[client] = fields
    for key, field in [('vramBytes', 'drm-memory-vram'), ('gttBytes', 'drm-memory-gtt')]:
        matches = [re.fullmatch(r'\s*(\d+)\s+KiB', c.get(field, '')) for c in clients.values()]
        if matches and all(matches):
            out[key] = 1024 * sum(int(m[1]) for m in matches)


def find_server(unit, root=Path('/proc')):
    found = []
    for proc in root.glob('[0-9]*'):
        try:
            if ((proc / 'comm').read_text().strip() == 'llama-server'
                    and any(line.endswith('/' + unit + '.service')
                            for line in (proc / 'cgroup').read_text().splitlines())):
                found.append(proc)
        except OSError:
            continue
    return found[0] if len(found) == 1 else None


def last_slot(out, proc, unit):
    # A completion count is historical. Never substitute prompt + generated,
    # which ignores cache reuse, or call /slots, which can wake the model.
    if out['state'] not in ('active', 'idle'):
        return
    try:
        ticks = int((proc / 'stat').read_text().rsplit(')', 1)[1].split()[19])
        started = ticks / os.sysconf('SC_CLK_TCK')
        result = subprocess.run(
            ['journalctl', '--user', '-b', '-u', unit + '.service', '_PID=' + proc.name,
             '--no-pager', '-o', 'json', '--output-fields=MESSAGE,_PID', '-n', '1',
             '--grep=stop processing: n_tokens = [0-9]+'],
            capture_output=True, timeout=0.6, check=True)
        row = json.loads(result.stdout)
        if row['_PID'] != proc.name or int(row['__MONOTONIC_TIMESTAMP']) / 1e6 < started:
            return
        match = re.search(r'stop processing: n_tokens = (\d+)', row['MESSAGE'])
        if match:
            out.update(kvTokens=int(match[1]), kvEpoch=int(row['__REALTIME_TIMESTAMP']) / 1e6)
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError):
        pass


def history(out, path):
    # An explicitly selected, single startup report is a comparison only.
    if not path.is_file():
        return
    with path.open('rb') as log:
        raw = log.read(512 * 1024 + 1)
    if len(raw) > 512 * 1024:
        return
    text = raw.decode(errors='replace')
    if set(re.findall(r'\bn_ctx\s*=\s*(\d+)', text)) != {str(out.get('context'))}:
        return
    layers = re.findall(r'offloaded (\d+)/\d+ layers to GPU', text)
    if len(layers) != 1:
        return
    out['historicalOffloadedLayers'] = int(layers[0])
    totals = {}
    for backend, kind, size in re.findall(
            r'\b(\w+)\s+(model|KV|compute) buffer size\s*=\s*(\d+(?:\.\d+)?) MiB', text):
        label = {'model': 'Weights', 'KV': 'KV', 'compute': 'Compute'}[kind]
        keys = [label]
        if re.fullmatch(r'(Vulkan|CUDA|ROCm)\d+', backend) and kind != 'KV':
            keys.append('GPU' + label)
        for key in keys:
            totals[key] = totals.get(key, 0) + round(float(size) * 1048576)
    out.update({'historical' + k + 'Bytes': v for k, v in totals.items()})


def sample(mid, control, unit='', archive=''):
    if not re.fullmatch(r'[a-z0-9][a-z0-9.-]{0,39}', mid):
        raise ValueError
    data = subprocess.run([str(Path(control).expanduser()), 'list'], capture_output=True,
                          check=True, timeout=5)
    row, = [item for item in json.loads(data.stdout) if item.get('id') == mid]
    fields = ('backend state context rssBytes promptTps '
              'generationTps generatedTokens promptTokens sampleEpoch').split()
    out = {k: row[k] for k in fields if k in row}
    out['timestamp'] = time.time()
    mem = {k: int(v) * 1024 for k, v in re.findall(
        r'^(MemTotal|MemAvailable):\s+(\d+)', Path('/proc/meminfo').read_text(), re.M)}
    if len(mem) == 2:
        out.update(ramUsed=mem['MemTotal'] - mem['MemAvailable'], ramTotal=mem['MemTotal'])
    proc = find_server(unit) if re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.@-]*', unit) else None
    gpu_stats(out, proc)
    if proc:
        last_slot(out, proc, unit)
    if archive:
        try:
            history(out, Path(archive).expanduser())
        except (OSError, ValueError):
            pass
    return out


if __name__ == '__main__':
    try:
        print(json.dumps(sample(*sys.argv[1:]), allow_nan=False))
    except Exception:
        sys.exit('Could not read model telemetry.')
