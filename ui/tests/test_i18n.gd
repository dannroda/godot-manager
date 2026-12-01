extends TestCase
## Idioma de la UI: los textos fuente están en español y `i18n/en.po` los
## traduce al inglés.

const MAIN := preload("res://main.gd")
const INSTALL_FORM := preload("res://dialogs/install_form.gd")
const JOB_PANEL := preload("res://panels/job_panel.gd")


func after_each() -> void:
	TranslationServer.set_locale("es")


func test_locale_from_os_language() -> void:
	assert_eq(MAIN.ui_locale("es"), "es")
	assert_eq(MAIN.ui_locale("en"), "en")
	assert_eq(MAIN.ui_locale("de"), "en", "otro idioma: inglés")
	assert_eq(MAIN.ui_locale(""), "en")
	assert_eq(MAIN.ui_locale("es", "en"), "en", "el elegido en Ajustes gana")
	assert_eq(MAIN.ui_locale("de", "es"), "es")
	assert_eq(MAIN.ui_locale("es", "fr"), "es", "uno desconocido: el del sistema")


func test_english_translation() -> void:
	TranslationServer.set_locale("en")
	assert_eq(String(TranslationServer.translate("Proyectos")), "Projects")
	assert_eq(String(TranslationServer.translate("%s · fijada")) % "4.3-stable", "4.3-stable · pinned")
	assert_eq(INSTALL_FORM.title_for(_options(true)), "Installing 4.8-beta3 (mono)")
	assert_eq(String(TranslationServer.translate("Ir a Descargar")), "Go to Download")
	assert_eq(String(TranslationServer.translate("GitHub no devolvió ninguna versión.")), "GitHub returned no releases.")
	assert_eq(String(TranslationServer.translate("el gestor de paquetes")), "the package manager")
	var ev := CliEvent.new()
	ev.file = "Godot.zip"
	ev.done = 50
	ev.total = 100
	assert_true(JOB_PANEL.describe_download(ev).contains(" of "), "describe_download traducido al inglés")


func test_spanish_is_the_source() -> void:
	TranslationServer.set_locale("es")
	assert_eq(String(TranslationServer.translate("Proyectos")), "Proyectos")
	assert_eq(INSTALL_FORM.title_for(_options(true)), "Instalando 4.8-beta3 (mono)")


func test_en_po_complete_and_placeholders_match() -> void:
	var text := FileAccess.get_file_as_string("res://i18n/en.po")
	assert_false(text.is_empty(), "en.po legible")
	var ph_re := RegEx.create_from_string("%(?:\\.[0-9]+)?[sdif%]")
	var msgid := ""
	var msgstr := ""
	var in_id := false
	var in_str := false
	var entries := 0
	for raw_line in (text + "\n").split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("msgid \""):
			in_id = true
			in_str = false
			msgid = line.substr(7, line.length() - 8)
		elif line.begins_with("msgstr \""):
			in_id = false
			in_str = true
			msgstr = line.substr(8, line.length() - 9)
		elif line.begins_with("\"") and line.ends_with("\""):
			var piece := line.substr(1, line.length() - 2)
			if in_id:
				msgid += piece
			elif in_str:
				msgstr += piece
		elif line.is_empty() and (in_str or not msgid.is_empty()):
			if not msgid.is_empty():
				entries += 1
				assert_false(msgstr.is_empty(), "traducción vacía para: " + msgid)
				var a := PackedStringArray()
				for m in ph_re.search_all(msgid):
					a.append(m.get_string(0))
				var b := PackedStringArray()
				for m in ph_re.search_all(msgstr):
					b.append(m.get_string(0))
				assert_eq(b, a, "placeholders distintos en: " + msgid)
			msgid = ""
			msgstr = ""
			in_id = false
			in_str = false
	assert_true(entries > 300, "en.po tiene cientos de entradas (%d)" % entries)


func _options(mono: bool) -> InstallOptions:
	var o := InstallOptions.new()
	o.version = "4.8-beta3"
	o.mono = mono
	return o
