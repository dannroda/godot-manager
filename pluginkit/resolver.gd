extends RefCounted
## Resolución de releases, descarga e instalación de un plugin en `kit.gd`.

const Versions := preload("versions.gd")
const Sources := preload("sources.gd")
const Installer := preload("installer.gd")
const Lockfile := preload("lockfile.gd")
const Backups := preload("backups.gd")


static func releases(http: Object, source: Dictionary) -> Dictionary:
	if source.kind == "file":
		return file_releases(source)
	var response: Dictionary = await http.get_json(Sources.releases_url(source))
	if not response.error.is_empty():
		return fail(response.error, {"source": source.source, "status": response.status})
	if not response.data is Array:
		return fail("bad_response", {"source": source.source})
	return {"releases": Sources.releases(source, response.data)}


## Una página de la búsqueda del Store: `{assets, count, pages}`, con los no verificados marcados.
static func search(http: Object, query: String, page: int, godot: String) -> Dictionary:
	var response: Dictionary = await http.get_json(Sources.store_search_url(query, page, ""))
	if not response.error.is_empty():
		return fail(response.error, {"status": response.status})
	var data: Variant = response.data
	var count := int(str(data.get("count", 0))) if data is Dictionary else 0
	var assets := Sources.store_hits(data)
	var failed := await mark_unverified(http, assets, query, page, godot)
	return failed if not failed.is_empty() else {"assets": assets, "count": count, "pages": ceili(count / 24.0)}


## Pone `unverified` en cada uno de `assets` (la página `page` de una búsqueda sin filtrar): el Store
## no lo tiene verificado con `godot`. Solo lo dice su búsqueda con compatibility=, que es la misma
## lista en el mismo orden pero sin esos: los demás están en esa página o en una anterior.
## Devuelve {} o el error.
static func mark_unverified(http: Object, assets: Array, query: String, page: int, godot: String) -> Dictionary:
	var known := not Versions.godot_number(godot).is_empty()
	var by_source := {}
	for asset: Dictionary in assets:
		asset["unverified"] = known
		by_source[asset.source] = asset
	var left := by_source.size() if known else 0
	# shortcut: en páginas muy profundas pide varias; estimar por dónde empezar si se vuelve lento.
	while left > 0 and page > 0:
		var response: Dictionary = await http.get_json(Sources.store_search_url(query, page, godot))
		if not response.error.is_empty():
			return fail(response.error, {"status": response.status})
		var verified := Sources.store_hits(response.data)
		for hit: Dictionary in verified:
			if by_source.has(hit.source) and by_source[hit.source].unverified:
				by_source[hit.source].unverified = false
				left -= 1
		# Ya se encontró alguno y esta página empieza antes que `assets`: no queda nada más atrás.
		if left < by_source.size() and not verified.is_empty() and not by_source.has(verified[0].source):
			break
		page -= 1
	return {}


## De un asset del Store, la release más nueva del repo de GitHub de su ficha si es más nueva que
## `than` (la más nueva del Store): `{source, version, godot_min, godot_max, compatible}` ({} si no). Un error de
## red o de la API no hace fallar `outdated`: es un dato de más.
static func upstream(kit: Object, store: Dictionary, than: String, prerelease: bool) -> Dictionary:
	if store.kind != "store":
		return {}
	var asset: Dictionary = await kit.http.get_json(Sources.store_asset_url(store))
	var github := Sources.store_upstream(asset.data) if asset.error.is_empty() else {}
	if github.is_empty():
		return {}
	var listed := await releases(kit.http, github)
	var newest := Sources.pick(listed.get("releases", []), "", "", prerelease)
	if newest.is_empty() or Versions.compare(newest.version, than) <= 0:
		return {}
	return {"source": github.source, "version": newest.version, "godot_min": newest.godot_min,
		"godot_max": newest.godot_max, "compatible": Versions.godot_in_range(kit.godot, newest.godot_min, newest.godot_max)}


## La única "release" de un .zip del disco: la versión de su plugin.cfg ("0" si no tiene) y su
## sha256 de id, así `install` en otra máquina (o con otro zip) avisa en vez de instalar otra cosa.
static func file_releases(source: Dictionary) -> Dictionary:
	var path: String = source.id
	if not FileAccess.file_exists(path):
		return fail("not_found", {"source": source.source})
	var version := "0"
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return fail("bad_zip", {"source": source.source})
	for file in zip.get_files():
		if file.get_file() == "plugin.cfg":
			var parsed_ver := plugin_cfg_version(zip.read_file(file).get_string_from_utf8())
			if not parsed_ver.is_empty():
				version = parsed_ver
			break
	zip.close()
	return {"releases": [{"version": version, "id": FileAccess.get_sha256(path), "stable": true,
		"godot_min": "", "godot_max": "", "url": path, "date": ""}]}


