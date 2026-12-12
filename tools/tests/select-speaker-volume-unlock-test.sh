#!/bin/bash
# Tests for tools/image/select-speaker-volume-unlock. Runs as a normal user on
# any Linux: bash tools/tests/select-speaker-volume-unlock-test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
helper=$here/../image/select-speaker-volume-unlock
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

# A fake amixer: card 1 has the control, card 0 and card 2 don't. It logs every
# write as "<card> <value>".
mkdir -p "$tmp/bin"
cat >"$tmp/bin/amixer" <<'EOF'
#!/bin/bash
card= op=
while (($#)); do
  case $1 in
    -q) ;;
    -c) card=$2; shift ;;
    cget|cset) op=$1 ;;
    *) [[ $op == cset && $1 != name=* ]] && value=$1 ;;
  esac
  shift
done
[[ $card == 1 ]] || exit 1
[[ $op == cset ]] || exit 0
echo "$card $value" >>"$AMIXER_LOG"
exit "${AMIXER_SET_STATUS:-0}"
EOF
printf '#!/bin/sh\nexit "${APPLE:-0}"\n' >"$tmp/bin/omarchy-hw-apple-silicon"
chmod +x "$tmp/bin/"*
mkdir -p "$tmp/asound/card0" "$tmp/asound/card1" "$tmp/asound/card2"

run() {
  : >"$tmp/log"
  PATH=$tmp/bin:$PATH OMARCHY_ASOUND_ROOT=$tmp/asound AMIXER_LOG=$tmp/log "$@" \
    bash "$helper" 2>"$tmp/err"
}

check() {
  local name=$1 want=$2 got
  got=$(cat "$tmp/log")
  if [[ $got == "$want" ]]; then
    echo "ok: $name"
  else
    echo "FAIL: $name: wrote '$got', want '$want'"
    fails=$((fails + 1))
  fi
}

run env APPLE=0
check "writes only the card with the control" "1 Speaker Volume Unlock"

run env APPLE=1
check "does nothing off Apple silicon" ""

if run env APPLE=0 AMIXER_SET_STATUS=1 && grep -q 'could not select' "$tmp/err"; then
  echo "ok: a refused write is reported and the helper still exits 0"
else
  echo "FAIL: a refused write"
  fails=$((fails + 1))
fi

rmdir "$tmp/asound/card1"
run env APPLE=0
check "no card with the control: nothing written" ""

((fails == 0))
