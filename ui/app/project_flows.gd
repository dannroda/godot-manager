class_name ProjectFlows
extends RefCounted
## Flujos asíncronos y de escaneo para ProjectsScreen.

const MissingVersionDialog := preload("res://dialogs/missing_version_dialog.gd")
## Desde 4.8, `--run-upgrade-tool` corre «Actualizar archivos del proyecto» y después abre el editor.
## 4.5-4.7 lo tienen solo en el menú del editor: arrancarlo desde afuera necesita la lista de archivos
## que arma el editor.
const UPGRADE_SINCE := "4.8-stable"


## `godot_args`: más argumentos para Godot (como `--run-upgrade-tool`).
static func open_selected(screen: Control, edit: bool, godot_args := PackedStringArray()) -> CliJob:
	if screen.selected == null or screen.selected.missing:
		return null
	var e: ProjectEntry = screen.selected
	var driver: String = screen.list.display_drivers.get(e.path, "") if OS.get_name() == "Linux" else ""
	var extra := (PackedStringArray() if driver.is_empty() else PackedStringArray(["--display-driver", driver])) + godot_args
	var job := GmCli.read(GmCommands.open_project(e.path, extra) if edit else GmCommands.run_project(e.path, extra))
	job.notify_on_error = false
	screen._set_status((TranslationServer.translate("Abriendo «%s»…") if edit else TranslationServer.translate("Corriendo «%s»…")) % e.name)
	await job.finished
	if not is_instance_valid(screen):
		return job
	if job.succeeded():
		var ok := GmParse.parse_ok(job.stdout)
		var version := str((ok.value as Dictionary).get("version", "")) if ok.ok else ""
		screen._set_status((TranslationServer.translate("Se abrió «%s» con %s.") if edit else TranslationServer.translate("Se corrió «%s» con %s.")) % [e.name, version])
		return job
	var err := GmParse.job_error(job)
	var message := err.message if err != null else TranslationServer.translate("godot-manager terminó con código %d") % job.exit_code
	if err != null and err.code == "not_installed":
		screen.statuses[e.path] = ProjectStatus.from_job(job)
		screen._update_row(e.path)
		screen._set_status(TranslationServer.translate("«%s» usa %s, que no está instalada.") % [e.name, screen.statuses[e.path].missing_version()])
		screen.ask_missing(e, screen.OpenAfter.EDIT if edit else screen.OpenAfter.RUN)
		return job
	screen._set_status(TranslationServer.translate("No se pudo abrir «%s».") % e.name)
	screen.error_reported.emit(message)
	return job


static func open_change_version(screen: Control) -> void:
	if screen.selected == null or screen.selected.missing or (screen._loading_change_version != null and not screen._loading_change_version.is_done()):
		return
	var e: ProjectEntry = screen.selected
	(screen.get_node("%ChangeVersion") as Button).disabled = true
	var job := GmCli.read(GmCommands.list())
	screen._loading_change_version = job
	await job.finished
	if not is_instance_valid(screen):
		return
	screen._update_actions()
	if screen.selected != e:
		return
	var r := GmParse.parse_list(job.stdout) if job.succeeded() else null
	if r == null or not r.ok:
		var err := GmParse.job_error(job) if r == null else r.error
		if r != null:
			screen.error_reported.emit(err.message)
		return
	var installed: Array[InstalledVersion] = []
	installed.assign(r.value)
	screen._open_change_version_dialog(e, installed, screen.statuses.get(e.path), screen.OpenAfter.NONE)


static func change_version(screen: Control, args: PackedStringArray, path: String, version: String, then_open: int) -> CliJob:
	var job := GmCli.write(args)
	await job.finished
	if not is_instance_valid(screen) or not job.succeeded():
		return job
	var project: ProjectEntry = screen._entry(path)
	screen._set_status(TranslationServer.translate("Listo: «%s» %s.") % [project.name if project != null else path,
		TranslationServer.translate("usa la versión por defecto") if version.is_empty() else TranslationServer.translate("usa %s") % version])
	if not path.is_empty():
		screen.resolve_versions(PackedStringArray([path]))
	if then_open != screen.OpenAfter.NONE and project != null:
		screen.selected = project
		screen._update_actions()
		screen.open_selected(then_open == screen.OpenAfter.EDIT)
	return job


static func ask_missing(screen: Control, e: ProjectEntry, then_open: int) -> void:
	var st: ProjectStatus = screen.statuses.get(e.path)
	if st == null or st.missing_version().is_empty():
		return
	var job := GmCli.read(GmCommands.list())
	await job.finished
	if not is_instance_valid(screen):
		return
	var installed := VersionResolver.parse_installed_list(job)
	var default_name := VersionResolver.default_version_name(installed)
	var suggested := MissingVersionDialog.best_same_minor(st.missing_version(), installed)
	var suggested_name := suggested.name if suggested != null else ""
	var ctx := {"entry": e, "installed": installed, "default": default_name, "suggested": suggested_name, "then_open": then_open}
	var dlg: Node = screen.get_node("%MissingVersionDialog")
	if screen._missing_choice_cb.is_valid() and dlg.choice.is_connected(screen._missing_choice_cb):
		dlg.choice.disconnect(screen._missing_choice_cb)
	screen._missing_choice_cb = on_missing_choice.bind(screen, ctx)
	dlg.choice.connect(screen._missing_choice_cb, Node.CONNECT_ONE_SHOT)
	dlg.open_for(e.name, st.missing_version(), default_name,
		installed.size(), st.missing_source() == "default", suggested_name)


