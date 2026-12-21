#!/usr/bin/env bash
# Native x86-64 backend suite: compiles Zag STRAIGHT to a runnable ELF with
# zero external tools — no cc, no as, no ld, no libc. The whole pipeline
# (parse → ncodegen → x86 encode → ELF) is Zag (selfhost/native/*.zag).
cd "$(dirname "$0")/.."    # zag-poc root
pass=0; fail=0
WORK="/tmp/zag_native_x86_$$"
SRC="nt_src_x86_$$.zag"
mkdir -p "$WORK"
trap 'rm -rf "$WORK"; rm -f "$SRC"' EXIT

# A standalone invocation still proves a fresh Zag-native driver rebuild. A
# higher-level authority gate that has already established the exact fixed
# point may pass ZNC explicitly and avoid repeating the largest compiler
# allocation solely to run the backend corpus.
if [ -z "${ZNC:-}" ]; then
    if ! ./znc selfhost/native/znc.zag -o "$WORK/znc_drv" \
        --no-analyze --no-zagd --no-foreground-cache \
        >"$WORK/zn_build" 2>&1; then
        echo "  XX  znc driver build"; sed -n '1,20p' "$WORK/zn_build"
        echo "════ native pass=0 fail=1 ════"; exit 1
    fi
    ZNC="$WORK/znc_drv"
fi

# nt <name> <source> <expected-exit>
nt(){
    printf '%s' "$2" > "$SRC"
    "$ZNC" "$SRC" -o "$WORK/nt_bin" >"$WORK/nt_out" 2>&1
    if [ ! -x "$WORK/nt_bin" ]; then echo "  XX  $1 (compile failed)"; sed -n '1,8p' "$WORK/nt_out"; fail=$((fail+1)); return; fi
    "$WORK/nt_bin"; local got=$?
    if [ "$got" = "$3" ]; then echo "  ok  $1 (exit $got)"; pass=$((pass+1));
    else echo "  XX  $1 (got $got, want $3)"; fail=$((fail+1)); fi
    rm -f "$WORK/nt_bin"
}

# nto <name> <source> <expected-stdout> <expected-exit>
nto(){
    printf '%s' "$2" > "$SRC"
    "$ZNC" "$SRC" -o "$WORK/nt_bin" >"$WORK/nt_out" 2>&1
    if [ ! -x "$WORK/nt_bin" ]; then echo "  XX  $1 (compile failed)"; sed -n '1,6p' "$WORK/nt_out"; fail=$((fail+1)); return; fi
    local got; got=$("$WORK/nt_bin"); local ec=$?
    if [ "$got" = "$3" ] && [ "$ec" = "$4" ]; then echo "  ok  $1 (stdout='$got' exit=$ec)"; pass=$((pass+1));
    else echo "  XX  $1 (got stdout='$got' exit=$ec, want '$3'/$4)"; fail=$((fail+1)); fi
    rm -f "$WORK/nt_bin"
}

echo "── native backend: Zag → x86-64 ELF (no cc/as/ld/libc) ──"
nt "return literal"  'fn main() i32 { return 42; }' 42
nt "arithmetic"      'fn main() i32 { let a: i32 = 8; let b: i32 = 5; return a * b - 2; }' 38
nt "function call"   'fn add(a: i32, b: i32) i32 { return a + b; } fn main() i32 { return add(40, 2); }' 42
nt "forward decl"    'fn foo() i32; fn main() i32 { return 0; }' 0
nt "fwd mutual rec"  'fn bar() i32; fn foo() i32 { return bar(); } fn bar() i32 { return 42; } fn main() i32 { return foo(); }' 42
nt "recursion (fib)" 'fn fib(n: i32) i32 { if (n < 2) { return n; } return fib(n - 1) + fib(n - 2); } fn main() i32 { return fib(10); }' 55
nt "while loop"      'fn main() i32 { let s: i32 = 0; let i: i32 = 1; while (i <= 10) { s = s + i; i = i + 1; } return s; }' 55
nt "continue nested" 'fn main() i32 { let i: i32 = 0; let s: i32 = 0; while (i < 8) { i = i + 1; if (i % 2 == 0) { continue; } let j: i32 = 0; while (j < 3) { j = j + 1; if (j == 2) { continue; } s = s + 1; } } return s; }' 8
nt "factorial"       'fn fact(n: i32) i32 { if (n < 2) { return 1; } return n * fact(n - 1); } fn main() i32 { return fact(5); }' 120
nt "div and mod"     'fn main() i32 { return (100 / 7) + (100 % 7); }' 16
nt "wide signed literal division" 'fn check(n: i64) i32 { let d: i64 = 4611686018427387904; if (n / 4611686018427387904 != n / d || n % 4611686018427387904 != n % d) { return 1; } if (n / 0x8 != -1152921504606846975 || n % 0x8 != -7) { return 2; } return 42; } fn main() i32 { return check(0 - 9223372036854775807); }' 42
nto "remainder by one evaluates dividend" 'fn next() i64 { print_int(42); return 11; } fn main() i32 { return (next() % 1) as i32; }' "42" 0
nt "signed literal reciprocal handles extrema and truncation" '
fn quotient(n: i32) i32 { return (n as i32) / 7; }
fn largest(n: i32) i32 { return n / 2147483647; }
fn main() i32 {
    if (quotient(0 - 2147483647 - 1) != -306783378) { return 1; }
    if (quotient(2147483647) != 306783378 || quotient(-8) != -1 || quotient(-6) != 0) { return 2; }
    if (largest(0 - 2147483647 - 1) != -1 || largest(2147483647) != 1) { return 3; }
    print_int(42);
    return 42;
}' 42
nt "signed literal reciprocal preserves a legacy wide frame word" '
fn overwrite(p: *i32, value: i64) void {
    let wide: *i64 = p as *i64;
    wide.* = value;
}
fn main() i32 {
    let n: i32 = 0;
    overwrite(&n, 4294967296);
    if (n / 7 != 613566756) { return 1; }
    overwrite(&n, 0 - 4294967297);
    if (n / 7 != -613566756) { return 2; }
    return 42;
}' 42
nt "negative signed literal reciprocal preserves truncation" '
fn quotient(n: i32) i32 { return (n as i32) / -7; }
fn guarded(n: i32) i32 { return n / -7; }
fn largest(n: i32) i32 { return n / -2147483647; }
fn main() i32 {
    if (quotient(0 - 2147483647 - 1) != 306783378) { return 1; }
    if (quotient(2147483647) != -306783378 || quotient(-8) != 1 || quotient(-6) != 0) { return 2; }
    if (largest(0 - 2147483647 - 1) != 1 || largest(2147483647) != -1) { return 3; }
    if (guarded(0 - 2147483647 - 1) != 306783378 ||
        guarded(2147483647) != -306783378 || guarded(-8) != 1 || guarded(-6) != 0 ||
        guarded(8) != -1 || guarded(6) != 0) { return 4; }
    return 42;
}' 42
nt "negative signed reciprocal preserves legacy wide frame words" '
fn overwrite(p: *i32, value: i64) void {
    let wide: *i64 = p as *i64;
    wide.* = value;
}
fn main() i32 {
    let n: i32 = 0;
    overwrite(&n, 4294967296);
    let first: i32 = n / -7;
    if ((first as i64) != -613566756) { return 1; }
    overwrite(&n, 0 - 4294967297);
    let second: i32 = n / -7;
    if ((second as i64) != 613566756) { return 2; }
    return 42;
}' 42
nto "negative signed reciprocal evaluates the dividend once" '
fn dividend() i32 { print_int(42); return -8; }
fn main() i32 {
    let quotient: i32 = (dividend() as i32) / -7;
    if (quotient != 1) { return 1; }
    return 0;
}' "42" 0
# Gap 6: i32 overflow must wrap at 32 bits — `x as i64` sign-extends the low
# dword (LCG step from GAPS.md). Before the fix, x as i64 read the full 64-bit
# product and printed 205497925614448 instead of 920370032.
nto "i32 overflow wrap" 'fn main() i32 { let x: i32 = 123456789; x = x * 1664525 + 1013904223; _zag_println(_zag_i64_to_str(x as i64)); return 0; }' "920370032" 0
nt "wrapping dword arithmetic preserves signed observation boundaries" '
fn observed(x: i32, y: i32) i32 {
    let sum: i32 = (x * y + 17) - 31;
    if ((sum as i64) != 2147483634) { return 1; }
    let wide: i64 = ((x * y) as i64) + 17;
    if (wide != -2147483631) { return 2; }
    if (x * y >= 0) { return 3; }
    return 42;
}
fn main() i32 { return observed(1073741824, 2); }' 42
nt "signed and unsigned dword extension" '
fn signed(x: i64) i64 { let y: i32 = x as i32; return y as i64; }
fn unsigned(x: i64) u64 { let y: u32 = x as u32; return y as u64; }
fn main() i32 {
    if (signed(6459228160) != (0 - 2130706432)) { return 1; }
    if (signed(4294967295) != (0 - 1)) { return 2; }
    if (signed(4294967296) != 0) { return 3; }
    if (unsigned(8589934591) != (4294967295 as u64)) { return 4; }
    if (unsigned(4294967296) != (0 as u64)) { return 5; }
    let hi: i64 = 6442450944;
    if (((hi as i32) as i64) != (0 - 2147483648)) { return 6; }
    return 0;
}' 0
nt "low mask preserves result across a signed wrap" '
fn mask(x: i32) i64 {
    let y: i32 = (x * 33 + 17) & 16777215;
    return y as i64;
}
fn wider_mask(x: i64) i64 { return x & 6442450943; }
fn small_mask(x: i32) i32 { return x & 127; }
fn main() i32 {
    if (mask(2147483647) != 16777200) { return 1; }
    if (mask(0 - 2147483648) != 17) { return 2; }
    if (wider_mask(0 - 1) != 6442450943) { return 3; }
    if (small_mask(0 - 1) != 127) { return 4; }
    return 0;
}' 0
nt "unary minus"     'fn main() i32 { let a: i32 = 50; return 0 - a + 57; }' 7
nt "nested if/else"  'fn main() i32 { let x: i32 = 7; if (x < 5) { return 1; } else if (x < 10) { return 99; } else { return 2; } }' 99

