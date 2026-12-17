# Emit Zag code for a bitwise operation on eight independent lanes.
# Each input is a byte represented by an i32. A set bit in care requires
# the corresponding truth-table row to match. Unset rows are unspecified.
function matches(a,b,m,   k) {
    for(k=1;k<=128;k*=2)
        if (int(m/k)%2 && int(a/k)%2!=int(b/k)%2) return 0
    return 1
}
BEGIN {
    if (!all && (want !~ /^(0|[1-9][0-9]*)$/ || want>255 ||
                 care !~ /^(0|[1-9][0-9]*)$/ || care>255)) {
        print "expected decimal truth table and care mask in 0..255" > "/dev/stderr"
        exit 2
    }
    wire[0]="0"; wire[1]="255"; wire[2]="x"; wire[3]="y"; wire[4]="z"
    leaf[0]=0; leaf[255]=1; leaf[170]=2; leaf[204]=3; leaf[240]=4
    symbol[0]="&"; symbol[1]="|"; symbol[2]="^"
}
all || matches($1,want,care) {
    name=all ? "rule" $1 : "selected"
    print "// truth table " $1 ", " $2 " gates"
    print "fn " name "(x: i32, y: i32, z: i32) i32 {"
    for (j=0;j<$2;j++) {
        code=$(3+j)+0
        wire[5+j]="t" j
        print "    let t" j ": i32 = " wire[int(code/10)%10] " " symbol[int(code/100)] " " wire[code%10] ";"
    }
    print "    return " ($2 ? wire[4+$2] : wire[leaf[$1]]) ";"
    print "}"
    if (!all) exit
}
END {
    if(all) {
        print "fn main() i32 {"
        for(i=0;i<256;i++) print "    if (rule" i "(170,204,240) != " i ") { return 1; }"
        print "    return 0;\n}"
    }
}
