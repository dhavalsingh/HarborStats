#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc Monitor.swift Models.swift tests/Checks.swift -o .build/checks
PYTHONPATH=. python3 -B tests/fixture.py | .build/checks
