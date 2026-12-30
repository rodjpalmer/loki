#!/bin/sh
# Tests loki-tp:  bench/tests/loki_tp.sh [runner [loki-tp]]     (run.sh runs it too)
# Whatever loki-tp builds must do what the runner does. Needs Odin.
# Builds run side by side, and mostly with -O1, which compiles much faster.
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
cli=$(abs "${1:-bin/loki}")
tp=$(abs "${2:-bin/loki-tp}")
echo "== bench/tests/loki_tp"
if [ ! -f "$tp" ] && [ ! -f "$tp.exe" ]; then
    echo "skipped: no loki-tp"
    exit 0
fi
if ! command -v odin >/dev/null; then
    echo "skipped: odin is not on the PATH"
    exit 0
fi
here=$PWD
PATH=$PWD/bin:$PATH # SDL3's DLLs, for the program with a window
SDL_VIDEO_DRIVER=dummy SDL_AUDIO_DRIVER=dummy
export PATH SDL_VIDEO_DRIVER SDL_AUDIO_DRIVER
tmp=$(mktemp -d)
passed=0
failed=0

# check name expected actual
check() {
    if [ "$2" = "$3" ]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAILED %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"
    fi
}
# Output and exit code of a command, on one line
out() { { "$@" 2>&1 </dev/null; echo " rc=$?"; } | tr -d '\r' | tr '\n' '|' | sed 's/|$//'; }
# build log-name options... : errors go to log-name.log
build() { log=$tmp/$1.log; shift; "$tp" "$@" >"$log" 2>&1 </dev/null; }

cat >"$tmp/args.loki" <<'END'
import "loki:sys";
int! main() {
    print(sys.args());
    if (sys.args().len == 0) return error(.Invalid, "no arguments");
    return 3;
}
END
cat >"$tmp/game.loki" <<'END'
int n = 0;
bool init() { set_tick_rate(1000); print("init"); return true; }
void tick() { n += 1; }
bool! frame(float dt) { sleep(2); return ticks() < 5; }
void shutdown() { print("shutdown", n == ticks()); }
END
cat >"$tmp/fails.loki" <<'END'
int[] xs = [1];
test "passes" { assert(xs[0] == 1); }
test "stops" { print(xs[xs.len]); }
test "goes on after that" { assert(1 + 1 == 2); }
END

mkdir "$tmp/tool"
printf 'void main() { print("from a folder"); }\n' >"$tmp/tool/start.loki"
printf 'main = "start.loki"\n' >"$tmp/tool/meta.toml"
# Never more than LOKI_JOBS builds at a time: each takes 1 to 2 GB of memory. These go one
# after the other, beside those of the tests below.
jobs=${LOKI_JOBS:-3}
[ "$jobs" -ge 2 ] || jobs=2
{
    build semantics1 -O1 -keep-odin "$tmp/semantics.odin" -o "$tmp/semantics1.exe" bench/tests/loki_tp/semantics.loki
    build semantics3 -o "$tmp/semantics3.exe" bench/tests/loki_tp/semantics.loki
    build receivers -O1 -o "$tmp/receivers.exe" bench/tests/loki_tp/receivers.loki
    build numbers -O1 -o "$tmp/numbers.exe" bench/tests/loki_tp/numbers.loki
    build folder -O1 -o "$tmp/folder.exe" "$tmp/tool"
    build app -O1 -o "$tmp/app_built.exe" bench/tests/app
    build args -O1 -keep-odin "$tmp/args.odin" -o "$tmp/args.exe" "$tmp/args.loki"
    build game -O1 -o "$tmp/game.exe" "$tmp/game.loki"
    build fails -O1 -test -o "$tmp/fails.exe" "$tmp/fails.loki"
    odin check tools/loki-tp/rt -no-entry-point >"$tmp/rt.log" 2>&1
} &
rt=$!
export tp tmp
printf '%s\n' bench/tests/*.loki | xargs -P $((jobs - 1)) -I{} sh -c '
    n=$(basename "$1" .loki)
    "$tp" -O1 -test -o "$tmp/$n.exe" "$1" >"$tmp/$n.log" 2>&1 </dev/null || true' _ {}
if wait $rt; then rt=ok; else rt=$(cat "$tmp/rt.log"); fi
wait
cp -r bench/tests/app "$tmp/" && mv "$tmp/app_built.exe" "$tmp/app/app.exe" # its folders are next to it
check "loki:app" "" "$(cd "$tmp" && ./app/app.exe 2>&1 </dev/null | tr -d '\r' | diff "$here/bench/tests/app/expected.txt" - )"
check "a folder with a meta.toml" "from a folder| rc=0" "$(out "$tmp/folder.exe")"
check "the runtime by itself" ok "$rt"

want=$(out "$cli" bench/tests/loki_tp/semantics.loki)
check "semantics.loki" "$want" "$(out "$tmp/semantics1.exe")"
check "semantics.loki, optimised" "$want" "$(out "$tmp/semantics3.exe")"
check "receivers.loki" "$(out "$cli" bench/tests/loki_tp/receivers.loki)" "$(out "$tmp/receivers.exe")"
check "numbers.loki in the runner" " rc=0" "$(out "$cli" -no-jit bench/tests/loki_tp/numbers.loki)"
check "numbers.loki with the JIT" " rc=0" "$(out "$cli" -jit bench/tests/loki_tp/numbers.loki)"
check "numbers.loki" " rc=0" "$(out "$tmp/numbers.exe")"
check "nothing about this computer in the program" "" "$(grep -F "$(basename "$(dirname "$here")")/$(basename "$here")" "$tmp/semantics.odin")"
check "arguments and an exit code" '["-x", "two words"]| rc=3' "$(out "$tmp/args.exe" -x "two words")"
check "an error from main" '[]|error: no arguments| rc=1' "$(out "$tmp/args.exe")"
check "only core: without module functions" "" "$(grep lokisrc: "$tmp/args.odin")"
check "a program with frame()" "init|shutdown true| rc=0" "$(out "$tmp/game.exe")"
want=$(out "$cli" -test "$tmp/fails.loki")
check "a failing test" "$want" "$(out "$tmp/fails.exe")"
for f in bench/tests/*.loki; do
    n=$(basename "$f" .loki)
    check "$f" "$(out "$cli" -test "$f")" "$(out "$tmp/$n.exe")$(grep -i error "$tmp/$n.log")"
done
printf 'int x = 1;\n' >"$tmp/nomain.loki"
check "no main" 1 "$("$tp" "$tmp/nomain.loki" 2>&1 | grep -c 'neither main() nor frame')"
check "no Loki source" 1 "$("$tp" -loki:"$tmp/none" -o "$tmp/x.exe" bench/tests/loki_tp/semantics.loki 2>&1 | grep -c "no Loki source in")"

rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
