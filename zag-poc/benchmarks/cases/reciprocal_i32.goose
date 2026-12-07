import os;
import std;
fn parse_input(text: u8[:], limit: i64) -> i64 {
    if text.len == 0 || text.len > 10 { return -1; }
    for byte in text {
        if byte < '0' || byte > '9' { return -1; }
    }
    let value, ok = parse_int(text);
    if !ok || value > limit { return -1; }
    return value;
}
fn chain(seed: u32, trips: u32) -> u32 {
    var value: u32 = seed;
    var i: u32 = 0;
    while i < trips {
        let q: i32 = (value as i32) / 7;
        value = (q as u32) * 1664525 + 1013904223;
        i = i + 1;
    }
    return value;
}
fn main() {
    let argv = args();
    if argv.len != 3 { exit(2); }
    let seed = parse_input(argv[1], 4294967295);
    let trips = parse_input(argv[2], 2147483647);
    if seed < 0 || trips < 0 { exit(2); }
    print(chain(seed as u32, trips as u32));
}
