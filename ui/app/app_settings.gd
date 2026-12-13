class_name AppSettings
extends RefCounted
## Ajustes de la UI en `user://settings.cfg` (JSON con escritura atómica).
## El GITHUB_TOKEN queda en texto plano: Godot no tiene acceso al llavero del
## sistema.

const PATH := "user://settings.cfg"
const DEFAULT_BINARY := "godot-manager"

enum BinaryMode { SEARCH_PATH, FIXED }

var binary_mode := BinaryMode.SEARCH_PATH
## Ruta del binario cuando binary_mode es FIXED.
var binary_path := ""
var github_token := ""
## Vacío = el default del CLI.
var godot_dir := ""
## Donde se buscan proyectos nuevos al abrir y con Reescanear; vacío = en ninguna.
var projects_dir := ""
## Idioma de la UI: "es", "en" o vacío (el del sistema). Se aplica al abrir.
var language := ""
## Al abrir, buscar una versión nueva de godot-manager (como mucho una vez
## por día).
var check_updates := true
## Cuándo se buscó por última vez (Unix); 0 = nunca.
var last_update_check := 0
## Desplazamientos de las barras laterales redimensionables (clave -> split_offset).
var split_offsets: Dictionary = {}
## true si el archivo del disco estaba corrupto al cargar (al guardar hace copia .bak).
var corrupted := false


## Lo que GmCli tiene que ejecutar: el nombre (se busca en PATH) o la ruta.
func binary() -> String:
	if binary_mode == BinaryMode.FIXED and not binary_path.strip_edges().is_empty():
		return binary_path.strip_edges()
	return DEFAULT_BINARY


## Entorno para el CLI (vacío = no tocar la variable).
func cli_env() -> Dictionary:
	return {"GITHUB_TOKEN": github_token.strip_edges(), "GODOT_DIR": godot_dir.strip_edges()}


## Pasa los ajustes a GmCli (o a otro nodo con `binary` y `env`).
func apply_to(cli: Node) -> void:
	cli.set("binary", binary())
	cli.set("env", cli_env())


func save(path := PATH) -> Error:
	var ui_doc: Dictionary = {"language": language}
	for key: String in split_offsets:
		ui_doc["split_" + key] = int(split_offsets[key])
	var doc := {
		"schema": 1,
		"cli": {
			"binary_mode": "fixed" if binary_mode == BinaryMode.FIXED else "path",
			"binary_path": binary_path,
			"github_token": github_token,
			"godot_dir": godot_dir,
		},
		"projects": {"dir": projects_dir},
		"ui": ui_doc,
		"updates": {"check": check_updates, "last_check": last_update_check},
	}
	var err := JsonStore.write_atomic(path, doc, corrupted)
	if err == OK:
		corrupted = false
	return err


## Carga los ajustes; si el archivo no existe o está roto, los de fábrica.
static func load_from(path := PATH) -> AppSettings:
	var s := AppSettings.new()
	var res := JsonStore.read_dict(path)
	if res.missing:
		return s
	var data: Dictionary = res.data
	if not res.ok:
		var legacy := JsonStore.parse_legacy_ini(res.text)
		if not legacy.ok:
			s.corrupted = true
			return s
		data = legacy.data
	var cli: Dictionary = data.get("cli", {}) if data.get("cli") is Dictionary else {}
	var projects: Dictionary = data.get("projects", {}) if data.get("projects") is Dictionary else {}
	var ui_sec: Dictionary = data.get("ui", {}) if data.get("ui") is Dictionary else {}
	var updates: Dictionary = data.get("updates", {}) if data.get("updates") is Dictionary else {}
	s.binary_mode = BinaryMode.FIXED if str(cli.get("binary_mode", "path")) == "fixed" else BinaryMode.SEARCH_PATH
	s.binary_path = str(cli.get("binary_path", ""))
	s.github_token = str(cli.get("github_token", ""))
	s.godot_dir = str(cli.get("godot_dir", ""))
	s.projects_dir = str(projects.get("dir", ""))
	s.language = str(ui_sec.get("language", ""))
	for key: Variant in ui_sec:
		var k := str(key)
		if k.begins_with("split_"):
			s.split_offsets[k.trim_prefix("split_")] = int(ui_sec[key])
	s.check_updates = bool(updates.get("check", true))
	s.last_update_check = int(updates.get("last_check", 0))
	return s
