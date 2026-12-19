#!/usr/bin/env bash
# Milestone 9 hardening suite: deterministic grammar/mutation fuzzing and
# differential execution oracle (pure Zag + bash, zero Python/C dependencies).
#
# Phase 1 — Deterministic Grammar/Mutation Fuzzer:
#   Compiles a pure-Zag generator (`fuzz_gen.zag`) and produces hundreds of
#   adversarial edition-2026 and edition-2027 inputs covering malformed UTF-8,
#   embedded NUL bytes, unclosed strings/chars/comments, deeply nested blocks
#   and expressions, invalid `@` annotations, malformed generic brackets,
#   oversized integer literals, mixed Script/strict syntax, and PRNG mutations.
#   Proves `znc` and `znc check` NEVER crash (no signal / exit >= 128, no
#   timeout, no crash diagnostic) and NEVER leave an output artifact on error.
#
# Phase 2 — Differential Execution Oracle:
#   Compiles a pure-Zag generator (`diff_gen.zag`) that emits valid edition-2027
#   programs exercising arithmetic, bitwise ops, shifts, signed/unsigned types,
#   structs, and control flow. Asserts identical exit codes and stdout across:
#     (a) default native x86-64 (`--no-foreground-cache`)
#     (b) `--safety=checked`
#     (c) `--sanitize=memory`
#     (d) foreground-cached builds (cold + warm hit) vs `--no-foreground-cache`
#
# Tunables:
#   ZAG_FUZZ_COUNT   Cases per edition in Phase 1 (default: 128 -> 256 total)
#   ZAG_DIFF_COUNT   Generated programs in Phase 2 (default: 36)
#   ZAG_FUZZ_SEED    Base PRNG seed (default: 20260909)
#   ZAG_FUZZ_TIMEOUT Per-invocation timeout in seconds (default: 8)
set -euo pipefail

cd "$(dirname "$0")/.."
. tests/portable.sh

ZNC=${ZNC:-"$(zag_native_compiler "$PWD")"}
case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac
if [ ! -x "$ZNC" ]; then
  echo "  XX  milestone9-fuzz-diff: compiler not executable: $ZNC" >&2
  exit 2
fi

FUZZ_COUNT=${ZAG_FUZZ_COUNT:-128}
DIFF_COUNT=${ZAG_DIFF_COUNT:-36}
BASE_SEED=${ZAG_FUZZ_SEED:-20260909}
STEP_TIMEOUT=${ZAG_FUZZ_TIMEOUT:-8}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-m9-fuzz-diff.XXXXXX")
cleanup() {
  rm -rf -- "$tmp"
}
trap cleanup EXIT HUP INT TERM

pass=0
fail=0

run_bounded_cmd() {
  local limit=$1
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$limit" "$@"
  else
    zag_run_bounded "$limit" "$@"
  fi
}

check_no_crash_diag() {
  local log_file=$1
  if grep -Eqi 'segmentation fault|assertion failed|panic:|stack overflow|addresssanitizer|double free' "$log_file"; then
    return 1
  fi
  return 0
}

# ══════════════════════════════════════════════════════════════════════════════
# Pure-Zag Generator 1: Deterministic Grammar & Mutation Fuzzer (`fuzz_gen.zag`)
# ══════════════════════════════════════════════════════════════════════════════
mkdir -p "$tmp/gen"
printf 'name = "m9fuzzgen"\nversion = "0"\nedition = "2026"\n' >"$tmp/gen/zag.mod"

cat >"$tmp/gen/fuzz_gen.zag" <<'ZAG_FUZZ_EOF'
extern fn _zag_malloc(n: i64) *u8;
extern fn _zag_free(p: *u8) void;
extern fn _zag_argc() i32;
extern fn _zag_arg(idx: i32) []u8;
extern fn _zag_write_file(path: []u8, content: []u8) i32;

fn parse_i64(s: []u8) i64 {
    let i: i32 = 0;
    let v: i64 = 0;
    while (i < s.len) {
        let ch: i64 = s[i] as i64;
        if (ch >= 48 && ch <= 57) {
            v = v * 10 + (ch - 48);
        }
        i = i + 1;
    }
    return v;
}

fn rng_next(st: *i64) i64 {
    let cur: i64 = st.*;
    let nxt: i64 = ((cur * 1103515245) + 12345) & 2147483647;
    st.* = nxt;
    return nxt;
}

fn emit_byte(buf: *u8, pos: i64, cap: i64, b: i64) i64 {
    if (pos < cap) {
        buf[pos] = (b & 255) as u8;
        return pos + 1;
    }
    return pos;
}

fn emit_str(buf: *u8, pos: i64, cap: i64, s: []u8) i64 {
    let i: i32 = 0;
    let p: i64 = pos;
    while (i < s.len) {
        if (p < cap) {
            buf[p] = s[i];
            p = p + 1;
        }
        i = i + 1;
    }
    return p;
}

fn emit_int(buf: *u8, pos: i64, cap: i64, v: i64) i64 {
    let p: i64 = pos;
    let x: i64 = v;
    if (x < 0) {
        p = emit_byte(buf, p, cap, 45);
        x = 0 - x;
    }
    if (x == 0) {
        return emit_byte(buf, p, cap, 48);
    }
    let tmp: *u8 = _zag_malloc(32);
    let n: i64 = 0;
    while (x > 0) {
        let d: i64 = x % 10;
        tmp[n] = (48 + d) as u8;
        n = n + 1;
        x = x / 10;
    }
    while (n > 0) {
        n = n - 1;
        p = emit_byte(buf, p, cap, tmp[n] as i64);
    }
    _zag_free(tmp);
    return p;
}

