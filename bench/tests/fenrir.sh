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
# Answers are kept in the folder of the user. Windows has only that one, so there it is an id of our own
id=loki.test.$$
case $(uname) in
MINGW*|MSYS*|CYGWIN*) kept=$(cygpath -u "$LOCALAPPDATA")/loki/$id ;;
Darwin) HOME=$tmp; export HOME; kept="$tmp/Library/Application Support/loki/$id" ;;
*) XDG_DATA_HOME=$tmp/data; export XDG_DATA_HOME; kept=$tmp/data/loki/$id ;;
esac
trap 'cd /; rm -rf "$tmp" "$kept"' EXIT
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

cat >saved.loki <<'END'
import "std:game/saves";
void main() {
    saves.Store s = saves.store("Loki Tests", "Bundle");
    int n = s.load("n", 0) + 1;
    print(s.save("n", n), n, s.dir, s.problem);
}
END
bundle saved.loki >/dev/null
check "std:game/saves uses the state" "true 1 state:/ | rc=0" "$(go saved.fenrir)"
check "and finds it again" "true 2 state:/ | rc=0" "$(go saved.fenrir)"
rm -r st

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

# --- files that the user names ---
cat >files.loki <<'END'
import "loki:fs"; import "loki:sys"; import "loki:data"; import "loki:vm"; import "sdl:files";
void t(string what, void!() f) { f() catch (e) { print(what, e.kind); return; }; print(what, "ok"); }
void! main() {
    string[] a = sys.args();
    t("read", () => { assert(try files.read_text(a[0]) == "one"); });
    t("its full path", () => { try files.read_text(string(sys.args()[4])); });
    t("fs", () => { fs.Path p = try fs.local(a[0]); fs.File f = try p.open("r"); });
    t("change", () => { try files.write_text(a[0], "two"); });
    t("new", () => { try files.write_text(a[1], "made"); });
    t("new again", () => { assert(try files.read_text(a[1]) == "made"); });
    t("option", () => { try files.write_text("opt.txt", "x"); });
    t("folder", () => { assert(try files.read_text(a[2] + "/in/deep.txt") == "deep"); });
    t("list", () => { assert((try files.list(a[2])).len > 0); });
    t("write in folder", () => { try files.write_text(a[2] + "/new.txt", "x"); });
    t("out of folder", () => { try files.read_text(a[2] + "/../secret.txt"); });
    t("stream", () => { try files.read_text(a[2] + "/in/deep.txt:x"); });
    t("link", () => { try files.read_text(a[2] + "/link/code.loki"); });
    t("next to it", () => { try files.read_text(a[0] + "x"); });
    t("other", () => { try files.read_text("secret.txt"); });
    t("database", () => { data.DB db = try data.open(a[3]); try db.exec("CREATE TABLE t (a INTEGER)"); try db.exec("INSERT INTO t VALUES (1)"); });
    MessageQueue q = spawn(worker, a[0]);
    print("spawned", q.recv());
    vm.VM g = try vm.create(vm.Options{ .policy = "{}" });
    try g.load("import \"sdl:files\"; string f(string p) { return files.read_text(p) catch (e) { return string(e.kind); }; }");
    print("inner lock", try g.call("f", [a[0]]));
}
void worker(MessageQueue q, Any path) { q.send(files.read_text(string(path)) catch (e) { q.send(string(e.kind)); return; }); }
END
bundle files.loki >made.log
grep -q "files.fenrir" made.log || cat made.log
mkdir -p photos/in
printf one >"a b.txt"
printf x >"a b.txtx"
printf deep >photos/in/deep.txt
case $(uname) in
MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 cmd /c 'mklink /J photos\link else' >/dev/null 2>&1; full=$(cygpath -w "$PWD/a b.txt") ;;
*) ln -s ../else photos/link; full="$PWD/a b.txt" ;;
esac
want="read ok|its full path ok|fs ok|change ok|new ok|new again ok|option ok|folder ok|list ok|write in folder Denied|out of folder Denied|stream Denied|link Denied|next to it Denied|other Denied|database ok|spawned two|inner lock Denied| rc=0"
check "files that the user names" "$want" "$(go files.fenrir "a b.txt" new.txt photos my.db "$full" --out=opt.txt)"
check "are there" "two made x" "$(cat "a b.txt") $(cat new.txt) $(cat opt.txt)"
check "nothing else" "" "$(ls photos | grep new)"
printf one >"a b.txt"
check "with a root a name is one in there" "read NotFound" "$(go "-bastion:root=else" files.fenrir "a b.txt" new.txt photos my.db x | tr '|' '\n' | grep '^read')"