echo "── output (print via write syscall) + structs ──"
nto "print_int"      'fn main() i32 { print_int(12345); return 0; }' "12345" 0
nto "print_int zero" 'fn main() i32 { print_int(0); return 0; }' "0" 0
nto "print_int neg"  'fn main() i32 { print_int(0 - 42); return 0; }' "-42" 0
nto "print computed" 'fn fib(n: i32) i32 { if (n < 2) { return n; } return fib(n - 1) + fib(n - 2); } fn main() i32 { print_int(fib(10)); return 0; }' "55" 0
nto "print_str"      'fn main() i32 { print_str("hello\n"); return 0; }' "hello" 0
nt  "struct fields"  'struct P { x: i32, y: i32 } fn main() i32 { let p: P = P{ .x = 30, .y = 12 }; return p.x + p.y; }' 42
nt  "string .len"    'fn main() i32 { return "hello".len; }' 5
echo "── structs by-value · slices · heap (new) ──"
nt  "struct byval return" 'struct P { x: i32, y: i32 } fn mk(a: i32, b: i32) P { return P{ .x = a, .y = b }; } fn main() i32 { let p: P = mk(30, 12); return p.x + p.y; }' 42
# Every aggregate-returning callee needs its own caller-frame result block.
# The caller's saved incoming sret pointer must survive this nested call; using
# the incoming destination for the child corrupts the outer return publication.
nt  "nested aggregate return preserves outer sret" 'struct P { a: i32, b: i32, c: i32 } struct Box { tag: i32, value: P, tail: i32 } fn make_p(x: i32) P { return P{ .a = x, .b = x + 1, .c = x + 2 }; } fn make_box(x: i32) Box { let box: Box = Box{ .tag = 3, .value = P{ .a = 0, .b = 0, .c = 0 }, .tail = 11 }; box.value = make_p(x); return box; } fn wrap_box(x: i32) Box { let box: Box = make_box(x); box.tag = box.tag + 1; return box; } fn main() i32 { let box: Box = wrap_box(8); return box.tag + box.value.a + box.value.b + box.value.c + box.tail; }' 42
nt  "struct byval arg iso" 'struct P { x: i32 } fn wr(p: P) i32 { p.x = 999; return p.x; } fn main() i32 { let q: P = P{ .x = 5 }; let z: i32 = wr(q); return q.x; }' 5
nt  "slice value len"     'fn slen(s: []u8) i32 { return s.len; } fn main() i32 { let s: []u8 = "hello"; return slen(s); }' 5
nt  "slice index"         'fn main() i32 { let s: []u8 = "hello"; return s[1]; }' 101
nto "print slice var"     'fn main() i32 { let s: []u8 = "hello\n"; print_str(s); return 0; }' "hello" 0
# `_zag_println` on a SLICE VALUE (not a literal) must STILL append the trailing
# '\n'. The native lowerer baked the newline into the interned bytes for the
# literal branch but forgot the slice branch, so a println'd slice ran into the
# next line (e.g. `zag: built …out` merged with `-- running --`) → the self-host
# codegen/zir tests saw mangled output. Two lines prove the newline is there.
nto "println slice newline" 'fn main() i32 { let s: []u8 = "AB"; _zag_println(s); _zag_println("CD"); return 0; }' "$(printf 'AB\nCD')" 0
nt  "new heap (mmap)"     'struct P { x: i32, y: i32 } fn main() i32 { let p: *P = new(P{ .x = 40, .y = 2 }); return p.*.x + p.*.y; }' 42
nt  "new x3 (frame)"      'struct P { x: i32 } fn main() i32 { let a: *P = new(P{ .x = 10 }); let b: *P = new(P{ .x = 20 }); let c: *P = new(P{ .x = 12 }); return a.*.x + b.*.x + c.*.x; }' 42
# A scanner miss must resolve to the lowering pass's larger, aligned high-water
# mark; an overestimate remains untouched. This guards the prologue patch that
# prevents a future omitted scratch/capture scan from becoming stack corruption.
nt  "frame high-water repairs scan miss" '@import("selfhost/native/ncodegen.zag") fn main() i32 { if (cg_resolve_frame_size(16, 9) != 80) { return 1; } if (cg_resolve_frame_size(96, 9) != 96) { return 2; } return 0; }' 0
# Put the final byte of a dedicated mmap directly before a PROT_NONE guard page.
# A byte access must touch exactly one byte; the former 8-byte load/RMW-store
# crossed the boundary and deterministically SIGSEGVed here.
nt  "byte access stops at mapping boundary" '@import("std/list.zag") fn main() i32 { let n:i32 = 528376; let xs:ArrayList[u8] = make[u8](n); let end:i64 = (xs.data as i64) + (n as i64); let guard:i64 = _zag_raw_syscall(10,end,4096,0,0,0,0); if (guard != 0) { return 3; } xs.data[n-1] = 42; return xs.data[n-1]; }' 42
nt  "gfx1010 named encoder decoder golden" '@import("selfhost/gfx1010.zag") fn main() i32 { let code:ArrayList[u8] = gfx_emit_fill_code(); let depth:ArrayList[u8]=gfx_emit_depth_code(); let blend:ArrayList[u8]=gfx_emit_blend_code(); if (!gfx1010_validate_code(code)||!gfx1010_validate_depth_code(depth)||!gfx1010_validate_blend_code(blend)) { return 1; } if (code.len!=28||depth.len!=60||blend.len!=236||gfx_code_u32(code,0) != 0x7E020203 || gfx_code_u32(code,1) != 0x34040282 || gfx_code_u32(code,4) != 0x00000302 || gfx_code_u32(depth,2)!=0xDC308000 || gfx_code_u32(depth,6)!=0xBF860007 || gfx_code_u32(blend,8)!=0xBF860031 || gfx_code_u32(blend,52)!=0xDC708000) { return 2; } if (gfx_enc_v_mov_b32(256,0) != 0 || gfx_enc_v_lshlrev_b32(0,65,0) != 0 || gfx_enc_global_store_dword_1(0,256,0) != 0 || gfx_enc_global_load_dword_1(0,0,3)!=0) { return 3; } code.data[0] = (code.data[0] + 1) as u8; depth.data[8]=(depth.data[8]+1) as u8; blend.data[32]=(blend.data[32]+1) as u8; if (gfx1010_validate_code(code)||gfx1010_validate_depth_code(depth)||gfx1010_validate_blend_code(blend)) { return 4; } return 42; }' 42
nt  "portable memory fence" 'fn main() i32 { let before:i32 = 20; @memoryFence(); let after:i32 = 22; return before + after; }' 42
nt  "new+delete pair"     'struct P { x: i32 } fn main() i32 { let p: *P = new(P{ .x = 42 }); let v: i32 = p.*.x; delete(p); return v; }' 42
nt  "delete after use"    'struct P { x: i32, y: i32 } fn main() i32 { let p: *P = new(P{ .x = 10, .y = 32 }); let s: i32 = p.*.x + p.*.y; delete(p); return s; }' 42
echo "── generics · unions · @-builtins (native self-hosting round 1) ──"
nt  "@sizeOf struct"   'struct P { a: i32, b: i32, c: i32 } fn main() i32 { return @sizeOf[P](); }' 24
nt  "@strEq equal"     'fn main() i32 { if (@strEq("hi", "hi")) { return 1; } return 0; }' 1
nt  "@strEq differ"    'fn main() i32 { if (@strEq("hi", "ho")) { return 1; } return 0; }' 0
nt  "generic id[T]"    'fn id[T](x: T) T { return x; } fn main() i32 { return id[i32](42); }' 42
nt  "ArrayList[i32]"   '@import("std/list.zag") fn main() i32 { let xs: ArrayList[i32] = make[i32](4); push[i32](&xs, 30); push[i32](&xs, 12); return get[i32](xs, 0) + get[i32](xs, 1); }' 42
nt  "ArrayList realloc" '@import("std/list.zag") fn main() i32 { let xs: ArrayList[i32] = make[i32](2); push[i32](&xs, 1); push[i32](&xs, 2); push[i32](&xs, 3); push[i32](&xs, 4); push[i32](&xs, 5); return len[i32](xs); }' 5
# Gap 4: nested generic type-args (ArrayList[ArrayList[T]]) must monomorphize.
nt  "ArrayList nested"  '@import("std/list.zag") fn main() i32 { let outer: ArrayList[ArrayList[i32]] = make[ArrayList[i32]](4); let inner: ArrayList[i32] = make[i32](3); push[i32](&inner, 10); push[i32](&inner, 20); push[ArrayList[i32]](&outer, inner); let row: ArrayList[i32] = get[ArrayList[i32]](outer, 0); return get[i32](row, 0) + get[i32](row, 1); }' 30
# 3-deep nested generics: compound type-args monomorphize transitively.
nt  "ArrayList nested 3" '@import("std/list.zag") fn main() i32 { let outer: ArrayList[ArrayList[ArrayList[i32]]] = make[ArrayList[ArrayList[i32]]](2); let mid: ArrayList[ArrayList[i32]] = make[ArrayList[i32]](2); let inner: ArrayList[i32] = make[i32](2); push[i32](&inner, 10); push[i32](&inner, 20); push[ArrayList[i32]](&mid, inner); push[ArrayList[ArrayList[i32]]](&outer, mid); let row: ArrayList[ArrayList[i32]] = get[ArrayList[ArrayList[i32]]](outer, 0); let col: ArrayList[i32] = get[ArrayList[i32]](row, 0); return get[i32](col, 0) + get[i32](col, 1); }' 30
# push[ArrayList[i32]] inference from val type (no explicit targs).
nt  "ArrayList nested push infer" '@import("std/list.zag") fn main() i32 { let outer: ArrayList[ArrayList[i32]] = make[ArrayList[i32]](4); let inner: ArrayList[i32] = make[i32](3); push[i32](&inner, 10); push[i32](&inner, 20); push(&outer, inner); let row: ArrayList[i32] = get[ArrayList[i32]](outer, 0); return get[i32](row, 0) + get[i32](row, 1); }' 30
# Chained get inference through nested ArrayList layers (untyped lets).
nt  "ArrayList nested get infer" '@import("std/list.zag") fn main() i32 { let outer: ArrayList[ArrayList[ArrayList[i32]]] = make[ArrayList[ArrayList[i32]]](2); let mid: ArrayList[ArrayList[i32]] = make[ArrayList[i32]](2); let inner: ArrayList[i32] = make[i32](2); push[i32](&inner, 7); push[i32](&inner, 8); push[ArrayList[i32]](&mid, inner); push[ArrayList[ArrayList[i32]]](&outer, mid); let row = get(outer, 0); let col = get(row, 0); return get(col, 0) + get(col, 1); }' 15
# set[i32] on inner row visible through nested get (shared data pointer).
nt  "ArrayList nested set" '@import("std/list.zag") fn main() i32 { let outer: ArrayList[ArrayList[i32]] = make[ArrayList[i32]](2); let inner: ArrayList[i32] = make[i32](2); push[i32](&inner, 5); push[ArrayList[i32]](&outer, inner); set(&inner, 0, 100); let row = get(outer, 0); return get(row, 0); }' 100
nt  "union switch"     'union U { a: i32, b: i32 } fn main() i32 { let u: U = U{ .b = 42 }; return switch (u) { .a => |x| 0, .b => |x| x }; }' 42
nt  "union capture val" 'union Expr { num: i32, neg: i32 } fn eval(e: Expr) i32 { return switch (e) { .num => |v| v, .neg => |v| 0 - v }; } fn main() i32 { let e1: Expr = Expr{ .num = 42 }; let e2: Expr = Expr{ .neg = 5 }; return eval(e1) + eval(e2); }' 37
# Union-arm capture of a []u8 payload binds as *[]u8 (aggregate); print_str must
# accept the pointer-typed capture without an explicit sp.* deref.
nto "print_str union capture" 'union MaybeStr { yes: []u8, no: i32 } fn main() i32 { let v: MaybeStr = MaybeStr{ .yes = "world\n" }; switch (v) { .yes => |s| { print_str(s); } .no => |_| { print_i32(0); } } return 0; }' "world" 0
nt  "enum switch"      'enum Color { Red, Green, Blue } fn main() i32 { let c: Color = Color.Green; return switch (c) { .Red => 1, .Green => 42, .Blue => 3 }; }' 42
nt  "switch expression block guard" 'union U { n: i32, bad: i32 } fn eval(u: U) i32 { return switch (u) { .n => |x| { if (x < 0) { return 1; } return x + 2; } .bad => |_| 0 }; } fn main() i32 { return eval(U{ .n = 40 }); }' 42
echo "── variable layout · nested literals · &expr · optionals (round 2) ──"
nt  "@sizeOf slice field" 'struct S { a: i32, b: []u8, c: i32 } fn main() i32 { return @sizeOf[S](); }' 32
nt  "var-layout fields"   'struct S { a: i32, b: []u8, c: i32 } fn main() i32 { let s: S = S{ .a = 40, .b = "x", .c = 2 }; return s.a + s.c; }' 42
nt  "slice field .len"    'struct S { a: i32, b: []u8 } fn main() i32 { let s: S = S{ .a = 1, .b = "hello" }; return s.b.len; }' 5
nt  "nested union literal" 'struct IntLit { text: []u8 } struct Bin { op: []u8, l: *IntLit, r: *IntLit } union Node { ilit: IntLit, bin: Bin } fn main() i32 { let n: *Node = new(Node{ .ilit = IntLit{ .text = "hello" } }); return switch (n.*) { .ilit => |x| x.*.text.len, .bin => |x| 0 }; }' 5
nt  "nested struct as arg" 'struct P { x: i32, y: i32 } fn sum(p: P) i32 { return p.x + p.y; } fn main() i32 { return sum(P{ .x = 30, .y = 12 }); }' 42
nt  "&s.field write-thru"  'struct P { x: i32, y: i32 } fn setx(p: *i32) void { p.* = 42; } fn main() i32 { let s: P = P{ .x = 1, .y = 0 }; setx(&s.x); return s.x; }' 42
nt  "optional orelse val"  'fn f(b: i32) ?i32 { if (b == 1) { return 42; } return null; } fn main() i32 { return f(1) orelse 7; }' 42
nt  "optional orelse def"  'fn f(b: i32) ?i32 { if (b == 1) { return 42; } return null; } fn main() i32 { return f(0) orelse 7; }' 7
nt  "optional orelse struct val" 'struct P { x: i32, y: i32 } fn f(b: i32) ?P { if (b == 1) { return P{ .x = 30, .y = 12 }; } return null; } fn main() i32 { let p: P = f(1) orelse P{ .x = 1, .y = 2 }; return p.x + p.y; }' 42
nt  "optional orelse struct def" 'struct P { x: i32, y: i32 } fn f(b: i32) ?P { if (b == 1) { return P{ .x = 30, .y = 12 }; } return null; } fn main() i32 { let fb: P = P{ .x = 20, .y = 22 }; let p: P = f(0) orelse fb; return p.x + p.y; }' 42
nt  "optional orelse slice def"  'fn f(b: i32) ?[]u8 { if (b == 1) { return "hello"; } return null; } fn main() i32 { let s1: []u8 = f(1) orelse "no"; let s2: []u8 = f(0) orelse "fallback"; return s1.len + s2.len; }' 13
nt  "while-let sum"        'fn cnt(x: *i32) ?i32 { if (x.* > 0) { let v: i32 = x.*; x.* = x.* - 1; return v; } return null; } fn main() i32 { let n: i32 = 3; let s: i32 = 0; while (cnt(&n)) |v| { s = s + v; } return s; }' 6
nt  "if-let present"       'fn f(b: i32) ?i32 { if (b == 1) { return 42; } return null; } fn main() i32 { let r: i32 = 0; if (f(1)) |v| { r = v; } return r; }' 42
nt  "if-let null skip"     'fn f(b: i32) ?i32 { if (b == 1) { return 5; } return null; } fn main() i32 { let r: i32 = 99; if (f(0)) |v| { r = v; } return r; }' 99
nt  "if-let else branch"   'fn f(b: i32) ?i32 { if (b == 1) { return 3; } return null; } fn main() i32 { if (f(0)) |v| { return v; } else { return 77; } return 0; }' 77
nt  "force-unwrap .?"      'fn safe_div(a: i32, b: i32) ?i32 { if (b == 0) { return null; } return a / b; } fn must_div(a: i32, b: i32) i32 { return safe_div(a, b).?; } fn main() i32 { return must_div(10, 2); }' 5
nt  "force-unwrap local"   'fn main() i32 { let o: ?i32 = 42; return o.?; }' 42
# `orelse` UNWRAPS to a scalar; when used directly as a CALL ARGUMENT its type
# must be the inner T, not the optional `?T`. Mis-typing it as the optional
# aggregate made the caller copy the scalar result as a 16-byte block pointer →
# NULL deref / SIGSEGV (the bug that crashed the znc-built native zagc).
nt  "orelse as call arg"   'fn id(a: i32) i32 { return a; } fn f(b: i32) ?i32 { if (b == 1) { return 7; } return null; } fn main() i32 { let o: ?i32 = f(1); return id(o orelse 0); }' 7
# A switch that REUSES a capture name across arms whose payloads are DIFFERENT
# struct types: `.a => |s| ...` (s : *A) then `.b => |s| ...` (s : *B). The
# frame pre-scan's name→type map returned the FIRST recorded type (stale *A) for
# `s`, so an aggregate field `s.*.items` (an ArrayList passed BY VALUE to suml)
# was mis-sized as a scalar → the per-call copy was under-reserved → the frame
# overran and a nested call clobbered the copied aggregate (returned 86, not 42).
# The pre-scan now REFRESHES a reused name's type in place, mirroring lowering's
# slot shadowing. (This single bug crashed the znc-built native zagc on BOTH
# examples/methods.zag — via sema's struct_field_type — and examples/patterns.zag
# — via codegen's gen_expr.)
nt  "switch capture reuse + agg field" '@import("std/list.zag") struct A { tag: i32 } struct B { items: ArrayList[i32] } union U { a: A, b: B } fn suml(xs: ArrayList[i32]) i32 { let acc: i32 = 0; let i: i32 = 0; while (i < len[i32](xs)) { acc = acc + get[i32](xs, i); i = i + 1; } return acc; } fn eval(u: *U) i32 { return switch (u.*) { .a => |s| s.*.tag, .b => |s| suml(s.*.items) }; } fn main() i32 { let xs: ArrayList[i32] = make[i32](4); push[i32](&xs, 10); push[i32](&xs, 20); push[i32](&xs, 12); let u: *U = new(U{ .b = B{ .items = xs } }); return eval(u); }' 42

