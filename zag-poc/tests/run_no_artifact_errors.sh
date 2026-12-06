#!/usr/bin/env bash
# A hard parse, semantic, or native-lowering failure must not leave an output
# executable behind.  These are execution-path checks, not diagnostic greps.
set -eu
cd "$(dirname "$0")/.."
ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac
tmp=$(mktemp -d /tmp/zag-no-artifact.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
pass=0 fail=0

check() {
  name=$1
  source=$2
  diagnostic=${3:-}
  printf '%s\n' "$source" >"$tmp/$name.zag"
  out="$tmp/$name.out"
  set +e
  timeout 5 "$ZNC" "$tmp/$name.zag" -o "$out" >"$tmp/$name.log" 2>&1
  status=$?
  set -e
  if [ "$status" -ne 0 ] && [ "$status" -ne 124 ] && [ "$status" -lt 128 ] && [ ! -e "$out" ] &&
     { [ -z "$diagnostic" ] || grep -Fq "$diagnostic" "$tmp/$name.log"; }; then
    echo "  ok  $name"
    pass=$((pass + 1))
  else
    echo "  XX  $name (status=$status; hard failure emitted an artifact or crashed)"
    sed -n '1,10p' "$tmp/$name.log"
    fail=$((fail + 1))
  fi
}

check arity 'fn f(x: i32) i32 { return x; }
fn main() i32 { return f(); }'
check first_signature 'fn f(x: i32) i32;
fn f() i32 { return 1; }
fn main() i32 { return f(); }' "call to 'f' passes 0 argument(s), expected 1"
check duplicate 'fn main() i32 { return 1; }
fn main() i32 { return 2; }'
check duplicate_type 'struct Item { value: i32 }
enum Item { Present }
fn main() i32 { return 0; }' "duplicate type definition 'Item'"
check missing_main 'fn helper() i32 { return 1; }'
check unknown_identifier 'fn main() i32 { return does_not_exist; }'

# An existing output belongs to the caller.  A failed compile must neither
# replace it with a partial executable nor delete it; successful output should
# eventually be written atomically by the driver.
printf 'caller-owned sentinel\n' >"$tmp/existing.out"
printf '%s\n' 'fn main() i32 { return does_not_exist; }' >"$tmp/existing.zag"
set +e
timeout 5 "$ZNC" "$tmp/existing.zag" -o "$tmp/existing.out" >"$tmp/existing.log" 2>&1
status=$?
set -e
if [ "$status" -ne 0 ] && [ "$status" -ne 124 ] && [ "$status" -lt 128 ] && \
   [ "$(cat "$tmp/existing.out")" = 'caller-owned sentinel' ]; then
  echo "  ok  existing output survives hard error"
  pass=$((pass + 1))
else
  echo "  XX  existing output survives hard error (status=$status)"
  sed -n '1,10p' "$tmp/existing.log"
  fail=$((fail + 1))
fi

echo "════ no-artifact-errors pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
