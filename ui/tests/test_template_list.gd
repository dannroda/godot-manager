extends TestCase
## Lista de templates instalados: agrupa por plataforma y arma `--remove` con
## la plataforma entera o las variantes tildadas.

const LIST := preload("res://panels/template_list.tscn")

var list: TemplateList


func before_each() -> void:
	list = LIST.instantiate()
	tree.root.add_child(list)


func after_each() -> void:
	list.queue_free()
	await wait_frames(1)


func _version(kinds: PackedStringArray) -> InstalledVersion:
	var v := InstalledVersion.new()
	v.name = "4.8-stable-mono"
	v.tag = "4.8-stable"
	v.mono = true
	v.template_kinds = kinds
	return v


func _item(text: String) -> TreeItem:
	var t: Tree = list.get_node("%TemplateTree")
	var item := t.get_root().get_next_in_tree()
	while item != null:
		if item.get_text(0) == text:
			return item
		item = item.get_next_in_tree()
	return null


func _check(text: String) -> void:
	var item := _item(text)
	item.set_checked(0, true)
	item.propagate_check(0, false)


func test_groups_and_command() -> void:
	list.fill(_version(PackedStringArray(["android", "linux", "linux.x86_64", "linux.arm64", "web", "web.dlink"])))
	assert_true(list.visible)
	assert_eq(_item("linux.x86_64").get_parent().get_text(0), "linux", "las variantes cuelgan de su plataforma")
	assert_eq(list.checked(), PackedStringArray())
	_check("linux.arm64")
	_check("android")
	assert_eq(list.checked(), PackedStringArray(["android", "linux.arm64"]))
	_check("linux.x86_64")
	assert_eq(list.checked(), PackedStringArray(["android", "linux"]), "con todas las variantes va la plataforma")
	_check("web")
	assert_eq(list.command(), PackedStringArray(["--json", "templates", "4.8-stable", "--mono",
		"--remove=android,linux,web", "--yes"]))


func test_hidden_without_templates() -> void:
	list.fill(_version(PackedStringArray()))
	assert_false(list.visible)
	assert_eq(list.checked(), PackedStringArray())
