extends RefCounted
## De dónde vienen los plugins y qué releases tienen. Todo estático y sin red: recibe lo que
## contestaron las APIs y devuelve releases con la misma forma para todas las fuentes:
## `{version, id, stable, godot_min, godot_max, url, date, notes}` (la más nueva primero); notes:
## lo que cambió, en BBCode (Store) o Markdown (GitHub).
##
## Fuentes:
## - `store:publisher/slug`: el Asset Store de Godot (store.godotengine.org). Cada release dice con
##   qué Godot anda; sus links de descarga vencen a los 10 minutos, así que se guarda el id.
## - `github:owner/repo`: los releases de un repo; el .zip adjunto que empieza con el nombre del
##   repo (si no hay, el primero), salteando demos, editores y plantillas de exportación, o el zip
##   del código. Un `gdextension-4.6` en el nombre del zip es el Godot mínimo. `github:owner/repo#prefijo` elige el .zip
##   que empieza con `prefijo-`, para un repo que publica varios plugins;
##   el plugin se llama como el prefijo.
## - `file:/ruta/al/plugin.zip` (o la ruta absoluta sola): un .zip del disco. Tiene una sola
##   "release", con la versión de su plugin.cfg; no se actualiza ni se baja en otra máquina.

const Versions := preload("versions.gd")

const STORE_API := "https://store.godotengine.org/api/v1"
const GITHUB_API := "https://api.github.com"
## `owner/repo#prefijo` que pasó a su propio repo, con las releases viejas copiadas con los mismos
## bytes: la fuente vieja se lee como la nueva y un lock viejo no se reinstala.
## shortcut: solo AnvilMcp, que salió del repo de ForgeAgent en la 0.7.0; otro repo partido se suma acá.
const MOVED := {"dannroda/godot-agent#anvil-mcp": "dannroda/anvil-mcp", "dannroda/forge-agent#anvil-mcp": "dannroda/anvil-mcp"}
## Prefijo de los zips de un repo antes de renombrarse: forge-agent (antes godot-agent) publicó
## godot-agent-harness-*.zip hasta la 0.7.0.
const OLD_ZIP_PREFIX := {"forge-agent": "godot-agent-"}
## Zips de un release que no son el plugin (LimboAI publica el demo, editores con el módulo y
## plantillas de exportación junto al de la GDExtension).
static var _not_plugin_re: RegEx = RegEx.create_from_string("(?:^|[-_.+])(?:demo|demo-project|editor|export-templates|templates|android-lib)(?:[-_.+]|$)")
static var _gdextension_godot_re: RegEx = RegEx.create_from_string("gdextension[-_]v?(\\d+\\.\\d+)")


## `{kind: "store"|"github"|"file", id: "a/b" (o la ruta), name, source}` o `{error}`. Acepta las URLs de cada sitio
## y `a/b` solo (del Store).
static func parse(text: String) -> Dictionary:
	var t := text.strip_edges()
	if t.begins_with("file:") or (t.to_lower().ends_with(".zip") and not t.contains("://")):
		return _parse_file(t.trim_prefix("file:").replace("\\", "/"))
	var asset := ""
	var hash := t.find("#")
	if hash >= 0:
		asset = t.substr(hash + 1).to_lower()
		t = t.left(hash)
		if not _valid_id("x/" + asset):
			return {"error": "invalid_source"}
	t = t.trim_suffix("/")
	var kind := "store"
	for prefix: String in ["https://store.godotengine.org/asset/", "store:"]:
		if t.begins_with(prefix):
			t = t.trim_prefix(prefix)
	for prefix: String in ["https://github.com/", "http://github.com/", "github.com/", "github:"]:
		if t.begins_with(prefix):
			kind = "github"
			t = t.trim_prefix(prefix).trim_suffix(".git")
	var parts := t.split("/", false)
	if parts.size() < 2:
		return {"error": "invalid_source"}
	var id := "%s/%s" % [parts[0], parts[1]]
	if not _valid_id(id) or (not asset.is_empty() and kind != "github"):
		return {"error": "invalid_source"}
	var moved: String = MOVED.get("%s#%s" % [id.to_lower(), asset], "") if kind == "github" else ""
	if not moved.is_empty():
		return {"kind": kind, "id": moved, "name": asset, "source": "github:" + moved}
	if not asset.is_empty():
		return {"kind": kind, "id": id, "name": asset, "asset": asset, "source": "%s:%s#%s" % [kind, id, asset]}
	return {"kind": kind, "id": id, "name": parts[1].to_lower(), "source": "%s:%s" % [kind, id]}


