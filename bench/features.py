"""Shows which features and programs work in which implementation, and fails if
something that used to work no longer does. Writes features.md. See README.md.

    uv run --python 3.15 --no-project bench/features.py [--accept] [--no-write] [name ...]
"""
import argparse, os, re, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
TABLE = HERE / "features.md"
EXE = ".exe" if os.name == "nt" else ""

COLUMNS = ["Interpreter", "JIT", "Bundle", "loki-tp"]
PROGRAMS = ("Apps", "Examples", "Tests")  # groups of whole programs; the others are of probes

# What a cell can say, worst first. Moving left is a regression.
RANK = {"no": 0, "loads": 1, "yes": 2, "compiled": 3}

# Programs that can't run here by themselves: they are only compiled.
ONLY_LOAD = {
    "examples/3d/csg/csg.loki": "needs a GPU",
    "examples/3d/scenes/cameras.loki": "needs a GPU",
    "examples/3d/scenes/playground.loki": "needs a GPU",
    "examples/3d/scenes/scene.loki": "needs a GPU",
    "examples/3d/scenes/shore.loki": "needs a GPU",
    "examples/3d/foliage/foliage.loki": "needs a GPU",
    "apps/daft/daft.loki": "needs a GPU",
    "examples/3d/effects/effects.loki": "needs a GPU",
    "apps/noise_fly/noise_fly.loki": "needs a GPU",
    "apps/speed/speed.loki": "needs a GPU",
    "examples/3d/sky/sky.loki": "needs a GPU",
    "examples/ui/widgets/ui_3d_demo.loki": "needs a GPU",
    "examples/net/mqtt_data/mqtt_data.loki": "needs an MQTT broker",
    "bench/tests/tls/handshake.loki": "needs a TLS server; `bench/tests/run.sh` runs it",
    "bench/tests/tls/timeouts.loki": "needs a TLS server; `bench/tests/run.sh` runs it",
}
SKIP = {
    "bench/tests/loki_tp/semantics.loki",  # ends in a runtime error on purpose; bench/tests/loki_tp.sh runs it
    "bench/tests/app/app.loki",            # needs a fresh copy of its folder for each run; bench/tests/runner.sh makes one
    "bench/tests/packed/loaders.loki",     # bench/tests/fenrir.sh runs these
    "bench/tests/packed/db.loki",
}

# Its threads race, so what it prints differs from run to run: only the exit code counts.
VARIES = {"examples/net/chat/chat.loki"}

GUI_SECONDS = 4  # a window program that still runs after this works


def tool(name):
    for p in (ROOT / "bin" / (name + EXE),):
        if p.is_file():
            return p
    sys.exit(f"features: no {name} found, build it first (build.bat or build.sh)")


