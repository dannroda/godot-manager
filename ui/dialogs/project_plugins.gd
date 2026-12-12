class_name ProjectPlugins
extends VBoxContainer
## Plugins de un proyecto, en el panel de Proyectos: sus plugins de editor con
## botones para activarlos, desactivarlos o desinstalarlos (sirve para
## destrabar un proyecto que no abre por un plugin roto). Además agrega
## plugins del Asset Store o de GitHub, busca y aplica versiones nuevas que
## anden con el Godot del proyecto, fija o suelta versiones, instala lo que
## falta de plugins.json y aplica o guarda presets.
## Los plugins los lee y los cambia el CLI (`--dir <p> plugins …`), no la UI.
## `open_for(project)` lo llena y pide la lista.

## Un plugin se activó, desactivó, instaló o desinstaló (lo usan los tests).
signal plugins_changed

var project: ProjectEntry
var plugins: Array[ProjectPlugin] = []
## Hay un comando del CLI en curso: los botones quedan apagados.
var _busy_count := 0
var busy: bool:
	get:
		return _busy_count > 0
## Lo último de `plugins outdated`: nombre en plugins.lock → PluginUpdate.
var updates := {}
var presets: Array[PluginPreset] = []

@onready var _status: Label = %PluginsStatus
@onready var _rows: VBoxContainer = %Plugins
@onready var _reload: Button = %Reload
@onready var _remove_dialog: ConfirmationDialog = %RemoveDialog
@onready var _add: Button = %AddPlugin
@onready var _check: Button = %CheckUpdates
@onready var _update_all: Button = %UpdateAll
@onready var _install: Button = %InstallPending
@onready var _presets_menu: MenuButton = %Presets
@onready var _add_dialog: AcceptDialog = %AddPluginDialog
@onready var _update_dialog: ConfirmationDialog = %PluginUpdateDialog
@onready var _save_dialog: ConfirmationDialog = %SavePresetDialog
@onready var _preset_name: LineEdit = %PresetName
@onready var _preset_pin: CheckBox = %PresetPin

var _to_remove: ProjectPlugin

const PLUGIN_ROW := preload("res://rows/plugin_row.tscn")

## Ítems fijos del menú de presets; los demás son "Aplicar «nombre»".
const MENU_SAVE := 1000


func _ready() -> void:
	_reload.pressed.connect(func() -> void: load_plugins())
	# El panel se llena al elegir un proyecto, que puede ser antes de que el
	# CLI esté listo (al arrancar): cuando lo está, se vuelve a pedir.
	GmCli.availability_changed.connect(func(ok: bool, _m: String) -> void:
		if not ok:
			return
		load_presets()
		if project != null:
			load_plugins())
	# Los presets son los mismos para todos los proyectos: una vez, no por proyecto.
	load_presets()
	_remove_dialog.confirmed.connect(func() -> void:
		if _to_remove != null:
			remove_plugin(_to_remove))
	_add.pressed.connect(func() -> void:
		if project != null:
			_add_dialog.open_for(project.path))
	_add_dialog.add_requested.connect(func(source: String, pin: bool) -> void: add_plugin(source, pin))
	_add_dialog.link_requested.connect(ask_link)
	_check.pressed.connect(func() -> void: check_updates())
	_update_all.pressed.connect(func() -> void: update_plugins([]))
	_update_dialog.update_requested.connect(func(path: String, names: PackedStringArray, force: bool) -> void:
		if project != null and project.path == path:
			apply_update(names, force))
	_install.pressed.connect(func() -> void:
		if project != null and not busy:
			_write(GmCommands.plugin_install(project.path), tr("Se instalaron los plugins de plugins.json.")))
	_presets_menu.get_popup().id_pressed.connect(_on_preset_menu)
	_save_dialog.confirmed.connect(func() -> void:
		var name := _preset_name.text.strip_edges()
		if not name.is_empty():
			save_preset(name, _preset_pin.button_pressed))
	_preset_name.text_submitted.connect(func(_t: String) -> void:
		_save_dialog.hide()
		_save_dialog.confirmed.emit())


