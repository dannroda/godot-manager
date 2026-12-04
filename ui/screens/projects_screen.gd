extends PanelContainer
## Sección Proyectos: la lista propia de proyectos (`user://projects.cfg`),
## con agregar, escanear una carpeta (en un Thread, para no trabar la UI) y
## quitar de la lista (no borra nada). Búsqueda y orden sobre lo cargado.

signal selection_changed(project: ProjectEntry)
## Instalar la versión que fija un proyecto; lo corre el panel de progreso
## (main lo conecta).
signal install_requested(args: PackedStringArray, title: String)
## Un error del CLI para el aviso de main (el mensaje tal cual).
signal error_reported(message: String)
## Una escritura larga ya lanzada (crear un proyecto) para el panel de progreso.
signal job_started(job: CliJob, title: String)
## Cuántos proyectos tiene la lista (para el contador de la barra lateral).
signal count_changed(count: int)

const ROW_SCENE := preload("res://rows/project_row.tscn")
const MissingVersionDialog := preload("res://dialogs/missing_version_dialog.gd")
## Cuántos `which` corren a la vez.
const WHICH_PARALLEL := 4

## Dónde se guarda la lista (los tests usan otra).
var list_path := ProjectList.PATH
## Carpeta de proyectos de Ajustes (vacía: ninguna); la usa `rescan`.
var projects_dir := ""
var list: ProjectList
var entries: Array[ProjectEntry] = []
var selected: ProjectEntry

## Ruta → ProjectStatus (la versión que usa cada proyecto, 3.2).
var statuses := {}

var _scan_thread: Thread
## Qué hacer después de cambiar la versión de un proyecto desde "versión no instalada".
enum OpenAfter { NONE, EDIT, RUN }

## Rutas que esperan su `which`, y cuántos corren ahora.
var _which_pending: PackedStringArray = []
var _which_running := 0
var _loading_change_version: CliJob
var _missing_choice_cb: Callable
var _change_version_cb: Callable

@onready var _search: LineEdit = %Search
@onready var _sort: OptionButton = %Sort
@onready var _rows: VBoxContainer = %Rows
@onready var _placeholder: ListState = %Placeholder
@onready var _status: Label = %Status
@onready var _add_dialog: FileDialog = %AddDialog
@onready var _scan_dialog: FileDialog = %ScanDialog
@onready var _remove_dialog: ConfirmationDialog = %RemoveDialog
@onready var _message: AcceptDialog = %MessageDialog


func _ready() -> void:
	for s: int in ProjectList.SORT_LABELS:
		_sort.add_item(ProjectList.SORT_LABELS[s], s)
	_search.text_changed.connect(func(_t: String) -> void: _rebuild())
	_search.text_submitted.connect(func(_t: String) -> void: focus_list())
	_sort.item_selected.connect(func(_i: int) -> void:
		list.sort = _sort.get_selected_id() as ProjectList.Sort
		_save()
		_rebuild())
	%NewProject.pressed.connect(func() -> void:
		var base := selected.path.get_base_dir() if selected != null else list.last_scan_dir
		%NewProjectDialog.open_with(ProjectList.start_dir(base)))
	%NewProjectDialog.create_requested.connect(create_project)
	%Add.pressed.connect(func() -> void:
		_add_dialog.current_dir = ProjectList.start_dir(selected.path.get_base_dir() if selected != null else "")
		_add_dialog.popup_centered_clamped(Vector2i(760, 480)))
	_add_dialog.dir_selected.connect(add_project)
	%Scan.pressed.connect(func() -> void:
		_scan_dialog.current_dir = ProjectList.start_dir(list.last_scan_dir)
		_scan_dialog.popup_centered_clamped(Vector2i(760, 480)))
	_scan_dialog.dir_selected.connect(func(dir: String) -> void: scan_folder(dir))
	%Rescan.pressed.connect(rescan)
	%Remove.pressed.connect(func() -> void:
		if selected == null:
			return
		_remove_dialog.dialog_text = tr("¿Quitar «%s» de la lista?\n%s\n\nNo se borra nada del disco.") % [
			selected.name, selected.path]
		_remove_dialog.reset_size()
		_remove_dialog.popup_centered()
		_remove_dialog.get_cancel_button().grab_focus())
	_remove_dialog.confirmed.connect(func() -> void:
		if selected != null:
			remove_project(selected.path))
	%ShowFolder.pressed.connect(func() -> void:
		if selected != null and not selected.missing:
			OS.shell_show_in_file_manager(selected.path.path_join(ProjectEntry.PROJECT_FILE)))
	%Open.pressed.connect(func() -> void: open_selected(true))
	%Run.pressed.connect(func() -> void: open_selected(false))
	%ImportPM.pressed.connect(func() -> void: import_from_pm(ProjectList.pm_config_path()))
	%ChangeVersion.pressed.connect(open_change_version)
	%InstallDialog.install_requested.connect(install_requested.emit)
	# Una instalación, un borrado o cambiar la default cambian lo que resuelve
	# cada proyecto; también cuando el CLI vuelve a estar disponible.
	GmCli.versions_changed.connect(func() -> void: resolve_versions())
	GmCli.availability_changed.connect(func(ok: bool, _m: String) -> void:
		if ok:
			resolve_versions())
	load_list()