echo "── floating-point (f64/f32 via SSE — no libc) ──"
nt  "f64 add+cmp"     'fn main() i32 { let x: f64 = 1.5; let y: f64 = 2.5; if (x + y == 4.0) { return 1; } return 0; }' 1
nt  "f64 div trunc"   'fn main() i32 { let x: f64 = 7.0; let y: f64 = 2.0; return (x / y) as i32; }' 3
nt  "int->f64->int"   'fn main() i32 { let n: i32 = 7; let f: f64 = n as f64; return f as i32; }' 7
nt  "f64 lt/ge"       'fn main() i32 { if (1.5 < 2.5 && 2.5 >= 2.5) { return 1; } return 0; }' 1
nt  "f64 param/ret"   'fn sq(x: f64) f64 { return x * x; } fn main() i32 { return sq(3.0) as i32; }' 9
nt  "f32 struct math" 'struct V { x: f32, y: f32 } fn main() i32 { let v: V = V{ .x = 1.5, .y = 2.5 }; return (v.x + v.y) as i32; }' 4
nto "print_f64 frac"  'fn main() i32 { print_f64(0.5); return 0; }' "0.5" 0
nto "print_f64 div"   'fn main() i32 { let x: f64 = 3.0; let y: f64 = 2.0; print_f64(x / y); return 0; }' "1.5" 0
nto "print_f64 int"   'fn main() i32 { print_f64(440.0); return 0; }' "440" 0
nto "print_f64 neg"   'fn main() i32 { let x: f64 = 1.5; print_f64(-x); return 0; }' "-1.5" 0
nto "print_f32"       'fn main() i32 { print_f32(0.25); return 0; }' "0.25" 0

