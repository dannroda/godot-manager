extends TestCase
## Diálogo de instalación: lo que se tilda llega a la vista previa, y lo que
## la release no trae queda deshabilitado.

const DIALOG := preload("res://dialogs/install_dialog.tscn")

var dialog: ConfirmationDialog


func before_each() -> void:
	dialog = DIALOG.instantiate()
	tree.root.add_child(dialog)


func after_each() -> void:
	dialog.queue_free()
	await wait_frames(1)


func _release(tag: String) -> RemoteVersion:
	var r := GmParse.parse_remote(FileAccess.get_file_as_string("res://tests/fixtures/list_remote.json"))
	for rel: RemoteVersion in r.value:
		if rel.tag == tag:
			return rel
	return null


func _box(name: String) -> CheckBox:
	return dialog.form.get_node("%" + name)


## El ítem de `p` en el árbol de plataformas (null si no se ofrece).
func _platform(p: String) -> TreeItem:
	var root := (dialog.form.get_node("%PlatformTree") as Tree).get_root()
	for item in root.get_children():
		for it: TreeItem in [item] + item.get_children():
			if it.get_metadata(0) == p:
				return it
	return null


## Tilda o destilda `p` como un clic en el árbol.
func _check(p: String, on: bool) -> void:
	var item := _platform(p)
	item.set_checked(0, on)
	dialog.form._on_check(item)


func _preview() -> String:
	return (dialog.form.get_node("%Command") as Label).text


func test_task_example_preview() -> void:
	dialog.fill(_release("4.8-beta3"))
	assert_eq(_preview(), "godot-manager install 4.8-beta3")
	_box("Mono").button_pressed = true
	_box("Symbols").button_pressed = true
	_box("Templates").button_pressed = true
	assert_true((dialog.form.get_node("%PlatformTree") as Control).visible)
	assert_eq(_preview(), "godot-manager install 4.8-beta3 --mono --debugsymbols --templates",
		"al activar templates arrancan todas")
	for p in GmCommands.PLATFORMS:
		if p != "linux.x86_64" and p != "web.dlink":
			_check(p, false)
	assert_eq(_preview(), "godot-manager install 4.8-beta3 --mono --debugsymbols --platforms=linux.x86_64,web.dlink")
	assert_eq(dialog.options.command(), PackedStringArray(["--json", "install", "4.8-beta3", "--mono",
		"--debugsymbols", "--platforms=linux.x86_64,web.dlink"]), "lo que se corre es lo que se ve")


func test_no_platform_disables_ok() -> void:
	dialog.fill(_release("4.8-beta3"))
	_box("Templates").button_pressed = true
	for p in GmCommands.PLATFORMS:
		_check(p, false)
	assert_true(dialog.get_ok_button().disabled)
	assert_true((dialog.form.get_node("%Hint") as Label).visible)
	_check("web.threads", true)
	assert_false(dialog.get_ok_button().disabled)


func test_release_without_symbols() -> void:
	dialog.fill(_release("4.7.2-stable"))
	assert_true(_box("Symbols").disabled, "4.7.2 no trae símbolos")
	assert_false(_box("Mono").disabled)
	assert_false(_box("Templates").disabled)


func test_fill_resets_and_size() -> void:
	dialog.fill(_release("4.8-beta3"))
	_box("Mono").button_pressed = true
	_box("Templates").button_pressed = true
	assert_true((dialog.form.get_node("%Size") as Label).text.begins_with("Descarga: "))
	dialog.fill(_release("4.8-beta2"))
	assert_false(_box("Mono").button_pressed)
	assert_false(_box("Templates").button_pressed)
	assert_eq(_preview(), "godot-manager install 4.8-beta2")


func test_unknown_fields_leave_everything_enabled() -> void:
	var r: RemoteVersion = GmParse.parse_remote('[{"tag":"4.3-stable"}]').value[0]
	dialog.fill(r)
	for box in ["Mono", "Symbols", "Templates"]:
		assert_false(_box(box).disabled, box)
	assert_false((dialog.form.get_node("%Size") as Label).visible, "sin tamaños no se muestra")


