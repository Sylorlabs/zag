// Standalone reference for benchmarks/cases/loop_chain.zag.
fn main() {
    var value: u32 = 1234567;
    var i: u32 = 0;
    while i < 50000000 {
        value = value * 33 + 17;
        value = value & 16777215;
        i = i + 1;
    }
    if value != 14333703 { exit(1); }
    print(value);
}
