#!/bin/sh
# Tests assets in a zip file:  bench/tests/packed.sh [runner]     (run.sh runs it too)
# Every loader must do the same with a file in the zip as with one in the folder "assets",
# also in a locked VM. Needs Odin. SDL_VIDEO_DRIVER=windows (or x11, wayland) adds models and shaders.
cd "$(dirname "$0")/../.." || exit 1
case ${1:-bin/loki} in /*|?:*) cli=${1:-bin/loki} ;; *) cli=$PWD/${1:-bin/loki} ;; esac
echo "== bench/tests/packed"
if ! command -v odin >/dev/null; then
    echo "skipped: odin is not on the PATH"
    exit 0
fi
PATH=$PWD/bin:$PATH # SDL3's DLLs
SDL_VIDEO_DRIVER=${SDL_VIDEO_DRIVER:-dummy} SDL_AUDIO_DRIVER=dummy
export PATH SDL_VIDEO_DRIVER SDL_AUDIO_DRIVER
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
passed=0
failed=0
# check name expected-file actual-file
check() {
    if diff "$2" "$3" >"$tmp/diff" 2>&1; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        echo "FAILED $1"
        cat "$tmp/diff"
    fi
}
cp -r bench/tests/packed bench/tests/app "$tmp/"
out=$tmp/host.exe
command -v cygpath >/dev/null && out=$(cygpath -m "$out")
if ! odin build bench/tests/packed -o:minimal "-out:$out" >"$tmp/build" 2>&1; then
    cat "$tmp/build"
    exit 1
fi
cd "$tmp" || exit 1
run() { "$@" 2>&1 </dev/null | tr -d '\r'; } # output of a command

run "$cli" packed/loaders.loki >folder.txt
rm -rf packed/state
run ./host.exe packed state1 packed/loaders.loki >zip.txt
run ./host.exe packed state2 packed/loaders.loki locked >locked.txt
grep -q "pieces ok" folder.txt || { echo "FAILED loaders in a folder"; cat folder.txt; failed=$((failed + 1)); }
check "loaders in a zip" folder.txt zip.txt
check "loaders in a zip, locked" zip.txt locked.txt
run ./host.exe app state3 app/app.loki >app.txt
check "loki:app in a zip" app/expected.txt app.txt
run ./host.exe packed state4 packed/db.loki locked >db.txt
check "databases, locked" packed/db.txt db.txt
ls >left.txt
grep '^out' left.txt >outside.txt
check "SQL makes nothing outside" /dev/null outside.txt
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
