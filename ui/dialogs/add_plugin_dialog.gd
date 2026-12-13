extends AcceptDialog
## Agregar un plugin al proyecto. Al abrirlo muestra sugeridos: los nuestros
## (de GitHub) y los mejor puntuados del Asset Store que andan con el Godot
## del proyecto (`plugins search` sin texto). Al buscar, los del Store que
## coinciden (y los nuestros, si coinciden). Cada tarjeta dice qué es: plugin
## de editor o recursos (arte, sonido…), estimado por las etiquetas del Store.
## También se puede escribir una fuente a mano (github:owner/repo, una URL…) o
## elegir un .zip bajado.
## No instala: emite `add_requested` y el diálogo de detalles corre
## `plugins add`. `open_for(dir)` lo muestra para el proyecto de `dir`.
## `open_for(dir, nombre)` lo abre para vincular un plugin instalado a mano:
## busca su nombre y emite `link_requested`.

signal add_requested(source: String, pin: bool)
signal link_requested(source: String, name: String)

## Los nuestros: van primero entre los sugeridos, como una tarjeta más.
const FEATURED: Array[Dictionary] = [
	{"name": "ForgeAgent", "source": "github:dannroda/godot-agent", "publisher": "dannroda",
		"description": "Corre Claude Code, Codex y otros agentes de IA dentro del editor.",
		"tags": ["IA", "Editor"], "license": "MIT",
		"url": "https://github.com/dannroda/godot-agent", "thumbnail": ""},
	# AnvilMcp sale en la misma release que ForgeAgent, en su propio zip
	{"name": "AnvilMcp", "source": "github:dannroda/godot-agent#anvil-mcp", "publisher": "dannroda",
		"description": "Servidor MCP con las herramientas del editor, para conectar cualquier agente de IA a Godot.",
		"tags": ["IA", "Editor", "MCP"], "license": "MIT",
		"url": "https://github.com/dannroda/godot-agent", "thumbnail": ""},
	{"name": "Scope Compass", "source": "github:dannroda/scope-compass", "publisher": "dannroda",
		"description": "Tareas, hitos y playtests del proyecto en archivos JSON versionados con git, con un dock en el editor y una web local.",
		"tags": ["Productividad", "Editor"], "license": "MIT",
		"url": "https://github.com/dannroda/scope-compass",
		"thumbnail": "https://raw.githubusercontent.com/dannroda/scope-compass/main/web/favicon.svg"},
]

const CARD_SCENE := preload("res://rows/store_asset_card.tscn")

var project_dir := ""
var page := 1
var pages := 0
## Lo que se está mostrando: "" son los sugeridos.
var query := ""
## El plugin instalado a mano que se está vinculando; "" es agregar.
var linking := ""
var _search_job: CliJob

@onready var thumbnails: ThumbnailLoader = %Thumbnails
@onready var _query_edit: LineEdit = %Query
@onready var _search: Button = %SearchButton
@onready var _status: Label = %SearchStatus
@onready var _results: VBoxContainer = %Results
@onready var _more: Button = %More
@onready var _source: LineEdit = %Source
@onready var _add_source: Button = %AddSource
@onready var _pin: CheckBox = %Pin
@onready var _from_zip: Button = %FromZip
@onready var _zip_dialog: FileDialog = %ZipDialog


func _ready() -> void:
	_search.pressed.connect(func() -> void: search(_query_edit.text))
	_query_edit.text_submitted.connect(func(t: String) -> void: search(t))
	# Al borrar la búsqueda, vuelven los sugeridos.
	_query_edit.text_changed.connect(func(t: String) -> void:
		if t.strip_edges().is_empty() and not query.is_empty():
			search(""))
	_more.pressed.connect(func() -> void: search(query, page + 1))
	_source.text_changed.connect(func(t: String) -> void: _add_source.disabled = t.strip_edges().is_empty())
	_source.text_submitted.connect(func(t: String) -> void:
		if not t.strip_edges().is_empty():
			_request(t.strip_edges()))
	_add_source.pressed.connect(func() -> void: _request(_source.text.strip_edges()))
	_add_source.disabled = true
	_from_zip.pressed.connect(func() -> void: _zip_dialog.popup_centered_clamped(Vector2i(760, 480)))
	_zip_dialog.file_selected.connect(func(path: String) -> void: _request(path))


