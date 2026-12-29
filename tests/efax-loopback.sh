#!/bin/sh
# Loopback fax test: two t38modem instances on 127.0.0.1 send a page to each
# other with efax, no SIP server needed.
#
#   efax -t  ->  /dev/ttyxA  t38modem A  --SIP-->  t38modem B  /dev/ttyxB  ->  efax -r
#
# Usage: tests/efax-loopback.sh [t38|g711]
#   t38   T.38 from the start of the call (--no-audio), no audio at all
#   g711  G.711 only (--audio --disable-t38-mode): the T.38 modem talks G.711
#         through the SpanDSP T38_PCM gateway plugin
#
# Env: T38MODEM (default /opt/t38modem/bin/t38modem), WORK (default mktemp -d)
# Needs: efax (with efix), root (t38modem creates the /dev/ttyx* links)
set -eu

MODE=${1:-t38}
T38MODEM=${T38MODEM:-/opt/t38modem/bin/t38modem}
WORK=${WORK:-$(mktemp -d)}
TTYA=/dev/ttyx0
TTYB=/dev/ttyx1
case $MODE in
  t38)  OPTS="--no-audio"; PFX=t38; EXPECT='Opened media stream OpalFaxMediaStream.*T\.38' ;;
  g711) OPTS="--audio --disable-t38-mode"; PFX=fax; EXPECT='Opening T38_PCM/SpanDSP' ;;
  *) echo "usage: $0 [t38|g711]"; exit 2 ;;
esac

cd "$WORK"
PIDS=""
cleanup() { for p in $PIDS; do kill "$p" 2>/dev/null || true; done; sleep 1; rm -f $TTYA $TTYB; }
trap cleanup EXIT INT TERM

# One page from text, single strip TIFF-F as efax wants it.
printf 'efax loopback test (%s)\n\nThe quick brown fox jumps over the lazy dog 0123456789\n' "$MODE" > page.txt
efix -i text -o tiffg3 page.txt > page.tif

# Receiver B
$T38MODEM -ttt -o b.trace $OPTS --ptty +$TTYB --sip-listen 'udp$127.0.0.1:7064' \
  --route "sip:.*=$PFX:<dn>" > b.out 2>&1 &
PIDS="$PIDS $!"
# Sender A
$T38MODEM -ttt -o a.trace $OPTS --ptty +$TTYA --sip-listen 'udp$127.0.0.1:7062' \
  --route "$PFX:.*=sip:<dn>@127.0.0.1:7064" > a.out 2>&1 &
PIDS="$PIDS $!"

for i in $(seq 1 50); do [ -e $TTYA ] && [ -e $TTYB ] && break; sleep 0.2; done
[ -e $TTYA ] && [ -e $TTYB ] || { echo "modems not created"; cat a.out b.out; exit 1; }

# efax -w waits for CONNECT; the modem answers itself on the first RING (S0=1). Pages go to rx.001 ...
timeout 180 efax -d $TTYB -o1 -w -iS0=1 -v ewinchamr -r rx > rx.log 2>&1 &
RX=$!
PIDS="$PIDS $RX"
# t38modem treats a modem as ready only 5 s after its last on-hook activity
# (the AT commands efax sends while initialising), so wait for efax to finish
# its setup and then a bit more before calling.
for i in $(seq 1 100); do grep -q 'waiting for activity' rx.log 2>/dev/null && break; sleep 0.2; done
grep -q 'waiting for activity' rx.log || { echo "receiver efax did not start"; cat rx.log; exit 1; }
sleep 6
rc=0
timeout 180 efax -d $TTYA -o1 -v ewinchamr -t T100 page.tif > tx.log 2>&1 || rc=$?
wait $RX || true

echo "--- sender"; grep -E 'sent|received|Error|done' tx.log | tail -12
echo "--- receiver"; grep -E 'sent|received|Error|done' rx.log | tail -12

ok=1
grep -q 'received MCF' tx.log || { echo "FAIL: sender got no MCF"; ok=0; }
ls rx.* >/dev/null 2>&1 || { echo "FAIL: no page received"; ok=0; }
grep -q -E "$EXPECT" a.trace || { echo "FAIL: media path is not $MODE ($EXPECT not in trace)"; ok=0; }
if [ $MODE = g711 ] && grep -q -E 'switching media streams to T\.38' a.trace b.trace; then
  echo "FAIL: g711 run switched to T.38"; ok=0
fi
if [ $ok = 1 ]; then
  echo "PASS ($MODE): sender rc=$rc, received $(ls rx.0* | wc -l) page(s), $(wc -c < "$(ls rx.0* | head -1)") bytes"
  exit 0
fi
echo "--- t38modem A"; tail -20 a.out; echo "--- t38modem B"; tail -20 b.out
exit 1
