# Four-accumulator page-boundary regression

The standalone runner is archived as [fouracc_page_guard_matrix.py](https://chatgpt.com/library?file_id=libfile_adb31f7c9de081918b529d388619bff5&account_id=personal). The repository's retired-language policy rejects adding new Python files, so it is not checked into this tree. Restore that archived file to `tests/regression/` to rerun it with the source-built focused driver:

```sh
python3 tests/regression/fouracc_page_guard_matrix.py /path/to/focused-driver
```

The driver accepts `SOURCE OUTPUT avx512`, as the focused qualification driver does. The test compiles a vectorized `i32` reduction, confirms the AVX-512 ZIR-direct path, and executes 32 expected-sum checks with input ending at an unmapped page. It also checks null input for zero and `INT_MIN` lengths. The exact failing boundary is phase 4, length 40, one full 32-element vector group after the eight-element peel, with the last load ending at the mapped page boundary.

The pre-fix failing ELF is reproduced from the qualification record and exits with SIGSEGV (139); the current fixed 34-case ELF exits 0. Ordinary CLI guard rows cover only small aligned reductions and do not exercise this specialized 32-element path.
