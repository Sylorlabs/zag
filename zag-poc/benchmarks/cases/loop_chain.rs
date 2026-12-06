// Standalone reference for benchmarks/cases/loop_chain.zag.
fn main() {
    let mut value: u32 = 1_234_567;
    let mut i: u32 = 0;
    while i < 50_000_000 {
        value = value * 33 + 17;
        value &= 16_777_215;
        i += 1;
    }
    if value != 14_333_703 {
        std::process::exit(1);
    }
    println!("{value}");
}
