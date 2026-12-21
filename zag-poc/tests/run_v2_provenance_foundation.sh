#!/usr/bin/env bash
# Edition-2027 pointer/borrow provenance, indirect-call / callback escape,
# and branch/loop may-alias identity regression suite.
set -euo pipefail
cd "$(dirname "$0")/.."
ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac
tmp=$(mktemp -d /tmp/zag-v2-provenance-foundation.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export ZAG_PROV_TEST_ZNC="$ZNC"
ZNC="$tmp/znc-no-zagd"
printf '%s\n' '#!/usr/bin/env bash' 'exec "$ZAG_PROV_TEST_ZNC" "$@" --no-zagd --no-analyze --no-foreground-cache' >"$ZNC"
chmod +x "$ZNC"

pass=0
fail=0

project() {
  local name=$1
  local edition=${2:-2027}
  mkdir -p "$tmp/$name"
  printf 'name = "%s"\nversion = "0"\nedition = "%s"\n' "$name" "$edition" >"$tmp/$name/zag.mod"
}

reject_both() {
  local name=$1
  local label=$2
  local diagnostic=$3
  local ok_build=0
  local ok_check=0

  if (cd "$tmp/$name" && "$ZNC" main.zag -o out) >"$tmp/$name/build.log" 2>&1 || [ -e "$tmp/$name/out" ]; then
    echo "  XX  $label (build unexpectedly succeeded or left artifact)"
    sed -n '1,16p' "$tmp/$name/build.log"
    fail=$((fail + 1))
  elif grep -q 'error\[E0204\]:' "$tmp/$name/build.log" && grep -Fq "$diagnostic" "$tmp/$name/build.log"; then
    ok_build=1
  else
    echo "  XX  $label (build missing expected E0204 diagnostic: $diagnostic)"
    sed -n '1,16p' "$tmp/$name/build.log"
    fail=$((fail + 1))
  fi

  if (cd "$tmp/$name" && "$ZNC" check main.zag) >"$tmp/$name/check.log" 2>&1; then
    echo "  XX  $label (check unexpectedly succeeded)"
    sed -n '1,16p' "$tmp/$name/check.log"
    fail=$((fail + 1))
  elif grep -q 'error\[E0204\]:' "$tmp/$name/check.log" && grep -Fq "$diagnostic" "$tmp/$name/check.log"; then
    ok_check=1
  else
    echo "  XX  $label (check missing expected E0204 diagnostic: $diagnostic)"
    sed -n '1,16p' "$tmp/$name/check.log"
    fail=$((fail + 1))
  fi

  if [ "$ok_build" -eq 1 ] && [ "$ok_check" -eq 1 ]; then
    echo "  ok  $label"
    pass=$((pass + 1))
  fi
}

run_exec() {
  local name=$1
  local label=$2
  local expect_rc=${3:-0}
  if ! (cd "$tmp/$name" && "$ZNC" main.zag -o out) >"$tmp/$name/build.log" 2>&1 || [ ! -x "$tmp/$name/out" ]; then
    echo "  XX  $label (compile failed)"
    sed -n '1,16p' "$tmp/$name/build.log"
    fail=$((fail + 1))
    return
  fi
  set +e
  "$tmp/$name/out" >"$tmp/$name/run.log" 2>&1
  local rc=$?
  set -e
  if [ "$rc" -eq "$expect_rc" ]; then
    echo "  ok  $label"
    pass=$((pass + 1))
  else
    echo "  XX  $label (expected exit $expect_rc, got $rc)"
    sed -n '1,16p' "$tmp/$name/run.log"
    fail=$((fail + 1))
  fi
}

echo "── edition-2027 provenance & indirect-call foundation ──"

# 1. Local/param callback shadowing a @borrows function cannot launder an owned allocation
project indirect-shadowed-owned-escape
cat >"$tmp/indirect-shadowed-owned-escape/main.zag" <<'ZAG'
fn inspect(p:@borrows *u8) void { }
fn sink(p:*u8) void { }
fn invoke(inspect:fn(*u8) void) void {
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        inspect(p);
        _zag_free(p);
    }
}
fn main() i32 {
    invoke(sink);
    return 0;
}
ZAG
reject_both indirect-shadowed-owned-escape \
  "shadowed callback parameter cannot inherit top-level @borrows for owned allocation" \
  'owned allocation escapes through uncontracted call `<indirect>`'

