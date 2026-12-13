class_name JsonStore
extends RefCounted
## Lectura y escritura atómica de JSON en disco (`user://` o rutas absolutas),
## más un lector seguro de `.cfg` viejos para migrar sin usar ConfigFile.


static func write_atomic(path: String, data: Dictionary, backup_corrupt := false) -> Error:
	var abs := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(abs.get_base_dir())
	if backup_corrupt and FileAccess.file_exists(abs):
		DirAccess.copy_absolute(abs, abs + ".bak")
	var tmp := abs + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "  ", true) + "\n")
	var werr := file.get_error()
	file.close()
	if werr != OK:
		DirAccess.remove_absolute(tmp)
		return werr
	var rerr := DirAccess.rename_absolute(tmp, abs)
	if rerr != OK:
		DirAccess.remove_absolute(tmp)
	return rerr


static func read_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": true, "missing": true, "data": {}, "text": ""}
	var text := FileAccess.get_file_as_string(path)
	var json := JSON.new()
	if json.parse(text) == OK and json.data is Dictionary:
		return {"ok": true, "missing": false, "data": json.data, "text": text}
	return {"ok": false, "missing": false, "data": {}, "text": text}


## Lector mínimo y seguro de archivos INI/ConfigFile simples (sin parsear Variant ni Object).
static func parse_legacy_ini(text: String) -> Dictionary:
	var sections := {}
	var section := ""
	var saw_section := false
	for raw_line: String in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("["):
			if not line.ends_with("]"):
				return {"ok": false, "data": {}}
			section = line.substr(1, line.length() - 2).strip_edges()
			if not sections.has(section):
				sections[section] = {}
			saw_section = true
			continue
		if not saw_section:
			return {"ok": false, "data": {}}
		var eq := line.find("=")
		if eq <= 0:
			return {"ok": false, "data": {}}
		var key := line.left(eq).strip_edges()
		var raw_val := line.substr(eq + 1).strip_edges()
		var parsed := _parse_ini_value(raw_val)
		if not parsed.ok:
			return {"ok": false, "data": {}}
		(sections[section] as Dictionary)[key] = parsed.value
	return {"ok": saw_section, "data": sections}


static func _parse_ini_value(raw: String) -> Dictionary:
	if raw == "true":
		return {"ok": true, "value": true}
	if raw == "false":
		return {"ok": true, "value": false}
	if raw.is_valid_int():
		return {"ok": true, "value": raw.to_int()}
	if raw.begins_with("\"") and raw.ends_with("\"") and raw.length() >= 2:
		return {"ok": true, "value": raw.substr(1, raw.length() - 2).c_unescape()}
	if raw.begins_with("PackedStringArray(") and raw.ends_with(")"):
		var inner := raw.substr(18, raw.length() - 19).strip_edges()
		var arr := PackedStringArray()
		if inner.is_empty():
			return {"ok": true, "value": arr}
		var json := JSON.new()
		if json.parse("[" + inner + "]") == OK and json.data is Array:
			for item: Variant in json.data:
				arr.append(str(item))
			return {"ok": true, "value": arr}
		return {"ok": false, "value": null}
	return {"ok": false, "value": null}
