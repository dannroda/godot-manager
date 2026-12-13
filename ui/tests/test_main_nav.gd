extends TestCase
## Barra lateral de main: cambiar de sección por código (como hacen Ctrl+Tab y
## «Ir a Descargar») deja marcada solo esa sección, y los atajos van a ella.

const MAIN := preload("res://main.tscn")

var main: Control
var _history_before := 0


func before_each() -> void:
	_history_before = GmCli.history.size()
	main = MAIN.instantiate()
	# Sin los Ajustes reales ni el CLI: los tests no corren comandos de verdad.
	main.check_cli_on_ready = false
	tree.root.add_child(main)


func after_each() -> void:
	main.queue_free()
	await wait_frames(1)
	# El _init de main pone el idioma del sistema (inglés en CI); los tests
	# corren en español.
	TranslationServer.set_locale("es")


func test_does_not_run_the_cli() -> void:
	# Con check_cli_on_ready apagado, levantar main no lanza comandos.
	await wait_frames(3)
	assert_eq(GmCli.history.size(), _history_before)


func test_show_screen_marks_only_that_section() -> void:
	for index in [3, 2, 1, 0]:
		main._show_screen(index)
		var pressed: Array[bool] = []
		for b: Button in main._nav:
			pressed.append(b.button_pressed)
		var expected: Array[bool] = [index == 0, index == 1, index == 2, index == 3]
		assert_eq(pressed, expected, "sección %d" % index)
		assert_eq(main.current_screen(), index)
		assert_true(main._screens[index].visible)


func test_sidebars_are_resizable_and_persist_offsets() -> void:
	var splits: Dictionary = main._managed_splits()
	for key: String in ["sidebar", "projects", "installed", "remote"]:
		assert_true(splits.has(key), "falta split %s" % key)
		assert_true(splits[key] is HSplitContainer, "%s tiene que ser HSplitContainer" % key)
	main.settings.split_offsets = {"sidebar": 90, "projects": -150, "installed": -80, "remote": -70}
	main._apply_split_offsets()
	assert_eq((splits["sidebar"] as HSplitContainer).split_offset, 90)
	assert_eq((splits["projects"] as HSplitContainer).split_offset, -150)
	assert_eq((splits["installed"] as HSplitContainer).split_offset, -80)
	assert_eq((splits["remote"] as HSplitContainer).split_offset, -70)
	(splits["sidebar"] as HSplitContainer).split_offset = 110
	(splits["sidebar"] as HSplitContainer).drag_ended.emit()
	assert_eq(main.settings.split_offsets["sidebar"], 110)


func test_theme_applies_project_wide_and_styles_base_controls() -> void:
	assert_eq(ProjectSettings.get_setting("gui/theme/custom"), "res://theme/app_theme.tres")
	var theme: Theme = load("res://theme/app_theme.tres")
	assert_true(theme != null)
	for type_name: StringName in [&"Button", &"LineEdit", &"CheckBox", &"PopupMenu",
			&"ItemList", &"RichTextLabel", &"AcceptDialog", &"TooltipPanel", &"HSplitContainer"]:
		assert_true(theme.has_stylebox(&"panel", type_name) or theme.has_stylebox(&"normal", type_name)
				or theme.has_stylebox(&"split_bar_background", type_name),
			"el tema tiene que estilizar %s" % type_name)


func test_leaving_settings_with_changes_asks() -> void:
	main._show_screen(3)
	var settings_screen: Control = main.get_node("%SettingsScreen")
	(settings_screen.get_node("%Token") as LineEdit).text = "ghp_nuevo"
	assert_true(settings_screen.has_changes())
	var ask: ConfirmationDialog = main.get_node("%UnsavedDialog")
	main._show_screen(0)
	assert_true(ask.visible, "pregunta antes de salir")
	assert_true(settings_screen.visible, "sigue en Ajustes mientras pregunta")
	ask.hide()
	ask.canceled.emit()
	assert_eq(main.current_screen(), 3, "Seguir editando deja marcada Ajustes")
	main._show_screen(0)
	ask.custom_action.emit(&"discard")
	assert_eq(main.current_screen(), 0, "Descartar sale")
	assert_false(settings_screen.has_changes(), "y vuelve a lo guardado")
	main._show_screen(3)
	main._show_screen(1)
	assert_false(ask.visible, "sin cambios no pregunta")
	assert_eq(main.current_screen(), 1)


func test_every_screen_grabs_focus_on_open() -> void:
	for index in [0, 1, 2, 3]:
		main._show_screen(index)
		await wait_frames(1)
		var owner := tree.root.gui_get_focus_owner()
		assert_true(owner != null, "la sección %d debe enfocar un control al abrirse" % index)
		assert_true(main._screens[index].is_ancestor_of(owner),
			"el foco de la sección %d debe quedar dentro de la pantalla" % index)