func _exit_tree() -> void:
	if _scan_thread != null and _scan_thread.is_started():
		_scan_thread.wait_to_finish()
	_scan_thread = null


## Atajos de main: Ctrl+F busca, F5 vuelve a leer los proyectos y sus
## versiones (y reescanea la carpeta de proyectos), Supr pide quitar el seleccionado de la lista.
func handle_shortcut(action: StringName) -> bool:
	match action:
		&"gm_search":
			ListFocus.focus_search(_search)
		&"gm_refresh":
			refresh()
			rescan()
		&"gm_delete":
			if (%Remove as Button).disabled:
				return false
			%Remove.pressed.emit()
		_:
			return false
	return true


func focus_list() -> void:
	ListFocus.focus_rows(_rows, _search)


## Vuelve a leer el project.godot de cada uno (nombre, ícono, fecha) y a
## preguntar sus versiones, sin perder la selección.
func refresh() -> void:
	for i in entries.size():
		entries[i] = ProjectEntry.read(entries[i].path)
	if selected != null:
		selected = _entry(selected.path)
	_rebuild()
	resolve_versions()


## Carga la lista guardada y lee el project.godot de cada una.
func load_list() -> void:
	list = ProjectList.load_from(list_path)
	_sort.select(_sort.get_item_index(list.sort))
	entries.clear()
	for p in list.paths:
		entries.append(ProjectEntry.read(p))
	statuses.clear()
	_rebuild()
	resolve_versions()


## Pide `--dir <p> which` para esas rutas (vacío: todas), de a WHICH_PARALLEL.
## Lo que ya estaba mostrado queda hasta que llega la respuesta nueva.
func resolve_versions(paths: PackedStringArray = []) -> void:
	if not GmCli.available:
		return
	if paths.is_empty():
		for e in entries:
			paths.append(e.path)
	for p in paths:
		var e := _entry(p)
		if e == null or e.missing or p in _which_pending:
			continue
		_which_pending.append(p)
		if not statuses.has(p):
			statuses[p] = ProjectStatus.pending()
			_update_row(p)
	while _which_running < WHICH_PARALLEL and not _which_pending.is_empty():
		_which_worker()


## Hay `which` en curso o esperando.
func is_resolving() -> bool:
	return _which_running > 0 or not _which_pending.is_empty()


func _which_worker() -> void:
	_which_running += 1
	while not _which_pending.is_empty():
		var p := _which_pending[0]
		_which_pending.remove_at(0)
		var job := GmCli.read_background(GmCommands.which(p))
		await job.finished
		# Si lo quitaron de la lista mientras tanto, se descarta.
		if _entry(p) != null:
			statuses[p] = ProjectStatus.from_job(job)
			_update_row(p)
	_which_running -= 1
	# Ordenado por estado: se reordena una vez, cuando están todos.
	if list.sort == ProjectList.Sort.STATUS and not is_resolving() and is_instance_valid(self):
		_rebuild()


func _update_row(path: String) -> void:
	for row in _rows.get_children():
		if row.project.path == path:
			row.set_status(statuses.get(path))
	if selected != null and selected.path == path:
		_update_inspector()


func _entry(path: String) -> ProjectEntry:
	for e in entries:
		if e.path == path:
			return e
	return null


