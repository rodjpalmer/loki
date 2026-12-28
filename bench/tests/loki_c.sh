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

cp code.loki noext
bundle noext -o noext >/dev/null
check "a bundle doesn't overwrite its script" "$(cat code.loki)" "$(cat noext)"
cp "$stub" mystub.exe
"$lokic" -stub:mystub.exe code.loki -o mystub.exe >/dev/null 2>&1
check "a bundle doesn't overwrite its stub" "same" "$(cmp -s "$stub" mystub.exe && echo same)"

# --- -native ---
printf 'int main() { return 3; }\n' >noext
"$lokic" -native -target:elf64 noext >/dev/null 2>&1
check "-native doesn't overwrite its script" "int main() { return 3; }" "$(cat noext)"
"$lokic" -native -target:elf64 noext -o elf >/dev/null 2>&1
check "-target:elf64" "ELF" "$(head -c 4 elf | tail -c 3)"

case $(uname -m) in
x86_64|amd64)
    # native name script: the runner, -run and the executable must agree
    cp "$here/bench/tests/loki_c/native.loki" .
    "$lokic" -native native.loki -o native.exe >/dev/null
    check "native.loki in the runner" " rc=0" "$(out "$cli" -no-jit native.loki)"
    check "native.loki with -run" "0| rc=0" "$(out "$lokic" -native -run native.loki)"
    check "native.loki as an executable" " rc=0" "$(out ./native.exe)"

    mkdir -p "josé ü/lib"
    printf 'int twice(int x) { return x * 2; }\n' >"josé ü/lib/m.loki"
    printf 'import "lib/m";\nint main() { return m.twice(4); }\n' >"josé ü/n.loki"
    "$lokic" -native "josé ü/n.loki" -o "josé ü/n.exe" >/dev/null 2>&1
    check "the runner imports from a non-ASCII folder" " rc=8" "$(out "$cli" "josé ü/n.loki")"
    check "-native in a non-ASCII folder" " rc=8" "$(out "./josé ü/n.exe")"

    # error name source: the same message as the runner's first line, and exit code 1
    error() {
        printf "$2" >"$1.loki"
        "$lokic" -native "$1.loki" -o "$1.exe" >/dev/null
        want=$("$cli" -no-jit "$1.loki" 2>&1 | tr -d '\r' | head -1)
        case $want in *"runtime error"*) ;; *) want="a runtime error in the runner, not: $want" ;; esac
        check "$1 as an executable" "$want| rc=1" "$(out "./$1.exe")"
        check "$1 with -run" "$want| rc=1" "$(out "$lokic" -native -run "$1.loki")"
    }
    error div_zero 'int z() { return 0; }\nint half(int x) {\n    return x / z();\n}\nint main() { return half(4); }\n'
    error mod_zero 'int z() { return 0; }\nint main() { return 4 %% z(); }\n'
    error unsigned_zero 'u32 z() { return u32(0); }\nint main() { return int(u32(4) / z()); }\n'
    error div_const_zero 'int main() { int x = 4; int y = 0; return x / y; }\n'
    error assertion 'int main() {\n    int x = 3;\n    assert(x == 4);\n    return 0;\n}\n'
    error no_return 'int f(int x) { if (x > 5) { return 1; } }\nint main() { return f(1); }\n'
    error recursion 'int f(int n) { return 1 + f(n + 1); }\nint main() { return f(0); }\n'
    printf 'int g(int n) { return f(n); }\nint f(int n) { return 1 + g(n + 1); }\nint main() { return f(0); }\n' >mutual.loki
    "$lokic" -native mutual.loki -o mutual.exe >/dev/null
    check "mutual recursion" "1" "$(./mutual.exe 2>&1 | grep -c 'call stack overflow')"
    error in_init 'int z() { return 0; }\nint g = 1 / z();\nint main() { return g; }\n'

    # --- -native, programs that use more than numbers ---
    native() { "$lokic" -native "-stub:$stub" "$@" 2>&1 </dev/null; }
    PATH=$here/bin:$PATH # SDL3's DLLs, for the program with a window
    SDL_VIDEO_DRIVER=dummy SDL_AUDIO_DRIVER=dummy
    export PATH SDL_VIDEO_DRIVER SDL_AUDIO_DRIVER
    mkdir -p full/lib tests
    cp "$here/bench/tests/loki_tp/semantics.loki" .
    printf 'string twice(string s) { return s + s; } // only_in_the_source\n' >full/lib/m.loki
    printf 'import "lib/m";\nimport "loki:sys";\nint! main() { print(m.twice("a"), sys.args()); if (sys.args().len == 0) return error(.Invalid, "no arguments"); return 3; }\n' >full/args.loki
    cat >game.loki <<'END'
