#include <hunspell.hxx>
#include <algorithm>
#include <codecvt>
#include <iostream>
#include <locale>
#include <set>
#include <string>
#include <vector>
int main(int argc,char** argv){
 if(argc!=3)return 2;
 Hunspell h(argv[1],argv[2]); if(h.get_dict_encoding()!="UTF-8")return 3;
 std::wstring_convert<std::codecvt_utf8<char32_t>,char32_t> cv;
 std::cout<<"READY\n"<<std::flush;
 std::string line;
 while(std::getline(std::cin,line)){
  if(line.size()<3||line[1]!='\t'||(line[0]!='C'&&line[0]!='S'))return 4;
  try{
   const auto w=line.substr(2);auto u=cv.from_bytes(w);if(u.size()<1||u.size()>40)return 5;
   const std::u32string letters=U"абвгдеёжзийклмнопрстуфхцчшщъыьэюя";
   if(u.find_first_not_of(letters)!=std::u32string::npos)return 6;
   if(h.spell(w)){std::cout<<"KNOWN\n"<<std::flush;continue;}
   if(line[0]=='C'){std::cout<<"MISS\n"<<std::flush;continue;}
   std::set<std::string> valid;
   auto add=[&](const std::u32string& x){if(valid.size()>=4||x==u||x.empty())return;auto s=cv.to_bytes(x);if(h.spell(s))valid.insert(s);};
   for(size_t i=0;i<u.size()&&valid.size()<4;++i){auto t=u;t.erase(i,1);add(t);if(i+1<u.size()){t=u;std::swap(t[i],t[i+1]);add(t);}for(auto c:letters){t=u;t[i]=c;add(t);}}
   for(size_t i=0;i<=u.size()&&valid.size()<4;++i)for(auto c:letters){auto t=u;t.insert(t.begin()+i,c);add(t);}
   std::cout<<"ALTS\t"<<valid.size();for(auto& x:valid)std::cout<<'\t'<<x;
   std::cout<<"\tRAW";int n=0;for(auto& x:h.suggest(w)){if(x.find_first_of("\r\n\t")!=std::string::npos)continue;if(n++>=3)break;std::cout<<'\t'<<x;}std::cout<<'\n'<<std::flush;
  }catch(const std::exception&){return 7;}
 }
 return 0;
}
