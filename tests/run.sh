#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc Monitor.swift Models.swift LabData.swift tests/Checks.swift -o .build/checks
PYTHONPATH=. python3 -B tests/fixture.py | .build/checks
PYTHONPATH=. python3 -B tests/gguf_test.py
python3 -B tests/lab_probe_test.py
PYTHONPATH=. python3 -B tests/storage_test.py