int n = 0;
bool init() { set_tick_rate(1000); print("init"); return true; }
void tick() { n += 1; }
bool! frame(float dt) { sleep(2); return ticks() < 5; }
void shutdown() { print("shutdown", n == ticks()); }
END
    cat >fails.loki <<'END'
int[] xs = [1];
test "passes" { assert(xs[0] == 1); }
test "stops" { print(xs[xs.len]); }
test "goes on after that" { assert(1 + 1 == 2); }
END
    cat >trace.loki <<'END'
class Node { int v; Node next; }
interface Shape { int area(); }
class Box { int[] w; int area() { return w[3]; } }
int last(Node n) {
    return n.next == null ? n.next.v : last(n.next);
}
int safe(fn() -> int f) { return f(); }
int depth(string s) { return depth(s + "x"); }
void main() {
    print("start");
    Node n = Node{1, Node{2, null}};
    Shape s = Box{[1, 2]};
    WHAT
}
END
    for what in null:'print(last(n));' iface:'print(safe(fn() -> int { return s.area(); }));' key:'string t = "héé"; print(t[0:2]);' deep:'print(depth("a"));'; do
        sed "s/WHAT/${what#*:}/" trace.loki >"trace_${what%%:*}.loki"
    done
    # Side by side, as each new program takes a while to start the first time
    both() { out "$cli" $1 "$2" >"$3.want" & native $1 "$2" -o "$3.exe" >"$3.log"; { out "./$3.exe"; grep -i error "$3.log"; } >"$3.got"; wait; }
    both "" semantics.loki semantics &
    { out "$lokic" -native -run semantics.loki >run.got; } &
    native full/args.loki -o full/args.exe >args.log &
    native game.loki -o game.exe >game.log &
    both -test fails.loki fails &
    for t in null iface key deep; do both "" "trace_$t.loki" "trace_$t" & done
    for f in "$here"/bench/tests/*.loki; do
        n=$(basename "$f" .loki)
        both -test "$f" "tests/$n" &
    done
    wait
    mv full/lib full/args.loki else/ 2>/dev/null
    check "semantics.loki" "$(cat semantics.want)" "$(cat semantics.got)"
    check "semantics.loki with -run" "$(cat semantics.want)" "$(cat run.got)"
    check "arguments and an exit code" 'aa ["-x", "two words"]| rc=3' "$(out ./full/args.exe -x "two words")"
    check "an error from main" 'aa []|error: no arguments| rc=1' "$(out ./full/args.exe)"
    check "no source in the program" 0 "$(grep -c only_in_the_source full/args.exe)"
    printf 'import "std:strings";\nvoid main() { print(strings.repeat("ab", -1), strings.repeat("ab", 2)); }\n' >std.loki
    native std.loki -o std.exe >/dev/null
    check "the std collection" "$(out "$cli" std.loki)" "$(out ./std.exe)"
    check "not where std is on this computer" 0 "$(grep -c "/std/strings.loki" std.exe)"
    check "a program with frame()" "init|shutdown true| rc=0" "$(out ./game.exe)"
    check "a failing test" "$(cat fails.want)" "$(cat fails.got)"
    for t in null iface key; do
        check "the traceback of trace_$t" "$(cat "trace_$t.want")" "$(cat "trace_$t.got")"
    done
    check "too much recursion" "start|call stack overflow" "$(tr '|' '\n' <trace_deep.got | head -2 | sed 's/.*error: \(call stack overflow\).*/\1/' | tr '\n' '|' | sed 's/|$//')"
    for f in "$here"/bench/tests/*.loki; do
        n=$(basename "$f" .loki)
        check "$n.loki as a native test program" "$(cat "tests/$n.want")" "$(cat "tests/$n.got")"
    done
    check "-emit-asm" 1 "$(native -emit-asm semantics.loki | grep -c '^main: ; offset')"
    case $(uname -s) in *NT*) other=elf64 ;; *) other=pe64 ;; esac
    check "another system needs its runner" 1 "$("$lokic" -native -target:$other semantics.loki -o other 2>&1 | grep -c "pass that system's runner")"
    bundle code.loki -o rebundled.exe >/dev/null
    "$lokic" -stub:semantics.exe code.loki -o rebundled.exe >/dev/null 2>&1
    check "a native program as the stub of a bundle" "hi| rc=7" "$(out ./rebundled.exe)"
    printf 'int x = 1;\n' >nomain.loki
    check "no main" 1 "$(native nomain.loki -o nomain.exe | grep -c 'neither main() nor frame')"
    ;;
*) echo "native programs not run: this isn't x86-64" ;;
esac

cd "$here" || exit 1
rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