## Abre el seleccionado en el editor (`edit`) o lo corre, con
## `--dir <p> run --detach [-e]`: el CLI resuelve la versión en ese momento y
## vuelve enseguida. Si la versión fijada no está instalada, ofrece instalarla;
## otros errores van al aviso de main con el mensaje del CLI.
func open_selected(edit := true) -> CliJob:
	if selected == null or selected.missing:
		return null
	var e := selected
	var job := GmCli.read(GmCommands.open_project(e.path) if edit else GmCommands.run_project(e.path))
	job.notify_on_error = false
	_set_status((tr("Abriendo «%s»…") if edit else tr("Corriendo «%s»…")) % e.name)
	await job.finished
	if not is_instance_valid(self):
		return job
	if job.succeeded():
		var ok := GmParse.parse_ok(job.stdout)
		var version := str((ok.value as Dictionary).get("version", "")) if ok.ok else ""
		_set_status((tr("Se abrió «%s» con %s.") if edit else tr("Se corrió «%s» con %s.")) % [e.name, version])
		return job
	var err := GmParse.job_error(job)
	var message := err.message if err != null else tr("godot-manager terminó con código %d") % job.exit_code
	if err != null and err.code == "not_installed":
		# Es la misma respuesta que da which: la fila se actualiza con esto.
		statuses[e.path] = ProjectStatus.from_job(job)
		_update_row(e.path)
		_set_status(tr("«%s» usa %s, que no está instalada.") % [e.name, statuses[e.path].missing_version()])
		ask_missing(e, OpenAfter.EDIT if edit else OpenAfter.RUN)
		return job
	_set_status(tr("No se pudo abrir «%s».") % e.name)
	error_reported.emit(message)
	return job


## Pide `list` y abre el selector de versión para el seleccionado.
func open_change_version() -> void:
	if selected == null or selected.missing or (_loading_change_version != null and not _loading_change_version.is_done()):
		return
	var e := selected
	%ChangeVersion.disabled = true
	var job := GmCli.read(GmCommands.list())
	_loading_change_version = job
	await job.finished
	if not is_instance_valid(self):
		return
	_update_actions()
	if selected != e:
		return
	var r := GmParse.parse_list(job.stdout) if job.succeeded() else null
	if r == null or not r.ok:
		var err := GmParse.job_error(job) if r == null else r.error
		# Si falló el proceso, main ya avisó; si no se pudo leer, avisa esto.
		if r != null:
			error_reported.emit(err.message)
		return
	var installed: Array[InstalledVersion] = []
	installed.assign(r.value)
	_open_change_version_dialog(e, installed, statuses.get(e.path), OpenAfter.NONE)


func _open_change_version_dialog(e: ProjectEntry, installed: Array[InstalledVersion], st: ProjectStatus, then_open: OpenAfter) -> void:
	if _change_version_cb.is_valid() and %ChangeVersionDialog.change_requested.is_connected(_change_version_cb):
		%ChangeVersionDialog.change_requested.disconnect(_change_version_cb)
	_change_version_cb = func(args: PackedStringArray) -> void: change_version(args, e.path, then_open)
	%ChangeVersionDialog.change_requested.connect(_change_version_cb, CONNECT_ONE_SHOT)
	%ChangeVersionDialog.open_for(e, installed, st)


## Corre `set-local` / `set-local --unset` por la cola de escrituras.
func change_version(args: PackedStringArray, path := "", then_open := OpenAfter.NONE) -> CliJob:
	var target_path := path if not path.is_empty() else (args[args.find("--dir") + 1] if args.find("--dir") >= 0 and args.find("--dir") + 1 < args.size() else "")
	var job := GmCli.write(args)
	await job.finished
	if not is_instance_valid(self) or not job.succeeded():
		return job
	var project := _entry(target_path)
	_set_status(tr("Listo: «%s» %s.") % [project.name if project != null else target_path,
		tr("usa la versión por defecto") if args.has("--unset") else tr("usa %s") % args[-1]])
	if not target_path.is_empty():
		resolve_versions(PackedStringArray([target_path]))
	if then_open != OpenAfter.NONE and project != null:
		selected = project
		_update_actions()
		open_selected(then_open == OpenAfter.EDIT)
	return job


