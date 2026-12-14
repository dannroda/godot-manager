extends ScreenPanel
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

## Dónde se guarda la lista (los tests usan otra).
var list_path := ProjectList.PATH
## Carpeta de proyectos de Ajustes (vacía: ninguna); la usa `rescan`.
var projects_dir := ""
var list: ProjectList
var entries: Array[ProjectEntry] = []
var selected: ProjectEntry

var _resolver := VersionResolver.new()
## Ruta → ProjectStatus (la versión que usa cada proyecto, 3.2).
var statuses: Dictionary:
	get:
		return _resolver.statuses

var _scan_thread: Thread
## Qué hacer después de cambiar la versión de un proyecto desde "versión no instalada".
enum OpenAfter { NONE, EDIT, RUN }

var _loading_change_version: CliJob
var _missing_choice_cb: Callable
var _change_version_cb: Callable

@onready var _search: LineEdit = %Search
@onready var _sort: OptionButton = %Sort
@onready var _rows: VBoxContainer = %Rows
@onready var _scroll: ScrollContainer = $Layout/Body/Main/ListPanel/Scroll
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
	ProjectFlows.setup_display_driver(self)
	%InstallDialog.install_requested.connect(install_requested.emit)
	_resolver.status_updated.connect(_update_row)
	_resolver.all_finished.connect(func() -> void:
		if list.sort == ProjectList.Sort.STATUS and is_instance_valid(self):
			_rebuild())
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
	ListFocus.focus_rows(_rows, _search, _placeholder)


func split_container() -> HSplitContainer:
	return %Body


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
	_resolver.enqueue(paths, entries, self)


## Hay `which` en curso o esperando.
func is_resolving() -> bool:
	return _resolver.is_resolving()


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
	return await ProjectFlows.open_selected(self, edit)


## Pide `list` y abre el selector de versión para el seleccionado.
func open_change_version() -> void:
	await ProjectFlows.open_change_version(self)


func _open_change_version_dialog(e: ProjectEntry, installed: Array[InstalledVersion], st: ProjectStatus, then_open: OpenAfter) -> void:
	if _change_version_cb.is_valid() and %ChangeVersionDialog.change_requested.is_connected(_change_version_cb):
		%ChangeVersionDialog.change_requested.disconnect(_change_version_cb)
	_change_version_cb = func(args: PackedStringArray, version: String) -> void: change_version(args, e.path, version, then_open)
	%ChangeVersionDialog.change_requested.connect(_change_version_cb, CONNECT_ONE_SHOT)
	%ChangeVersionDialog.open_for(e, installed, st)


## Corre `set-local` / `set-local --unset` por la cola de escrituras.
func change_version(args: PackedStringArray, path: String, version := "", then_open := OpenAfter.NONE) -> CliJob:
	return await ProjectFlows.change_version(self, args, path, version, then_open)


## La versión que pide `e` no está instalada: pregunta si instalarla, fijar otra o usar la default.
func ask_missing(e: ProjectEntry, then_open := OpenAfter.NONE) -> void:
	await ProjectFlows.ask_missing(self, e, then_open)


static func default_args(e: ProjectEntry, st: ProjectStatus, default_name: String) -> PackedStringArray:
	return VersionResolver.default_args(e, st, default_name)


func _on_install_requested(version: String) -> void:
	%InstallDialog.open_install(RemoteVersion.unknown(version))


## Corre `new` (con el panel de progreso) y, si quedó un project.godot, lo
## agrega a la lista; aunque fallen los plugins del preset, el proyecto existe.
func create_project(args: PackedStringArray, path: String) -> CliJob:
	return await ProjectFlows.create_project(self, args, path)


## Agrega la carpeta si tiene project.godot; si no, avisa.
func add_project(dir: String) -> bool:
	return ProjectFlows.add_project(self, dir)


func remove_project(path: String) -> void:
	ProjectFlows.remove_project(self, path)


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
	return await ProjectFlows.scan_folder(self, dir)


## Agrega los proyectos de la lista del Project Manager (`cfg_path`) que
## existen y no estaban. Devuelve cuántos agregó.
func import_from_pm(cfg_path: String) -> int:
	return ProjectFlows.import_from_pm(self, cfg_path)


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
	_scroll.visible = not shown.is_empty()
	ProjectFlows.update_placeholder(self, _placeholder, shown.is_empty())
	_select(keep)
	if had_focus:
		focus_list.call_deferred()


func _select_path(path: String) -> void:
	for e in entries:
		if e.path == path:
			selected = e
	_rebuild()
	for row in _rows.get_children():
		if row.is_selected:
			# Diferido para que ya tenga tamaño; la fila puede no existir más.
			(func() -> void:
				if is_instance_valid(row) and row.is_inside_tree() and _scroll.is_ancestor_of(row):
					_scroll.ensure_control_visible(row)).call_deferred()


## Clic derecho en una fila: la selecciona y muestra sus acciones.
func _on_row_context(row: Control, at: Vector2) -> PopupMenu:
	_on_row_selected(row)
	# Instalar… de la fila solo se ve si a su versión le falta instalar.
	return RowMenu.popup(self, [row.install_button(), null, %Open, %Run, null, %ChangeVersion,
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
		var fold: FoldableContainer = %PluginsFold
		fold.visible = e != null and not e.missing
		if fold.visible:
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
	ProjectFlows.update_inspector(self)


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
	_message.get_ok_button().grab_focus()


func _save() -> void:
	var err := list.save(list_path)
	if err != OK:
		_set_status(tr("No se pudo guardar la lista de proyectos (%s).") % error_string(err))