static func on_missing_choice(kind: StringName, screen: Control, ctx: Dictionary) -> void:
	var e: ProjectEntry = ctx["entry"]
	var st: ProjectStatus = screen.statuses.get(e.path) if e != null else null
	if st == null:
		return
	var then_open: int = ctx["then_open"]
	match kind:
		MissingVersionDialog.SUGGESTED:
			var sug := str(ctx["suggested"])
			if not sug.is_empty():
				screen.change_version(GmCommands.set_local(e.path, sug), e.path, sug, then_open)
		MissingVersionDialog.INSTALL:
			screen._on_install_requested(st.missing_version())
		MissingVersionDialog.OTHER:
			screen._open_change_version_dialog(e, ctx["installed"], st, then_open)
		MissingVersionDialog.DEFAULT:
			var def := str(ctx["default"])
			var args := VersionResolver.default_args(e, st, def)
			screen.change_version(args, e.path, "" if args.has("--unset") else def, then_open)


static func scan_folder(screen: Control, dir: String) -> int:
	if screen.is_scanning():
		return -1
	var root := ProjectEntry.normalize(dir)
	screen.list.last_scan_dir = root
	screen._set_busy(true)
	screen._set_status(TranslationServer.translate("Buscando proyectos en %s…") % root)
	screen._scan_thread = Thread.new()
	screen._scan_thread.start(ProjectList.scan.bind(root, ProjectList.SCAN_DEPTH))
	if screen.entries.is_empty():
		screen._rebuild()
	while screen._scan_thread != null and screen._scan_thread.is_alive():
		await screen.get_tree().process_frame
	if not is_instance_valid(screen) or screen._scan_thread == null:
		return -1
	var found: PackedStringArray = screen._scan_thread.wait_to_finish()
	screen._scan_thread = null
	var added := 0
	var new_paths := PackedStringArray()
	for p in found:
		if screen.list.add(p):
			screen.entries.append(ProjectEntry.read(p))
			new_paths.append(ProjectEntry.normalize(p))
			added += 1
	screen._save()
	screen._set_busy(false)
	if found.is_empty():
		screen._set_status(TranslationServer.translate("No se encontraron proyectos en %s.") % root)
	else:
		screen._set_status(TranslationServer.translate("Se encontraron %d proyectos en %s; %d nuevos.") % [found.size(), root, added])
	screen._rebuild()
	if not new_paths.is_empty():
		screen.resolve_versions(new_paths)
	return added


static func import_from_pm(screen: Control, cfg_path: String) -> int:
	if not FileAccess.file_exists(cfg_path):
		screen._show_message(TranslationServer.translate("No se encontró la lista del Project Manager en\n%s") % cfg_path)
		return 0
	var pm := ProjectList.read_pm_list(cfg_path)
	var existing: PackedStringArray = pm["existing"]
	var gone: PackedStringArray = pm["gone"]
	var new_paths := PackedStringArray()
	for p in existing:
		if screen.list.add(p):
			screen.entries.append(ProjectEntry.read(p))
			new_paths.append(p)
	screen._save()
	var msg := VersionResolver.build_pm_status(existing.size(), new_paths.size(), gone)
	screen._set_status(msg.text)
	screen._status.tooltip_text = msg.tooltip
	screen._rebuild()
	if not new_paths.is_empty():
		screen.resolve_versions(new_paths)
	return new_paths.size()


static func create_project(screen: Control, args: PackedStringArray, path: String) -> CliJob:
	var job := GmCli.write(args)
	screen.job_started.emit(job, TranslationServer.translate("Creando %s") % path.get_file())
	await job.finished
	if is_instance_valid(screen) and FileAccess.file_exists(path.path_join(ProjectEntry.PROJECT_FILE)):
		screen.add_project(path)
	return job


static func add_project(screen: Control, dir: String) -> bool:
	var e := ProjectEntry.read(dir)
	if e.missing:
		screen._show_message(TranslationServer.translate("«%s» no tiene project.godot.\nPara buscar proyectos adentro de una carpeta, usá Escanear…") % e.path)
		return false
	if screen.list.add(e.path):
		screen.entries.append(e)
		screen._save()
		screen._set_status(TranslationServer.translate("Se agregó «%s».") % e.name)
	else:
		screen._set_status(TranslationServer.translate("«%s» ya estaba en la lista.") % e.name)
	screen._select_path(e.path)
	screen.resolve_versions(PackedStringArray([e.path]))
	return true


