#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ZNC=${ZNC:-./znc}
case "$ZNC" in
    /*) ;;
    *) ZNC="$PWD/${ZNC#./}" ;;
esac
repo_root=$PWD
tmp=$(mktemp -d /tmp/zag-script-lifetime.XXXXXX)
trap 'find "$tmp" -depth -delete' EXIT
mkdir -p "$tmp/compiler"
ln -s "$ZNC" "$tmp/compiler/znc"
ln -s "$repo_root/selfhost" "$tmp/compiler/selfhost"
ln -s "$repo_root/std" "$tmp/compiler/std"
ZNC="$tmp/compiler/znc"
printf 'payload' >"$tmp/input.txt"
cat >"$tmp/escape.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
let data = read_file("input.txt");
retain(data);
ZAG
if (cd "$tmp" && "$ZNC" check escape.zag --no-zagd --no-analyze >escape.log 2>&1); then
    echo "Script lifetime escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'Script-context value may escape through helper, extern, or unknown call to `retain`' "$tmp/escape.log"
cat >"$tmp/safe.zag" <<'ZAG'
script;
let data = read_file("input.txt");
println(data);
ZAG
(cd "$tmp" && "$ZNC" check safe.zag --no-zagd --no-analyze >/dev/null)
cat >"$tmp/helper.zag" <<'ZAG'
script;
fn show(value: []u8) void { println(value); }
let data = read_file("input.txt");
show(data);
ZAG
(cd "$tmp" && "$ZNC" check helper.zag --no-zagd --no-analyze >/dev/null)
# Run the output helpers and leave a same-named function parameter alone.
cat >"$tmp/helper_calls.zag" <<'ZAG'
script;
fn show(value: []u8) void { print(value); println(value); say(value); }
fn inc(x: i32) i32 { return x+1; }
fn route(println: fn(i32) i32) i32 { return println(41); }
show("hi");
if (route(inc) != 42) { return 1; }
return 0;
ZAG
(cd "$tmp" && "$ZNC" helper_calls.zag --no-zagd --no-foreground-cache -o helpers >/dev/null && ./helpers >actual)
printf 'hihi\nhi\n' | cmp - "$tmp/actual"
cat >"$tmp/shadowed_println.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
fn println(value: []u8) void { retain(value); }
let data = read_file("input.txt");
println(data);
ZAG
if (cd "$tmp" && "$ZNC" check shadowed_println.zag --no-zagd --no-analyze >shadowed_println.log 2>&1); then
    echo "user-defined println lifetime escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `println`' "$tmp/shadowed_println.log"
cat >"$tmp/extern_shadowed_println.zag" <<'ZAG'
script;
extern fn println(value: []u8) void
let data = read_file("input.txt");
println(data);
ZAG
if (cd "$tmp" && "$ZNC" check extern_shadowed_println.zag --no-zagd --no-analyze >extern_shadowed_println.log 2>&1); then
    echo "extern-shadowed println lifetime escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `println`' "$tmp/extern_shadowed_println.log"
cat >"$tmp/prefix_sink.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
fn script_list_sink(value: []u8) void { retain(value); }
let data = read_file("input.txt");
script_list_sink(data);
ZAG
if (cd "$tmp" && "$ZNC" check prefix_sink.zag --no-zagd --no-analyze >prefix_sink.log 2>&1); then
    echo "prefix-named user helper lifetime escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `script_list_sink`' "$tmp/prefix_sink.log"
cat >"$tmp/helper_return.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
fn relay(value: []u8) []u8 { return value; }
let data = read_file("input.txt");
retain(relay(data));
ZAG
if (cd "$tmp" && "$ZNC" check helper_return.zag --no-zagd --no-analyze >helper_return.log 2>&1); then
    echo "helper-return escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `retain`' "$tmp/helper_return.log"
cat >"$tmp/helper_sink.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
fn sink(value: []u8) void { retain(value); }
fn relay(value: []u8) void { sink(value); }
let data = read_file("input.txt");
relay(data);
ZAG
if (cd "$tmp" && "$ZNC" check helper_sink.zag --no-zagd --no-analyze >helper_sink.log 2>&1); then
    echo "transitive helper escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `relay`' "$tmp/helper_sink.log"
cat >"$tmp/lib.zag" <<'ZAG'
extern fn retain(value: []u8) void
fn imported_sink(value: []u8) void { retain(value); }
ZAG
cat >"$tmp/imported_sink.zag" <<'ZAG'
script;
@import("lib.zag")
let data = read_file("input.txt");
imported_sink(data);
ZAG
if (cd "$tmp" && "$ZNC" check imported_sink.zag --no-zagd --no-analyze >imported_sink.log 2>&1); then
    echo "imported helper escape unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `imported_sink`' "$tmp/imported_sink.log"
cat >"$tmp/ordinary_make.zag" <<'ZAG'
script;
let data = make[u8](16);
println(data.len);
ZAG
if (cd "$tmp" && "$ZNC" check ordinary_make.zag --no-zagd --no-analyze >ordinary_make.log 2>&1); then
    echo "unaccounted root make unexpectedly accepted" >&2; exit 1
fi
grep -q 'root make is not charged to ScriptContext' "$tmp/ordinary_make.log"
cat >"$tmp/foreign_delete.zag" <<'ZAG'
script;
struct Pair { value: i64 }
let pair: *Pair = new(Pair{ .value = 7 });
delete(pair);
ZAG
if (cd "$tmp" && "$ZNC" check foreign_delete.zag --no-zagd --no-analyze >foreign_delete.log 2>&1); then
    echo "Script arena value passed to delete unexpectedly accepted" >&2; exit 1
fi
grep -q '`delete` cannot deallocate a Script-context value' "$tmp/foreign_delete.log"
cat >"$tmp/foreign_raw_free.zag" <<'ZAG'
script;
let bytes: *i8 = script_alloc(8);
_zag_free(bytes);
ZAG
if (cd "$tmp" && "$ZNC" check foreign_raw_free.zag --no-zagd --no-analyze >foreign_raw_free.log 2>&1); then
    echo "Script arena value passed to _zag_free unexpectedly accepted" >&2; exit 1
fi
grep -q '`_zag_free` cannot deallocate a Script-context value' "$tmp/foreign_raw_free.log"
cat >"$tmp/switch_escape.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
let data = read_file("input.txt");
switch (1) { 1 => { retain(data); } else => {} }
ZAG
if (cd "$tmp" && "$ZNC" check switch_escape.zag --no-zagd --no-analyze >switch_escape.log 2>&1); then
    echo "Script lifetime escape in switch arm unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `retain`' "$tmp/switch_escape.log"
cat >"$tmp/switch_free.zag" <<'ZAG'
script;
let bytes: *i8 = script_alloc(8);
switch (1) { 1 => { _zag_free(bytes); } else => {} }
ZAG
if (cd "$tmp" && "$ZNC" check switch_free.zag --no-zagd --no-analyze >switch_free.log 2>&1); then
    echo "Script foreign free in switch arm unexpectedly accepted" >&2; exit 1
fi
grep -q '`_zag_free` cannot deallocate a Script-context value' "$tmp/switch_free.log"
cat >"$tmp/switch_make.zag" <<'ZAG'
script;
switch (1) { 1 => { let data = make[u8](16); println(data.len); } else => {} }
ZAG
if (cd "$tmp" && "$ZNC" check switch_make.zag --no-zagd --no-analyze >switch_make.log 2>&1); then
    echo "unaccounted root make in switch arm unexpectedly accepted" >&2; exit 1
fi
grep -q 'root make is not charged to ScriptContext' "$tmp/switch_make.log"
cat >"$tmp/aggregate_escape.zag" <<'ZAG'
script;
struct Payload { bytes: []u8 }
extern fn retain_payload(value: Payload) void
let data = read_file("input.txt");
let payload = Payload{ .bytes = data };
retain_payload(payload);
ZAG
if (cd "$tmp" && "$ZNC" check aggregate_escape.zag --no-zagd --no-analyze >aggregate_escape.log 2>&1); then
    echo "Script lifetime escape nested in aggregate unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `retain_payload`' "$tmp/aggregate_escape.log"
cat >"$tmp/reassigned_escape.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
let data = read_file("input.txt");
let forwarded: []u8 = "";
forwarded = data;
retain(forwarded);
ZAG
if (cd "$tmp" && "$ZNC" check reassigned_escape.zag --no-zagd --no-analyze >reassigned_escape.log 2>&1); then
    echo "Script lifetime escape after local reassignment unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `retain`' "$tmp/reassigned_escape.log"
cat >"$tmp/aggregate_make.zag" <<'ZAG'
script;
struct Payload { bytes: []u8 }
let payload = Payload{ .bytes = make[u8](16) };
println(payload.bytes.len);
ZAG
if (cd "$tmp" && "$ZNC" check aggregate_make.zag --no-zagd --no-analyze >aggregate_make.log 2>&1); then
    echo "unaccounted root make nested in aggregate unexpectedly accepted" >&2; exit 1
fi
grep -q 'root make is not charged to ScriptContext' "$tmp/aggregate_make.log"
cat >"$tmp/switch_expression_escape.zag" <<'ZAG'
script;
extern fn retain(value: []u8) void
let data = read_file("input.txt");
let alias: []u8 = switch (1) { 1 => data else => "" };
retain(alias);
ZAG
if (cd "$tmp" && "$ZNC" check switch_expression_escape.zag --no-zagd --no-analyze >switch_expression_escape.log 2>&1); then
    echo "Script lifetime escape through switch expression unexpectedly accepted" >&2; exit 1
fi
grep -q 'call to `retain`' "$tmp/switch_expression_escape.log"
cat >"$tmp/root_helper_make.zag" <<'ZAG'
script;
fn build() []u8 { return make[u8](16); }
let bytes = build();
println(bytes.len);
ZAG
if (cd "$tmp" && "$ZNC" check root_helper_make.zag --no-zagd --no-analyze >root_helper_make.log 2>&1); then
    echo "reachable root helper make unexpectedly accepted" >&2; exit 1
fi
grep -q 'reachable Script helper `build` uses make or new outside ScriptContext' "$tmp/root_helper_make.log"
cat >"$tmp/root_helper_new.zag" <<'ZAG'
script;
struct Pair { value: i64 }
fn build() *Pair { return new(Pair{ .value = 7 }); }
let pair = build();
println(pair.*.value);
ZAG
if (cd "$tmp" && "$ZNC" check root_helper_new.zag --no-zagd --no-analyze >root_helper_new.log 2>&1); then
    echo "reachable root helper new unexpectedly accepted" >&2; exit 1
fi
grep -q 'reachable Script helper `build` uses make or new outside ScriptContext' "$tmp/root_helper_new.log"
cat >"$tmp/root_helper_raw_alloc.zag" <<'ZAG'
script;
fn build() *i8 { return _zag_malloc(8) as *i8; }
let bytes = build();
println(bytes as i64);
ZAG
if (cd "$tmp" && "$ZNC" check root_helper_raw_alloc.zag --no-zagd --no-analyze >root_helper_raw_alloc.log 2>&1); then
    echo "reachable root helper raw allocator unexpectedly accepted" >&2; exit 1
fi
grep -q 'reachable Script helper `build` uses a raw runtime allocator outside ScriptContext' "$tmp/root_helper_raw_alloc.log"
cat >"$tmp/root_helper_zalloc.zag" <<'ZAG'
script;
fn build_words() []f32 { return zalloc(8); }
let words = build_words();
println(words.len);
ZAG
if (cd "$tmp" && "$ZNC" check root_helper_zalloc.zag --no-zagd --no-analyze >root_helper_zalloc.log 2>&1); then
    echo "reachable root helper zalloc unexpectedly accepted" >&2; exit 1
fi
grep -q 'reachable Script helper `build_words` uses a raw runtime allocator outside ScriptContext' "$tmp/root_helper_zalloc.log"
cat >"$tmp/root_helper_strdup.zag" <<'ZAG'
script;
fn duplicate() []u8 { return _zag_strdup("payload"); }
let copy = duplicate();
println(copy);
ZAG
if (cd "$tmp" && "$ZNC" check root_helper_strdup.zag --no-zagd --no-analyze >root_helper_strdup.log 2>&1); then
    echo "reachable root helper _zag_strdup unexpectedly accepted" >&2; exit 1
fi
grep -q 'reachable Script helper `duplicate` uses a raw runtime allocator outside ScriptContext' "$tmp/root_helper_strdup.log"
echo 'script lifetime: pass=26 fail=0'
