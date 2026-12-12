extends ConfirmationDialog
## Confirmar una actualización de plugins: muestra, por plugin, qué archivos
## agrega, cambia, borra y deja como están (`plugins update --dry-run`). Al
## confirmar emite `update_requested` con el proyecto y los plugins que se
## pidieron (el contexto viaja con la señal, no en la pantalla que lo abrió).

signal update_requested(path: String, names: PackedStringArray)

## Más archivos que esto en un grupo: el grupo empieza cerrado.
const OPEN_LIMIT := 12

var changes: Array[PluginChanges] = []
var _path := ""
var _names := PackedStringArray()

@onready var _summary: Label = %Summary
@onready var _tree: Tree = %Files


func _ready() -> void:
	confirmed.connect(func() -> void: update_requested.emit(_path, _names))


func open_with(list: Array[PluginChanges], path: String, names: PackedStringArray) -> void:
	_path = path
	_names = names
	fill(list)
	popup_centered()
	get_cancel_button().grab_focus()


func fill(list: Array[PluginChanges]) -> void:
	changes = list
	_tree.clear()
	var root := _tree.create_item()
	var files := 0
	for c in list:
		var plugin := _tree.create_item(root)
		plugin.set_text(0, tr("%s: %s → %s") % [c.name, c.from_version, c.version])
		for group: Array in [[tr("Nuevos (%d)"), c.added], [tr("Cambian (%d)"), c.changed],
				[tr("Se borran (%d)"), c.removed], [tr("Cambiados a mano, quedan como están (%d)"), c.kept]]:
			var paths: PackedStringArray = group[1]
			if paths.is_empty():
				continue
			files += paths.size()
			var item := _tree.create_item(plugin)
			item.set_text(0, (group[0] as String) % paths.size())
			item.collapsed = paths.size() > OPEN_LIMIT
			for p in paths:
				_tree.create_item(item).set_text(0, p)
	_summary.text = tr("Se actualizan %d plugins; cambian %d archivos. Lo que se pisa o se borra se guarda para poder deshacer la actualización.") % [list.size(), files]
	ok_button_text = tr("Actualizar")
