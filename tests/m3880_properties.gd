extends SceneTree
const Solver=preload("res://scripts/local_exact_math.gd")
func _initialize()->void:
	var rows:Variant=JSON.parse_string(FileAccess.get_file_as_string("res://tests/m3880_properties.json"))
	var bad:=0
	for row in rows:
		var got:=Solver.reply(row[0])
		if got!=row[1]:
			bad+=1
			print("FAIL ",row[0]," EXPECTED ",row[1]," ACTUAL ",got)
	print("M3880_PROPERTIES ",rows.size()," failed=",bad)
	quit(0 if bad==0 else 1)