## Pasa a `p` (sin pedir los plugins).
func fill(p: ProjectEntry) -> void:
	project = p
	_busy_count = 0
	updates = {}
	show_plugins([])
	_apply_busy()
	_set_status(tr("Leyendo plugins…"))


func open_for(p: ProjectEntry) -> void:
	fill(p)
	load_plugins()


## Pide la lista al CLI y la muestra (o el error).
func load_plugins() -> void:
	if project == null:
		return
	if not GmCli.available:
		_set_status(tr("godot-manager no está disponible: revisá Ajustes."))
		return
	_set_busy(true)
	_set_status(tr("Leyendo plugins…"))
	var path := project.path
	# De fondo: se pide solo al elegir un proyecto, no ensucia Salida.
	var job := GmCli.read_background(GmCommands.plugins(path))
	await job.finished
	# Se eligió otro proyecto mientras tanto: esta respuesta ya no va.
	if not is_instance_valid(self) or project == null or project.path != path:
		return
	_set_busy(false)
	var r := GmParsePlugins.parse_plugins(job.stdout) if job.start_error == null else null
	if r != null and r.ok and job.succeeded():
		show_plugins(r.value)
		return
	show_plugins([])
	_set_status(_error_text(r.error if r != null and not r.ok else GmParse.job_error(job), job))


## Los presets, para el menú (sin trabar nada: si falla, el menú queda solo
## con "Guardar como preset…").
func load_presets() -> void:
	if not GmCli.available:
		show_presets([])
		return
	var job := GmCli.read_background(GmCommands.presets())
	await job.finished
	if not is_instance_valid(self):
		return
	var r := GmParsePlugins.parse_presets(job.stdout) if job.start_error == null else null
	show_presets(r.value if r != null and r.ok else [])


func show_presets(list: Array) -> void:
	presets.assign(list)
	var menu := _presets_menu.get_popup()
	menu.clear()
	for i in presets.size():
		menu.add_item(tr("Aplicar «%s»") % presets[i].name, i)
		menu.set_item_tooltip(menu.get_item_count() - 1, presets[i].summary())
	if not presets.is_empty():
		menu.add_separator()
	menu.add_item(tr("Guardar como preset…"), MENU_SAVE)
	menu.set_item_tooltip(menu.get_item_count() - 1, tr("Guarda los plugins de plugins.json de este proyecto para usarlos en otros"))


## Muestra `list` (de ProjectPlugin) como filas.
func show_plugins(list: Array) -> void:
	plugins.assign(list)
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	for p in plugins:
		var row: PluginRow = PLUGIN_ROW.instantiate()
		_rows.add_child(row)
		row.show_plugin(p, updates.get(p.managed_name) if p.is_managed() else null)
		row.enabled_toggled.connect(func(on: bool) -> void: set_enabled(p, on))
		row.update_pressed.connect(func() -> void: update_plugins(PackedStringArray([p.managed_name])))
		row.rollback_pressed.connect(func() -> void: preview_rollback(p))
		row.link_pressed.connect(func() -> void: _add_dialog.open_for(project.path, p.display_name()))
		row.pin_pressed.connect(func() -> void: set_pinned(p, not p.pinned))
		row.remove_pressed.connect(func() -> void: ask_remove(p))
	_rows.get_parent().get_parent().visible = not plugins.is_empty()
	var installed := 0
	var active := 0
	var broken := 0
	var pending := 0
	var assets := 0
	for p in plugins:
		if p.pending:
			pending += 1
			continue
		if p.asset:
			assets += 1
			continue
		installed += 1
		if p.enabled:
			active += 1
		if p.has_problems():
			broken += 1
	var text := ""
	if plugins.is_empty():
		text = tr("El proyecto no tiene plugins en addons/.")
	elif broken > 0:
		text = tr("Plugins: %d · activos: %d · con problemas: %d") % [installed, active, broken]
	else:
		text = tr("Plugins: %d · activos: %d") % [installed, active]
	if assets > 0:
		text += " · " + tr("recursos: %d") % assets
	if pending > 0:
		text += " · " + tr("sin instalar: %d") % pending
	_set_status(text)
	_install.visible = pending > 0
	_update_all.visible = not updatable().is_empty()
	_set_busy(busy)


