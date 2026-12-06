import os;
import std;

fn parse_input(text: u8[:], limit: i64) -> i32 {
    if text.len == 0 || text.len > 10 { return -1; }
    for byte in text {
        if byte < '0' || byte > '9' { return -1; }
    }
    let value, ok = parse_int(text);
    if !ok || value > limit { return -1; }
    return value as i32;
}

fn chain(seed: i32, trips: i32) -> i32 {
    var value: i32 = seed;
    var i: i32 = 0;
    while i < trips {
        let widened = value as i64;
        value = ((widened * widened) & 16777215) as i32;
        i = i + 1;
    }
    return value;
}

fn main() {
    let argv = args();
    if argv.len != 4 { exit(2); }
    let seed = parse_input(argv[1], 16777215);
    let trips = parse_input(argv[2], 1000000);
    let rounds = parse_input(argv[3], 1000000);
    if seed < 0 || trips < 0 || rounds < 0 { exit(2); }
    var state: i32 = seed;
    var i: i32 = 0;
    while i < rounds {
        let square_seed = (state ^ ((i + seed) * 97)) & 16777215;
        let square = chain(square_seed, trips + (state & 63));
        state = ((state * 33) ^ (square + i)) & 16777215;
        i = i + 1;
    }
    print(state);
}
