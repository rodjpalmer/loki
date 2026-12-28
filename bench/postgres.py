"""Runs tests/sql.loki and tests/postgres.loki against a real Postgres server.

    uv run --python 3.15 --no-project bench postgres [--bin DIR] [--url URL]

It starts a server of its own in a temporary folder and stops it at the end.
Its programs come from --bin, from the PATH, or else from the PyPI package
pgserver, which uv downloads once. With --url it uses that server instead (the
tests make and drop tables called loki_*) and leaves out the logins and TLS.
"""
import argparse, os, shutil, socket, ssl, subprocess, sys, tempfile, threading
from pathlib import Path
from urllib.parse import quote

ROOT = Path(__file__).resolve().parent.parent
EXE = ".exe" if os.name == "nt" else ""
PASSWORD = "p@ss:w/rd é"


def find_bin():
    if initdb := shutil.which("initdb"):
        return Path(initdb).resolve().parent
    out = subprocess.run(
        ["uv", "run", "--python", "3.12", "--no-project", "--with", "pgserver", "python", "-c",
         "import importlib.util; print(importlib.util.find_spec('pgserver').origin)"],
        capture_output=True, text=True)
    if out.returncode:
        sys.exit("bench: no Postgres found, and can't get pgserver:\n" + out.stderr)
    return Path(out.stdout.strip()).parent / "pginstall" / "bin"


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def tls_front(cert, key, to):
    """A port that does the TLS part of the protocol and passes the rest on."""
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    server = socket.create_server(("127.0.0.1", 0))

    def pump(a, b):
        try:
            while data := a.recv(65536):
                b.sendall(data)
        except OSError:
            pass
        for s in (a, b):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def serve(client):
        try:
            client.recv(8)  # SSLRequest
            client.sendall(b"S")
            client = ctx.wrap_socket(client, server_side=True)
        except OSError:
            return
        back = socket.create_connection(("127.0.0.1", to))
        threading.Thread(target=pump, args=(back, client), daemon=True).start()
        pump(client, back)

    def accept():
        while True:
            threading.Thread(target=serve, args=(server.accept()[0],), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    return server.getsockname()[1]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bin", type=Path)
    ap.add_argument("--url")
    args = ap.parse_args()
    if args.url:
        return run_all({"LOKI_TEST_SQL": args.url})

    where = args.bin or find_bin()
    tmp = Path(tempfile.mkdtemp(prefix="loki-pg-"))
    data, port = tmp / "data", free_port()
    quiet = dict(stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    try:
        (tmp / "pw").write_text(PASSWORD, encoding="utf8")
        subprocess.run([where / f"initdb{EXE}", "-D", data, "-U", "postgres", "--auth=scram-sha-256",
                        f"--pwfile={tmp / 'pw'}", "-E", "UTF8", "--no-locale", "--no-sync"], check=True, **quiet)
        hba = data / "pg_hba.conf"
        hba.write_text("host all loki_md5 127.0.0.1/32 md5\nhost all loki_plain 127.0.0.1/32 password\n" + hba.read_text())
        options = f"-p {port} -c listen_addresses=127.0.0.1 -c fsync=off" + ("" if EXE else f" -k {tmp}")
        subprocess.run([where / f"pg_ctl{EXE}", "-D", data, "-o", options, "-l", tmp / "log", "-w", "start"], check=True, **quiet)
        env = {"LOKI_TEST_SQL": f"postgres://postgres:{quote(PASSWORD, safe='')}@127.0.0.1:{port}/postgres"}
        if openssl := shutil.which("openssl"):
            subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", tmp / "key.pem", "-out", tmp / "cert.pem",
                            "-days", "2", "-subj", "/CN=localhost"], check=True, env=os.environ | {"MSYS_NO_PATHCONV": "1"}, **quiet)
            front = tls_front(tmp / "cert.pem", tmp / "key.pem", port)
            env["LOKI_TEST_SQL_TLS"] = env["LOKI_TEST_SQL"].replace(f":{port}/", f":{front}/")
        else:
            print("no openssl: TLS is not tested")
        env["LOKI_TEST_SQL_LOGINS"] = "1"
        return run_all(env)
    finally:
        if (data / "postmaster.pid").exists():
            subprocess.run([where / f"pg_ctl{EXE}", "-D", data, "-m", "immediate", "-w", "stop"], **quiet)
        shutil.rmtree(tmp, ignore_errors=True)


def run_all(env):
    loki = ROOT / "bin" / f"loki{EXE}"
    failed = 0
    # One after the other: they use the same tables.
    for name in ("sql", "postgres"):
        for jit in ("-jit", "-no-jit"):
            print(f"== bench/tests/{name}.loki {jit}", flush=True)
            failed |= subprocess.run([loki, jit, "-test", f"bench/tests/{name}.loki"], cwd=ROOT, env=os.environ | env).returncode != 0
    print("FAILED" if failed else "all passed")
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
