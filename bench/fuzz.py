"""Runs random programs with -jit and -no-jit and compares everything they print:
results, errors, line numbers and tracebacks. With --native it compares
`loki-c -native -run` with the interpreter instead, also on programs that use
more than numbers (fuzz_values.py). See README.md.

    uv run --python 3.15 --no-project bench/fuzz.py [--native] [--seconds N] [--workers N] [--seed N]
"""
import argparse, random, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from fuzz_values import Values

INTS=[0,1,-1,2,3,5,7,8,10,16,63,64,100,255,256,-128,1000,65536,2147483647,-2147483648,4294967296,9007199254740993,-9223372036854775807]
FL=['0.0','1.0','-1.0','0.5','2.0','3.25','1000000.0','0.1','-7.75','123456789.125']

class G:
    """Writes a random program of numeric functions, each called from main()."""
    def __init__(s,r,native=False): s.r=r; s.funcs=[]; s.native=native
    def pick(s,t,env):
        v=[n for n,ty,_ in env if ty==t]
        return s.r.choice(v) if v else None
    def e(s,t,env,d):
        r=s.r
        if d<=0 or r.random()<.15:
            v=s.pick(t,env)
            if v and r.random()<.75: return v
            if t=='int': x=r.choice(INTS); return f'({x})' if x<0 else str(x)
            if t=='float':
                x=r.choice(FL); return f'({x})' if x[0]=='-' else x
            if t=='bool': return r.choice(['true','false'])
            return f'{t}({r.randrange(0,300)})'
        c=r.random(); E=lambda ty:s.e(ty,env,d-1)
        fs=[f for f in s.funcs if f[1]==t]
        if fs and c<.12:
            f=r.choice(fs); return f"{f[0]}({', '.join(E(p) for p in f[2])})"
        if c<.2: return f"({E('bool')} ? {E(t)} : {E(t)})"
        if t=='int':
            if r.random()<.08:
                f=r.choice(['imin','imax','iabs'])
                return f"{f}({', '.join(E('int') for _ in range(1 if f=='iabs' else 2))})"
            k=r.random()
            if k<.6: return f"({E('int')} {r.choice(['+','-','*','+','-','*','&','|','^'])} {E('int')})"
            if k<.68: return f"({E('int')} {r.choice('/%')} ({r.choice([1,2,3,7,8,10,64,-1,-3,1024])}))"
            if k<.74: return f"({E('int')} {r.choice('/%')} ({E('int')} | 1))"
            if k<.75: return f"({E('int')} / {E('int')})"
            if k<.82: return f"({E('int')} {r.choice(['<<','>>'])} {E('int')})"
            if k<.87: return f"(-{E('int')})"
            if k<.90: return f"(~{E('int')})"
            if k<.94: return f"int({E('float')})"
            return f"int({E(r.choice(['u8','i32','i16','u32','bool']))})"
        if t=='float':
            if r.random()<.25:
                f=r.choice(['%','%','min','max','clamp','sign'])
                if f=='%': return f"({E('float')} % {E('float')})"
                return f"{f}({', '.join(E('float') for _ in range({'sign':1,'clamp':3}.get(f,2)))})"
            k=r.random()
            if k<.7: return f"({E('float')} {r.choice('+-*/')} {E('float')})"
            if k<.8: return f"float({E('int')})"
            if k<.88: return f"(-{E('float')})"
            return f"{r.choice(['sqrt','abs'])}({E('float')})"
        if t=='bool':
            k=r.random()
            if k<.35: return f"({E('int')} {r.choice(['<','<=','>','>=','==','!='])} {E('int')})"
            if k<.6: return f"({E('float')} {r.choice(['<','<=','>','>=','==','!='])} {E('float')})"
            if k<.85: return f"({E('bool')} {r.choice(['&&','||'])} {E('bool')})"
            if k<.93: return f"(!{E('bool')})"
            return f"({E('bool')} {r.choice(['==','!='])} {E('bool')})"
        k=r.random()
        if k<.6: return f"{t}({E('int')})"
        return f"{t}({E(t)} {r.choice('+-*')} {E(t)})"
    def block(s,env,d,ind,loops,ret,inloop=False):
        r=s.r; env=list(env); o=[]; p='    '*ind
        for _ in range(r.randint(1,4)):
            k=r.random(); muts=[(n,t) for n,t,m in env if m]
            if k<.3 or not muts:
                t=r.choice(['int','int','float','float','bool','u8','i32','u32','i16']); s.n+=1; n=f'v{s.n}'
                o.append(f'{p}{t} {n} = {s.e(t,env,3)};'); env.append((n,t,True))
            elif k<.6:
                n,t=r.choice(muts)
                if t in('int','float') and r.random()<.5: o.append(f"{p}{n} {r.choice(['+=','-=','*='])} {s.e(t,env,2)};")
                elif t=='int' and r.random()<.3: o.append(f"{p}{n}{r.choice(['++','--'])};")
                else: o.append(f'{p}{n} = {s.e(t,env,3)};')
            elif k<.75 and d:
                o.append(f"{p}if ({s.e('bool',env,3)}) {{"); o+=s.block(env,d-1,ind+1,loops,ret,inloop)
                if r.random()<.5: o.append(p+'} else {'); o+=s.block(env,d-1,ind+1,loops,ret,inloop)
                o.append(p+'}')
            elif k<.92 and d and loops:
                s.n+=1;i=f'i{s.n}'; N=r.randint(1,6)
                w=r.random()
                if w<.5: o.append(f'{p}for (int {i} = 0; {i} < {N}; {i}++) {{')
                elif w<.75: o.append(f'{p}for (int {i} : 0..{N}) {{')
                else: o.append(f'{p}int {i} = 0;\n{p}while ({i} < {N} && {s.e("bool",env,1)}) {{\n{p}    {i}++;')
                o+=s.block(env+[(i,'int',False)],d-1,ind+1,loops-1,ret,True); o.append(p+'}')
            elif k<.96 and inloop: o.append(f"{p}if ({s.e('bool',env,2)}) {r.choice(['break','continue'])};")
            elif k<.98: o.append(f"{p}if ({s.e('bool',env,2)}) return {s.e(ret,env,2)};")
        return o
    def prog(s):
        r=s.r; o=['int gi = 12345;','float gf = 2.5;','bool gb = true;','u8 gu = u8(200);']
        G0=[('gi','int',False),('gf','float',False),('gb','bool',False),('gu','u8',False)]
        for f in range(r.randint(3,6)):
            if r.random()<.15: # no params, no locals: only globals to go by
                ret=r.choice(['int','float','bool']); E=lambda t,d:s.e(t,G0,d)
                o.append(f"{ret} f{f}() {{\n    while ({E('bool',2)}) {{ if ({E('bool',2)}) return {E(ret,2)}; if (gi > 0) break; }}\n    if ({E('bool',3)}) return {E(ret,2)};\n    return {E(ret,4)};\n}}")
                s.funcs.append((f'f{f}',ret,[])); continue
            s.n=0; ps=[r.choice(['int','int','float','float','bool','u8','i32']) for _ in range(r.choice([0,1,2,2,3,4,7,9]))]
            ret=r.choice(['int','int','float','bool','u8','i32'])
            env=G0+[(f'a{i}',t,True) for i,t in enumerate(ps)]
            o.append(f"{ret} f{f}({', '.join(f'{t} a{i}' for i,t in enumerate(ps))}) {{"); o+=s.block(env,3,1,2,ret); o+=s.block(env,2,1,1,ret)
            o.append(f'    return {s.e(ret,env,4)};\n}}'); s.funcs.append((f'f{f}',ret,ps))
        if s.native: # it can't print: main() returns a mix of all results
            o.append('int main() {\n    int h = 0;')
            for n,ret,ps in s.funcs:
                for _ in range(4): o.append(f"    h = h * 31 + int({n}({', '.join(s.e(p,[],0) for p in ps)}));")
            o.append('    return h;\n}'); return '\n'.join(o)
        o.append('void main() {')
        for n,ret,ps in s.funcs:
            for _ in range(4): o.append(f"    print(\"{n}\", {n}({', '.join(s.e(p,[],0) for p in ps)}));")
        o.append('}'); return '\n'.join(o)


