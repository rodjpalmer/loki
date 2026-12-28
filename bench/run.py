"""Times every workload with the JIT, with the interpreter, compiled by loki-c (as
a bundle and with -native), compiled by loki-tp and in Python, checks that all
give the same result, and writes latest.md. See README.md.

    uv run --python 3.15 --no-project bench/run.py [--rounds N] [--no-write] [name ...]
"""
import argparse, datetime, os, platform, re, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WORK = HERE / "workloads"
# The slow modes take a second or more, and their ratios are large: a few rounds do
SLOW_ROUNDS = {"interp": 3, "python": 2}


def default_cli():
    for p in ("loki-cli.exe", "bin/loki-cli", "loki-cli"):
        if (ROOT / p).exists():
            return ROOT / p
    sys.exit("bench: no loki-cli found, build it first or pass --cli")


# Goes at the end of latest.md
COLUMNS = """
## What the columns are

Every column runs the same `bench/workloads/<name>.loki`, except Python.

| Column | What runs | How it is run |
|---|---|---|
| JIT ms | The normal runner. The script is compiled to bytecode when it starts, and functions that only compute with numbers go on to machine code. The VM interprets the rest | `loki-cli -jit fib.loki` (`-jit` is the default) |
| Bundle ms | One executable with `loki-cli` and the script inside. The same VM and JIT, so about the same time as JIT | `loki-c -stub:loki-cli.exe fib.loki -o fib.exe`, then `fib.exe` |
| Native ms | Machine code made beforehand by the JIT's code generator, with no VM. Numbers only: it can't `print`, so the workload's `main()` is changed to return its result | `loki-c -native fib.loki -o fib.exe`, then `fib.exe` |
| loki-tp ms | The script translated to Odin source and compiled by Odin with LLVM's optimiser, with no VM | `loki-tp -o fib.exe fib.loki`, then `fib.exe` |
| Interpreter ms | The normal runner with the JIT off: the VM interprets all of the bytecode | `loki-cli -no-jit fib.loki` |
| Python ms | The same work written in Python, as a yardstick | `python fib.py` |

- **The time** is that of the whole process, in milliseconds, less that of an empty program run the same way (see Startup). Building the executables isn't counted. The JIT's compiling is, as it happens on every run.
- **JIT vs ...** is that column's time divided by the JIT's: above 1x the JIT is faster, below 1x slower.
- **Noise ms** is how far apart the fastest runs were. Smaller differences than that mean nothing.
- **-** means that it can't run the workload, or that the time is too close to the noise for a ratio.
"""


def default_tool(name):
    for p in (f"{name}.exe", f"bin/{name}", name):
        if (ROOT / p).exists():
            return ROOT / p
    return None


def default_loki_c():
    return default_tool("loki-c")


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


class Compiler:
    """Builds workloads with loki-c, outside the timed part, into a temporary folder."""

    def __init__(self, loki_c, cli, out):
        self.loki_c, self.cli, self.out = loki_c, cli, out
        self.native_empty = self.native("empty", "int main() { return 0; }\n")[0]
        self.bundle_empty = self.bundle("empty")

    def loki(self, *args):
        return subprocess.run([str(a) for a in (self.loki_c, *args)], capture_output=True, text=True, cwd=ROOT)

    def bundle(self, name):
        exe = self.out / f"{name}-bundle.exe"
        r = self.loki(WORK / f"{name}.loki", f"-stub:{self.cli}", "-o", exe)
        if r.returncode != 0:
            sys.exit(f"bench: loki-c can't bundle {name}\n{r.stdout}{r.stderr}")
        return exe

    def native(self, name, source=None):
        """(exe, result, None), or (None, None, why) for a workload -native doesn't support.

        A -native program can't print, so main() returns the result instead. An exit
        code is too small to hold it, so -run is what gives the whole number."""
        if source is None:
            text = (WORK / f"{name}.loki").read_text(encoding="utf-8")
            source, n = re.subn(r"void main\(\) \{ print\((.*)\); \}", r"int main() { return \1; }", text)
            if n != 1:
                return None, None, "main() isn't `void main() { print(...); }`"
        script, exe = self.out / f"{name}-native.loki", self.out / f"{name}-native.exe"
        script.write_text(source, encoding="utf-8")
        r = self.loki("-native", script, "-o", exe)
        if r.returncode != 0:
            return None, None, (r.stderr or r.stdout).strip().splitlines()[0].replace(str(script), f"{name}.loki")
        r = self.loki("-native", "-run", script)
        if r.returncode != 0:
            sys.exit(f"bench: {name} fails in loki-c -native -run (exit code {r.returncode})\n{r.stdout}{r.stderr}")
        return exe, r.stdout.strip(), None


