import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import os
import storage

with TemporaryDirectory() as tmp:
    home = Path(tmp)
    assert storage.snapshot(home)['api'] is None
    traces = home / '.local/share/pi-local/traces'
    sessions = home / '.local/opt/pi-local/agent/sessions'
    traces.mkdir(parents=True)
    sessions.mkdir(parents=True)
    assert storage.snapshot(home)['pi']['count'] == 0
    assert storage.snapshot(home)['api']['latest'] is None
    (traces / 'paused').touch()
    (traces / 'day').mkdir()
    (traces / 'day/private.json').write_bytes(b'abc')
    (traces / 'week.json').write_bytes(b'12345')
    now = 1000000000
    os.utime(traces / 'week.json', (now - 604800,) * 2)
    os.utime(traces / 'day/private.json', (now,) * 2)
    (sessions / 'private.jsonl').write_bytes(b'data')
    (traces / 'link.json').symlink_to(sessions / 'private.jsonl')
    (traces / 'loop').symlink_to(home)
    with patch('storage.time.time', return_value=now), patch('builtins.open', side_effect=AssertionError):
        result = storage.snapshot(home)
    assert result['paused'] and result['pi']['bytes'] == 4
    assert result['api']['count'] == 2 and result['api']['bytes'] == 8
    assert result['api']['days'] == [0] * 6 + [3]
    assert result['api']['allocated'] == sum(p.stat().st_blocks * 512 for p in
        [traces, traces / 'day', traces / 'day/private.json', traces / 'week.json'])
    assert 'private' not in json.dumps(result)
print('Log storage checks passed')