static func _parse_file(path: String) -> Dictionary:
	if not path.is_absolute_path() or not path.to_lower().ends_with(".zip"):
		return {"error": "invalid_source"}
	var name := path.get_file().get_basename().to_lower().replace(" ", "_").validate_filename()
	return {"kind": "file", "id": path, "name": name, "source": "file:" + path}


## `fuente@versión` -> `[fuente, versión]` (sin @, versión ""). Un .zip del disco no lleva versión.
static func split_version(spec: String) -> PackedStringArray:
	var at := spec.rfind("@")
	if at <= 0 or spec.to_lower().ends_with(".zip"):
		return PackedStringArray([spec, ""])
	return PackedStringArray([spec.left(at), spec.substr(at + 1)])


## Sin texto, los mejor puntuados (el Store no da descargas: es lo más
## parecido a "los más populares").
static func store_search_url(query: String, page: int, godot: String) -> String:
	query = query.strip_edges()
	var sort := "relevance" if not query.is_empty() else "reviews_desc"
	var url := STORE_API + "/search/query/?query=%s&require_release=true&type=0&sort=%s" % [query.to_lower().uri_encode(), sort]
	if not godot.is_empty():
		var num := Versions.godot_number(godot)
		if not num.is_empty():
			url += "&compatibility=" + num
	if page > 1:
		url += "&page=%d" % page
	return url


## La ficha de un asset del Store; su `source` es el repo que declara el autor.
static func store_asset_url(source: Dictionary) -> String:
	return STORE_API + "/assets/%s/" % source.id


## La fuente de GitHub que declara la ficha de un asset del Store ({} si no hay o no es de GitHub).
static func store_upstream(data: Variant) -> Dictionary:
	var url := _text(data.get("source")) if data is Dictionary else ""
	var parsed := parse(url) if url.contains("github.com/") else {}
	return parsed if not parsed.is_empty() and not parsed.has("error") and parsed.kind == "github" else {}


static func releases_url(source: Dictionary) -> String:
	if source.kind == "github":
		return GITHUB_API + "/repos/%s/releases?per_page=100" % source.id
	return STORE_API + "/releases/%s/" % source.id


## Las releases que contestó la API de la fuente, normalizadas.
static func releases(source: Dictionary, data: Variant) -> Array:
	if source.kind != "github":
		return store_releases(data)
	return github_releases(data, source.get("asset", ""), str(source.id).get_file().to_lower())


