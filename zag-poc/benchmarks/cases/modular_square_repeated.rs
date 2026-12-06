const MASK: u32 = 16_777_215;

fn parse_input(text: &str, limit: u32) -> Option<u32> {
    if text.is_empty() || text.len() > 10 || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse::<u32>().ok().filter(|value| *value <= limit)
}

fn chain(mut value: u32, trips: u32) -> u32 {
    for _ in 0..trips {
        value = value.wrapping_mul(value) & MASK;
    }
    value
}

fn main() {
    let mut args = std::env::args_os().skip(1);
    let seed = args.next().and_then(|s| parse_input(s.to_str()?, MASK));
    let trips = args.next().and_then(|s| parse_input(s.to_str()?, 1_000_000));
    let rounds = args.next().and_then(|s| parse_input(s.to_str()?, 1_000_000));
    let (Some(seed), Some(trips), Some(rounds), None) = (seed, trips, rounds, args.next()) else {
        std::process::exit(2);
    };
    let mut state = seed;
    for i in 0..rounds {
        let square_seed = (state ^ ((i + seed) * 97)) & MASK;
        let square = chain(square_seed, trips + (state & 63));
        state = ((state * 33) ^ (square + i)) & MASK;
    }
    println!("{state}");
}
