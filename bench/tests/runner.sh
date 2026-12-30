#!/bin/sh
# Tests the runner:  bench/tests/runner.sh [runner]     (run.sh runs it too)
# SDL3 must only be there for scripts that use it, and everything else must
# work without its libraries.
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
here=$PWD
loki=$(abs "${1:-bin/loki}")
[ -f "$loki.exe" ] && loki=$loki.exe
echo "== bench/tests/runner"
bin=$(dirname "$loki")
export SDL_VIDEO_DRIVER=dummy SDL_AUDIO_DRIVER=dummy
tmp=$(mktemp -d)
mkdir "$tmp/alone"
cp "$loki" "$tmp/alone/loki.exe" # without the DLLs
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

printf 'void main() { print("hi", sizeof(int)); }\n' >plain.loki
check "a program without SDL3's libraries" "hi 8| rc=0" "$(out alone/loki.exe plain.loki)"
printf 'void main() { float t = time(); sleep(20); print(time() - t >= 0.015); }\n' >sleep.loki
check "time and sleep without them" "true| rc=0" "$(out alone/loki.exe sleep.loki)"
printf 'void main() { print(sdl_available()); }\n' >asks.loki
check "asking for SDL3 doesn't load it" "false| rc=0" "$(out alone/loki.exe asks.loki)"
printf 'import "sdl:input";\nvoid main() { print(sdl_available()); }\n' >has.loki
check "a program that has SDL3" "true| rc=0" "$(out "$loki" has.loki)"
printf 'void clear() { print("mine"); }\nenum EventType { A }\nvoid main() { clear(); print(EventType.A); }\n' >names.loki
check "a program may use SDL3's names" "mine|A| rc=0" "$(out "$loki" names.loki)"
printf 'import "sdl:input";\nint opened = opens();\nint opens() { print("init"); return 1; }\nvoid main() { print(opened); }\n' >sdl.loki
check "importing sdl: loads it" "init|1| rc=0" "$(out "$loki" sdl.loki)"
check "-check runs no code" "ok: sdl.loki| rc=0" "$(out "$loki" -check sdl.loki)"
printf 'int n = 0;\nvoid tick() { n += 1; }\nbool frame(float dt) { if (n < 3) { return true; } print("ticks", ticks() >= 3); return false; }\n' >game.loki
check "frame() makes it a game" "ticks true| rc=0" "$(out "$loki" -tick:500 -fps:200 game.loki)"
case $(uname -s) in
MINGW*|MSYS*|CYGWIN*)
    want="this script uses SDL3, but can't load SDL3.dll, SDL3_image.dll, SDL3_ttf.dll: put them next to the program| rc=1"
    check "its libraries are missing" "$want" "$(PATH=/usr/bin out alone/loki.exe sdl.loki)"
    check "-check doesn't need them" "ok: sdl.loki| rc=0" "$(PATH=/usr/bin out alone/loki.exe -check sdl.loki)" ;;
esac

# A folder stands for a script
mkdir -p "critter/lib" "ü b" named wrong away
printf 'int n() { return 3; }\n' >critter/lib/m.loki
printf 'import "lib/m";\nimport "loki:sys";\nvoid main() { print(m.n(), sys.args()); }\n' >critter/critter.loki
check "a folder runs the script named after it" '3 ["-x"]| rc=0' "$(out "$loki" critter -x)"
check "also with a slash" '3 []| rc=0' "$(out "$loki" critter/)"
check "also from inside" '3 []| rc=0' "$(cd critter && out "$loki" .)"
check "-check names the script" "ok: critter/lib/m.loki, critter/critter.loki| rc=0" "$(out "$loki" -check critter)"
check "a folder as the root of a bastion" '3 []| rc=0' "$(out "$loki" -bastion:root=critter .)"
printf 'void main() { print("other"); }\n' >"ü b/some.loki"
printf '# what to run\nname = "B"\nmain = "some.loki"\n' >"ü b/meta.toml"
check "meta.toml names the script" 'other| rc=0' "$(out "$loki" "ü b")"
cp critter/critter.loki critter/lib -r named; printf 'name = "N"\n' >named/meta.toml; mv named/critter.loki named/named.loki
check "a meta.toml without main" '3 []| rc=0' "$(out "$loki" named)"
check "a folder without either" "loki: the folder 'away' has neither away.loki nor a meta.toml with main = \"script.loki\"| rc=1" "$(out "$loki" away)"
printf 'name = "x"\nmain = some.loki\n' >wrong/meta.toml
check "a mistake in meta.toml" "loki: wrong/meta.toml: expected a value: text goes in quotes (line 2)| rc=1" "$(out "$loki" wrong)"
printf 'main = "../critter/critter.loki"\n' >wrong/meta.toml
check "main stays in its folder" "loki: wrong/meta.toml: main should be a script in this folder| rc=1" "$(out "$loki" wrong)"
printf 'main = "gone.loki"\n' >wrong/meta.toml
check "main has to be there" "loki: wrong/meta.toml: main is 'gone.loki', but there is no such file| rc=1" "$(out "$loki" wrong)"