# 2. Struct-field callback cannot receive an owned allocation without a contract
project indirect-struct-callback-owned-escape
cat >"$tmp/indirect-struct-callback-owned-escape/main.zag" <<'ZAG'
struct Hooks { on_buf:fn(*u8) void }
fn sink(p:*u8) void { }
fn main() i32 {
    let h:Hooks = Hooks{.on_buf=sink};
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        h.on_buf(p);
        _zag_free(p);
    }
    return 0;
}
ZAG
reject_both indirect-struct-callback-owned-escape \
  "struct-field callback rejects escaping owned allocation" \
  'owned allocation escapes through uncontracted call `<indirect>`'

# 3. Shadowed callback parameter cannot launder a @borrows parameter
project indirect-shadowed-borrow-escape
cat >"$tmp/indirect-shadowed-borrow-escape/main.zag" <<'ZAG'
fn inspect(p:@borrows *u8) void { }
fn sink(p:*u8) void { }
fn bad(view:@borrows *u8, inspect:fn(*u8) void) void {
    inspect(view);
}
fn main() i32 {
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        bad(p, sink);
        _zag_free(p);
    }
    return 0;
}
ZAG
reject_both indirect-shadowed-borrow-escape \
  "shadowed callback parameter cannot launder @borrows view" \
  'borrowed value `view` escapes through uncontracted call `<indirect>`'

# 4. Struct-field callback rejects direct local stack address
project indirect-struct-callback-stack-escape
cat >"$tmp/indirect-struct-callback-stack-escape/main.zag" <<'ZAG'
struct Sink { cb:fn(*const i32) void }
fn take(p:*const i32) void { }
fn main() i32 {
    let s:Sink = Sink{.cb=take};
    let x:i32 = 42;
    unsafe {
        s.cb((&x) as *const i32);
    }
    return 0;
}
ZAG
reject_both indirect-struct-callback-stack-escape \
  "struct-field callback rejects escaping local stack address" \
  'address of local `x` escapes through uncontracted indirect call `<indirect>`'

# 5. Indirect function-pointer callback rejects escaping owned @resource address
project indirect-fn-var-resource-escape
cat >"$tmp/indirect-fn-var-resource-escape/main.zag" <<'ZAG'
@import("std:list") as list
fn take_list(xs:*list.ArrayList[i32]) void { }
fn main() i32 {
    let cb:fn(*list.ArrayList[i32]) void = take_list;
    unsafe {
        let xs:list.ArrayList[i32] = list.make[i32](2);
        cb(&xs);
        list.free[i32](&xs);
    }
    return 0;
}
ZAG
reject_both indirect-fn-var-resource-escape \
  "indirect function-pointer callback rejects escaping owned @resource" \
  'owned resource escapes through uncontracted indirect call `<indirect>`'

# 6. Borrow escape inside an if-condition is rejected
project borrow-escape-in-if-condition
cat >"$tmp/borrow-escape-in-if-condition/main.zag" <<'ZAG'
fn leak(p:*u8) i32 { return 1; }
fn bad(view:@borrows *u8) i32 {
    if (leak(view) == 1) { return 1; }
    return 0;
}
fn main() i32 {
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        let _r:i32 = bad(p);
        _zag_free(p);
    }
    return 0;
}
ZAG
reject_both borrow-escape-in-if-condition \
  "borrowed view cannot escape through an if-condition call" \
  'borrowed value `view` escapes through uncontracted call `leak`'

# 7. Conditional stack-address reassignment cannot escape through return
project branch-stack-address-return
cat >"$tmp/branch-stack-address-return/main.zag" <<'ZAG'
fn bad(cond:i32) *const i32 {
    let x:i32 = 42;
    unsafe {
        let p:*const i32 = null as *const i32;
        if (cond == 1) {
            p = (&x) as *const i32;
        }
        return p;
    }
}
fn main() i32 { return 0; }
ZAG
reject_both branch-stack-address-return \
  "conditional stack-address assignment cannot escape through return" \
  'address of local `x` escapes through return'

# 8. Loop stack-address reassignment cannot escape through return
project loop-stack-address-return
cat >"$tmp/loop-stack-address-return/main.zag" <<'ZAG'
fn bad(n0:i32) *const i32 {
    let x:i32 = 42;
    let n:i32 = n0;
    unsafe {
        let p:*const i32 = null as *const i32;
        while (n > 0) {
            p = (&x) as *const i32;
            n = 0;
        }
        return p;
    }
}
fn main() i32 { return 0; }
ZAG
reject_both loop-stack-address-return \
  "loop-assigned stack address cannot escape through return" \
  'address of local `x` escapes through return'