// Category 0: Malformed UTF-8 sequences & embedded NUL bytes
fn gen_malformed_utf8(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 6;
    if (variant == 0) {
        p = emit_byte(buf, p, cap, 255);
        p = emit_byte(buf, p, cap, 254);
        p = emit_str(buf, p, cap, "fn main() i32 { return 0; }\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "fn main() i32 { let ");
        p = emit_byte(buf, p, cap, 192);
        p = emit_byte(buf, p, cap, 175);
        p = emit_str(buf, p, cap, ": i32 = ");
        p = emit_byte(buf, p, cap, 237);
        p = emit_byte(buf, p, cap, 160);
        p = emit_byte(buf, p, cap, 128);
        p = emit_str(buf, p, cap, "; return 0; }\n");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "fn main() i32 { print_str(\"");
        p = emit_byte(buf, p, cap, 0);
        p = emit_byte(buf, p, cap, 240);
        p = emit_byte(buf, p, cap, 159);
        p = emit_str(buf, p, cap, "\"); return ");
        p = emit_byte(buf, p, cap, 0);
        p = emit_str(buf, p, cap, "0; }\n");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "// ");
        let k: i64 = 0;
        let count: i64 = 8 + (rng_next(st) % 24);
        while (k < count) {
            p = emit_byte(buf, p, cap, 128 + (rng_next(st) % 128));
            k = k + 1;
        }
        p = emit_str(buf, p, cap, "\nfn ");
        p = emit_byte(buf, p, cap, 226);
        p = emit_byte(buf, p, cap, 130);
        p = emit_str(buf, p, cap, "() i32 { return 1; }\n");
    } else if (variant == 4) {
        let k: i64 = 0;
        let count: i64 = 16 + (rng_next(st) % 48);
        while (k < count) {
            let r: i64 = rng_next(st) % 5;
            if (r == 0) { p = emit_byte(buf, p, cap, 0); }
            else if (r == 1) { p = emit_byte(buf, p, cap, 255); }
            else if (r == 2) { p = emit_byte(buf, p, cap, 193); }
            else if (r == 3) { p = emit_byte(buf, p, cap, 128); }
            else { p = emit_byte(buf, p, cap, 32 + (rng_next(st) % 94)); }
            k = k + 1;
        }
    } else {
        p = emit_str(buf, p, cap, "struct ");
        p = emit_byte(buf, p, cap, 245);
        p = emit_byte(buf, p, cap, 143);
        p = emit_byte(buf, p, cap, 191);
        p = emit_byte(buf, p, cap, 191);
        p = emit_str(buf, p, cap, " { a: i32 }\nfn main() i32 { return 0; }\n");
    }
    return p;
}

// Category 1: Unclosed strings, chars, escape sequences & block comments
fn gen_unclosed_literals(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 6;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "fn main() i32 { let s: []u8 = \"unterminated");
        let n: i64 = 1 + (rng_next(st) % 8);
        let i: i64 = 0;
        while (i < n) {
            p = emit_byte(buf, p, cap, 92);
            i = i + 1;
        }
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "fn main() i32 { let c: u8 = '");
        p = emit_byte(buf, p, cap, 92);
        p = emit_byte(buf, p, cap, 39);
        p = emit_str(buf, p, cap, "abc\nreturn 0; }");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "/* outer /* inner ");
        let n: i64 = 1 + (rng_next(st) % 6);
        let i: i64 = 0;
        while (i < n) {
            p = emit_str(buf, p, cap, "/* comment ");
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "fn main() i32 { return 0; }");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "fn main() i32 { print_str(\"line1\nline2\\xZZ\\u{999999}\"); return 0; }");
    } else if (variant == 4) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: []u8 = \"");
        let i: i64 = 0;
        let n: i64 = 4 + (rng_next(st) % 20);
        while (i < n) {
            p = emit_byte(buf, p, cap, 92);
            p = emit_byte(buf, p, cap, 34);
            i = i + 1;
        }
    } else {
        p = emit_str(buf, p, cap, "fn main() i32 { let c: u8 = '' ; return 0; } // trailing\\");
    }
    return p;
}

// Category 2: Deeply nested blocks, parentheses & expressions
fn gen_deep_nesting(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let depth: i64 = 40 + (rng_next(st) % 100);
    let variant: i64 = rng_next(st) % 4;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "fn main() i32 { return ");
        let i: i64 = 0;
        while (i < depth) {
            p = emit_str(buf, p, cap, "(1 + ");
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "0");
        // Intentionally drop 1..3 closing parens half the time
        let drop: i64 = rng_next(st) % 4;
        i = 0;
        while (i < depth - drop) {
            p = emit_byte(buf, p, cap, 41);
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "; }\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "fn main() i32 ");
        let i: i64 = 0;
        while (i < depth) {
            p = emit_str(buf, p, cap, "{ if (1 == 1) ");
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "{ return 1; }");
        let drop: i64 = 1 + (rng_next(st) % 5);
        i = 0;
        while (i < depth - drop) {
            p = emit_str(buf, p, cap, " }");
            i = i + 1;
        }
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: i32 = 1; return ");
        let i: i64 = 0;
        while (i < depth) {
            let op: i64 = rng_next(st) % 3;
            if (op == 0) { p = emit_str(buf, p, cap, "-"); }
            else if (op == 1) { p = emit_str(buf, p, cap, "!"); }
            else { p = emit_str(buf, p, cap, "~"); }
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "x; }\n");
    } else {
        p = emit_str(buf, p, cap, "fn main() i32 { ");
        let i: i64 = 0;
        while (i < depth) {
            let k: i64 = rng_next(st) % 6;
            if (k == 0) { p = emit_byte(buf, p, cap, 40); }
            else if (k == 1) { p = emit_byte(buf, p, cap, 91); }
            else if (k == 2) { p = emit_byte(buf, p, cap, 123); }
            else if (k == 3) { p = emit_byte(buf, p, cap, 41); }
            else if (k == 4) { p = emit_byte(buf, p, cap, 93); }
            else { p = emit_byte(buf, p, cap, 125); }
            i = i + 1;
        }
        p = emit_str(buf, p, cap, " }\n");
    }
    return p;
}