func open_for(dir: String, link := "") -> void:
	var changed := dir != project_dir or link != linking or not link.is_empty()
	project_dir = dir
	linking = link
	title = tr("Agregar plugin") if link.is_empty() else tr("¿De dónde salió «%s»?") % link
	_add_source.text = tr("Agregar") if link.is_empty() else tr("Vincular")
	_pin.visible = link.is_empty()
	_from_zip.visible = link.is_empty()
	_source.text = ""
	_add_source.disabled = true
	_pin.button_pressed = false
	popup_centered_clamped(Vector2i(860, 680))
	_query_edit.grab_focus()
	if changed or _results.get_child_count() == 0:
		_query_edit.text = link
		search(link)


## Los nuestros como StoreAsset; con `text`, solo los que coinciden.
static func featured(text := "") -> Array[StoreAsset]:
	var out: Array[StoreAsset] = []
	var q := text.strip_edges().to_lower()
	for f in FEATURED:
		var a := StoreAsset.new()
		a.featured = true
		a.source = f.source
		a.name = f.name
		a.publisher = f.publisher
		a.description = TranslationServer.translate(f.description)
		a.license = f.license
		a.page_url = f.url
		a.thumbnail = f.thumbnail
		a.kind = StoreAsset.Kind.PLUGIN
		for t: String in f.tags:
			a.tags.append(TranslationServer.translate(t))
		var haystack := " ".join([a.name, a.description, a.source, " ".join(a.tags)]).to_lower()
		if q.is_empty() or haystack.contains(q):
			out.append(a)
	return out


## Busca `text` en el Store (página `p`); sin texto, los sugeridos. La página 1
## reemplaza la lista (con los nuestros que coinciden arriba), las siguientes
## se suman.
func search(text: String, p := 1) -> void:
	text = text.strip_edges()
	if project_dir.is_empty():
		return
	if _search_job != null and not _search_job.is_done():
		GmCli.cancel(_search_job)
	query = text
	_more.visible = false
	if p == 1:
		show_results(featured(text))
	_status.text = tr("Buscando «%s»…") % text if not text.is_empty() else tr("Buscando los más populares del Asset Store…")
	if not GmCli.available:
		_search.disabled = false
		_status.text = tr("No se encontró godot-manager: solo se muestran los nuestros.")
		return
	_search.disabled = true
	var job := GmCli.read(GmCommands.plugin_search(project_dir, text, p))
	job.notify_on_error = false
	_search_job = job
	await job.finished
	if not is_instance_valid(self) or job != _search_job or job.cancelled:
		return
	_search.disabled = false
	var r := GmParsePlugins.parse_plugin_search(job.stdout) if job.start_error == null else null
	if r == null or not r.ok:
		var err := r.error if r != null else GmParse.job_error(job)
		_status.text = err.message if err != null else tr("La búsqueda falló.")
		return
	page = p
	var val: Dictionary = r.value
	pages = int(val.get("pages", 1))
	show_results(val.get("assets", []), true)


## Muestra `assets` (de StoreAsset); `append` los suma a los que hay.
func show_results(assets: Array, append := false) -> void:
	if not append:
		for child in _results.get_children():
			_results.remove_child(child)
			child.queue_free()
	for a: StoreAsset in assets:
		var card: StoreAssetCard = CARD_SCENE.instantiate()
		_results.add_child(card)
		card.setup(a, not linking.is_empty(), thumbnails)
		card.add_requested.connect(_request)
	var store := 0
	for child in _results.get_children():
		if not (child as StoreAssetCard).asset.featured:
			store += 1
	if query.is_empty():
		_status.text = tr("Sugeridos: los nuestros y los mejor puntuados del Asset Store que andan con el Godot del proyecto.")
	elif _results.get_child_count() == 0:
		_status.text = tr("No hay resultados para «%s» que anden con este Godot.") % query
	else:
		_status.text = tr("Resultados para «%s»: %d") % [query, _results.get_child_count()]
	_more.visible = page < pages and store > 0


func _request(source: String) -> void:
	hide()
	if linking.is_empty():
		add_requested.emit(source, _pin.button_pressed)
	else:
		link_requested.emit(source, linking)
