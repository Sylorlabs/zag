#!/usr/bin/env bash
# Edition-2027 concurrency litmus, contention stress, and fail-closed boundary
# verification for Linux x86-64.
#
# Negative checks prove:
#   - edition-2026 gating for @atomicFence and AtomicI64
#   - safe-context, arity, dynamic-order, and out-of-range @atomicFence rejection
#   - typed-authority memory-order validation on AtomicI64 receiver operations
#   - @realtime effect rejection for fences, futexes, threads, and AtomicI64
#
# Positive checks execute natively under explicit timeout bounds to prove:
#   - non-relaxed @atomicFence(1..4) emits x86-64 MFENCE (0f ae f0)
#   - Store-Buffering / Dekker sequential consistency with @atomicFence(4)
#   - Acquire/Release message-passing handoff with @atomicFence(1/2)
#   - 4-thread AtomicI64 RMW + CAS contention (locked XADD & CMPXCHG)
#   - 2-consumer futex producer-consumer wake stress with zero lost wakes
set -euo pipefail
cd "$(dirname "$0")/.."

ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac
tmp=$(mktemp -d /tmp/zag-v2-concurrency-litmus.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
ok()  { echo "  ok  $1"; pass=$((pass + 1)); }
bad() { echo "  XX  $1"; fail=$((fail + 1)); }

project_2027() {
  mkdir -p "$tmp/$1"
  printf 'name = "v2litmus-%s"\nversion = "0"\nedition = "2027"\n' "$1" >"$tmp/$1/zag.mod"
}

project_2026() {
  mkdir -p "$tmp/$1"
  printf 'name = "v1compat-%s"\nversion = "0"\nedition = "2026"\n' "$1" >"$tmp/$1/zag.mod"
}

reject_2027() {
  local name=$1 source=$2 needle=$3
  project_2027 "$name"
  printf '%s\n' "$source" >"$tmp/$name/main.zag"
  if (cd "$tmp/$name" && "$ZNC" main.zag --no-zagd --no-analyze --no-foreground-cache -o out) >"$tmp/$name/log" 2>&1 || [ -e "$tmp/$name/out" ]; then
    bad "$name was unexpectedly accepted"
  else
    if grep -Eq "$needle" "$tmp/$name/log"; then
      ok "$name rejected"
    else
      bad "$name diagnostic mismatch"
      sed -n '1,16p' "$tmp/$name/log" >&2
    fi
  fi
}

reject_2026() {
  local name=$1 source=$2 needle=$3
  project_2026 "$name"
  printf '%s\n' "$source" >"$tmp/$name/main.zag"
  if (cd "$tmp/$name" && "$ZNC" main.zag --no-zagd --no-analyze --no-foreground-cache -o out) >"$tmp/$name/log" 2>&1 || [ -e "$tmp/$name/out" ]; then
    bad "$name was unexpectedly accepted in edition 2026"
  else
    if grep -Eq "$needle" "$tmp/$name/log"; then
      ok "$name rejected in edition 2026"
    else
      bad "$name edition-2026 diagnostic mismatch"
      sed -n '1,16p' "$tmp/$name/log" >&2
    fi
  fi
}

# ── 1. Edition-2026 gating (v1 compatibility preserved) ─────────────────────
reject_2026 "edition26-atomic-i64" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(0); return 0; }' \
  'edition = "2027"|E0200|E0204'

reject_2026 "edition26-fence" \
  'fn main() i32 { @atomicFence(4); return 0; }' \
  'edition = "2027"|atomic fence requires unsafe|E0200|E0204'

# ── 2. @atomicFence negative compile tests ──────────────────────────────────
reject_2027 "fence-safe" \
  'fn main() i32 { @atomicFence(4); return 0; }' \
  'atomic fence requires unsafe'

reject_2027 "fence-dynamic" \
  'fn main() i32 { unsafe { let order:i64=4; @atomicFence(order); return 0; } }' \
  'atomic fence order must be an integer literal'

reject_2027 "fence-out-of-range" \
  'fn main() i32 { unsafe { @atomicFence(5); return 0; } }' \
  'atomic fence order must be an integer literal'

reject_2027 "fence-wrong-arity" \
  'fn main() i32 { unsafe { @atomicFence(); return 0; } }' \
  'atomic fence expects one literal memory order'

# ── 3. AtomicI64 receiver typed-authority order validation ──────────────────
reject_2027 "atomic-i64-load-release" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { return a.load(2) as i32; } }' \
  'atomic load memory order cannot be release or acq_rel'

