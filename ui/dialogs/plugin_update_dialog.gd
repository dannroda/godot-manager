extends ConfirmationDialog
## Confirmar una actualización de plugins: muestra, por plugin, qué archivos
## agrega, cambia, borra y deja como están (`plugins update --dry-run`), los que
## pisaría sin preguntar (conflictos: solo con «Pisar y actualizar») y las notas
## de la versión nueva. Al confirmar emite `update_requested` con el proyecto,
## los plugins pedidos y si hay que pisar (el contexto viaja con la señal, no
## en la pantalla que lo abrió).

signal update_requested(path: String, names: PackedStringArray, force: bool)

## Más archivos que esto en un grupo: el grupo empieza cerrado.
const OPEN_LIMIT := 12

## Las notas vienen de afuera: sin imágenes (cargarían rutas) ni links.
static var _unsafe_bbcode := RegEx.create_from_string("(?is)\\[img[^\\]]*\\].*?\\[/img\\]|\\[/?url[^\\]]*\\]")

var changes: Array[PluginChanges] = []
var _path := ""
var _names := PackedStringArray()

@onready var _summary: Label = %Summary
@onready var _tree: Tree = %Files
@onready var _notes: RichTextLabel = %Notes
@onready var _notes_box: Control = $Content/NotesBox


func _ready() -> void:
	confirmed.connect(func() -> void: update_requested.emit(_path, _names, needs_force()))


func open_with(list: Array[PluginChanges], path: String, names: PackedStringArray) -> void:
	_path = path
	_names = names
	fill(list)
	reset_size()
	popup_centered()
	get_cancel_button().grab_focus()


func fill(list: Array[PluginChanges]) -> void:
	changes = list
	_tree.clear()
	_notes.clear()
	var root := _tree.create_item()
	var files := 0
	var conflicts := 0
	for c in list:
		var plugin := _tree.create_item(root)
		plugin.set_text(0, tr("%s: %s → %s") % [c.name, c.from_version, c.version])
		var clashing := PackedStringArray(c.conflicts.keys())
		var groups: Array[Array] = [[tr("Nuevos (%d)"), c.added], [tr("Cambian (%d)"), c.changed],
			[tr("Se borran (%d)"), c.removed], [tr("Cambiados a mano, quedan como están (%d)"), c.kept],
			[tr("Se pisan sin ser del plugin o cambiados a mano (%d)"), clashing]]
		for g in groups.size():
			var group := groups[g]
			var paths: PackedStringArray = group[1]
			var is_conflict := g == groups.size() - 1
			if paths.is_empty():
				continue
			if not is_conflict:
				files += paths.size()
			var item := _tree.create_item(plugin)
			item.set_text(0, (group[0] as String) % paths.size())
			item.collapsed = paths.size() > OPEN_LIMIT
			for p in paths:
				var leaf := _tree.create_item(item)
				leaf.set_text(0, p)
				if is_conflict:
					leaf.set_tooltip_text(0, conflict_reason(str(c.conflicts[p])))
		conflicts += clashing.size()
		if not c.notes.strip_edges().is_empty():
			_notes.push_bold()
			_notes.add_text("%s %s\n" % [c.name, c.version])
			_notes.pop()
			if c.notes_bbcode:
				_notes.append_text(_unsafe_bbcode.sub(c.notes, "", true).strip_edges() + "\n\n")
			else:
				_notes.add_text(c.notes.strip_edges() + "\n\n")
	_notes_box.visible = _notes.get_parsed_text().strip_edges() != ""
	var force := needs_force()
	var text := tr("Se actualizan %d plugins; cambian %d archivos. Lo que se pisa o se borra se guarda para poder deshacer la actualización.") % [list.size(), files]
	if force:
		text += "\n" + tr("%d archivos no son del plugin o se cambiaron a mano: si seguís, se pisan (también se guardan).") % conflicts
	_summary.text = text
	ok_button_text = tr("Pisar y actualizar") if force else tr("Actualizar")
	get_ok_button().theme_type_variation = &"DangerButton" if force else &""


## Hay archivos que solo se pisan con --force.
func needs_force() -> bool:
	return changes.any(func(c: PluginChanges) -> bool: return not c.conflicts.is_empty())


## Por qué un archivo es un conflicto, para leer.
static func conflict_reason(reason: String) -> String:
	match reason:
		"modified":
			return TranslationServer.translate("Se cambió a mano")
		"owned":
			return TranslationServer.translate("Es de otro plugin")
	return TranslationServer.translate("Ya existía y no lo instaló godot-manager")
