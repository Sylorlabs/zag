const fs=require('fs');
function field(v){return (v<0?'-':'')+Math.floor(Math.abs(v)/10)+'.'+Math.abs(v)%10}
function main(){
 if(process.argv.length!==3)return 1;
 let data;try{data=fs.readFileSync(process.argv[2])}catch(e){return 1}
 if(data.length>64e6)return 1;
 const stats=new Map();let p=0,rows=0;
 while(p<data.length){
  let start=p;
  while(p<data.length&&data[p]!==59){
   if(data[p]<32||data[p]===127||p-start>=100)return 2;
   p++;
  }
  if(p===start||p===data.length)return 2;
  const name=data.toString('latin1',start,p++);
  let neg=false;if(data[p]===45){neg=true;p++}
  let v=0,n=0;
  while(data[p]>=48&&data[p]<=57){if(n++>=3)return 2;v=v*10+data[p++]-48}
  if(n===0||data[p++]!==46||data[p]<48||data[p]>57||p>=data.length)return 2;
  v=v*10+data[p++]-48;if(neg)v=-v;
  if(p<data.length&&data[p++]!==10)return 2;
  if(++rows>1e6)return 2;
  let s=stats.get(name);
  if(!s){if(stats.size>=4096)return 2;stats.set(name,[v,v,v,1]);}
  else{if(v<s[0])s[0]=v;if(v>s[1])s[1]=v;s[2]+=v;s[3]++}
 }
 const out=[];
 for(const name of [...stats.keys()].sort()){
  const [lo,hi,sum,count]=stats.get(name);
  const mean=Math.floor((2*sum+count)/(2*count));
  out.push(name+';'+field(lo)+';'+field(mean)+';'+field(hi)+'\n');
 }
 process.stdout.write(Buffer.from(out.join(''),'latin1'));
 return 0;
}
process.exitCode=main();