func test_mono_without_mono_templates() -> void:
	var r: RemoteVersion = GmParse.parse_remote('[{"tag":"4.9-stable","mono_templates":false}]').value[0]
	dialog.fill(r)
	_box("Templates").button_pressed = true
	_box("Mono").button_pressed = true
	assert_true(_box("Templates").disabled, "sin templates mono, con Mono se apagan")
	assert_false(_box("Templates").button_pressed)
	_box("Normal").button_pressed = true
	assert_false(_box("Templates").disabled)


func test_templates_mode() -> void:
	var v := InstalledVersion.new()
	v.name = "4.7.2-stable-mono"
	v.tag = "4.7.2-stable"
	v.mono = true
	v.template_platforms = PackedStringArray(["linux"])
	v.template_kinds = PackedStringArray(["linux", "linux.x86_64"])
	var got: Array = []
	dialog.install_requested.connect(func(args: PackedStringArray, t: String) -> void: got.append([args, t]))
	dialog.fill_templates(v)
	assert_false((dialog.form.get_node("%EditionRow") as Control).visible, "la edición sale de la versión")
	assert_false(_box("Templates").visible)
	assert_true((dialog.form.get_node("%PlatformTree") as Control).visible)
	assert_eq(_platform("linux.x86_64"), null, "la que ya tiene no se ofrece: está abajo, en instaladas")
	assert_true(dialog.installed.visible)
	assert_eq(dialog.installed.version, v)
	assert_true(_platform("linux.arm64").is_checked(0), "las otras variantes de linux siguen tildadas")
	for p in GmCommands.PLATFORMS:
		if p != "linux.x86_64":
			_check(p, p == "windows.arm64")
	_box("Symbols").button_pressed = true
	assert_eq(_preview(), "godot-manager templates 4.7.2-stable --mono --platforms=windows.arm64 --debugsymbols")
	dialog.confirmed.emit()
	assert_eq(got[0][1], "Instalando templates de 4.7.2-stable (mono)")
	dialog.fill(_release("4.8-beta3"))
	assert_true((dialog.form.get_node("%EditionRow") as Control).visible, "volver a modo instalar")
	assert_true(_platform("linux.x86_64").visible)
	assert_false(dialog.installed.visible, "instalando una versión nueva no hay instaladas")


func test_remove_from_installed_list() -> void:
	var v := InstalledVersion.new()
	v.name = "4.8-rc2"
	v.tag = "4.8-rc2"
	v.template_kinds = PackedStringArray(["android", "linux", "linux.x86_64"])
	var got: Array = []
	dialog.install_requested.connect(func(args: PackedStringArray, t: String) -> void: got.append([args, t]))
	dialog.open_templates(v)
	var item: TreeItem = (dialog.installed.get_node("%TemplateTree") as Tree).get_root().get_first_child()
	item.set_checked(0, true)
	(dialog.installed.get_node("%ConfirmRemove") as ConfirmationDialog).confirmed.emit()
	assert_eq(got[0][0], PackedStringArray(["--json", "templates", "4.8-rc2", "--remove=android", "--yes"]))
	assert_eq(got[0][1], "Desinstalando templates de 4.8-rc2")
	assert_false(dialog.visible, "borrar cierra el diálogo")


func test_confirm_emits_command_and_title() -> void:
	var got: Array = []
	dialog.install_requested.connect(func(args: PackedStringArray, t: String) -> void: got.append([args, t]))
	dialog.fill(_release("4.8-beta3"))
	_box("Mono").button_pressed = true
	dialog.confirmed.emit()
	assert_eq(got, [[PackedStringArray(["--json", "install", "4.8-beta3", "--mono"]), "Instalando 4.8-beta3 (mono)"]])


func test_platform_tree_like_installed_list() -> void:
	dialog.fill(_release("4.8-beta3"))
	_box("Templates").button_pressed = true
	var linux := _platform("linux")
	assert_eq(linux.get_child_count(), 4, "linux agrupa sus variantes, como en instalados")
	assert_eq(_platform("android").get_child_count(), 0, "sin variantes: una sola casilla")
	assert_true(linux.is_checked(0))
	_check("linux", false)
	assert_false(_platform("linux.arm64").is_checked(0), "destildar la plataforma destilda sus variantes")
	assert_false(_preview().contains("linux"), _preview())
	_check("linux.arm64", true)
	assert_true(linux.is_indeterminate(0), "con algunas variantes queda a medias")
	assert_true(_preview().contains("linux.arm64"), _preview())
