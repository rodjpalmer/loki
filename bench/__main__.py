"""The one way into everything that checks or measures Loki. Build first.

    uv run --python 3.15 --no-project bench <command> [options]

    test      the regression tests (tests/run.sh)
    features  what works in which implementation; updates features.md
    speed     the benchmarks; updates latest.md
    fuzz      the JIT against the interpreter on random programs
    postgres  loki:data against a real Postgres server, which it starts itself
    all       test, features and speed, one after the other

Options go to the script behind the command: `bench features --help`.
"""
import shutil, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def shell():
    # Not "bash": on Windows that can be WSL's, which can't run these programs.
    # Git has its own, next to git itself.
    sh = shutil.which("sh")
    if not sh and (git := shutil.which("git")):
        sh = next((p for up in Path(git).parents if (p := up / "bin" / "sh.exe").exists()), None)
    return sh or sys.exit("bench: no sh found (Git for Windows has one)")


def run(command, args):
    if command == "test":
        cmd = [shell(), HERE / "tests" / "run.sh"]
    else:
        cmd = [sys.executable, HERE / {"features": "features.py", "speed": "run.py", "fuzz": "fuzz.py", "postgres": "postgres.py"}[command]]
    return subprocess.run([*map(str, cmd), *args], cwd=HERE.parent).returncode


def main():
    command, *args = sys.argv[1:] or ["help"]
    if command == "all":
        # Not at the same time: the benchmarks need a quiet machine.
        failed = [c for c in ("test", "features", "speed") if run(c, [])]
        print("FAILED: " + ", ".join(failed) if failed else "all done")
        return 1 if failed else 0
    if command in ("test", "features", "speed", "fuzz", "postgres"):
        return run(command, args)
    print(__doc__)
    return 0 if command in ("help", "-h", "--help") else 2


sys.exit(main())