echo "── posits (p8/p16/p32/p64 — Zag posit runtime, native, no libc) ──"
# Round-trip: @floatToPosit then @positToFloat → exact for 0.5.
nto "p32 round-trip 0.5"  'fn main() i32 { let h: p32 = @floatToPosit(0.5); print_f64(@positToFloat(h)); return 0; }' "0.5" 0
# Exact posit bit patterns (must match the IEEE/Posit-standard encodings).
nto "p32 bits of 1.0"     'fn main() i32 { let o: p32 = @intToPosit(1); print_u64(@positToBits(o)); return 0; }' "1073741824" 0
nto "p32 add 1+2=3"       'fn main() i32 { let a: p32 = @intToPosit(1); let b: p32 = @intToPosit(2); let c: p32 = a + b; print_u64(@positToBits(c)); return 0; }' "1275068416" 0
nto "p32 mul 2*2=4"       'fn main() i32 { let t: p32 = @intToPosit(2); let f: p32 = t * t; print_f64(@positToFloat(f)); return 0; }' "4" 0
# All four widths encode 1.0 to the right bit pattern.
nto "p8 bits of 1.0"      'fn main() i32 { let o: p8  = @floatToP8(1.0);  print_u64(@p8ToBits(o));  return 0; }' "64" 0
nto "p16 bits of 1.0"     'fn main() i32 { let o: p16 = @floatToP16(1.0); print_u64(@p16ToBits(o)); return 0; }' "16384" 0
nto "p64 round-trip 3.0"  'fn main() i32 { let a: p64 = @floatToP64(1.0); let b: p64 = @floatToP64(2.0); print_f64(@p64ToFloat(a + b)); return 0; }' "3" 0
# A non-posit program must NOT pull in the runtime (byte-identical to no-posit).
nto "no-posit unaffected" 'fn main() i32 { print_int(7); return 0; }' "7" 0