def program(seed, native=False):
    if native and seed % 2:
        return Values(random.Random(seed)).program()
    return G(random.Random(seed), native).prog()


def run(cli, flag, path):
    try:
        r = subprocess.run([str(cli), flag, str(path)], capture_output=True, timeout=10)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        return "timeout", b"", b""


def compare_jit(cli, seed, path):
    path.write_text(program(seed))
    return run(cli, "-no-jit", path), run(cli, "-jit", path)


def compare_native(cli, loki_c, seed, path):
    """In programs with only numbers main() returns the result: they go through the kind
    of -native that has no runtime. The runner doesn't show it, so it gets a main() that
    prints it. Of an error only the first line counts, as that kind has no traceback."""
    source = program(seed, native=True)
    path.write_text(source, encoding="utf-8")
    if seed % 2:
        def native_run():
            try:
                r = subprocess.run([str(loki_c), "-native", "-run", str(path)], capture_output=True, timeout=10)
                return r.returncode, r.stdout, r.stderr
            except subprocess.TimeoutExpired:
                return "timeout", b"", b""
        return run(cli, "-no-jit", path), native_run()
    try:
        r = subprocess.run([str(loki_c), "-native", "-run", str(path)], capture_output=True, timeout=10)
        native = r.returncode, r.stdout, r.stderr.split(b"\n")[0].strip()
    except subprocess.TimeoutExpired:
        native = "timeout", b"", b""
    path.write_text(source.replace("int main()", "int result()") + "\nvoid main() { print(result()); }\n")
    code, out, err = run(cli, "-no-jit", path)
    return (code, out, err.split(b"\n")[0].strip().replace(b"in result()", b"in main()")), native


