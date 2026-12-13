extends RefCounted
## Instalar el zip de un plugin en un proyecto, en dos pasos: plan() dice qué haría sin tocar nada
## y apply() lo hace. Sigue al instalador del editor: saca la carpeta raíz del zip (salvo que sea
## addons/) y, si el zip trae addons/, instala solo eso (suelen traer demos, README y hasta un
## project.godot). Las rutas son relativas al proyecto, con "/".
##
## Nunca pisa sin avisar: un archivo que ya existe y no es de este plugin, o que es de este plugin
## pero se cambió a mano (su hash no es el del lock) y la versión nueva también lo cambia, es un
## conflicto; con `force` se pisa igual. Si la versión nueva no lo cambia, el cambio local se deja.
## Si el archivo que existe es idéntico al del zip, se adopta sin escribirlo (un plugin instalado a
## mano en la misma versión no da conflicto).


const PROTECTED_ROOT_FILES := ["project.godot", "plugins.json", "plugins.lock", ".godot-version"]


## `entry`: lo que el lock tiene de este plugin ({} si es nuevo): `files` ruta -> sha256.
## `owners`: ruta -> nombre de los archivos de los demás plugins del lock.
## `{files: [{zip, path, sha256, write}], stale: [path], conflicts: [{path, reason, owner}],
## skipped: [path], folders: [path], prune_folders: [path], plugins: [path de plugin.cfg], error,
## added: [path], changed: [path], kept: [path]}`: added, los que no existían; changed, los que
## existen y se pisan; kept, los cambiados a mano que quedan; stale, los que se borran.
## reason: "exists" (no es de nadie), "modified" (de este plugin, cambiado a mano), "owned" (de otro).
static func plan(zip_path: String, project: String, entry: Dictionary = {}, owners: Dictionary = {}) -> Dictionary:
	var result := {"files": [], "stale": [], "conflicts": [], "skipped": [], "folders": [], "prune_folders": [], "plugins": [],
		"added": [], "changed": [], "kept": [], "error": ""}
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		result.error = "bad_zip"
		return result
	var raw_names := reader.get_files()
	var norm_names := PackedStringArray()
	for name: String in raw_names:
		norm_names.append(name.replace("\\", "/"))
	var root := _toplevel(norm_names)
	if root == "addons/":
		root = ""
	var entries := []
	var has_addons := false
	for i: int in raw_names.size():
		var norm := norm_names[i]
		if norm.ends_with("/"):
			continue
		var relative := norm.trim_prefix(root)
		# Con «\\», una unidad («C:») o «..» una entrada saldría del proyecto.
		if not safe_path(relative):
			continue
		has_addons = has_addons or relative.begins_with("addons/")
		entries.append([raw_names[i], relative])
	if entries.is_empty():
		reader.close()
		result.error = "empty_zip"
		return result
	var owned: Dictionary = entry.get("files", {})
	var new_paths := {}
	for pair: Array in entries:
		var relative: String = pair[1]
		if (has_addons and not relative.begins_with("addons/")) or relative in PROTECTED_ROOT_FILES:
			result.skipped.append(relative)
			continue
		var data := reader.read_file(pair[0])
		var hash := sha256_bytes(data)
		var target := project.path_join(relative)
		var write := true
		if FileAccess.file_exists(target):
			var current := FileAccess.get_sha256(target)
			if current == hash:
				write = false
			elif owners.has(relative):
				result.conflicts.append({"path": relative, "reason": "owned", "owner": owners[relative]})
			elif not owned.has(relative):
				# El .uid/.import que el editor generó para un archivo de este plugin se reemplaza.
				if not (relative.get_extension() in ["uid", "import"] and owned.has(relative.get_basename())):
					result.conflicts.append({"path": relative, "reason": "exists", "owner": ""})
			elif owned[relative] != current:
				if owned[relative] == hash:
					# Cambio local (config) en un archivo que la versión nueva no cambió: queda.
					write = false
					result.kept.append(relative)
				else:
					result.conflicts.append({"path": relative, "reason": "modified", "owner": ""})
			if write:
				result.changed.append(relative)
		else:
			result.added.append(relative)
		new_paths[relative] = true
		result.files.append({"zip": pair[0], "path": relative, "sha256": hash, "write": write})
		if relative.begins_with("addons/") and relative.get_file() == "plugin.cfg":
			result.plugins.append(relative)
		# Las carpetas del plugin: addons/<x>; si el zip no trae addons/ (arte, sonido…), va con
		# las mismas rutas del zip, como lo instala Godot (así no se rompen sus res://), y las
		# carpetas son las de primer nivel.
		var folder := addon_folder(relative) if has_addons else top_folder(relative)
		if not folder.is_empty() and not folder in result.folders:
			result.folders.append(folder)
	reader.close()
	for relative: String in owned:
		if new_paths.has(relative) or owners.has(relative) or not FileAccess.file_exists(project.path_join(relative)):
			continue
		result.stale.append(relative)
		if FileAccess.get_sha256(project.path_join(relative)) != owned[relative]:
			result.conflicts.append({"path": relative, "reason": "modified", "owner": ""})
	result.prune_folders = result.folders.duplicate()
	for old_folder: Variant in entry.get("folders", []):
		var f := str(old_folder)
		if not f.is_empty() and not f in result.prune_folders:
			result.prune_folders.append(f)
	return result