## Lee `version="..."` de la sección `[plugin]` sin invocar ConfigFile (parser de Variant).
static func plugin_cfg_version(text: String) -> String:
	var in_plugin := false
	for raw_line: String in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			in_plugin = line.substr(1, line.length() - 2).strip_edges() == "plugin"
			continue
		if not in_plugin or not line.contains("="):
			continue
		var eq := line.find("=")
		if line.left(eq).strip_edges() != "version":
			continue
		var val := line.substr(eq + 1).strip_edges()
		if val.length() >= 2 and ((val.begins_with("\"") and val.ends_with("\"")) or (val.begins_with("'") and val.ends_with("'"))):
			return val.substr(1, val.length() - 2)
		return val
	return ""


## La release pedida (o la que corresponde) con el error que toca si no hay. Sin versión pedida, si
## ninguna está verificada con `godot` va la más cercana: que no esté verificada no es que no ande.
static func choose(list: Array, godot: String, force: bool, version: String, prerelease: bool) -> Dictionary:
	var release := Sources.pick(list, godot, version, prerelease)
	if release.is_empty():
		if not version.is_empty():
			return fail("no_such_version", {"version": version, "available": versions(list)})
		release = Sources.closest(list, godot, prerelease)
		return release if not release.is_empty() else fail("no_release")
	if not force and not Versions.godot_in_range(godot, release.godot_min, release.godot_max):
		return fail("incompatible", {"version": release.version, "godot": godot,
			"godot_min": release.godot_min, "godot_max": release.godot_max})
	return release


## Otro plugin del lock que sale del mismo repo de GitHub (`{name, version}`, o {}): un repo que
## publica varios plugins (godot-agent: ForgeAgent y AnvilMcp) los saca del mismo tag. Mezclar
## tags rompe (comparten forge_anvil_common y, entre 0.4 y 0.5, los .uid de archivos movidos).
static func sibling(lock: Dictionary, name: String, source: Dictionary) -> Dictionary:
	for other: String in lock:
		var s := Sources.parse(str(lock[other].get("source", "")))
		if other != name and source.kind == "github" and not s.has("error") and s.kind == "github" and s.id == source.id:
			return {"name": other, "version": str(lock[other].get("version", ""))}
	return {}


## `together`: los que se actualizan junto con este; sus archivos compartidos se pueden pisar.
static func install_one(kit: Object, name: String, source: Dictionary, release: Dictionary, previous: Dictionary, expected_sha: String, together: Array = []) -> Dictionary:
	var project: String = kit.project
	var sib := sibling(Lockfile.read_lock(project), name, source)
	if not sib.is_empty() and not sib.name in together and not Versions.same(sib.version, release.version) and not kit.force:
		return fail("mixed_versions", {"name": name, "version": release.version, "with": sib.name, "with_version": sib.version})
	DirAccess.make_dir_recursive_absolute(kit.temp_dir)
	var zip: String = kit.temp_dir.path_join("%s-%d.zip" % [name.validate_filename(), Time.get_ticks_usec()])
	kit.progress.emit("download", {"name": name, "version": release.version})
	var got := {"error": "", "status": 0}
	var cache_dir: String = kit.cache_dir
	var cached: String = "" if cache_dir.is_empty() or source.kind == "file" else \
		cache_dir.path_join("%s-%s.zip" % [name.validate_filename(), str(release.id).validate_filename()])
	if source.kind == "file" or FileAccess.file_exists(cached):
		if DirAccess.copy_absolute(release.url if cached.is_empty() else cached, zip) != OK:
			got.error = "not_found"
	else:
		got = await kit.http.download(release.url, zip)
	if not got.error.is_empty():
		DirAccess.remove_absolute(zip)
		return fail(got.error, {"name": name, "source": source.source, "status": got.status})
	var sha := FileAccess.get_sha256(zip)
	if not expected_sha.is_empty() and sha != expected_sha and not kit.force:
		DirAccess.remove_absolute(zip)
		return fail("checksum_mismatch", {"name": name, "version": release.version, "expected": expected_sha, "got": sha})
	var lock := Lockfile.read_lock(project)
	var owners := Lockfile.owners(lock, name)
	for path: String in owners.keys():
		if owners[path] in together:
			owners.erase(path)
	var the_plan := Installer.plan(zip, project, previous, owners)
	if not the_plan.error.is_empty():
		DirAccess.remove_absolute(zip)
		return fail(the_plan.error, {"name": name, "version": release.version})
	if not the_plan.conflicts.is_empty() and not kit.force and not kit.dry_run:
		DirAccess.remove_absolute(zip)
		return fail("conflicts", {"name": name, "version": release.version, "conflicts": the_plan.conflicts})
	if kit.dry_run:
		if not cached.is_empty():
			DirAccess.make_dir_recursive_absolute(kit.cache_dir)
			Installer.copy_file(zip, cached)
		DirAccess.remove_absolute(zip)
		return {"name": name, "version": release.version, "from": str(previous.get("version", "")),
			"added": the_plan.added, "changed": the_plan.changed, "removed": the_plan.stale, "kept": the_plan.kept,
			"overwritten": the_plan.conflicts, "notes": release.get("notes", ""), "notes_bbcode": source.kind == "store"}
	if Backups.save(project, name + Backups.WORKING, the_plan, previous) != OK:
		DirAccess.remove_absolute(zip)
		return fail("write_failed", {"name": name, "path": Lockfile.BACKUP})
	kit.progress.emit("install", {"name": name, "version": release.version, "files": the_plan.files.size()})
	var applied := Installer.apply(zip, project, the_plan)
	DirAccess.remove_absolute(zip)
	if not applied.error.is_empty():
		var lost := Backups.restore(project, name + Backups.WORKING)
		if lost.is_empty():
			Backups.finish(project, name, false)
		return fail(applied.error, {"name": name, "path": applied.get("path", ""), "restored": lost.is_empty()})
	Backups.finish(project, name, not previous.is_empty() and not Versions.same(str(previous.get("version", "")), release.version))
	if not cached.is_empty():
		DirAccess.remove_absolute(cached)
	var entry := {
		"source": source.source, "version": release.version, "release": release.id, "sha256": sha,
		"godot_min": release.godot_min, "godot_max": release.godot_max,
		"folders": the_plan.folders, "files": Installer.file_hashes(the_plan),
	}
	if source.kind == "github":
		entry["url"] = release.url
	lock[name] = entry
	if Lockfile.write_lock(project, lock) != OK:
		return fail("lock_write_failed")
	return {
		"name": name, "source": source.source, "version": release.version,
		"from": str(previous.get("version", "")), "written": applied.written, "removed": applied.removed,
		"folders": the_plan.folders, "plugins": the_plan.plugins, "skipped": the_plan.skipped.size(),
		"overwritten": the_plan.conflicts,
		"unverified": not Versions.godot_in_range(kit.godot, release.godot_min, release.godot_max),
	}


