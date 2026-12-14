extends RefCounted
## Presets: archivos con la forma de plugins.json con los plugins que uno suele usar, para sumarlos
## a un proyecto de una vez. Todo estático y sin red (instalar lo hace kit.gd); los errores tienen
## la forma de kit.gd: `{error, details}`.

const Sources := preload("sources.gd")
const Lockfile := preload("lockfile.gd")


## Suma a plugins.json de `project` los plugins del preset de `path` (los que ya están quedan como
## estaban). `{added: [name], kept: [name]}`.
static func merge(project: String, path: String) -> Dictionary:
	if not Lockfile.file_error(path).is_empty() or not FileAccess.file_exists(path):
		return {"error": "bad_preset", "details": {"path": path}}
	var preset := Lockfile.read_plugins(path)
	var manifest := Lockfile.read_manifest(project)
	var added := []
	var kept := []
	var names := preset.keys()
	names.sort()
	for name: String in names:
		var wanted: Dictionary = preset[name]
		if manifest.has(name):
			if Sources.parse(str(manifest[name].get("source", ""))).get("source", "") != Sources.parse(str(wanted.get("source", ""))).get("source", ""):
				return {"error": "name_taken", "details": {"name": name, "source": manifest[name].get("source", "")}}
			kept.append(name)
			continue
		manifest[name] = wanted.duplicate()
		added.append(name)
	if Lockfile.write_manifest(project, manifest) != OK:
		return {"error": "write_failed", "details": {"path": Lockfile.MANIFEST}}
	return {"added": added, "kept": kept}


## Agrega fuentes (con @versión opcional, que la fija) al preset de `path`; lo crea si no existe.
## No baja nada. `{added: [name], plugins: {...}}`.
static func add(path: String, specs: PackedStringArray, prerelease: bool = false) -> Dictionary:
	if not Lockfile.file_error(path).is_empty():
		return {"error": "bad_preset", "details": {"path": path}}
	var plugins := Lockfile.read_plugins(path)
	var added := []
	for spec: String in specs:
		var parts := Sources.split_version(spec)
		var source := Sources.parse(parts[0])
		if source.has("error"):
			return {"error": "invalid_source", "details": {"source": spec}}
		var entry := {"source": source.source}
		if not parts[1].is_empty():
			entry["version"] = parts[1]
		if prerelease:
			entry["prerelease"] = true
		plugins[source.name] = entry
		added.append(source.name)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if Lockfile.write_plugins(path, plugins) != OK:
		return {"error": "write_failed", "details": {"path": path}}
	return {"added": added, "plugins": plugins}