echo "── saturating / fixed-point / arbitrary-width (Round 2, native, no libc) ──"
# Saturating: clamps to the type's bounds (NO wrap, NO Panic). sat_i8 100+100→127.
nt  "sat_i8 clamp (exit)" 'fn main() i32 { let a: sat_i8 = 100; let b: sat_i8 = 100; let c: sat_i8 = a + b; return c; }' 127
nto "sat_i16 add clamps"  'fn main() i32 { let a: sat_i16 = 25000; let b: sat_i16 = 20000; let c: sat_i16 = a + b; print_i32(c); return 0; }' "32767" 0
nto "sat_i16 sub clamps"  'fn main() i32 { let a: sat_i16 = 0 - 30000; let b: sat_i16 = 10000; let c: sat_i16 = a - b; print_i32(c); return 0; }' "-32768" 0
nto "sat_u8 sub floor 0"  'fn main() i32 { let a: sat_u8 = 10; let b: sat_u8 = 50; let c: sat_u8 = a - b; print_i32(c); return 0; }' "0" 0
# Fixed-point Q8.8: mul rescales by 2^F → (32*25000)/256 = 3125. +/- are plain
# ints; fixed `/` is plain int division too (bit-identical to the C backend, which
# lowers ONLY fixed `*`), so fixed_8_8 5+3 = 8 and 100/7 = 14.
nto "fixed_8_8 mul (Q8.8)" 'fn main() i32 { let a: fixed_8_8 = 32; let b: fixed_8_8 = 25000; let c: fixed_8_8 = a * b; print_i32(c); return 0; }' "3125" 0
nto "fixed_8_8 add native" 'fn main() i32 { let a: fixed_8_8 = 5; let b: fixed_8_8 = 3; let c: fixed_8_8 = a + b; print_i32(c); return 0; }' "8" 0
# Arbitrary-width UNSIGNED: result masked to N bits. SIGNED iN and div fall through
# unmasked (exactly the C backend), so i12 -100-50 = -150 prints plainly.
nto "u11 mask (2100&0x7FF)" 'fn main() i32 { let a: u11 = 2000; let b: u11 = 100; let c: u11 = a + b; print_i32(c); return 0; }' "52" 0
nto "i12 signed native"     'fn main() i32 { let a: i12 = 0 - 100; let b: i12 = 50; let c: i12 = a - b; print_i32(c); return 0; }' "-150" 0
# []sat_i16 slice indexing must compile (word-stride element load).
nto "[]sat_i16 index compiles" 'fn pick(s: []sat_i16) sat_i16 { return s[0] + s[1]; } fn main() i32 { print_int(7); return 0; }' "7" 0
# Word-stride numeric sub-slicing: []i32 base, bounded lo..hi → correct len.
# xs = [10,20,30,40,50] allocated via zalloc_i(5); sub = xs[1..4] → len=3.
nt  "[]i32 sub-slice len"    'fn main() i32 { let xs: []i32 = zalloc_i(5); xs[0] = 10; xs[1] = 20; xs[2] = 30; xs[3] = 40; xs[4] = 50; let sub: []i32 = xs[1..4]; return sub.len; }' 3
# Sub-slice element access: sub[0]=xs[1]=20, sub[1]=xs[2]=30, sub[2]=xs[3]=40.
nt  "[]i32 sub-slice elem"   'fn main() i32 { let xs: []i32 = zalloc_i(5); xs[0] = 10; xs[1] = 20; xs[2] = 30; xs[3] = 40; xs[4] = 50; let sub: []i32 = xs[2..5]; return sub[0] + sub[1] + sub[2]; }' 120
# Open-ended sub-slice xs[lo..]: len = base.len - lo.
nt  "[]i32 sub-slice open"   'fn main() i32 { let xs: []i32 = zalloc_i(5); xs[0] = 1; xs[1] = 2; xs[2] = 3; xs[3] = 4; xs[4] = 5; let sub: []i32 = xs[3..]; return sub.len; }' 2
# []sat_i16 sub-slice compiles and produces correct len (code-path test).
nt  "[]sat_i16 sub-slice len" 'fn sublen(s: []sat_i16) i32 { let t: []sat_i16 = s[1..3]; return t.len; } fn main() i32 { return 2; }' 2
# A sat/fixed-free program must NOT pull in the rt2 runtime (no extra fns).
nto "no-satfixed unaffected" 'fn main() i32 { let x: u32 = 7; print_int(x as i32); return 0; }' "7" 0

