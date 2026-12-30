"""Times every workload with the JIT, with the interpreter, as a .fenrir
bundle and compiled by loki-tp, checks that all give the same result,
and writes latest.md. See README.md.

    uv run --python 3.15 --no-project bench/run.py [--rounds N] [--no-write] [name ...]
"""
import argparse, datetime, os, platform, re, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WORK = HERE / "workloads"
# The slow modes take a second or more, and their ratios are large: a few rounds do
SLOW_ROUNDS = {"interp": 3}


def default_cli():
    for p in ("bin/loki.exe", "bin/loki"):
        if (ROOT / p).exists():
            return ROOT / p
    sys.exit("bench: no loki found, build it first or pass --cli")


# Goes at the end of latest.md
COLUMNS = """
## What the columns are

Every column runs the same `bench/workloads/<name>.loki`.

| Column | What runs | How it is run |
|---|---|---|
| JIT ms | The normal runner. The script is compiled to bytecode when it starts, and functions that only compute with numbers go on to machine code. The VM interprets the rest | `loki -jit fib.loki` (`-jit` is the default) |
| Bundle ms | The script in a `.fenrir` file, locked in the bastion. The same VM and JIT, so about the same time as JIT | `loki -bundle fib.loki`, then `loki fib.fenrir` |
| loki-tp ms | The script translated to Odin source and compiled by Odin with LLVM's optimiser, with no VM | `loki-tp -o fib.exe fib.loki`, then `fib.exe` |
| Interp ms | The normal runner with the JIT off: the VM interprets all of the bytecode | `loki -no-jit fib.loki` |

- **The time** is that of the whole process, in milliseconds, less that of an empty program run the same way (see Startup). Building the executables and bundles isn't counted. The JIT's compiling is, as it happens on every run.
- **... prev** is the previous run's time from `latest.md`, with the change: `(~)` within noise, negative is faster, positive is slower, `-` if new.
- **Noise ms** is how far apart the fastest runs were. Smaller differences than that mean nothing.
- **-** means that mode can't run the workload, or there was no previous run.
"""


def default_tool(name):
    for p in (f"bin/{name}.exe", f"bin/{name}"):
        if (ROOT / p).exists():
            return ROOT / p
    return None


class Transpiler:
    """Builds workloads with loki-tp, by way of Odin, outside the timed part."""

    def __init__(self, loki_tp, out):
        self.loki_tp, self.out = loki_tp, out
        self.empty, why = self.build("empty")
        if why:
            sys.exit(f"bench: loki-tp can't build the empty program: {why}")

    def build(self, name):
        """(exe, None), or (None, why) for a workload loki-tp doesn't support."""
        exe = self.out / f"{name}-tp.exe"
        # It makes a temporary folder where it runs
        r = subprocess.run([str(self.loki_tp), "-o", str(exe), str(WORK / f"{name}.loki")],
                           capture_output=True, text=True, cwd=self.out)
        if r.returncode != 0:
            return None, ((r.stderr or r.stdout).strip() or "no message").splitlines()[0]
        return exe, None


class Bundler:
    """Makes a .fenrir of workloads with loki -bundle, outside the timed part."""

    def __init__(self, cli, out):
        self.cli, self.out = cli, out
        self.empty = self.build("empty")

    def build(self, name):
        bundle = self.out / f"{name}.fenrir"
        r = subprocess.run([str(self.cli), "-bundle", f"-o:{bundle}", str(WORK / f"{name}.loki")],
                           capture_output=True, text=True, cwd=self.out)
        if r.returncode != 0:
            sys.exit(f"bench: loki can't bundle {name}\n{r.stdout}{r.stderr}")
        return bundle


def timed(cmd):
    t = time.perf_counter()
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, cwd=ROOT)
    t = time.perf_counter() - t
    if r.returncode != 0:
        sys.exit(f"bench: {cmd} gave exit code {r.returncode}\n{r.stdout}{r.stderr}")
    return t * 1000, r.stdout.strip()


def cpu_name():
    if sys.platform == "win32":
        import winreg
        key = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0")
        return winreg.QueryValueEx(key, "ProcessorNameString")[0].strip()
    if os.path.exists("/proc/cpuinfo"):
        for line in open("/proc/cpuinfo"):
            if line.startswith("model name"):
                return line.split(":", 1)[1].strip()
    return platform.processor() or platform.machine()


