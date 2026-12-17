# Legacy native collections

The native edition-2026 convenience modules `selfhost/std/fmt.zag` and
`selfhost/std/hashmap.zag` have explicit storage contracts.

* `fmt_join` and `fmt_concat` return one owned buffer of the exact requested
  byte length plus a terminator. The caller releases the returned slice with
  `_zag_str_free`. This includes empty and singleton input, which formerly
  had inconsistent ownership. Embedded zero bytes remain part of the slice.
* The builder measures the output with a wide accumulator before allocating.
  Invalid lengths and requests beyond the signed i32 allocator limit report an
  error and terminate without copying input. As a result the effect checker
  includes IO on error paths. Growth guards also prevent capacity overflow.
* The string map owns its nonempty key copies. A deletion releases that key
  and leaves a tombstone; resizing transfers live keys to explicitly cleared
  slots; destruction releases remaining keys and slot arrays. Calling free
  again after destruction is harmless.

The legacy layout is edition 2026. This does not certify the raw-pointer API
under the edition-2027 ownership or memory-sanitizer authorities.

Run `bash tests/run_collection_quality.sh` with a current compiler.
It checks exact join/concat bytes, empty and singleton ownership, binary
payloads, resize and tombstone reinsertion for 2,000 keys, repeated release,
and overflow refusals. The preexisting stdlib2 test is also exercised.

For a native timing probe compile `tests/collection_benchmark.zag` and run
it. The comparison uses 4,096 strings of sixteen characters and a one-byte
separator, checking each output against the independently reconstructed
quadratic concatenation. The quadratic control frees each previous prefix,
so the comparison does not depend on the legacy implementation leaking.
The new algorithm copies a total of 69,631 output bytes, whereas the old
algorithm copies progressively longer prefixes. Millisecond clock resolution
makes sub-millisecond values unsuitable for precise speedup estimates.
