class_name PluginFlows
extends RefCounted
## Flujos asíncronos de limpieza, actualización, chequeo y rollback para ProjectPlugins.


static func offer_clean(panel: ProjectPlugins, p: ProjectPlugin) -> void:
	var before := panel._status.text
	var job := await panel._read(GmCommands.plugin_clean(panel.project.path, p.managed_name, true),
		TranslationServer.translate("Buscando archivos que no son del plugin…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_clean(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		panel._set_status(panel._error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	panel._set_status(before)
	var files: PackedStringArray = r.value
	if files.is_empty():
		return
	var clean_path := panel.project.path
	panel._ask("CleanDialog", TranslationServer.translate("Archivos de más"),
		TranslationServer.translate("Estos archivos de «%s» no son de la versión que se instaló: restos de la instalación a mano, o archivos que creó el plugin (como su configuración).\n\n%s\n\n¿Borrarlos?") % [p.display_name(), PluginDialogs.files_list(files)],
		TranslationServer.translate("Borrar"), true, func() -> void:
			if panel.project != null and panel.project.path == clean_path:
				panel._write(GmCommands.plugin_clean(clean_path, p.managed_name),
					TranslationServer.translate("Se borraron %d archivos de «%s».") % [files.size(), p.display_name()]))


static func update_plugins(panel: ProjectPlugins, names: PackedStringArray) -> void:
	if panel.project == null or panel.busy:
		return
	var path := panel.project.path
	var job := await panel._read(GmCommands.plugin_update(path, names, true),
		TranslationServer.translate("Viendo qué archivos cambian…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_changes(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		panel._set_status(panel._error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	var list: Array[PluginChanges] = []
	list.assign(r.value)
	if list.is_empty():
		panel._set_status(TranslationServer.translate("Los plugins están al día para este Godot."))
		return
	panel._set_status("")
	panel._update_dialog.open_with(list, path, names)


static func apply_update(panel: ProjectPlugins, names: PackedStringArray, force := false) -> CliJob:
	if panel.project == null or panel.busy:
		return null
	var path := panel.project.path
	var msg: String = TranslationServer.translate("Se actualizaron los plugins.") if names.is_empty() \
		else TranslationServer.translate("Se actualizó «%s».") % ", ".join(names)
	var job := await panel._write(GmCommands.plugin_update(path, names, false, force), msg)
	if job != null and job.succeeded() and is_instance_valid(panel) and panel.project != null and panel.project.path == path:
		panel.forget_updates(job.stdout, names)
		panel.show_plugins(panel.plugins)
		await check_plugins(panel, names)
	return job


static func check_plugins(panel: ProjectPlugins, names: PackedStringArray) -> void:
	var before := panel._status.text
	var job := await panel._read(GmCommands.plugin_check(panel.project.path, names),
		TranslationServer.translate("Revisando que los plugins carguen…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_check(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		var err := r.error if r != null else GmParse.job_error(job)
		panel._set_status(TranslationServer.translate("%s No se pudo revisar si los plugins cargan: %s") % [before, err.message if err != null else ""])
		return
	var broken: Dictionary = r.value
	if broken.is_empty():
		panel._set_status(TranslationServer.translate("%s Los plugins cargan sin errores.") % before)
		return
	panel._set_status(TranslationServer.translate("Después de actualizar, con errores: %s") % ", ".join(PackedStringArray(broken.keys())))
	var report := PluginDialogs.broken_report(broken, panel.plugins)
	var text: String = report["text"]
	var undo: ProjectPlugin = report["undo"]
	if undo == null:
		panel._ask("BrokenDialog", TranslationServer.translate("Plugins con errores"), text,
			TranslationServer.translate("Aceptar"), false, func() -> void: pass)
		return
	var broken_path := panel.project.path
	panel._ask("BrokenDialog", TranslationServer.translate("Plugins con errores"),
		text + "\n\n" + TranslationServer.translate("¿Volver «%s» a %s?") % [undo.display_name(), undo.rollback_version],
		TranslationServer.translate("Deshacer actualización"), true, func() -> void:
			if panel.project != null and panel.project.path == broken_path:
				panel.rollback_plugin(undo))


static func preview_rollback(panel: ProjectPlugins, p: ProjectPlugin) -> void:
	if panel.project == null or panel.busy:
		return
	var job := await panel._read(GmCommands.plugin_rollback(panel.project.path, p.managed_name, true),
		TranslationServer.translate("Viendo qué vuelve…"))
	if job == null:
		return
	var r := GmParsePlugins.parse_plugin_rollback(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		panel._set_status(panel._error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	panel._set_status("")
	var list: Array[PluginChanges] = []
	list.assign(r.value)
	panel.ask_rollback(p, list)


static func check_updates(panel: ProjectPlugins) -> void:
	if panel.project == null or panel.busy:
		return
	var path := panel.project.path
	panel._set_busy(true)
	panel._set_status(TranslationServer.translate("Buscando versiones nuevas…"))
	var job := GmCli.read(GmCommands.plugin_outdated(path))
	job.notify_on_error = false
	await job.finished
	if not is_instance_valid(panel) or panel.project == null or panel.project.path != path:
		return
	panel._set_busy(false)
	var r := GmParsePlugins.parse_plugin_outdated(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		panel._set_status(panel._error_text(r.error if r != null else GmParse.job_error(job), job))
		return
	panel.show_updates(r.value)


static func show_updates(panel: ProjectPlugins, list: Array) -> void:
	panel.updates = {}
	var newer := 0
	for u: PluginUpdate in list:
		panel.updates[u.name] = u
		if u.newer:
			newer += 1
	panel.show_plugins(panel.plugins)
	if list.is_empty():
		panel._set_status(TranslationServer.translate("Ningún plugin tiene una fuente conocida: los instalados a mano se actualizan después de «Vincular…»."))
	elif newer == 0:
		panel._set_status(TranslationServer.translate("Los plugins están al día para este Godot."))
	else:
		panel._set_status(TranslationServer.translate("Hay versiones nuevas: %d") % newer)


static func load_plugins(panel: ProjectPlugins) -> void:
	if panel.project == null:
		return
	if not GmCli.available:
		panel._set_status(TranslationServer.translate("godot-manager no está disponible: revisá Ajustes."))
		return
	panel._set_busy(true)
	panel._set_status(TranslationServer.translate("Leyendo plugins…"))
	var path := panel.project.path
	var job := GmCli.read_background(GmCommands.plugins(path))
	await job.finished
	if not is_instance_valid(panel) or panel.project == null or panel.project.path != path:
		return
	panel._set_busy(false)
	var r := GmParsePlugins.parse_plugins(job.stdout) if job.start_error == null else null
	if r != null and r.ok and job.succeeded():
		panel.show_plugins(r.value)
		return
	panel.show_plugins([])
	panel._set_status(panel._error_text(r.error if r != null and not r.ok else GmParse.job_error(job), job))


static func load_presets(panel: ProjectPlugins) -> void:
	if not GmCli.available:
		panel.show_presets([])
		return
	var job := GmCli.read_background(GmCommands.presets())
	await job.finished
	if not is_instance_valid(panel):
		return
	var r := GmParsePlugins.parse_presets(job.stdout) if job.start_error == null else null
	panel.show_presets(r.value if r != null and r.ok else [])


## Pide confirmación para pasar `p` del Store al repo de GitHub de su ficha (`u.upstream_source`).
static func ask_switch(panel: ProjectPlugins, p: ProjectPlugin, u: PluginUpdate) -> ConfirmationDialog:
	var path := panel.project.path if panel.project != null else ""
	return panel._ask("SwitchDialog", TranslationServer.translate("Usar GitHub"),
		TranslationServer.translate("¿Instalar «%s» desde %s?\nSe instala %s encima y desde ahora se actualiza con los releases de GitHub, que pueden salir antes que en el Asset Store.") % [p.display_name(), u.upstream_source, u.upstream_version],
		TranslationServer.translate("Usar GitHub"), false, func() -> void:
			if is_instance_valid(panel) and panel.project != null and panel.project.path == path:
				switch_source(panel, p, u))


static func switch_source(panel: ProjectPlugins, p: ProjectPlugin, u: PluginUpdate) -> CliJob:
	var done := TranslationServer.translate("«%s» ahora viene de %s.") % [p.display_name(), u.upstream_source]
	var job := await panel._write(GmCommands.plugin_switch(panel.project.path, u.upstream_source, p.managed_name), done)
	if job != null and job.succeeded() and is_instance_valid(panel):
		panel.updates.erase(p.managed_name)
		panel.show_plugins(panel.plugins)
		panel._set_status(done)
	return job