def run(cmd, cwd, timeout=60):
    """(exit code or None if it was still running, output)"""
    # No windows and no sound, and SDL3's DLLs from bin
    env = dict(os.environ, SDL_VIDEO_DRIVER="dummy", SDL_AUDIO_DRIVER="dummy",
               PATH=str(ROOT / "bin") + os.pathsep + os.environ["PATH"])
    p = subprocess.Popen([str(c) for c in cmd], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        out, _ = p.communicate(timeout=timeout)
        code = p.returncode
    except subprocess.TimeoutExpired:
        p.kill()
        out, _ = p.communicate()
        code = None
    return code, out.decode("utf-8", "replace").replace("\r\n", "\n")


def reason(out):
    """The line of an error message that says most, without anything about this machine."""
    lines = [l.strip() for l in out.splitlines() if l.strip()]
    if not lines:
        return "no output"
    line = next((l for l in lines if "rror:" in l or "not supported" in l or "unsupported" in l), lines[0])
    line = re.sub(r"^loki(-tp)?: ", "", line)
    line = re.sub(r".*unknown collection '\w+' in import \"([\w:]+)\".*", r"no module `\1`", line)
    line = re.sub(r"&Type\{.*", "(a type)", line)
    line = re.sub(r"(?:[A-Za-z]:|@app)?[^\s:'\"]*[/\\]([\w.-]+)", r"\1", line)
    line = re.sub(r".*main\.odin\(\d+:\d+\) Error: ", "Odin: ", line)
    return line[:140]


class Tools:
    def __init__(self):
        self.cli, self.tp = (tool(n) for n in ("loki", "loki-tp"))

    def build(self, column, script, work, tests=False):
        """(the command that runs it, None) or (None, why not)"""
        # .exe on every system: without a suffix it could be the name of a folder
        exe = work / ("bundle.fenrir" if column == "Bundle" else f"{column}.exe")
        cmd = {
            "Bundle": [self.cli, "-bundle", f"-o:{exe}", script],
            "loki-tp": [self.tp, *(["-test"] if tests else []), "-o", exe, script],
        }[column]
        code, out = run(cmd, work, 180)  # loki-tp makes a temporary folder where it runs
        if code != 0 or not exe.exists():
            return None, reason(out)
        if column == "Bundle":
            # The features include files and programs, which a bundle may only use if the user allows it
            return [self.cli, f"-state:{work / 'state'}", "-bastion:allow=system", *(["-test"] if tests else []), exe], None
        return [exe], None


# --- features ------------------------------------------------------------------

def feature(tools, script, tmp):
    """One probe in every implementation: (group, title, cells, {column: why not})"""
    head = script.read_text(encoding="utf-8").splitlines()
    group, title = head[0].removeprefix("// ").split(": ", 1)
    title = title.replace("|", "\\|")  # it goes into a table
    want_code, want_text = 0, ""
    if m := re.match(r"// expect: exit=(\d+) (.*)", head[1]):
        want_code, want_text = int(m[1]), m[2]
    work = tmp / script.stem
    work.mkdir()
    cells, why = {}, {}

    def judge(column, cmd):
        code, out = run(cmd, work)
        ok = code == want_code and want_text in out
        cells[column] = "yes" if ok else "no"
        if not ok:
            why[column] = reason(out) if out.strip() else "still running" if code is None else \
                f"check {code} failed" if 0 < code < 100 else f"crashed with exit code {code & 0xFFFFFFFF:#x}"
        return ok

    judge("Interpreter", [tools.cli, "-no-jit", script])
    if judge("JIT", [tools.cli, "-jit", script]):
        # It works either way. Does the JIT turn it into native code, or leave it to the VM?
        if "jit: native code" in run([tools.cli, "-dis:probe", script], work)[1]:
            cells["JIT"] = "compiled"
    for column in ("Bundle", "loki-tp"):
        cmd, no = tools.build(column, script, work)
        if cmd:
            judge(column, cmd)
        else:
            cells[column], why[column] = "no", no
    return group, title, cells, why


# --- programs ------------------------------------------------------------------

def same(name, a, b):
    # Error messages have the path of the script, which in a bundle starts at its own folder
    folder = (ROOT / name).parent.as_posix() + "/"
    return a[0] == b[0] and (name in VARIES or a[1].replace(folder, "") == b[1].replace(folder, ""))


def program(tools, script, tmp):
    """An example or test in every implementation, or None if it is only a module."""
    name = script.relative_to(ROOT).as_posix()
    text = script.read_text(encoding="utf-8")
    has_main = re.search(r"^\S+ main\(\)", text, re.M)
    has_frame = re.search(r"^bool!? frame\(", text, re.M)
    has_tests = re.search(r'^test "', text, re.M)
    if name in SKIP or not (has_main or has_frame or has_tests):
        return None
    work = tmp / re.sub(r"\W", "_", name)
    work.mkdir()
    script = script.as_posix()  # loki-tp writes paths in error messages with /
    # Some write files, or read them from the folder they start in
    for d in ("apps", "examples", "std"):
        shutil.copytree(ROOT / d, work / d)
    cells, why = {}, {}

    gui = has_frame or '"sdl:' in text
    tests_only = has_tests and not has_main and not has_frame
    only_load = name in ONLY_LOAD
    option = ["-check"] if only_load else ["-test"] if tests_only else []
    seconds = GUI_SECONDS if gui else 60

    base = run([tools.cli, "-no-jit", *option, script], work, seconds)
    ok = base[0] == 0 or (base[0] is None and gui)
    cells["Interpreter"] = "no" if not ok else "loads" if only_load else "yes"
    if not ok:
        why["Interpreter"] = reason(base[1])
    jit = run([tools.cli, "-jit", *option, script], work, seconds)
    cells["JIT"] = "no" if not ok or not same(name, base, jit) else "loads" if only_load else "yes"
    if ok and cells["JIT"] == "no":
        why["JIT"] = "the output differs from the interpreter's"

    for column in ("Bundle", "loki-tp"):
        cmd, no = tools.build(column, script, work, tests_only)
        if not cmd:
            cells[column], why[column] = "no", no
        elif not ok:
            cells[column], why[column] = "no", "builds, but the interpreter can't run it to compare with"
        elif only_load:
            cells[column] = "loads"
        else:
            result = run(cmd, work, seconds)
            if same(name, base, result):
                cells[column] = "yes"
            else:
                cells[column], why[column] = "no", f"exit code {result[0]}, output differs from the interpreter's"
    group = {"apps": "Apps", "examples": "Examples"}.get(name.split("/")[0], "Tests")
    note = ONLY_LOAD.get(name) or ("with `-test`" if tests_only else "")
    return group, f"`{name}`" + (f" ({note})" if note else ""), cells, why


# --- the table -----------------------------------------------------------------

def key(title):
    """What a row is known by: a program's path, without the note after it."""
    return re.sub(r"^(`(?:apps|examples|bench/tests)/[^`]*`).*", r"\1", title)


def read_table():
    """{key(title): {column: cell}} from the last features.md"""
    old = {}
    if TABLE.exists():
        columns = []
        for line in TABLE.read_text(encoding="utf-8").splitlines():
            row = [c.strip() for c in re.split(r"(?<!\\)\|", line)[1:-1]]
            if len(row) > 2 and row[1] == COLUMNS[0]:
                columns = row[1:]
            elif columns and len(row) == len(columns) + 1 and row[1] in RANK:
                old[key(row[0])] = dict(zip(columns, row[1:]))
            elif not row:
                columns = []
    return old


def regressions(old, new, complete):
    bad = []
    for title, cells in old.items():
        if title not in new:
            if complete:
                bad.append(f"{title}: no longer tested")
            continue
        for column, was in cells.items():
            now = new[title][0].get(column, "no")
            if RANK[now] < RANK[was]:
                bad.append(f"{title}: {column} was '{was}', now '{now}'" +
                           (f": {new[title][1][column]}" if column in new[title][1] else ""))
    return bad


def markdown(rows):
    out = []
    groups = {}
    for group, title, cells, why in rows:
        groups.setdefault(group, []).append((title, cells, why))
    counts = []
    for heading, names in (("Features", [g for g in groups if g not in PROGRAMS]),
                           ("Programs", [g for g in PROGRAMS if g in groups])):
        entries = [e for g in names for e in groups[g]]
        if entries:
            works = [sum(RANK[c[col]] >= RANK["yes"] for _, c, _ in entries) for col in COLUMNS]
            counts.append(f"| {heading} ({len(entries)}) | " + " | ".join(map(str, works)) + " |")
    out += ["## Summary", "", "How many work:", "", "| | " + " | ".join(COLUMNS) + " |",
            "|---|" + ":-:|" * len(COLUMNS), *counts, ""]
    for group, entries in groups.items():
        out += [f"## {group}", "", f"| {'Program' if group in PROGRAMS else 'Feature'} | " + " | ".join(COLUMNS) + " |", "|---|" + ":-:|" * len(COLUMNS)]
        out += [f"| {title} | " + " | ".join(cells[c] for c in COLUMNS) + " |" for title, cells, _ in entries]
        out.append("")
    out += ["## Why not", "", "The first error of everything that says `no`, and what it stops.", ""]
    for column in COLUMNS:
        reasons = {}
        for _, title, _, why in rows:
            if column in why:
                short = re.sub(r" \(.*\)$", "", title) if title.startswith(("`apps/", "`examples/", "`bench/tests/")) else title
                reasons.setdefault(why[column], []).append(short.replace("\\|", "|"))
        if reasons:
            out += [f"**{column}**", ""]
            out += [f"- {why}: {'; '.join(titles)}" for why, titles in reasons.items()]
            out.append("")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="probes or programs whose path contains this (default: all; features.md is only written for all)")
    ap.add_argument("--accept", action="store_true", help="write features.md even if something got worse")
    ap.add_argument("--no-write", action="store_true", help="only check")
    ap.add_argument("--workers", type=int, default=5)   # native builds take 1 to 2 GB each
    args = ap.parse_args()
    tools = Tools()
    probes = sorted((HERE / "features").glob("*.loki"))
    programs = sorted((ROOT / "apps").rglob("*.loki")) + sorted((ROOT / "examples").rglob("*.loki")) + sorted((HERE / "tests").rglob("*.loki"))
    # these only mean something with the policy they are run with
    programs = [p for p in programs if not {"bastion", "mods"} & set(p.parts)]
    wanted = lambda p: not args.names or any(n in p.relative_to(ROOT).as_posix() for n in args.names)
    jobs = [(feature, p) for p in probes if wanted(p)] + [(program, p) for p in programs if wanted(p)]

    with tempfile.TemporaryDirectory(prefix="loki-features-", ignore_cleanup_errors=True) as tmp:
        with ThreadPoolExecutor(args.workers) as ex:
            rows = [r for r in ex.map(lambda j: j[0](tools, j[1], Path(tmp)), jobs) if r]
    order = ["Numbers", "Control flow", "Text and bytes", "Collections", "Types", "Errors and tests", "Runtime",
             "Modules", *PROGRAMS]
    rows.sort(key=lambda r: order.index(r[0]))

    text = markdown(rows)
    bad = regressions(read_table(), {key(r[1]): (r[2], r[3]) for r in rows}, not args.names)
    print(text)
    if bad:
        print("REGRESSIONS:\n  " + "\n  ".join(bad))
        if not args.accept:
            print("features.md is unchanged. If this is meant to be, run again with --accept.")
            sys.exit(1)
    else:
        print("no regressions")
    if args.names or args.no_write:
        return
    TABLE.write_text(f"""# What works where

Written by `bench/features.py`; don't edit. It is also what the next run is compared with. How it works: [README.md](README.md#features).

- **Interpreter**, **JIT**: `loki -no-jit` and `-jit`
- **Bundle**: `.fenrir` files from `loki -bundle`, run with `-bastion:allow=system`, as some features need more than a locked bundle may do
- **loki-tp**: executables from `loki-tp`, by way of Odin

`yes`: runs and gives the right result. `compiled`: also, and the JIT turns the probe itself into native code. `loads`: compiles, but can't be run here. `no`: see [Why not](#why-not).

{text}""", encoding="utf-8", newline="\n")
    print("wrote bench/features.md")


if __name__ == "__main__":
    main()
