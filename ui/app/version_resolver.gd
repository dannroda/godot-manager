class_name VersionResolver
extends RefCounted
## Resuelve en paralelo (`WHICH_PARALLEL`) qué versión de Godot usa cada
## proyecto (`--dir <p> which`) y guarda los resultados en `statuses`.

signal status_updated(path: String)
signal all_finished

const WHICH_PARALLEL := 4

var statuses := {}
var _pending: PackedStringArray = []
var _running := 0


func clear() -> void:
	statuses.clear()


func is_resolving() -> bool:
	return _running > 0 or not _pending.is_empty()


func enqueue(paths: PackedStringArray, entries: Array[ProjectEntry], owner: Node) -> void:
	if not GmCli.available:
		return
	var target_paths := paths
	if target_paths.is_empty():
		for e in entries:
			target_paths.append(e.path)
	for p in target_paths:
		var e := _find_entry(entries, p)
		if e == null or e.missing or p in _pending:
			continue
		_pending.append(p)
		if not statuses.has(p):
			statuses[p] = ProjectStatus.pending()
			status_updated.emit(p)
	while _running < WHICH_PARALLEL and not _pending.is_empty():
		_worker(entries, owner)


func _worker(entries: Array[ProjectEntry], owner: Node) -> void:
	_running += 1
	while not _pending.is_empty():
		var p := _pending[0]
		_pending.remove_at(0)
		var job := GmCli.read_background(GmCommands.which(p))
		await job.finished
		if not is_instance_valid(owner):
			_running -= 1
			return
		if _find_entry(entries, p) != null:
			statuses[p] = ProjectStatus.from_job(job)
			status_updated.emit(p)
	_running -= 1
	if not is_resolving():
		all_finished.emit()


static func _find_entry(entries: Array[ProjectEntry], path: String) -> ProjectEntry:
	for e in entries:
		if e.path == path:
			return e
	return null


## Lista los nombres de los proyectos del Project Manager, o error si no existe.
static func build_pm_status(existing_count: int, added_count: int, gone: PackedStringArray) -> Dictionary:
	var text := TranslationServer.translate("Del Project Manager: %d nuevos, %d ya estaban.") % [added_count, existing_count - added_count]
	if not gone.is_empty():
		text = TranslationServer.translate("Del Project Manager: %d nuevos, %d ya estaban, %d ya no existen (no se agregaron).") % [
			added_count, existing_count - added_count, gone.size()]
	var tooltip := text + ("\n\n" + TranslationServer.translate("No existen:") + "\n" + "\n".join(gone) if not gone.is_empty() else "")
	return {"text": text, "tooltip": tooltip}


## Cómo pasar `e` a la default: si lo fija su propio .godot-version, se borra;
## si viene de una carpeta de más arriba, borrarlo no alcanza y se fija la
## default en el proyecto.
static func default_args(e: ProjectEntry, st: ProjectStatus, default_name: String) -> PackedStringArray:
	var source := st.missing_source()
	if not source.is_empty() and source != "default" and ProjectEntry.normalize(source.get_base_dir()) == e.path:
		return GmCommands.unset_local(e.path)
	return GmCommands.set_local(e.path, default_name)


static func parse_installed_list(job: CliJob) -> Array[InstalledVersion]:
	var installed: Array[InstalledVersion] = []
	var r := GmParse.parse_list(job.stdout) if job.succeeded() else null
	if r != null and r.ok:
		installed.assign(r.value)
	return installed


static func default_version_name(installed: Array[InstalledVersion]) -> String:
	for v in installed:
		if v.is_default:
			return v.name
	return ""