// Category 3: Invalid `@` annotations & directives
fn gen_invalid_annotations(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 6;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "@import()\n@import(123)\n@import(\"\")\nfn main() i32 { return 0; }\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "@@unknown_attr(@repr(999))\n@cabi_export @cabi struct S { @alloc x: i32 }\nfn main() i32 { return 0; }\n");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "@repr(C, packed, invalid)\n@link()\nfn main() i32 @nonexistent @consumes @returns_owner { return @bad(1, 2); }\n");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: i32 = @ + @123 + @strEq() + @import(\"a\"); return x; }\n");
    } else if (variant == 4) {
        p = emit_str(buf, p, cap, "@");
        let n: i64 = 1 + (rng_next(st) % 16);
        let i: i64 = 0;
        while (i < n) {
            p = emit_str(buf, p, cap, "@");
            i = i + 1;
        }
        p = emit_str(buf, p, cap, " fn main() i32 { return 0; }\n");
    } else {
        p = emit_str(buf, p, cap, "@import(\"../../../../does_not_exist_");
        p = emit_int(buf, p, cap, rng_next(st) % 9999);
        p = emit_str(buf, p, cap, ".zag\")\nfn main() i32 { return 0; }\n");
    }
    return p;
}

// Category 4: Malformed generic brackets & type syntax
fn gen_malformed_generics(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 5;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "struct Box[T, , U] { v: [[[T]]] }\nfn main() i32 { let b: Box[i32 = 0; return 0; }\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "fn id[]() i32 { return 0; }\nfn bad[T[U]](x: T[U) i32 { return 0; }\nfn main() i32 { return id[i32, ](); }\n");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: ");
        let n: i64 = 6 + (rng_next(st) % 24);
        let i: i64 = 0;
        while (i < n) {
            p = emit_str(buf, p, cap, "ArrayList[");
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "i32");
        let drop: i64 = 1 + (rng_next(st) % 4);
        i = 0;
        while (i < n - drop) {
            p = emit_byte(buf, p, cap, 93);
            i = i + 1;
        }
        p = emit_str(buf, p, cap, " = 0; return 0; }\n");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "struct Vec<T> { ptr: *T }\nfn main() i32 { let v: Vec<i32> = Vec<i32>{}; return 0; }\n");
    } else {
        p = emit_str(buf, p, cap, "fn f[T](x: *const *mut ?![[]T]) !?T { return x; }\nfn main() i32 { return f[[]](0); }\n");
    }
    return p;
}

// Category 5: Oversized & malformed numeric literals
fn gen_oversized_literals(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 5;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: i64 = ");
        let n: i64 = 25 + (rng_next(st) % 80);
        let i: i64 = 0;
        while (i < n) {
            p = emit_byte(buf, p, cap, 48 + (rng_next(st) % 10));
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "; return x as i32; }\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "fn main() i32 { let a: i64 = 0x; let b: i64 = 0b234; let c: i64 = 0o89; return (a+b+c) as i32; }\n");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "fn main() i32 { let x: u64 = 0x");
        let n: i64 = 18 + (rng_next(st) % 40);
        let i: i64 = 0;
        while (i < n) {
            p = emit_byte(buf, p, cap, 70);
            i = i + 1;
        }
        p = emit_str(buf, p, cap, "; return (x / 0) as i32; }\n");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "fn main() i32 { let f: f64 = 1.2.3.4e99999999999; let y: i32 = 1___2___; return y; }\n");
    } else {
        p = emit_str(buf, p, cap, "fn main() i32 { let a: u8 = 99999999999999999999; let b: i8 = -99999999999999999999; return (a as i32) + (b as i32); }\n");
    }
    return p;
}

// Category 6: Mixed Script / strict / edition-2027 syntax collisions
fn gen_mixed_script_strict(buf: *u8, cap: i64, st: *i64) i64 {
    let p: i64 = 0;
    let variant: i64 = rng_next(st) % 5;
    if (variant == 0) {
        p = emit_str(buf, p, cap, "script;\nfn main() i32 { unsafe { return 1; } }\nsay(\"mixed\");\n");
    } else if (variant == 1) {
        p = emit_str(buf, p, cap, "script; script;\nlet xs = [1, \"two\", {a: 3}];\nif true:\n    say(xs)\n");
    } else if (variant == 2) {
        p = emit_str(buf, p, cap, "unsafe { script; }\nextern fn foo(x: *mut u8) void @cabi;\nfn main() i32 { return 0; }\n");
    } else if (variant == 3) {
        p = emit_str(buf, p, cap, "script;\nlet v = try;\nlet m = {\"k\": 1, 2};\nfn __zag_compiler_script_body_0000() i32 { return 0; }\n");
    } else {
        p = emit_str(buf, p, cap, "fn main() i32 { unsafe { let p: *const u8 = 0 as *const u8; p.* = 1; } return 0; }\n");
    }
    return p;
}

// Category 7: PRNG byte-level mutation of a valid Zag template
fn gen_mutated_template(buf: *u8, cap: i64, st: *i64) i64 {
    let tpl: []u8 = "struct S { x: i32, y: i64 }\nfn add(a: S, b: i32) i32 {\n    if (a.x > b) { return a.x + b; }\n    return (a.y as i32) ^ b;\n}\nfn main() i32 {\n    let s: S = S{ .x = 7, .y = 11 };\n    return add(s, 3);\n}\n";
    let p: i64 = emit_str(buf, 0, cap, tpl);
    let mutations: i64 = 2 + (rng_next(st) % 10);
    let i: i64 = 0;
    while (i < mutations && p > 1) {
        let pos: i64 = rng_next(st) % p;
        let op: i64 = rng_next(st) % 4;
        if (op == 0) {
            // Byte replacement (printable or control/high byte)
            buf[pos] = (rng_next(st) % 256) as u8;
        } else if (op == 1) {
            // Bit flip
            let bit: i64 = rng_next(st) % 8;
            let cur: i64 = buf[pos] as i64;
            buf[pos] = (cur ^ (1 << bit)) as u8;
        } else if (op == 2) {
            // Truncation
            if (pos > 0) { p = pos; }
        } else {
            // Punctuation/delimiter injection
            let syms: []u8 = "@#$%^&*()[]{};:,.?!~`'\"\\/<>=";
            let idx: i32 = (rng_next(st) % (syms.len as i64)) as i32;
            buf[pos] = syms[idx];
        }
        i = i + 1;
    }
    return p;
}

