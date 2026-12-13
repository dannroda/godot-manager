extends SelectableRow
## Fila de un proyecto: ícono, nombre y la versión de Godot con que se creó;
## abajo, la versión que usa (la pone la pantalla con `set_status`) y la ruta.
## Abrir y Correr se ven solo en la fila elegida o con el mouse encima, para
## dejarle el ancho al nombre.

const TAG_SCENE := preload("res://rows/tag.tscn")
const DEFAULT_ICON := preload("res://theme/icons/godot.svg")
const ICON_SIZE := 48

## Pide instalar la versión fijada que falta.
signal install_requested(version: String)
## Abrir en el editor (`edit`) o correr, desde los botones de la fila.
signal open_requested(edit: bool)

var project: ProjectEntry
var status: ProjectStatus

@onready var _install: Button = %Install
@onready var _open_now: Button = %OpenNow
@onready var _run_now: Button = %RunNow
@onready var _icon: TextureRect = %Icon
@onready var _name: Label = %Name
@onready var _tags: HBoxContainer = %Tags
@onready var _path: Label = %Path
@onready var _uses: Label = %Uses


func _ready() -> void:
	super()
	_install.pressed.connect(func() -> void:
		if status != null and not status.missing_version().is_empty():
			install_requested.emit(status.missing_version()))
	_open_now.pressed.connect(open_requested.emit.bind(true))
	_run_now.pressed.connect(open_requested.emit.bind(false))
	if project != null:
		_fill()


func setup(e: ProjectEntry) -> void:
	project = e
	if is_node_ready():
		_fill()


func install_button() -> Button:
	return _install


## La versión que usa (3.2), a la derecha; null la oculta. Si la fijada no
## está instalada, aparece el botón Instalar….
func set_status(s: ProjectStatus) -> void:
	status = s
	if not is_node_ready():
		return
	_uses.visible = s != null
	_install.visible = s != null and not s.missing_version().is_empty()
	# Abrir y Correr directo solo cuando ya se sabe con qué versión.
	var can_open := s != null and s.resolution != null and project != null and not project.missing
	var show_buttons := is_selected or _hovered
	_open_now.visible = can_open and show_buttons
	_run_now.visible = can_open and show_buttons
	if s == null:
		return
	# Con ⚠ además del color, para quien no distingue el rojo.
	_uses.text = "⚠ " + s.text() if s.is_error() else s.text()
	_uses.tooltip_text = s.tooltip()
	_uses.theme_type_variation = &"ErrorLabel" if s.is_error() else &"DimLabel"
	_install.tooltip_text = tr("Instalar %s") % s.missing_version()


func _update_style() -> void:
	super()
	if is_node_ready():
		set_status(status)


func _fill() -> void:
	_name.text = project.name
	_path.text = short_path(project.path, OS.get_environment("HOME"))
	_path.tooltip_text = project.path
	_icon.texture = load_icon(project.icon_path)
	for child in _tags.get_children():
		child.queue_free()
	var made := project.created_with()
	if not made.is_empty():
		_add_tag(made, tr("Versión de Godot con que se guardó el proyecto (config/features)"))
	if project.missing:
		_add_tag(tr("No encontrado"), tr("La carpeta o su project.godot ya no existen"))
	elif project.unreadable:
		_add_tag(tr("project.godot ilegible"), tr("No se pudo leer project.godot"))
	modulate.a = 0.55 if project.missing else 1.0
	set_status(status)


func _add_tag(text: String, tooltip: String) -> void:
	var tag := TAG_SCENE.instantiate()
	(tag.get_node("Text") as Label).text = text
	tag.tooltip_text = tooltip
	# Para que se vea el tooltip; el clic sigue llegando a la fila.
	tag.mouse_filter = Control.MOUSE_FILTER_PASS
	_tags.add_child(tag)


## La ruta con la carpeta personal como `~` (no en Windows, donde no se usa).
static func short_path(path: String, home: String) -> String:
	if home.is_empty() or OS.get_name() == "Windows":
		return path
	home = home.trim_suffix("/")
	if path == home or path.begins_with(home + "/"):
		return "~" + path.substr(home.length())
	return path


## El ícono del proyecto achicado a ICON_SIZE, o el de Godot si no tiene o no
## se puede cargar (PNG, SVG, WebP, JPG: lo que lea Image).
## Se guardan por ruta y fecha, así filtrar o reordenar no vuelve a leerlos.
static func load_icon(path: String) -> Texture2D:
	if path.is_empty() or not FileAccess.file_exists(path):
		return DEFAULT_ICON
	var key := "%s|%d" % [path, FileAccess.get_modified_time(path)]
	if not _icon_cache.has(key):
		_icon_cache[key] = _read_icon(path)
	return _icon_cache[key]


static var _icon_cache := {}


static func _read_icon(path: String) -> Texture2D:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return DEFAULT_ICON
	var longest := maxi(img.get_width(), img.get_height())
	if longest > ICON_SIZE:
		var f := float(ICON_SIZE) / longest
		img.resize(maxi(1, roundi(img.get_width() * f)), maxi(1, roundi(img.get_height() * f)),
			Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(img)
