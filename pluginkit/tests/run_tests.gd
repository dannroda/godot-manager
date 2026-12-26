extends SceneTree
## Tests de la librería, sin red (un HTTP falso que sirve JSON y zips armados acá):
##   godot --headless --path pluginkit --script res://tests/run_tests.gd
## Sale con 0 si pasan todos.

const Versions := preload("../versions.gd")
const Sources := preload("../sources.gd")
const Installer := preload("../installer.gd")
const Lockfile := preload("../lockfile.gd")
const Http := preload("../http.gd")
const Kit := preload("../kit.gd")


## Contesta con lo que tenga cargado: `json[url]` o el zip `zips[url]` (ruta local).
class FakeHttp:
	var json := {}
	var zips := {}
	var asked := []

	func get_json(url: String) -> Dictionary:
		asked.append(url)
		if not json.has(url):
			return {"data": null, "error": "not_found", "status": 404}
		return {"data": json[url], "error": "", "status": 200}

	func download(url: String, path: String) -> Dictionary:
		asked.append(url)
		if not zips.has(url):
			return {"error": "not_found", "status": 404}
		DirAccess.copy_absolute(zips[url], path)
		return {"error": "", "status": 200}


class ScriptErrorCatcher extends Logger:
	var errors: PackedStringArray = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_SCRIPT:
			errors.append("%s (%s:%d, %s)" % [rationale if not rationale.is_empty() else code, file, line, function])


var failures := 0
var checks := 0
var current := ""
var base := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var catcher := ScriptErrorCatcher.new()
	OS.add_logger(catcher)
	base = OS.get_cache_dir().path_join("godot-plugin-kit-tests-%d" % OS.get_process_id()).replace("\\", "/")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	for method: Dictionary in get_script().get_script_method_list():
		var name: String = method.name
		if name.begins_with("test_"):
			current = name
			catcher.errors.clear()
			await call(name)
			for err_msg: String in catcher.errors:
				failures += 1
				printerr("FAIL %s: SCRIPT ERROR %s" % [current, err_msg])
	OS.remove_logger(catcher)
	_remove_tree(base)
	print("%d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func check(condition: bool, what: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL %s: %s" % [current, what])


func eq(got: Variant, want: Variant, what: String) -> void:
	check(got == want, "%s: got %s, want %s" % [what, var_to_str(got), var_to_str(want)])


# --- ayudas --------------------------------------------------------------------------------------