static func fail(code: String, details: Dictionary = {}) -> Dictionary:
	return {"error": code, "details": details}


static func with_name(failure: Dictionary, name: String) -> Dictionary:
	failure.details["name"] = name
	return failure


static func versions(list: Array) -> Array:
	return list.map(func(r: Dictionary) -> String: return r.version)


static func plan_updates(kit: Object, manifest: Dictionary, lock: Dictionary, targets: Array) -> Dictionary:
	var skipped := []
	var plans := {}
	for name: String in targets:
		var wanted: Dictionary = manifest[name]
		var locked: Dictionary = lock.get(name, {})
		if wanted.has("version"):
			skipped.append({"name": name, "reason": "pinned", "version": wanted.version})
			continue
		if locked.is_empty():
			skipped.append({"name": name, "reason": "not_installed"})
			continue
		var source := Sources.parse(str(wanted.get("source", "")))
		if source.has("error"):
			return fail("invalid_source", {"name": name, "source": wanted.get("source", "")})
		if source.kind == "file":
			skipped.append({"name": name, "reason": "latest", "version": str(locked.get("version", ""))})
			continue
		kit.progress.emit("check", {"name": name})
		var listed := await releases(kit.http, source)
		if listed.has("error"):
			return with_name(listed, name)
		var latest := Sources.pick(listed.releases, kit.godot, "", bool(wanted.get("prerelease", false)))
		var locked_ver := str(locked.get("version", ""))
		if latest.is_empty() or Versions.compare(latest.version, locked_ver) <= 0:
			skipped.append({"name": name, "reason": "latest", "version": locked_ver})
			continue
		plans[name] = {"source": source, "release": latest, "locked": locked}
	var blocked := true
	while blocked:
		blocked = false
		for name: String in plans.keys():
			for other: String in Lockfile.partners(lock, name):
				# De repos distintos (ForgeAgent y AnvilMcp 0.6 con forge_anvil_common) van juntos, cada uno a su versión.
				var same_repo: bool = plans.has(other) and plans[other].source.get("id") == plans[name].source.get("id")
				if not plans.has(other) or (same_repo and not Versions.same(plans[other].release.version, plans[name].release.version)):
					plans.erase(name)
					skipped.append({"name": name, "reason": "shared", "with": other})
					blocked = true
					break
	return {"plans": plans, "skipped": skipped}


static func apply_preset(kit: Object, path: String) -> Dictionary:
	if not Lockfile.file_error(path).is_empty() or not FileAccess.file_exists(path):
		return fail("bad_preset", {"path": path})
	var check := kit._check_files() as Dictionary
	if not check.is_empty():
		return check
	var merged := kit.Presets.merge(kit.project, path) as Dictionary
	if merged.has("error"):
		return merged
	var done := await kit.install() as Dictionary
	if done.has("error"):
		return done
	done.merge(merged)
	return done