# Assets, state and system
cp -r "$here/bench/tests/app" .
"$loki" app 2>&1 </dev/null | tr -d '\r' >app.txt
check "loki:app" "" "$(tr -d '\r' <"$here/bench/tests/app/expected.txt" | diff - app.txt)"
check "state stays" "new| rc=0" "$(printf 'new' >app/state/maps/a.txt; printf 'import "loki:app";\nvoid! main() { print(try app.state.read_text("maps/a.txt")); }\n' >app/again.loki; out "$loki" app/again.loki)"
mkdir plain
printf 'import "loki:app";\nvoid! main() { print(app.state.exists("x")); print(try app.assets.list()); }\n' >plain/none.loki
check "a program without either" "false|[]| rc=0" "$(out "$loki" plain/none.loki)"
check "looking doesn't make a state folder" "none.loki" "$(ls plain)"
printf 'import "loki:app";\nvoid main() { app.assets.read("Hello.txt") catch (e) { print(e.message); }; app.state.write_text("x", "") catch (e) { print(e.message); }; }\n' >app/rules.loki
check "with rules only they count" "assets:/Hello.txt: this script has no folder for that|state:/x: this script has no folder for that| rc=0" "$(out "$loki" -bastion:strict app/rules.loki)"
printf 'import "loki:vm";\nvoid! main() { vm.VM g = try vm.create(); try g.load("import \\"loki:app\\"; string f() { app.assets.read(\\"Hello.txt\\") catch (e) { return e.message; }; return \\"read\\"; }"); print(try g.call("f", [])); }\n' >app/guest.loki
check "a VM of a script has no assets" "assets:/Hello.txt: this script has no folder for that| rc=0" "$(out "$loki" app/guest.loki)"
printf 'P3\n1 1\n255\n255 0 0\n' >app/assets/red.pnm
printf 'import "loki:app";\nvoid! main() { try window_open("a", 64, 64); Texture t = try load_texture(app.assets.path("red.pnm")); print(t.w); load_texture(app.assets.path("Red.pnm")) catch (e) { print(e.kind); }; }\n' >app/image.loki
printf 'import "loki:app";\nimport "loki:fs";\nvoid! main() { fs.File f = try (try app.state.open()).create("a.txt", "w"); f.close(); print(try app.state.list()); }\n' >plain/first.loki
check "opening the state makes it" '["a.txt"]| rc=0' "$(out "$loki" plain/first.loki)"
mkdir outside; printf 'secret' >outside/s.txt
case $(uname -s) in
MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 cmd /c 'mklink /J app\assets\link outside' >/dev/null 2>&1 ;;
*) ln -s ../../outside app/assets/link ;;
esac
printf 'import "loki:app";\nvoid! main() { print(try app.assets.read_text("link/s.txt")); }\n' >app/link.loki
check "a link doesn't lead out" "error: assets:/link/s.txt: this isn't a name inside that folder, or it is a link| rc=1" "$(out "$loki" app/link.loki)"
check "a loader takes a path of the assets" "1|NotFound| rc=0" "$(out "$loki" app/image.loki)"

