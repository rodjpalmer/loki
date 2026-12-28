#!/bin/sh
# Tests what a policy lets scripts do:  bench/tests/bastion.sh [runner]     (run.sh runs it too)
cd "$(dirname "$0")/../.." || exit 1
abs() { case $1 in /*|?:*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
loki=$(abs "${1:-bin/loki}")
[ -f "$loki.exe" ] && loki=$loki.exe
scripts=$PWD/bench/tests/bastion
echo "== bench/tests/bastion"
export SDL_VIDEO_DRIVER=dummy SDL_AUDIO_DRIVER=dummy
tmp=$(mktemp -d)
cd "$tmp" || exit 1
passed=0
failed=0
check() {
    if [ "$2" = "$3" ]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAILED %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"
    fi
}
out() { { "$@" 2>&1 </dev/null; echo " rc=$?"; } | tr -d '\r' | tr '\n' '|' | sed 's/|$//'; }

mkdir -p box/sub box/save outside
echo secret >outside/secret.txt
echo 'int leak = 1;' >outside/leak.loki
echo a >box/a.txt; echo a >box/subway.txt; echo 'int fine = 7;' >box/sub/ok.loki; : >box/sub/ro.db
cp "$scripts"/*.loki box; cp "$scripts/host.loki" .
case $(uname -s) in
MINGW*|MSYS*|CYGWIN*) cmd //c mklink //J 'box\link' outside >/dev/null ;;
*) ln -s ../outside box/link ;;
esac
check "the link works" "secret" "$(cat box/link/secret.txt)"

for jit in -jit -no-jit; do
    check "escapes $jit" "tried escaped 0| rc=0" "$(out "$loki" $jit -bastion:root=box escape.loki)"
    check "nothing was made outside $jit" "leak.loki secret.txt" "$(ls outside | tr '\n' ' ' | sed 's/ $//')"
    rm -f box/t.db* box/sub/o.db box/sub/copy.db
done
check "it changed nothing outside" "secret" "$(cat outside/secret.txt)"

want="files ok Denied Denied Denied ok ok|spawn Denied ok|env y false|net true true true true true true true|inner no yes no |wider no yes no |own root no no yes |db| rc=0"
rules="-bastion:root=box -bastion:read=sub,rules.loki -bastion:write=save -bastion:allow-env=LOKI_Y* -bastion:allow-net=*:80,localhost:9"
export LOKI_YES=y LOKI_NO=n
set -f
check "rules" "$want" "$(out "$loki" $rules rules.loki)"
printf '{ "root": "box", "read": ["/sub", "/rules.loki"], "write": ["/save"], "env": ["LOKI_Y*"], "net": ["*:80", "localhost:9"] }' >policy.json
check "the same from a file" "$want" "$(out "$loki" -bastion:policy=policy.json rules.loki)"
set +f

printf '{ "nett": [] }' >bad.json
check "a rule that doesn't exist" 2 "$("$loki" -bastion:policy=bad.json host.loki >/dev/null 2>&1; echo $?)"
printf '{ "root": "box", "read": [] }' >none.json
check "an empty list allows nothing" "files Denied Denied Denied Denied Denied Denied" "$("$loki" -bastion:policy=none.json rules.loki 2>&1 | tr -d '\r' | grep '^files')"
check "handles of the host" "database stopped|vm stopped| rc=0" "$(out "$loki" host.loki)"
printf 'import "loki:sys";\nvoid main() { print("a", 6 * 7); sys.exec(["x"]) catch (e) { print(e.message); }; }\n' >plain.loki
check "strict" "a 42|sys.exec(): this script may not do that| rc=0" "$(out "$loki" -bastion:strict plain.loki)"
check "log" "a 42|[bastion] denied Proc_Exec x|sys.exec(): this script may not do that| rc=0" "$(out "$loki" -bastion:log plain.loki)"
printf 'import "other";\nvoid main() { }\n' >imports.loki; : >other.loki
check "strict has no files" 'imports.loki:1: can'"'"'t import "other": this script may not use other.loki| rc=1' "$(out "$loki" -bastion:strict imports.loki)"
for bad in -bastion:foo -bastion:root= -bastion:root=nope -bastion:allow=x -bastion:read=sub -bastion:allow-net=a:b -bastion:policy=nope "-bastion:root=box -bastion:allow=asm"; do
    check "$bad" 2 "$("$loki" $bad plain.loki >/dev/null 2>&1; echo $?)"
done

cd / && rm -f "$tmp/box/link/none" && { rmdir "$tmp/box/link" 2>/dev/null || rm -f "$tmp/box/link"; } && rm -rf "$tmp"
echo "$passed passed, $failed failed"
[ $failed = 0 ]
