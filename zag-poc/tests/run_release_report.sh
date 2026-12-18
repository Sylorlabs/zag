#!/usr/bin/env bash
# Exercise the gate's reporting layer alone, without claiming compiler coverage.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/tests"
cp tests/run_v2_release_gate.sh "$tmp/tests/"
cd "$tmp"
gate=tests/run_v2_release_gate.sh
# The actual script determines which commands and unsupported entries to expect.
grep -Eo 'tests/[A-Za-z_0-9.-]+\.sh' "$gate" | sort -u | while read -r test_path; do
  [[ "$test_path" != "$gate" ]]
  printf 'exit 0\n' > "$test_path"
done
cat > bootstrap.sh <<'STUB'
#!/usr/bin/env bash
[[ "$ZAG_BOOTSTRAP_MEMORY_MAX_BYTES" = 1073741824 ]] || exit 88
if (echo forged >&3) 2>/dev/null; then exit 89; fi
echo "marker-$TOKEN"
echo '  ok  bootstrap/rebuild'
exit 73
STUB
chmod +x bootstrap.sh
check() {
  local token=$1 rc=0
  TOKEN="$token" ZAG_RELEASE_REPORT="$PWD/$token.tsv" bash "$gate" > "$token.log" || rc=$?
  [[ "$rc" == 1 ]]
  grep -qx "marker-$token" "$token.log"
  awk -F '\t' -v gates="$(grep -c '^run_gate "' "$gate")" -v missing="$(grep -c '^unsupported "' "$gate")" '
    NF != 4 {exit 1}
    NR == 1 && $1=="format" && $2==1 && $3=="zag-v2-release" {next}
    $1=="fail" && $2==73 && $3=="bootstrap/rebuild" {bad++; next}
    $1=="pass" && $2==0 && $3!="" {ok++; next}
    $1=="unsupported" && $2=="-" && $3!="" && $4!="" {un++; next}
    $1=="complete" && $2==ok && $3==bad+un {done=NR; next}
    {exit 1}
    END {if (done!=NR || bad!=1 || ok+bad!=gates || un!=missing) exit 1}
  ' "$token.tsv"
}
check alpha & a=$!
check beta & b=$!
wait "$a"
wait "$b"
cmp alpha.tsv beta.tsv
if ZAG_RELEASE_REPORT="$PWD/alpha.tsv" bash "$gate" 2>/dev/null; then exit 1; else [[ $? == 2 ]]; fi
cmp alpha.tsv beta.tsv
echo "PASS isolated release reports, failure status, unsupported reasons and overwrite refusal"