## Escribe lo que el plan dice y borra lo que la versión nueva ya no trae (con lo que el editor
## generó al lado: .import y .uid). `{written, removed, error}`; error "write_failed" con `path`.
static func apply(zip_path: String, project: String, the_plan: Dictionary) -> Dictionary:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return {"written": 0, "removed": 0, "error": "bad_zip"}
	var staged: Array[Array] = []
	for file: Dictionary in the_plan.files:
		if not file.write:
			continue
		var target := project.path_join(file.path)
		var tmp := target + ".tmp"
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var out := FileAccess.open(tmp, FileAccess.WRITE)
		if out == null:
			reader.close()
			_cleanup_staged(staged)
			return {"written": 0, "removed": 0, "error": "write_failed", "path": file.path}
		out.store_buffer(reader.read_file(file.zip))
		var werr := out.get_error()
		out.close()
		if werr != OK:
			DirAccess.remove_absolute(tmp)
			reader.close()
			_cleanup_staged(staged)
			return {"written": 0, "removed": 0, "error": "write_failed", "path": file.path}
		staged.append([tmp, target, file.path])
	reader.close()
	var written := 0
	for pair: Array in staged:
		if DirAccess.rename_absolute(pair[0], pair[1]) != OK:
			_cleanup_staged(staged)
			return {"written": written, "removed": 0, "error": "write_failed", "path": pair[2]}
		written += 1
	var removed := delete_files(project, the_plan.stale)
	prune_dirs(project, the_plan.get("prune_folders", the_plan.folders))
	return {"written": written, "removed": removed, "error": ""}


static func _cleanup_staged(staged: Array[Array]) -> void:
	for pair: Array in staged:
		if FileAccess.file_exists(pair[0]):
			DirAccess.remove_absolute(pair[0])


## Borra estos archivos del proyecto y lo que el editor generó para ellos. Cuántos borró.
static func delete_files(project: String, paths: Array) -> int:
	var removed := 0
	for relative: String in paths:
		var target := project.path_join(relative)
		if FileAccess.file_exists(target) and DirAccess.remove_absolute(target) == OK:
			removed += 1
		for extra: String in [".import", ".uid"]:
			if not paths.has(relative + extra) and FileAccess.file_exists(target + extra):
				DirAccess.remove_absolute(target + extra)
	return removed


## Borra las carpetas vacías dentro de cada una de `folders` (y la carpeta misma si quedó vacía).
static func prune_dirs(project: String, folders: Array) -> void:
	for folder: String in folders:
		_prune(project.path_join(folder))


static func _prune(dir: String) -> bool:
	var access := DirAccess.open(dir)
	if access == null:
		return false
	access.include_hidden = true
	var empty := access.get_files().is_empty()
	for sub: String in access.get_directories():
		if not _prune(dir.path_join(sub)):
			empty = false
	if empty:
		DirAccess.remove_absolute(dir)
	return empty