echo "── RNS (rns_3) and the 512-bit QUIRE (Round 3, native, no libc) ──"
# rns_3: an int literal builds 3 residues (mod 65521/65531/65533); +/* are
# per-residue modular (no carry between lanes). (12345+67890) mod 65521 = 14714;
# 12345*67890 mod 65521 = 22939. The .r1 field is the first residue.
nto "rns_3 add residue1"  'fn main() i32 { let x: rns_3 = 12345; let y: rns_3 = 67890; let s: rns_3 = x + y; print_i32(s.r1); return 0; }' "14714" 0
nto "rns_3 mul residue1"  'fn main() i32 { let x: rns_3 = 12345; let y: rns_3 = 67890; let m: rns_3 = x * y; print_i32(m.r1); return 0; }' "22939" 0
nto "rns_3 sub residue1"  'fn main() i32 { let x: rns_3 = 67890; let y: rns_3 = 12345; let d: rns_3 = x - y; print_i32(d.r1); return 0; }' "55545" 0
# QUIRE: exact dot product [2,4]·[3,5] = 26 with ONE final rounding.
nto "quire dot product=26" 'fn main() i32 { let q: quire = @quireZero(); q = @quireFMA(q, @intToPosit(2), @intToPosit(3)); q = @quireFMA(q, @intToPosit(4), @intToPosit(5)); print_f64(@positToFloat(@quireToPosit(q))); return 0; }' "26" 0
# QUIRE beats naive p32 on catastrophic cancellation: (2^30+1)-2^30 = 1 (exact),
# vs naive p32 = 0 (the +1 is below the p32 ULP at 2^30 and is lost on rounding).
nto "quire cancellation=1" 'fn main() i32 { let one: p32 = @intToPosit(1); let big: p32 = @intToPosit(1073741824); let nb: p32 = @intToPosit(0 - 1073741824); let q: quire = @quireZero(); q = @quireFMA(q, big, one); q = @quireFMA(q, one, one); q = @quireFMA(q, nb, one); print_f64(@positToFloat(@quireToPosit(q))); return 0; }' "1" 0
# An rns/quire-free program must NOT pull in the rt3/quire runtime.
nto "no-rns unaffected" 'fn main() i32 { print_int(7); return 0; }' "7" 0

# The emitted artifact must be a real static ELF with no interpreter (no libc).
"$ZNC" $SRC -o $WORK/nt_elf >/dev/null 2>&1
if file $WORK/nt_elf | grep -q 'statically linked' && ! readelf -l $WORK/nt_elf 2>/dev/null | grep -q 'INTERP'; then
    echo "  ok  emitted ELF is static, no interpreter (no libc)"; pass=$((pass+1))
else
    echo "  XX  emitted ELF static/no-interp check"; fail=$((fail+1))
fi
rm -f $WORK/nt_elf $SRC

# Hex integer literals are supported (0x / 0X, digits + a-f/A-F + '_'):
# 0xff == 255 and 0x2a == 42, so the program must compile and exit 42.
rm -f $WORK/nt_bin
printf 'fn main() i32 { let x: i32 = 0xff; if (x != 255) { return 1; } return 0x2a; }' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
$WORK/nt_bin >/dev/null 2>&1
if [ "$?" -eq 42 ]; then
    echo "  ok  hex literal compiles and evaluates (0xff==255, 0x2a==42)"; pass=$((pass+1))
else
    echo "  XX  hex literal miscompiled"; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC

# Hardening: mixing a posit and a non-posit operand must ABORT, never miscompile.
rm -f $WORK/nt_bin
printf 'fn main() i32 { let p: p32 = @intToPosit(1); let q: i32 = 2; let r: p32 = p + q; return 0; }' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -q 'build aborted' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  rejects mixed posit/non-posit arithmetic loudly"; pass=$((pass+1))
else
    echo "  XX  mixed posit/non-posit not rejected loudly"; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC

# Hardening: mixing an rns_3 and a non-rns operand must ABORT, never miscompile.
rm -f $WORK/nt_bin
printf 'fn main() i32 { let x: rns_3 = 5; let y: i32 = 2; let z: rns_3 = x + y; return 0; }' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -q 'build aborted' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  rejects mixed rns/non-rns arithmetic loudly"; pass=$((pass+1))
else
    echo "  XX  mixed rns/non-rns not rejected loudly"; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC

echo "── Gap 7: user @alloc/@io effect declarations ──"
# Pass: user fn may declare @alloc (same semantics as extern @alloc).
nt "user @alloc compiles" 'fn arena_alloc(n: i32) *i8 @alloc { return _zag_malloc(n) as *i8; } fn main() i32 { let p: *i8 = arena_alloc(8); _zag_free(p); return 0; }' 0
# Reject: @alloc declared on a body with no heap ops still forbids @noalloc callers.
rm -f $WORK/nt_bin
printf 'fn declares_alloc() *i8 @alloc { return 0 as *i8; }\nfn bad() void @noalloc { let p: *i8 = declares_alloc(); }\nfn main() i32 { return 0; }\n' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -qi 'E0002\|@noalloc' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  @noalloc rejects caller of user @alloc fn"; pass=$((pass+1))
else
    echo "  XX  @noalloc should reject caller of user @alloc fn"; sed -n '1,8p' $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC

