#!/usr/bin/env bash
# FR-106: the home server pull script, with a fake SSH command.
set -euo pipefail
cd "$(dirname "$0")/../.."
# -B: a cache folder would make the checkout unclean, and package-release.sh then refuses to build.
python3 -B -m unittest scripts/feedback/test_pull.py
