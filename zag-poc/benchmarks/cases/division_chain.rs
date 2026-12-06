fn main() {
    let mut value: i64 = -1_234_567;
    let mut i: i64 = 0;
    while i < 50_000_000 {
        value = (value * 56_329 + 431_761) & 1_099_511_627_775;
        value -= 549_755_813_888;
        value = (value / 8) + (value % 8);
        i += 1;
    }
    println!("{value}");
}
