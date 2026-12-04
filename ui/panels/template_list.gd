class_name TemplateList
extends VBoxContainer
## Los export templates instalados de una versión, en una lista agrupada por
## plataforma (como el gestor de plantillas del editor), con casillas para
## elegir cuáles borrar. Al confirmar emite `remove_requested` con los
## argumentos de `templates --remove` ya armados.

signal remove_requested(args: PackedStringArray, title: String)

var version: InstalledVersion

@onready var _tree: Tree = %TemplateTree
@onready var _remove: Button = %RemoveTemplates
@onready var _confirm: ConfirmationDialog = %ConfirmRemove


func _ready() -> void:
	_confirm.get_ok_button().theme_type_variation = &"DangerButton"
	_tree.item_edited.connect(func() -> void:
		var item := _tree.get_edited()
		item.propagate_check(0, false)
		_remove.disabled = checked().is_empty())
	_remove.pressed.connect(func() -> void:
		_confirm.dialog_text = tr("¿Desinstalar estos export templates de %s?\n%s") % [version.name, ", ".join(checked())]
		_confirm.reset_size()
		_confirm.popup_centered()
		_confirm.get_cancel_button().grab_focus())
	_confirm.confirmed.connect(func() -> void:
		remove_requested.emit(command(), tr("Desinstalando templates de %s") % version.name))


## Muestra los templates de `v` (todos sin tildar); se oculta si no tiene.
func fill(v: InstalledVersion) -> void:
	version = v
	_tree.clear()
	var root := _tree.create_item()
	for kind in v.template_kinds:
		if "." in kind:
			continue
		var platform := _add(root, kind)
		for variant in v.template_kinds:
			if variant.begins_with(kind + "."):
				_add(platform, variant)
	_remove.disabled = true
	visible = not v.template_kinds.is_empty()


## Lo tildado: la plataforma si está entera, si no cada variante.
func checked() -> PackedStringArray:
	var out: PackedStringArray = []
	var root := _tree.get_root()
	if root == null:
		return out
	for platform in root.get_children():
		if platform.is_checked(0):
			out.append(platform.get_metadata(0))
			continue
		for variant in platform.get_children():
			if variant.is_checked(0):
				out.append(variant.get_metadata(0))
	return out


func command() -> PackedStringArray:
	return GmCommands.remove_templates(InstallOptions.tag_of(version), version.mono, checked())


func _add(parent: TreeItem, kind: String) -> TreeItem:
	var item := _tree.create_item(parent)
	item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	item.set_editable(0, true)
	item.set_text(0, kind)
	item.set_metadata(0, kind)
	return item
