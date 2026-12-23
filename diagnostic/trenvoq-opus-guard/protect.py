"""Experimental, pure deterministic protected-span translation guard.
No execution, semantic rewrite, tool access, or sequential retry.
"""
import hashlib,re
MAX_SOURCE_CHARS=2000
MAX_SPANS=16
# Priority: closed quoted code/paths, URL, placeholders/tags, paths/files,
# identifiers, numeric literals. Protect whole span; inner matches are skipped.
PATTERNS=[
 ('code',r'```[^\n]*\n[^\n]*(?:\n[^\n]*)*?\n?```|`[^`\r\n]+`'),
 ('quoted_path',r'(?:"(?:[A-Za-z]:[\\/]|\.{1,2}[\\/]|/)[^"\r\n]+"|\'(?:[A-Za-z]:[\\/]|\.{1,2}[\\/]|/)[^\'\r\n]+\')'),
 ('url',r'https?://[^\s<>"\'\x60]+(?<![.,;:!?\)\]])'),
 ('placeholder',r'\{\{[A-Za-z_][A-Za-z0-9_.-]*\}\}|\$\{[A-Za-z_][A-Za-z0-9_.-]*\}|\{[A-Za-z_][A-Za-z0-9_.-]*\}|%(?:[1-9][0-9]*\$)?[+#0 -]*[0-9]*(?:\.[0-9]+)?[diouxXfFeEgGcs]|%%|%[0-9]+'),
 ('tag',r'</?[A-Za-z][A-Za-z0-9:_-]*(?:\s+[^<>\r\n]*?)?/?>'),
 ('path',r'(?<![\w/])(?:[A-Za-z]:[\\/]|\.{1,2}[\\/]|/)[A-Za-z0-9_.~@%+\-]+(?:[\\/][A-Za-z0-9_.~@%+\-]+)*'),
 ('file',r'(?<![A-Za-z0-9_])(?:[A-Za-z0-9_][A-Za-z0-9_.-]*\.(?:json|jsonl|csv|tsv|txt|xml|yaml|yml|ini|cfg|log|py|js|ts|sql|md|html|css|pdf|docx|xlsx|zip|bin|exe|dll|so|gguf|wav|png|jpg|jpeg|toml))(?![A-Za-z0-9_])'),
 ('identifier',r'(?<![A-Za-z0-9_])(?:[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]+|[a-z]+(?:[A-Z][A-Za-z0-9]*)+|[A-Z][a-z]+(?:[A-Z][A-Za-z0-9]*)+|[A-Z][A-Z0-9]*(?:-[A-Z0-9]+)+|[A-Z]{2,}[A-Z0-9]*|[A-Za-z]+[0-9][A-Za-z0-9]*)(?![A-Za-z0-9_])'),
 ('number',r'(?<![A-Za-z0-9_])(?:[+-]?\d{1,3}(?:[ \u00a0]\d{3})+(?:[.,]\d+)?|[+-]?\d+(?::\d{2}){1,2}|[+-]?\d+(?:[.,]\d+)?(?:%|‰)?)(?![A-Za-z0-9_])'),
]
RX=[(kind,re.compile(rx))for kind,rx in PATTERNS]
def extract(text):
 if not isinstance(text,str) or not text or len(text)>MAX_SOURCE_CHARS:raise ValueError('unsupported_source_size')
 # Odd backtick count or incomplete fenced code is ambiguous; fail closed.
 if text.count('```')%2 or re.sub(r'```[^\n]*\n[^\n]*(?:\n[^\n]*)*?\n?```','',text).count('`')%2:raise ValueError('unbalanced_code_delimiter')
 candidates=[]
 for rank,(kind,rx) in enumerate(RX):
  for m in rx.finditer(text):
   # Do not consume a sentence ending period as part of path/URL.
   end=m.end()
   if kind in ('path','url'):
    while end>m.start() and text[end-1] in '.,;:!?)]':end-=1
   if end>m.start():candidates.append((m.start(),end,rank,kind))
 candidates.sort(key=lambda t:(t[0],-(t[1]-t[0]),t[2]))
 out=[];end=-1
 for a,b,_,kind in candidates:
  if a<end:continue
  out.append({'start':a,'end':b,'kind':kind,'text':text[a:b]});end=b
 if len(out)>MAX_SPANS:raise ValueError('too_many_protected_spans')
 return out
def prepare_mask(source,spans):
 # Choose deterministic collision-free namespace; hash is only a namespace, not secret.
 salt=0
 while True:
  base='ZXQ'+hashlib.sha256((str(salt)+'\0'+source).encode()).hexdigest()[:10].upper()+'QXZ'
  if base.casefold() not in source.casefold():break
  salt+=1
  if salt>100:raise ValueError('placeholder_collision')
 pieces=[];marker=[];pos=0
 for i,s in enumerate(spans):
  tok=base+f'{i:02d}'+'ZX'
  pieces.extend((source[pos:s['start']],tok));marker.append(tok);pos=s['end']
 pieces.append(source[pos:])
 return ''.join(pieces),base,marker
def parity(source_spans,answer):
 # Re-extract protected syntax and compare full ordered sequence byte-for-byte.
 try:observed=extract(answer)
 except ValueError:return False
 return [s['text'].encode('utf-8')for s in source_spans]==[s['text'].encode('utf-8')for s in observed]
def restore_mask(answer,base,markers,spans):
 if not isinstance(answer,str) or not answer or len(answer)>MAX_SOURCE_CHARS*4:return None,'empty_or_oversize_translation'
 # Must preserve every marker exactly once and in source order. No fuzzy restore.
 positions=[answer.find(m)for m in markers]
 if any(p<0 or answer.count(m)!=1 for p,m in zip(positions,markers)):return None,'marker_missing_or_duplicate'
 if positions!=sorted(positions):return None,'marker_order_changed'
 if answer.casefold().count(base.casefold())!=len(markers):return None,'unknown_or_modified_marker'
 result=answer
 for m,s in zip(markers,spans):result=result.replace(m,s['text'])
 if base.casefold() in result.casefold() or not parity(spans,result):return None,'protected_byte_parity_failed'
 return result,'protected_verified'
def segment_plan(source,spans):
 # Preserve exact literal span bytes and all leading/trailing whitespace.
 # Natural fragments can be translated together in ONE batch; never fallback
 # through sequential calls. Original span order fixed, so grammar may suffer.
 result=[];gaps=[];pos=0
 def add_gap(g):
  if not any(ch.isalpha() for ch in g):
   result.append(('literal',g));return
  left=len(g)-len(g.lstrip());right=len(g)-len(g.rstrip())
  core=g[left:len(g)-right if right else len(g)]
  if not core:result.append(('literal',g));return
  result.append(('literal',g[:left]));result.append(('gap',len(gaps)));gaps.append(core)
  if right:result.append(('literal',g[-right:]))
 for s in spans:
  add_gap(source[pos:s['start']]);result.append(('literal',s['text']));pos=s['end']
 add_gap(source[pos:]);return result,gaps
def assemble_segments(plan,translations,spans):
 if len(translations)!=sum(kind=='gap' for kind,_ in plan):return None,'segment_count_mismatch'
 if any(not isinstance(x,str) or not x.strip() for x in translations):return None,'empty_segment'
 try:answer=''.join(v if kind=='literal' else translations[v] for kind,v in plan)
 except (IndexError,TypeError):return None,'segment_count_mismatch'
 if not answer or not parity(spans,answer):return None,'protected_byte_parity_failed'
 return answer,'protected_verified'
