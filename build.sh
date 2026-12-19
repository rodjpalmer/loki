#!/bin/sh
# Builds the loki runner as bin/loki. Run from anywhere:  ./build.sh [extra odin flags]
# SDL3, SDL3_image and SDL3_ttf come from your package manager on Linux and macOS.
set -e
cd "$(dirname "$0")"
mkdir -p bin
odin build tools/loki -o:speed -out:bin/loki "$@"
odin build tools/loki-cli -o:speed -out:bin/loki-cli "$@"
echo "built bin/loki and bin/loki-cli"
echo "try:  bin/loki examples/loderunner/loderunner.loki"
