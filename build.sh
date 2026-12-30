#!/bin/sh
# Builds the runner and the transpiler, bin/loki and bin/loki-tp. Run from anywhere:  ./build.sh [extra odin flags]
# SDL3, SDL3_image and SDL3_ttf come from your package manager on Linux and macOS.
# For a server without them:  ./build.sh -define:LOKI_SDL=false
set -e
cd "$(dirname "$0")"
mkdir -p bin
odin build tools/loki -o:speed -out:bin/loki "$@"
odin build tools/loki-tp -o:speed -out:bin/loki-tp "$@"
echo "built bin/loki and bin/loki-tp"
echo "try:  bin/loki examples/loderunner/loderunner.loki"
