// Standalone reference for benchmarks/cases/loop_chain_args.zag.
fn parse_input(text: &str, limit: i32) -> Option<i32> {
    if text.is_empty() || text.len() > 10 || !text.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    text.parse::<i32>().ok().filter(|value| *value <= limit)
}

fn chain(seed: i32, trips: i32) -> i32 {
    let mut value = seed;
    let mut i: i32 = 0;
    while i < trips {
        value = value * 33 + 17;
        value &= 16_777_215;
        i += 1;
    }
    value
}

fn main() {
    let mut args = std::env::args_os().skip(1);
    let seed = args
        .next()
        .and_then(|text| parse_input(text.to_str()?, 16_777_215));
    let trips = args
        .next()
        .and_then(|text| parse_input(text.to_str()?, i32::MAX));
    let (Some(seed), Some(trips), None) = (seed, trips, args.next()) else {
        std::process::exit(2);
    };
    println!("{}", chain(seed, trips));
}
