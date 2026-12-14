#!/usr/bin/env bash
# Every target shares declared-type resolution and fails before artifact output.
set -eu
cd "$(dirname "$0")/.."

ZNC=${ZNC:-./znc}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}" ;; esac
tmp=$(mktemp -d /tmp/zag-typed.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
pass=0 fail=0

ok() { echo "  ok  $1"; pass=$((pass + 1)); }
bad() { echo "  XX  $1"; fail=$((fail + 1)); }

cat >"$tmp/good.zag" <<'ZAG'
struct Box[T] { value: T }
fn take(b: Box[i32]) i32 { return b.value; }
fn main() i32 { return take(Box[i32]{ .value = 42 }); }
ZAG
if "$ZNC" "$tmp/good.zag" -o "$tmp/good" >"$tmp/good.log" 2>&1 && [ -x "$tmp/good" ]; then
    set +e
    "$tmp/good"
    good_rc=$?
    set -e
    if [ "$good_rc" -eq 42 ]; then ok "named and generic declared types compile"; else bad "generic program exit=$good_rc"; fi
else
    bad "named and generic declared types"
    sed -n '1,12p' "$tmp/good.log"
fi

cat >"$tmp/generic-optional.zag" <<'ZAG'
fn present[V](value: V) ?V { return value; }
fn main() i32 {
    let got: ?i32 = present[i32](42);
    return got orelse 1;
}
ZAG
if "$ZNC" "$tmp/generic-optional.zag" -o "$tmp/generic-optional" >"$tmp/generic-optional.log" 2>&1 &&
   [ -x "$tmp/generic-optional" ]; then
    set +e
    "$tmp/generic-optional"
    generic_optional_rc=$?
    set -e
    if [ "$generic_optional_rc" -eq 42 ]; then
        ok "explicit generic arguments substitute through optional results"
    else
        bad "generic optional program exit=$generic_optional_rc"
    fi
else
    bad "generic optional result substitution"
    sed -n '1,12p' "$tmp/generic-optional.log"
fi

cat >"$tmp/bad.zag" <<'ZAG'
fn ghost(x: Missing) Missing { return x; }
fn main() i32 { return 0; }
ZAG

reject() {
    name=$1; shift
    out="$tmp/$name.out"
    log="$tmp/$name.log"
    rm -f "$out" "$tmp/bad.mlir"
    if ! "$ZNC" "$tmp/bad.zag" -o "$out" "$@" >"$log" 2>&1 &&
       [ ! -e "$out" ] && [ ! -e "$tmp/bad.mlir" ] &&
       grep -q "error\[E0202\]: unknown type 'Missing'" "$log"; then
        ok "$name rejects unknown declared type without artifact"
    else
        bad "$name unknown-type rejection"
        sed -n '1,12p' "$log"
    fi
}

reject native
reject arm64 --target arm64
reject wasm --target wasm
reject gpu-mlir --target gpu-amd
reject gfx1010 --target amdgpu-gfx1010

cat >"$tmp/bad-local.zag" <<'ZAG'
fn main() i32 { let x: Missing = 1; return 0; }
ZAG
if ! "$ZNC" "$tmp/bad-local.zag" -o "$tmp/bad-local" >"$tmp/bad-local.log" 2>&1 &&
   [ ! -e "$tmp/bad-local" ] && grep -q "unknown type 'Missing'" "$tmp/bad-local.log"; then
    ok "explicit local type uses shared authority"
else
    bad "explicit local unknown type"
    sed -n '1,12p' "$tmp/bad-local.log"
fi

reject_expr() {
    name=$1; source=$2
    printf '%s\n' "$source" >"$tmp/$name.zag"
    rm -f "$tmp/$name.out"
    if ! "$ZNC" "$tmp/$name.zag" -o "$tmp/$name.out" >"$tmp/$name.log" 2>&1 &&
       [ ! -e "$tmp/$name.out" ] && grep -q 'error\[E0203\]' "$tmp/$name.log"; then
        ok "$name rejects expression type mismatch without artifact"
    else
        bad "$name expression type mismatch"
        sed -n '1,12p' "$tmp/$name.log"
    fi
}

reject_expr return-mismatch 'fn main() i32 { return "wrong"; }'
reject_expr argument-mismatch 'fn take(x:i32) i32 { return x; } fn main() i32 { return take("wrong"); }'
reject_expr assignment-mismatch 'fn main() i32 { let x:i32=1; x="wrong"; return x; }'
reject_expr operator-mismatch 'fn main() i32 { let x:bool=true; return x + 1; }'

cat >"$tmp/missing-return.zag" <<'ZAG'
fn main() i32 { return missing; }
ZAG
if ! "$ZNC" check "$tmp/missing-return.zag" --strict >"$tmp/check.log" 2>&1 &&
   grep -Fq "error[E0205]: unknown identifier 'missing' in return from function main" "$tmp/check.log" &&
   ! "$ZNC" "$tmp/missing-return.zag" -o "$tmp/missing-return" >"$tmp/build.log" 2>&1 &&
   grep -Fq "error[E0205]: unknown identifier 'missing'" "$tmp/build.log" &&
   [ ! -e "$tmp/missing-return" ]; then
    ok "check and build reject an unbound return name before lowering"
else
    bad "unbound return name"
fi

cat >"$tmp/bound-return.zag" <<'ZAG'
fn apply(f: fn() i32) i32 { return f(); }
fn pick(x: ?i32) i32 { if (x) |value| { return value; } return 0; }
fn main() i32 {
    let x: i32 = 42;
    return apply(fn[x]() i32 { return x; });
}
ZAG
if "$ZNC" check "$tmp/bound-return.zag" --strict >"$tmp/bound.log" 2>&1; then
    ok "return names include optional and closure captures"
else
    bad "bound return names"
    sed -n '1,12p' "$tmp/bound.log"
fi

reject_name() {
    label=$1
    printf '%s\n' "$2" >"$tmp/name.zag"
    rm -f "$tmp/name.out"
    if ! "$ZNC" check "$tmp/name.zag" --strict >"$tmp/name.log" 2>&1 &&
       grep -Fq "error[E0205]: unknown identifier 'missing'" "$tmp/name.log" &&
       ! "$ZNC" "$tmp/name.zag" -o "$tmp/name.out" >"$tmp/name-build.log" 2>&1 &&
       grep -Fq "error[E0205]: unknown identifier 'missing'" "$tmp/name-build.log" &&
       [ ! -e "$tmp/name.out" ]; then
        ok "$label"
    else
        bad "$label"
        cat "$tmp/name.log"
    fi
}

reject_name unused-capture 'fn apply(f:fn() i32) i32 { return f(); } fn main() i32 { return apply(fn[missing]() i32 { return 1; }); }'
reject_name late-capture 'fn apply(f:fn() i32) i32 { return f(); } fn main() i32 { let y = apply(fn[missing]() i32 { return missing; }); let missing:i32 = 1; return y; }'
reject_name compound 'fn main() i32 { return 1 + missing; }'
reject_name initializer 'fn main() i32 { let missing:i32 = missing; return missing; }'
reject_name condition 'fn main() i32 { if (missing) { return 1; } return 0; }'
reject_name target 'fn main() i32 { missing = 3; return 0; }'
reject_name callee 'fn main() i32 { return missing(); }'
reject_name argument 'fn main() i32 { print_int(missing); return 0; }'
reject_name deferred 'fn main() i32 { defer print_int(missing); return 0; }'
reject_name index 'fn main() i32 { let text:[]u8 = "abc"; return text[missing] as i32; }'
reject_name field 'fn main() i32 { return missing.field; }'
reject_name escape 'fn main() i32 { if (true) { let missing:i32 = 1; } return missing; }'
reject_name discard 'fn main() i32 { _ = missing; return 0; }'

reject_name loop-escape 'fn f(x:?i32) i32 { while (x) |missing| { return missing; } return missing; } fn main() i32 { return 0; }'
reject_name switch-escape 'union N { item:i32 } fn f(n:N) i32 { switch (n) { .item => |missing| { return missing; } else => { return missing; } } } fn main() i32 { return 0; }'
reject_name catch-escape 'fn f(x:!i32) i32 { let y:i32 = x catch |missing| missing as i32; return missing; } fn main() i32 { return 0; }'

cat >"$tmp/scope.zag" <<'ZAG'
union N { item:i32 }
fn read_item(n:N) i32 {
    switch (n) {
        .item => |value| { return value; }
        else => { return 0; }
    }
}
fn fallback(x:!i32) i32 { return x catch |err| err as i32; }
fn call(f:fn(i32) i32) i32 { return f(42); }
fn main() i32 { _ = call(next); return 0; }
fn next(x:i32) i32 { return x + 1; }
ZAG
if "$ZNC" check "$tmp/scope.zag" --strict >"$tmp/scope.log" 2>&1; then
    ok "switch and catch scope, callback, forward reference and discard"
else
    bad "local and function scope"
    cat "$tmp/scope.log"
fi

cat >"$tmp/word-slice.zag" <<'ZAG'
fn main() i32 {
    let words: []i32 = zalloc_i(5);
    words[2] = 42;
    let tail: []i32 = words[2..];
    print_u32(tail[0] as u32);
    print_float(sinl(0.0) + cosl(0.0) + sqrtl(4.0));
    zfree_i(words);
    return 0;
}
ZAG
if "$ZNC" check "$tmp/word-slice.zag" --strict >"$tmp/word-slice.log" 2>&1 &&
   "$ZNC" "$tmp/word-slice.zag" -o "$tmp/word-slice" >>"$tmp/word-slice.log" 2>&1 &&
   [ "$("$tmp/word-slice")" = "$(printf '42\n3\n')" ]; then
    ok "typed slice allocation and legacy native builtin names"
else
    bad "typed slice allocation and unsigned print builtins"
    cat "$tmp/word-slice.log"
fi

reject_diagnostic() {
    local label=$1 needle=$2 source=$3
    printf '%s\n' "$source" >"$tmp/diagnostic.zag"
    rm -f "$tmp/diagnostic.out"
    if ! "$ZNC" check "$tmp/diagnostic.zag" --strict --no-zagd >"$tmp/check.log" 2>&1 &&
       grep -Fq "$needle" "$tmp/check.log" &&
       ! "$ZNC" "$tmp/diagnostic.zag" --no-zagd -o "$tmp/diagnostic.out" >"$tmp/build.log" 2>&1 &&
       grep -Fq "$needle" "$tmp/build.log" && [ ! -e "$tmp/diagnostic.out" ]; then
        ok "$label"
    else
        bad "$label"
        cat "$tmp/check.log" "$tmp/build.log"
    fi
}

reject_diagnostic field-read "error[E0206]: unknown field 'bad' on Point" \
    'struct Point { x:i32 } fn main() i32 { let p=Point{.x=42}; return p.bad; }'
reject_diagnostic field-write "error[E0206]: unknown field 'bad' on Point" \
    'struct Point { x:i32 } fn main() i32 { let p:Point=Point{.x=1}; p.bad=2; return p.x; }'
reject_diagnostic field-init "error[E0206]: unknown field 'bad' on Point" \
    'struct Point { x:i32 } fn main() i32 { let p=Point{.x=1,.bad=3}; return p.x; }'
reject_diagnostic generic-field "error[E0206]: unknown field 'bad' on Box[i32]" \
    'struct Box[T] { value:T } fn read(x:Box[i32]) i32 { return x.bad; } fn main() i32 { return 0; }'
reject_diagnostic pointer-field "error[E0206]: unknown field 'bad' on Point" \
    'struct Point { x:i32 } fn read(x:*Point) i32 { return x.*.bad; } fn main() i32 { return 0; }'
reject_diagnostic runtime-typo "error[E0205]: unknown identifier '_zag_argcc'" \
    'fn main() i32 { return _zag_argcc(); }'
reject_diagnostic intrinsic-typo "error[E0205]: unknown identifier '@strEqq'" \
    'fn main() i32 { return @strEqq("x","x") as i32; }'
reject_diagnostic internal-typo "error[E0205]: unknown identifier '__missing'" \
    'fn main() i32 { return __missing(); }'

cat >"$tmp/declared.zag" <<'ZAG'
fn _zag_custom(x:i32) i32 { return x; }
fn __custom(x:[]u8) i32 { return _zag_custom(x.len); }
fn main() i32 { if (@strEq("x","x")) { return __custom("ok"); } return 0; }
ZAG
if "$ZNC" check "$tmp/declared.zag" --strict --no-zagd >"$tmp/declared.log" 2>&1; then
    ok "declared prefixed functions, intrinsic and slice property"
else
    bad "declared prefixed functions"
    cat "$tmp/declared.log"
fi

echo "════ typed-authority pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