def timed(cmd, code=0):
    t = time.perf_counter()
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, cwd=ROOT)
    t = time.perf_counter() - t
    if r.returncode != code:
        sys.exit(f"bench: {cmd} gave exit code {r.returncode}, not {code}\n{r.stdout}{r.stderr}")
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


def measure(cli, compiler, transpiler, name, rounds):
    """One run of each per round, in turn, so that a busy spell hits them all."""
    script, twin = WORK / f"{name}.loki", WORK / f"{name}.py"
    modes = {
        "jit": ([cli, "-jit", script], [cli, "-jit", WORK / "empty.loki"]),
        "interp": ([cli, "-no-jit", script], [cli, "-no-jit", WORK / "empty.loki"]),
    }
    printed, codes, why = {}, {}, {}
    if compiler:
        modes["bundle"] = ([compiler.bundle(name)], [compiler.bundle_empty])
        exe, result, no = compiler.native(name)
        if exe:
            modes["native"] = ([exe], [compiler.native_empty])
            printed["native"] = result
            codes["native"] = int(result) & (0xffffffff if os.name == "nt" else 0xff)
        else:
            why["native"] = no
    if transpiler:
        exe, no = transpiler.build(name)
        if exe:
            modes["tp"] = ([exe], [transpiler.empty])
        else:
            why["tp"] = no
    if twin.exists():
        modes["python"] = ([sys.executable, twin], [sys.executable, WORK / "empty.py"])
    full = {m: [] for m in modes}
    empty = {m: [] for m in modes}
    # Untimed: the first start of a new executable can take a second, as Windows scans it
    for m, (cmd, base) in modes.items():
        if m not in SLOW_ROUNDS:
            timed(base)
            timed(cmd, codes.get(m, 0))
    for r in range(rounds):
        for m, (cmd, base) in modes.items():
            # Spread the few rounds of a slow mode over the whole run
            n = min(rounds, SLOW_ROUNDS.get(m, rounds))
            if r % (rounds // n) or len(full[m]) >= n:
                continue
            empty[m].append(timed(base)[0])
            t, out = timed(cmd, codes.get(m, 0))
            full[m].append(t)
            printed.setdefault(m, out)
    if len(set(printed.values())) != 1:
        sys.exit(f"bench: {name} gives different results: {printed}")
    net = {m: min(full[m]) - min(empty[m]) for m in modes}
    # How closely the fastest quarter of the runs agree. If they do, the best one is
    # the real time, however slow the others were. A time not well above this means nothing.
    spread = lambda ts: sorted(ts)[len(ts) // 4] - min(ts)
    noise = {m: max(spread(empty[m]), spread(full[m])) for m in modes}
    return net, noise, {m: min(empty[m]) for m in modes}, why


def run_all(cli, compiler, transpiler, names, rounds):
    """Measures the workloads, printing as it goes, and returns the tables as markdown."""
    rows = ["| Workload | JIT ms | Bundle ms | Native ms | loki-tp ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs loki-tp | JIT vs Python | Noise ms |",
            "|---|" + "--:|" * 11]
    print("\n".join(rows))
    labels = {"jit": "`loki-cli -jit`", "interp": "`loki-cli -no-jit`", "bundle": "`loki-c` bundle",
              "native": "`loki-c -native`", "tp": "`loki-tp`", "python": "Python"}
    shaky, notes, startup = [], [], {}
    for name in names:
        net, noise, empty, why = measure(cli, compiler, transpiler, name, rounds)
        for m, t in empty.items():
            startup[m] = min(t, startup.get(m, t))
        for m, reason in why.items():
            notes.append(f"`{name}` has no time for {labels[m]}, which rejects it: {reason}")
        clear = lambda m: net[m] > 5 * noise[m] and net[m] > 5
        if not all(clear(m) for m in ("jit", "native", "tp") if m in net):
            shaky.append(name)
        ms = lambda m: "-" if m not in net else f"{net[m]:.1f}" if m in ("jit", "bundle", "native", "tp") else f"{net[m]:.0f}"
        times = lambda m: f"{net[m] / net['jit']:.1f}x" if m in net and clear("jit") and clear(m) else "-"
        rows.append(f"| {name} | " + " | ".join(ms(m) for m in ("jit", "bundle", "native", "tp", "interp", "python")) +
                    f" | {times('interp')} | {times('native')} | {times('tp')} | {times('python')} | {max(noise[m] for m in noise if m not in SLOW_ROUNDS):.1f} |")
        print(rows[-1], flush=True)
    if shaky:
        notes.append("Too close to the noise to give every ratio: " + ", ".join(shaky) +
                     ". Make the workload bigger, or run again on a quieter machine.")
    tail = [""] + [n + "\n" for n in notes]
    tail += ["## Startup", "", "The empty program: starting the process, loading and exiting. Already subtracted above.", "",
             "| Mode | ms |", "|---|--:|"]
    tail += [f"| {labels[m]} | {startup[m]:.1f} |" for m in labels if m in startup]
    print("\n".join(tail))
    return "\n".join(rows + tail) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="workloads to run (default: all; latest.md is only written for all)")
    ap.add_argument("--cli", type=Path, help="the loki-cli to measure")
    ap.add_argument("--loki-c", type=Path, help="the loki-c to measure")
    ap.add_argument("--loki-tp", type=Path, help="the loki-tp to measure")
    ap.add_argument("--rounds", type=int, default=16)
    ap.add_argument("--no-write", action="store_true", help="only print")
    args = ap.parse_args()
    if args.rounds < 4:
        ap.error("--rounds must be at least 4, or the noise can't be judged")
    cli = (args.cli or default_cli()).resolve()
    names = args.names or sorted(p.stem for p in WORK.glob("*.loki") if p.stem != "empty")

    loki_c = args.loki_c or default_loki_c()
    if not loki_c:
        print("no loki-c found: leaving out bundle and native\n")
    loki_tp = args.loki_tp or default_tool("loki-tp")
    if not loki_tp:
        print("no loki-tp found: leaving it out\n")
    with tempfile.TemporaryDirectory(prefix="loki-bench-", ignore_cleanup_errors=True) as tmp:
        compiler = Compiler(loki_c.resolve(), cli, Path(tmp)) if loki_c else None
        transpiler = Transpiler(loki_tp.resolve(), Path(tmp)) if loki_tp else None
        report = run_all(cli, compiler, transpiler, names, args.rounds)
    if args.names or args.no_write:
        return
    (HERE / "latest.md").write_text(f"""# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md). What each column is: [below](#what-the-columns-are).

- Date: {datetime.date.today()}
- Loki: {commit()}
- Python: {platform.python_version()}
- CPU: {cpu_name()}
- OS: {platform.system()} {platform.release()}
- Rounds: {args.rounds} (interpreter: {min(args.rounds, SLOW_ROUNDS['interp'])}, Python: {min(args.rounds, SLOW_ROUNDS['python'])})

Times are the best round, without process startup. "Nx" means the JIT is N times as fast, so below 1x it is slower. All modes gave the same results.

""" + report + COLUMNS, encoding="utf-8", newline="\n")
    print("wrote bench/latest.md")


if __name__ == "__main__":
    main()