## La versión que pide `e` no está instalada: pregunta si instalarla, fijar otra o usar la default.
func ask_missing(e: ProjectEntry, then_open := OpenAfter.NONE) -> void:
	var st: ProjectStatus = statuses.get(e.path)
	if st == null or st.missing_version().is_empty():
		return
	var job := GmCli.read(GmCommands.list())
	await job.finished
	if not is_instance_valid(self):
		return
	var r := GmParse.parse_list(job.stdout) if job.succeeded() else null
	var installed: Array[InstalledVersion] = []
	var default_name := ""
	if r != null and r.ok:
		installed.assign(r.value)
		for v in installed:
			if v.is_default:
				default_name = v.name
	var suggested := MissingVersionDialog.best_same_minor(st.missing_version(), installed)
	var suggested_name := suggested.name if suggested != null else ""
	var ctx := {"entry": e, "installed": installed, "default": default_name, "suggested": suggested_name, "then_open": then_open}
	if _missing_choice_cb.is_valid() and %MissingVersionDialog.choice.is_connected(_missing_choice_cb):
		%MissingVersionDialog.choice.disconnect(_missing_choice_cb)
	_missing_choice_cb = _on_missing_choice.bind(ctx)
	%MissingVersionDialog.choice.connect(_missing_choice_cb, CONNECT_ONE_SHOT)
	%MissingVersionDialog.open_for(e.name, st.missing_version(), default_name,
		installed.size(), st.missing_source() == "default", suggested_name)


func _on_missing_choice(kind: StringName, ctx: Dictionary) -> void:
	var e: ProjectEntry = ctx["entry"]
	var st: ProjectStatus = statuses.get(e.path) if e != null else null
	if st == null:
		return
	var then_open: OpenAfter = ctx["then_open"]
	match kind:
		MissingVersionDialog.SUGGESTED:
			if not str(ctx["suggested"]).is_empty():
				change_version(GmCommands.set_local(e.path, ctx["suggested"]), e.path, then_open)
		MissingVersionDialog.INSTALL:
			_on_install_requested(st.missing_version())
		MissingVersionDialog.OTHER:
			_open_change_version_dialog(e, ctx["installed"], st, then_open)
		MissingVersionDialog.DEFAULT:
			change_version(default_args(e, st, ctx["default"]), e.path, then_open)


## Cómo pasar `e` a la default: si lo fija su propio .godot-version, se borra;
## si viene de una carpeta de más arriba, borrarlo no alcanza y se fija la
## default en el proyecto.
static func default_args(e: ProjectEntry, st: ProjectStatus, default_name: String) -> PackedStringArray:
	var source := st.missing_source()
	if not source.is_empty() and source != "default" and ProjectEntry.normalize(source.get_base_dir()) == e.path:
		return GmCommands.unset_local(e.path)
	return GmCommands.set_local(e.path, default_name)


func _on_install_requested(version: String) -> void:
	%InstallDialog.open_install(RemoteVersion.unknown(version))


## Corre `new` (con el panel de progreso) y, si quedó un project.godot, lo
## agrega a la lista; aunque fallen los plugins del preset, el proyecto existe.
func create_project(args: PackedStringArray, path: String) -> CliJob:
	var job := GmCli.write(args)
	job_started.emit(job, tr("Creando %s") % path.get_file())
	await job.finished
	if is_instance_valid(self) and FileAccess.file_exists(path.path_join(ProjectEntry.PROJECT_FILE)):
		add_project(path)
	return job


## Agrega la carpeta si tiene project.godot; si no, avisa.
func add_project(dir: String) -> bool:
	var e := ProjectEntry.read(dir)
	if e.missing:
		_show_message(tr("«%s» no tiene project.godot.\nPara buscar proyectos adentro de una carpeta, usá Escanear…") % e.path)
		return false
	if list.add(e.path):
		entries.append(e)
		_save()
		_set_status(tr("Se agregó «%s».") % e.name)
	else:
		_set_status(tr("«%s» ya estaba en la lista.") % e.name)
	_select_path(e.path)
	resolve_versions(PackedStringArray([e.path]))
	return true


func remove_project(path: String) -> void:
	if not list.remove(path):
		return
	var p := ProjectEntry.normalize(path)
	for i in entries.size():
		if entries[i].path == p:
			_set_status(tr("Se quitó «%s» de la lista.") % entries[i].name)
			entries.remove_at(i)
			break
	statuses.erase(p)
	if selected != null and selected.path == p:
		selected = null
	_save()
	_rebuild()


## La carpeta de proyectos de Ajustes: muestra Reescanear y, si cambió (o al
## arrancar), la escanea.
func set_projects_dir(dir: String) -> void:
	var changed := dir != projects_dir
	projects_dir = dir
	var rescan_button: Button = %Rescan
	rescan_button.visible = not dir.is_empty()
	rescan_button.tooltip_text = tr("Busca proyectos nuevos en %s") % dir
	if changed:
		rescan()


