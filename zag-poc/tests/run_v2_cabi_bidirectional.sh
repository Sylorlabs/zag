#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZNC=${ZNC:-"$ROOT/znc"}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/zag-cabi-bidir.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0

ok() { printf 'ok - %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'not ok - %s\n' "$1" >&2; fail=$((fail + 1)); }

printf 'name = "cabibidir"\nversion = "0"\nedition = "2027"\n' >"$TMP/zag.mod"

# ── 1. Multi-symbol @repr(C) bidirectional ET_REL object ──────────────────────
cat >"$TMP/record.zag" <<'ZAG'
@repr(C) struct CRecord {
    tag: u8,
    flags: u8,
    count: i32,
    total: i64,
    aux: i32,
}

extern fn c_audit_record(rec: *CRecord, scale: i64) i64 @cabi;
extern fn c_combine_totals(a: i64, b: i64) i64 @cabi;

fn internal_bias(x: i64) i64 {
    return x + 7;
}

pub fn zag_record_size() i64 @cabi_export {
    return @sizeOf[CRecord]() as i64;
}

pub fn zag_init_record(rec: *CRecord, tag: u8, flags: u8, count: i32, total: i64) void @cabi_export {
    unsafe {
        rec.*.tag = tag;
        rec.*.flags = flags;
        rec.*.count = count;
        rec.*.total = total;
        rec.*.aux = 0;
    }
    return;
}

pub fn zag_roundtrip_record(rec: *CRecord, scale: i64) i64 @cabi_export {
    unsafe {
        rec.*.count = rec.*.count + 4;
        let biased: i64 = internal_bias(rec.*.total);
        let audited: i64 = c_audit_record(rec, scale);
        rec.*.total = c_combine_totals(biased, audited);
        return rec.*.total + (rec.*.aux as i64);
    }
}
ZAG

if "$ZNC" "$TMP/record.zag" --emit-obj -o "$TMP/record.o" --no-zagd --no-foreground-cache >"$TMP/record.log" 2>&1; then
    ok "emit multi-symbol @repr(C) bidirectional ET_REL object"
else
    sed -n '1,80p' "$TMP/record.log" >&2
    bad "emit multi-symbol @repr(C) bidirectional ET_REL object"
fi

if [ -f "$TMP/record.o" ] &&
   readelf -h "$TMP/record.o" | grep -q 'REL (Relocatable file)' &&
   readelf -h "$TMP/record.o" | grep -q 'Advanced Micro Devices X86-64'; then
    ok "record.o is ELF64 x86-64 ET_REL"
else
    bad "record.o ELF identity"
fi

# Verify all three @cabi_export symbols are GLOBAL FUNC with non-zero st_size,
# and that internal_bias is not exported as GLOBAL.
for sym in zag_record_size zag_init_record zag_roundtrip_record; do
    if readelf -sW "$TMP/record.o" | awk -v s="$sym" '$8 == s && $4 == "FUNC" && $5 == "GLOBAL" && ($3 + 0) > 0 { found = 1 } END { exit !found }'; then
        ok "exported symbol $sym is GLOBAL FUNC with non-zero st_size"
    else
        readelf -sW "$TMP/record.o" >&2 || true
        bad "exported symbol $sym metadata"
    fi
done

if readelf -sW "$TMP/record.o" | awk '$8 == "internal_bias" && $5 == "GLOBAL" { found = 1 } END { exit found }'; then
    ok "private helper internal_bias is not globally exported"
else
    bad "private helper leaked as GLOBAL symbol"
fi

if readelf -rW "$TMP/record.o" | grep -Eq 'R_X86_64_PLT32.*c_audit_record - 4' &&
   readelf -rW "$TMP/record.o" | grep -Eq 'R_X86_64_PLT32.*c_combine_totals - 4'; then
    ok "record.o emits PLT32 relocations for multiple @cabi imports"
else
    readelf -rW "$TMP/record.o" >&2 || true
    bad "record.o multi-import PLT32 relocations"
fi

# ── 2. Second object + static archive (ar rcs) + native C/Zag/C execution ────
cat >"$TMP/ops.zag" <<'ZAG'
@repr(C) struct CRecord {
    tag: u8,
    flags: u8,
    count: i32,
    total: i64,
    aux: i32,
}

pub fn zag_verify_record(rec: *CRecord) i64 @cabi_export {
    unsafe {
        return (rec.*.tag as i64) + (rec.*.flags as i64) +
               (rec.*.count as i64) + rec.*.total + (rec.*.aux as i64);
    }
}
ZAG

if "$ZNC" "$TMP/ops.zag" --emit-obj -o "$TMP/ops.o" --no-zagd --no-foreground-cache >"$TMP/ops.log" 2>&1; then
    ok "emit second @repr(C) ET_REL object ops.o"
else
    sed -n '1,80p' "$TMP/ops.log" >&2
    bad "emit second @repr(C) ET_REL object ops.o"
fi

if ar rcs "$TMP/libzag_cabi.a" "$TMP/record.o" "$TMP/ops.o" >"$TMP/ar.log" 2>&1 &&
   ar t "$TMP/libzag_cabi.a" | grep -q '^record.o$' &&
   ar t "$TMP/libzag_cabi.a" | grep -q '^ops.o$' &&
   nm -s "$TMP/libzag_cabi.a" | grep -q 'zag_roundtrip_record' &&
   nm -s "$TMP/libzag_cabi.a" | grep -q 'zag_verify_record'; then
    ok "static archive libzag_cabi.a bundles and indexes multi-object Zag exports"
else
    cat "$TMP/ar.log" >&2 || true
    bad "static archive creation and symbol indexing"
fi

cat >"$TMP/bidir_harness.c" <<'HARNESS'
#include <stddef.h>
#include <stdint.h>

struct CRecord {
    uint8_t tag;
    uint8_t flags;
    int32_t count;
    int64_t total;
    int32_t aux;
};

extern int64_t zag_record_size(void);
extern void zag_init_record(struct CRecord *rec, uint8_t tag, uint8_t flags, int32_t count, int64_t total);
extern int64_t zag_roundtrip_record(struct CRecord *rec, int64_t scale);
extern int64_t zag_verify_record(struct CRecord *rec);

int64_t c_audit_record(struct CRecord *rec, int64_t scale) {
    if (rec->tag != 3 || rec->flags != 5 || rec->count != 14 || rec->total != 100) {
        return -1000;
    }
    rec->aux = 9;
    return (int64_t)rec->tag + (int64_t)rec->flags + (int64_t)rec->count * scale;
}

int64_t c_combine_totals(int64_t a, int64_t b) {
    return a + b;
}

int main(void) {
    if (sizeof(struct CRecord) != 24) return 1;
    if (offsetof(struct CRecord, tag) != 0) return 2;
    if (offsetof(struct CRecord, flags) != 1) return 3;
    if (offsetof(struct CRecord, count) != 4) return 4;
    if (offsetof(struct CRecord, total) != 8) return 5;
    if (offsetof(struct CRecord, aux) != 16) return 6;
    if (zag_record_size() != (int64_t)sizeof(struct CRecord)) return 7;

    struct CRecord rec;
    zag_init_record(&rec, 3, 5, 10, 100);
    if (rec.tag != 3 || rec.flags != 5 || rec.count != 10 || rec.total != 100 || rec.aux != 0) {
        return 8;
    }

    int64_t r1 = zag_roundtrip_record(&rec, 2);
    if (r1 != 152 || rec.count != 14 || rec.total != 143 || rec.aux != 9) {
        return 9;
    }

    int64_t r2 = zag_verify_record(&rec);
    if (r2 != 174) {
        return 10;
    }

    return 42;
}
HARNESS

if cc -fno-pie -no-pie "$TMP/bidir_harness.c" -L"$TMP" -lzag_cabi -o "$TMP/bidir_harness" >"$TMP/link.log" 2>&1; then
    set +e
    "$TMP/bidir_harness"
    rc=$?
    set -e
    if [ "$rc" = 42 ]; then
        ok "C <-> Zag <-> C bidirectional @repr(C) archive execution succeeded"
    else
        bad "bidirectional archive harness exit=$rc"
    fi
else
    cat "$TMP/link.log" >&2
    bad "C harness links static archive libzag_cabi.a"
fi

# ── 3. Duplicate @cabi extern declaration does not shift @cabi_export labels ─
cat >"$TMP/dup_extern.zag" <<'ZAG'
extern fn c_dup_mul(x: i64) i64 @cabi;
extern fn c_dup_mul(x: i64) i64 @cabi;

fn helper_add(x: i64) i64 {
    return x + 2;
}

pub fn zag_dup_entry(x: i64) i64 @cabi_export {
    unsafe { return helper_add(c_dup_mul(x)); }
}
ZAG

cat >"$TMP/dup_harness.c" <<'HARNESS'
#include <stdint.h>

int64_t c_dup_mul(int64_t x) { return x * 4; }
extern int64_t zag_dup_entry(int64_t x);

int main(void) {
    return zag_dup_entry(10) == 42 ? 42 : 1;
}
HARNESS

if "$ZNC" "$TMP/dup_extern.zag" --emit-obj -o "$TMP/dup_extern.o" --no-zagd --no-foreground-cache >"$TMP/dup.log" 2>&1 &&
   cc -fno-pie -no-pie "$TMP/dup_harness.c" "$TMP/dup_extern.o" -o "$TMP/dup_harness" >"$TMP/dup_link.log" 2>&1; then
    set +e
    "$TMP/dup_harness"
    rc=$?
    set -e
    if [ "$rc" = 42 ]; then
        ok "duplicate @cabi extern declaration preserves @cabi_export label alignment"
    else
        bad "duplicate @cabi extern harness exit=$rc"
    fi
else
    cat "$TMP/dup.log" "$TMP/dup_link.log" >&2 || true
    bad "duplicate @cabi extern build/link"
fi

# ── 4. Negative compile tests (fail-closed, zero artifact emitted) ───────────

expect_reject() {
    local label="$1"
    local file="$2"
    local obj="$3"
    local log="$4"
    local pattern="$5"
    if "$ZNC" "$file" --emit-obj -o "$obj" --no-zagd --no-foreground-cache >"$log" 2>&1; then
        bad "$label (unexpectedly succeeded)"
    elif [ -e "$obj" ]; then
        bad "$label (left stale object artifact)"
    elif grep -Eq "$pattern" "$log"; then
        ok "$label"
    else
        sed -n '1,40p' "$log" >&2
        bad "$label (missing expected diagnostic)"
    fi
}

cat >"$TMP/neg_export_non_repr_c.zag" <<'ZAG'
struct Plain { a: u8, b: i32 }
pub fn bad_export(p: *Plain) i32 @cabi_export {
    unsafe { return p.*.b; }
}
ZAG
expect_reject \
    "reject non-@repr(C) struct pointer in @cabi_export parameter" \
    "$TMP/neg_export_non_repr_c.zag" "$TMP/neg_export_non_repr_c.o" "$TMP/neg_export_non_repr_c.log" \
    '@cabi_export pointer parameters and returns require scalar, opaque, or @repr\(C\) pointees'

cat >"$TMP/neg_export_ret_non_repr_c.zag" <<'ZAG'
struct Plain { a: u8, b: i32 }
pub fn bad_ret() *Plain @cabi_export {
    return null as *Plain;
}
ZAG
expect_reject \
    "reject non-@repr(C) struct pointer in @cabi_export return" \
    "$TMP/neg_export_ret_non_repr_c.zag" "$TMP/neg_export_ret_non_repr_c.o" "$TMP/neg_export_ret_non_repr_c.log" \
    '@cabi_export pointer parameters and returns require scalar, opaque, or @repr\(C\) pointees'

cat >"$TMP/neg_import_non_repr_c.zag" <<'ZAG'
struct Plain { a: u8, b: i32 }
extern fn c_bad_import(p: *Plain) i32 @cabi;
pub fn bad_wrap(x: i64) i64 @cabi_export {
    return x;
}
ZAG
expect_reject \
    "reject non-@repr(C) struct pointer in @cabi extern import" \
    "$TMP/neg_import_non_repr_c.zag" "$TMP/neg_import_non_repr_c.o" "$TMP/neg_import_non_repr_c.log" \
    'v2 @cabi import pointer parameters and returns require scalar, opaque, or @repr\(C\) pointees'

cat >"$TMP/neg_bare_extern.zag" <<'ZAG'
extern fn bare_foreign(x: i64) i64;
pub fn wrap(x: i64) i64 @cabi_export {
    return x;
}
ZAG
expect_reject \
    "reject non-@cabi bare extern in edition-2027 object mode" \
    "$TMP/neg_bare_extern.zag" "$TMP/neg_bare_extern.o" "$TMP/neg_bare_extern.log" \
    'v2 foreign imports require explicit @cabi|accepts foreign declarations only as edition-2027 @cabi'

cat >"$TMP/neg_slice_ptr.zag" <<'ZAG'
pub fn bad_slice(s: *[]u8) i64 @cabi_export {
    return 0;
}
ZAG
expect_reject \
    "reject slice pointer (*[]u8) across @cabi_export boundary" \
    "$TMP/neg_slice_ptr.zag" "$TMP/neg_slice_ptr.o" "$TMP/neg_slice_ptr.log" \
    '@cabi_export pointer parameters and returns require scalar, opaque, or @repr\(C\) pointees'

mkdir -p "$TMP/v1"
printf 'name = "cabiv1"\nversion = "0"\nedition = "2026"\n' >"$TMP/v1/zag.mod"
cat >"$TMP/v1/main.zag" <<'ZAG'
pub fn zag_v1_export(x: i64) i64 @cabi_export { return x; }
ZAG
expect_reject \
    "edition 2026 rejects --emit-obj with @cabi_export" \
    "$TMP/v1/main.zag" "$TMP/v1/main.o" "$TMP/v1/main.log" \
    'edition-2027|E0200'

printf 'v2-cabi-bidirectional pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" = 0 ]