static func store_releases(data: Variant) -> Array:
	var result := []
	if not data is Array:
		return result
	for item: Variant in data:
		if not item is Dictionary or str(item.get("download_url", "")).is_empty():
			continue
		result.append({
			"version": str(item.get("version", "")),
			"id": str(int(item.id)) if item.get("id") is float or item.get("id") is int else _text(item.get("id")),
			"stable": bool(item.get("stable", true)),
			"godot_min": _text(item.get("min_godot_version")),
			"godot_max": _text(item.get("max_godot_version")),
			"url": str(item.download_url),
			"date": str(item.get("created", "")),
			"notes": _text(item.get("changes_bbcode")),
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Versions.compare(a.version, b.version) > 0)
	return result


## `asset`: el prefijo del .zip pedido (sin él, la release se saltea); `repo`: el nombre del repo,
## el prefijo preferido cuando no se pide ninguno.
static func github_releases(data: Variant, asset: String = "", repo: String = "") -> Array:
	var result := []
	if not data is Array:
		return result
	for item: Variant in data:
		if not item is Dictionary or bool(item.get("draft", false)):
			continue
		var zip := _zip_asset(item.get("assets"), asset, repo)
		var url: String = zip[1] if not zip.is_empty() else ""
		var found: RegExMatch = _gdextension_godot_re.search(zip[0]) if not zip.is_empty() else null
		if url.is_empty() and asset.is_empty():
			url = _text(item.get("zipball_url"))
		if url.is_empty():
			continue
		result.append({
			"version": str(item.get("tag_name", "")),
			"id": str(item.get("tag_name", "")),
			"stable": not bool(item.get("prerelease", false)),
			"godot_min": found.get_string(1) if found != null else "",
			"godot_max": "",
			"url": url,
			"date": str(item.get("published_at", "")).left(10),
			"notes": _text(item.get("body")),
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Versions.compare(a.version, b.version) > 0)
	return result


## `[nombre, link]` del .zip adjunto que empieza con `asset-` (o, sin `asset`, con el nombre del
## repo seguido de `-` o `+`, después con el prefijo viejo del repo y si no el primero), prefiriendo
## los que no son demos, editores ni plantillas; [] si no hay.
## shortcut: un release con una GDExtension por versión de Godot usa la primera; elegir por el Godot del proyecto si aparece uno.
static func _zip_asset(assets: Variant, asset: String, repo: String) -> Array:
	if not assets is Array:
		return []
	var zips := []
	var others := []
	for a: Variant in assets:
		if not a is Dictionary:
			continue
		var name := str(a.get("name", "")).to_lower()
		# update-from-*: el puente de godot-agent 0.4 para su botón Update, no se instala
		if name.ends_with(".zip") and not name.begins_with("update-from-"):
			(others if asset.is_empty() and _not_plugin_re.search(name) != null else zips).append([name, str(a.get("browser_download_url", ""))])
	if zips.is_empty():
		zips = others
	var prefixes := [asset + "-"] if not asset.is_empty() else [repo + "-", repo + "+", OLD_ZIP_PREFIX.get(repo, "")]
	for prefix: String in prefixes:
		for z: Array in zips:
			if prefix.length() > 1 and z[0].begins_with(prefix):
				return z
	return zips[0] if asset.is_empty() and not zips.is_empty() else []


## Las que andan con `godot` ("" = todas).
static func compatible(list: Array, godot: String) -> Array:
	return list.filter(func(r: Dictionary) -> bool: return Versions.godot_in_range(godot, r.godot_min, r.godot_max))


## La release a instalar: la `version` pedida (con o sin "v"), o la estable más nueva que anda con
## `godot` (o la más nueva que anda, si ninguna estable anda o con `prerelease`). {} si no hay.
static func pick(list: Array, godot: String, version: String = "", prerelease: bool = false) -> Dictionary:
	if not version.is_empty():
		for r: Dictionary in list:
			if Versions.same(r.version, version) or r.id == version:
				return r
		return {}
	var usable := compatible(list, godot)
	if not prerelease:
		for r: Dictionary in usable:
			if r.stable:
				return r
	return usable[0] if not usable.is_empty() else {}


## Cuando ninguna anda con `godot`: la más nueva que no pide un Godot posterior o, si todas lo
## piden, la más nueva de las que piden el menor. {} si `list` está vacía.
static func closest(list: Array, godot: String, prerelease: bool) -> Dictionary:
	var near := list.filter(func(r: Dictionary) -> bool: return Versions.godot_in_range(godot, r.godot_min, ""))
	if near.is_empty() and not list.is_empty():
		var lows := list.map(func(r: Dictionary) -> String: return r.godot_min)
		lows.sort_custom(func(a: String, b: String) -> bool: return Versions.compare(a, b) < 0)
		near = list.filter(func(r: Dictionary) -> bool: return Versions.same(r.godot_min, lows[0]))
	return pick(near, "", "", prerelease)


## Una del Store por su id (para reinstalar lo del lock con un link nuevo). {} si no está.
static func by_id(list: Array, id: String) -> Dictionary:
	for r: Dictionary in list:
		if r.id == id:
			return r
	return {}


## Etiquetas del Store que dicen que un asset trae código (un plugin, una librería, una
## herramienta del editor) o que es contenido (arte, sonido). El Store no lo distingue: es una
## estimación, que se confirma al instalarlo (con plugin.cfg es un plugin de editor).
const CODE_TAGS: PackedStringArray = ["tool", "tools", "tooling", "editortool", "editor", "plugin",
	"editorplugin", "addon", "importer", "import", "inspector", "dock", "leveleditor", "developertools",
	"devtool", "debug", "debugging", "productivity", "workflow", "qol", "utility", "visualeditor",
	"scripteditor", "texteditor", "gdscript", "csharp", "gdextension", "cplusplus", "rust", "script",
	"scripts", "scripting", "framework", "api", "sdk", "customnode", "node", "components",
	"statemachine", "fsm", "mcp", "aiagent", "serialization", "savesystem", "networking", "multiplayer",
	"testing", "automation", "logging", "console", "controller", "inputmanager", "localization"]
const CONTENT_TAGS: PackedStringArray = ["pixelart", "sprite", "sprites", "spritesheet", "music", "sfx",
	"soundeffects", "soundfx", "gameaudio", "ambient", "icons", "models", "props", "texture", "textures",
	"lowpoly", "16x16", "32x32", "tileset", "font", "fonts", "background", "backgrounds", "art", "graphics",
	"pbr", "characters", "character", "nature", "assetpack", "3dmodels", "2dart", "loops", "voice"]


## Si las etiquetas no alcanzan: palabras del nombre y la descripción (en inglés, como el Store).
const CODE_WORDS: PackedStringArray = ["plugin", "addon", "add-on", "editor", "tool", "library",
	"framework", "node", "script", "gdextension", "importer", "system"]
const CONTENT_WORDS: PackedStringArray = ["sprite", "spritesheet", "tileset", "texture", "music",
	"sound effect", "sfx", "3d model", "models", "icons", "font", "pixel art pack", "asset pack", "art pack"]
static var _code_words_re: RegEx = RegEx.create_from_string("\\b(?:%s)" % "|".join(CODE_WORDS))


## "plugin" (trae código), "content" (arte, sonido…) o "" (no se sabe): por las etiquetas y, si
## no alcanzan, por las palabras de `text` (nombre y descripción).
static func guess_kind(tags: PackedStringArray, text := "") -> String:
	var content := false
	for t in tags:
		if CODE_TAGS.has(t):
			return "plugin"
		if CONTENT_TAGS.has(t):
			content = true
	if content:
		return "content"
	var words := " %s " % text.to_lower()
	if _code_words_re.search(words) != null:
		return "plugin"
	for w in CONTENT_WORDS:
		if words.contains(w):
			return "content"
	return ""


## `[{source, name, publisher, description, license, score, store_url, tags, thumbnail, kind}]`
## de una búsqueda del Store. `tags`: los nombres que muestra el Store; `kind`: guess_kind.
static func store_hits(data: Variant) -> Array:
	var result := []
	var hits: Variant = data.get("hits", []) if data is Dictionary else []
	if not hits is Array:
		return result
	for hit: Variant in hits:
		var a: Variant = hit.get("asset") if hit is Dictionary else null
		if not a is Dictionary:
			continue
		var publisher: Dictionary = a.get("publisher") if a.get("publisher") is Dictionary else {}
		var id := "%s/%s" % [publisher.get("slug", ""), a.get("slug", "")]
		if not _valid_id(id):
			continue
		var tags: PackedStringArray = []
		var slugs: PackedStringArray = []
		for t: Variant in a.get("tags", []) if a.get("tags") is Array else []:
			if t is Dictionary:
				tags.append(str(t.get("display_name", t.get("slug", ""))))
				slugs.append(str(t.get("slug", "")).to_lower())
		result.append({
			"source": "store:" + id,
			"name": str(a.get("name", id)),
			"publisher": str(publisher.get("name", publisher.get("slug", ""))),
			"description": " ".join(str(a.get("description", "")).split("\n", false)).strip_edges().left(240),
			"license": _text(a.get("license_type")),
			"score": int(str(a.get("reviews_score", 0))),
			"price_cent": int(str(a.get("price_cent", 0))),
			"store_url": str(a.get("store_url", "")),
			"tags": Array(tags),
			"thumbnail": _absolute(_text(a.get("thumbnail"))),
			"kind": guess_kind(slugs, "%s %s" % [a.get("name", ""), a.get("description", "")]),
		})
	return result


static func _valid_id(id: String) -> bool:
	var parts := id.split("/", false)
	if parts.size() != 2:
		return false
	for part: String in parts:
		if not part.is_valid_filename() or part.begins_with(".") or part.contains(" "):
			return false
	return true


## str() de lo que puede venir null.
## Las URLs del Store pueden venir sin el dominio ("/static/…").
static func _absolute(url: String) -> String:
	if url.begins_with("/"):
		return STORE_API.get_slice("/api/", 0) + url
	return url


static func _text(value: Variant) -> String:
	return "" if value == null else str(value)