# The message is about what the script was written for
printf 'void clear() { }\nvoid main() {\n    oops();\n}\n' >bad1.loki
check "a mistake in a program" "1" "$(out "$loki" bad1.loki | grep -c "bad1.loki:3:.*'oops'")"
printf 'void main() {\n    draw_text("a", 1, 2);\n    oops();\n}\n' >bad2.loki
check "a mistake in a program with SDL3" "1" "$(out "$loki" bad2.loki | grep -c "bad2.loki:3:.*'oops'")"
printf 'void clear() { }\nvoid main() {\n    draw_text("a", 1, 2);\n}\n' >bad3.loki
check "a name that SDL3 has" "1" "$(out "$loki" bad3.loki | grep -c "bad3.loki:1: 'clear' is already declared by the 'sdl3' library")"
printf 'import "sdl:input";\nvoid main() { }\nfloat round(float x) { return x; }\n' >bad5.loki
check "a mistake after an import of sdl:" "1" "$(out "$loki" bad5.loki | grep -c "bad5.loki:3: 'round' is already declared")"
printf 'void main() {\n    sleep(1);\n    oops();\n}\n' >bad4.loki
check "a mistake in a program that sleeps" "1" "$(out "$loki" bad4.loki | grep -c "bad4.loki:3:.*'oops'")"

# In a comprehension a name that could be the field or something outside is an error
bare() {
    printf 'struct L { int steps, k; }\nint far = 5;\nint twice(int x) { return x * 2; }\nint k(int x) { return x; }\n%s\n' "$1" >bare.loki
    out "$loki" bare.loki | sed 's/|bare.*//; s/ rc=.*//; s/|$//'
}
check "a field or a parameter" "bare.loki:5: 'steps' is a field of 'L' and also a variable: write l.steps for the field, or give the variable another name" \
    "$(bare 'L[] f(L[] ls, int steps) { return [l with { steps = steps } for l in ls]; } void main() { }')"
check "a field or a variable in the condition" "1" "$(bare 'void main() { int steps = 1; L[] ls = []; print([l for l in ls if l.steps == steps]); }' | grep -c "write l.steps")"
check "a field or a variable around the lambda" "1" "$(bare 'void main() { int steps = 1; L[] ls = []; int() f = () => [steps for l in ls].len; print(f()); }' | grep -c "write l.steps")"
check "a field of both" "bare.loki:5: 'steps' is a field of 'L' and of 'C': write l.steps or this.steps" \
    "$(bare 'class C { int steps; int[] f(L[] ls) { return [l.k + steps for l in ls]; } } void main() { }')"
check "a field or a function" "1" "$(bare 'void main() { L[] ls = []; print([k(l.steps) for l in ls]); }' | grep -c "also a function: write l.k")"
check "names that can only be one thing" "[8, 12]|[2, 4]|[1]|[L{.steps = 7, .k = 2}, L{.steps = 7, .k = 4}]" \
    "$(bare 'class C { int steps; int[] f(L[] ls) { return [l.steps for l in ls if l.k == this.steps]; } }
void main() { L[] ls = [L{1, 2}, L{3, 4}]; int more = 1; print([twice(l.steps) + far + more for l in ls if far > 0]); print([k for l in ls]); print(C{2}.f(ls)); print([l with { steps = far + 2 } for l in ls]); }')"

printf 'void! read() { return error(.NotFound, "no file"); }\nvoid! main() { read() catch (e) { return error("loading", e); }; }\n' >cause.loki
check "an error and its cause" "error: loading|  caused by: no file| rc=1" "$(out "$loki" cause.loki)"

printf 'int f(int a, int b = 2) { int[] x = [1]; return x[a + b]; }\n\n\nvoid main() {\n    f(5);\n}\n' >default.loki
check "the line of a call with a default value" "1" "$(out "$loki" default.loki | grep -c "called from default.loki:5 in main")"

# The prompt keeps its state while SDL3 comes and goes
repl() { "$loki" 2>&1 | tr -d '\r' | tr '\n' '|' | sed 's/|$//'; }
check "the prompt" "42|true|42" "$(printf 'int a = 42;\na\nimport "sdl:input";\nticks() == 0\na\n' | repl)"
check "signature and alias in the prompt" "[1, 2, 3]|5" "$(printf 'signature bool Less(int a, int b);\nalias Ints = int[];\nInts xs = [3, 1, 2];\nLess up = (a, b) => a < b;\nsort(xs, up);\nxs\nint alias = 4;\nalias = 5;\nalias\n' | repl)"

cd / && rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
