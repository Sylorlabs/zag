function tenth(v,   sign, mag) {
    sign = v < 0 ? "-" : ""
    mag = v < 0 ? -v : v
    return sprintf("%s%d.%d", sign, int(mag / 10), mag % 10)
}
BEGIN { FS = ";" }
{
    key = $1
    raw = $2
    sign = 1
    if (substr(raw, 1, 1) == "-") { sign = -1; raw = substr(raw, 2) }
    split(raw, parts, ".")
    value = sign * (parts[1] * 10 + parts[2])
    if (!(key in count) || value < low[key]) low[key] = value
    if (!(key in count) || value > high[key]) high[key] = value
    count[key]++
    sum[key] += value
}
END {
    for (key in count) {
        # floor(sum/count + 1/2), including negative ties.
        avg = sum[key] / count[key]
        rounded = int(avg + 0.5)
        if (avg + 0.5 < rounded) rounded--
        printf "%s;%s;%s;%s\n", key, tenth(low[key]), tenth(rounded), tenth(high[key])
    }
}
