#!/bin/sh
# Tests bundles:  bench/tests/fenrir.sh [runner]     (run.sh runs it too)
# A bundle must do what its folder does, with its assets still packed, and may touch
# nothing but its state. SDL_VIDEO_DRIVER=windows (or x11, wayland) adds models and shaders.
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
here=$PWD
loki=$(abs "${1:-bin/loki}")
[ -f "$loki.exe" ] && loki=$loki.exe
echo "== bench/tests/fenrir"
PATH=$(dirname "$loki"):$PWD/bin:$PATH # SDL3's DLLs
SDL_VIDEO_DRIVER=${SDL_VIDEO_DRIVER:-dummy} SDL_AUDIO_DRIVER=dummy
export PATH SDL_VIDEO_DRIVER SDL_AUDIO_DRIVER
tmp=$(mktemp -d)
trap 'cd /; rm -rf "$tmp"' EXIT
mkdir "$tmp/alone"
cp "$loki" "$tmp/alone/loki.exe" # without std and the DLLs
cp -r bench/tests/packed bench/tests/app "$tmp/"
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
plain() { "$@" 2>&1 </dev/null | tr -d '\r'; }
# Not into the folder of the user
go() { out "$loki" -state:st "$@"; }
bundle() { "$loki" -bundle "$@" 2>&1 </dev/null | tr -d '\r'; }

# --- making them ---
mkdir -p lib
printf 'int twice(int x) { return x * 2; }\n' >lib/m.loki
printf 'import "lib/m";\nimport "loki:sys";\nvoid main() { print(m.twice(21), sys.args()); }\n' >args.loki
check "what it says" "args.fenrir: 2 scripts, 0 assets, 1 KB" "$(bundle args.loki | head -1)"
mkdir else
mv args.loki lib else/          # it must not need its sources
check "an import and arguments" '42 ["-x", "two words"]| rc=0' "$(go args.fenrir -x "two words")"

printf 'int main() { print("hi"); return 7; }\n' >code.loki
bundle code.loki >/dev/null
check "exit code" "hi| rc=7" "$(go code.fenrir)"
mkdir -p "josé ü/lib"
printf 'int four() { return 4; }\n' >"josé ü/lib/m.loki"
printf 'import "lib/m";\nint main() { return m.four() * 2; }\n' >"josé ü/é.loki"
bundle "josé ü/é.loki" "-o:x" >no.txt
check "the name must say what it is" "loki: the name of a bundle ends in .fenrir" "$(cat no.txt)"
bundle "-o:josé ü/é.fenrir" "josé ü/é.loki" >/dev/null
check "one program" "loki: -bundle takes one script or folder, and not also bad" "$(bundle code.loki bad)"
check "names that aren't ASCII" " rc=8" "$(go "josé ü/é.fenrir")"

printf 'int setup() { print("INIT"); return 1; }\nint g = setup();\nvoid main() { print(g); }\n' >init.loki
check "globals aren't initialised when it is made" "" "$(bundle init.loki | grep INIT)"
check "but when it runs" "INIT|1| rc=0" "$(go init.fenrir)"
printf 'void main() { oops(); }\n' >bad.loki
check "a compile error" "bad.loki:1: unknown function 'oops'" "$(bundle bad.loki)"
check "leaves no file" "" "$(ls | grep 'bad.fenrir')"

mkdir -p tool one/two
cp code.loki tool/start.loki
printf 'main = "start.loki"\nid = "me.tool"\n' >tool/meta.toml
check "a folder with a meta.toml" "tool.fenrir: 1 script, 0 assets, 1 KB" "$(bundle tool)"
check "runs" "hi| rc=7" "$(go tool.fenrir)"
printf 'id = "../me"\n' >one/meta.toml
cp code.loki one/one.loki
check "an id that isn't a name" "loki: one/meta.toml: id should be a name like \"rod.critter\": letters, digits, '.', '-' and '_'" "$(bundle one)"
printf 'int seven() { return 7; }\n' >one/up.loki
printf 'import "../up";\nint main() { return up.seven(); }\n' >one/two/two.loki
bundle one/two >/dev/null
mv one gone
check "an import from the folder above" " rc=7" "$(go two.fenrir)"
bundle -o:again.fenrir tool >/dev/null
check "the same program makes the same file" "same" "$(cmp -s tool.fenrir again.fenrir && echo same)"
mkdir -p links/assets
cp code.loki links/links.loki
case $(uname) in
MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 cmd /c 'mklink /J links\assets\link else' >/dev/null 2>&1 ;;
*) ln -s ../../else links/assets/link ;;
esac
check "no links in assets" "1" "$(bundle links | grep -c 'is a link')"

