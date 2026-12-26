class_name StoreAssetCard
extends PanelContainer
## Tarjeta de un asset en el diálogo de agregar plugin: miniatura, tipo,
## metadatos, descripción, etiquetas y acciones.

signal add_requested(source: String)

var asset: StoreAsset

@onready var _initials: Label = %Initials
@onready var _image: TextureRect = %Image
@onready var _title: Label = %Title
@onready var _kind: PanelContainer = %Kind
@onready var _featured: PanelContainer = %Featured
@onready var _unverified: PanelContainer = %Unverified
@onready var _meta: Label = %Meta
@onready var _description: Label = %Description
@onready var _tags: Label = %Tags
@onready var _add: Button = %Add
@onready var _view: Button = %View


func setup(a: StoreAsset, linking: bool, thumbnails: ThumbnailLoader) -> void:
	asset = a
	_title.text = a.name

	var kind := kind_text(a.kind)
	if not kind.is_empty():
		(_kind.get_child(0) as Label).text = kind
		_kind.tooltip_text = kind_tooltip(a)
	else:
		_drop(_kind)
		_kind = null

	if a.featured:
		(_featured.get_child(0) as Label).text = tr("Sugerido")
		_featured.tooltip_text = tr("De los autores de godot-manager")
	else:
		_drop(_featured)
		_featured = null

	if a.unverified:
		(_unverified.get_child(0) as Label).text = tr("Sin verificar")
		_unverified.tooltip_text = tr("El Asset Store no lo tiene verificado para la versión de Godot del proyecto. Puede andar igual.")
	else:
		_drop(_unverified)
		_unverified = null

	var bits: PackedStringArray = []
	if not a.publisher.is_empty():
		bits.append(a.publisher)
	if not a.license.is_empty():
		bits.append(a.license)
	if a.score > 0:
		bits.append(tr("reseñas: %d%%") % a.score)
	bits.append(tr("GitHub") if a.source.begins_with("github:") else tr("Asset Store"))
	_meta.text = " · ".join(bits)
	_meta.tooltip_text = a.source

	if not a.description.is_empty():
		_description.text = a.description
		_description.tooltip_text = a.description
	else:
		_drop(_description)
		_description = null

	if not a.tags.is_empty():
		_tags.text = " · ".join(a.tags)
	else:
		_drop(_tags)
		_tags = null

	_initials.text = initials_of(a.name)
	_initials.add_theme_color_override("font_color", Color.from_hsv(float(absi(hash(a.source)) % 360) / 360.0, 0.45, 0.95))
	if thumbnails != null:
		thumbnails.load_into(a.thumbnail, _image, _initials)

	_add.text = tr("Vincular") if linking else tr("Agregar")
	_add.tooltip_text = (tr("Es este: lo actualiza desde %s") if linking else tr("Lo instala en el proyecto (%s)")) % a.source
	_add.pressed.connect(func() -> void: add_requested.emit(a.source))

	if not a.page_url.is_empty():
		_view.text = tr("Ver en GitHub") if a.source.begins_with("github:") else tr("Ver en el Store")
		_view.tooltip_text = a.page_url
		_view.pressed.connect(func() -> void: OS.shell_open(a.page_url))
	else:
		_drop(_view)
		_view = null


static func kind_text(kind: StoreAsset.Kind) -> String:
	match kind:
		StoreAsset.Kind.PLUGIN:
			return TranslationServer.translate("Plugin")
		StoreAsset.Kind.CONTENT:
			return TranslationServer.translate("Recursos")
	return ""


static func kind_tooltip(a: StoreAsset) -> String:
	if a.featured:
		return TranslationServer.translate("Plugin de editor: se activa en el proyecto.")
	if a.kind == StoreAsset.Kind.PLUGIN:
		return TranslationServer.translate("Trae código (un plugin, una librería o una herramienta del editor), según sus etiquetas del Store. Al instalarlo se ve si tiene un plugin de editor para activar.")
	return TranslationServer.translate("Arte, sonido u otros archivos para el proyecto, según sus etiquetas del Store. Al instalarlo se ve si trae algo para activar.")


## Hasta dos iniciales del nombre ("Phantom Camera" → "PC", "@icons" → "I").
static func initials_of(name: String) -> String:
	var out := ""
	for word in name.split(" ", false):
		for c in word:
			if c.to_upper() != c.to_lower() or c.is_valid_int():
				out += c.to_upper()
				break
		if out.length() == 2:
			break
	return out if not out.is_empty() else "?"


static func _drop(node: Control) -> void:
	node.get_parent().remove_child(node)
	node.free()
