class_name PluginDialogs
extends RefCounted
## Diálogos de confirmación y textos de resumen para ProjectPlugins.


static func ask(parent: Node, node_name: String, title: String, text: String, ok_text: String, danger: bool, on_ok: Callable) -> ConfirmationDialog:
	var dialog := ConfirmationDialog.new()
	dialog.name = node_name
	dialog.title = title
	dialog.dialog_text = text
	dialog.ok_button_text = ok_text
	if danger:
		dialog.get_ok_button().theme_type_variation = &"DangerButton"
	parent.add_child(dialog)
	dialog.confirmed.connect(on_ok)
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()
	dialog.get_cancel_button().grab_focus()
	return dialog


static func configure_remove_dialog(dialog: ConfirmationDialog, p: ProjectPlugin) -> void:
	if p.pending:
		dialog.dialog_text = TranslationServer.translate("¿Sacar «%s» de plugins.json?\nTodavía no está instalado.") % p.display_name()
	elif p.missing:
		dialog.dialog_text = TranslationServer.translate("¿Quitar «%s» de project.godot?\nSu carpeta ya no existe.") % p.display_name()
	elif p.asset:
		dialog.dialog_text = TranslationServer.translate("¿Desinstalar «%s»?\nSe borran sus carpetas:\n%s\n\nNo se puede deshacer.") % [
			p.display_name(), "\n".join(p.folders)]
	else:
		dialog.dialog_text = TranslationServer.translate("¿Desinstalar «%s»?\nSe desactiva y se borra la carpeta:\n%s\n\nNo se puede deshacer.") % [
			p.display_name(), p.path]
	var deletes := p.asset or not (p.pending or p.missing)
	dialog.ok_button_text = TranslationServer.translate("Desinstalar") if deletes else TranslationServer.translate("Quitar")
	dialog.get_ok_button().theme_type_variation = &"DangerButton" if deletes else &""
	dialog.reset_size()
	dialog.popup_centered()
	dialog.get_cancel_button().grab_focus()


static func rollback_prompt(p: ProjectPlugin, list: Array[PluginChanges]) -> Dictionary:
	var text := TranslationServer.translate("¿Volver «%s» a %s?\nSe borra lo que agregó la actualización y vuelve lo que pisó o borró.") % [p.display_name(), p.rollback_version]
	var others: PackedStringArray = []
	var lost: PackedStringArray = []
	for c in list:
		if c.name != p.managed_name:
			others.append("%s %s" % [c.name, c.version])
		lost.append_array(c.lost)
	if not others.is_empty():
		text += "\n" + TranslationServer.translate("Vuelve también (se actualizó junto con este): %s") % ", ".join(others)
	if not lost.is_empty():
		text += "\n\n" + TranslationServer.translate("Se pierden los cambios a mano en:\n%s") % files_list(lost)
	return {"text": text, "danger": not lost.is_empty()}


static func broken_report(broken: Dictionary, plugins: Array[ProjectPlugin]) -> Dictionary:
	var lines: PackedStringArray = []
	var undo: ProjectPlugin = null
	for name: String in broken:
		lines.append("%s:\n  %s" % [name, "\n  ".join((broken[name] as PackedStringArray).slice(0, 5))])
		for p in plugins:
			if undo == null and p.managed_name == name and not p.rollback_version.is_empty():
				undo = p
	var text := TranslationServer.translate("Después de actualizar, estos plugins tienen errores de scripts:\n\n%s") % "\n\n".join(lines)
	return {"text": text, "undo": undo}


static func status_summary(plugins: Array[ProjectPlugin]) -> String:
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
		text = TranslationServer.translate("El proyecto no tiene plugins en addons/.")
	elif broken > 0:
		text = TranslationServer.translate("Plugins: %d · activos: %d · con problemas: %d") % [installed, active, broken]
	else:
		text = TranslationServer.translate("Plugins: %d · activos: %d") % [installed, active]
	if assets > 0:
		text += " · " + TranslationServer.translate("recursos: %d") % assets
	if pending > 0:
		text += " · " + TranslationServer.translate("sin instalar: %d") % pending
	return text


static func files_list(files: PackedStringArray, shown := 12) -> String:
	var text := "\n".join(files.slice(0, shown))
	if files.size() > shown:
		text += "\n" + TranslationServer.translate("y %d más") % (files.size() - shown)
	return text


static func folders_summary(folders: PackedStringArray, shown := 2) -> String:
	if folders.size() <= shown + 1:
		return ", ".join(folders)
	return TranslationServer.translate("%s y %d más") % [", ".join(folders.slice(0, shown)), folders.size() - shown]
