#include <algorithm>
#include <cstdlib>
#include <iostream>
#include <fstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>
struct Bucket { long long sum=0; int count=0,lo=10000,hi=-10000; };
std::string decimal(int n) { int a=std::abs(n); return (n<0?"-":"")+std::to_string(a/10)+"."+char('0'+a%10); }
int main(int argc,char**argv) {
 if(argc!=2)return 1;
 std::ifstream in(argv[1],std::ios::binary|std::ios::ate); auto sz=in.tellg();
 if(!in || sz<0||sz>64000000)return 1;
 std::string data(sz,0); in.seekg(0); if(!in.read(data.data(),sz))return 1;
 std::unordered_map<std::string_view,Bucket> table; table.reserve(4096);
 size_t pos=0;int rows=0;
 while(pos<data.size()){
  size_t begin=pos;
  while(pos<data.size() && data[pos]!=';') {
    unsigned char c=data[pos++]; if(c<32||c==127||pos-begin>100)return 2;
  }
  if(begin==pos||pos==data.size())return 2;
  std::string_view key(data.data()+begin,pos-begin); ++pos;
  bool neg=pos<data.size() && data[pos]=='-';pos+=neg;
  int digits=0,v=0;
  while(pos<data.size()&&data[pos]>='0'&&data[pos]<='9'){
   if(++digits>3)return 2;
   v=10*v+(data[pos++]-'0');
  }
  if(!digits||pos+1>=data.size()||data[pos++]!='.'||data[pos]<'0'||data[pos]>'9')return 2;
  v=10*v+(data[pos++]-'0'); if(neg)v=-v;
  if(pos<data.size() && data[pos++]!='\n')return 2;
  auto& b=table[key]; if(++rows>1000000||table.size()>4096)return 2;
  b.lo=std::min(b.lo,v); b.hi=std::max(b.hi,v); b.sum+=v;++b.count;
 }
 std::vector<std::string_view> keys; for(auto&p:table)keys.push_back(p.first);std::sort(keys.begin(),keys.end());
 for(auto k:keys){auto& b=table.at(k);int q=b.sum/b.count,r=b.sum%b.count;
  q+=(r*2>=b.count)-(r*2 < -b.count);
  std::cout<<k<<';'<<decimal(b.lo)<<';'<<decimal(q)<<';'<<decimal(b.hi)<<'\n';
 }
}
