"""Random programs that use everything that isn't a plain number: strings, slices,
structs, classes, maps, closures, interfaces, `Any`, errors and defer. fuzz.py runs them.
They are for finding values that are released too early, too often or never.
"""
PRELUDE = '''interface Shape { int area(); string tag; }
struct Small { i32 x; f32 y; }
struct Wide { i32 a; float b; u8[4] c; Small s; }
struct Mix { string s; int n; int[] xs; Small p; }
class Node { int v; string s; Node next; int[] xs; Mix m; Any any; fn(int) -> int f; int twice() { return v * 2; } Node me() { return this; } }
class Box { string tag; int w; int area() { return w * w; } }
class Tri { string tag; Mix m; int area() { return m.n + m.xs.len; } }
struct Dot { string tag; int area() { return tag.len; } }
enum Color { Red, Green, Blue }
int gi = 3; string gs = "global"; int[] gxs = [4, 5, 6]; Mix gm = Mix{"gm", 1, [7], Small{1, 2}};
Node gn = Node{9, "gn", null, [1, 2], Mix{"in", 2, [], Small{}}, "any", null}; Any ga = "ga"; map[string]int gmap = {"g": 1};
int at(int[] xs, int i) { return xs.len == 0 ? -1 : xs[(i % xs.len + xs.len) % xs.len]; }
string cut(string s) { return s.len > 40 ? s[0:40] : s; }
string name(Any x) { switch (x) { case int i: return "int " + string(i); case string s: return cut(s); case Mix m: return m.s; case Node n: return n.s; case Shape s: return s.tag; case Small p: return "small"; default: return "?"; } }
int! check(int n, string s) { if (n % 3 == 0) return error(.Failed, "bad " + s); return n + s.len; }
Mix! mixed(int n, string s) { if (n % 4 == 0) return error(.Invalid, s); return Mix{s, n, [n, n], Small{i32(n), 1}}; }
string! word(int n) { int v = try check(n, "w"); if (v > 100) return error(.NotFound, "big"); return "w" + string(v); }
'''

VALUE = {'int', 'float', 'bool', 'string', 'Small', 'Wide', 'Mix', 'int[]', 'string[]', 'Small[]', 'Mix[]', 'map[string]int', 'Color', 'float[3]', 'string[2]'}
TYPES = ['int', 'int', 'float', 'bool', 'string', 'string', 'string', 'Small', 'Wide', 'Mix', 'Mix', 'Node', 'Node', 'Shape', 'Any', 'Any',
         'int[]', 'int[]', 'string[]', 'Small[]', 'Mix[]', 'Node[]', 'Any[]', 'Shape[]', 'map[string]int', 'map[int]Mix', 'fn(int) -> int', 'Color',
         'float[3]', 'string[2]', 'int[][]']
WORDS = ['""', '"a"', '"bc"', '"héé"', '"long enough text"', '"key"', '"x y"']
GLOBALS = [('gi', 'int'), ('gs', 'string'), ('gxs', 'int[]'), ('gm', 'Mix'), ('gn', 'Node'), ('ga', 'Any'), ('gmap', 'map[string]int')]
FIELDS = {'Small': [('x', 'i32'), ('y', 'f32')], 'Wide': [('b', 'float'), ('s', 'Small')],
          'Mix': [('s', 'string'), ('n', 'int'), ('xs', 'int[]'), ('p', 'Small')],
          'Node': [('v', 'int'), ('s', 'string'), ('next', 'Node'), ('xs', 'int[]'), ('m', 'Mix'), ('any', 'Any'), ('f', 'fn(int) -> int')]}
WRAP = {t: 'to_' + ''.join(c if c.isalnum() else '_' for c in t) for t in
        ['Shape', 'Any', 'Node', 'int[]', 'string[]', 'Small[]', 'Mix[]', 'Node[]', 'Any[]', 'Shape[]', 'int[][]', 'map[string]int', 'map[int]Mix',
         'fn(int) -> int', 'float[3]', 'string[2]']}
