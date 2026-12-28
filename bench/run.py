"""Times every workload with the JIT, with the interpreter and in Python, checks
that all three print the same, and writes latest.md. See README.md.

    uv run --python 3.15 --no-project bench/run.py [--rounds N] [--no-write] [name ...]
"""
import argparse, datetime, os, platform, statistics, subprocess, sys, time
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


def timed(cmd):
    t = time.perf_counter()
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, cwd=ROOT)
    t = time.perf_counter() - t
    if r.returncode != 0:
        sys.exit(f"bench: {cmd} failed\n{r.stdout}{r.stderr}")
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


def measure(cli, name, rounds):
    """One run of each per round, in turn, so that a busy spell hits them all."""
    script, twin = WORK / f"{name}.loki", WORK / f"{name}.py"
    modes = {
        "jit": ([cli, "-jit", script], [cli, "-jit", WORK / "empty.loki"], rounds),
        "interp": ([cli, "-no-jit", script], [cli, "-no-jit", WORK / "empty.loki"], rounds),
    }
    if twin.exists():
        modes["python"] = ([sys.executable, twin], [sys.executable, WORK / "empty.py"], min(rounds, PYTHON_ROUNDS))
    full = {m: [] for m in modes}
    empty = {m: [] for m in modes}
    printed = {}
    for r in range(rounds):
        for m, (cmd, base, n) in modes.items():
            if r >= n:
                continue
            empty[m].append(timed(base)[0])
            t, out = timed(cmd)
            full[m].append(t)
            printed[m] = out
    if len(set(printed.values())) != 1:
        sys.exit(f"bench: {name} gives different results: {printed}")
    net = {m: min(full[m]) - min(empty[m]) for m in modes}
    # How far startup alone wanders. A time not well above this means nothing.
    noise = max(statistics.median(empty[m]) - min(empty[m]) for m in ("jit", "interp"))
    return net, noise


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="workloads to run (default: all; latest.md is only written for all)")
    ap.add_argument("--cli", type=Path, help="the loki-cli to measure")
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--no-write", action="store_true", help="only print")
    args = ap.parse_args()
    cli = (args.cli or default_cli()).resolve()
    names = args.names or sorted(p.stem for p in WORK.glob("*.loki") if p.stem != "empty")

    rows = ["| Workload | JIT ms | Interpreter ms | Python ms | JIT vs interpreter | JIT vs Python | Startup noise ms |",
            "|---|--:|--:|--:|--:|--:|--:|"]
    print("\n".join(rows))
    shaky = []
    for name in names:
        net, noise = measure(cli, name, args.rounds)
        jit, interp, py = net["jit"], net["interp"], net.get("python")
        ok = jit > 5 * noise and jit > 5
        if not ok:
            shaky.append(name)
        times = lambda x: f"{x / jit:.1f}x" if ok else "-"
        rows.append(f"| {name} | {jit:.1f} | {interp:.0f} | {f'{py:.0f}' if py else '-'} | {times(interp)} | "
                    f"{times(py) if py else '-'} | {noise:.1f} |")
        print(rows[-1], flush=True)
    note = ""
    if shaky:
        note = ("\nThe JIT time is too close to the startup noise to give a ratio: " + ", ".join(shaky) +
                ". Make the workload bigger, or run again on a quieter machine.\n")
        print(note)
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

Times are the best round, without process startup. All modes printed the same results.

""" + "\n".join(rows) + "\n" + note, encoding="utf-8", newline="\n")
    print("wrote bench/latest.md")


if __name__ == "__main__":
    main()
