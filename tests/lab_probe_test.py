"""Synthetic lab counters. No network, journal, or live hardware required."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import lab_probe as probe


class LabTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)

    def test_suspended_card(self):
        device = self.root / 'card1/device'
        (device / 'power').mkdir(parents=True)
        (device / 'driver').symlink_to('amdgpu')
        (device / 'power/runtime_status').write_text('suspended')
        out = {}
        with patch.object(probe, 'number') as counter, patch.object(probe, 'client_memory') as clients:
            probe.gpu_stats(out, self.root, self.root)
            counter.assert_not_called()
            clients.assert_not_called()
        self.assertEqual(out, {'gpuState': 'suspended'})

    def test_drm_duplicates(self):
        for fd, client, pci in [(1, 1, 'aa'), (2, 1, 'aa'), (3, 2, 'aa'), (4, 3, 'bb')]:
            (self.root / str(fd)).write_text(
                f'drm-driver: amdgpu\ndrm-pdev: {pci}\ndrm-client-id: {client}\n'
                'drm-memory-vram: 32 KiB\ndrm-memory-gtt: 8 KiB\n')
        out = {}
        probe.client_memory(out, self.root, 'aa')
        self.assertEqual(out, dict(vramBytes=65536, gttBytes=16384))

    def test_history(self):
        report = self.root / 'summary'
        report.write_text('n_ctx = 4096\noffloaded 4/8 layers to GPU\n'
                          'Vulkan0 model buffer size = 100 MiB\n'
                          'CPU_Mapped model buffer size = 90 MiB\n'
                          'Vulkan0 KV buffer size = 50 MiB\n'
                          'CPU compute buffer size = 1.25 MiB\n')
        wrong = dict(context=2048)
        probe.history(wrong, report)
        self.assertEqual(wrong, dict(context=2048))
        out = dict(context=4096)
        probe.history(out, report)
        self.assertEqual(out, dict(context=4096, historicalOffloadedLayers=4,
                                   historicalWeightsBytes=190 << 20, historicalGPUWeightsBytes=100 << 20,
                                   historicalKVBytes=50 << 20, historicalComputeBytes=1310720))

    def test_slot_provenance(self):
        proc = self.root / '100'
        proc.mkdir()
        (proc / 'stat').write_text('100 (demo) S ' + '0 ' * 18 + str(2 * probe.os.sysconf('SC_CLK_TCK')))
        with patch.object(probe.subprocess, 'run') as run:
            out = dict(state='asleep')
            probe.last_slot(out, proc, 'demo')
            run.assert_not_called()
            out['state'] = 'idle'
            for when, pid in [(1000000, '100'), (4000000, '99'), (4000000, '100')]:
                row = dict(_PID=pid, MESSAGE='stop processing: n_tokens = 15',
                           __MONOTONIC_TIMESTAMP=when, __REALTIME_TIMESTAMP=5000000)
                run.return_value = Mock(stdout=json.dumps(row))
                probe.last_slot(out, proc, 'demo')
                self.assertEqual('kvTokens' in out, when == 4000000 and pid == '100')
            self.assertEqual(out, dict(state='idle', kvTokens=15, kvEpoch=5))


if __name__ == '__main__':
    unittest.main()