fn main() i32 {
    if (_zag_argc() < 4) { return 2; }
    let out_path: []u8 = _zag_arg(1);
    let seed: i64 = parse_i64(_zag_arg(2));
    let category: i64 = parse_i64(_zag_arg(3)) % 8;

    let st: i64 = (seed ^ 1469598103) & 2147483647;
    if (st == 0) { st = 1; }

    let cap: i64 = 8192;
    let buf: *u8 = _zag_malloc(cap);
    let len: i64 = 0;

    if (category == 0) { len = gen_malformed_utf8(buf, cap, &st); }
    else if (category == 1) { len = gen_unclosed_literals(buf, cap, &st); }
    else if (category == 2) { len = gen_deep_nesting(buf, cap, &st); }
    else if (category == 3) { len = gen_invalid_annotations(buf, cap, &st); }
    else if (category == 4) { len = gen_malformed_generics(buf, cap, &st); }
    else if (category == 5) { len = gen_oversized_literals(buf, cap, &st); }
    else if (category == 6) { len = gen_mixed_script_strict(buf, cap, &st); }
    else { len = gen_mutated_template(buf, cap, &st); }

    let rc: i32 = _zag_write_file(out_path, buf[0..(len as i32)]);
    _zag_free(buf);
    if (rc != 0) { return 3; }
    return 0;
}
ZAG_FUZZ_EOF

# ══════════════════════════════════════════════════════════════════════════════
# Pure-Zag Generator 2: Differential Execution Oracle (`diff_gen.zag`)
# ══════════════════════════════════════════════════════════════════════════════
cat >"$tmp/gen/diff_gen.zag" <<'ZAG_DIFF_EOF'
extern fn _zag_malloc(n: i64) *u8;
extern fn _zag_free(p: *u8) void;
extern fn _zag_argc() i32;
extern fn _zag_arg(idx: i32) []u8;
extern fn _zag_write_file(path: []u8, content: []u8) i32;

fn parse_i64(s: []u8) i64 {
    let i: i32 = 0;
    let v: i64 = 0;
    while (i < s.len) {
        let ch: i64 = s[i] as i64;
        if (ch >= 48 && ch <= 57) {
            v = v * 10 + (ch - 48);
        }
        i = i + 1;
    }
    return v;
}

fn rng_next(st: *i64) i64 {
    let cur: i64 = st.*;
    let nxt: i64 = ((cur * 1103515245) + 12345) & 2147483647;
    st.* = nxt;
    return nxt;
}

fn emit_byte(buf: *u8, pos: i64, cap: i64, b: i64) i64 {
    if (pos < cap) {
        buf[pos] = (b & 255) as u8;
        return pos + 1;
    }
    return pos;
}

fn emit_str(buf: *u8, pos: i64, cap: i64, s: []u8) i64 {
    let i: i32 = 0;
    let p: i64 = pos;
    while (i < s.len) {
        if (p < cap) {
            buf[p] = s[i];
            p = p + 1;
        }
        i = i + 1;
    }
    return p;
}

fn emit_int(buf: *u8, pos: i64, cap: i64, v: i64) i64 {
    let p: i64 = pos;
    let x: i64 = v;
    if (x < 0) {
        p = emit_byte(buf, p, cap, 45);
        x = 0 - x;
    }
    if (x == 0) {
        return emit_byte(buf, p, cap, 48);
    }
    let tmp: *u8 = _zag_malloc(32);
    let n: i64 = 0;
    while (x > 0) {
        let d: i64 = x % 10;
        tmp[n] = (48 + d) as u8;
        n = n + 1;
        x = x / 10;
    }
    while (n > 0) {
        n = n - 1;
        p = emit_byte(buf, p, cap, tmp[n] as i64);
    }
    _zag_free(tmp);
    return p;
}

// Family 0: Signed & bounded integer arithmetic (div/mod/mul/add/sub)
fn gen_arithmetic(buf: *u8, cap: i64, st: *i64) i64 {
    let a: i64 = (rng_next(st) % 4001) - 2000;
    let b: i64 = (rng_next(st) % 4001) - 2000;
    let c: i64 = 1 + (rng_next(st) % 97);
    let d: i64 = 2 + (rng_next(st) % 53);
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "fn step(x: i64, y: i64, d: i64) i64 {\n");
    p = emit_str(buf, p, cap, "    let q: i64 = (x * 3 - y * 2) / d;\n");
    p = emit_str(buf, p, cap, "    let r: i64 = (x + y * 5) % d;\n");
    p = emit_str(buf, p, cap, "    return q + r * 7;\n");
    p = emit_str(buf, p, cap, "}\nfn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let a: i64 = "); p = emit_int(buf, p, cap, a); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let b: i64 = "); p = emit_int(buf, p, cap, b); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let c: i64 = "); p = emit_int(buf, p, cap, c); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let d: i64 = "); p = emit_int(buf, p, cap, d); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let r1: i64 = step(a, b, c);\n");
    p = emit_str(buf, p, cap, "    let r2: i64 = step(r1, a - b, d);\n");
    p = emit_str(buf, p, cap, "    let r3: i32 = ((r1 as i32) - (r2 as i32)) + ((a / d) as i32);\n");
    p = emit_str(buf, p, cap, "    print_int(r1); print_int(r2); print_int(r3 as i64);\n");
    p = emit_str(buf, p, cap, "    let code: i64 = (r1 ^ r2 ^ (r3 as i64)) & 125;\n");
    p = emit_str(buf, p, cap, "    return code as i32;\n}\n");
    return p;
}

