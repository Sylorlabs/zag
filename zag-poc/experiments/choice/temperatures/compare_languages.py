"""Independent end-to-end benchmarking: clock + oracle, no runtime dependency."""
import subprocess,time,statistics,sys,os,tempfile,pathlib
cmds={'Zag':['./zag-temperatures'],'C++':['./cpp-temperatures'],'Python':[sys.executable,'reference.py'],'Node.js':['node','reference.js']}
if pathlib.Path('zag-before').exists():
    cmds['Zag base']=['./zag-before']
def run(p, path):return subprocess.run(cmds[p]+[str(path)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=60)
# All references must agree on valid output, including UTF-8 byte ordering,
# malformed inputs, limits, and integer ties before any timing is accepted.
with tempfile.TemporaryDirectory() as tmp:
    path=pathlib.Path(tmp)/'case'
    cases=[
       (b'',b''),
       (b'A;-1.3\nA;-1.2\nB;0.0\nB;0.1\nC;-0.2\nC;0.0',b'A;-1.3;-1.2;-1.2\nB;0.0;0.1;0.1\nC;-0.2;-0.1;0.0\n'),
       (b'Positive;999.9\n'*250001+b'Negative;-999.9\n'*250001,b'Negative;-999.9;-999.9;-999.9\nPositive;999.9;999.9;999.9\n'),
       (b''.join(('%0100d;-999.9\n'%i).encode() for i in range(4095,-1,-1)), b''.join(('%0100d;-999.9;-999.9;-999.9\n'%i).encode() for i in range(4096))),
    ]
    # Every possible alignment, partial final words, UTF-8, long common
    # prefixes and names differing in exactly one position of a full word.
    names = {b'a'*n for n in range(1,101)}
    for i in range(16):
        names.add(b'a'*i+b'b'+b'a'*(15-i))
        names.add(b'a'*i+'東京'.encode()+b'b'*9)
    data=b'\n'.join(k+b';1.0' for k in sorted(names, reverse=True))
    cases.append((data,b''.join(k+b';1.0;1.0;1.0\n' for k in sorted(names))))
    for data,expected in cases:
        path.write_bytes(data)
        for p in cmds:
            r=run(p,path); assert r.returncode==0 and r.stdout==expected,(p,'valid edge',r.returncode)
    invalid=[b'A;1',b'A;1.23',b'A;--1.0',b';1.0',b'A;1000.0',b'A;1.0x',b'A;1.0;2',b'A;+.1',b'A;1.0\r\n',b'\x7f;1.0',b'A'*101+b';1.0',b''.join(('%04d;1.0\n'%i).encode() for i in range(4097)),b'A;0.0\n'*1000001]
    for i in range(8):
        for byte in (1,31,127):
            invalid.append(b'A'*i+bytes([byte])+b'Z'*12+b';1.0')
    for data in invalid:
        path.write_bytes(data)
        for p in cmds:
            r=run(p,path);assert r.returncode==2 and not r.stdout,(p,'malformed input',data[:30],r.returncode)
    print('PASS all implementations: valid edge and invalid-input suites',flush=True)
for inputfile,oracle in [('input','expected'),('input-million','expected-million')]:
    expected=open(oracle,'rb').read()
    samples={p:[] for p in cmds}
    for i in range(12):
        order=list(samples);k=i%len(order);order=order[k:]+order[:k]
        for p in order:
            start=time.perf_counter_ns();r=run(p,inputfile);duration=(time.perf_counter_ns()-start)/1e6
            assert r.returncode==0 and r.stdout==expected,(p,inputfile)
            if i>1:samples[p].append(duration)
    print(inputfile,'all output byte-identical',flush=True)
    for p,s in samples.items():print(p,'median',round(statistics.median(s),3),'ms min',round(min(s),3),'max',round(max(s),3),'n',len(s),flush=True)