def worker(cli, loki_c, first, until, out):
    ran = results = errors = 0
    bad = []
    seed = first
    path = out / f"w{first}.loki"
    while time.time() < until and len(bad) < 5:
        interp, other = compare_native(cli, loki_c, seed, path) if loki_c else compare_jit(cli, seed, path)
        ran += 1
        results += interp[1].count(b"\n")
        errors += interp[0] != 0
        if interp != other:
            (out / f"bad{seed}.loki").write_text(program(seed, bool(loki_c)), encoding="utf-8")
            bad.append(seed)
        seed += 1
    return ran, results, errors, bad


def main():
    from run import default_cli, default_loki_c
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cli", type=Path)
    ap.add_argument("--native", action="store_true", help="test loki-c -native instead of the JIT")
    ap.add_argument("--loki-c", type=Path)
    ap.add_argument("--seconds", type=float, default=30)
    ap.add_argument("--workers", type=int, default=3)
    ap.add_argument("--seed", type=int, default=random.randrange(10**6), help="the same seed gives the same programs")
    args = ap.parse_args()
    cli = (args.cli or default_cli()).resolve()
    loki_c = None
    if args.native:
        loki_c = args.loki_c or default_loki_c()
        if not loki_c:
            sys.exit("fuzz: no loki-c found, build it first or pass --loki-c")
        loki_c = loki_c.resolve()
    out = Path(tempfile.mkdtemp(prefix="loki-fuzz-"))
    until = time.time() + args.seconds
    with ThreadPoolExecutor(args.workers) as ex:
        done = list(ex.map(lambda w: worker(cli, loki_c, args.seed + w * 10**7, until, out), range(args.workers)))
    ran, results, errors = (sum(d[i] for d in done) for i in range(3))
    bad = [s for d in done for s in d[3]]
    print(f"seed {args.seed}: {ran} programs, {results} results, {errors} ended in an error, {len(bad)} mismatches")
    for s in bad:
        print("  differs:", out / f"bad{s}.loki")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