// Family 1: Bitwise ops across i32/i64/u32/u64
fn gen_bitwise(buf: *u8, cap: i64, st: *i64) i64 {
    let x: i64 = rng_next(st) % 1000000;
    let y: i64 = rng_next(st) % 1000000;
    let m: i64 = 1 + (rng_next(st) % 65535);
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "fn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let x: i64 = "); p = emit_int(buf, p, cap, x); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let y: i64 = "); p = emit_int(buf, p, cap, y); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    let m: u32 = "); p = emit_int(buf, p, cap, m); p = emit_str(buf, p, cap, " as u32;\n");
    p = emit_str(buf, p, cap, "    let a: i64 = (x & y) | (x ^ y);\n");
    p = emit_str(buf, p, cap, "    let b: u32 = ((x as u32) ^ (y as u32)) & m;\n");
    p = emit_str(buf, p, cap, "    let c: u64 = ((x as u64) | ((y as u64) << 12)) ^ (b as u64);\n");
    p = emit_str(buf, p, cap, "    print_int(a); print_int(b as i64); print_int((c & 2147483647) as i64);\n");
    p = emit_str(buf, p, cap, "    return ((a ^ (b as i64) ^ (c as i64)) & 125) as i32;\n}\n");
    return p;
}

// Family 2: In-range signed & unsigned shifts (i32, u32, i64, u64)
fn gen_shifts(buf: *u8, cap: i64, st: *i64) i64 {
    let v32: i64 = 1 + (rng_next(st) % 32767);
    let neg: i64 = 0 - (1 + (rng_next(st) % 65535));
    let s1: i64 = rng_next(st) % 15;
    let s2: i64 = rng_next(st) % 15;
    let s3: i64 = rng_next(st) % 31;
    let s4: i64 = rng_next(st) % 48;
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "fn shl32(x: u32, n: i32) u32 { return x << n; }\n");
    p = emit_str(buf, p, cap, "fn shr32s(x: i32, n: i32) i32 { return x >> n; }\n");
    p = emit_str(buf, p, cap, "fn shr64u(x: u64, n: i32) u64 { return x >> n; }\n");
    p = emit_str(buf, p, cap, "fn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let u: u32 = shl32("); p = emit_int(buf, p, cap, v32); p = emit_str(buf, p, cap, " as u32, "); p = emit_int(buf, p, cap, s1); p = emit_str(buf, p, cap, ");\n");
    p = emit_str(buf, p, cap, "    let s: i32 = shr32s("); p = emit_int(buf, p, cap, neg); p = emit_str(buf, p, cap, ", "); p = emit_int(buf, p, cap, s2); p = emit_str(buf, p, cap, ");\n");
    p = emit_str(buf, p, cap, "    let w: u64 = ((u as u64) << "); p = emit_int(buf, p, cap, s3); p = emit_str(buf, p, cap, ") | 1;\n");
    p = emit_str(buf, p, cap, "    let z: u64 = shr64u(w, "); p = emit_int(buf, p, cap, s4); p = emit_str(buf, p, cap, ");\n");
    p = emit_str(buf, p, cap, "    print_int(u as i64); print_int(s as i64); print_int((z & 2147483647) as i64);\n");
    p = emit_str(buf, p, cap, "    return (((u as i64) ^ (s as i64) ^ (z as i64)) & 125) as i32;\n}\n");
    return p;
}

// Family 3: Signed vs unsigned comparisons, casts, u8/u32/u64 arithmetic
fn gen_signed_unsigned(buf: *u8, cap: i64, st: *i64) i64 {
    let a: i64 = rng_next(st) % 256;
    let b: i64 = 1 + (rng_next(st) % 255);
    let big: i64 = 100000 + (rng_next(st) % 900000);
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "fn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let ua: u8 = "); p = emit_int(buf, p, cap, a); p = emit_str(buf, p, cap, " as u8;\n");
    p = emit_str(buf, p, cap, "    let ub: u8 = "); p = emit_int(buf, p, cap, b); p = emit_str(buf, p, cap, " as u8;\n");
    p = emit_str(buf, p, cap, "    let big: u64 = "); p = emit_int(buf, p, cap, big); p = emit_str(buf, p, cap, " as u64;\n");
    p = emit_str(buf, p, cap, "    let hi: u64 = ((1 as u64) << 63) | big;\n");
    p = emit_str(buf, p, cap, "    let cmp1: i64 = 0;\n");
    p = emit_str(buf, p, cap, "    if (hi > big) { cmp1 = 11; } else { cmp1 = 22; }\n");
    p = emit_str(buf, p, cap, "    let q: u64 = hi / ((ub as u64) + 1);\n");
    p = emit_str(buf, p, cap, "    let r: u64 = hi % ((ub as u64) + 1);\n");
    p = emit_str(buf, p, cap, "    let mix: i64 = ((ua as i64) * 3 + (ub as i64)) + cmp1 + ((q & 65535) as i64) + (r as i64);\n");
    p = emit_str(buf, p, cap, "    print_int(cmp1); print_int((q & 2147483647) as i64); print_int(r as i64); print_int(mix);\n");
    p = emit_str(buf, p, cap, "    return (mix & 125) as i32;\n}\n");
    return p;
}