## Un zip con estos archivos (ruta -> texto).
func make_zip(name: String, files: Dictionary) -> String:
	var path := base.path_join(name)
	var packer := ZIPPacker.new()
	packer.open(path)
	for file: String in files:
		packer.start_file(file)
		packer.write_file(str(files[file]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	return path


func make_project(name: String) -> String:
	var dir := base.path_join(name)
	DirAccess.make_dir_recursive_absolute(dir)
	FileAccess.open(dir.path_join("project.godot"), FileAccess.WRITE).store_string("config_version=5\n")
	return dir


func write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func store_release(id: int, version: String, url: String, low: Variant = null, high: Variant = null, stable := true) -> Dictionary:
	return {"id": float(id), "version": version, "download_url": url, "min_godot_version": low,
		"max_godot_version": high, "stable": stable, "created": "2026-01-01", "size": 0.1}


## Un Store falso con el asset pub/thing en v1.0.0 (Godot 4.3+) y v2.0.0 (Godot 4.6+).
func store_kit(project: String) -> Kit:
	var http := FakeHttp.new()
	http.json[Sources.STORE_API + "/releases/pub/thing/"] = [
		store_release(2, "v2.0.0", "https://x/thing-2.zip", "4.6"),
		store_release(1, "v1.0.0", "https://x/thing-1.zip", "4.3"),
	]
	http.zips["https://x/thing-1.zip"] = make_zip("thing-1.zip", {
		"thing-1.0.0/addons/thing/plugin.cfg": "[plugin]\nversion=\"1.0.0\"\n",
		"thing-1.0.0/addons/thing/main.gd": "v1",
		"thing-1.0.0/addons/thing/old.gd": "solo en v1",
		"thing-1.0.0/README.md": "readme",
	})
	http.zips["https://x/thing-2.zip"] = make_zip("thing-2.zip", {
		"addons/thing/plugin.cfg": "[plugin]\nversion=\"2.0.0\"\n",
		"addons/thing/main.gd": "v2",
	})
	var kit := Kit.new(project, http, base.path_join("tmp"))
	kit.godot = "4.6.1"
	return kit


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for file: String in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


# --- versiones y fuentes -------------------------------------------------------------------------

func test_compare_versions() -> void:
	eq(Versions.compare("v1.2.3", "1.2.3"), 0, "con y sin v")
	eq(Versions.compare("1.10.0", "1.9.9"), 1, "numérico, no texto")
	eq(Versions.compare("1.3.0-beta.1", "1.3.0"), -1, "pre-release antes")
	eq(Versions.compare("1.2", "1.2.0"), 0, "partes que faltan son 0")
	eq(Versions.godot_number("4.8-beta3"), "4.8", "número de 4.8-beta3")
	eq(Versions.godot_number("4.5.1-stable"), "4.5.1", "número de 4.5.1-stable")


func test_godot_range() -> void:
	check(Versions.godot_in_range("4.7.2", "4.6", "4.7"), "4.7.2 entra en un máximo 4.7")
	check(not Versions.godot_in_range("4.5.1", "4.6", ""), "4.5.1 no llega a 4.6")
	check(not Versions.godot_in_range("4.8-beta3", "", "4.7"), "4.8 pasa el máximo 4.7")
	check(Versions.godot_in_range("", "9.0", ""), "sin versión de Godot no se filtra")


func test_parse_sources() -> void:
	eq(Sources.parse("store:nathanhoad/dialogue-manager").source, "store:nathanhoad/dialogue-manager", "store:")
	eq(Sources.parse("nathanhoad/dialogue-manager").kind, "store", "sin prefijo es del Store")
	eq(Sources.parse("https://store.godotengine.org/asset/a/b/").source, "store:a/b", "URL del Store")
	var gh := Sources.parse("https://github.com/dannroda/godot-agent.git")
	eq(gh.source, "github:dannroda/godot-agent", "URL de GitHub")
	eq(gh.name, "godot-agent", "nombre")
	check(Sources.parse("nada").has("error"), "sin / es inválida")
	check(Sources.parse("a/../b").has("error"), "con .. es inválida")
	eq(Sources.split_version("github:a/b@v1.2"), PackedStringArray(["github:a/b", "v1.2"]), "fuente@versión")


func test_store_search() -> void:
	check(Sources.store_search_url("Dialogue ", 1, "").contains("query=dialogue&"), "texto en minúsculas")
	check(Sources.store_search_url("x", 1, "").contains("sort=relevance"), "con texto, por relevancia")
	check(Sources.store_search_url("", 2, "4.6.1").contains("sort=reviews_desc"), "sin texto, los mejor puntuados")
	check(Sources.store_search_url("", 2, "4.6.1").ends_with("&compatibility=4.6.1&page=2"), "Godot y página")
	var hits := Sources.store_hits({"hits": [
		{"asset": {"name": "Cam", "slug": "cam", "publisher": {"slug": "pub"}, "thumbnail": "https://x/t.webp",
			"tags": [{"slug": "3d", "display_name": "3D"}, {"slug": "tool", "display_name": "Tool"}]}},
		{"asset": {"name": "Sprites", "slug": "spr", "publisher": {"slug": "pub"}, "thumbnail": "/static/a.png",
			"tags": [{"slug": "2d", "display_name": "2D"}, {"slug": "pixelart", "display_name": "Pixel Art"}]}},
		{"asset": {"name": "Agua", "slug": "agua", "publisher": {"slug": "pub"}, "tags": []}},
	]})
	eq(hits.size(), 3, "los tres")
	eq(hits[0].tags, ["3D", "Tool"], "etiquetas con el nombre del Store")
	eq(hits[0].kind, "plugin", "con tool: trae código")
	eq(hits[1].kind, "content", "pixel art sin código: contenido")
	eq(hits[2].kind, "", "sin etiquetas: no se sabe")
	eq(hits[1].thumbnail, "https://store.godotengine.org/static/a.png", "miniatura con el dominio")
	eq(hits[2].thumbnail, "", "sin miniatura")
	eq(Sources.guess_kind(PackedStringArray(["pixelart", "importer"])), "plugin", "código gana")
	eq(Sources.guess_kind(PackedStringArray(["2d"]), "Open Duelyst Animated Sprites Spritesheets from the repo"), "content", "sin etiquetas claras: por las palabras")
	eq(Sources.guess_kind(PackedStringArray(["3d", "camera"]), "Phantom Camera A Camera addon for Godot 4"), "plugin", "addon en la descripción")
	eq(Sources.guess_kind(PackedStringArray(["2d"]), "Notebook of nodes"), "plugin", "palabra al principio: node(s)")
	eq(Sources.guess_kind(PackedStringArray(), "Agua"), "", "nada")


func test_pick_release() -> void:
	var list := Sources.store_releases([
		store_release(3, "v3.0.0-beta", "u3", "4.6", null, false),
		store_release(2, "v2.0.0", "u2", "4.6"),
		store_release(1, "v1.0.0", "u1", "4.3", "4.5"),
	])
	eq(list[1].id, "2", "id como texto")
	eq(Sources.pick(list, "4.6.1").version, "v2.0.0", "estable más nueva que anda")
	eq(Sources.pick(list, "4.6.1", "", true).version, "v3.0.0-beta", "con pre-releases")
	eq(Sources.pick(list, "4.4").version, "v1.0.0", "la que anda con 4.4")
	check(Sources.pick(list, "4.2").is_empty(), "ninguna anda con 4.2")
	eq(Sources.pick(list, "4.2", "1.0.0").version, "v1.0.0", "la pedida aunque no ande")
	var only_pre := Sources.store_releases([store_release(5, "v0.2.0-rc", "u", null, null, false)])
	eq(Sources.pick(only_pre, "4.6").version, "v0.2.0-rc", "sin estables, la pre-release")


func test_github_releases() -> void:
	var list := Sources.github_releases([
		{"tag_name": "v0.1.9", "prerelease": false, "assets": [{"name": "x.zip", "browser_download_url": "z9"}]},
		{"tag_name": "v0.1.10", "prerelease": true, "assets": [], "zipball_url": "zb10"},
		{"tag_name": "v0.2.0", "draft": true, "assets": [{"name": "x.zip", "browser_download_url": "z"}]},
	])
	eq(list.size(), 2, "sin borradores")
	eq(list[0].version, "v0.1.10", "ordenadas por versión")
	eq(list[0].url, "zb10", "sin .zip adjunto, el del código")
	check(not list[0].stable, "pre-release")


func test_github_asset_prefix() -> void:
	var anvil := Sources.parse("github:test/godot-agent#anvil-mcp")
	eq(anvil.name, "anvil-mcp", "con #prefijo se llama como el prefijo")
	eq(anvil.source, "github:test/godot-agent#anvil-mcp", "la fuente guarda el prefijo")
	eq(Sources.split_version("github:test/godot-agent#anvil-mcp@v0.5.0")[1], "v0.5.0", "con @versión")
	check(Sources.parse("store:a/b#x").has("error"), "#prefijo solo en GitHub")
	check(Sources.parse("github:a/b#").has("error"), "prefijo vacío")
	check(Sources.parse("github:a/b#../x").has("error"), "prefijo con /")
	# el orden en que GitHub los lista: el de anvil primero
	var assets := [
		{"name": "anvil-mcp-v0.5.0.zip", "browser_download_url": "anvil"},
		{"name": "godot-agent-harness-v0.5.0.zip", "browser_download_url": "harness"},
		{"name": "update-from-0.4-v0.5.0.zip", "browser_download_url": "bridge"},
	]
	var data := [{"tag_name": "v0.5.0", "assets": assets, "zipball_url": "code"}]
	eq(Sources.releases(Sources.parse("github:test/godot-agent"), data)[0].url, "harness", "sin prefijo, el que empieza con el nombre del repo")
	eq(Sources.releases(anvil, data)[0].url, "anvil", "con prefijo, el suyo")
	eq(Sources.github_releases(data, "nada").size(), 0, "sin el zip pedido no hay release")
	eq(Sources.github_releases([{"tag_name": "v1", "assets": [assets[2]], "zipball_url": "code"}])[0].url, "code", "update-from-* no se instala nunca")


func test_github_zip_skips_demo_and_editors() -> void:
	# los adjuntos de LimboAI v1.9.0, en el orden de GitHub
	var names := ["limboai+v1.9.0.demo-project.zip", "limboai+v1.9.0.gdextension-4.8.zip",
		"limboai+v1.9.0.godot-4.8.android-lib.zip", "limboai+v1.9.0.godot-4.8.dotnet.editor.linux.x86_64.zip",
		"limboai+v1.9.0.godot-4.8.editor.windows.x86_64.zip", "limboai+v1.9.0.godot-4.8.export-templates.zip"]
	var assets := names.map(func(n: String) -> Dictionary: return {"name": n, "browser_download_url": n})
	var list := Sources.releases(Sources.parse("github:limbonaut/limboai"), [{"tag_name": "v1.9.0", "assets": assets}])
	eq(list[0].url, "limboai+v1.9.0.gdextension-4.8.zip", "el de la GDExtension, no el demo ni un editor")
	eq(list[0].godot_min, "4.8", "gdextension-4.8 pide Godot 4.8")
	var only_editor := Sources.github_releases([{"tag_name": "v1", "assets": [{"name": "my-editor-tools.zip", "browser_download_url": "e"}]}])
	eq(only_editor[0].url, "e", "si todos parecen editores, uno igual")


func test_outdated_upstream_and_switch() -> void:
	var project := make_project("upstream")
	var kit := store_kit(project)
	kit.godot = "4.6"
	await kit.add("pub/thing")
	var report: Dictionary = await kit.outdated()
	eq(report.plugins[0].upstream, {}, "sin ficha del Store, nada")
	var http: FakeHttp = kit.http
	http.json[Sources.STORE_API + "/assets/pub/thing/"] = {"source": "https://github.com/pub/thing"}
	http.json[Sources.GITHUB_API + "/repos/pub/thing/releases?per_page=100"] = [
		{"tag_name": "v3.0.0", "assets": [{"name": "thing+v3.0.0.gdextension-4.6.zip", "browser_download_url": "https://x/thing-3.zip"},
			{"name": "thing+v3.0.0.demo-project.zip", "browser_download_url": "demo"}]},
		{"tag_name": "v4.0.0", "assets": [{"name": "thing+v4.0.0.gdextension-4.9.zip", "browser_download_url": "https://x/thing-4.zip"}]},
	]
	report = await kit.outdated()
	var up: Dictionary = report.plugins[0].upstream
	eq(up.source, "github:pub/thing", "el repo de la ficha")
	eq(up.version, "v4.0.0", "la más nueva de GitHub")
	check(not up.compatible, "v4 pide Godot 4.9")
	http.zips["https://x/thing-3.zip"] = make_zip("thing-3.zip", {"addons/thing/plugin.cfg": "[plugin]\nversion=\"3.0.0\"\n", "addons/thing/main.gd": "v3"})
	eq((await kit.add("github:pub/thing")).get("error", ""), "name_taken", "sin nombre no pisa el del Store")
	var switched: Dictionary = await kit.add("github:pub/thing", "thing")
	eq(switched.get("version", ""), "v3.0.0", "la más nueva de GitHub que anda con 4.6")
	eq(Lockfile.read_manifest(project).thing.source, "github:pub/thing", "plugins.json con la fuente nueva")
	eq(read(project.path_join("addons/thing/main.gd")), "v3", "instalada encima")


# --- instalación ---------------------------------------------------------------------------------

func test_plan_strips_root_and_keeps_addons() -> void:
	var project := make_project("plan")
	var zip := make_zip("plan.zip", {"x-1/addons/x/plugin.cfg": "cfg", "x-1/addons/x/a.gd": "a", "x-1/demo/scene.tscn": "demo"})
	var p := Installer.plan(zip, project)
	eq(p.files.map(func(f: Dictionary) -> String: return f.path), ["addons/x/plugin.cfg", "addons/x/a.gd"], "solo addons/, sin la raíz")
	eq(p.skipped, ["demo/scene.tscn"], "lo de afuera queda")
	eq(p.folders, ["addons/x"], "carpetas")
	eq(p.plugins, ["addons/x/plugin.cfg"], "plugin.cfg")


func test_plan_without_addons_keeps_paths() -> void:
	var project := make_project("pack")
	var zip := make_zip("pack.zip", {"Loops/a.wav": "a", "Loops/Retro/b.wav": "b", "Sprites/hero.tres": "res://Sprites/hero.png", "LICENCE.pdf": "l"})
	var p := Installer.plan(zip, project)
	eq(p.files.size(), 4, "todo, con las rutas del zip (como Godot: no se rompen sus res://)")
	eq(p.folders, ["Loops", "Sprites"], "carpetas de primer nivel, para la lista y para desinstalar")
	eq(p.skipped, [], "nada afuera")


func test_plan_skips_unsafe_paths() -> void:
	var zip := make_zip("unsafe.zip", {"addons/x/../../evil.gd": "x", "addons/x/ok.gd": "ok", "C:/evil.gd": "x"})
	var p := Installer.plan(zip, make_project("unsafe"))
	eq(p.files.map(func(f: Dictionary) -> String: return f.path), ["addons/x/ok.gd"], "sin rutas que salen del proyecto")


func test_plan_conflicts() -> void:
	var project := make_project("conflicts")
	var zip := make_zip("c.zip", {"addons/x/same.gd": "igual", "addons/x/other.gd": "nuevo", "addons/x/mine.gd": "nuevo", "addons/x/theirs.gd": "nuevo"})
	write(project.path_join("addons/x/same.gd"), "igual")
	write(project.path_join("addons/x/other.gd"), "de alguien")
	write(project.path_join("addons/x/mine.gd"), "tocado a mano")
	write(project.path_join("addons/x/theirs.gd"), "de y")
	write(project.path_join("addons/x/gone.gd"), "ya no viene")
	var entry := {"files": {"addons/x/mine.gd": Installer.sha256_bytes("original".to_utf8_buffer()),
		"addons/x/gone.gd": Installer.sha256_bytes("ya no viene".to_utf8_buffer())}}
	var p := Installer.plan(zip, project, entry, {"addons/x/theirs.gd": "y"})
	var reasons := {}
	for c: Dictionary in p.conflicts:
		reasons[c.path] = c.reason
	eq(reasons, {"addons/x/other.gd": "exists", "addons/x/mine.gd": "modified", "addons/x/theirs.gd": "owned"}, "conflictos")
	check(not p.files[0].write, "el idéntico se adopta sin escribir")
	eq(p.stale, ["addons/x/gone.gd"], "lo que la versión nueva no trae")


# --- operaciones ---------------------------------------------------------------------------------

func test_add_picks_compatible_and_writes_lock() -> void:
	var project := make_project("add")
	var kit := store_kit(project)
	kit.godot = "4.5"
	var done: Dictionary = await kit.add("pub/thing")
	eq(done.get("error", ""), "", "sin error")
	eq(done.version, "v1.0.0", "la que anda con 4.5")
	eq(read(project.path_join("addons/thing/main.gd")), "v1", "instalado")
	check(not FileAccess.file_exists(project.path_join("README.md")), "sin lo de afuera de addons/")
	var lock := Lockfile.read_lock(project)
	eq(lock.thing.release, "1", "id de la release")
	eq(lock.thing.godot_min, "4.3", "rango de Godot")
	check(not lock.thing.has("url"), "sin el link que vence")
	eq(Lockfile.read_manifest(project), {"thing": {"source": "store:pub/thing"}}, "plugins.json")


func test_add_pinned_and_incompatible() -> void:
	var project := make_project("pinned")
	var kit := store_kit(project)
	kit.godot = "4.5"
	var refused: Dictionary = await kit.add("pub/thing@2.0.0")
	eq(refused.get("error", ""), "incompatible", "2.0.0 pide 4.6")
	kit.godot = "4.6"
	var done: Dictionary = await kit.add("pub/thing@1.0.0")
	eq(done.version, "v1.0.0", "la pedida")
	eq(Lockfile.read_manifest(project).thing.get("version"), "v1.0.0", "queda fijada")
	var up: Dictionary = await kit.update()
	eq(up.skipped[0].reason, "pinned", "fijada no se actualiza")


func test_add_unverified_installs_closest() -> void:
	var kit := store_kit(make_project("old"))
	kit.godot = "4.2"
	var done: Dictionary = await kit.add("pub/thing")
	eq(done.get("version", ""), "v1.0.0", "ninguna está verificada con 4.2: la que pide el Godot más bajo")
	check(done.get("unverified", false), "avisa")
	kit.godot = "4.6"
	check(not (await kit.update()).updated[0].unverified, "una verificada no avisa")
	kit = store_kit(make_project("newer"))
	kit.godot = "4.8"
	kit.http.json[Sources.STORE_API + "/releases/pub/thing/"] = [
		store_release(3, "v3.0.0-beta", "https://x/thing-3.zip", "4.6", "4.7", false),
		store_release(2, "v2.0.0", "https://x/thing-2.zip", "4.6", "4.7"),
		store_release(1, "v1.0.0", "https://x/thing-1.zip", "4.3", "4.5"),
	]
	eq((await kit.add("pub/thing")).get("version", ""), "v2.0.0", "verificadas hasta 4.7: la estable más nueva")
	kit = store_kit(make_project("empty"))
	kit.http.json[Sources.STORE_API + "/releases/pub/thing/"] = []
	eq((await kit.add("pub/thing")).get("error", ""), "no_release", "sin releases no hay qué instalar")


func store_page(slugs: Array) -> Dictionary:
	return {"count": 30, "hits": slugs.map(func(s: String) -> Dictionary: return {"asset": {"slug": s, "publisher": {"slug": "pub"}}})}


func test_search_marks_unverified() -> void:
	var http := FakeHttp.new()
	var kit := Kit.new(make_project("search"), http, base.path_join("tmp"))
	http.json[Sources.store_search_url("x", 1, "")] = store_page(["a", "b", "c", "d"])
	http.json[Sources.store_search_url("x", 2, "")] = store_page(["e", "f", "g", "h"])
	http.json[Sources.store_search_url("x", 3, "")] = store_page(["i", "j"])
	http.json[Sources.store_search_url("x", 1, "4.8")] = store_page(["a", "c", "d", "e"])
	http.json[Sources.store_search_url("x", 2, "4.8")] = store_page(["g", "h", "i"])
	http.json[Sources.store_search_url("x", 3, "4.8")] = store_page([])
	var unverified := func(page: int) -> Array:
		var found: Dictionary = await kit.search("x", page)
		return found.assets.filter(func(a: Dictionary) -> bool: return a.unverified).map(func(a: Dictionary) -> String: return a.source)
	kit.godot = "4.8"
	eq(await unverified.call(1), ["store:pub/b"], "la que no está en la filtrada")
	eq(await unverified.call(2), ["store:pub/f"], "e quedó en la página anterior de la filtrada")
	http.asked.clear()
	eq(await unverified.call(3), ["store:pub/j"], "i está en la 2")
	eq(http.asked.size(), 3, "no sigue hasta la 1: la 2 ya empieza antes")
	kit.godot = ""
	eq(await unverified.call(1), [], "sin saber el Godot no marca nada")
	kit.godot = "4.9"
	eq((await kit.search("x")).get("error", ""), "not_found", "si no se puede saber, falla en vez de adivinar")


func test_outdated_and_update() -> void:
	var project := make_project("update")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	var report: Dictionary = await kit.outdated()
	check(not report.plugins[0].newer, "con 4.5 no hay una nueva que ande")
	eq(report.plugins[0].blocked.version, "v2.0.0", "la que no anda")
	kit.godot = "4.6"
	report = await kit.outdated()
	check(report.plugins[0].newer, "con 4.6 sí")
	var up: Dictionary = await kit.update()
	eq(up.updated[0].from, "v1.0.0", "desde")
	eq(up.updated[0].version, "v2.0.0", "hasta")
	eq(read(project.path_join("addons/thing/main.gd")), "v2", "reemplazado")
	check(not FileAccess.file_exists(project.path_join("addons/thing/old.gd")), "borra lo que ya no viene")


func test_update_refuses_local_changes() -> void:
	var project := make_project("modified")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	write(project.path_join("addons/thing/main.gd"), "cambio mío")
	kit.godot = "4.6"
	var refused: Dictionary = await kit.update()
	eq(refused.get("error", ""), "conflicts", "no pisa lo cambiado")
	eq(read(project.path_join("addons/thing/main.gd")), "cambio mío", "sin tocar")
	kit.force = true
	var done: Dictionary = await kit.update()
	eq(done.updated[0].overwritten.size(), 1, "con force, avisa lo que pisó")


func test_update_dry_run_and_rollback() -> void:
	var project := make_project("rollback")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	write(project.path_join("addons/thing/old.gd.uid"), "uid://old")
	kit.http.zips["https://x/thing-2.zip"] = make_zip("thing-2b.zip", {
		"addons/thing/plugin.cfg": "[plugin]\nversion=\"2.0.0\"\n", "addons/thing/main.gd": "v2", "addons/thing/sub/new.gd": "nuevo"})
	kit.godot = "4.6"
	kit.dry_run = true
	var preview: Dictionary = await kit.update()
	var p: Dictionary = preview.updated[0]
	eq([p.from, p.version], ["v1.0.0", "v2.0.0"], "de qué a qué")
	eq(p.changed, ["addons/thing/plugin.cfg", "addons/thing/main.gd"], "lo que cambia")
	eq(p.removed, ["addons/thing/old.gd"], "lo que se borra")
	eq(p.added, ["addons/thing/sub/new.gd"], "lo nuevo")
	eq(read(project.path_join("addons/thing/main.gd")), "v1", "dry_run no toca nada")
	eq(Lockfile.read_backup(project, "thing"), {}, "ni guarda copia")
	kit.dry_run = false
	await kit.update()
	eq(read(project.path_join("addons/thing/main.gd")), "v2", "actualizado")
	check(not Lockfile.read_backup(project, "thing").is_empty(), "guardó lo de v1")
	var back: Dictionary = kit.rollback("thing")
	eq(back.rolled_back[0].version, "v1.0.0", "vuelve a v1")
	eq(read(project.path_join("addons/thing/main.gd")), "v1", "main.gd de v1")
	eq(read(project.path_join("addons/thing/old.gd")), "solo en v1", "vuelve lo que v2 borró")
	eq(read(project.path_join("addons/thing/old.gd.uid")), "uid://old", "con su .uid")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/thing/sub")), "borra lo que trajo v2, sin carpetas vacías")
	eq(Lockfile.read_lock(project).thing.version, "v1.0.0", "el lock como estaba")
	eq(Installer.check(project, Lockfile.read_lock(project).thing), {"modified": [], "missing": []}, "los archivos son los del lock")
	eq(kit.rollback("thing").get("error", ""), "no_backup", "una sola vez")


func test_failed_apply_restores_and_keeps_no_backup() -> void:
	var project := make_project("apply_fails")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	# Una carpeta donde la v2 trae un archivo: el rename falla después de haber pisado main.gd.
	write(project.path_join("addons/thing/zz/keep.txt"), "x")
	kit.http.zips["https://x/thing-2.zip"] = make_zip("thing-2c.zip", {"addons/thing/main.gd": "v2", "addons/thing/zz": "choca"})
	kit.godot = "4.6"
	var failed: Dictionary = await kit.update()
	eq(failed.get("error", ""), "write_failed", "falla a mitad de camino")
	eq(failed.details.restored, true, "y vuelve")
	eq(read(project.path_join("addons/thing/main.gd")), "v1", "main.gd como estaba")
	eq(read(project.path_join("addons/thing/old.gd")), "solo en v1", "nada borrado")
	eq(Lockfile.read_lock(project).thing.version, "v1.0.0", "el lock no cambió")
	eq(Lockfile.read_backup(project, "thing"), {}, "no queda nada para deshacer")
	check(not DirAccess.dir_exists_absolute(Lockfile.backup_dir(project, "thing~apply")), "ni la copia de trabajo")


func test_rollback_preview_clean_conflicts_cache_and_notes() -> void:
	var project := make_project("extras")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	write(project.path_join("addons/thing/extra.txt"), "de una instalación a mano")
	write(project.path_join("addons/thing/main.gd.uid"), "uid://editor")
	kit.dry_run = true
	eq(kit.clean("thing").files, ["addons/thing/extra.txt"], "lo que no es del plugin (el .uid del editor sí)")
	check(FileAccess.file_exists(project.path_join("addons/thing/extra.txt")), "dry_run no borra")
	kit.dry_run = false
	kit.clean("thing")
	check(not FileAccess.file_exists(project.path_join("addons/thing/extra.txt")), "clean borra")
	check(FileAccess.file_exists(project.path_join("addons/thing/main.gd.uid")), "y deja el .uid")
	eq(kit.clean("nada").get("error", ""), "not_installed", "uno que no está")
	# Vista previa con un conflicto: lo muestra en vez de cortar, y deja el zip en la caché.
	write(project.path_join("addons/thing/main.gd"), "cambio mío")
	kit.godot = "4.6"
	kit.dry_run = true
	kit.cache_dir = base.path_join("cache_extras")
	var preview: Dictionary = await kit.update()
	eq(preview.updated[0].overwritten.map(func(c: Dictionary) -> String: return c.reason), ["modified"], "el conflicto se ve")
	eq(preview.updated[0].notes, "", "sin notas en el Store falso")
	eq(DirAccess.get_files_at(kit.cache_dir).size(), 1, "zip guardado")
	# Al confirmar no se baja de nuevo: el falso ya no lo tiene.
	kit.http.zips.erase("https://x/thing-2.zip")
	kit.dry_run = false
	kit.force = true
	var done: Dictionary = await kit.update()
	eq(done.updated[0].version, "v2.0.0", "sale de la caché")
	eq(DirAccess.get_files_at(kit.cache_dir).size(), 0, "y se borra al instalar")
	kit.force = false
	write(project.path_join("addons/thing/main.gd"), "toqué la v2")
	kit.dry_run = true
	var back: Dictionary = kit.rollback("thing")
	eq(back.rolled_back[0].modified, ["addons/thing/main.gd"], "avisa lo cambiado a mano que se pierde")
	eq(read(project.path_join("addons/thing/main.gd")), "toqué la v2", "dry_run no toca nada")
	kit.dry_run = false
	kit.rollback("thing")
	eq(read(project.path_join("addons/thing/main.gd")), "cambio mío", "vuelve lo de antes de actualizar")
	var notes := Sources.store_releases([{"id": 1, "version": "1", "download_url": "u", "changes_bbcode": "[b]x[/b]"}])
	eq(notes[0].notes, "[b]x[/b]", "notas del Store")
	eq(Sources.github_releases([{"tag_name": "v1", "zipball_url": "u", "body": "- y"}])[0].notes, "- y", "notas de GitHub")


func test_install_from_lock() -> void:
	var project := make_project("install")
	var kit := store_kit(project)
	kit.godot = "4.5"
	await kit.add("pub/thing")
	var ok: Dictionary = await kit.install()
	eq(ok.ok, ["thing"], "ya estaba")
	_remove_tree(project.path_join("addons"))
	kit.godot = "4.6"  # el lock manda, aunque ahora ande una más nueva
	var done: Dictionary = await kit.install()
	eq(done.installed[0].version, "v1.0.0", "la del lock")
	var lock := Lockfile.read_lock(project)
	lock.thing.sha256 = "0".repeat(64)
	Lockfile.write_lock(project, lock)
	_remove_tree(project.path_join("addons"))
	var refused: Dictionary = await kit.install()
	eq(refused.get("error", ""), "checksum_mismatch", "el zip no es el del lock")


func test_pin_unpin_remove() -> void:
	var project := make_project("pin")
	var kit := store_kit(project)
	await kit.add("pub/thing")
	var pinned: Dictionary = await kit.pin("thing", "1.0.0")
	eq(pinned.version, "v1.0.0", "fija otra versión y la instala")
	eq(read(project.path_join("addons/thing/main.gd")), "v1", "instalada")
	var loose: Dictionary = kit.unpin("thing")
	eq(loose.was, "v1.0.0", "soltada")
	check(not Lockfile.read_manifest(project).thing.has("version"), "sin versión")
	write(project.path_join("addons/thing/main.gd.uid"), "uid://abc")
	var gone: Dictionary = kit.remove("thing")
	eq(gone.plugins, ["addons/thing/plugin.cfg"], "plugin.cfg para desactivar")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/thing")), "carpeta borrada, con lo que generó el editor")
	eq(Lockfile.read_manifest(project), {}, "fuera de plugins.json")
	check(not FileAccess.file_exists(project.path_join(Lockfile.LOCK)), "sin lock vacío")


func test_local_zip() -> void:
	var file := Sources.parse("C:\\Bajadas\\My Plugin.zip")
	eq(file.source, "file:C:/Bajadas/My Plugin.zip", "ruta de Windows")
	eq(file.name, "my_plugin", "nombre del archivo")
	check(Sources.parse("file:relativo.zip").has("error"), "ruta relativa: inválida")
	check(Sources.parse("https://x/a/b.zip").get("kind", "") != "file", "una URL no es un archivo")
	eq(Sources.split_version("/x/p@2.zip"), PackedStringArray(["/x/p@2.zip", ""]), "el @ de un zip no es versión")
	var project := make_project("local")
	var zip := make_zip("Local Thing.zip", {
		"thing/addons/thing/plugin.cfg": "[plugin]\nversion=\"1.4\"\n",
		"thing/addons/thing/main.gd": "local",
	})
	var kit := Kit.new(project, FakeHttp.new(), base.path_join("tmp"))
	kit.godot = "4.6.1"
	var done: Dictionary = await kit.add(zip)
	eq(done.get("error", ""), "", "sin error")
	eq(done.version, "1.4", "versión del plugin.cfg")
	eq(read(project.path_join("addons/thing/main.gd")), "local", "instalado")
	check(FileAccess.file_exists(zip), "el zip del usuario sigue ahí")
	eq(Lockfile.read_manifest(project).local_thing.source, "file:" + zip, "en plugins.json")
	eq((await kit.outdated()).plugins, [], "no se busca si hay nuevas")
	eq((await kit.update()).skipped[0].reason, "latest", "ni se actualiza")
	DirAccess.remove_absolute(zip)
	eq((await kit.install()).ok, ["local_thing"], "instalado: no hace falta el zip")
	eq(kit.remove("local_thing").plugins, ["addons/thing/plugin.cfg"], "se quita como los demás")
	eq((await kit.add(zip)).get("error", ""), "not_found", "sin el zip")


func test_presets() -> void:
	var project := make_project("preset")
	var kit := store_kit(project)
	var preset := base.path_join("presets/base.json")
	var made: Dictionary = kit.preset_add(preset, PackedStringArray(["pub/thing@1.0.0", "github:me/tool"]))
	eq(made.added, ["thing", "tool"], "agregados")
	eq(Lockfile.read_plugins(preset).thing, {"source": "store:pub/thing", "version": "1.0.0"}, "con @versión queda fijado")
	check(kit.preset_add(preset, PackedStringArray(["nada"])).has("error"), "fuente inválida")
	kit.preset_add(preset, PackedStringArray([]))
	var only_thing := base.path_join("presets/thing.json")
	kit.preset_add(only_thing, PackedStringArray(["pub/thing@1.0.0"]))
	Lockfile.write_manifest(project, {"mine": {"source": "store:me/mine"}})
	var applied: Dictionary = await kit.apply(only_thing)
	# mine no está en el Store falso: install falla en él, pero el preset ya quedó anotado
	eq(applied.get("error", ""), "not_found", "lo que falta de antes también se instala")
	eq(Lockfile.read_manifest(project).keys().size(), 2, "sumado al plugins.json que había")
	Lockfile.write_manifest(project, {})
	applied = await kit.apply(only_thing)
	eq(applied.added, ["thing"], "agregado")
	eq(applied.installed[0].version, "v1.0.0", "en la versión del preset")
	applied = await kit.apply(only_thing)
	eq(applied.kept, ["thing"], "la segunda vez ya estaba")
	eq(applied.ok, ["thing"], "y no se reinstala")
	Lockfile.write_manifest(project, {"thing": {"source": "github:otro/thing"}})
	eq((await kit.apply(only_thing)).get("error", ""), "name_taken", "mismo nombre, otra fuente")
	eq((await kit.apply(base.path_join("no-existe.json"))).get("error", ""), "bad_preset", "preset que no existe")


## godot-agent 0.5: dos plugins en la misma release que traen los dos addons/forge_anvil_common.
func agent_kit(project: String) -> Kit:
	var http := FakeHttp.new()
	var list := []
	for v: String in ["0.5.0", "0.5.1"]:
		var common := {"addons/forge_anvil_common/version.cfg": "[plugin]\nversion=\"%s\"\n" % v}
		var harness := common.duplicate()
		harness["addons/forge_agent/plugin.cfg"] = "[plugin]\nversion=\"%s\"\n" % v
		var anvil := common.duplicate()
		anvil["addons/anvil_mcp/plugin.cfg"] = "[plugin]\nversion=\"%s\"\n" % v
		http.zips["https://gh/h-" + v] = make_zip("h-%s.zip" % v, harness)
		http.zips["https://gh/a-" + v] = make_zip("a-%s.zip" % v, anvil)
		list.append({"tag_name": "v" + v, "assets": [
			{"name": "anvil-mcp-v%s.zip" % v, "browser_download_url": "https://gh/a-" + v},
			{"name": "godot-agent-harness-v%s.zip" % v, "browser_download_url": "https://gh/h-" + v},
		]})
	http.json[Sources.GITHUB_API + "/repos/test/godot-agent/releases?per_page=100"] = list
	return Kit.new(project, http, base.path_join("tmp"))


func test_shared_folder_moves_together() -> void:
	var project := make_project("agent")
	var kit := agent_kit(project)
	var common := project.path_join("addons/forge_anvil_common/version.cfg")
	eq((await kit.add("github:test/godot-agent@v0.5.0")).plugins, ["addons/forge_agent/plugin.cfg"], "ForgeAgent")
	var anvil: Dictionary = await kit.add("github:test/godot-agent#anvil-mcp@v0.5.0")
	eq(anvil.plugins, ["addons/anvil_mcp/plugin.cfg"], "AnvilMcp, sin conflicto por la carpeta común")
	eq(Lockfile.partners(Lockfile.read_lock(project), "anvil-mcp"), ["godot-agent"], "comparten archivos")
	eq((await kit.add("github:test/godot-agent#anvil-mcp@v0.5.1")).get("error", ""), "mixed_versions", "no se mezclan versiones")
	kit.unpin("godot-agent")
	var up: Dictionary = await kit.update(PackedStringArray(["godot-agent"]))
	eq(up.updated, [], "el otro está fijado: ninguno se actualiza")
	eq(up.skipped.filter(func(s: Dictionary) -> bool: return s.reason == "shared").map(func(s: Dictionary) -> String: return s.name), ["godot-agent"], "dice por qué")
	kit.unpin("anvil-mcp")
	up = await kit.update(PackedStringArray(["godot-agent"]))
	eq(up.updated.map(func(d: Dictionary) -> String: return d.version), ["v0.5.1", "v0.5.1"], "los dos juntos")
	check(read(common).contains("0.5.1"), "carpeta común nueva")
	eq(kit.remove("anvil-mcp").left, [], "lo que queda es del otro: sin aviso")
	check(FileAccess.file_exists(common), "sacar uno deja lo que usa el otro")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/anvil_mcp")), "y borra lo suyo")
	kit.remove("godot-agent")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/forge_anvil_common")), "sin ninguno, se borra")


## ludum-60: AnvilMcp (solo en la pre-release 0.5.0) primero; ForgeAgent tiene una 0.4.2 estable
## con el layout viejo, que no se puede mezclar.
func test_same_repo_same_tag() -> void:
	var project := make_project("same-tag")
	var kit := agent_kit(project)
	var url := Sources.GITHUB_API + "/repos/test/godot-agent/releases?per_page=100"
	var list: Array = kit.http.json[url]
	for r: Dictionary in list:
		r["prerelease"] = true
	kit.http.zips["https://gh/old"] = make_zip("old.zip", {"addons/godot_agent/plugin.cfg": "[plugin]\nversion=\"0.4.2\"\n"})
	list.append({"tag_name": "v0.4.2", "prerelease": false, "assets": [{"name": "godot-agent-harness-v0.4.2.zip", "browser_download_url": "https://gh/old"}]})
	eq((await kit.add("github:test/godot-agent#anvil-mcp@v0.5.0")).version, "v0.5.0", "AnvilMcp")
	var forge: Dictionary = await kit.add("github:test/godot-agent")
	eq(forge.get("version", ""), "v0.5.0", "ForgeAgent sale del mismo tag, no de la estable")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/godot_agent")), "sin el layout viejo")
	eq((await kit.pin("godot-agent", "v0.4.2")).get("error", ""), "mixed_versions", "otro tag no")
	kit.remove("godot-agent")
	Lockfile.write_manifest(project, {"anvil-mcp": Lockfile.read_manifest(project)["anvil-mcp"], "godot-agent": {"source": "github:test/godot-agent"}})
	var done: Dictionary = await kit.install()
	eq(done.installed.map(func(d: Dictionary) -> String: return d.version), ["v0.5.0"], "install también sigue al otro")


## AnvilMcp salió del repo de ForgeAgent (godot-agent, renombrado forge-agent) a dannroda/anvil-mcp
## con las releases copiadas: la fuente vieja se lee como la nueva y ya no se actualizan juntos.
func test_moved_sources() -> void:
	for old: String in ["github:dannroda/godot-agent#anvil-mcp", "github:dannroda/forge-agent#anvil-mcp"]:
		var s := Sources.parse(old)
		eq([s.source, s.id, s.name], ["github:dannroda/anvil-mcp", "dannroda/anvil-mcp", "anvil-mcp"], old)
	check(not Sources.parse("github:dannroda/anvil-mcp").has("asset"), "la nueva, sin prefijo")
	var forge := Sources.parse("github:dannroda/forge-agent")
	var harness := {"name": "godot-agent-harness-v0.6.7.zip", "browser_download_url": "harness"}
	var data := [
		{"tag_name": "v0.6.7", "assets": [{"name": "anvil-mcp-v0.6.7.zip", "browser_download_url": "anvil"}, harness]},
		{"tag_name": "v0.7.0", "assets": [harness, {"name": "anvil-mcp-v0.7.0.zip", "browser_download_url": "anvil"}, {"name": "forge-agent-v0.7.0.zip", "browser_download_url": "forge"}]},
		{"tag_name": "v0.7.1", "assets": [{"name": "update-from-0.4-v0.7.1.zip", "browser_download_url": "bridge"}, {"name": "forge-agent-v0.7.1.zip", "browser_download_url": "forge"}]},
	]
	eq(Sources.releases(forge, data).map(func(r: Dictionary) -> String: return r.url), ["forge", "forge", "harness"],
		"forge-agent: su zip; en las viejas, el godot-agent-*, nunca el de anvil")
	var lock := {"godot-agent": {"source": "github:dannroda/godot-agent", "files": {"addons/forge_agent/plugin.cfg": "x"}},
		"anvil-mcp": {"source": "github:dannroda/godot-agent#anvil-mcp", "files": {"addons/anvil_mcp/plugin.cfg": "y"}}}
	eq(Lockfile.partners(lock, "godot-agent"), [], "ya no salen del mismo repo")
	var project := make_project("moved")
	var http := FakeHttp.new()
	http.zips["https://gh/a"] = make_zip("a.zip", {"addons/anvil_mcp/plugin.cfg": "[plugin]\nversion=\"0.6.7\"\n"})
	http.json[Sources.GITHUB_API + "/repos/dannroda/anvil-mcp/releases?per_page=100"] = [
		{"tag_name": "v0.6.7", "assets": [{"name": "anvil-mcp-v0.6.7.zip", "browser_download_url": "https://gh/a"}]}]
	var kit := Kit.new(project, http, base.path_join("tmp"))
	eq((await kit.add("github:dannroda/godot-agent#anvil-mcp")).get("version", ""), "v0.6.7", "la fuente vieja baja del repo nuevo")
	var old := {"source": "github:dannroda/godot-agent#anvil-mcp"}
	Lockfile.write_manifest(project, {"anvil-mcp": old})
	var locked := Lockfile.read_lock(project)
	locked["anvil-mcp"]["source"] = old.source
	Lockfile.write_lock(project, locked)
	var done: Dictionary = await kit.install()
	eq([done.installed, done.ok], [[], ["anvil-mcp"]], "un lock con la fuente vieja no se reinstala")
	check((await kit.add("github:dannroda/anvil-mcp")).get("error", "") != "name_taken", "la nueva no choca con la vieja")


## ForgeAgent 0.7.1 y AnvilMcp 0.7.0 (repos distintos) desde 0.6.6, que comparten forge_anvil_common:
## se actualizan juntos aunque no salgan al mismo tag.
func test_split_repos_update_together() -> void:
	var project := make_project("split")
	var http := FakeHttp.new()
	var cfg := func(v: String) -> String: return "[plugin]\nversion=\"%s\"\n" % v
	http.zips["https://gh/f6"] = make_zip("f6.zip", {"addons/forge_agent/plugin.cfg": cfg.call("0.6.6"), "addons/forge_anvil_common/version.cfg": "0.6.6"})
	http.zips["https://gh/f7"] = make_zip("f7.zip", {"addons/forge_agent/plugin.cfg": cfg.call("0.7.1")})
	http.zips["https://gh/a6"] = make_zip("a6.zip", {"addons/anvil_mcp/plugin.cfg": cfg.call("0.6.6"), "addons/forge_anvil_common/version.cfg": "0.6.6"})
	http.zips["https://gh/a7"] = make_zip("a7.zip", {"addons/anvil_mcp/plugin.cfg": cfg.call("0.7.0"), "addons/anvil_mcp/common/version.cfg": "0.7.0"})
	http.json[Sources.GITHUB_API + "/repos/dannroda/godot-agent/releases?per_page=100"] = [
		{"tag_name": "v0.7.1", "assets": [{"name": "forge-agent-v0.7.1.zip", "browser_download_url": "https://gh/f7"}]},
		{"tag_name": "v0.6.6", "assets": [{"name": "godot-agent-harness-v0.6.6.zip", "browser_download_url": "https://gh/f6"}]}]
	http.json[Sources.GITHUB_API + "/repos/dannroda/anvil-mcp/releases?per_page=100"] = [
		{"tag_name": "v0.7.0", "assets": [{"name": "anvil-mcp-v0.7.0.zip", "browser_download_url": "https://gh/a7"}]},
		{"tag_name": "v0.6.6", "assets": [{"name": "anvil-mcp-v0.6.6.zip", "browser_download_url": "https://gh/a6"}]}]
	var kit := Kit.new(project, http, base.path_join("tmp"))
	eq((await kit.add("github:dannroda/godot-agent@v0.6.6")).get("version", ""), "v0.6.6", "ForgeAgent 0.6.6")
	eq((await kit.add("github:dannroda/godot-agent#anvil-mcp@v0.6.6")).get("version", ""), "v0.6.6", "AnvilMcp 0.6.6")
	kit.unpin("godot-agent")
	var up: Dictionary = await kit.update(PackedStringArray(["godot-agent"]))
	eq(up.updated, [], "AnvilMcp fijado: ninguno")
	kit.unpin("anvil-mcp")
	up = await kit.update(PackedStringArray(["godot-agent"]))
	eq(up.updated.map(func(d: Dictionary) -> String: return d.version), ["v0.7.0", "v0.7.1"], "los dos, cada uno a su versión")
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/forge_anvil_common")), "sin la carpeta común vieja")
	check(FileAccess.file_exists(project.path_join("addons/anvil_mcp/common/version.cfg")), "con la nueva de AnvilMcp")


func test_github_source_keeps_url() -> void:
	var project := make_project("github")
	var http := FakeHttp.new()
	http.json[Sources.GITHUB_API + "/repos/me/tool/releases?per_page=100"] = [
		{"tag_name": "v0.2.0", "prerelease": true, "assets": [{"name": "tool-v0.2.0.zip", "browser_download_url": "https://gh/tool.zip"}]},
	]
	http.zips["https://gh/tool.zip"] = make_zip("tool.zip", {"addons/tool/plugin.cfg": "cfg"})
	var kit := Kit.new(project, http, base.path_join("tmp"))
	var done: Dictionary = await kit.add("github:me/tool", "", true)
	eq(done.version, "v0.2.0", "la pre-release, que es la única")
	eq(Lockfile.read_lock(project).tool.url, "https://gh/tool.zip", "guarda el link")
	eq(Lockfile.read_manifest(project).tool.version, "v0.2.0", "--pin")


func test_corrupt_manifest_and_lock_are_not_wiped() -> void:
	var project := make_project("corrupt_files")
	write(project.path_join("plugins.json"), "{invalid")
	var kit := Kit.new(project, FakeHttp.new(), base.path_join("tmp"))
	kit.godot = "4.6"
	eq((await kit.outdated()).error, "bad_manifest", "outdated rechaza manifest roto")
	eq((await kit.update()).error, "bad_manifest", "update rechaza manifest roto")
	eq((await kit.pin("x")).error, "bad_manifest", "pin rechaza manifest roto")
	eq(kit.unpin("x").error, "bad_manifest", "unpin rechaza manifest roto")
	eq(kit.remove("x").error, "bad_manifest", "remove rechaza manifest roto")
	eq(FileAccess.get_file_as_string(project.path_join("plugins.json")), "{invalid", "plugins.json queda intacto")

	write(project.path_join("plugins.json"), '{"plugins": []}')
	eq(Lockfile.manifest_error(project), "bad_manifest", "plugins como lista es bad_manifest")

	write(project.path_join("plugins.json"), '{"plugins": {}}')
	write(project.path_join("plugins.lock"), "{roto")
	eq(Lockfile.lock_error(project), "bad_lock", "plugins.lock roto es bad_lock")
	eq(kit.remove("x").error, "bad_lock", "remove rechaza lock roto")


func test_store_releases_sorted_and_defensive_sources() -> void:
	var raw := [
		{"id": 1, "version": "1.0.0", "download_url": "https://ex/1.zip", "stable": true},
		{"id": 2, "version": "2.0.0", "download_url": "https://ex/2.zip", "stable": true},
	]
	var rels := Sources.store_releases(raw)
	eq(Sources.pick(rels, "4.6").version, "2.0.0", "store_releases ordena más nueva primero")

	var gh := Sources.github_releases([{"tag_name": "v1.0.0", "assets": null, "zipball_url": "https://ex/z.zip"}])
	eq(gh.size(), 1, "github_releases tolera assets null")
	check(not Sources.store_search_url("x", 1, "mi-build").contains("compatibility="), "build sin número no emite compatibility=")


func test_installer_windows_paths_protected_root_and_rename_prune() -> void:
	var project := make_project("inst_edge")
	write(project.path_join("project.godot"), "config_version=5\n")
	var z_win := make_zip("win.zip", {
		"pkg-1\\addons\\foo\\plugin.cfg": "cfg",
		"pkg-1\\addons\\foo\\a.gd": "a",
	})
	var p_win := Installer.plan(z_win, project)
	eq(p_win.files.size(), 2, "normaliza backslashes antes de _toplevel")
	eq(p_win.files[0].path, "addons/foo/plugin.cfg", "strip de raíz Windows")

	check(not Installer.safe_path("."), "safe_path rechaza '.'")
	check(not Installer.safe_path("a/./b"), "safe_path rechaza segmento '.'")
	check(not Installer.safe_path("addons\\..\\evil"), "safe_path rechaza backslash")
	eq(Kit.Backups._safe(["addons\\..\\evil", "addons/ok/a.gd"]), ["addons/ok/a.gd"], "Backups._safe filtra backslashes")

	var z_root := make_zip("root.zip", {"project.godot": "evil", "art/a.png": "ok"})
	var p_root := Installer.plan(z_root, project)
	eq(p_root.files.size(), 1, "no permite pisar project.godot")
	eq(p_root.files[0].path, "art/a.png", "permite el resto")

	# Renombrar carpeta al actualizar poda la carpeta vieja
	var z1 := make_zip("ren1.zip", {"addons/old_dir/a.gd": "v1"})
	var p1 := Installer.plan(z1, project)
	Installer.apply(z1, project, p1)
	var entry1 := {"files": Installer.file_hashes(p1), "folders": p1.folders}
	var z2 := make_zip("ren2.zip", {"addons/new_dir/a.gd": "v2"})
	var p2 := Installer.plan(z2, project, entry1)
	Installer.apply(z2, project, p2)
	check(not DirAccess.dir_exists_absolute(project.path_join("addons/old_dir")), "poda carpeta renombrada")
	check(FileAccess.file_exists(project.path_join("addons/new_dir/a.gd")), "instala carpeta nueva")


func test_update_keeps_local_config_and_replaces_generated_uid() -> void:
	var project := make_project("keep_config")
	var z1 := make_zip("keep1.zip", {"addons/k/config.cfg": "default", "addons/k/main.gd": "v1", "addons/k/tool.gd": "v1"})
	var p1 := Installer.plan(z1, project)
	Installer.apply(z1, project, p1)
	var entry := {"files": Installer.file_hashes(p1), "folders": p1.folders}
	write(project.path_join("addons/k/config.cfg"), "mi config")
	write(project.path_join("addons/k/main.gd.uid"), "uid://del_editor")
	write(project.path_join("addons/k/cache.json"), "lo generó el plugin")
	var z2 := make_zip("keep2.zip", {"addons/k/config.cfg": "default", "addons/k/main.gd": "v2", "addons/k/main.gd.uid": "uid://del_plugin"})
	var p2 := Installer.plan(z2, project, entry)
	eq(p2.conflicts, [], "ni la config cambiada (que la v2 no cambia) ni el .uid del editor son conflicto")
	Installer.apply(z2, project, p2)
	eq(read(project.path_join("addons/k/config.cfg")), "mi config", "la config local queda")
	eq(read(project.path_join("addons/k/main.gd.uid")), "uid://del_plugin", "el .uid del plugin reemplaza al del editor")
	eq(read(project.path_join("addons/k/cache.json")), "lo generó el plugin", "lo que no es del plugin queda")
	check(not FileAccess.file_exists(project.path_join("addons/k/tool.gd")), "lo que la v2 no trae se borra")
	eq(Installer.check(project, {"files": Installer.file_hashes(p2)}).modified, ["addons/k/config.cfg"], "sigue marcada como cambiada")
	var z3 := make_zip("keep3.zip", {"addons/k/config.cfg": "default nuevo", "addons/k/main.gd": "v3"})
	var p3 := Installer.plan(z3, project, {"files": Installer.file_hashes(p2), "folders": p2.folders})
	eq(p3.conflicts.map(func(c: Dictionary) -> String: return c.reason), ["modified"], "si la versión nueva cambia la config, es conflicto")


func test_semver_prerelease_order() -> void:
	eq(Versions.compare("1.0.0-beta.10", "1.0.0-beta.9"), 1, "beta.10 > beta.9")
	eq(Versions.compare("1.0.0-rc.1", "1.0.0-beta.10"), 1, "rc.1 > beta.10")
	eq(Versions.compare("1.0.0-alpha", "1.0.0-alpha.1"), -1, "alpha < alpha.1")
	eq(Versions.compare("1.0.0-1", "1.0.0-alpha"), -1, "número < texto en pre-release")


func test_http_classify_response() -> void:
	eq(Http.classify_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray()), "", "200 ok")
	eq(Http.classify_response(HTTPRequest.RESULT_SUCCESS, 404, PackedStringArray()), "not_found", "404")
	eq(Http.classify_response(HTTPRequest.RESULT_SUCCESS, 429, PackedStringArray()), "rate_limited", "429")
	eq(Http.classify_response(HTTPRequest.RESULT_SUCCESS, 403, PackedStringArray(["X-RateLimit-Remaining: 0"])), "rate_limited", "403 sin cuota")
	eq(Http.classify_response(HTTPRequest.RESULT_SUCCESS, 403, PackedStringArray()), "http_error", "403 permiso/token")
	eq(Http.classify_response(HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR, 0, PackedStringArray()), "write_failed", "error de escritura")
	eq(Http.classify_response(HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray()), "no_connection", "timeout")


func test_plugin_cfg_version_parser() -> void:
	eq(Kit.Resolver.plugin_cfg_version("[other]\nversion=\"9.9\"\n[plugin]\nname=\"X\"\nversion = \"1.2.3\"\n"), "1.2.3", "lee version de [plugin]")
	eq(Kit.Resolver.plugin_cfg_version("[plugin]\nname=\"SinVersion\"\n"), "", "sin version devuelve vacío")
	var zip := make_zip("cfg_ver.zip", {"addons/p/plugin.cfg": "[plugin]\nname=\"P\"\nversion=\"2.4.0\"\n"})
	var rels := Kit.Resolver.file_releases({"kind": "file", "id": zip, "source": "file:" + zip})
	eq(rels.releases[0].version, "2.4.0", "file_releases lee version sin ConfigFile")