## Agrega los proyectos nuevos de la carpeta de proyectos (si hay una).
func rescan() -> void:
	if not projects_dir.is_empty():
		scan_folder(projects_dir)


## Busca proyectos en `dir` en otro hilo y agrega los nuevos. Devuelve cuántos
## eran nuevos (-1 si ya había un escaneo en curso).
func scan_folder(dir: String) -> int:
	if is_scanning():
		return -1
	var root := ProjectEntry.normalize(dir)
	list.last_scan_dir = root
	_set_busy(true)
	_set_status(tr("Buscando proyectos en %s…") % root)
	_scan_thread = Thread.new()
	_scan_thread.start(ProjectList.scan.bind(root, ProjectList.SCAN_DEPTH))
	if entries.is_empty():
		_rebuild()  # Muestra "Buscando proyectos…" en lugar de la lista vacía.
	while _scan_thread != null and _scan_thread.is_alive():
		await get_tree().process_frame
	if not is_instance_valid(self) or _scan_thread == null:
		return -1
	var found: PackedStringArray = _scan_thread.wait_to_finish()
	_scan_thread = null
	var added := 0
	var new_paths := PackedStringArray()
	for p in found:
		if list.add(p):
			entries.append(ProjectEntry.read(p))
			new_paths.append(ProjectEntry.normalize(p))
			added += 1
	_save()
	_set_busy(false)
	if found.is_empty():
		_set_status(tr("No se encontraron proyectos en %s.") % root)
	else:
		_set_status(tr("Se encontraron %d proyectos en %s; %d nuevos.") % [found.size(), root, added])
	_rebuild()
	if not new_paths.is_empty():
		resolve_versions(new_paths)
	return added


## Agrega los proyectos de la lista del Project Manager (`cfg_path`) que
## existen y no estaban. Devuelve cuántos agregó.
func import_from_pm(cfg_path: String) -> int:
	if not FileAccess.file_exists(cfg_path):
		_show_message(tr("No se encontró la lista del Project Manager en\n%s") % cfg_path)
		return 0
	var pm := ProjectList.read_pm_list(cfg_path)
	var existing: PackedStringArray = pm["existing"]
	var gone: PackedStringArray = pm["gone"]
	var new_paths := PackedStringArray()
	for p in existing:
		if list.add(p):
			entries.append(ProjectEntry.read(p))
			new_paths.append(p)
	_save()
	var text := tr("Del Project Manager: %d nuevos, %d ya estaban.") % [new_paths.size(), existing.size() - new_paths.size()]
	if not gone.is_empty():
		text = tr("Del Project Manager: %d nuevos, %d ya estaban, %d ya no existen (no se agregaron).") % [
			new_paths.size(), existing.size() - new_paths.size(), gone.size()]
	_set_status(text)
	_status.tooltip_text = text + ("\n\n" + tr("No existen:") + "\n" + "\n".join(gone) if not gone.is_empty() else "")
	_rebuild()
	if not new_paths.is_empty():
		resolve_versions(new_paths)
	return new_paths.size()


func is_scanning() -> bool:
	return _scan_thread != null


## Los proyectos que se ven ahora, en orden.
func visible_projects() -> Array[ProjectEntry]:
	return ProjectList.apply(entries, _search.text, list.sort, ProjectStatus.problem_paths(statuses))


