#!/bin/sh
# Tests loki -format:  bench/tests/format.sh [runner]     (run.sh runs it too)
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
here=$PWD
loki=$(abs "${1:-bin/loki}")
[ -f "$loki.exe" ] && loki=$loki.exe
echo "== bench/tests/format"
tmp=$(mktemp -d)
cd "$tmp" || exit 1
passed=0
failed=0

check() {
    if [ "$2" = "$3" ]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAILED %s\n--- expected:\n%s\n--- got:\n%s\n' "$1" "$2" "$3"
    fi
}
# layout name source expected: it becomes that, and that stays as it is
layout() {
    check "$1" "$3" "$(printf '%s\n' "$2" | "$loki" -format - 2>&1 | tr -d '\r')"
    check "$1, again" "$3" "$(printf '%s\n' "$3" | "$loki" -format - 2>&1 | tr -d '\r')"
}

layout "spaces" 'void f(int a,int b){if(a<b&&!c){x=a*-b+c [1] ;y+=1;}else{f (a,b);}}' \
    'void f(int a, int b) { if (a < b && !c) { x = a * -b + c[1]; y += 1; } else { f(a, b); } }'
layout "types" 'Stack<Pair<string,int>> s=Stack<Pair<string,int>>{};
map [string]int  m={};

void!  g(int[]  xs,Foo? y) { int z=f()! ; }' 'Stack<Pair<string, int>> s = Stack<Pair<string, int>>{};
map[string]int m = {};

void! g(int[] xs, Foo? y) { int z = f()!; }'
layout "signs" 'int a=- 1;int b=c-1;int d=left - 1;int e=- -a;f(-1,- b,~ c);i ++;' \
    'int a = -1; int b = c - 1; int d = left - 1; int e = - -a; f(-1, -b, ~c); i ++;'
layout "what is a matter of taste" 'int x = a ? b : c; y = z[1:]; y = z[a + 1:b]; p = P{1, 2}; q = P{ .a = 1 }; for (int i : 0..n) {}' \
    'int x = a ? b : c; y = z[1:]; y = z[a + 1:b]; p = P{1, 2}; q = P{ .a = 1 }; for (int i : 0..n) {}'
layout "lines" 'class A
{
int x;


  void f()
  {

	if (x)
	{
	a();
	}
	else
	{
	b();
	}

  }
}' 'class A {
    int x;

    void f() {
        if (x) {
            a();
        } else {
            b();
        }
    }
}'
layout "a switch" 'void f() {
switch (x) {
// one
case 1: a();
case 2:
b();
// still two
c();
default: d();
}
}' 'void f() {
    switch (x) {
        // one
        case 1: a();
        case 2:
            b();
            // still two
            c();
        default: d();
    }
}'
layout "wrapped lines keep their place" 'void f() {
  g(a,
    b);
  int x = a +
          b;
  if (a)
      b();
  h([
  1,
  2,
  ]);
  void_of(int a,
          int b) {
  c();
  }
}' 'void f() {
    g(a,
        b);
    int x = a +
            b;
    if (a)
        b();
    h([
        1,
        2,
    ]);
    void_of(int a,
            int b) {
        c();
    }
}'
layout "what is lined up stays so" 'enum E {
  A   = 1,    // first
  Long= 2,    // second
}
float x   = 1;
f( 10, 200);
f(100,   3);' 'enum E {
    A   = 1,     // first
    Long = 2,    // second
}
float x = 1;
f( 10, 200);
f(100,   3);'
layout "comments" '//a
void f() {
/* one
   two */
string s="a  ,b";// c
string t=`x
  y ,z`;
}' '//a
void f() {
    /* one
       two */
    string s = "a  ,b"; // c
    string t = `x
  y ,z`;
}'
layout "a query" 'auto r=from o in orders
    |> where o.total>5
    |> select {o.id,n=count()};' 'auto r = from o in orders
    |> where o.total > 5
    |> select {o.id, n = count()};'

# Files and folders
mkdir -p dir/sub dir/.git
printf 'int  a=1;\r\n' >dir/a.loki
printf 'int b = 1;\n' >dir/sub/b.loki
printf 'int  c=1;\n' >dir/.git/c.loki
printf 'int  d=1;\n' >dir/d.txt
run() { { "$loki" "$@" 2>&1; echo "rc=$?"; } | tr -d '\r' | tr '\n' '|'; }
check "-format:check only tells" "dir/a.loki|1 of 2 scripts would change|rc=1|" "$(run -format:check dir)"
check "and changes nothing" "int  a=1;" "$(tr -d '\r' <dir/a.loki)"
check "-format" "dir/a.loki|1 of 2 scripts changed|rc=0|" "$(run -format dir)"
check "line ends stay" "int a = 1;R" "$(tr '\r' R <dir/a.loki)"
check "then nothing is left to do" "0 of 2 scripts would change|rc=0|" "$(run -format:check dir)"
check "folders with a dot and other files are left out" "int  c=1;int  d=1;" "$(tr -d '\n' <dir/.git/c.loki; tr -d '\n' <dir/d.txt)"
check "the folder it is in" "0 of 2 scripts would change|rc=0|" "$(cd dir && run -format:check)"
printf 'void f() {\n  (a];\n}\n' >bad.loki
printf 'x = "abc\n' >open.loki
printf 'int  a=1;\n' >good.loki
check "a mistake is told, and the rest is done" "bad.loki:2:5: ']' where the '(' of line 2 ends|open.loki:1:5: this text never ends|good.loki|1 of 3 scripts changed|rc=1|" \
    "$(run -format bad.loki open.loki good.loki)"
check "a file with a mistake isn't touched" "  (a];" "$(sed -n 2p bad.loki)"
check "no such file" "loki: no file or folder 'none.loki'|0 of 0 scripts changed|rc=1|" "$(run -format none.loki)"
check "no other options" "loki: -format only takes files and folders: leave out the other options|rc=2|" "$(run -format good.loki -check)"
printf '#!/usr/bin/env loki\nvoid main(){print("hi");}\n' >sh.loki
check "a #! line" "#!/usr/bin/env loki|void main() { print(\"hi\"); }|" "$("$loki" -format sh.loki >/dev/null; tr '\n' '|' <sh.loki)"

cd "$here" || exit 1
check "our own scripts are laid out this way" "rc=0" "$(run -format:check std loki tools apps examples bench | tr '|' '\n' | tail -1)"
rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