// Family 4: Struct value semantics, mutation, pass-by-value & return-by-value
fn gen_structs(buf: *u8, cap: i64, st: *i64) i64 {
    let x: i64 = (rng_next(st) % 1000) - 500;
    let y: i64 = (rng_next(st) % 1000) - 500;
    let z: i64 = rng_next(st) % 500;
    let k: i64 = 1 + (rng_next(st) % 19);
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "struct State { a: i64, b: i32, c: u32 }\n");
    p = emit_str(buf, p, cap, "fn advance(s: State, k: i32) State {\n");
    p = emit_str(buf, p, cap, "    let next: State = s;\n");
    p = emit_str(buf, p, cap, "    next.a = s.a + ((s.b as i64) * (k as i64));\n");
    p = emit_str(buf, p, cap, "    next.b = s.b + k;\n");
    p = emit_str(buf, p, cap, "    next.c = (s.c ^ ((k as u32) * 3)) + 1;\n");
    p = emit_str(buf, p, cap, "    return next;\n}\n");
    p = emit_str(buf, p, cap, "fn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let s0: State = State{ .a = "); p = emit_int(buf, p, cap, x);
    p = emit_str(buf, p, cap, ", .b = "); p = emit_int(buf, p, cap, y);
    p = emit_str(buf, p, cap, ", .c = "); p = emit_int(buf, p, cap, z); p = emit_str(buf, p, cap, " as u32 };\n");
    p = emit_str(buf, p, cap, "    let copy: State = s0;\n");
    p = emit_str(buf, p, cap, "    copy.b = copy.b + 17;\n");
    p = emit_str(buf, p, cap, "    let s1: State = advance(s0, "); p = emit_int(buf, p, cap, k); p = emit_str(buf, p, cap, ");\n");
    p = emit_str(buf, p, cap, "    let s2: State = advance(s1, "); p = emit_int(buf, p, cap, k + 1); p = emit_str(buf, p, cap, ");\n");
    p = emit_str(buf, p, cap, "    let out: i64 = s0.a + (s0.b as i64) + (copy.b as i64) + s2.a + (s2.c as i64);\n");
    p = emit_str(buf, p, cap, "    print_int(s0.b as i64); print_int(copy.b as i64); print_int(s2.a); print_int(out);\n");
    p = emit_str(buf, p, cap, "    return (out & 125) as i32;\n}\n");
    return p;
}

// Family 5: Control flow (while, break, continue, nested if/else, switch, short-circuit)
fn gen_control_flow(buf: *u8, cap: i64, st: *i64) i64 {
    let limit: i64 = 10 + (rng_next(st) % 16);
    let stop_at: i64 = 6 + (rng_next(st) % 10);
    let init: i64 = rng_next(st) % 50;
    let p: i64 = 0;
    p = emit_str(buf, p, cap, "fn classify(v: i32) i32 {\n");
    p = emit_str(buf, p, cap, "    switch (v % 5) {\n");
    p = emit_str(buf, p, cap, "        0 => { return 3; }\n");
    p = emit_str(buf, p, cap, "        1, 2 => { return 7; }\n");
    p = emit_str(buf, p, cap, "        3 => { return 11; }\n");
    p = emit_str(buf, p, cap, "        else => { return 13; }\n");
    p = emit_str(buf, p, cap, "    }\n    return 0;\n}\n");
    p = emit_str(buf, p, cap, "fn main() i32 {\n");
    p = emit_str(buf, p, cap, "    let i: i32 = 0;\n");
    p = emit_str(buf, p, cap, "    let acc: i64 = "); p = emit_int(buf, p, cap, init); p = emit_str(buf, p, cap, ";\n");
    p = emit_str(buf, p, cap, "    while (i < "); p = emit_int(buf, p, cap, limit); p = emit_str(buf, p, cap, ") {\n");
    p = emit_str(buf, p, cap, "        i = i + 1;\n");
    p = emit_str(buf, p, cap, "        if (i % 3 == 0) { continue; }\n");
    p = emit_str(buf, p, cap, "        if (i > "); p = emit_int(buf, p, cap, stop_at); p = emit_str(buf, p, cap, " && (acc & 1) == 0) { break; }\n");
    p = emit_str(buf, p, cap, "        let w: i32 = classify(i);\n");
    p = emit_str(buf, p, cap, "        if (w < 8 || (i % 2 == 1 && w == 11)) {\n");
    p = emit_str(buf, p, cap, "            acc = acc + (w as i64) * (i as i64);\n");
    p = emit_str(buf, p, cap, "        } else {\n");
    p = emit_str(buf, p, cap, "            acc = acc ^ ((w as i64) + (i as i64));\n");
    p = emit_str(buf, p, cap, "        }\n    }\n");
    p = emit_str(buf, p, cap, "    print_int(i as i64); print_int(acc);\n");
    p = emit_str(buf, p, cap, "    return (acc & 125) as i32;\n}\n");
    return p;
}

fn main() i32 {
    if (_zag_argc() < 4) { return 2; }
    let out_path: []u8 = _zag_arg(1);
    let seed: i64 = parse_i64(_zag_arg(2));
    let family: i64 = parse_i64(_zag_arg(3)) % 6;

    let st: i64 = (seed ^ 982451653) & 2147483647;
    if (st == 0) { st = 1; }

    let cap: i64 = 8192;
    let buf: *u8 = _zag_malloc(cap);
    let len: i64 = 0;

    if (family == 0) { len = gen_arithmetic(buf, cap, &st); }
    else if (family == 1) { len = gen_bitwise(buf, cap, &st); }
    else if (family == 2) { len = gen_shifts(buf, cap, &st); }
    else if (family == 3) { len = gen_signed_unsigned(buf, cap, &st); }
    else if (family == 4) { len = gen_structs(buf, cap, &st); }
    else { len = gen_control_flow(buf, cap, &st); }

    let rc: i32 = _zag_write_file(out_path, buf[0..(len as i32)]);
    _zag_free(buf);
    if (rc != 0) { return 3; }
    return 0;
}
ZAG_DIFF_EOF

echo "── building pure-Zag fuzz & differential generators ──"
if ! (cd "$tmp/gen" && "$ZNC" fuzz_gen.zag --no-zagd --no-analyze --no-foreground-cache -o "$tmp/fuzz_gen" >"$tmp/fuzz_gen.build.log" 2>&1); then
  echo "  XX  failed to compile pure-Zag fuzz_gen.zag" >&2
  sed -n '1,20p' "$tmp/fuzz_gen.build.log" >&2
  exit 1
fi
chmod +x "$tmp/fuzz_gen"

if ! (cd "$tmp/gen" && "$ZNC" diff_gen.zag --no-zagd --no-analyze --no-foreground-cache -o "$tmp/diff_gen" >"$tmp/diff_gen.build.log" 2>&1); then
  echo "  XX  failed to compile pure-Zag diff_gen.zag" >&2
  sed -n '1,20p' "$tmp/diff_gen.build.log" >&2
  exit 1