## Los nombres (de plugins.lock) que tienen una versión nueva y no están fijados.
func updatable() -> PackedStringArray:
	var names: PackedStringArray = []
	for p in plugins:
		var u: PluginUpdate = updates.get(p.managed_name)
		if p.is_managed() and not p.pending and not p.pinned and u != null and u.newer:
			names.append(p.managed_name)
	return names


## Activa o desactiva `p` y vuelve a leer la lista.
func set_enabled(p: ProjectPlugin, enable: bool) -> CliJob:
	return await _write(GmCommands.plugin_enable(project.path, p.id, enable),
		(tr("Se activó «%s».") if enable else tr("Se desactivó «%s».")) % p.display_name())


func remove_plugin(p: ProjectPlugin) -> CliJob:
	var target := p.managed_name if p.pending or p.asset else p.id
	return await _write(GmCommands.plugin_remove(project.path, target),
		tr("Se desinstaló «%s».") % p.display_name())


func add_plugin(source: String, pin := false) -> CliJob:
	return await _write(GmCommands.plugin_add(project.path, source, pin), tr("Se instaló «%s».") % source)


## Pide confirmación para vincular a `source` el plugin instalado a mano `name`:
## se instala encima la más nueva, sin hashes para saber qué se cambió a mano.
func ask_link(source: String, name: String) -> ConfirmationDialog:
	return _ask("LinkDialog", tr("Vincular plugin"),
		tr("¿Vincular «%s» a %s?\nSe instala encima la versión más nueva que ande con este Godot: se pierden los cambios hechos a mano en sus archivos.") % [name, source],
		tr("Vincular e instalar"), true, func() -> void: link_plugin(source, name))


## Vincula y, si en sus carpetas quedan archivos que no son de la versión
## instalada (restos de la instalación a mano), ofrece borrarlos.
func link_plugin(source: String, name: String) -> CliJob:
	var job := await _write(GmCommands.plugin_adopt(project.path, source), tr("«%s» quedó vinculado a %s.") % [name, source])
	if job == null or not job.succeeded() or not is_instance_valid(self) or project == null:
		return job
	for p in plugins:
		if p.is_managed() and p.display_name() == name:
			await offer_clean(p)
			break
	return job


