BEGIN {
    seed = 731
    for (i = 0; i < 250000; i++) {
        seed = (seed * 48271) % 2147483647
        station = seed % 503
        if (station == 0) name = "São Paulo"
        else if (station == 1) name = "東京"
        else if (station == 2) name = "New York"
        else name = sprintf("Station %03d", station)
        seed = (seed * 48271) % 2147483647
        v = (seed % 1999) - 999
        sign = v < 0 ? "-" : ""
        mag = v < 0 ? -v : v
        printf "%s;%s%d.%d\n", name, sign, int(mag / 10), mag % 10
    }
}