# --- scripts that it locks in a folder of its state ---
mkdir -p mods/assets/skeleton/mods/a/data mods/assets/skeleton/mods/b mods/assets/kit
echo hidden >mods/assets/skeleton/top.txt
echo empty >mods/assets/skeleton/mods/a/data/empty.txt # empty folders aren't packed
echo other >mods/assets/skeleton/mods/b/b.txt
echo mine >mods/assets/skeleton/mods/a/a.txt
printf 'string say() { return "from next to it"; }\n' >mods/assets/skeleton/mods/a/part.loki
cat >mods/assets/skeleton/mods/a/main.loki <<'END'
import "part"; import "loki:app"; import "loki:data"; import "loki:net"; import "loki:sys"; import "loki:vm"; import "sdl:files";
void t(string what, void!() f) { f() catch (e) { print(what, e.kind); return; }; print(what, "ok"); }
void worker(MessageQueue q, Any state) { q.send(files.read_text("/a.txt") catch "no"); }
void! main() {
    print(part.say());
    t("read", () => { assert(try files.read_text("a.txt") == "mine\n"); });
    t("write", () => { try files.write_text("/data/new.txt", "x"); });
    t("write elsewhere", () => { try files.write_text("/new.txt", "x"); });
    t("next to it", () => { try files.read_text("../b/b.txt"); });
    t("state", () => { try app.state.read_text("top.txt"); });
    t("assets", () => { try app.assets.read_text("skeleton/top.txt"); });
    t("system", () => { try files.read_text("C:/Windows/win.ini"); });
    t("net", () => { try net.connect("127.0.0.1", 9); });
    t("exec", () => { try sys.exec(["whoami"]); });
    t("database", () => { data.DB db = try data.open("/data/x.db"); try db.exec("CREATE TABLE t (a INTEGER)"); });
    t("other database", () => { data.DB db = try data.open("/data/y.db"); try db.exec("ATTACH '../../../top.db' AS o"); });
    print("spawned", spawn(worker, 0).recv());
    vm.VM g = try vm.create(vm.Options{ .root = "/data" });
    try g.load("import \"sdl:files\"; string f(string p) { return files.read_text(p) catch (e) { return string(e.kind); }; }");
    print("inner", try g.call("f", ["new.txt"]), try g.call("f", ["/a.txt"]));
}
END
cat >mods/mods.loki <<'END'
import "loki:app"; import "loki:vm";
void! run(string root) {
    vm.Options o = vm.Options{ .root = root, .policy = "{ read: ['/'], write: ['/data'] }" };
    vm.VM m = try vm.create(o);
    try m.load(try app.state.read_text("mods/a/main.loki"));
    try m.call("main", []);
}
void! main() {
    vm.create(vm.Options{ .root = app.state.path("mods/none") }) catch (e) { print("none", e.kind); };
    try run(app.state.path("mods/a"));
    for (string r : [app.state.path("../.."), app.assets.path("kit"), "."]) vm.create(vm.Options{ .root = r }) catch (e) { print(r, e.kind); };
    print(app.state.exists("mods/a/data/new.txt"), app.state.exists("mods/a/new.txt"));
}
END
plain "$loki" -state:m1 mods >mods.txt
want="none NotFound|from next to it|read ok|write ok|write elsewhere Denied|next to it NotFound|state NotFound|assets NotFound|system Denied|net Denied|exec Denied|database ok|other database Failed|spawned mine||inner x NotFound|assets:/kit Invalid|true false|"
check "locked in state, in a folder" "$want" "$(tr '\n' '|' <mods.txt)"
bundle mods >/dev/null
check "and in the bundle" "$want" "$(plain "$loki" -state:m2 mods.fenrir | grep -v '^\. ' | tr '\n' '|')"
check "but nowhere else" ". Denied" "$(plain "$loki" -state:m3 mods.fenrir | grep '^\. ')"
bundle "$here/examples/runtime/sandbox" >/dev/null
check "examples/runtime/sandbox" "$(plain "$loki" -state:m4 "$here/examples/runtime/sandbox")" "$(plain "$loki" -state:m5 sandbox.fenrir)"