## Copia a `dir` lo que apply() va a pisar o a borrar (con los .import y .uid de lo que borra),
## para poder deshacer la actualización. Las rutas copiadas, o null si alguna copia falló.
static func backup(project: String, the_plan: Dictionary, dir: String) -> Variant:
	var paths: Array = the_plan.changed.duplicate()
	for relative: String in the_plan.stale:
		for extra: String in ["", ".import", ".uid"]:
			if FileAccess.file_exists(project.path_join(relative + extra)):
				paths.append(relative + extra)
	for relative: String in paths:
		if copy_file(project.path_join(relative), dir.path_join(relative)) != OK:
			return null
	return paths


## Copia por un temporal y rename: el destino nunca queda a medio escribir.
static func copy_file(from: String, to: String) -> Error:
	DirAccess.make_dir_recursive_absolute(to.get_base_dir())
	var err := DirAccess.copy_absolute(from, to + ".tmp")
	if err == OK:
		err = DirAccess.rename_absolute(to + ".tmp", to)
	if err != OK:
		DirAccess.remove_absolute(to + ".tmp")
	return err


## sha256 de cada archivo que el plan deja en el proyecto (lo que va al lock).
static func file_hashes(the_plan: Dictionary) -> Dictionary:
	var result := {}
	for file: Dictionary in the_plan.files:
		result[file.path] = file.sha256
	return result


## Archivos del lock que se cambiaron a mano o se borraron: `{modified: [path], missing: [path]}`.
static func check(project: String, entry: Dictionary) -> Dictionary:
	var result := {"modified": [], "missing": []}
	var files: Dictionary = entry.get("files", {})
	for relative: String in files:
		var target := project.path_join(relative)
		if not FileAccess.file_exists(target):
			result.missing.append(relative)
		elif FileAccess.get_sha256(target) != files[relative]:
			result.modified.append(relative)
	return result


## Los archivos de las carpetas de addons/ de `entry` que no son suyos ni los .uid/.import que el
## editor generó para los suyos. Las carpetas fuera de addons/ (arte, sonido) no se miran: ahí
## suele haber archivos del proyecto.
static func extra_files(project: String, entry: Dictionary) -> Array:
	var owned: Dictionary = entry.get("files", {})
	var result := []
	for folder: Variant in entry.get("folders", []):
		if str(folder).begins_with("addons/") and safe_path(str(folder)):
			_collect(project, str(folder), owned, result)
	return result


static func _collect(project: String, relative: String, owned: Dictionary, result: Array) -> void:
	var access := DirAccess.open(project.path_join(relative))
	if access == null:
		return
	access.include_hidden = true
	for file: String in access.get_files():
		var path := relative.path_join(file)
		if not owned.has(path) and not (path.get_extension() in ["uid", "import"] and owned.has(path.get_basename())):
			result.append(path)
	for sub: String in access.get_directories():
		_collect(project, relative.path_join(sub), owned, result)


## "addons/x" de "addons/x/y.gd"; "" si no está dentro de una carpeta de addons/.
static func addon_folder(relative: String) -> String:
	var parts := relative.split("/")
	if parts.size() < 3 or parts[0] != "addons":
		return ""
	return "addons/" + parts[1]


## La carpeta de primer nivel de `relative` ("" si está en la raíz).
static func top_folder(relative: String) -> String:
	var slash := relative.find("/")
	return relative.left(slash) if slash > 0 else ""


static func safe_path(relative: String) -> bool:
	var parts := relative.split("/")
	return not (relative.is_empty() or relative.begins_with("/") or relative.contains("\\")
		or relative.contains(":") or ".." in parts or "." in parts or relative.is_absolute_path())


static func sha256_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not data.is_empty():
		ctx.update(data)
	return ctx.finish().hex_encode()


## Carpeta raíz común del zip ("carpeta/") o "" si no hay una.
static func _toplevel(names: PackedStringArray) -> String:
	if names.is_empty():
		return ""
	var slash := names[0].find("/")
	if slash < 0:
		return ""
	var root := names[0].left(slash + 1)
	for name: String in names:
		if not name.begins_with(root):
			return ""
	return root
