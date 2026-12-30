#!/bin/sh
# Runs every test here:  bench/tests/run.sh [runner [loki-tp]]
# (default: bin/loki and bin/loki-tp, or the .exe of each)
# Each runs twice: with the JIT and without.
# The TLS tests need openssl, and are skipped without it.
cd "$(dirname "$0")/../.." || exit 1
cli=${1:-bin/loki}
failed=0
# Slow, as they start many new programs, so they run alongside the rest
fenrir_log=$(mktemp)
sh bench/tests/fenrir.sh "$cli" >"$fenrir_log" 2>&1 & fenrir=$!
lokitp_log=$(mktemp)
sh bench/tests/loki_tp.sh "$cli" "${2:-bin/loki-tp}" >"$lokitp_log" 2>&1 & lokitp=$!
runner_log=$(mktemp)
sh bench/tests/runner.sh "$cli" >"$runner_log" 2>&1 & runner=$!
format_log=$(mktemp)
sh bench/tests/format.sh "$cli" >"$format_log" 2>&1 & format=$!
bastion_log=$(mktemp)
sh bench/tests/bastion.sh "$cli" >"$bastion_log" 2>&1 & bastion=$!
for f in bench/tests/*.loki; do
    for jit in -jit -no-jit; do
        echo "== $f $jit"
        "$cli" $jit -test "$f" || failed=1
    done
done
if command -v openssl >/dev/null; then
    tmp=$(mktemp -d)
    # // keeps Git Bash from taking the name for a path
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 2 -subj "//CN=localhost" 2>/dev/null ||
        openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 2 -subj "/CN=localhost" 2>/dev/null
    # -rev answers every line with the same line backwards
    openssl s_server -accept 47312 -cert "$tmp/cert.pem" -key "$tmp/key.pem" -tls1_3 -rev -quiet >/dev/null 2>&1 &
    server=$!
    sleep 1
    echo "== bench/tests/tls"
    "$cli" bench/tests/tls/handshake.loki & a=$!
    "$cli" bench/tests/tls/timeouts.loki & b=$!
    wait $a || failed=1
    wait $b || failed=1
    kill $server
    rm -f "$tmp/key.pem" "$tmp/cert.pem"
    rmdir "$tmp"
else
    echo "== bench/tests/tls skipped: no openssl"
fi
wait $runner || failed=1
cat "$runner_log"
wait $format || failed=1
cat "$format_log"
wait $bastion || failed=1
cat "$bastion_log"
wait $fenrir || failed=1
cat "$fenrir_log"
wait $lokitp || failed=1
cat "$lokitp_log"
rm -f "$runner_log" "$format_log" "$bastion_log" "$fenrir_log" "$lokitp_log"
[ $failed = 0 ] && echo "all passed" || echo "FAILED"
exit $failed
