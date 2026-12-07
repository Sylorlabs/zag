fn main() {
    let mut args = std::env::args().skip(1);
    let mut state = args.next().unwrap().parse::<u32>().unwrap();
    let trips = args.next().unwrap().parse::<u32>().unwrap();
    for _ in 0..trips {
        let quotient = (state as i32) / 7;
        state = (quotient as u32).wrapping_mul(1664525).wrapping_add(1013904223);
    }
    println!("{state}");
}
