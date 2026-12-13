class_name ProjectEntry
extends RefCounted
## Un proyecto de Godot de la lista: lo que dice su project.godot (leído con
## ConfigFile, como hace el Project Manager; no es lógica del CLI).

const PROJECT_FILE := "project.godot"

## Carpeta del proyecto (absoluta, sin barra final).
var path := ""
## `application/config/name`; si no tiene, el nombre de la carpeta.
var name := ""
## `application/config/features` (ej. ["4.8", "GL Compatibility"]).
var features := PackedStringArray()
## Ruta absoluta del ícono, o vacía si no tiene o no se puede resolver.
var icon_path := ""
## Fecha de modificación de project.godot (Unix), para ordenar.
var modified := 0
## La carpeta o su project.godot ya no existen.
var missing := false
## project.godot existe pero no se pudo leer.
var unreadable := false
var _config_version := 0


## Versión de Godot con que se creó o se guardó por última vez ("4.8"); para
## proyectos de Godot 3 (sin features) "3.x"; vacía si no se sabe.
func created_with() -> String:
	for f in features:
		if f.length() > 0 and f[0].is_valid_int() and f.contains("."):
			return f
	if _config_version == 4:
		return "3.x"
	return ""


## Lee el proyecto de la carpeta `dir`. Nunca falla: si falta o no se puede
## leer, queda marcado y con el nombre de la carpeta.
static func read(dir: String) -> ProjectEntry:
	var e := ProjectEntry.new()
	e.path = normalize(dir)
	e.name = e.path.get_file()
	var file := e.path.path_join(PROJECT_FILE)
	if not FileAccess.file_exists(file):
		e.missing = true
		return e
	e.modified = FileAccess.get_modified_time(file)
	var parsed := _read_project_godot(FileAccess.get_file_as_string(file))
	if not parsed.ok:
		e.unreadable = true
		return e
	e._config_version = int(parsed.config_version)
	var n := str(parsed.name).strip_edges()
	if not n.is_empty():
		e.name = n
	e.features = parsed.features
	e.icon_path = resolve_res(e.path, str(parsed.icon))
	return e


static func _read_project_godot(text: String) -> Dictionary:
	var out := {"ok": true, "config_version": 0, "name": "", "features": PackedStringArray(), "icon": ""}
	var section := ""
	for raw_line: String in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with(";"):
			continue
		if line.begins_with("["):
			if not line.ends_with("]"):
				out.ok = false
				return out
			section = line.substr(1, line.length() - 2).strip_edges()
			continue
		if not line.contains("="):
			continue
		var eq := line.find("=")
		var key := line.left(eq).strip_edges()
		var raw_val := line.substr(eq + 1).strip_edges()
		if section.is_empty() and key == "config_version":
			var v := JsonStore.parse_ini_value(raw_val)
			if not v.ok or not v.value is int:
				out.ok = false
				return out
			out.config_version = v.value
		elif section == "application" and key in ["config/name", "config/features", "config/icon"]:
			var v := JsonStore.parse_ini_value(raw_val)
			if not v.ok:
				out.ok = false
				return out
			if key == "config/name" and v.value is String:
				out.name = v.value
			elif key == "config/features" and v.value is PackedStringArray:
				out.features = v.value
			elif key == "config/icon" and v.value is String:
				out.icon = v.value
	return out


## `res://icon.svg` → `<proyecto>/icon.svg`. Los `uid://` no se resuelven
## (haría falta el caché del editor del proyecto): sin ícono.
static func resolve_res(project_dir: String, res_path: String) -> String:
	if not res_path.begins_with("res://"):
		return ""
	var rel := res_path.trim_prefix("res://")
	if rel.is_empty() or rel.contains(".."):
		return ""
	return project_dir.path_join(rel)


## Ruta comparable: absoluta, con `/`, sin barra final (salvo la raíz) y con
## la letra de unidad de Windows en mayúscula (`c:\x` y `C:/x` son la misma).
static func normalize(dir: String) -> String:
	var p := dir.strip_edges().replace("\\", "/").simplify_path()
	while p.length() > 1 and p.ends_with("/") and not p.ends_with(":/"):
		p = p.left(-1)
	if p.length() >= 2 and p[1] == ":" and p[0].to_lower() != p[0].to_upper():
		p = p[0].to_upper() + p.substr(1)
	return p