reject_2027 "atomic-i64-load-acqrel" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { return a.load(3) as i32; } }' \
  'atomic load memory order cannot be release or acq_rel'

reject_2027 "atomic-i64-store-acquire" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { a.store(9,1); return 0; } }' \
  'atomic store memory order cannot be acquire or acq_rel'

reject_2027 "atomic-i64-cas-fail-stronger" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { return a.compare_exchange(7,9,2,1) as i32; } }' \
  'failure order must be relaxed/acquire/seq_cst and no stronger than success'

reject_2027 "atomic-i64-cas-fail-release" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { return a.compare_exchange(7,9,4,2) as i32; } }' \
  'failure order must be relaxed/acquire/seq_cst and no stronger than success'

reject_2027 "atomic-i64-rmw-dynamic-order" \
  'fn main() i32 { let a:AtomicI64=@atomicI64(7); unsafe { let o:i64=4; return a.fetch_add(1,o) as i32; } }' \
  'atomic memory order must be an integer literal'

# ── 4. @realtime effect rejection tests ─────────────────────────────────────
reject_2027 "realtime-atomic-fence" \
  'fn bad() void @realtime { unsafe { @atomicFence(4); } } fn main() i32 { return 0; }' \
  '@realtime|capability violation|E0002'

reject_2027 "realtime-futex-wait" \
  'fn bad() i64 @realtime { unsafe { let x:i32=0; let p:*const i32=(&x) as *const i32; return @atomicWait32(p,0); } } fn main() i32 { return 0; }' \
  '@realtime|capability violation|E0002'

reject_2027 "realtime-thread-spawn" \
  'fn w() void {} fn bad() void @realtime { unsafe { let h:*opaque=@threadSpawn(w); @threadJoin(h); } } fn main() i32 { return 0; }' \
  '@realtime|capability violation|E0002'

reject_2027 "realtime-atomic-i64" \
  'fn bad() i64 @realtime { let a:AtomicI64=@atomicI64(0); unsafe { return a.load(1); } } fn main() i32 { return 0; }' \
  '@realtime|capability violation|E0002'

