#!/usr/bin/env bash
# FR-106: the home server pull script, with a fake SSH command.
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -m unittest scripts/feedback/test_pull.py
