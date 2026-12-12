class_name GmParsePlugins
extends GmParse
## JSON de `plugins …` y `presets` → clases tipadas (ver GmParse).


## `plugins` → Array[ProjectPlugin], en el orden del CLI.
static func parse_plugins(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return _bad("se esperaba un objeto con 'plugins'", text)
	var problems: Array[String] = []
	var out: Array[ProjectPlugin] = []
	var items := _arr(root.value, "plugins", problems, true)
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("plugins[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var p := ProjectPlugin.new()
		p.id = _str(item, "id", problems, null)
		p.name = _str(item, "name", problems, "")
		p.description = _str(item, "description", problems, "")
		p.author = _str(item, "author", problems, "")
		p.version = _str(item, "version", problems, "")
		p.script_path = _str(item, "script", problems, "")
		p.path = _str(item, "path", problems, "")
		p.enabled = _bool(item, "enabled", problems, false)
		p.missing = _bool(item, "missing", problems, false)
		p.problems = _str_list(item, "problems", problems)
		var managed: Variant = item.get("managed")
		if managed is Dictionary:
			_fill_managed(p, managed, problems)
		out.append(p)
	# Los de plugins.json sin instalar, al final.
	for item: Variant in _arr(root.value, "pending", problems, false):
		if not item is Dictionary:
			problems.append("pending tiene algo que no es un objeto")
			continue
		var p := ProjectPlugin.new()
		p.pending = true
		_fill_managed(p, item, problems)
		p.name = p.managed_name
		out.append(p)
	# Lo instalado con plugins add sin plugin.cfg: recursos, al final.
	for item: Variant in _arr(root.value, "assets", problems, false):
		if not item is Dictionary:
			problems.append("assets tiene algo que no es un objeto")
			continue
		var p := ProjectPlugin.new()
		p.asset = true
		_fill_managed(p, item, problems)
		p.name = p.managed_name
		p.folders = _str_list(item, "folders", problems)
		out.append(p)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(out)


static func _fill_managed(p: ProjectPlugin, d: Dictionary, problems: Array[String]) -> void:
	p.managed_name = _str(d, "name", problems, null)
	p.source = _str(d, "source", problems, "")
	p.locked_version = _str(d, "version", problems, "")
	p.pinned = _bool(d, "pinned", problems, false)
	p.rollback_version = _str(d, "rollback", problems, null)


## `plugins update --dry-run` → Array[PluginChanges], uno por plugin que se actualizaría.
static func parse_plugin_changes(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginChanges] = []
	for item: Variant in _arr(root.value, "updated", problems, true):
		if not item is Dictionary:
			problems.append("updated tiene algo que no es un objeto")
			continue
		var c := PluginChanges.new()
		c.name = _str(item, "name", problems, null)
		c.from_version = _str(item, "from", problems, "")
		c.version = _str(item, "version", problems, "")
		c.added = _str_list(item, "added", problems)
		c.changed = _str_list(item, "changed", problems)
		c.removed = _str_list(item, "removed", problems)
		c.kept = _str_list(item, "kept", problems)
		for conflict: Variant in _arr(item, "overwritten", problems, true):
			if conflict is Dictionary:
				c.conflicts[_str(conflict, "path", problems, null)] = _str(conflict, "reason", problems, "")
		c.notes = _str(item, "notes", problems, "")
		c.notes_bbcode = _bool(item, "notes_bbcode", problems, false)
		out.append(c)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins rollback --dry-run` → Array[PluginChanges] (name, from_version: la
## instalada, version: a la que vuelve, lost), uno por plugin que vuelve.
static func parse_plugin_rollback(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginChanges] = []
	for item: Variant in _arr(root.value, "rolled_back", problems, true):
		if not item is Dictionary:
			problems.append("rolled_back tiene algo que no es un objeto")
			continue
		var c := PluginChanges.new()
		c.name = _str(item, "name", problems, null)
		c.from_version = _str(item, "from", problems, "")
		c.version = _str(item, "version", problems, "")
		c.lost = _str_list(item, "modified", problems)
		out.append(c)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins clean --dry-run` → PackedStringArray (los archivos de más).
static func parse_plugin_clean(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var files := _str_list(root.value, "files", problems)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(files)


## `plugins check` → Dictionary nombre → PackedStringArray ("res://ruta:línea: mensaje"),
## solo los plugins con errores.
static func parse_plugin_check(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var broken := {}
	for item: Variant in _arr(root.value, "plugins", problems, true):
		if not item is Dictionary:
			problems.append("plugins tiene algo que no es un objeto")
			continue
		var lines: PackedStringArray = []
		for e: Variant in _arr(item, "errors", problems, true):
			if e is Dictionary:
				var line := _int(e, "line", problems)
				lines.append("res://%s%s: %s" % [_str(e, "path", problems, null),
					(":%d" % line) if line > 0 else "", _str(e, "message", problems, "")])
		if not lines.is_empty():
			broken[_str(item, "name", problems, null)] = lines
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(broken)


## `plugins outdated` → Array[PluginUpdate].
static func parse_plugin_outdated(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginUpdate] = []
	for item: Variant in _arr(root.value, "plugins", problems, true):
		if not item is Dictionary:
			problems.append("plugins tiene algo que no es un objeto")
			continue
		var u := PluginUpdate.new()
		u.name = _str(item, "name", problems, null)
		u.source = _str(item, "source", problems, "")
		u.version = _str(item, "version", problems, "")
		u.latest = _str(item, "latest", problems, "")
		u.newer = _bool(item, "newer", problems, false)
		u.pinned = _bool(item, "pinned", problems, false)
		u.incompatible = _bool(item, "incompatible", problems, false)
		var blocked: Variant = item.get("blocked")
		if blocked is Dictionary:
			u.blocked_version = _str(blocked, "version", problems, "")
			u.blocked_min = _str(blocked, "godot_min", problems, "")
			u.blocked_max = _str(blocked, "godot_max", problems, "")
		out.append(u)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins search` → {assets: Array[StoreAsset], pages: int}.
static func parse_plugin_search(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var assets: Array[StoreAsset] = []
	for item: Variant in _arr(root.value, "assets", problems, true):
		if not item is Dictionary:
			problems.append("assets tiene algo que no es un objeto")
			continue
		var a := StoreAsset.new()
		a.source = _str(item, "source", problems, null)
		a.name = _str(item, "name", problems, a.source)
		a.publisher = _str(item, "publisher", problems, "")
		a.description = _str(item, "description", problems, "")
		a.license = _str(item, "license", problems, "")
		a.score = _int(item, "score", problems)
		a.store_url = _str(item, "store_url", problems, "")
		a.page_url = a.store_url
		# tags, thumbnail y kind: desde 2.4.5; antes no estaban.
		a.tags = _str_list(item, "tags", problems) if item.has("tags") else PackedStringArray()
		a.thumbnail = _str(item, "thumbnail", problems, "")
		a.kind = StoreAsset.kind_from(_str(item, "kind", problems, ""))
		assets.append(a)
	var pages := _int(root.value, "pages", problems)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success({"assets": assets, "pages": pages})


## `presets` → Array[PluginPreset].
static func parse_presets(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return _bad("se esperaba un objeto con 'presets'", text)
	var problems: Array[String] = []
	var out: Array[PluginPreset] = []
	for item: Variant in _arr(root.value, "presets", problems, true):
		if not item is Dictionary:
			problems.append("presets tiene algo que no es un objeto")
			continue
		var p := PluginPreset.new()
		p.name = _str(item, "name", problems, null)
		p.path = _str(item, "path", problems, "")
		for pl: Variant in _arr(item, "plugins", problems, false):
			if pl is Dictionary:
				p.plugins.append({"name": _str(pl, "name", problems, ""), "source": _str(pl, "source", problems, ""),
					"version": _str(pl, "version", problems, "")})
		out.append(p)
	if not problems.is_empty():
		return _bad("; ".join(problems), text)
	return GmResult.success(out)
