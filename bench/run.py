"""Times every workload with the JIT, with the interpreter, compiled by loki-c (as
a bundle and with -native) and in Python, checks that all give the same result,
and writes latest.md. See README.md.

    uv run --python 3.15 --no-project bench/run.py [--rounds N] [--no-write] [name ...]
"""
import argparse, datetime, os, platform, re, statistics, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WORK = HERE / "workloads"
PYTHON_ROUNDS = 2  # it is slow, and only the yardstick


def default_cli():
    for p in ("loki-cli.exe", "bin/loki-cli", "loki-cli"):
        if (ROOT / p).exists():
            return ROOT / p
    sys.exit("bench: no loki-cli found, build it first or pass --cli")


def default_loki_c():
    for p in ("loki-c.exe", "bin/loki-c", "loki-c"):
        if (ROOT / p).exists():
            return ROOT / p
    return None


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


def measure(cli, compiler, name, rounds):
    """One run of each per round, in turn, so that a busy spell hits them all."""
    script, twin = WORK / f"{name}.loki", WORK / f"{name}.py"
    modes = {
        "jit": ([cli, "-jit", script], [cli, "-jit", WORK / "empty.loki"], rounds),
        "interp": ([cli, "-no-jit", script], [cli, "-no-jit", WORK / "empty.loki"], rounds),
    }
    printed, codes, why = {}, {}, None
    if compiler:
        modes["bundle"] = ([compiler.bundle(name)], [compiler.bundle_empty], rounds)
        exe, result, why = compiler.native(name)
        if exe:
            modes["native"] = ([exe], [compiler.native_empty], rounds)
            printed["native"] = result
            codes["native"] = int(result) & (0xffffffff if os.name == "nt" else 0xff)
    if twin.exists():
        modes["python"] = ([sys.executable, twin], [sys.executable, WORK / "empty.py"], min(rounds, PYTHON_ROUNDS))
    full = {m: [] for m in modes}
    empty = {m: [] for m in modes}
    for r in range(rounds):
        for m, (cmd, base, n) in modes.items():
            if r >= n:
                continue
            empty[m].append(timed(base)[0])
            t, out = timed(cmd, codes.get(m, 0))
            full[m].append(t)
            printed.setdefault(m, out)
    if len(set(printed.values())) != 1:
        sys.exit(f"bench: {name} gives different results: {printed}")
    net = {m: min(full[m]) - min(empty[m]) for m in modes}
    # How far startup alone wanders. A time not well above this means nothing.
    noise = max(statistics.median(empty[m]) - min(empty[m]) for m in modes if m != "python")
    return net, noise, {m: min(empty[m]) for m in modes}, why


def run_all(cli, compiler, names, rounds):
    """Measures the workloads, printing as it goes, and returns the tables as markdown."""
    rows = ["| Workload | JIT ms | Bundle ms | Native ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs native | JIT vs Python | Startup noise ms |",
            "|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|"]
    print("\n".join(rows))
    shaky, notes, startup = [], [], {}
    for name in names:
        net, noise, empty, why = measure(cli, compiler, name, rounds)
        for m, t in empty.items():
            startup[m] = min(t, startup.get(m, t))
        if why:
            notes.append(f"`{name}` has no native time, because `loki-c -native` rejects it: {why}")
        clear = lambda t: t > 5 * noise and t > 5
        if not all(clear(net[m]) for m in ("jit", "native") if m in net):
            shaky.append(name)
        ms = lambda m: "-" if m not in net else f"{net[m]:.1f}" if m in ("jit", "bundle", "native") else f"{net[m]:.0f}"
        times = lambda m: f"{net[m] / net['jit']:.1f}x" if m in net and clear(net["jit"]) and clear(net[m]) else "-"
        rows.append(f"| {name} | " + " | ".join(ms(m) for m in ("jit", "bundle", "native", "interp", "python")) +
                    f" | {times('interp')} | {times('native')} | {times('python')} | {noise:.1f} |")
        print(rows[-1], flush=True)
    if shaky:
        notes.append("Too close to the startup noise to give every ratio: " + ", ".join(shaky) +
                     ". Make the workload bigger, or run again on a quieter machine.")
    labels = {"jit": "`loki-cli -jit`", "interp": "`loki-cli -no-jit`", "bundle": "`loki-c` bundle",
              "native": "`loki-c -native`", "python": "Python"}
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
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--no-write", action="store_true", help="only print")
    args = ap.parse_args()
    cli = (args.cli or default_cli()).resolve()
    names = args.names or sorted(p.stem for p in WORK.glob("*.loki") if p.stem != "empty")

    loki_c = args.loki_c or default_loki_c()
    if not loki_c:
        print("no loki-c found: leaving out bundle and native\n")
    with tempfile.TemporaryDirectory(prefix="loki-bench-", ignore_cleanup_errors=True) as tmp:
        compiler = Compiler(loki_c.resolve(), cli, Path(tmp)) if loki_c else None
        report = run_all(cli, compiler, names, args.rounds)
    if args.names or args.no_write:
        return
    (HERE / "latest.md").write_text(f"""# Latest results

Written by `bench/run.py`; don't edit. How it is measured: [README.md](README.md).

- Date: {datetime.date.today()}
- Loki: {commit()}
- Python: {platform.python_version()}
- CPU: {cpu_name()}
- OS: {platform.system()} {platform.release()}
- Rounds: {args.rounds} (Python: {min(args.rounds, PYTHON_ROUNDS)})

Times are the best round, without process startup. "Nx" means the JIT is N times as fast. All modes gave the same results.

""" + report, encoding="utf-8", newline="\n")
    print("wrote bench/latest.md")


if __name__ == "__main__":
    main()