fi
chmod +x "$tmp/diff_gen"
echo "  ok  compiled pure-Zag generators (fuzz_gen, diff_gen)"
pass=$((pass + 1))

# ══════════════════════════════════════════════════════════════════════════════
# Phase 1: Deterministic Grammar/Mutation Fuzzing (edition-2026 & edition-2027)
# ══════════════════════════════════════════════════════════════════════════════
echo "── phase 1: deterministic grammar/mutation fuzzing (${FUZZ_COUNT}x2 editions) ──"

fuzz_failures=0
fuzz_checked=0
fuzz_rejected=0

for edition in 2026 2027; do
  work="$tmp/fuzz-$edition"
  mkdir -p "$work"
  printf 'name = "fuzz%s"\nversion = "0"\nedition = "%s"\n' "$edition" "$edition" >"$work/zag.mod"

  idx=0
  while [ "$idx" -lt "$FUZZ_COUNT" ]; do
    seed=$((BASE_SEED + edition * 10000 + idx))
    cat_id=$((idx % 8))
    src="$work/case.zag"
    out="$work/case.out"
    log="$work/case.log"
    rm -f "$src" "$out" "$log"

    "$tmp/fuzz_gen" "$src" "$seed" "$cat_id"

    set +e
    (cd "$work" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" case.zag --no-zagd --no-analyze --no-foreground-cache -o "$out") >"$log" 2>&1
    rc=$?
    set -e

    if [ "$rc" -ge 128 ]; then
      echo "  XX  fuzz ed=$edition idx=$idx seed=$seed cat=$cat_id CRASHED (signal $((rc - 128)))"
      sed -n '1,10p' "$log"
      fuzz_failures=$((fuzz_failures + 1))
    elif [ "$rc" -eq 124 ]; then
      echo "  XX  fuzz ed=$edition idx=$idx seed=$seed cat=$cat_id TIMED OUT (${STEP_TIMEOUT}s)"
      fuzz_failures=$((fuzz_failures + 1))
    elif ! check_no_crash_diag "$log"; then
      echo "  XX  fuzz ed=$edition idx=$idx seed=$seed cat=$cat_id crash diagnostic in output"
      sed -n '1,10p' "$log"
      fuzz_failures=$((fuzz_failures + 1))
    elif [ "$rc" -ne 0 ] && [ -e "$out" ]; then
      echo "  XX  fuzz ed=$edition idx=$idx seed=$seed cat=$cat_id left output artifact on error (rc=$rc)"
      fuzz_failures=$((fuzz_failures + 1))
    else
      if [ "$rc" -ne 0 ]; then
        fuzz_rejected=$((fuzz_rejected + 1))
      fi
      fuzz_checked=$((fuzz_checked + 1))
    fi

    # Exercise `znc check` across every category (every 4th case) to cover
    # check-only frontend paths without emitting an executable.
    if [ $((idx % 4)) -eq 0 ]; then
      chk_log="$work/check.log"
      rm -f "$chk_log"
      set +e
      (cd "$work" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" check case.zag --no-zagd --no-analyze --no-foreground-cache) >"$chk_log" 2>&1
      chk_rc=$?
      set -e
      if [ "$chk_rc" -ge 128 ] || [ "$chk_rc" -eq 124 ] || ! check_no_crash_diag "$chk_log"; then
        echo "  XX  fuzz-check ed=$edition idx=$idx seed=$seed cat=$cat_id failed (rc=$chk_rc)"
        sed -n '1,10p' "$chk_log"
        fuzz_failures=$((fuzz_failures + 1))
      else
        fuzz_checked=$((fuzz_checked + 1))
      fi
    fi

    idx=$((idx + 1))
  done

  # Verify caller-owned output sentinel survives a rejected fuzz input.
  sentinel="$work/sentinel.out"
  printf 'caller-owned-fuzz-sentinel\n' >"$sentinel"
  "$tmp/fuzz_gen" "$work/sentinel.zag" "$((BASE_SEED + edition))" 1
  set +e
  (cd "$work" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" sentinel.zag --no-zagd --no-analyze --no-foreground-cache -o "$sentinel") >"$work/sentinel.log" 2>&1
  s_rc=$?
  set -e
  if [ "$s_rc" -ne 0 ] && [ "$s_rc" -ne 124 ] && [ "$s_rc" -lt 128 ] &&
     [ "$(cat "$sentinel")" = 'caller-owned-fuzz-sentinel' ]; then
    echo "  ok  ed=$edition caller-owned sentinel preserved on fuzz error"
    pass=$((pass + 1))
  else
    echo "  XX  ed=$edition caller-owned sentinel clobbered or crashed (rc=$s_rc)"
    fail=$((fail + 1))
  fi
done

if [ "$fuzz_failures" -eq 0 ] && [ "$fuzz_rejected" -gt 0 ]; then
  echo "  ok  grammar/mutation fuzzing: checked=$fuzz_checked rejected=$fuzz_rejected crashes=0"
  pass=$((pass + 1))
else
  echo "  XX  grammar/mutation fuzzing: checked=$fuzz_checked rejected=$fuzz_rejected failures=$fuzz_failures"
  fail=$((fail + 1))
fi

# ══════════════════════════════════════════════════════════════════════════════
# Phase 2: Differential Execution Oracle (default vs checked vs sanitize vs cache)
# ══════════════════════════════════════════════════════════════════════════════
echo "── phase 2: differential execution oracle ($DIFF_COUNT generated programs) ──"

diff_failures=0
diff_passed=0

idx=0
while [ "$idx" -lt "$DIFF_COUNT" ]; do
  seed=$((BASE_SEED + 500000 + idx))
  fam=$((idx % 6))
  case_dir="$tmp/diff-$idx"
  mkdir -p "$case_dir"
  printf 'name = "diff%s"\nversion = "0"\nedition = "2027"\n' "$idx" >"$case_dir/zag.mod"
  src="$case_dir/main.zag"

  "$tmp/diff_gen" "$src" "$seed" "$fam"

  # Build all 4 configurations:
  #   (a) default native x86-64 (--no-foreground-cache)
  #   (b) --safety=checked
  #   (c) --sanitize=memory
  #   (d) cached cold + cached warm vs --no-foreground-cache
  build_ok=1
  if ! (cd "$case_dir" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" main.zag --no-zagd --no-analyze --no-foreground-cache -o out_default) >"$case_dir/default.build.log" 2>&1; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam default build failed"
    sed -n '1,10p' "$case_dir/default.build.log"
    build_ok=0
  elif ! (cd "$case_dir" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o out_checked) >"$case_dir/checked.build.log" 2>&1; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam --safety=checked build failed"
    sed -n '1,10p' "$case_dir/checked.build.log"
    build_ok=0
  elif ! (cd "$case_dir" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" main.zag --sanitize=memory --no-zagd --no-analyze --no-foreground-cache -o out_sanitize) >"$case_dir/sanitize.build.log" 2>&1; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam --sanitize=memory build failed"
    sed -n '1,10p' "$case_dir/sanitize.build.log"
    build_ok=0
  elif ! (cd "$case_dir" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" main.zag --no-zagd --no-analyze --cache-report -o out_cache_cold) >"$case_dir/cache_cold.build.log" 2>&1; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam cached cold build failed"
    sed -n '1,10p' "$case_dir/cache_cold.build.log"
    build_ok=0
  elif ! (cd "$case_dir" && run_bounded_cmd "$STEP_TIMEOUT" "$ZNC" main.zag --no-zagd --no-analyze --cache-report -o out_cache_warm) >"$case_dir/cache_warm.build.log" 2>&1; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam cached warm build failed"
    sed -n '1,10p' "$case_dir/cache_warm.build.log"
    build_ok=0
  fi

  if [ "$build_ok" -eq 0 ]; then
    diff_failures=$((diff_failures + 1))
    idx=$((idx + 1))
    continue
  fi

  # Verify warm foreground cache actually hit and produced byte-identical binary.
  if ! grep -Fq 'znc cache: HIT' "$case_dir/cache_warm.build.log"; then
    echo "  XX  diff idx=$idx seed=$seed warm cache build did not report HIT"
    sed -n '1,6p' "$case_dir/cache_warm.build.log"
    diff_failures=$((diff_failures + 1))
    idx=$((idx + 1))
    continue
  fi
  if ! cmp -s "$case_dir/out_default" "$case_dir/out_cache_warm"; then
    echo "  XX  diff idx=$idx seed=$seed cached binary differs from --no-foreground-cache"
    diff_failures=$((diff_failures + 1))
    idx=$((idx + 1))
    continue
  fi

  # Execute all 5 binaries and assert identical exit code and stdout.
  set +e
  run_bounded_cmd "$STEP_TIMEOUT" "$case_dir/out_default" >"$case_dir/default.out" 2>"$case_dir/default.err"
  rc_def=$?
  run_bounded_cmd "$STEP_TIMEOUT" "$case_dir/out_checked" >"$case_dir/checked.out" 2>"$case_dir/checked.err"
  rc_chk=$?
  run_bounded_cmd "$STEP_TIMEOUT" "$case_dir/out_sanitize" >"$case_dir/sanitize.out" 2>"$case_dir/sanitize.err"
  rc_san=$?
  run_bounded_cmd "$STEP_TIMEOUT" "$case_dir/out_cache_cold" >"$case_dir/cache_cold.out" 2>"$case_dir/cache_cold.err"
  rc_cc=$?
  run_bounded_cmd "$STEP_TIMEOUT" "$case_dir/out_cache_warm" >"$case_dir/cache_warm.out" 2>"$case_dir/cache_warm.err"
  rc_cw=$?
  set -e

  if [ "$rc_def" -ge 124 ] || [ "$rc_chk" -ge 124 ] || [ "$rc_san" -ge 124 ] || [ "$rc_cc" -ge 124 ] || [ "$rc_cw" -ge 124 ]; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam runtime crash/timeout (def=$rc_def chk=$rc_chk san=$rc_san cc=$rc_cc cw=$rc_cw)"
    diff_failures=$((diff_failures + 1))
  elif [ "$rc_def" -ne "$rc_chk" ] || [ "$rc_def" -ne "$rc_san" ] || [ "$rc_def" -ne "$rc_cc" ] || [ "$rc_def" -ne "$rc_cw" ]; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam EXIT DIVERGENCE (def=$rc_def chk=$rc_chk san=$rc_san cc=$rc_cc cw=$rc_cw)"
    diff_failures=$((diff_failures + 1))
  elif ! cmp -s "$case_dir/default.out" "$case_dir/checked.out" ||
       ! cmp -s "$case_dir/default.out" "$case_dir/sanitize.out" ||
       ! cmp -s "$case_dir/default.out" "$case_dir/cache_cold.out" ||
       ! cmp -s "$case_dir/default.out" "$case_dir/cache_warm.out"; then
    echo "  XX  diff idx=$idx seed=$seed fam=$fam STDOUT DIVERGENCE"
    diff_failures=$((diff_failures + 1))
  else
    diff_passed=$((diff_passed + 1))
  fi

  idx=$((idx + 1))
done

if [ "$diff_failures" -eq 0 ] && [ "$diff_passed" -eq "$DIFF_COUNT" ]; then
  echo "  ok  differential oracle: $diff_passed/$DIFF_COUNT programs matched across default, --safety=checked, --sanitize=memory, and cached/uncached builds"
  pass=$((pass + 1))
else
  echo "  XX  differential oracle: passed=$diff_passed/$DIFF_COUNT failures=$diff_failures"
  fail=$((fail + 1))
fi

echo "════ v2-fuzz-differential pass=$pass fail=$fail (fuzz_checks=$fuzz_checked diff_programs=$diff_passed) ════"
[ "$fail" -eq 0 ]
