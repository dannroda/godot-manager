class_name GmParsePlugins
extends GmParse
## JSON de `plugins …` y `presets` → clases tipadas (ver GmParse).


## `plugins` → Array[ProjectPlugin], en el orden del CLI.
static func parse_plugins(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto con 'plugins'", text)
	var problems: Array[String] = []
	var out: Array[ProjectPlugin] = []
	var items := GmJson.arr_field(root.value, "plugins", problems, true)
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("plugins[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var p := ProjectPlugin.new()
		p.id = GmJson.str_field(item, "id", problems, null)
		p.name = GmJson.str_field(item, "name", problems, "")
		p.description = GmJson.str_field(item, "description", problems, "")
		p.author = GmJson.str_field(item, "author", problems, "")
		p.version = GmJson.str_field(item, "version", problems, "")
		p.script_path = GmJson.str_field(item, "script", problems, "")
		p.path = GmJson.str_field(item, "path", problems, "")
		p.enabled = GmJson.bool_field(item, "enabled", problems, false)
		p.missing = GmJson.bool_field(item, "missing", problems, false)
		p.problems = GmJson.str_list(item, "problems", problems)
		var managed: Variant = item.get("managed")
		if managed is Dictionary:
			_fill_managed(p, managed, problems)
		out.append(p)
	# Los de plugins.json sin instalar, al final.
	for item: Variant in GmJson.arr_field(root.value, "pending", problems, false):
		if not item is Dictionary:
			problems.append("pending tiene algo que no es un objeto")
			continue
		var p := ProjectPlugin.new()
		p.pending = true
		_fill_managed(p, item, problems)
		p.name = p.managed_name
		out.append(p)
	# Lo instalado con plugins add sin plugin.cfg: recursos, al final.
	for item: Variant in GmJson.arr_field(root.value, "assets", problems, false):
		if not item is Dictionary:
			problems.append("assets tiene algo que no es un objeto")
			continue
		var p := ProjectPlugin.new()
		p.asset = true
		_fill_managed(p, item, problems)
		p.name = p.managed_name
		p.folders = GmJson.str_list(item, "folders", problems)
		out.append(p)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


static func _fill_managed(p: ProjectPlugin, d: Dictionary, problems: Array[String]) -> void:
	p.managed_name = GmJson.str_field(d, "name", problems, null)
	p.source = GmJson.str_field(d, "source", problems, "")
	p.locked_version = GmJson.str_field(d, "version", problems, "")
	p.pinned = GmJson.bool_field(d, "pinned", problems, false)
	p.rollback_version = GmJson.str_field(d, "rollback", problems, null)


## `plugins update --dry-run` → Array[PluginChanges], uno por plugin que se actualizaría.
static func parse_plugin_changes(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginChanges] = []
	for item: Variant in GmJson.arr_field(root.value, "updated", problems, true):
		if not item is Dictionary:
			problems.append("updated tiene algo que no es un objeto")
			continue
		var c := PluginChanges.new()
		c.name = GmJson.str_field(item, "name", problems, null)
		c.from_version = GmJson.str_field(item, "from", problems, "")
		c.version = GmJson.str_field(item, "version", problems, "")
		c.added = GmJson.str_list(item, "added", problems)
		c.changed = GmJson.str_list(item, "changed", problems)
		c.removed = GmJson.str_list(item, "removed", problems)
		c.kept = GmJson.str_list(item, "kept", problems)
		for conflict: Variant in GmJson.arr_field(item, "overwritten", problems, true):
			if conflict is Dictionary:
				c.conflicts[GmJson.str_field(conflict, "path", problems, null)] = GmJson.str_field(conflict, "reason", problems, "")
		c.notes = GmJson.str_field(item, "notes", problems, "")
		c.notes_bbcode = GmJson.bool_field(item, "notes_bbcode", problems, false)
		out.append(c)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins rollback --dry-run` → Array[PluginChanges] (name, from_version: la
## instalada, version: a la que vuelve, lost), uno por plugin que vuelve.
static func parse_plugin_rollback(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginChanges] = []
	for item: Variant in GmJson.arr_field(root.value, "rolled_back", problems, true):
		if not item is Dictionary:
			problems.append("rolled_back tiene algo que no es un objeto")
			continue
		var c := PluginChanges.new()
		c.name = GmJson.str_field(item, "name", problems, null)
		c.from_version = GmJson.str_field(item, "from", problems, "")
		c.version = GmJson.str_field(item, "version", problems, "")
		c.lost = GmJson.str_list(item, "modified", problems)
		out.append(c)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins clean --dry-run` → PackedStringArray (los archivos de más).
static func parse_plugin_clean(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var files := GmJson.str_list(root.value, "files", problems)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(files)


## `plugins check` → Dictionary nombre → PackedStringArray ("res://ruta:línea: mensaje"),
## solo los plugins con errores.
static func parse_plugin_check(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var broken := {}
	for item: Variant in GmJson.arr_field(root.value, "plugins", problems, true):
		if not item is Dictionary:
			problems.append("plugins tiene algo que no es un objeto")
			continue
		var lines: PackedStringArray = []
		for e: Variant in GmJson.arr_field(item, "errors", problems, true):
			if e is Dictionary:
				var line := GmJson.int_field(e, "line", problems)
				lines.append("res://%s%s: %s" % [GmJson.str_field(e, "path", problems, null),
					(":%d" % line) if line > 0 else "", GmJson.str_field(e, "message", problems, "")])
		if not lines.is_empty():
			broken[GmJson.str_field(item, "name", problems, null)] = lines
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(broken)


## `plugins outdated` → Array[PluginUpdate].
static func parse_plugin_outdated(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var out: Array[PluginUpdate] = []
	for item: Variant in GmJson.arr_field(root.value, "plugins", problems, true):
		if not item is Dictionary:
			problems.append("plugins tiene algo que no es un objeto")
			continue
		var u := PluginUpdate.new()
		u.name = GmJson.str_field(item, "name", problems, null)
		u.source = GmJson.str_field(item, "source", problems, "")
		u.version = GmJson.str_field(item, "version", problems, "")
		u.latest = GmJson.str_field(item, "latest", problems, "")
		u.newer = GmJson.bool_field(item, "newer", problems, false)
		u.pinned = GmJson.bool_field(item, "pinned", problems, false)
		u.incompatible = GmJson.bool_field(item, "incompatible", problems, false)
		var blocked: Variant = item.get("blocked")
		if blocked is Dictionary:
			u.blocked_version = GmJson.str_field(blocked, "version", problems, "")
			u.blocked_min = GmJson.str_field(blocked, "godot_min", problems, "")
			u.blocked_max = GmJson.str_field(blocked, "godot_max", problems, "")
		var upstream: Variant = item.get("upstream")
		if upstream is Dictionary and not (upstream as Dictionary).is_empty():
			u.upstream_source = GmJson.str_field(upstream, "source", problems, null)
			u.upstream_version = GmJson.str_field(upstream, "version", problems, null)
			u.upstream_min = GmJson.str_field(upstream, "godot_min", problems, "")
			u.upstream_max = GmJson.str_field(upstream, "godot_max", problems, "")
			u.upstream_ok = GmJson.bool_field(upstream, "compatible", problems, false)
		out.append(u)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `plugins search` → {assets: Array[StoreAsset], pages: int}.
static func parse_plugin_search(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var problems: Array[String] = []
	var assets: Array[StoreAsset] = []
	for item: Variant in GmJson.arr_field(root.value, "assets", problems, true):
		if not item is Dictionary:
			problems.append("assets tiene algo que no es un objeto")
			continue
		var a := StoreAsset.new()
		a.source = GmJson.str_field(item, "source", problems, null)
		a.name = GmJson.str_field(item, "name", problems, a.source)
		a.publisher = GmJson.str_field(item, "publisher", problems, "")
		a.description = GmJson.str_field(item, "description", problems, "")
		a.license = GmJson.str_field(item, "license", problems, "")
		a.score = GmJson.int_field(item, "score", problems)
		a.store_url = GmJson.str_field(item, "store_url", problems, "")
		a.page_url = a.store_url
		# tags, thumbnail y kind: desde 2.4.5; antes no estaban.
		a.tags = GmJson.str_list(item, "tags", problems) if item.has("tags") else PackedStringArray()
		a.thumbnail = GmJson.str_field(item, "thumbnail", problems, "")
		a.kind = StoreAsset.kind_from(GmJson.str_field(item, "kind", problems, ""))
		a.unverified = GmJson.bool_field(item, "unverified", problems, false)
		assets.append(a)
	var pages := GmJson.int_field(root.value, "pages", problems)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success({"assets": assets, "pages": pages})


## `presets` → Array[PluginPreset].
static func parse_presets(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto con 'presets'", text)
	var problems: Array[String] = []
	var out: Array[PluginPreset] = []
	for item: Variant in GmJson.arr_field(root.value, "presets", problems, true):
		if not item is Dictionary:
			problems.append("presets tiene algo que no es un objeto")
			continue
		var p := PluginPreset.new()
		p.name = GmJson.str_field(item, "name", problems, null)
		p.path = GmJson.str_field(item, "path", problems, "")
		for pl: Variant in GmJson.arr_field(item, "plugins", problems, false):
			if pl is Dictionary:
				p.plugins.append({"name": GmJson.str_field(pl, "name", problems, ""), "source": GmJson.str_field(pl, "source", problems, ""),
					"version": GmJson.str_field(pl, "version", problems, "")})
		out.append(p)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)