# 9. Conditional alias to owned allocation cannot escape through uncontracted call
project branch-owner-alias-escape
cat >"$tmp/branch-owner-alias-escape/main.zag" <<'ZAG'
fn leak(p:*u8) void { }
fn bad(cond:i32) void {
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        let alias:*u8 = null as *u8;
        if (cond == 1) {
            alias = p;
        }
        leak(alias);
        _zag_free(p);
    }
}
fn main() i32 { return 0; }
ZAG
reject_both branch-owner-alias-escape \
  "conditional alias preserves owned provenance across branch join" \
  'owned allocation escapes through uncontracted call `leak`'

# 10. Conditional alias to freed allocation is caught as use-after-free
project branch-owner-alias-uaf
cat >"$tmp/branch-owner-alias-uaf/main.zag" <<'ZAG'
fn bad(cond:i32) i32 {
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        let alias:*u8 = null as *u8;
        if (cond == 1) {
            alias = p;
        }
        _zag_free(p);
        return alias[0] as i32;
    }
}
fn main() i32 { return 0; }
ZAG
reject_both branch-owner-alias-uaf \
  "conditional alias catches use-after-free after branch join" \
  'use after free of named allocation `p`'

# ── Positive runtime execution tests ─────────────────────────────────────────

# 11. Scalar indirect callbacks (local fn value + struct-field callback) execute cleanly
project exec-scalar-indirect-callback
cat >"$tmp/exec-scalar-indirect-callback/main.zag" <<'ZAG'
struct Op { f:fn(i32) i32 }
fn add_ten(x:i32) i32 { return x + 10; }
fn mul_two(x:i32) i32 { return x * 2; }
fn main() i32 {
    let local_cb:fn(i32) i32 = add_ten;
    let op:Op = Op{.f=mul_two};
    let v:i32 = op.f(local_cb(11));
    if (v != 42) { return 1; }
    return 0;
}
ZAG
run_exec exec-scalar-indirect-callback "scalar local and struct-field callbacks compile and execute" 0

# 12. Contracted @borrows call inside if-condition followed by clean release executes cleanly
project exec-contracted-borrow-and-release
cat >"$tmp/exec-contracted-borrow-and-release/main.zag" <<'ZAG'
fn check_byte(p:@borrows *u8) i32 {
    unsafe {
        return p[0] as i32;
    }
}
fn main() i32 {
    let ok:i32 = 1;
    unsafe {
        let p:*u8 = _zag_malloc(8) as *u8;
        p[0] = 7;
        if (check_byte(p) == 7) {
            ok = 0;
        }
        _zag_free(p);
    }
    return ok;
}
ZAG
run_exec exec-contracted-borrow-and-release "contracted @borrows call in condition plus clean release executes" 0

# 13. Stack address cleared on every continuing branch returns safely and executes
project exec-branch-cleared-stack-return
cat >"$tmp/exec-branch-cleared-stack-return/main.zag" <<'ZAG'
fn safe_both(cond:i32) *const i32 {
    let x:i32 = 9;
    unsafe {
        let p:*const i32 = (&x) as *const i32;
        if (cond == 1) {
            p = null as *const i32;
        } else {
            p = null as *const i32;
        }
        return p;
    }
}
fn safe_early(cond:i32) *const i32 {
    let x:i32 = 9;
    unsafe {
        let p:*const i32 = null as *const i32;
        if (cond == 1) {
            p = (&x) as *const i32;
            return null as *const i32;
        }
        return p;
    }
}
fn main() i32 {
    let a:*const i32 = safe_both(1);
    let b:*const i32 = safe_early(0);
    unsafe {
        if (a != (null as *const i32) || b != (null as *const i32)) { return 1; }
    }
    return 0;
}
ZAG
run_exec exec-branch-cleared-stack-return "cleared and early-return stack-address branches compile and execute" 0

# 14. Edition-2026 compatibility remains 100% preserved
project exec-edition-2026-compat 2026
cat >"$tmp/exec-edition-2026-compat/main.zag" <<'ZAG'
struct Sink { cb:fn(*i32) i32 }
fn read_val(p:*i32) i32 { return p.*; }
fn main() i32 {
    let s:Sink = Sink{.cb=read_val};
    let x:i32 = 42;
    if (s.cb(&x) != 42) { return 1; }
    return 0;
}
ZAG
run_exec exec-edition-2026-compat "edition-2026 indirect callback compatibility remains preserved" 0

echo "════ v2-provenance-foundation pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
