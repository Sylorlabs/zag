#!/usr/bin/env bash
# Reject retired implementation languages and compiler paths in the current tree.
set -eu
cd "$(dirname "$0")/.."

fail=0

# External-loader fixtures provide independent C ABI oracles. Standalone
# benchmark references are compiled and run as separate executables. Keep
# the exceptions exact so compiler and runtime code must still be Zag.
forbidden_files=
while IFS= read -r file; do
    case "$file" in
        ./tests/reference_apps/dynamic_plugin/answer_plugin.c|./tests/fixtures/macos_dylib_loader.c|\
        ./benchmarks/cases/loop_chain.c|./benchmarks/cases/loop_chain.rs|\
        ./benchmarks/cases/loop_chain.goose|./benchmarks/cases/loop_chain_args.c|\
        ./benchmarks/cases/loop_chain_args.rs|./benchmarks/cases/loop_chain_args.goose|\
        ./benchmarks/cases/loop_chain_repeated.c|./benchmarks/cases/division_chain.c|\
        ./benchmarks/cases/division_chain.rs|./benchmarks/cases/division_chain.goose|\
        ./benchmarks/cases/reciprocal_i32.c|./benchmarks/cases/reciprocal_i32.goose|\
        ./benchmarks/cases/reciprocal_i32.rs|./benchmarks/run_vector_reduction.py|\
        ./experiments/choice/temperatures/reference.cpp|\
        ./experiments/choice/temperatures/reference.py|\
        ./experiments/choice/temperatures/reference.js|\
        ./experiments/choice/temperatures/compare_languages.py) ;;
        *) forbidden_files=$'\n'"$file"$forbidden_files ;;
    esac
done <<EOF
$(find . \( -path './.git' -o -path './build' \) -prune -o -type f \
    \( -iname '*.c' -o -iname '*.h' -o -iname '*.py' -o -iname '*.zig' -o -iname '*.goose' -o \
       -iname '*.rs' -o -iname '*.js' -o -iname 'Cargo.toml' -o -iname 'Cargo.lock' \) -print)
EOF

if [ -n "$forbidden_files" ]; then
    echo "XX forbidden non-Zag implementation/oracle files in the working tree:"
    echo "$forbidden_files"
    fail=1
else
    echo "ok no non-Zag implementation files; only explicit ABI fixtures and benchmark references are allowed"
fi

for path in zagc selfhost/zagc selfhost/zagc.zag selfhost/codegen.zag std/runtime.c \
    run_tests.sh tests/run_selfhost.sh tests/run_selfhost_features.sh; do
    if [ -e "$path" ]; then
        echo "XX retired compiler path exists: $path"
        fail=1
    fi
done

if [ "$fail" -eq 0 ]; then
    echo "ok retired compiler and oracle paths remain absent"
fi

exit "$fail"