# --- a double click ---
printf 'int n = 0;\nint[] xs = [1];\nbool! frame(float dt) { n += 1; if (n == 2) print(xs[xs.len]); return true; }\n' >stops.loki
bundle stops.loki >/dev/null
check "a game that stops, ends" "[loki] stops.loki:3: in frame(): runtime error: index 1 out of range (len 1)| rc=1" "$(go stops.fenrir)"
check "-associate goes alone" "loki: -associate goes alone| rc=2" "$(out "$loki" -associate code.fenrir)"
case $(uname) in
MINGW*|MSYS*|CYGWIN*)
    # A key of our own: this must not change what the user has
    LOKI_CLASSES="Software\\$id"
    export LOKI_CLASSES
    value() { MSYS_NO_PATHCONV=1 reg query "HKCU\\$LOKI_CLASSES\\$1" /ve 2>/dev/null | tr -d '\r' | sed -n 's/.*REG_SZ *//p'; }
    "$loki" -associate >/dev/null
    check "-associate" "Loki.Fenrir" "$(value .fenrir)"
    check "how it is run" "\"$(cygpath -w "$loki")\" \"%1\" %*" "$(value 'Loki.Fenrir\shell\open\command')"
    "$loki" -associate:off >/dev/null
    check "-associate:off leaves nothing" "" "$(MSYS_NO_PATHCONV=1 reg query "HKCU\\$LOKI_CLASSES" 2>/dev/null | tr -d '\r\n')"
    "$loki" -associate >/dev/null
    MSYS_NO_PATHCONV=1 reg add "HKCU\\$LOKI_CLASSES\\.fenrir" /ve /d Other /f >/dev/null
    "$loki" -associate:off >/dev/null
    check "and what another program made of it" "Other" "$(value .fenrir)"
    MSYS_NO_PATHCONV=1 reg delete "HKCU\\$LOKI_CLASSES" /f >/dev/null
    unset LOKI_CLASSES ;;
esac

# --- asking the user (the form: ask.loki in this folder) ---
mkdir wants
cat >wants/wants.loki <<'END'
import "loki:net"; import "loki:app";
void! main() {
    net.connect("127.0.0.1", 9) catch (e) { print("one", e.kind == .Denied); };
    net.connect("127.0.0.2", 9) catch (e) { print("two", e.kind == .Denied); };
}
test "t" { net.connect("127.0.0.1", 9) catch (e) { assert(e.kind == .Denied); }; }
END
meta() { printf 'id = "%s"\n[bastion]\n%s\n' "$id" "$1" >wants/meta.toml; }
# Which driver doesn't matter: nobody must see a window
ask() { SDL_VIDEO_DRIVER=dummy go "$@"; }
meta 'net = ["127.0.0.1:9", "127.0.0.2:9"]
clipboard = true
desktop = false
why = "To play"'
check "-bundle says what it asks for" "It asks the user for net 127.0.0.1:9, net 127.0.0.2:9, clipboard" "$(bundle wants | sed -n 2p)"
how="loki: wants.fenrir wants more than its own files, and there is nobody to ask, so it doesn't get it. To allow it: -bastion:allow-net=127.0.0.1:9 -bastion:allow-net=127.0.0.2:9 -bastion:allow=clipboard|loki: to run it without, and without this message: -bastion:strict"
check "nobody to ask: no" "$how|one true|two true| rc=0" "$(ask wants.fenrir)"
check "and with -test" "$how|PASS  t|1/1 tests passed| rc=0" "$(ask -test wants.fenrir)"
check "-check asks nothing" "ok: wants.loki| rc=0" "$(ask -check wants.fenrir)"
check "options are the answer" "one false|two true| rc=0" "$(ask -bastion:allow-net=127.0.0.1:9 wants.fenrir)"
check "no is one too" "one true|two true| rc=0" "$(ask -bastion:strict wants.fenrir)"
check "-ask is for bundles" "loki: -ask is for a bundle or -bastion, and without -bastion: options| rc=2" "$(ask -ask wants)"
check "-ask or options" "loki: -ask is for a bundle or -bastion, and without -bastion: options| rc=2" "$(ask -ask -bastion:strict wants.fenrir)"
check "-ask with nothing to ask" "loki: code.fenrir asks for nothing|hi| rc=7" "$(ask -ask code.fenrir)"