static func remove_project(screen: Control, path: String) -> void:
	if not screen.list.remove(path):
		return
	var p := ProjectEntry.normalize(path)
	for i in screen.entries.size():
		if screen.entries[i].path == p:
			screen._set_status(TranslationServer.translate("Se quitó «%s» de la lista.") % screen.entries[i].name)
			screen.entries.remove_at(i)
			break
	screen.statuses.erase(p)
	if screen.selected != null and screen.selected.path == p:
		screen.selected = null
	screen._save()
	screen._rebuild()


static func update_placeholder(screen: Control, placeholder: ListState, shown_empty: bool) -> void:
	if shown_empty and screen.is_scanning():
		placeholder.show_state(TranslationServer.translate("Buscando proyectos en %s…") % screen.list.last_scan_dir, ListState.Kind.LOADING)
	elif shown_empty and screen.entries.is_empty():
		placeholder.show_state(TranslationServer.translate("Todavía no hay proyectos.\nAgregá una carpeta con project.godot, buscalos dentro de una carpeta o traé los que ya tiene el Project Manager de Godot."), ListState.Kind.INFO, [
				[TranslationServer.translate("Agregar…"), func() -> void: screen.get_node("%Add").pressed.emit()],
				[TranslationServer.translate("Escanear…"), func() -> void: screen.get_node("%Scan").pressed.emit()],
				[TranslationServer.translate("Importar de Godot"), func() -> void: screen.get_node("%ImportPM").pressed.emit()]])
	elif shown_empty:
		placeholder.show_state(TranslationServer.translate("Ningún proyecto coincide con la búsqueda."), ListState.Kind.INFO,
			[[TranslationServer.translate("Mostrar todos"), func() -> void:
				(screen.get_node("%Search") as LineEdit).text = ""
				screen._rebuild()]])
	else:
		placeholder.visible = false


static func update_inspector(screen: Control) -> void:
	var sel: ProjectEntry = screen.selected
	screen.get_node("%Empty").visible = sel == null
	screen.get_node("%Actions").visible = sel != null
	if sel == null:
		return
	(screen.get_node("%InspName") as Label).text = sel.name
	(screen.get_node("%InspPath") as Label).text = sel.path
	var st: ProjectStatus = screen.statuses.get(sel.path)
	var has_version := st != null and st.resolution != null
	var uses: Label = screen.get_node("%InspUses")
	uses.visible = st != null
	if st != null:
		uses.text = TranslationServer.translate("Abre con %s") % st.text() if has_version else ("⚠ " + st.text() if st.is_error() else st.text())
		uses.theme_type_variation = &"ErrorLabel" if st.is_error() else &""
	(screen.get_node("%Open") as Button).text = TranslationServer.translate("Abrir en %s") % st.resolution.version if has_version else TranslationServer.translate("Abrir")
	var driver: String = screen.list.display_drivers.get(sel.path, "")
	(screen.get_node("%DisplayDriver") as OptionButton).select(ProjectList.DISPLAY_DRIVERS.find(driver) + 1)
	(screen.get_node("%UpgradeFiles") as Button).disabled = not has_version or sel.missing or GmParse.is_newer(UPGRADE_SINCE, st.resolution.version)


## Las opciones del panel: el selector Automático/Wayland/X11 (Linux), que guarda la elección del
## proyecto seleccionado, y «Actualizar archivos del proyecto…».
static func setup_panel_options(screen: Control) -> void:
	(screen.get_node("%UpgradeFiles") as Button).pressed.connect(func() -> void: ask_upgrade(screen))
	screen.get_node("%DisplayRow").visible = OS.get_name() == "Linux"
	(screen.get_node("%DisplayDriver") as OptionButton).item_selected.connect(func(i: int) -> void:
		if screen.selected == null:
			return
		if i == 0:
			screen.list.display_drivers.erase(screen.selected.path)
		else:
			screen.list.display_drivers[screen.selected.path] = ProjectList.DISPLAY_DRIVERS[i - 1]
		screen._save())


static func ask_upgrade(screen: Control) -> void:
	var e: ProjectEntry = screen.selected
	if e == null or not screen.statuses.has(e.path) or screen.statuses[e.path].resolution == null:
		return
	var version: String = screen.statuses[e.path].resolution.version
	PluginDialogs.ask(screen, "UpgradeDialog", TranslationServer.translate("Actualizar archivos del proyecto"),
		TranslationServer.translate("Godot %s vuelve a guardar todas las escenas y recursos de «%s» con su formato y después abre el editor.\n\nNo se puede deshacer: conviene commitear o hacer una copia antes.") % [version, e.name],
		TranslationServer.translate("Actualizar"), true, func() -> void:
			if screen.selected == e:
				open_selected(screen, true, PackedStringArray(["--run-upgrade-tool"])))