# ── 5. Positive: @atomicFence x86-64 machine-code lowering across orders ────
for ord in 1 2 3 4; do
  name="fence-mfence-order-${ord}"
  project_2027 "$name"
  printf 'fn main() i32 { unsafe { @atomicFence(%s); return 42; } }\n' "$ord" >"$tmp/$name/main.zag"
  if (cd "$tmp/$name" && "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o out) >"$tmp/$name/log" 2>&1 && [ -x "$tmp/$name/out" ]; then
    set +e; timeout 5 "$tmp/$name/out"; rc=$?; set -e
    bytes=$(od -An -tx1 -v "$tmp/$name/out" | tr -d ' \n')
    if [ "$rc" -eq 42 ] && printf '%s' "$bytes" | grep -q '0faef0'; then
      ok "@atomicFence($ord) executes and emits x86-64 MFENCE (0f ae f0)"
    else
      bad "@atomicFence($ord) rc=$rc or missing MFENCE"
      sed -n '1,16p' "$tmp/$name/log" >&2
    fi
  else
    bad "@atomicFence($ord) failed to compile"
    sed -n '1,16p' "$tmp/$name/log" >&2
  fi
done

# ── 6. Positive Litmus 1: Store-Buffering / Dekker SC with @atomicFence(4) ──
project_2027 "litmus-sb-dekker"
cat >"$tmp/litmus-sb-dekker/main.zag" <<'EOF'
global let sb_x: AtomicI64;
global let sb_y: AtomicI64;
global let sb_r2: AtomicI64;
global let sb_round: AtomicI64;
global let sb_done: AtomicI64;

fn sb_worker() void {
    unsafe {
        let r: i64 = 1;
        while (r <= 20000) {
            while (sb_round.load(1) < r) { }
            sb_y.store(1, 0);
            @atomicFence(4);
            let seen_x: i64 = sb_x.load(0);
            sb_r2.store(seen_x, 2);
            sb_done.store(r, 2);
            r = r + 1;
        }
    }
}

fn main() i32 {
    unsafe {
        let h: *opaque = @threadSpawn(sb_worker);
        let violations: i64 = 0;
        let r: i64 = 1;
        while (r <= 20000) {
            sb_x.store(0, 0);
            sb_y.store(0, 0);
            sb_r2.store(2, 0);
            sb_round.store(r, 2);
            sb_x.store(1, 0);
            @atomicFence(4);
            let r1: i64 = sb_y.load(0);
            while (sb_done.load(1) < r) { }
            let r2: i64 = sb_r2.load(1);
            if (r1 == 0 && r2 == 0) {
                violations = violations + 1;
            }
            r = r + 1;
        }
        @threadJoin(h);
        if (violations == 0) { return 42; }
        return 1;
    }
}
EOF
if (cd "$tmp/litmus-sb-dekker" && "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o app) >"$tmp/litmus-sb-dekker/log" 2>&1 && [ -x "$tmp/litmus-sb-dekker/app" ]; then
  set +e; timeout 15 "$tmp/litmus-sb-dekker/app"; rc=$?; set -e
  bytes=$(od -An -tx1 -v "$tmp/litmus-sb-dekker/app" | tr -d ' \n')
  if [ "$rc" -eq 42 ] && printf '%s' "$bytes" | grep -q '0faef0'; then
    ok "Store-Buffering / Dekker litmus (20,000 rounds, @atomicFence(4) MFENCE): 0 SC violations"
  else
    bad "Store-Buffering / Dekker litmus failed (rc=$rc)"
    sed -n '1,20p' "$tmp/litmus-sb-dekker/log" >&2
  fi
else
  bad "Store-Buffering / Dekker litmus failed to compile"
  sed -n '1,20p' "$tmp/litmus-sb-dekker/log" >&2
fi

# ── 7. Positive Litmus 2: Message-Passing (MP) Acquire/Release Handoff ──────
project_2027 "litmus-mp-handoff"
cat >"$tmp/litmus-mp-handoff/main.zag" <<'EOF'
global let mp_data1: i64;
global let mp_data2: i64;
global let mp_flag: AtomicI64;
global let mp_ack: AtomicI64;

fn mp_producer() void {
    unsafe {
        let r: i64 = 1;
        while (r <= 20000) {
            mp_data1 = r * 3 + 7;
            mp_data2 = r * 5 + 11;
            @atomicFence(2);
            mp_flag.store(r, 2);
            while (mp_ack.load(1) < r) { }
            r = r + 1;
        }
    }
}

fn main() i32 {
    unsafe {
        let h: *opaque = @threadSpawn(mp_producer);
        let mismatches: i64 = 0;
        let r: i64 = 1;
        while (r <= 20000) {
            while (mp_flag.load(1) < r) { }
            @atomicFence(1);
            let d1: i64 = mp_data1;
            let d2: i64 = mp_data2;
            if (d1 != r * 3 + 7 || d2 != r * 5 + 11) {
                mismatches = mismatches + 1;
            }
            mp_ack.store(r, 2);
            r = r + 1;
        }
        @threadJoin(h);
        if (mismatches == 0) { return 42; }
        return 1;
    }
}
EOF
if (cd "$tmp/litmus-mp-handoff" && "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o app) >"$tmp/litmus-mp-handoff/log" 2>&1 && [ -x "$tmp/litmus-mp-handoff/app" ]; then
  set +e; timeout 15 "$tmp/litmus-mp-handoff/app"; rc=$?; set -e
  if [ "$rc" -eq 42 ]; then
    ok "Message-Passing acquire/release handoff litmus (20,000 rounds): 0 stale reads"
  else
    bad "Message-Passing litmus failed (rc=$rc)"
    sed -n '1,20p' "$tmp/litmus-mp-handoff/log" >&2
  fi
else
  bad "Message-Passing litmus failed to compile"
  sed -n '1,20p' "$tmp/litmus-mp-handoff/log" >&2
fi

# ── 8. Positive Stress 3: 4-Thread AtomicI64 RMW + CAS Contention ───────────
project_2027 "stress-rmw-cas"
cat >"$tmp/stress-rmw-cas/main.zag" <<'EOF'
global let stress_sum: AtomicI64;
global let stress_cas: AtomicI64;

fn contention_worker(weight: i64) void {
    unsafe {
        let i: i64 = 0;
        while (i < 10000) {
            let _old: i64 = stress_sum.fetch_add(weight, 4);
            let done: i32 = 0;
            while (done == 0) {
                let cur: i64 = stress_cas.load(1);
                let prev: i64 = stress_cas.compare_exchange(cur, cur + 1, 4, 1);
                if (prev == cur) { done = 1; }
            }
            i = i + 1;
        }
    }
}

fn main() i32 {
    unsafe {
        let t1: *opaque = @threadSpawn(contention_worker, 1);
        let t2: *opaque = @threadSpawn(contention_worker, 2);
        let t3: *opaque = @threadSpawn(contention_worker, 3);
        let t4: *opaque = @threadSpawn(contention_worker, 4);
        @threadJoin(t1);
        @threadJoin(t2);
        @threadJoin(t3);
        @threadJoin(t4);
        let total_sum: i64 = stress_sum.load(4);
        let total_cas: i64 = stress_cas.load(4);
        if (total_sum == 100000 && total_cas == 40000) { return 42; }
        return 1;
    }
}
EOF
if (cd "$tmp/stress-rmw-cas" && "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o app) >"$tmp/stress-rmw-cas/log" 2>&1 && [ -x "$tmp/stress-rmw-cas/app" ]; then
  set +e; timeout 15 "$tmp/stress-rmw-cas/app"; rc=$?; set -e
  bytes=$(od -An -tx1 -v "$tmp/stress-rmw-cas/app" | tr -d ' \n')
  if [ "$rc" -eq 42 ] && printf '%s' "$bytes" | grep -Eq 'f0480fc1[0-9a-f]{2}' && printf '%s' "$bytes" | grep -Eq 'f0(48|4c)0fb1[0-9a-f]{2}'; then
    ok "4-thread AtomicI64 RMW + CAS contention (40,000 CAS + 40,000 fetch_add): exact totals and locked x86 opcodes"
  else
    bad "4-thread RMW + CAS contention failed (rc=$rc)"
    sed -n '1,20p' "$tmp/stress-rmw-cas/log" >&2
  fi
else
  bad "4-thread RMW + CAS contention failed to compile"
  sed -n '1,20p' "$tmp/stress-rmw-cas/log" >&2
fi

# ── 9. Positive Stress 4: Multi-Thread Futex Wake Stress (No Lost Wakes) ────
project_2027 "stress-futex-wake"
cat >"$tmp/stress-futex-wake/main.zag" <<'EOF'
global let futex_seq: i32;
global let futex_ready: AtomicI64;
global let futex_consumed: AtomicI64;

fn futex_consumer(id: i64) void {
    unsafe {
        let fp: *mut i32 = (&futex_seq) as *mut i32;
        let step: i32 = 1;
        while (step <= 200) {
            let _r: i64 = futex_ready.fetch_add(1, 4);
            let done: i32 = 0;
            while (done == 0) {
                @atomicFence(1);
                let cur: i32 = futex_seq;
                if (cur >= step) {
                    done = 1;
                } else {
                    let _w: i64 = @atomicWait32(fp, cur);
                }
            }
            let _c: i64 = futex_consumed.fetch_add(id, 4);
            step = step + 1;
        }
    }
}

fn main() i32 {
    unsafe {
        let c1: *opaque = @threadSpawn(futex_consumer, 1);
        let c2: *opaque = @threadSpawn(futex_consumer, 2);
        let fp: *mut i32 = (&futex_seq) as *mut i32;
        let step: i32 = 1;
        while (step <= 200) {
            let target: i64 = (step as i64) * 2;
            while (futex_ready.load(1) < target) { }
            futex_seq = step;
            @atomicFence(4);
            let _woken: i64 = @atomicWake32(fp, 2);
            step = step + 1;
        }
        @threadJoin(c1);
        @threadJoin(c2);
        if (futex_consumed.load(4) == 600) { return 42; }
        return 1;
    }
}
EOF
if (cd "$tmp/stress-futex-wake" && "$ZNC" main.zag --safety=checked --no-zagd --no-analyze --no-foreground-cache -o app) >"$tmp/stress-futex-wake/log" 2>&1 && [ -x "$tmp/stress-futex-wake/app" ]; then
  set +e; timeout 15 "$tmp/stress-futex-wake/app"; rc=$?; set -e
  if [ "$rc" -eq 42 ]; then
    ok "2-consumer futex producer-consumer wake stress (200 cycles): 0 lost wakes / deadlocks"
  else
    bad "futex wake stress failed or timed out (rc=$rc)"
    sed -n '1,20p' "$tmp/stress-futex-wake/log" >&2
  fi
else
  bad "futex wake stress failed to compile"
  sed -n '1,20p' "$tmp/stress-futex-wake/log" >&2
fi

echo "v2 concurrency litmus & stress: pass=$pass fail=$fail"
test "$fail" -eq 0
