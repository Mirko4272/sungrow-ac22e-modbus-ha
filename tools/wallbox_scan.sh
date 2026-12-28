#!/bin/bash
# Read-only Modbus TCP register scan for the Sungrow AC22E wallbox.
# Uses only read functions 3 (holding) and 4 (input) - it never writes anything.
# Needs only bash, dd and od (works in the Home Assistant "Terminal & SSH" add-on).
#
# Usage: bash wallbox_scan.sh <IP> [UNIT=2] [PORT=502] [FROM=21200] [TO=21480]
# Tip:   run it once idle and once while charging, then compare with diff.
IP=${1:?usage: wallbox_scan.sh <IP> [UNIT] [PORT] [FROM] [TO]}; UNIT=${2:-2}; PORT=${3:-502}
FROM=${4:-21200}; TO=${5:-21480}

mb() { # $1=function $2=start register $3=count -> prints function code, byte count, data bytes
  timeout 6 bash -c '
  exec 3<>/dev/tcp/'"$IP"'/'"$PORT"' || exit 1
  printf "$(printf "\\\\x00\\\\x01\\\\x00\\\\x00\\\\x00\\\\x06\\\\x%02x\\\\x%02x\\\\x%02x\\\\x%02x\\\\x00\\\\x%02x" '"$UNIT"' $1 $(($2/256)) $(($2%256)) $3)" >&3
  read -ra h <<< "$(dd bs=1 count=7 <&3 2>/dev/null | od -An -tu1)"; [ ${#h[@]} -eq 7 ] || exit 1
  dd bs=1 count=$((h[4]*256+h[5]-1)) <&3 2>/dev/null | od -An -v -tu1 | tr "\n" " "' _ "$@"
}

for F in 4 3; do
  [ $F = 4 ] && echo "=== Input registers (function 4) ===" || echo "=== Holding registers (function 3) ==="
  for A in $(seq $FROM 40 $TO); do
    read -ra d <<< "$(mb $F $A 40 2>/dev/null)"
    if [ "${d[0]}" != "$F" ]; then
      [ -n "${d[0]}" ] && echo "  $A-$((A+39)): not available (exception)" || echo "  $A-$((A+39)): no answer"
      sleep 1; continue
    fi
    for i in $(seq 0 39); do
      w=$((d[2+2*i]*256+d[3+2*i])); w2=$((d[4+2*i]*256+d[5+2*i]))
      [ $w -ne 0 ] && printf "  %d: %6d   (as uint32 low word first: %d)\n" $((A+i)) $w $((w+65536*w2))
    done
    sleep 1
  done
done
echo "=== done ==="
