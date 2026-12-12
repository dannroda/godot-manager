extends RefCounted
## Copias para no dejar un plugin a medias y para deshacer una actualización (ver Lockfile.BACKUP).
## Antes de pisar o borrar archivos, kit.gd guarda lo que cambia en una copia de trabajo
## (<nombre>~apply): si apply() falla a mitad de camino, restore() deja todo como estaba. Si se
## instaló otra versión encima, la copia de trabajo pasa a ser la de <nombre>, la que usa rollback().
## Todo estático y sin red; los errores tienen la forma de kit.gd: `{error, details}`.

const Installer := preload("installer.gd")
const Lockfile := preload("lockfile.gd")

## Sufijo de la copia de trabajo de una instalación en curso.
const WORKING := "~apply"


## Guarda en la copia de `slot` lo que `the_plan` va a pisar o borrar, con `previous` (la entrada
## del lock de antes).
static func save(project: String, slot: String, the_plan: Dictionary, previous: Dictionary) -> Error:
	Lockfile.remove_backup(project, slot)
	var saved: Variant = Installer.backup(project, the_plan, _files_dir(project, slot))
	if saved != null and Lockfile.write_backup(project, slot, {"entry": previous, "added": the_plan.added, "files": saved}) == OK:
		return OK
	Lockfile.remove_backup(project, slot)
	return FAILED


## Después de una instalación que anduvo: con `keep`, la copia de trabajo pasa a ser la de `name`
## (reemplaza la anterior); sin `keep`, se borra.
static func finish(project: String, name: String, keep: bool) -> void:
	var working := Lockfile.backup_dir(project, name + WORKING)
	if keep:
		Lockfile.remove_backup(project, name)
		if DirAccess.rename_absolute(working, Lockfile.backup_dir(project, name)) == OK:
			return
	Lockfile.remove_backup(project, name + WORKING)


## Deja los archivos como estaban según la copia de `slot`: borra lo que se agregó y devuelve lo
## que se pisó o se borró. La ruta que no se pudo devolver, o "".
static func restore(project: String, slot: String) -> String:
	var data := Lockfile.read_backup(project, slot)
	Installer.delete_files(project, _safe(data.get("added", [])))
	for relative: String in _safe(data.get("files", [])):
		if Installer.copy_file(_files_dir(project, slot).path_join(relative), project.path_join(relative)) != OK:
			return relative
	return ""


## Deshace la última actualización de `name` y de los que se actualizan con él (partners): borra
## lo que agregó, devuelve lo que pisó o borró y deja el lock como estaba (y la versión fijada en
## plugins.json, si tenía). Con `dry_run` solo dice qué haría.
## `{rolled_back: [{name, version, from, plugins, modified}]}`: plugins, los plugin.cfg de la
## versión que vuelve (quien llama los activa); modified, los archivos que se cambiaron a mano
## después de actualizar y que se borran o se reemplazan.
static func rollback(project: String, name: String, dry_run: bool) -> Dictionary:
	var lock := Lockfile.read_lock(project)
	if not lock.has(name):
		return {"error": "not_installed", "details": {"name": name}}
	var saved := {}
	for n: String in [name] + Lockfile.partners(lock, name):
		saved[n] = Lockfile.read_backup(project, n)
		if saved[n].is_empty():
			return {"error": "no_backup", "details": {"name": n}}
	var manifest := Lockfile.read_manifest(project)
	var done := []
	for n: String in saved:
		var current: Dictionary = lock[n]
		var previous: Dictionary = saved[n].entry
		var touched: Array = _safe(saved[n].added) + _safe(saved[n].files)
		var files: Array = previous.get("files", {}).keys()
		done.append({"name": n, "version": str(previous.get("version", "")), "from": str(current.get("version", "")),
			"plugins": files.filter(func(path: String) -> bool: return path.get_file() == "plugin.cfg"),
			"modified": Installer.check(project, current).modified.filter(func(path: String) -> bool: return path in touched)})
		if dry_run:
			continue
		var failed := restore(project, n)
		if not failed.is_empty():
			return {"error": "write_failed", "details": {"name": n, "path": failed}}
		Installer.prune_dirs(project, current.get("folders", []))
		lock[n] = previous
		if manifest.get(n, {}).has("version"):
			manifest[n].version = previous.get("version", "")
	if dry_run:
		return {"rolled_back": done}
	if Lockfile.write_lock(project, lock) != OK:
		return {"error": "lock_write_failed", "details": {}}
	if Lockfile.write_manifest(project, manifest) != OK:
		return {"error": "write_failed", "details": {"path": Lockfile.MANIFEST}}
	for n: String in saved:
		Lockfile.remove_backup(project, n)
	return {"rolled_back": done}


static func _files_dir(project: String, slot: String) -> String:
	return Lockfile.backup_dir(project, slot).path_join("files")


## Las rutas vienen de un archivo del disco: se validan como las de un zip.
static func _safe(paths: Variant) -> Array:
	if not paths is Array:
		return []
	return (paths as Array).filter(func(path: Variant) -> bool: return path is String and Installer.safe_path(path))