func _rebuild() -> void:
	# Si el foco estaba en una fila, vuelve a la lista después de recrearla.
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var had_focus := focus != null and _rows.is_ancestor_of(focus)
	if had_focus:
		focus.release_focus()
	ListFocus.clear_children(_rows)
	count_changed.emit(entries.size())
	var shown := visible_projects()
	var keep: ProjectEntry = null
	for e in shown:
		var row := ROW_SCENE.instantiate()
		row.setup(e)
		row.selected.connect(_on_row_selected)
		row.activated.connect(_on_row_activated)
		row.context_requested.connect(_on_row_context)
		row.open_requested.connect(func(edit: bool) -> void:
			_on_row_selected(row)
			open_selected(edit))
		row.install_requested.connect(func(_v: String) -> void:
			_on_row_selected(row)
			ask_missing(e))
		row.set_status(statuses.get(e.path))
		_rows.add_child(row)
		if selected != null and e.path == selected.path:
			keep = e
			row.is_selected = true
	_rows.get_parent().visible = not shown.is_empty()
	if shown.is_empty() and is_scanning():
		_placeholder.show_state(tr("Buscando proyectos en %s…") % list.last_scan_dir, ListState.Kind.LOADING)
	elif shown.is_empty() and entries.is_empty():
		_placeholder.show_state(tr("Todavía no hay proyectos.\nAgregá una carpeta con project.godot, buscalos dentro de una carpeta o traé los que ya tiene el Project Manager de Godot."), ListState.Kind.INFO, [
				[tr("Agregar…"), func() -> void: %Add.pressed.emit()],
				[tr("Escanear…"), func() -> void: %Scan.pressed.emit()],
				[tr("Importar de Godot"), func() -> void: %ImportPM.pressed.emit()]])
	elif shown.is_empty():
		_placeholder.show_state(tr("Ningún proyecto coincide con la búsqueda."), ListState.Kind.INFO,
			[[tr("Mostrar todos"), func() -> void:
				_search.text = ""
				_rebuild()]])
	else:
		_placeholder.visible = false
	_select(keep)
	if had_focus:
		focus_list.call_deferred()


func _select_path(path: String) -> void:
	for e in entries:
		if e.path == path:
			selected = e
	_rebuild()
	var scroll := _rows.get_parent() as ScrollContainer
	for row in _rows.get_children():
		if row.is_selected:
			# Diferido para que ya tenga tamaño; la fila puede no existir más.
			(func() -> void:
				if is_instance_valid(row) and row.is_inside_tree() and scroll.is_ancestor_of(row):
					scroll.ensure_control_visible(row)).call_deferred()


## Clic derecho en una fila: la selecciona y muestra sus acciones.
func _on_row_context(row: Control, at: Vector2) -> PopupMenu:
	_on_row_selected(row)
	# Instalar… de la fila solo se ve si a su versión le falta instalar.
	return RowMenu.popup(self, [row.get_node("%Install"), null, %Open, %Run, null, %ChangeVersion,
		%ShowFolder, null, %Remove], at)


func _on_row_selected(row: Control) -> void:
	for r in _rows.get_children():
		r.is_selected = r == row
	_select(row.project)


func _on_row_activated(row: Control) -> void:
	_on_row_selected(row)
	var open: Button = %Open
	if not open.disabled:
		open.pressed.emit()


func _select(e: ProjectEntry) -> void:
	var changed := e != selected
	selected = e
	_update_actions()
	if changed:
		# Los plugins del seleccionado, en el panel (no los de uno que falta).
		var plugins: ProjectPlugins = %Plugins
		plugins.visible = e != null and not e.missing
		if plugins.visible:
			plugins.open_for(e)
		selection_changed.emit(e)


func _update_actions() -> void:
	var none := selected == null
	%Remove.disabled = none
	for button: Button in [%ShowFolder, %Open, %Run, %ChangeVersion]:
		button.disabled = none or selected.missing
	_update_inspector()


## El panel de la derecha: nombre, carpeta y versión del seleccionado.
func _update_inspector() -> void:
	%Empty.visible = selected == null
	%Actions.visible = selected != null
	if selected == null:
		return
	%InspName.text = selected.name
	%InspPath.text = selected.path
	var st: ProjectStatus = statuses.get(selected.path)
	var has_version := st != null and st.resolution != null
	%InspUses.visible = st != null
	if st != null:
		# Sin versión resuelta (buscando, no instalada, error) va el estado solo.
		%InspUses.text = tr("Abre con %s") % st.text() if has_version else ("⚠ " + st.text() if st.is_error() else st.text())
		%InspUses.theme_type_variation = &"ErrorLabel" if st.is_error() else &""
	%Open.text = tr("Abrir en %s") % st.resolution.version if has_version else tr("Abrir")


func _set_busy(busy: bool) -> void:
	%Scan.disabled = busy
	%Add.disabled = busy
	%ImportPM.disabled = busy


func _set_status(text: String) -> void:
	_status.text = text
	_status.tooltip_text = text


func _show_message(text: String) -> void:
	_message.dialog_text = text
	_message.reset_size()
	_message.popup_centered()


func _save() -> void:
	var err := list.save(list_path)
	if err != OK:
		_set_status(tr("No se pudo guardar la lista de proyectos (%s).") % error_string(err))