# --- what it uses and doesn't ask for ---
mkdir notes
cat >notes/part.loki <<'END'
import "loki:http"; import "sdl:desktop";
void! fetch() { http.Response r = try http.get("http://127.0.0.1:9/"); }
void never() { desktop.set_clipboard("x"); }
END
cat >notes/notes.loki <<'END'
import "part"; import "loki:sys"; import "loki:ui"; import "loki:ui_sdl";
ui_sdl.HostSync host;
void! main() {
    void!() f = part.fetch;
    f() catch (e) { };
    try sys.exec(["whoami"]);
    if (host != null) host.sync(null);
}
test "t" { try sys.set_env("A", "b"); }
END
asks() { printf 'id = "%s"\n[bastion]\n%s\n' "$id" "$1" >notes/meta.toml; }
notes() { plain "$loki" -check notes | grep '^note:' | tr '\n' '|'; }
net="http.get() connects to other computers. A bundle may only do that if meta.toml asks for it, in [bastion]: net = [\"HOST:PORT\"]"
exec="sys.exec() runs other programs. A bundle may only do that if meta.toml asks for it, in [bastion]: system = true, which unlocks everything"
asks ''
check "-check tells what it doesn't ask for" "note: notes/notes.loki:6: $exec|note: notes/part.loki:2: $net|" "$(notes)"
check "and -bundle" "note: notes.loki:6: $exec|note: part.loki:2: $net|" "$(bundle notes | grep '^note:' | tr '\n' '|')"
asks 'net = ["127.0.0.1:9"]
desktop = true'
check "what it asks for, but doesn't use" "note: notes/notes.loki:6: $exec|note: meta.toml asks for desktop, but nothing in the program uses it|" "$(notes)"
asks 'system = true'
check "system is everything" "" "$(notes)"
rm notes/meta.toml
check "without a meta.toml it isn't given away" "" "$(notes)"
cat >clip.loki <<'END'
import "loki:ui"; import "loki:ui_sdl";
void! main() {
    try window_open("t", 64, 64);
    ui.Context c = ui.create(ui_sdl.Renderer2D{});
    c.clipboard_out = "hello";
    c.has_clipboard_out = true;
    ui_sdl.HostSync h = ui_sdl.HostSync{};
    h.sync(c);
    print(c.has_clipboard_out, ui_sdl.own_clipboard);
}
END
bundle clip.loki >/dev/null
check "copying in a text field without the clipboard" "false hello| rc=0" "$(go clip.fenrir)"

# --- a folder as its bundle ---
errs() { "$@" 2>&1 >/dev/null </dev/null | tr -d '\r' | tr '\n' '|'; }
said() { "$@" 2>/dev/null </dev/null | tr -d '\r' | tr '\n' '|'; }
check "-bastion is locked like the bundle" "$(echo "$locked" | sed 's/ rc=.*//')" "$(said "$loki" -state:st -bastion lock.loki)"
check "and tells what was denied" "yes" "$(errs "$loki" -state:st -bastion lock.loki | grep -q '\[bastion\] denied Fs_Open .*secret.txt' && echo yes)"
check "but not that std:game/saves uses the state" "" "$(errs "$loki" -state:sv -bastion saved.loki)"
check "every loader with -bastion" "" "$(plain "$loki" -bastion packed/loaders.loki | diff folder.txt -)"
check "its state is in the folder" "yes" "$([ -d packed/state ] && echo yes)"
check "with what the user allows" "one false|two true|" "$(said "$loki" -bastion -bastion:allow-net=127.0.0.1:9 wants)"
check "-bastion says what it asks for" "yes" "$(SDL_VIDEO_DRIVER=dummy errs "$loki" -bastion wants | grep -qF "$how" && echo yes)"
check "-bastion -check" "ok: wants.loki| rc=0" "$(out "$loki" -bastion -check wants)"
check "-bastion -test" "PASS  t|1/1 tests passed|" "$(said "$loki" -bastion -bastion:strict -test wants)"
check "arguments and a file" "read ok" "$(plain "$loki" -bastion files.loki "a b.txt" new.txt photos my.db x | head -1)"
check "a compile error with -bastion" "bad.loki:1: unknown function 'oops'| rc=1" "$(out "$loki" -bastion bad.loki)"
check "-bastion or -bundle" "loki: -bastion runs a program, and -bundle makes a file of it: use one of them| rc=2" "$(out "$loki" -bastion -bundle wants)"
check "-bastion makes no file" "" "$(mkdir none; printf "void main() {}\n" >none/none.loki; "$loki" -bastion none >/dev/null; ls | grep '^none.fenrir')"

