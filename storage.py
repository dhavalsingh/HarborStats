"""Summarize private Linux log trees using stat only."""
import json
import os
from pathlib import Path
import stat
import time


def summarize(root, suffix, today):
    try:
        info = root.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISDIR(info.st_mode):
        raise ValueError("Expected a directory")
    count = length = allocated = 0
    latest = None
    days = [0] * 7
    pending = [root]
    seen = set()
    while pending:
        directory = pending.pop()
        info = directory.lstat()
        if not stat.S_ISDIR(info.st_mode):
            continue
        allocated += info.st_blocks * 512
        with os.scandir(directory) as entries:
            for item in entries:
                try:
                    info = item.stat(follow_symlinks=False)
                except FileNotFoundError:
                    continue
                if stat.S_ISDIR(info.st_mode):
                    pending.append(Path(item.path))
                elif stat.S_ISREG(info.st_mode):
                    key = (info.st_dev, info.st_ino)
                    if info.st_nlink > 1:
                        if key in seen:
                            continue
                        seen.add(key)
                    allocated += info.st_blocks * 512
                    if not item.name.endswith(suffix) or item.name.startswith('.'):
                        continue
                    count += 1
                    length += info.st_size
                    latest = max(latest or 0, info.st_mtime)
                    age = today - int(info.st_mtime // 86400)
                    if 0 <= age < len(days):
                        days[-1-age] += info.st_size
    return dict(count=count, bytes=length, allocated=allocated, latest=latest, days=days)


def snapshot(home):
    traces = home / '.local/share/pi-local/traces'
    sessions = home / '.local/opt/pi-local/agent/sessions'
    now = time.time()
    today = int(now // 86400)
    api = summarize(traces, '.json', today)
    pi = summarize(sessions, '.jsonl', today)
    volume = os.statvfs(traces if api else sessions if pi else home)
    return dict(api=api, pi=pi, paused=(traces / 'paused').exists() if api else None,
                available=volume.f_bavail * volume.f_frsize, timestamp=now)


if __name__ == '__main__':
    print(json.dumps(snapshot(Path.home()), allow_nan=False))
