#!/usr/bin/env bash
# Offline tests of the evidence package and its gate: temporary git repos and keys, no simulator, no network.
set -euo pipefail
exec python3 -I "$(dirname "$0")/test_evidence.py"
