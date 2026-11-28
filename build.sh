#!/bin/sh
# =============================================================
# Build everything: router binaries (Docker) + .ipk packages.
#   ./build.sh            -> output/*.ipk + output/SHA256SUMS
# Needs Docker with BuildKit. Version pins: see Dockerfile.
# =============================================================
set -eu
cd "$(dirname "$0")"

echo "[1/2] Building amneziawg-go and awg (first run: ~5-10 min)..."
mkdir -p output
DOCKER_BUILDKIT=1 docker build --output type=local,dest=output .

echo "[2/2] Packaging..."
./build-ipk.sh
