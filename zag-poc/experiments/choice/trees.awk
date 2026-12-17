# Exact dynamic programming for the source grammar. Reserve wire 1 so
# records have the same numbering as the full Boolean circuit experiment.
function remember(v,n,code) {
    if (v in cost) return
    cost[v]=n
    tree[v]=code
    order[++total]=v
    print v " " n code
}
function appendTree(v,offset,    n,i,parts,op,a,b,s) {
    if (!cost[v]) return ""
    n=split(tree[v],parts," ")
    for (i=1;i<=n;i++) {
        op=int(parts[i]/100); a=int(parts[i]/10)%10; b=parts[i]%10
        if (a>=5) a+=offset
        if (b>=5) b+=offset
        s=s " " (100*op+10*a+b)
    }
    return s
}
BEGIN {
    wire[0]=0; wire[170]=2; wire[204]=3; wire[240]=4
    remember(0,0,""); remember(170,0,""); remember(204,0,""); remember(240,0,"")
    for (depth=1;depth<=4;depth++) {
        bound=total
        for(i=1;i<=bound;i++) for(j=i+1;j<=bound;j++) {
            x=order[i]; y=order[j]
            if(cost[x]+cost[y]+1!=depth) continue
            both=0
            for (k=1;k<=128;k*=2)
                if (int(x/k)%2 && int(y/k)%2) both+=k
            l=cost[x]?4+cost[x]:wire[x]
            r=cost[y]?4+cost[x]+cost[y]:wire[y]
            base=appendTree(x,0) appendTree(y,cost[x])
            pair=l<r?10*l+r:10*r+l
            remember(both,depth,base " " pair)
            remember(x+y-both,depth,base " " (100+pair))
            remember(x+y-2*both,depth,base " " (200+pair))
        }
    }
    if (total!=128) exit 1
}