# --- running them ---
printf 'import "std:strings";\nimport "loki:vm";\nvoid! main() { print(strings.repeat("ab", 2)); vm.VM g = try vm.create(); try g.load("import \\"std:strings\\"; string f() { return strings.repeat(\\"c\\", 3); }"); print(try g.call("f", [])); }\n' >std.loki
(cd "$here" && "$loki" -bundle "-o:$tmp/std.fenrir" "$tmp/std.loki" >/dev/null)
check "std comes with it" "abab|ccc| rc=0" "$(out alone/loki.exe -state:st std.fenrir)"
printf 'int[] xs = [1];\nint at(int i) {\n    return xs[i];\n}\nvoid main() { print("start"); print(at(3)); }\n' >fails.loki
bundle fails.loki >/dev/null
check "a runtime error with its traceback" "$(out "$loki" fails.loki)" "$(go fails.fenrir)"
printf 'int n = 0;\nbool init() { set_tick_rate(1000); print("init"); return true; }\nvoid tick() { n += 1; }\nbool! frame(float dt) { sleep(2); return ticks() < 5; }\nvoid shutdown() { print("shutdown", n == ticks()); }\n' >game.loki
bundle game.loki >/dev/null
check "a program with frame()" "init|shutdown true| rc=0" "$(go game.fenrir)"
printf 'test "sum" { assert(1 + 1 == 2); }\nvoid main() {}\n' >tests.loki
bundle tests.loki >/dev/null
check "-test" "PASS  sum|1/1 tests passed| rc=0" "$(go -test tests.fenrir)"
check "-check" "ok: tests.loki| rc=0" "$(go -check tests.fenrir)"

# --- assets and state ---
plain "$loki" packed/loaders.loki >folder.txt
rm -rf packed/state
bundle packed/loaders.loki >/dev/null
bundle packed/db.loki >/dev/null
bundle app >/dev/null
grep -q "pieces ok" folder.txt || { echo "FAILED loaders in a folder"; cat folder.txt; failed=$((failed + 1)); }
check "every loader" "" "$(plain "$loki" -state:s1 loaders.fenrir | diff folder.txt -)"
check "every loader, not locked" "" "$(plain "$loki" -state:s2 -bastion:allow=system loaders.fenrir | diff folder.txt -)"
check "loki:app" "" "$(plain "$loki" -state:s3 -bastion:allow=system app.fenrir | diff app/expected.txt -)"
check "databases" "" "$(plain "$loki" -state:s4 db.fenrir | diff packed/db.txt -)"
check "SQL makes nothing outside" "" "$(ls | grep '^out')"

# --- the lock ---
cat >lock.loki <<'END'
import "loki:app"; import "loki:asm"; import "loki:fs"; import "loki:sys"; import "loki:net"; import "sdl:files";
void t(string what, void!() f) { f() catch (e) { print(what, e.kind); return; }; print(what, "WORKED"); }
void! main() {
    t("read", () => { try app.system.read("secret.txt"); });
    t("write", () => { try app.system.write_text("made.txt", "x"); });
    t("fs", () => { try fs.local("secret.txt"); });
    t("files", () => { try files.read_text("secret.txt"); });
    t("up", () => { try app.assets.read("../secret.txt"); });
    t("state up", () => { try app.state.read("../secret.txt"); });
    t("exec", () => { try sys.exec(["whoami"]); });
    t("net", () => { try net.connect("127.0.0.1", 9); });
    t("env", () => { try sys.set_env("X", "1"); });
    print(sys.env("PATH") == "");
    try app.state.write_text("n.txt", "kept");
    print(spawn(worker, 0).recv());
}
void worker(MessageQueue q, Any state) { q.send(app.system.read_text("secret.txt") catch (e) { q.send(string(e.kind)); return; }); }
END
echo hidden >secret.txt
bundle lock.loki >made.log
grep -q "lock.fenrir" made.log || cat made.log
locked=$(go lock.fenrir)
case $locked in *WORKED*) check "the lock" "nothing works" "$locked" ;; esac
check "the lock says .Denied" "8" "$(echo "$locked" | tr '|' '\n' | grep -c 'Denied')"
check "nothing written" "" "$(ls | grep made.txt)"
check "state" "kept" "$(cat st/n.txt)"
check "what the user allows" "fs WORKED" "$(go -bastion:allow=system lock.fenrir | tr '|' '\n' | grep '^fs')"

# --- others than ours ---
head -c 200 code.fenrir >cut.fenrir
echo "not a zip" >text.fenrir
check "half a file" "loki: cut.fenrir is not a bundle, or it is damaged| rc=1" "$(go cut.fenrir)"
check "another file" "loki: text.fenrir is not a bundle, or it is damaged| rc=1" "$(go text.fenrir)"
check "no file" "loki: can't read none.fenrir| rc=1" "$(go none.fenrir)"
cat >fake.loki <<'END'
import "loki:fs";
void! build(string name, string about, string script) {
    fs.ZipPath z = try fs.zip_create(name);
    fs.File f = try z.create("fenrir.toml", "w");
    try f.write(binary(about));
    fs.Path d = try z.mkdir("scripts");
    fs.File s = try d.create(script, "w");
    try s.write(binary("void main() { print(1); }"));
}
void! main() {
    try build("new.fenrir", "format = 2", "a.loki");
    try build("id.fenrir", "format = 1\nmain = \"a.loki\"\nid = \"../../x\"", "a.loki");
    try build("main.fenrir", "format = 1\nmain = \"../a.loki\"\nid = \"x\"", "a.loki");
    try build("good.fenrir", "format = 1\nmain = \"a.loki\"\nid = \"x\"", "a.loki");
}
END
check "made by hand" " rc=0" "$(out "$loki" fake.loki)"
check "a newer format" "loki: new.fenrir needs a newer loki| rc=1" "$(go new.fenrir)"
check "an id that leaves its folder" "loki: id.fenrir: a wrong id in fenrir.toml| rc=1" "$(go id.fenrir)"
check "a main that isn't in there" "loki: main.fenrir has no main script| rc=1" "$(go main.fenrir)"
check "a good one" "1| rc=0" "$(go good.fenrir)"

echo "$passed passed, $failed failed"
[ $failed = 0 ]
