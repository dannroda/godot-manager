extends SceneTree
## Entrada para correr la librería sin editor:
##   godot --headless --path <carpeta de pluginkit> --script res://cli.gd -- <operación> \
##     --project <dir> --out <archivo.json> [--godot 4.5.1] [--temp <dir>] [--force] [--dry-run] [--cache <dir>] [args...]
## Operaciones: search [texto] [página], add <fuente[@versión]> [--name n] [--pin] [--prerelease],
## install, outdated, update [nombres...], pin <nombre> [versión], unpin <nombre>,
## remove <nombre>, rollback <nombre>, clean <nombre>, status, apply <preset.json>, preset-add <preset.json> <fuente[@versión]>..., version
## El progreso sale por stdout, una línea por aviso: `@pk {"progress": ..., ...}`. El resultado
## (lo que devuelve la operación, con `error` si falló) va a --out como JSON. Sale con 0 o 1.

const Kit := preload("kit.gd")
const Http := preload("http.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := Array(OS.get_cmdline_user_args())
	var options := {"project": "", "out": "", "godot": "", "temp": "", "name": "", "cache": ""}
	var flags := {"force": false, "pin": false, "prerelease": false, "dry-run": false}
	var rest := []
	var bad_args := false
	while not args.is_empty():
		var arg: String = args.pop_front()
		if arg.begins_with("--"):
			var key := arg.substr(2)
			if options.has(key):
				if args.is_empty():
					bad_args = true
					break
				options[key] = args.pop_front()
			elif flags.has(key):
				flags[key] = true
			else:
				bad_args = true
				break
		else:
			rest.append(arg)
	var result := {}
	if bad_args or rest.is_empty():
		result = _usage()
	elif rest[0] == "version":
		result = {"version": Kit.VERSION}
	elif options.project.is_empty() and rest[0] != "preset-add":
		result = _usage()
	else:
		var http := Http.new(root)
		http.user_agent = "godot-plugin-kit/%s (Godot %s)" % [Kit.VERSION, Engine.get_version_info().string]
		var temp: String = options.temp if not options.temp.is_empty() else OS.get_cache_dir().path_join("godot-plugin-kit")
		var kit := Kit.new(options.project.replace("\\", "/"), http, temp.replace("\\", "/"))
		kit.godot = options.godot
		kit.force = flags.force
		kit.dry_run = flags["dry-run"]
		kit.cache_dir = options.cache.replace("\\", "/")
		kit.progress.connect(func(what: String, data: Dictionary) -> void:
			data["progress"] = what
			print("@pk ", JSON.stringify(data)))
		result = await _call(kit, rest, options, flags)
	var text := JSON.stringify(result)
	if options.out.is_empty():
		print(text)
	else:
		var file := FileAccess.open(options.out, FileAccess.WRITE)
		if file == null:
			printerr("no se pudo escribir --out: ", options.out)
			quit(1)
			return
		file.store_string(text)
		file.close()
	quit(1 if result.has("error") else 0)


func _call(kit: RefCounted, rest: Array, options: Dictionary, flags: Dictionary) -> Dictionary:
	var op: String = rest.pop_front()
	match op:
		"search":
			# Sin texto (o con ""): los más populares.
			return await kit.search(rest[0] if not rest.is_empty() else "", int(rest[1]) if rest.size() > 1 else 1)
		"add":
			if rest.size() != 1:
				return _usage()
			return await kit.add(rest[0], options.name, flags.pin, flags.prerelease)
		"install":
			return await kit.install()
		"outdated":
			return await kit.outdated()
		"update":
			return await kit.update(PackedStringArray(rest))
		"pin":
			if rest.is_empty() or rest.size() > 2:
				return _usage()
			return await kit.pin(rest[0], rest[1] if rest.size() > 1 else "")
		"unpin":
			return kit.unpin(rest[0]) if rest.size() == 1 else _usage()
		"remove":
			return kit.remove(rest[0]) if rest.size() == 1 else _usage()
		"rollback":
			return kit.rollback(rest[0]) if rest.size() == 1 else _usage()
		"clean":
			return kit.clean(rest[0]) if rest.size() == 1 else _usage()
		"status":
			return kit.status()
		"apply":
			if rest.size() != 1:
				return _usage()
			return await kit.apply(rest[0])
		"preset-add":
			if rest.size() < 2:
				return _usage()
			return kit.preset_add(rest[0], PackedStringArray(rest.slice(1)), flags.prerelease)
	return _usage()


func _usage() -> Dictionary:
	return {"error": "usage", "details": {}}
