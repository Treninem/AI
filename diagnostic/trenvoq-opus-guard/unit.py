import protect
s='Сверь DATA_99, затем DATA_99 и {batch_id} до 12:45.'
sp=protect.extract(s);assert [x['text']for x in sp]==['DATA_99','DATA_99','{batch_id}','12:45']
masked,base,markers=protect.prepare_mask(s,sp)
def check(raw,want):
 answer,status=protect.restore_mask(raw,base,markers,sp);assert bool(answer)==want,(answer,status)
check(masked,True)
check(masked.replace(markers[1],''),False)
check(masked+markers[0],False)
check(masked.replace(markers[0],'TEMP').replace(markers[1],markers[0]).replace('TEMP',markers[1]),False)
check(masked.replace(markers[0],markers[0].lower()),False)
check(masked+' '+base+'99ZX',False)
check(masked+' NEW_TOKEN',False)
check(masked.replace(markers[0],markers[0]+' '+markers[1]),False)
p,g=protect.segment_plan(s,sp)
answer,status=protect.assemble_segments(p,g,sp);assert answer==s and status=='protected_verified'
assert protect.assemble_segments(p,g[:-1],sp)[0] is None
assert protect.assemble_segments(p,g+['extra'],sp)[0] is None
plain='В саду тихо, листья шуршат.';assert not protect.extract(plain)
assert [x['text']for x in protect.extract('Open C:\\box\\unit.log and https://example.test/a?b=1.')]==['C:\\box\\unit.log','https://example.test/a?b=1']
assert [x['text']for x in protect.extract('Сохрани `x = 7` и <label>текст</label>.')]==['`x = 7`','<label>','</label>']
for bad in ['`unclosed','```python\nprint(7)','x'*2001,' '.join('ID_'+str(i)for i in range(17))]:
 try:protect.extract(bad)
 except ValueError:pass
 else:raise AssertionError(bad)
assert [x['text']for x in protect.extract('Ошибка X-73 и Z9-21.')]==['X-73','Z9-21']
print('guard structural unit cases PASS')
