#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp ./znc "$work/znc"
cd "$work"
chmod +x znc
cat > zagd <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$0.calls"
SH
chmod +x zagd
printf 'fn main() i32 { return 0; }\n' > main.zag
printf 'mode=adaptive\n' > .zagd.conf
build() { ./znc main.zag --no-foreground-cache -o "$1" "${@:2}"; }
export ZAG_NO_ZAGD=1
build first
build second
test ! -e zagd.calls
cmp first second
chmod +x first
./first
printf 'mode=invalid\n' > .zagd.conf
if build rejected > log 2>&1; then exit 1; fi
grep -F 'invalid .zagd.conf' log
test ! -e rejected
test ! -e zagd.calls
printf 'mode=adaptive\n' > .zagd.conf
unset ZAG_NO_ZAGD
build single --no-zagd
test ! -e zagd.calls
build ordinary
grep -F -- '--mode' zagd.calls
rm zagd.calls
ZAG_NO_ZAGD=0 build zero
test -s zagd.calls
cmp first ordinary
cmp first zero
cmp first single
echo 'PASS foreground session, opt-in control, policy validation and identical binaries'