## Busca archivos de más en las carpetas de `p` y pregunta si se borran.
func offer_clean(p: ProjectPlugin) -> void:
	var before := _status.text
	var job := await _read(GmCommands.plugin_clean(project.path, p.managed_name, true), tr("Buscando archivos que no son del plugin…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_clean(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		_set_status(_error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	_set_status(before)
	var files: PackedStringArray = r.value
	if files.is_empty():
		return
	_ask("CleanDialog", tr("Archivos de más"),
		tr("Estos archivos de «%s» no son de la versión que se instaló: restos de la instalación a mano, o archivos que creó el plugin (como su configuración).\n\n%s\n\n¿Borrarlos?") % [p.display_name(), files_list(files)],
		tr("Borrar"), true, func() -> void:
			_write(GmCommands.plugin_clean(project.path, p.managed_name), tr("Se borraron %d archivos de «%s».") % [files.size(), p.display_name()]))


## Muestra qué archivos cambia la actualización (`update --dry-run`) y pide
## confirmación; al confirmar, apply_update().
func update_plugins(names: PackedStringArray) -> void:
	if project == null or busy:
		return
	var path := project.path
	var job := await _read(GmCommands.plugin_update(path, names, true), tr("Viendo qué archivos cambian…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_changes(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		_set_status(_error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	var list: Array[PluginChanges] = []
	list.assign(r.value)
	if list.is_empty():
		_set_status(tr("Los plugins están al día para este Godot."))
		return
	_set_status("")
	_update_dialog.open_with(list, path, names)


## Actualiza (con `force`, pisando los conflictos) y después revisa que los plugins carguen.
func apply_update(names: PackedStringArray, force := false) -> CliJob:
	if project == null or busy:
		return null
	var path := project.path
	var job := await _write(GmCommands.plugin_update(path, names, false, force),
		tr("Se actualizaron los plugins.") if names.is_empty() else tr("Se actualizó «%s».") % ", ".join(names))
	if job != null and job.succeeded() and is_instance_valid(self) and project != null and project.path == path:
		forget_updates(job.stdout, names)
		show_plugins(plugins)
		await check_plugins(names)
	return job


## Saca de `updates` los que actualizó `plugins update` (su salida en `stdout`). Los que comparten
## archivos se actualizan juntos, así que la lista la da el CLI y no `names`; si no se puede leer,
## se usan `names` (o, vacío, todos los que se podían actualizar).
func forget_updates(stdout: String, names: PackedStringArray) -> void:
	var r := GmParsePlugins.parse_plugin_changes(stdout)
	if r.ok:
		for c: PluginChanges in r.value:
			updates.erase(c.name)
		return
	for n in (names if not names.is_empty() else updatable()):
		updates.erase(n)


## Abre el proyecto sin ventana (`plugins check`) para ver si los plugins cargan;
## si alguno quedó con errores de scripts, ofrece deshacer su actualización.
func check_plugins(names: PackedStringArray) -> void:
	var before := _status.text
	var job := await _read(GmCommands.plugin_check(project.path, names), tr("Revisando que los plugins carguen…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_check(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		var err := r.error if r != null else GmParse.job_error(job)
		_set_status(tr("%s No se pudo revisar si los plugins cargan: %s") % [before, err.message if err != null else ""])
		return
	var broken: Dictionary = r.value
	if broken.is_empty():
		_set_status(tr("%s Los plugins cargan sin errores.") % before)
		return
	_set_status(tr("Después de actualizar, con errores: %s") % ", ".join(PackedStringArray(broken.keys())))
	var lines: PackedStringArray = []
	var undo: ProjectPlugin = null
	for name: String in broken:
		lines.append("%s:\n  %s" % [name, "\n  ".join((broken[name] as PackedStringArray).slice(0, 5))])
		for p in plugins:
			if undo == null and p.managed_name == name and not p.rollback_version.is_empty():
				undo = p
	var text := tr("Después de actualizar, estos plugins tienen errores de scripts:\n\n%s") % "\n\n".join(lines)
	if undo == null:
		_ask("BrokenDialog", tr("Plugins con errores"), text, tr("Aceptar"), false, func() -> void: pass)
		return
	_ask("BrokenDialog", tr("Plugins con errores"), text + "\n\n" + tr("¿Volver «%s» a %s?") % [undo.display_name(), undo.rollback_version],
		tr("Deshacer actualización"), true, func() -> void: rollback_plugin(undo))


## Pide al CLI qué se perdería al volver `p` atrás (`rollback --dry-run`) y pregunta.
func preview_rollback(p: ProjectPlugin) -> void:
	if project == null or busy:
		return
	var job := await _read(GmCommands.plugin_rollback(project.path, p.managed_name, true), tr("Viendo qué vuelve…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_rollback(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		_set_status(_error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	_set_status("")
	var list: Array[PluginChanges] = []
	list.assign(r.value)
	ask_rollback(p, list)


## Pide confirmación para volver `p` a la versión de antes de su última
## actualización; `list`: lo que dijo `rollback --dry-run` (los que vuelven
## juntos y los cambios a mano que se pierden).
func ask_rollback(p: ProjectPlugin, list: Array[PluginChanges] = []) -> ConfirmationDialog:
	var text := tr("¿Volver «%s» a %s?\nSe borra lo que agregó la actualización y vuelve lo que pisó o borró.") % [p.display_name(), p.rollback_version]
	var others: PackedStringArray = []
	var lost: PackedStringArray = []
	for c in list:
		if c.name != p.managed_name:
			others.append("%s %s" % [c.name, c.version])
		lost.append_array(c.lost)
	if not others.is_empty():
		text += "\n" + tr("Vuelve también (se actualizó junto con este): %s") % ", ".join(others)
	if not lost.is_empty():
		text += "\n\n" + tr("Se pierden los cambios a mano en:\n%s") % files_list(lost)
	return _ask("RollbackDialog", tr("Deshacer actualización"), text, tr("Deshacer"), not lost.is_empty(),
		func() -> void: rollback_plugin(p))


## Hasta `shown` rutas, una por línea, y cuántas más.
static func files_list(files: PackedStringArray, shown := 12) -> String:
	var text := "\n".join(files.slice(0, shown))
	if files.size() > shown:
		text += "\n" + TranslationServer.translate("y %d más") % (files.size() - shown)
	return text


## Un diálogo de confirmación que se borra solo al cerrarse.
func _ask(node_name: String, title: String, text: String, ok_text: String, danger: bool, on_ok: Callable) -> ConfirmationDialog:
	var ask := ConfirmationDialog.new()
	ask.name = node_name
	ask.title = title
	ask.dialog_text = text
	ask.ok_button_text = ok_text
	if danger:
		ask.get_ok_button().theme_type_variation = &"DangerButton"
	add_child(ask)
	ask.confirmed.connect(on_ok)
	ask.visibility_changed.connect(func() -> void:
		if not ask.visible:
			ask.queue_free())
	ask.popup_centered()
	ask.get_cancel_button().grab_focus()
	return ask


## Corre una lectura del CLI con el panel ocupado y `status` en la línea de
## estado. null si mientras tanto se eligió otro proyecto o se cerró el panel.
func _read(args: PackedStringArray, status: String) -> CliJob:
	var path := project.path
	_set_busy(true)
	_set_status(status)
	var job := GmCli.read(args)
	job.notify_on_error = false
	await job.finished
	if not is_instance_valid(self) or project == null or project.path != path:
		return null
	_set_busy(false)
	return job


func rollback_plugin(p: ProjectPlugin) -> CliJob:
	return await _write(GmCommands.plugin_rollback(project.path, p.managed_name),
		tr("«%s» volvió a %s.") % [p.display_name(), p.rollback_version])


func set_pinned(p: ProjectPlugin, pin: bool) -> CliJob:
	var args := GmCommands.plugin_pin(project.path, p.managed_name) if pin else GmCommands.plugin_unpin(project.path, p.managed_name)
	return await _write(args, (tr("«%s» quedó fijado en %s.") % [p.display_name(), p.locked_version]) if pin
		else tr("«%s» ya no está fijado.") % p.display_name())


func apply_preset(preset: PluginPreset) -> CliJob:
	return await _write(GmCommands.plugin_apply(project.path, preset.name), tr("Se aplicó el preset «%s».") % preset.name)


func save_preset(name: String, pin: bool) -> CliJob:
	var job := await _write(GmCommands.preset_save(project.path, name, pin), tr("Se guardó el preset «%s».") % name, false)
	load_presets()
	return job


## Pregunta a las fuentes por versiones nuevas que anden con el Godot del proyecto.
func check_updates() -> void:
	if project == null or busy:
		return
	var path := project.path
	_set_busy(true)
	_set_status(tr("Buscando versiones nuevas…"))
	var job := GmCli.read(GmCommands.plugin_outdated(path))
	job.notify_on_error = false
	await job.finished
	if not is_instance_valid(self) or project == null or project.path != path:
		return
	_set_busy(false)
	var r := GmParsePlugins.parse_plugin_outdated(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		_set_status(_error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	show_updates(r.value)


func show_updates(list: Array) -> void:
	updates = {}
	var newer := 0
	for u: PluginUpdate in list:
		updates[u.name] = u
		if u.newer:
			newer += 1
	show_plugins(plugins)
	if list.is_empty():
		_set_status(tr("Ningún plugin tiene una fuente conocida: los instalados a mano se actualizan después de «Vincular…»."))
	elif newer == 0:
		_set_status(tr("Los plugins están al día para este Godot."))
	else:
		_set_status(tr("Hay versiones nuevas: %d") % newer)


## Pide confirmación para desinstalar `p`.
func ask_remove(p: ProjectPlugin) -> void:
	_to_remove = p
	if p.pending:
		_remove_dialog.dialog_text = tr("¿Sacar «%s» de plugins.json?\nTodavía no está instalado.") % p.display_name()
	elif p.missing:
		_remove_dialog.dialog_text = tr("¿Quitar «%s» de project.godot?\nSu carpeta ya no existe.") % p.display_name()
	elif p.asset:
		_remove_dialog.dialog_text = tr("¿Desinstalar «%s»?\nSe borran sus carpetas:\n%s\n\nNo se puede deshacer.") % [
			p.display_name(), "\n".join(p.folders)]
	else:
		_remove_dialog.dialog_text = tr("¿Desinstalar «%s»?\nSe desactiva y se borra la carpeta:\n%s\n\nNo se puede deshacer.") % [
			p.display_name(), p.path]
	# El botón dice lo que hace: Quitar solo saca la entrada; Desinstalar borra.
	var deletes := p.asset or not (p.pending or p.missing)
	_remove_dialog.ok_button_text = tr("Desinstalar") if deletes else tr("Quitar")
	_remove_dialog.get_ok_button().theme_type_variation = &"DangerButton" if deletes else &""
	_remove_dialog.reset_size()
	_remove_dialog.popup_centered()
	_remove_dialog.get_cancel_button().grab_focus()


func _on_preset_menu(id: int) -> void:
	if id == MENU_SAVE:
		_preset_name.text = ""
		_preset_pin.button_pressed = false
		_save_dialog.popup_centered()
		_preset_name.grab_focus()
	elif id >= 0 and id < presets.size():
		apply_preset(presets[id])


## Corre una escritura del CLI; mientras dura, el estado muestra sus pasos (los
## comandos de plugins que bajan cosas emiten eventos). `reload`: volver a leer
## la lista al terminar.
func _write(args: PackedStringArray, done_text: String, reload := true) -> CliJob:
	if project == null or busy:
		return null
	var path := project.path
	_set_busy(true)
	var job := GmCli.write(args)
	job.notify_on_error = false
	job.line_received.connect(func(stream: CliJob.Stream, line: String) -> void:
		if stream != CliJob.Stream.STDOUT or not is_instance_valid(self) or project == null or project.path != path:
			return
		var ev := GmParse.parse_event(line)
		if ev.ok and (ev.value as CliEvent).kind == CliEvent.Kind.STEP:
			_set_status((ev.value as CliEvent).message))
	await job.finished
	if not is_instance_valid(self):
		return job
	if job.succeeded():
		plugins_changed.emit()
	if project == null or project.path != path:
		return job
	_set_busy(false)
	if job.succeeded():
		if reload:
			await load_plugins()
			if not is_instance_valid(self) or project == null or project.path != path:
				return job
		_set_status(done_text)
	else:
		var err := GmParse.job_error(job)
		if err == null:
			var r := GmParse.parse_ok(job.stdout) if job.start_error == null else null
			err = r.error if r != null and not r.ok else null
		if reload:
			await load_plugins()
			if not is_instance_valid(self) or project == null or project.path != path:
				return job
		_set_status(_error_text(err, job))
	return job


## Las primeras carpetas y cuántas más ("A, B y 5 más").
static func folders_summary(folders: PackedStringArray, shown := 2) -> String:
	if folders.size() <= shown + 1:
		return ", ".join(folders)
	return TranslationServer.translate("%s y %d más") % [", ".join(folders.slice(0, shown)), folders.size() - shown]


func _set_busy(value: bool) -> void:
	_busy_count = _busy_count + 1 if value else maxi(0, _busy_count - 1)
	_apply_busy()


func _apply_busy() -> void:
	var value := busy
	_reload.disabled = value
	for b: BaseButton in [_add, _check, _update_all, _install, _presets_menu]:
		b.disabled = value
	for row: PluginRow in _rows.get_children():
		row.set_busy(value)


func _set_status(text: String) -> void:
	_status.text = text
	_status.tooltip_text = text


func _error_text(err: CliError, job: CliJob) -> String:
	if err == null:
		return tr("godot-manager terminó con código %d") % job.exit_code
	if err.code == "unknown_command" or (err.code == "invalid_args" and err.message.contains("subcomando desconocido")):
		return tr("Este godot-manager no maneja esto: hace falta una versión más nueva (Ajustes).")
	return err.message
