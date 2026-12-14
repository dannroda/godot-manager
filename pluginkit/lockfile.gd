extends RefCounted
## Los dos archivos de la raíz del proyecto (JSON, para que los lea cualquier herramienta):
##
## plugins.json, lo que se pide (se edita a mano o con las herramientas):
##   {"plugins": {"<nombre>": {"source": "store:pub/slug", "version": "1.2.0", "prerelease": true}}}
##   `version` fija esa versión (el plugin queda congelado); sin `version` se sigue la más nueva que
##   anda con el Godot del proyecto. `prerelease` deja pasar pre-releases.
##
## plugins.lock, lo que quedó instalado (lo escriben las herramientas):
##   {"schema": 1, "plugins": {"<nombre>": {"source", "version", "release", "sha256", "url",
##    "godot_min", "godot_max", "folders": ["addons/x"], "files": {"addons/x/a.gd": "<sha256>"}}}}
##   `release` es el id de la release en su fuente; `sha256` es el del zip; `url` solo se guarda
##   si no vence (GitHub). Con los hashes de los archivos se sabe si alguien los cambió a mano.

## La copia de lo que pisó o borró la última actualización de cada plugin, para deshacerla:
## <BACKUP>/<nombre>/backup.json ({entry: la entrada anterior del lock, added: [path],
## files: [path]}) y <BACKUP>/<nombre>/files/<path>. En .godot/: el editor no la ve ni va a git.
const Sources := preload("sources.gd")
const BACKUP := ".godot/pluginkit/backup"
const MANIFEST := "plugins.json"
const LOCK := "plugins.lock"
const SCHEMA := 1


static func read_manifest(project: String) -> Dictionary:
	return read_plugins(project.path_join(MANIFEST))


## Los pedidos de un archivo con la forma de plugins.json (un preset, por ejemplo).
static func read_plugins(path: String) -> Dictionary:
	return _plugins(_read(path))


static func read_lock(project: String) -> Dictionary:
	return _plugins(_read(project.path_join(LOCK)))


## Si plugins.json no se pudo leer (existe pero no es JSON válido): "" si está bien.
static func manifest_error(project: String) -> String:
	return file_error(project.path_join(MANIFEST))


## Si plugins.lock no se pudo leer (existe pero no es JSON válido): "" si está bien.
static func lock_error(project: String) -> String:
	return file_error(project.path_join(LOCK), "bad_lock")


static func file_error(path: String, err_code: String = "bad_manifest") -> String:
	if not FileAccess.file_exists(path):
		return ""
	var data: Variant = _read(path)
	if not data is Dictionary:
		return err_code
	if data.has("plugins") and not data["plugins"] is Dictionary:
		return err_code
	return ""


## Guarda los pedidos manteniendo lo demás que tenga el archivo (claves que agregue otra
## herramienta).
static func write_manifest(project: String, plugins: Dictionary) -> int:
	return write_plugins(project.path_join(MANIFEST), plugins)


static func write_plugins(path: String, plugins: Dictionary) -> int:
	var data: Variant = _read(path)
	var doc: Dictionary = data if data is Dictionary else {}
	doc["plugins"] = plugins
	return _write(path, doc)


static func write_lock(project: String, plugins: Dictionary) -> int:
	var path := project.path_join(LOCK)
	if plugins.is_empty():
		return DirAccess.remove_absolute(path) if FileAccess.file_exists(path) else OK
	return _write(path, {"schema": SCHEMA, "plugins": plugins})


static func backup_dir(project: String, name: String) -> String:
	return project.path_join(BACKUP).path_join(name.validate_filename())


## Lo que guardó la última actualización de `name`, o {} si no hay (o no se puede leer).
static func read_backup(project: String, name: String) -> Dictionary:
	var data: Variant = _read(backup_dir(project, name).path_join("backup.json"))
	if not data is Dictionary or not data.get("entry") is Dictionary or not data.get("files") is Array or not data.get("added") is Array:
		return {}
	return data


static func write_backup(project: String, name: String, doc: Dictionary) -> int:
	DirAccess.make_dir_recursive_absolute(backup_dir(project, name))
	return _write(backup_dir(project, name).path_join("backup.json"), doc)


## Borra la copia de `name` (si hay).
static func remove_backup(project: String, name: String) -> void:
	var dir := backup_dir(project, name)
	if DirAccess.dir_exists_absolute(dir):
		_remove_tree(dir)


static func _remove_tree(dir: String) -> void:
	var access := DirAccess.open(dir)
	if access == null:
		return
	access.include_hidden = true
	for sub: String in access.get_directories():
		_remove_tree(dir.path_join(sub))
	for file: String in access.get_files():
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


## ruta -> nombre de todos los archivos del lock, salvo los de `except`.
static func owners(lock: Dictionary, except: String = "") -> Dictionary:
	var result := {}
	for name: String in lock:
		if name == except:
			continue
		for path: String in lock[name].get("files", {}):
			result[path] = name
	return result


## Los otros plugins del lock que comparten archivos con `name` (godot-agent y anvil-mcp traen
## los dos addons/forge_anvil_common) o salen del mismo repo de GitHub: se actualizan juntos.
static func partners(lock: Dictionary, name: String) -> Array:
	var mine: Dictionary = lock.get(name, {}).get("files", {})
	var repo := _repo(lock.get(name, {}))
	var result := []
	for other: String in lock:
		if other == name:
			continue
		if (not repo.is_empty() and _repo(lock[other]) == repo) or (lock[other].get("files", {}) as Dictionary).keys().any(func(path: String) -> bool: return mine.has(path)):
			result.append(other)
	return result


## "owner/repo" de una entrada de GitHub (sin #prefijo y con los repos movidos ya resueltos); "" si no es de GitHub.
static func _repo(entry: Dictionary) -> String:
	var source := Sources.parse(str(entry.get("source", "")))
	return str(source.id) if source.get("kind", "") == "github" else ""


static func _plugins(data: Variant) -> Dictionary:
	if not data is Dictionary or not data.get("plugins") is Dictionary:
		return {}
	var result := {}
	for name: Variant in data.plugins:
		if data.plugins[name] is Dictionary:
			result[str(name)] = data.plugins[name]
	return result


static func _read(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	return json.data


static func _write(path: String, doc: Dictionary) -> int:
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(doc, "  ", true) + "\n")
	var werr := file.get_error()
	file.close()
	if werr != OK:
		DirAccess.remove_absolute(tmp)
		return werr
	var rerr := DirAccess.rename_absolute(tmp, path)
	if rerr != OK:
		DirAccess.remove_absolute(tmp)
	return rerr