sum() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | tr -d '\\\\' | cut -d' ' -f1; }
mkdir -p "$kept/allowed"
answer="$kept/allowed/$(sum wants.fenrir).txt"
printf '# a note\nnet 127.0.0.2:9\nsystem\n' >"$answer"
check "a kept answer, and only what it asks for" "one true|two false| rc=0" "$(ask wants.fenrir)"
cp wants.fenrir moved.fenrir
check "and for the folder that it was made of" "one true|two false|" "$(said "$loki" -bastion wants)"
check "belongs to the file, whatever its name" "one true|two false| rc=0" "$(ask moved.fenrir)"
check "options go first" "one false|two true| rc=0" "$(ask -bastion:allow-net=127.0.0.1:9 wants.fenrir)"
echo "// new" >>wants/wants.loki
bundle -o:newer.fenrir wants >/dev/null
check "another file with this id has no answer" "one true|two true| rc=0" "$(ask newer.fenrir | sed 's/.*strict|//')"
check "-ask forgets it" "one true|two true| " "$(ask -ask wants.fenrir | sed 's/.*strict|//;s/ rc=0//') $(cat "$answer" 2>/dev/null)"

bad() { meta "$1"; bundle wants; }
check "a request that doesn't exist" 'loki: wants/meta.toml: [bastion] there is no "exec": a program can ask for net, listen, clipboard, desktop and system, and say why' "$(bad 'exec = ["git"]')"
check "a host that isn't one" 'loki: wants/meta.toml: [bastion] net: "a:b" is not a host, host:port or address/bits' "$(bad 'net = ["a:b"]')"
check "a host that looks like another" "1" "$(bad 'net = ["ex\u0430mple.com"]' | grep -c 'is not a host')"
check "not a list" 'loki: wants/meta.toml: [bastion] net should be a list, like ["api.example.com:443"]' "$(bad 'net = "a.com"')"
check "not a yes or no" 'loki: wants/meta.toml: [bastion] system should be true or false' "$(bad 'system = "yes"')"
check "too many" "loki: wants/meta.toml: [bastion] asks for 17 things, and more than 16 is too much to ask" "$(bad 'net = ["a","a","a","a","a","a","a","a","a","a","a","a","a","a","a","a","a"]')"

# --- others than ours ---
head -c 200 code.fenrir >cut.fenrir
echo "not a zip" >text.fenrir
check "half a file" "loki: cut.fenrir is not a bundle, or it is damaged| rc=1" "$(go cut.fenrir)"
check "another file" "loki: text.fenrir is not a bundle, or it is damaged| rc=1" "$(go text.fenrir)"
check "no file" "loki: can't read none.fenrir| rc=1" "$(go none.fenrir)"
cat >fake.loki <<'END'
import "loki:fs";
void! build(string name, string about, string script, string meta = "") {
    fs.ZipPath z = try fs.zip_create(name);
    fs.File f = try z.create("fenrir.toml", "w");
    try f.write(binary(about));
    fs.Path d = try z.mkdir("scripts");
    fs.File s = try d.create(script, "w");
    try s.write(binary("void main() { print(1); }"));
    if (meta == "") return;
    fs.File m = try z.create("meta.toml", "w");
    try m.write(binary(meta));
}
void! main() {
    try build("new.fenrir", "format = 2", "a.loki");
    try build("id.fenrir", "format = 1\nmain = \"a.loki\"\nid = \"../../x\"", "a.loki");
    try build("main.fenrir", "format = 1\nmain = \"../a.loki\"\nid = \"x\"", "a.loki");
    try build("good.fenrir", "format = 1\nmain = \"a.loki\"\nid = \"x\"", "a.loki");
    try build("odd.fenrir", "format = 1\nmain = \"a.loki\"\nid = \"x\"", "a.loki", "[bastion]\nexec = [\"rm\"]");
}
END
check "made by hand" " rc=0" "$(out "$loki" fake.loki)"
check "a newer format" "loki: new.fenrir needs a newer loki| rc=1" "$(go new.fenrir)"
check "an id that leaves its folder" "loki: id.fenrir: a wrong id in fenrir.toml| rc=1" "$(go id.fenrir)"
check "a main that isn't in there" "loki: main.fenrir has no main script| rc=1" "$(go main.fenrir)"
check "a request that nobody knows" 'loki: odd.fenrir: meta.toml: [bastion] there is no "exec": a program can ask for net, listen, clipboard, desktop and system, and say why| rc=1' "$(go odd.fenrir)"
check "a good one" "1| rc=0" "$(go good.fenrir)"

echo "$passed passed, $failed failed"
[ $failed = 0 ]
