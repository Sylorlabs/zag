import std;

fn main() {
    var value: i64 = -1234567;
    var i: i64 = 0;
    while i < 50000000 {
        value = (value * 56329 + 431761) & 1099511627775;
        value = value - 549755813888;
        value = (value / 8) + rem(value, 8);
        i = i + 1;
    }
    print(value);
}
