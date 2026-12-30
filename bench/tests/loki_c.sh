#!/bin/sh
# Tests loki-c:  bench/tests/loki_c.sh [runner [loki-c]]     (run.sh runs it too)
# Whatever loki-c builds must do what the runner does.
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
cli=$(abs "${1:-bin/loki}")
lokic=$(abs "${2:-bin/loki-c}")
echo "== bench/tests/loki_c"
if [ ! -f "$lokic" ] && [ ! -f "$lokic.exe" ]; then
    echo "skipped: no loki-c"
    exit 0
fi
stub=$cli
[ -f "$cli.exe" ] && stub=$cli.exe
here=$PWD
tmp=$(mktemp -d)
cd "$tmp" || exit 1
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
bundle() { "$lokic" "-stub:$stub" "$@" 2>&1 </dev/null; }

# --- bundles ---
mkdir -p lib "josé ü" "josé ü/lib"
printf 'int twice(int x) { return x * 2; }\n' >lib/m.loki
printf 'import "lib/m";\nimport "loki:sys";\nvoid main() { print(m.twice(21), sys.args()); }\n' >app.loki
bundle app.loki -o app.exe >/dev/null
mkdir else
mv app.loki lib else/          # it must not need its sources
check "bundle with an import and arguments" '42 ["-x", "two words"]| rc=0' "$(out ./app.exe -x "two words")"

printf 'int zero() { return 0; }\nint main() { print("hi"); return 7; }\n' >code.loki
bundle code.loki -o code.exe >/dev/null
check "bundle exit code" "hi| rc=7" "$(out ./code.exe)"

cp code.exe "josé ü/copied.exe"
check "bundle started from a non-ASCII folder" "hi| rc=7" "$(out "./josé ü/copied.exe")"
cp code.loki "josé ü/é.loki"
bundle "josé ü/é.loki" -o "josé ü/built.exe" >/dev/null
check "bundle built in a non-ASCII folder" "hi| rc=7" "$(out "./josé ü/built.exe")"

# A virus scanner can have a new program open like this (DeleteOnClose asks for delete
# access): Windows starts it, and it must still find its script.
if command -v powershell >/dev/null && [ "$OS" = Windows_NT ]; then
    cp code.exe held.exe
    check "a bundle something else holds open for deleting" "hi rc=7" "$(powershell -NoProfile -Command '
        $f = [IO.FileStream]::new((Join-Path $PWD "held.exe"), [IO.FileMode]::Open, [IO.FileAccess]::Read,
            [IO.FileShare]"ReadWrite, Delete", 4096, [IO.FileOptions]::DeleteOnClose)
        $o = $null | .\held.exe; "$o rc=$LASTEXITCODE"; $f.Close()' </dev/null 2>&1 | tr -d '\r')"
fi

printf 'int setup() { print("INIT"); return 1; }\nint g = setup();\nvoid main() { print(g); }\n' >init.loki
check "globals aren't initialised at build time" "" "$(bundle init.loki -o init.exe | grep INIT)"
check "globals are initialised at run time" "INIT|1| rc=0" "$(out ./init.exe)"

printf '// not a use of "sdl:input"\nvoid main() { print(1); }\n' >comment.loki
check "a comment doesn't make it a program with SDL3" "1" "$(bundle comment.loki -o comment.exe | grep -c 'built standalone binary')"
mkdir lib
printf 'import "sdl:input";\nint one() { return 1; }\n' >lib/gui.loki
printf 'import "lib/gui";\nvoid main() { print(gui.one()); }\n' >gui.loki
check "an imported module can make it a program with SDL3" "1" "$(bundle gui.loki -o gui.exe | grep -c 'uses SDL3')"
printf 'bool frame(float dt) { return false; }\n' >frame.loki
check "frame() makes it a program with SDL3" "1" "$(bundle frame.loki -o frame.exe | grep -c 'uses SDL3')"
printf 'void main() { oops(); }\n' >bad.loki
check "a compile error" "1" "$(bundle bad.loki -o bad.exe | grep -c 'bad.loki:1:.*oops')"

mkdir -p app2 tool
cp code.loki app2/app2.loki
(cd tool && cp ../code.loki start.loki && printf 'main = "start.loki"\n' >meta.toml)
bundle app2 >/dev/null
bundle tool >/dev/null
built() { if [ -f "$1.exe" ]; then echo "./$1.exe"; else echo "./$1/$1"; fi; } # POSIX: the name is taken, so inside
check "a folder" "hi| rc=7" "$(out "$(built app2)")"
check "a folder with a meta.toml" "hi| rc=7" "$(out "$(built tool)")"

cp code.loki noext
bundle noext -o noext >/dev/null
check "a bundle doesn't overwrite its script" "$(cat code.loki)" "$(cat noext)"
cp "$stub" mystub.exe
"$lokic" -stub:mystub.exe code.loki -o mystub.exe >/dev/null 2>&1
check "a bundle doesn't overwrite its stub" "same" "$(cmp -s "$stub" mystub.exe && echo same)"

mkdir -p "josé ü/lib"
printf 'int twice(int x) { return x * 2; }\n' >"josé ü/lib/m.loki"
printf 'import "lib/m";\nint main() { return m.twice(4); }\n' >"josé ü/n.loki"
check "the runner imports from a non-ASCII folder" " rc=8" "$(out "$cli" "josé ü/n.loki")"
bundle "josé ü/n.loki" -o "josé ü/n.exe" >/dev/null
check "a bundle with an import from a non-ASCII folder" " rc=8" "$(out "./josé ü/n.exe")"

printf 'int[] xs = [1];\nint at(int i) {\n    return xs[i];\n}\nvoid main() { print("start"); print(at(3)); }\n' >fails.loki
bundle fails.loki -o fails.exe >/dev/null
check "a runtime error with its traceback" "$(out "$cli" fails.loki | sed 's/|/ /g')" "$(out ./fails.exe | sed 's/@app\///g; s/|/ /g')"
printf 'import "loki:sys";\nvoid! main() { return error(.Invalid, "no arguments"); }\n' >error.loki
bundle error.loki -o error.exe >/dev/null
check "an error from main" "error: no arguments| rc=1" "$(out ./error.exe)"
printf 'import "std:strings";\nvoid main() { print(strings.repeat("ab", 2)); }\n' >std.loki
(cd "$here" && "$lokic" "-stub:$stub" "$tmp/std.loki" -o "$tmp/std.exe" >/dev/null)
check "the std collection" "abab| rc=0" "$(out ./std.exe)"

PATH=$here/bin:$PATH # SDL3's DLLs, for the program with a window
SDL_VIDEO_DRIVER=dummy SDL_AUDIO_DRIVER=dummy
export PATH SDL_VIDEO_DRIVER SDL_AUDIO_DRIVER
cat >game.loki <<'END'
int n = 0;
bool init() { set_tick_rate(1000); print("init"); return true; }
void tick() { n += 1; }
bool! frame(float dt) { sleep(2); return ticks() < 5; }
void shutdown() { print("shutdown", n == ticks()); }
END
bundle game.loki -o game.exe >/dev/null
check "a program with frame()" "init|shutdown true| rc=0" "$(out ./game.exe)"

"$lokic" -stub:std.exe code.loki -o rebundled.exe >/dev/null 2>&1
check "a bundle as the stub of a bundle" "hi| rc=7" "$(out ./rebundled.exe)"

cd "$here" || exit 1
rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
