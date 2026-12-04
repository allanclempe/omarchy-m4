#!/bin/bash
# Tests for tools/grub-cmdline-word. Runs as a normal user on any Linux:
# bash tools/tests/grub-cmdline-word-test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tool=$here/../grub-cmdline-word
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0

check() {  # check NAME EXPECTED-FILE-CONTENT EXPECTED-OUTPUT-PREFIX FILE-CONTENT [WORD]
  local name=$1 want=$2 want_out=$3 have=$4 word=${5:-mem_sleep_default=s2idle} out got
  printf '%s' "$have" >"$tmp/grub"
  chmod 0640 "$tmp/grub"
  if ! out=$(bash "$tool" "$tmp/grub" "$word" 2>&1); then
    echo "FAIL $name: exited non-zero: $out"; fails=$((fails + 1)); return
  fi
  got=$(cat "$tmp/grub")
  if [[ $got != "$want" ]]; then
    printf 'FAIL %s: file\n--- want\n%s\n--- got\n%s\n' "$name" "$want" "$got"; fails=$((fails + 1)); return
  fi
  if [[ $out != "$want_out"* ]]; then
    echo "FAIL $name: output '$out', want '$want_out…'"; fails=$((fails + 1)); return
  fi
  if [[ $(stat -c %a "$tmp/grub") != 640 ]]; then
    echo "FAIL $name: mode $(stat -c %a "$tmp/grub"), want 640"; fails=$((fails + 1)); return
  fi
  echo "ok   $name"
}

refuses() {  # refuses NAME FILE-CONTENT [WORD]
  local name=$1 have=$2 word=${3:-mem_sleep_default=s2idle}
  printf '%s' "$have" >"$tmp/grub"
  cp "$tmp/grub" "$tmp/grub.orig"
  if bash "$tool" "$tmp/grub" "$word" >/dev/null 2>&1; then
    echo "FAIL $name: should have refused"; fails=$((fails + 1)); return
  fi
  cmp -s "$tmp/grub" "$tmp/grub.orig" || { echo "FAIL $name: changed the file"; fails=$((fails + 1)); return; }
  # The tool's temporary file is grub.XXXXXX, so only the two exact names may be there.
  [[ -z $(ls -A "$tmp" | grep -vxE 'grub(\.orig)?') ]] || { echo "FAIL $name: left a temporary file"; fails=$((fails + 1)); return; }
  echo "ok   $name"
}

# The J616c's own line, from the 2026-11-29 install (rd.luks.name's UUID made up).
check "appends to the Mac's line" \
'GRUB_DEFAULT=0
GRUB_CMDLINE_LINUX="zswap.enabled=0 rootfstype=btrfs user4k=on rd.luks.name=0000=root mem_sleep_default=s2idle"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"' added \
'GRUB_DEFAULT=0
GRUB_CMDLINE_LINUX="zswap.enabled=0 rootfstype=btrfs user4k=on rd.luks.name=0000=root"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"
'

check "empty value" \
'GRUB_CMDLINE_LINUX="mem_sleep_default=s2idle"' added \
'GRUB_CMDLINE_LINUX=""
'

check "edits only the last assignment, as omarchy-mac-limine-cmdline reads it" \
'#GRUB_CMDLINE_LINUX="old"
GRUB_CMDLINE_LINUX="a"
GRUB_CMDLINE_LINUX="b mem_sleep_default=s2idle"' added \
'#GRUB_CMDLINE_LINUX="old"
GRUB_CMDLINE_LINUX="a"
GRUB_CMDLINE_LINUX="b"
'

check "no GRUB_CMDLINE_LINUX: adds one" \
'GRUB_TIMEOUT=0
GRUB_CMDLINE_LINUX="mem_sleep_default=s2idle"' added \
'GRUB_TIMEOUT=0
'

check "an owner's deep wins" \
'GRUB_CMDLINE_LINUX="user4k=on mem_sleep_default=deep"' kept \
'GRUB_CMDLINE_LINUX="user4k=on mem_sleep_default=deep"
'

check "already set in _DEFAULT" \
'GRUB_CMDLINE_LINUX="user4k=on"
GRUB_CMDLINE_LINUX_DEFAULT="quiet mem_sleep_default=deep"' kept \
'GRUB_CMDLINE_LINUX="user4k=on"
GRUB_CMDLINE_LINUX_DEFAULT="quiet mem_sleep_default=deep"
'

check "dash and underscore are one name" \
'GRUB_CMDLINE_LINUX="mem-sleep-default=deep"' kept \
'GRUB_CMDLINE_LINUX="mem-sleep-default=deep"
'

check "a run twice adds once" \
'GRUB_CMDLINE_LINUX="mem_sleep_default=s2idle"' kept \
'GRUB_CMDLINE_LINUX="mem_sleep_default=s2idle"
'

check "a commented-out choice doesn't count" \
'#GRUB_CMDLINE_LINUX="mem_sleep_default=deep"
GRUB_CMDLINE_LINUX="a mem_sleep_default=s2idle"' added \
'#GRUB_CMDLINE_LINUX="mem_sleep_default=deep"
GRUB_CMDLINE_LINUX="a"
'

# The blanks are escapes, so no editor trims them.
check "an owner's deep wins with blanks after the quote" \
$'GRUB_CMDLINE_LINUX="mem_sleep_default=deep" \t' kept \
$'GRUB_CMDLINE_LINUX="mem_sleep_default=deep" \t\n'

check "blanks after the quote, nothing set: appends inside the quotes" \
'GRUB_CMDLINE_LINUX="a mem_sleep_default=s2idle"' added \
$'GRUB_CMDLINE_LINUX="a"\t\n'

check "no final newline and no GRUB_CMDLINE_LINUX: the last line stays whole" \
'GRUB_TIMEOUT=0
GRUB_CMDLINE_LINUX="mem_sleep_default=s2idle"' added \
'GRUB_TIMEOUT=0'

refuses "single-quoted line" "GRUB_CMDLINE_LINUX='a'
"
refuses "trailing content after the quote" 'GRUB_CMDLINE_LINUX="a" # note
'
refuses "not NAME=VALUE" 'GRUB_CMDLINE_LINUX="a"
' 'quiet'
refuses "a value with a quote" 'GRUB_CMDLINE_LINUX="a"
' 'x="y'
if bash "$tool" "$tmp/missing" mem_sleep_default=s2idle >/dev/null 2>&1; then
  echo "FAIL missing file: should have refused"; fails=$((fails + 1))
else
  echo "ok   missing file"
fi

((fails == 0)) && echo "all passed" || { echo "$fails failed"; exit 1; }