PRELUDE += ''.join(f'{t} {f}({t} x) {{ return x; }}\n' for t, f in WRAP.items())
ELEM = {'int[]': 'int', 'string[]': 'string', 'Small[]': 'Small', 'Mix[]': 'Mix', 'Node[]': 'Node', 'Any[]': 'Any', 'Shape[]': 'Shape', 'int[][]': 'int[]'}


class Values:
    def __init__(self, r):
        self.r, self.n, self.funcs = r, 0, []

    def new(self):
        self.n += 1
        return f"v{self.n}"

    def small(self, env, d):
        return f"iabs({self.e('int', env, d)}) % 5"

    def var(self, t, env):
        names = [n for n, ty in env if ty == t]
        return self.r.choice(names) if names else None

    def e(self, t, env, d):
        """An expression of type t. d is how deep it may go; 2 only where t is expected."""
        x = self.expr(t, env, d)
        # A literal gets its type from where it is, or else from a parameter
        return f"{WRAP[t]}({x})" if d < 2 and t in WRAP and (x, t) not in env else x

    def expr(self, t, env, d):
        r = self.r
        E = lambda ty: self.e(ty, env, d - 1)
        v = self.var(t, env)
        if v and (d <= 0 or r.random() < .3):
            return v
        if d > 0 and r.random() < .08:
            return f"({E('bool')} ? {E(t)} : {E(t)})"
        if d > 0 and r.random() < .15:
            fs = [f for f in self.funcs if f[1] == t]
            if fs:
                f = r.choice(fs)
                return f"{f[0]}({', '.join(E(p) for p in f[2])})"
        if d > 0 and r.random() < .3:  # part of something else
            owners = [(o, f) for o, fs in FIELDS.items() for f, ty in fs if ty == t]
            if owners:
                o, f = r.choice(owners)
                # a temporary too, not only a variable
                x = E(o) if r.random() < .5 else self.var(o, env) or E(o)
                if o == 'Node' and r.random() < .95:
                    x = f"({x} ?? gn)"
                return f"{x}.{f}" if x[0] != '-' else f"({x}).{f}"
            lists = [l for l, el in ELEM.items() if el == t]
            if lists and (n := self.var(l := r.choice(lists), env)):
                if r.random() < .1:
                    return f"{n}[{self.small(env, d - 1)}]"
                return f"({n}.len > 0 ? {n}[iabs({E('int')}) % {n}.len] : {self.e(t, env, 0)})"
        k = r.random()
        if t in ELEM:
            el = ELEM[t]
            if d > 0 and k < .15 and (n := self.var(t, env)):
                return r.choice([f"{n}[{n}.len / 2:]", f"{n}[:{n}.len / 2]", f"clone({n})"])
            if d > 0 and k < .3 and el in ('int', 'string', 'Small', 'Mix'):
                x = self.new()
                src = r.choice(['int[]', 'string[]'])
                body = self.e(el, env + [(x, ELEM[src])], d - 1)
                return f"[{body} for {x} in {E(src)}]" if r.random() < .6 else f"[{body} for {x} in {E(src)} if {self.e('bool', env + [(x, ELEM[src])], d - 1)}]"
            return "[" + ", ".join(self.e(el, env, min(d - 1, 1)) for _ in range(r.randint(1, 4))) + "]"
        if t == 'int':
            if d <= 0 or k < .1: return str(r.randint(0, 9))
            if k < .4: return f"({E('int')} {r.choice('+-*')} {E('int')})"
            if k < .5: return f"{E('string')}.len" if r.random() < .5 else f"char_count({E('string')})"
            if k < .58: return f"at({E('int[]')}, {E('int')})"
            if k < .64: return f"({E('Shape')} ?? Box{{\"b\", 2}}).area()"
            if k < .70: return f"({E('Node')} ?? gn).{r.choice(['twice()', 'me().v', 'me().me().xs.len'])}"
            if k < .78: return f"(check({E('int')}, {E('string')}) catch {E('int')})"
            if k < .84: return f"{E('map[string]int')}[{E('string')}]"
            if k < .90: return f"({E('fn(int) -> int')} ?? fn(int q) -> int {{ return q; }})({E('int')})"
            if k < .95: return f"int({E('Small')}.x)"
            return f"{E(r.choice(list(ELEM)))}.len"
        if t == 'float':
            if d <= 0 or k < .3: return r.choice(['0.5', '1.0', '2.25'])
            return f"({E('float')} {r.choice('+-*')} {E('float')})" if k < .7 else f"float({E('int')})" if k < .85 else f"{E('float[3]')}[{r.randint(0, 2)}]"
        if t == 'i32': return f"i32({E('int')})"
        if t == 'f32': return f"f32({E('float')})"
        if t == 'bool':
            if d <= 0 or k < .1: return r.choice(['true', 'false'])
            if k < .3: return f"({E('int')} {r.choice(['<', '>', '==', '!='])} {E('int')})"
            if k < .45: return f"({E('string')} {r.choice(['<', '==', '!='])} {E('string')})"
            if k < .55: return f"({E('Node')} {r.choice(['==', '!='])} {r.choice(['null', 'gn', E('Node')])})"
            if k < .65: return f"({E('Any')} is {r.choice(['int', 'string', 'Mix', 'Node', 'Shape', 'Small'])})"
            if k < .75: return f"({E('Mix')} == {E('Mix')})" if r.random() < .5 else f"({E('Small')} == {E('Small')})"
            if k < .85: return f"{E('map[string]int')}.has({E('string')})"
            return f"({E('bool')} {r.choice(['&&', '||'])} {E('bool')})"
        if t == 'string':
            if d <= 0 or k < .15: return r.choice(WORDS)
            if k < .45: return f"cut({E('string')} + {E('string')})"
            if k < .55: return f"string({E('int')})"
            if k < .65: return f"name({E('Any')})"
            if k < .72: return f"({E('Shape')} ?? Box{{\"bb\", 1}}).tag"
            if k < .80: return f"(word({E('int')}) catch {E('string')})"
            if k < .86: return f"cut(string({E(r.choice(['Small', 'Wide', 'Mix', 'int[]', 'Color', 'float[3]', 'string[2]', 'string[]']))}))"
            if k < .92: return f"{E('string[2]')}[{r.randint(0, 1)}]"
            return f"{r.choice(['upper', 'reverse'])}({E('string')})"
        if t == 'Small': return f"Small{{i32({E('int')}), f32({r.randint(0, 5)})}}"
        if t == 'Wide': return f"Wide{{ .a = i32({E('int')}), .b = {E('float')}, .s = {E('Small')} }}"
        if t == 'Mix':
            if d > 0 and k < .3: return f"(mixed({E('int')}, {E('string')}) catch {E('Mix')})"
            if d > 0 and k < .4: return f"{E('map[int]Mix')}[{E('int')}]"
            return f"Mix{{{E('string')}, {E('int')}, {E('int[]') if d > 0 else '[]'}, {E('Small')}}}"
        if t == 'Node':
            if d <= 0: return r.choice(['null', 'gn'])
            if k < .1: return 'null'
            if k < .25: return f"({E('Node')} ?? gn).me()"
            return f"Node{{{E('int')}, {E('string')}, {E('Node')}, {E('int[]')}, {E('Mix')}, {E('Any')}, {E('fn(int) -> int')}}}"
        if t == 'Shape':
            if d <= 0: return 'null' if k < .3 else f'Box{{"bx", {r.randint(0, 5)}}}'
            return r.choice([lambda: f"Box{{{E('string')}, {E('int')}}}", lambda: f"Tri{{{E('string')}, {E('Mix')}}}", lambda: f"Dot{{{E('string')}}}"])()
        if t == 'Any':
            return self.e(r.choice(['int', 'string', 'float', 'bool', 'Mix', 'Node', 'Small', 'Wide', 'Shape', 'int[]']), env, d - 1)
        if t == 'Color': return f"Color.{r.choice(['Red', 'Green', 'Blue'])}"
        if t == 'map[string]int':
            return "{" + ", ".join(f"{w}: {self.e('int', env, min(d - 1, 1))}" for w in r.sample(WORDS, r.randint(1, 3))) + "}"
        if t == 'map[int]Mix':
            return "{" + ", ".join(f"{i}: {self.e('Mix', env, min(d - 1, 1))}" for i in range(r.randint(1, 3))) + "}"
        if t == 'fn(int) -> int':
            if k < .1: return 'null'
            if d > 0 and k < .3: return f"({E('Node')} ?? gn).f"
            q = self.new()
            return f"fn(int {q}) -> int {{ return {self.e('int', env + [(q, 'int')], min(d - 1, 2))}; }}"
        if t == 'float[3]': return f"float[3]{{{E('float')}, {E('float')}, {E('float')}}}"
        if t == 'string[2]': return f"string[2]{{{E('string')}, {E('string')}}}"
        raise ValueError(t)

    def show(self, x, t):
        """An expression that is safe to print: objects can refer to themselves."""
        if t in ('Node', 'Shape', 'Any'): return f"name({x})"
        if t == 'fn(int) -> int': return f"{x} == null"
        if t in ('Node[]', 'Any[]', 'Shape[]'): return f"{x}.len"
        return x

    def block(self, env, d, ind, ret, loop=False):
        r = self.r
        env, o, p = list(env), [], '    ' * ind
        for _ in range(r.randint(1, 4)):
            k = r.random()
            if k < .28:
                t, n = r.choice(TYPES), self.new()
                o.append(f"{p}{t} {n} = {self.e(t, env, 2)};" if t not in ('float[3]', 'string[2]') or r.random() < .5 else f"{p}{t} {n};")
                env.append((n, t))
            elif k < .42:
                n, t = r.choice([v for v in env])
                if n[0] == 'c': continue  # a captured or loop variable
                o.append(f"{p}{n} = {self.e(t, env, 2)};")
            elif k < .56:  # part of a variable
                n, t = r.choice(env)
                if n[0] == 'c': continue
                if t in FIELDS:
                    f, ft = r.choice(FIELDS[t])
                    guard = f"if ({n} != null) " if t == 'Node' and r.random() < .95 else ""
                    if t in ('Mix', 'Node') and r.random() < .4:
                        f, ft = r.choice([('p.x', 'i32'), ('xs', 'int[]')] if t == 'Mix' else [('m.s', 'string'), ('m.p.y', 'f32'), ('m.xs', 'int[]')])
                    o.append(f"{p}{guard}{n}.{f} = {self.e(ft, env, 2)};")
                elif t in ELEM:
                    c = r.random()
                    if c < .4: o.append(f"{p}if ({n}.len < 20) {n}.push({self.e(ELEM[t], env, 2)});")
                    elif c < .5: o.append(f"{p}if ({n}.len > 0) print({self.show(f'{n}.pop()', ELEM[t])});")
                    elif c < .6: o.append(f"{p}if ({n}.len > 1) {n}.remove(1);")
                    elif c < .7 and ELEM[t] in ('Small', 'Mix'):
                        f, ft = r.choice(FIELDS[ELEM[t]])
                        o.append(f"{p}if ({n}.len > 0) {n}[0].{f} = {self.e(ft, env, 1)};")
                    else: o.append(f"{p}if ({n}.len > 0) {n}[iabs({self.e('int', env, 1)}) % {n}.len] = {self.e(ELEM[t], env, 2)};")
                elif t == 'map[string]int':
                    o.append(r.choice([f"{p}{n}[{self.e('string', env, 1)}] = {self.e('int', env, 2)};", f"{p}{n}[{self.e('string', env, 1)}] += 1;", f"{p}{n}.remove({self.e('string', env, 1)});"]))
                elif t == 'map[int]Mix':
                    o.append(f"{p}{n}[{self.small(env, 1)}] = {self.e('Mix', env, 2)};")
                elif t == 'string': o.append(f"{p}{n} = cut({n} + {self.e('string', env, 1)});")
                elif t in ('float[3]', 'string[2]'):
                    o.append(f"{p}{n}[{r.randint(0, 1)}] = {self.e(t[:t.index('[')], env, 2)};")
                elif t == 'int': o.append(f"{p}{n} {r.choice(['+=', '-='])} {self.e('int', env, 2)};")
            elif k < .66:
                t = r.choice(TYPES)
                x = self.e(t, env, 1)
                o.append(f"{p}print({self.show(x if t != 'fn(int) -> int' else f'({x})', t)});")
            elif k < .76 and d:
                o += [f"{p}if ({self.e('bool', env, 2)}) {{", *self.block(env, d - 1, ind + 1, ret, loop), p + "}"]
                if r.random() < .5:
                    o[-1] += " else {"
                    o += [*self.block(env, d - 1, ind + 1, ret, loop), p + "}"]
            elif k < .90 and d:
                c, i, b = 'c' + self.new(), 'c' + self.new(), r.random()
                if b < .25: head, more = f"for (int {c} = 0; {c} < {r.randint(1, 5)}; {c}++)", [(c, 'int')]
                elif b < .7:
                    t = r.choice(list(ELEM))
                    head, more = f"for ({ELEM[t]} {c} : clone({self.e(t, env, 1)}))" if ELEM[t] in VALUE else f"for ({ELEM[t]} {c} : {self.e(t, [], 1)})", [(c, ELEM[t])]
                elif b < .85: head, more = f"for (string {c}, int {i} : {self.e('map[string]int', [], 1)})", [(c, 'string'), (i, 'int')]
                else: head, more = f"for (int {i}, string {c} : {self.e('string[]', [], 1)})", [(c, 'string'), (i, 'int')]
                o += [f"{p}{head} {{", *self.block(env + more, d - 1, ind + 1, ret, True), p + "}"]
            elif k < .93 and loop: o.append(f"{p}if ({self.e('bool', env, 1)}) {r.choice(['break', 'continue'])};")
            elif k < .95: o.append(f"{p}if ({self.e('bool', env, 1)}) return {self.e(ret, env, 2)};")
            elif k < .97: o.append(f"{p}defer print(\"deferred\", {self.e('string', env, 1)});")
            else: o.append(f"{p}check({self.e('int', env, 1)}, {self.e('string', env, 1)}) catch (e) {{ print(e.message); 0; }};")
        return o

    def program(self):
        r, out = self.r, [PRELUDE]
        for f in range(r.randint(3, 6)):
            params = [r.choice(TYPES) for _ in range(r.choice([0, 1, 2, 3, 3, 4, 8]))]
            ret = r.choice(TYPES)
            env = GLOBALS + [(f"a{i}", t) for i, t in enumerate(params)]
            out.append(f"{ret} f{f}({', '.join(f'{t} a{i}' for i, t in enumerate(params))}) {{")
            out += [*self.block(env, 3, 1, ret), *self.block(env, 2, 1, ret), f"    return {self.e(ret, env, 2)};", "}"]
            self.funcs.append((f"f{f}", ret, params))
        funcs, self.funcs = self.funcs, []
        out.append("void main() {")
        for n, ret, params in funcs:
            for _ in range(3):
                x = f"{n}({', '.join(self.e(p, GLOBALS, 1) for p in params)})"
                out.append(f"    print(\"{n}\", {self.show(x, ret)});")
        out.append("}")
        return "\n".join(out) + "\n"
