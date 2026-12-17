# Independent lower bound. Build unordered sets of available truth tables
# breadth-first, ignoring instruction order. For depth 4 we need outputs only.
function fail(msg) { print msg > "/dev/stderr"; exit 1 }
function extend(state,    n,w,i,j,k,v,op,a,b,key,p) {
    n = split(state,w," ")
    for (i=1; i<n; i++) for (j=i+1; j<=n; j++) {
        a=w[i]+0; b=w[j]+0
        for (op=0; op<3; op++) {
            v=gate[op,a,b]
            if (!(v in cost)) cost[v]=depth
            if (depth==4) continue
            key=""; p=0
            for(k=1;k<=n;k++) {
                if (w[k]+0==v) break
                if (!p && w[k]+0>v) {key=key v " "; p=1}
                key=key w[k] " "
            }
            if(k>n) { if (!p) key=key v " "; nextSet[key]=1 }
        }
    }
}
BEGIN {
    for(a=0;a<256;a++) for(b=a+1;b<256;b++) {
        both=0
        for (k=1;k<=128;k*=2)
            if(int(a/k)%2 && int(b/k)%2) both+=k
        gate[0,a,b]=both
        gate[1,a,b]=a+b-both
        gate[2,a,b]=a+b-2*both
    }
    seed=source?"0 170 204 240":"0 170 204 240 255"
    leaves=split(seed,init," ")
    for(i=1;i<=leaves;i++) cost[init[i]+0]=0
    states[seed]=1
    for(depth=1;depth<=4;depth++) {
        for(state in states) extend(state)
        for(state in states) delete states[state]
        for(state in nextSet) {states[state]=1; delete nextSet[state]}
    }
}
{
    for(i=1;i<=NF;i++) if ($i !~ /^(0|[1-9][0-9]*)$/) fail("invalid integer")
    target=$1+0; size=$2+0
    if (NF!=2+size || target>255 || size>5 || seen[target]++) fail("invalid row " NR)
    if (source && (target%2 || size>4)) fail("outside source grammar")
    minimum=(target in cost)?cost[target]:5
    if (size!=minimum || size<prev) fail("invalid minimum for " target)
    prev=size
    value[0]=0; value[1]=255; value[2]=170; value[3]=204; value[4]=240
    for (j=0;j<size;j++) {
        code=$(3+j)+0; op=int(code/100); l=int(code/10)%10; r=code%10
        if (op>2 || l>=r || r>=5+j) fail("invalid wire")
        if (source && (l==1 || r==1)) fail("illegal all-ones input")
        if (source && l>=5 && used[NR,l]++) fail("duplicated expression")
        if (source && r>=5 && used[NR,r]++) fail("duplicated expression")
        x=value[l]; y=value[r]
        if(x==y) fail("redundant wire")
        value[5+j]=(x<y)?gate[op,x,y]:gate[op,y,x]
    }
    if (!size && (!(target in cost) || cost[target]!=0)) fail("invalid leaf")
    if(size && value[4+size]!=target) fail("incorrect witness for " target)
    hist[size]++
}
END {
    if(NR!=(source?128:256)) fail("incomplete catalog")
    for(i=0;i<=5;i++) printf "%d gates: %d functions\n",i,hist[i]
}
