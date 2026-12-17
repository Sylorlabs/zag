import sys
import re
from pathlib import Path
def main():
    if len(sys.argv)!=2:return 1
    try:data=Path(sys.argv[1]).read_bytes()
    except OSError:return 1
    if len(data)>64_000_000:return 1
    rows=data.split(b'\n')
    if rows[-1]==b'':rows.pop()
    if len(rows)>1_000_000:return 2
    stats={}
    pattern=re.compile(rb"([^\x00-\x1f\x7f;]{1,100});(-?)([0-9]{1,3})\.([0-9])")
    for row in rows:
        match=pattern.fullmatch(row)
        if match is None:return 2
        name, neg, whole, frac=match.groups()
        v=int(whole)*10+frac[0]-48
        if neg:v=-v
        s=stats.get(name)
        if s is None:
            if len(stats)==4096:return 2
            stats[name]=[v,v,v,1]
        else:
            if v<s[0]:s[0]=v
            if v>s[1]:s[1]=v
            s[2]+=v;s[3]+=1
    def f(v):
        sign=b'-' if v<0 else b''
        v=abs(v);return sign+str(v//10).encode()+b'.'+str(v%10).encode()
    for name in sorted(stats):
        lo,hi,sum_,count=stats[name]
        # ties toward positive infinity
        mean=(2*sum_+count)//(2*count)
        sys.stdout.buffer.write(b';'.join((name,f(lo),f(mean),f(hi)))+b'\n')
    return 0
if __name__=='__main__':sys.exit(main())
