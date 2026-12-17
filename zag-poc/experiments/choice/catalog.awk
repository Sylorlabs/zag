# Fixed-width decimal records: truth table, count and five three-digit gates.
BEGIN {
    print "// Generated from experiments/choice/recipes.txt by catalog.awk. See tests/run_logic.sh."
    print "fn logic_catalog() []u8 {"
    printf "    return \""
}
{
    printf "%03d%d", $1, $2
    for(i=3;i<8;i++) printf "%03d", $i+0
}
END {
    print "\";"
    print "}"
}