def commit():
    def git(*a):
        return subprocess.run(["git", *a], capture_output=True, text=True, cwd=ROOT).stdout.strip()
    changed = git("status", "--porcelain", "--", "loki", "tools")
    return git("rev-parse", "--short", "HEAD") + (" + uncommitted changes" if changed else "")


def measure(cli, bundler, transpiler, name, rounds):
    """One run of each per round, in turn, so that a busy spell hits them all."""
    script = WORK / f"{name}.loki"
    modes = {
        "jit": ([cli, "-jit", script], [cli, "-jit", WORK / "empty.loki"]),
        "interp": ([cli, "-no-jit", script], [cli, "-no-jit", WORK / "empty.loki"]),
    }
    printed, why = {}, {}
    modes["bundle"] = ([cli, bundler.build(name)], [cli, bundler.empty])
    if transpiler:
        exe, no = transpiler.build(name)
        if exe:
            modes["tp"] = ([exe], [transpiler.empty])
        else:
            why["tp"] = no
    full = {m: [] for m in modes}
    empty = {m: [] for m in modes}
    # Untimed: the first start of a new executable can take a second, as Windows scans it
    for m, (cmd, base) in modes.items():
        if m not in SLOW_ROUNDS:
            timed(base)
            timed(cmd)
    for r in range(rounds):
        for m, (cmd, base) in modes.items():
            # Spread the few rounds of a slow mode over the whole run
            n = min(rounds, SLOW_ROUNDS.get(m, rounds))
            if r % (rounds // n) or len(full[m]) >= n:
                continue
            empty[m].append(timed(base)[0])
            t, out = timed(cmd)
            full[m].append(t)
            if printed.setdefault(m, out) != out:
                sys.exit(f"bench: {name} gives a different result each time in {m}")
    if len(set(printed.values())) != 1:
        sys.exit(f"bench: {name} gives different results: {printed}")
    net = {m: max(0.0, min(full[m]) - min(empty[m])) for m in modes}
    # How closely the fastest quarter of the runs agree. If they do, the best one is
    # the real time, however slow the others were. A time not well above this means nothing.
    spread = lambda ts: sorted(ts)[len(ts) // 4] - min(ts)
    noise = {m: max(spread(empty[m]), spread(full[m])) for m in modes}
    return net, noise, {m: min(empty[m]) for m in modes}, why


def load_previous(path):
    """Parses the previous latest.md (both old and new formats) for prev columns."""
    if not path.exists():
        return None
    text = path.read_text(encoding="utf-8")
    date, loki = "", ""
    workloads, startup = {}, {}
    lines = text.splitlines()

    for line in lines:
        if line.startswith("- Date: "):
            date = line[8:].strip()
        elif line.startswith("- Loki: "):
            loki = line[8:].strip()

    def parse_num(s):
        s = s.strip()
        if not s or s == "-":
            return None
        try:
            return float(s)
        except ValueError:
            return None

    # Parse main workload table by header name so both old and new formats work
    header_map = {
        "JIT ms": "jit",
        "Bundle ms": "bundle",
        "loki-tp ms": "tp",
        "Interp ms": "interp",
        "Interpreter ms": "interp",
    }
    i = 0
    while i < len(lines):
        if lines[i].startswith("| Workload |"):
            hdr = [c.strip() for c in lines[i].strip().strip("|").split("|")]
            col_idx = {header_map[h]: idx for idx, h in enumerate(hdr) if h in header_map}
            i += 2  # skip separator row
            while i < len(lines) and lines[i].startswith("|"):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if cells:
                    name = cells[0]
                    workloads[name] = {
                        m: parse_num(cells[idx]) if idx < len(cells) else None
                        for m, idx in col_idx.items()
                    }
                i += 1
            break
        i += 1

    label_map = {
        "`loki -jit`": "jit",
        "`loki -no-jit`": "interp",
        "`.fenrir` bundle": "bundle",
        "`loki-tp`": "tp",
    }
    in_startup = False
    i = 0
    while i < len(lines):
        if lines[i].strip() == "## Startup":
            in_startup = True
        elif in_startup and lines[i].startswith("| Mode |"):
            i += 2  # skip separator row
            while i < len(lines) and lines[i].startswith("|"):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if len(cells) >= 2 and cells[0] in label_map:
                    v = parse_num(cells[1])
                    if v is not None:
                        startup[label_map[cells[0]]] = v
                i += 1
            break
        i += 1

    if not workloads:
        return None
    return {"date": date, "loki": loki, "workloads": workloads, "startup": startup}


def fmt_prev(cur, old, noise_val, is_interp=False):
    if old is None:
        return "-"
    old_s = f"{old:.0f}" if is_interp else f"{old:.1f}"
    if cur is None:
        return old_s
    diff = cur - old
    tol = max(2.0 * noise_val, 2.0)
    if abs(diff) <= tol:
        return f"{old_s} (~)"
    if old > 5.0:
        pct = (diff / old) * 100.0
        return f"{old_s} ({pct:+.0f}%)"
    return f"{old_s} ({diff:+.1f})"


def run_all(cli, bundler, transpiler, names, rounds, prev=None):
    """Measures the workloads, printing as it goes, and returns the tables as markdown."""
    rows = [
        "| Workload | JIT ms | JIT prev | Bundle ms | Bundle prev | loki-tp ms | loki-tp prev | Interp ms | Interp prev | Noise ms |",
        "|---|" + "--:|" * 9,
    ]
    print("\n".join(rows))
    labels = {"jit": "`loki -jit`", "interp": "`loki -no-jit`", "bundle": "`.fenrir` bundle",
              "tp": "`loki-tp`"}
    notes, startup = [], {}
    for name in names:
        net, noise, empty, why = measure(cli, bundler, transpiler, name, rounds)
        for m, t in empty.items():
            startup[m] = min(t, startup.get(m, t))
        for m, reason in why.items():
            notes.append(f"`{name}` has no time for {labels[m]}, which rejects it: {reason}")
        pw = prev["workloads"].get(name, {}) if prev else {}
        ms = lambda m: "-" if m not in net else f"{net[m]:.1f}" if m in ("jit", "bundle", "tp") else f"{net[m]:.0f}"
        cells = []
        for m in ("jit", "bundle", "tp", "interp"):
            cells.append(ms(m))
            cells.append(fmt_prev(net.get(m), pw.get(m), noise.get(m, 0.0), m == "interp"))
        noise_ms = max(noise[m] for m in noise if m not in SLOW_ROUNDS)
        rows.append(f"| {name} | " + " | ".join(cells) + f" | {noise_ms:.1f} |")
        print(rows[-1], flush=True)
    tail = [""] + [n + "\n" for n in notes]
    tail += ["## Startup", "", "The empty program: starting the process, loading and exiting. Already subtracted above.", "",
             "| Mode | ms | prev |", "|---|--:|--:|"]
    for m in labels:
        if m in startup:
            ps = prev["startup"].get(m) if prev else None
            tail.append(f"| {labels[m]} | {startup[m]:.1f} | {fmt_prev(startup[m], ps, 0.75, False)} |")
    print("\n".join(tail))
    return "\n".join(rows + tail) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="workloads to run (default: all; latest.md is only written for all)")
    ap.add_argument("--cli", type=Path, help="the loki to measure")
    ap.add_argument("--loki-tp", type=Path, help="the loki-tp to measure")
    ap.add_argument("--rounds", type=int, default=16)
    ap.add_argument("--no-write", action="store_true", help="only print")
    args = ap.parse_args()
    if args.rounds < 4:
        ap.error("--rounds must be at least 4, or the noise can't be judged")
    cli = (args.cli or default_cli()).resolve()
    names = args.names or sorted(p.stem for p in WORK.glob("*.loki") if p.stem != "empty")
    prev = load_previous(HERE / "latest.md")

    loki_tp = args.loki_tp or default_tool("loki-tp")
    if not loki_tp:
        print("no loki-tp found: leaving it out\n")
    with tempfile.TemporaryDirectory(prefix="loki-bench-", ignore_cleanup_errors=True) as tmp:
        bundler = Bundler(cli, Path(tmp))
        transpiler = Transpiler(loki_tp.resolve(), Path(tmp)) if loki_tp else None
        report = run_all(cli, bundler, transpiler, names, args.rounds, prev=prev)
    if args.names or args.no_write:
        return
    prev_line = f"- Previous: {prev['loki']} ({prev['date']})\n" if prev else ""
    (HERE / "latest.md").write_text(f"""# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: {datetime.date.today()}
- Loki: {commit()}
{prev_line}- CPU: {cpu_name()}
- OS: {platform.system()} {platform.release()}
- Rounds: {args.rounds} (interpreter: {min(args.rounds, SLOW_ROUNDS['interp'])})

Times are the best round, without process startup. Each `prev` column shows the previous run's time and change (`~` within noise, negative is faster, positive is slower). All modes gave the same results.

""" + report + COLUMNS, encoding="utf-8", newline="\n")
    print("wrote bench/latest.md")


if __name__ == "__main__":
    main()
