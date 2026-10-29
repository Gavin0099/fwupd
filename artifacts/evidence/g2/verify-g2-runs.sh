#!/bin/sh
# Re-checks the host-only G2 run directories against the recorded manifest (read-only).
# Run from the repository root.
set -eu
MANIFEST="$(pwd)/artifacts/evidence/g2/g2-runs-20261022.sha256"
cd /home/gene/p34run
sha256sum -c "$MANIFEST"
