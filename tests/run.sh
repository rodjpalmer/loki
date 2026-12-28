#!/bin/sh
# Runs every test here:  tests/run.sh [runner [loki-c [loki-tp]]]
# (default: ./loki-cli, ./loki-c and ./loki-tp, or the .exe of each)
# Each runs twice: with the JIT and without.
# The TLS tests need openssl, and are skipped without it.
cd "$(dirname "$0")/.." || exit 1
cli=${1:-./loki-cli}
failed=0
# Slow, as they start many new programs, so they run alongside the rest
lokic_log=$(mktemp)
sh tests/loki_c.sh "$cli" "${2:-./loki-c}" >"$lokic_log" 2>&1 & lokic=$!
lokitp_log=$(mktemp)
sh tests/loki_tp.sh "$cli" "${3:-./loki-tp}" >"$lokitp_log" 2>&1 & lokitp=$!
for f in tests/*.loki; do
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
    echo "== tests/tls"
    "$cli" tests/tls/handshake.loki & a=$!
    "$cli" tests/tls/timeouts.loki & b=$!
    wait $a || failed=1
    wait $b || failed=1
    kill $server
    rm -f "$tmp/key.pem" "$tmp/cert.pem"
    rmdir "$tmp"
else
    echo "== tests/tls skipped: no openssl"
fi
wait $lokic || failed=1
cat "$lokic_log"
wait $lokitp || failed=1
cat "$lokitp_log"
rm -f "$lokic_log" "$lokitp_log"
[ $failed = 0 ] && echo "all passed" || echo "FAILED"
exit $failed