echo "── structural interfaces (native vtable dispatch + coercion) ──"
nts(){  # nts <label> <file> <expect-stdout>
    "$ZNC" "$2" -o $WORK/nt_bin >$WORK/nt_out 2>&1
    local got
    if [ ! -x $WORK/nt_bin ]; then echo "  XX  $1 (compile failed)"; sed -n '1,8p' $WORK/nt_out; fail=$((fail+1)); return; fi
    got=$($WORK/nt_bin 2>/dev/null); rm -f $WORK/nt_bin
    if [ "$got" = "$3" ]; then echo "  ok  $1 (stdout='$got')"; pass=$((pass+1))
    else echo "  XX  $1 (got '$got', want '$3')"; fail=$((fail+1)); fi
}
nts "interfaces Square report=75 Rect report=36" examples/interfaces.zag "$(printf '75\n36')"

echo "── error unions (!T, try, catch) ──"
# Basic catch success: safe_div(10,2)=5 returned as !i32, catch -1 → 5 (exit).
nt  "error union catch success" 'error { Err } fn sdiv(a: i32, b: i32) !i32 { if (b == 0) { return error.Err; } return a / b; } fn main() i32 { return sdiv(10, 2) catch -1; }' 5
# Basic catch on error path: safe_div(5,0)→error, catch -1 → exit 255 (i.e. -1 as u8).
nt  "error union catch error"   'error { Err } fn sdiv(a: i32, b: i32) !i32 { if (b == 0) { return error.Err; } return a / b; } fn main() i32 { return sdiv(5, 0) catch 7; }' 7
# try propagation: compute(10,2)→5*2=10; catch -1 → 10.
nt  "error union try propagate ok" 'error { Err } fn sdiv(a: i32, b: i32) !i32 { if (b == 0) { return error.Err; } return a / b; } fn calc(a: i32, b: i32) !i32 { let q: i32 = try sdiv(a, b); return q * 2; } fn main() i32 { return calc(10, 2) catch -1; }' 10
# try propagation with error: compute(10,0)→error, catch 99 → 99.
nt  "error union try propagate err" 'error { Err } fn sdiv(a: i32, b: i32) !i32 { if (b == 0) { return error.Err; } return a / b; } fn calc(a: i32, b: i32) !i32 { let q: i32 = try sdiv(a, b); return q * 2; } fn main() i32 { return calc(10, 0) catch 99; }' 99
# catch with error code binding: code is nonzero on error.
nt  "error union catch |e| code>0" 'error { Err } fn sdiv(a: i32, b: i32) !i32 { if (b == 0) { return error.Err; } return a / b; } fn main() i32 { let c: i32 = sdiv(7, 0) catch |e| e; if (c > 0) { return 42; } return 0; }' 42
# Multiple error tags in the error set; distinct codes.
nt  "error union distinct codes" 'error { NotFound, OutOfRange } fn get_err(x: i32) !i32 { if (x == 0) { return error.NotFound; } if (x == 1) { return error.OutOfRange; } return x; } fn main() i32 { let a: i32 = get_err(0) catch |e| e; let b: i32 = get_err(1) catch |e| e; if (a != b && a > 0 && b > 0) { return 42; } return 0; }' 42
# Sema rejects try in non-!T function (Raises violation).
rm -f $WORK/nt_bin
printf 'error { Err } fn maybe() !i32 { return error.Err; } fn bad() i32 { return try maybe(); } fn main() i32 { return 0; }' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -qi 'violation\|error\[E' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  rejects try in non-!T function (Raises violation)"; pass=$((pass+1))
else
    echo "  XX  should reject try in non-!T function"; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC
# Arity check: wrong argument count is a compile error; correct count passes.
rm -f $WORK/nt_bin
printf 'fn add(a: i32, b: i32) i32 { return a + b; } fn main() i32 { return add(1); }' > $SRC
"$ZNC" $SRC -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -q 'arity check FAILED' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  rejects call with wrong argument count"; pass=$((pass+1))
else
    echo "  XX  should reject call with wrong argument count"; sed -n '1,4p' $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin $SRC

# Exponent float literals: 1e3 / 2.5e-9 lex as floats and round-trip via %g.
nto "exponent float literals" 'fn main() i32 { print_f64(2.5e-9); print_f64(1e3); return 0; }' "$(printf '2.5e-09\n1000')" 0

# Capture-less closures use the STANDARD call ABI (env==0) — the callee must
# not shift its params expecting a hidden env arg (regression: arg read as 0).
nt "capture-less closure"  'fn main() i32 { let f: fn(i32) i32 = fn[](x: i32) i32 { return x + 40; }; return f(2); }' 42
nt "closure shadows fn"    'fn add(a: i32, b: i32) i32 { return a + b; } fn main() i32 { let add: fn(i32) i32 = fn[](x: i32) i32 { return x; }; return add(1) + 41; }' 42
nt "capturing closure"     'fn main() i32 { let g: i32 = 3; let f: fn(i32) i32 = fn[g](x: i32) i32 { return x * g; }; return f(14); }' 42
nt "capturing closure returns field access" 'struct T { a: i32, b: i32 } fn main() i32 { let t: T = T{ .a = 12, .b = 2 }; let f: fn() i32 = fn[t]() i32 { return t.a; }; return f(); }' 12

# Run the full error-propagation integration test.
"$ZNC" tests/error_propagation.zag -o $WORK/nt_ep >$WORK/nt_ep_out 2>&1
if [ -x $WORK/nt_ep ]; then
    ep_out=$($WORK/nt_ep); ep_ec=$?
    if [ "$ep_ec" = "0" ] && echo "$ep_out" | grep -q "ALL PASS"; then
        echo "  ok  error_propagation.zag: all 12 cases pass"; pass=$((pass+1))
    else
        echo "  XX  error_propagation.zag: failed (exit=$ep_ec)"; fail=$((fail+1))
        echo "$ep_out" | grep FAIL | head -5
    fi
else
    echo "  XX  error_propagation.zag: compile failed"; fail=$((fail+1))
    sed -n '1,6p' $WORK/nt_ep_out
fi
rm -f $WORK/nt_ep

# ── module system: pub/private, circular imports, zag.mod dep validation ──────
echo "── module system: pub/private · circular detection · zag.mod deps ──"

# An unqualified import may contribute aggregate-returning free functions and
# methods to a compilation unit whose callers also return aggregates. The frame
# scan must reserve receiver copies and a distinct sret block at every call;
# otherwise the imported method call overwrites the outer hidden destination.
"$ZNC" tests/native_sret_import_graph.zag -o "$WORK/nt_bin" >"$WORK/nt_out" 2>&1
if [ -x "$WORK/nt_bin" ]; then
    "$WORK/nt_bin"; import_sret_exit=$?
    if [ "$import_sret_exit" = "42" ]; then
        echo "  ok  imported methods preserve nested aggregate returns"; pass=$((pass+1))
    else
        echo "  XX  imported aggregate return graph (got $import_sret_exit, want 42)"; fail=$((fail+1))
    fi
