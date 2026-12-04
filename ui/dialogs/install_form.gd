class_name InstallForm
extends VBoxContainer
## Opciones para instalar una versión: editor normal o Mono, símbolos de debug
## y export templates por plataforma, con la línea de comando exacta abajo. Lo
## que la release no trae (según `list-remote`) queda deshabilitado; si el CLI
## no informa, todo queda habilitado y decide el CLI.
## Lo usan el diálogo de instalación y el panel de Descargar: `fill` o
## `fill_templates` lo llenan; `changed` avisa cada cambio, y `problem()` dice
## si todavía no se puede instalar.

signal changed

const NOT_IN_RELEASE := "Esta versión no lo trae para este sistema."

## El nombre de la versión arriba (el panel de Descargar ya lo muestra).
@export var show_title := true

var options := InstallOptions.new()
var release: RemoteVersion


@onready var _version: Label = %VersionName
@onready var _normal: CheckBox = %Normal
@onready var _mono: CheckBox = %Mono
@onready var _symbols: CheckBox = %Symbols
@onready var _templates: CheckBox = %Templates
@onready var _tree: Tree = %PlatformTree
@onready var _command: Label = %Command
@onready var _size: Label = %Size
@onready var _hint: Label = %Hint


func _ready() -> void:
	%CommandLabel.toggled.connect(func(on: bool) -> void: %CommandPanel.visible = on)
	_version.visible = show_title
	var group := ButtonGroup.new()
	_normal.button_group = group
	_mono.button_group = group
	_tree.item_edited.connect(func() -> void: _on_check(_tree.get_edited()))
	_show_platforms([])
	_mono.toggled.connect(func(_on: bool) -> void: _read_ui())
	_symbols.toggled.connect(func(_on: bool) -> void: _read_ui())
	_templates.toggled.connect(func(on: bool) -> void:
		# Al activar templates arrancan todas tildadas.
		if on:
			_check_only(GmCommands.PLATFORMS)
		_read_ui())


## Lo llena para instalar `r`, con todo sin tildar. Si `default_mono` es true
## (y la release trae Mono), arranca con Mono marcada.
func fill(r: RemoteVersion, default_mono := false) -> void:
	release = r
	options = InstallOptions.new()
	options.version = r.tag
	_version.text = r.tag
	_set_install_mode(true)
	var want_mono := default_mono and r.mono
	_normal.set_pressed_no_signal(not want_mono)
	_mono.set_pressed_no_signal(want_mono)
	_symbols.set_pressed_no_signal(false)
	_templates.set_pressed_no_signal(false)
	_set_available(_mono, r.mono)
	_set_available(_symbols, r.debug_symbols)
	_show_platforms([])
	_read_ui()


## Modo templates (2.5): para una versión instalada, sin elegir edición (sale
## de la versión) y ofreciendo solo las plataformas que le faltan.
func fill_templates(v: InstalledVersion) -> void:
	release = null
	options = InstallOptions.for_templates(v)
	_version.text = v.name
	_set_install_mode(false)
	_normal.set_pressed_no_signal(not v.mono)
	_mono.set_pressed_no_signal(v.mono)
	_symbols.set_pressed_no_signal(false)
	_set_available(_symbols, true)
	_templates.set_pressed_no_signal(true)
	_show_platforms(v.template_kinds)
	_check_only(options.platforms)
	_read_ui()


## Por qué todavía no se puede instalar ("" si se puede).
func problem() -> String:
	return options.problem()


## "Instalando 4.8-beta3 (mono)", para el panel de progreso.
static func title_for(o: InstallOptions) -> String:
	var what := o.version + (" (mono)" if o.mono else "")
	if o.mode == InstallOptions.Mode.INSTALL:
		return TranslationServer.translate("Instalando %s") % what
	return TranslationServer.translate("Instalando templates de %s") % what


## En modo templates no se elige edición ni se prende/apaga "Export templates".
func _set_install_mode(install: bool) -> void:
	%EditionRow.visible = install
	_templates.visible = install
	%AvailableTitle.visible = not install
	_symbols.text = tr("Símbolos de debug") if install else tr("Símbolos de debug de los templates")


## Arma el árbol como el de TemplateList (plataforma y sus variantes), con
## solo las que faltan: las instaladas se ven (y se borran) en TemplateList.
func _show_platforms(installed: PackedStringArray) -> void:
	_tree.clear()
	var root := _tree.create_item()
	var groups := {}
	for p in GmCommands.PLATFORMS:
		if p in installed:
			continue
		var platform := p.get_slice(".", 0)
		if platform == p:
			_add(root, p)
			continue
		if not groups.has(platform):
			groups[platform] = _add(root, platform)
		_add(groups[platform], p)


func _add(parent: TreeItem, kind: String) -> TreeItem:
	var item := _tree.create_item(parent)
	item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	item.set_editable(0, true)
	item.set_text(0, kind)
	item.set_metadata(0, kind)
	return item


## Las hojas del árbol: las plataformas sin variantes y cada variante.
func _leaves() -> Array[TreeItem]:
	var out: Array[TreeItem] = []
	for item in _tree.get_root().get_children():
		if item.get_child_count() == 0:
			out.append(item)
		else:
			out.append_array(item.get_children())
	return out


## Tilda exactamente `kinds` y deja cada plataforma tildada, a medias o no.
func _check_only(kinds: PackedStringArray) -> void:
	for leaf in _leaves():
		leaf.set_checked(0, leaf.get_metadata(0) in kinds)
		leaf.propagate_check(0, false)


## Una casilla del árbol cambió (con el mouse, o desde los tests).
func _on_check(item: TreeItem) -> void:
	item.propagate_check(0, false)
	_read_ui()


## Pasa lo que hay en pantalla a `options` y actualiza lo que depende de eso.
func _read_ui() -> void:
	options.mono = _mono.button_pressed
	options.debug_symbols = _symbols.button_pressed
	# Templates mono y normales son archivos distintos: depende de la edición.
	var has_templates := release == null or (release.mono_templates if options.mono else release.templates)
	_set_available(_templates, has_templates)
	if not has_templates:
		_templates.set_pressed_no_signal(false)
	options.with_templates = _templates.button_pressed
	var chosen: PackedStringArray = []
	for leaf in _leaves():
		if leaf.is_checked(0):
			chosen.append(leaf.get_metadata(0))
	options.platforms = chosen
	_tree.visible = options.wants_templates()
	_command.text = CliJob.preview_command(options.command())
	var bytes := options.download_size(release)
	var size_fmt := tr("Descarga: %s + símbolos") if options.debug_symbols else tr("Descarga: %s")
	_size.text = size_fmt % String.humanize_size(bytes) if bytes > 0 else ""
	_size.visible = bytes > 0
	var why := options.problem()
	_hint.text = why
	_hint.visible = not why.is_empty()
	changed.emit()


static func _set_available(box: CheckBox, available: bool) -> void:
	box.disabled = not available
	box.tooltip_text = "" if available else NOT_IN_RELEASE
	if not available:
		box.set_pressed_no_signal(false)