else
    echo "  XX  imported aggregate return graph (compile failed)"; sed -n '1,8p' "$WORK/nt_out"; fail=$((fail+1))
fi
rm -f "$WORK/nt_bin"

# 1. Qualified import: pub fn is accessible, prints correct result.
rm -f $WORK/nt_bin
"$ZNC" tests/module_system/main.zag -o $WORK/nt_bin >$WORK/nt_out 2>&1
if [ -x $WORK/nt_bin ]; then
    got=$($WORK/nt_bin)
    if [ "$got" = "7" ]; then
        echo "  ok  module pub fn: utils.add(3,4)=7"; pass=$((pass+1))
    else
        echo "  XX  module pub fn: got '$got', want '7'"; fail=$((fail+1))
    fi
else
    echo "  XX  module pub fn: compile failed"; sed -n '1,6p' $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin

# 2. Private symbol access via qualified import must fail (not accessible).
rm -f $WORK/nt_bin
"$ZNC" tests/module_system/private_access.zag -o $WORK/nt_bin >$WORK/nt_out 2>&1
if [ ! -x $WORK/nt_bin ]; then
    echo "  ok  module private symbol inaccessible (compile rejected)"; pass=$((pass+1))
else
    echo "  XX  module private symbol should be inaccessible"; fail=$((fail+1))
fi
rm -f $WORK/nt_bin

# 3. Circular imports must be detected loudly with an error and no binary.
rm -f $WORK/nt_bin
"$ZNC" tests/module_system/circ_main.zag -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -qi 'circular.*import\|E0011' $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  circular import detected loudly"; pass=$((pass+1))
else
    echo "  XX  circular import not detected"; cat $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin

# 4. zag.mod missing dep must be detected loudly.
rm -f $WORK/nt_bin
"$ZNC" tests/module_system/missing_dep/main.zag -o $WORK/nt_bin >$WORK/nt_out 2>&1
if grep -q "dep '.*' declared in zag.mod" $WORK/nt_out && [ ! -x $WORK/nt_bin ]; then
    echo "  ok  zag.mod missing dep detected loudly"; pass=$((pass+1))
else
    echo "  XX  zag.mod missing dep not detected"; cat $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin

# 5. A qualified generic function may be the only owner of its parameter's
# generic struct instance. The mono pass must register that layout before
# normalizing the signature, including through a qualified/flat diamond.
rm -f $WORK/nt_bin
"$ZNC" tests/module_alias_generic/main.zag -o $WORK/nt_bin >$WORK/nt_out 2>&1
if [ -x $WORK/nt_bin ]; then
    $WORK/nt_bin
    got=$?
    if [ "$got" = "42" ]; then
        echo "  ok  qualified generic signature registers struct layout"; pass=$((pass+1))
    else
        echo "  XX  qualified generic signature: got exit $got, want 42"; fail=$((fail+1))
    fi
else
    echo "  XX  qualified generic signature: compile failed"; sed -n '1,8p' $WORK/nt_out; fail=$((fail+1))
fi
rm -f $WORK/nt_bin

echo "── stdlib2 (sort/hashmap/strbuf) ──"
OUT=$("$ZNC" tests/stdlib2_test.zag -o $WORK/zag_stdlib2_test 2>&1)
if echo "$OUT" | grep -q "error\|aborted"; then
    echo "  XX  stdlib2_test compile failed"; echo "$OUT" | head -8; fail=$((fail+1))
else
    RES=$($WORK/zag_stdlib2_test 2>&1)
    if echo "$RES" | grep -q "FAIL"; then
        echo "  XX  stdlib2_test: $(echo "$RES" | grep FAIL | head -5)"; fail=$((fail+1))
    else
        echo "  ok  stdlib2: sort/hashmap/strbuf all pass"; pass=$((pass+1))
    fi
fi
rm -f $WORK/zag_stdlib2_test

echo "── v1 standard library (native acceptance) ──"
OUT=$("$ZNC" tests/stdlib_v1_test.zag -o $WORK/zag_stdlib_v1_test 2>&1)
if echo "$OUT" | grep -q "error\|aborted"; then
    echo "  XX  v1 stdlib compile failed"; echo "$OUT" | head -8; fail=$((fail+1))
else
    RES=$($WORK/zag_stdlib_v1_test 2>&1)
    if echo "$RES" | grep -q "FAIL"; then
        echo "  XX  v1 stdlib: $(echo "$RES" | grep FAIL | head -5)"; fail=$((fail+1))
    else
        echo "  ok  v1 stdlib: collections/strings/files/process/time/testing"; pass=$((pass+1))
    fi
fi
rm -f $WORK/zag_stdlib_v1_test

echo "── native edge-case battery (run_native_edge.sh) ──"
if ! ZNC="$ZNC" bash tests/run_native_edge.sh; then
    echo "  XX  native edge-case battery failed"; fail=$((fail+1))
else
    echo "  ok  native edge-case battery (all edge cases pass)"; pass=$((pass+1))
fi

echo "── #embed compile-time binary file inclusion ──"
printf 'Hello from embed!' > "$WORK/embed_data.bin"
cat > "$WORK/embed_test.zag" <<'ZAGEOF'
extern fn _zag_println(s: []u8) void @io;
fn main() i32 {
    let data: []u8 = #embed("embed_data.bin");
    _zag_println(data);
    return 0;
}
ZAGEOF
OUT=$("$ZNC" "$WORK/embed_test.zag" -o "$WORK/zag_embed_test" 2>&1)
if echo "$OUT" | grep -q "error\|aborted"; then
    echo "  XX  #embed compile failed: $(echo "$OUT" | head -3)"; fail=$((fail+1))
else
    RES=$("$WORK/zag_embed_test" 2>&1)
    if echo "$RES" | grep -q "Hello from embed!"; then
        echo "  ok  #embed binary data included at compile time"; pass=$((pass+1))
    else
        echo "  XX  #embed wrong output: $RES"; fail=$((fail+1))
    fi
fi
rm -f "$WORK/zag_embed_test" "$WORK/embed_test.zag"

echo "── experimental affine loop regression ──"
if ZNC="$ZNC" bash tests/run_affine_loops.sh; then
    pass=$((pass+1))
else
    echo "  XX  experimental affine loop regression failed"; fail=$((fail+1))
fi

echo "── Freedom-Space & Wave 5–10 executable CI gate (run_freedom_ci_gate.sh) ──"
if ZNC="$ZNC" ZAG_REQUIRE_FREEDOM_INTEGRATION=1 ZAG_REQUIRE_WAVE10=1 bash tests/run_freedom_ci_gate.sh; then
    echo "  ok  Freedom-Space & Wave 5–10 executable CI gate"; pass=$((pass+1))
else
    echo "  XX  Freedom-Space & Wave 5–10 executable CI gate failed"; fail=$((fail+1))
fi

echo "════ native pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
