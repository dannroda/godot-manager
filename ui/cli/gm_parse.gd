class_name GmParse
extends RefCounted
## JSON del CLI → clases tipadas. Nunca falla con un crash: si la salida no es
## la esperada devuelve un GmResult con error `bad_output` y el texto original
## (recortado).

const MAX_ORIGINAL := 300
const MIN_CLI_MAJOR := 2
## Error propio: el binario no es un godot-manager 2.x.
const OLD_CLI := "old_cli"

const STAGES := {"dev": 0, "alpha": 1, "beta": 2, "rc": 3, "stable": 4}


## `list` → Array[InstalledVersion].
static func parse_list(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto con 'versions'", text)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var default_name := GmJson.str_field(d, "default", problems, "")
	var out: Array[InstalledVersion] = []
	var items := GmJson.arr_field(d, "versions", problems, true)
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("versions[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var v := InstalledVersion.new()
		v.name = GmJson.str_field(item, "name", problems, null)
		v.path = GmJson.str_field(item, "path", problems, null)
		v.is_default = GmJson.bool_field(item, "default", problems, v.name == default_name and not v.name.is_empty())
		v.mono = GmJson.bool_field(item, "mono", problems, false)
		v.debug_symbols = GmJson.bool_field(item, "debug_symbols", problems, false)
		v.tag = GmJson.str_field(item, "tag", problems, "")
		v.custom = GmJson.bool_field(item, "custom", problems, false)
		v.templates_dir = GmJson.str_field(item, "templates_dir", problems, "")
		v.template_platforms = GmJson.str_list(item, "template_platforms", problems)
		v.template_kinds = GmJson.str_list(item, "template_kinds", problems)
		out.append(v)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `list-remote` → Array[RemoteVersion], en el orden del CLI.
static func parse_remote(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Array:
		return GmJson.bad("se esperaba una lista de releases", text)
	var items: Array = root.value
	var problems: Array[String] = []
	var out: Array[RemoteVersion] = []
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var r := RemoteVersion.new()
		r.tag = GmJson.str_field(item, "tag", problems, null)
		r.prerelease = GmJson.bool_field(item, "prerelease", problems, false)
		r.published_at = GmJson.str_field(item, "published_at", problems, "")
		# Si falta algún campo opcional, se asume disponible por defecto.
		# deja la opción habilitada y, si no existe, lo dice el CLI.
		r.editor = GmJson.bool_field(item, "editor", problems, true)
		r.mono = GmJson.bool_field(item, "mono", problems, true)
		r.debug_symbols = GmJson.bool_field(item, "debug_symbols", problems, true)
		r.templates = GmJson.bool_field(item, "templates", problems, true)
		r.mono_templates = GmJson.bool_field(item, "mono_templates", problems, true)
		r.editor_size = GmJson.int_field(item, "editor_size", problems)
		r.mono_size = GmJson.int_field(item, "mono_size", problems)
		r.templates_size = GmJson.int_field(item, "templates_size", problems)
		r.url = GmJson.str_field(item, "url", problems, "")
		out.append(r)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `which` → Resolution.
static func parse_which(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto", text)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var r := Resolution.new()
	r.path = GmJson.str_field(d, "path", problems, null)
	r.version = GmJson.str_field(d, "version", problems, null)
	r.source = GmJson.str_field(d, "source", problems, "")
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(r)


## `self-update --check` → UpdateInfo.
static func parse_update_check(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto", text)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var u := UpdateInfo.new()
	u.current = GmJson.str_field(d, "current", problems, null)
	u.latest = GmJson.str_field(d, "latest", problems, null)
	u.update_available = GmJson.bool_field(d, "update_available", problems, false)
	u.can_update = GmJson.bool_field(d, "can_update", problems, false)
	u.reason = GmJson.str_field(d, "reason", problems, "")
	u.url = GmJson.str_field(d, "url", problems, "")
	u.dir = GmJson.str_field(d, "dir", problems, "")
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(u)


## `outdated` → Array[VersionUpdate].
static func parse_outdated(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto con 'updates'", text)
	var problems: Array[String] = []
	var out: Array[VersionUpdate] = []
	var items := GmJson.arr_field(root.value, "updates", problems, true)
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("updates[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var u := VersionUpdate.new()
		u.version = GmJson.str_field(item, "version", problems, null)
		u.latest = GmJson.str_field(item, "latest", problems, null)
		u.installed = GmJson.bool_field(item, "installed", problems, false)
		u.url = GmJson.str_field(item, "url", problems, "")
		out.append(u)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(out)


## `prune` → PruneReport (con --dry-run o sin).
static func parse_prune(text: String) -> GmResult:
	var root := parse_ok(text)
	if not root.ok:
		return root
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var report := PruneReport.new()
	report.total = GmJson.int_field(d, "total", problems)
	report.removed = GmJson.bool_field(d, "removed", problems, false)
	var items := GmJson.arr_field(d, "versions", problems, true)
	for i in items.size():
		if not items[i] is Dictionary:
			problems.append("versions[%d] no es un objeto" % i)
			continue
		var item: Dictionary = items[i]
		var c := PruneReport.Candidate.new()
		c.version = GmJson.str_field(item, "version", problems, null)
		c.size = GmJson.int_field(item, "size", problems)
		c.templates_dir = GmJson.str_field(item, "templates_dir", problems, "")
		c.templates_size = GmJson.int_field(item, "templates_size", problems)
		report.candidates.append(c)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(report)


## `path` → PathStatus.
static func parse_path(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto", text)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var st := PathStatus.new()
	st.dir = GmJson.str_field(d, "dir", problems, null)
	st.on_path = GmJson.bool_field(d, "on_path", problems, false)
	st.target = GmJson.str_field(d, "target", problems, "")
	st.managed = GmJson.str_field(d, "managed", problems, "")
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(st)


## Salida de `dirs` → Dictionary con godot_dir, default_godot_dir (puede venir
## vacía si el CLI no la sabe) y custom.
static func parse_dirs(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un objeto", text)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var dirs := {
		"godot_dir": GmJson.str_field(d, "godot_dir", problems, null),
		"default_godot_dir": GmJson.str_field(d, "default_godot_dir", problems, ""),
		"custom": GmJson.bool_field(d, "custom", problems, false),
	}
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), text)
	return GmResult.success(dirs)


## Respuesta {"ok":true,…} de set, set-local, add, remove, launch/run --detach
## → el Dictionary entero.
static func parse_ok(text: String) -> GmResult:
	var root := _parse_json(text)
	if not root.ok:
		return root
	if not root.value is Dictionary or (root.value as Dictionary).get("ok") != true:
		return GmJson.bad("se esperaba {\"ok\":true,…}", text)
	return GmResult.success(root.value)


## Una línea de install / templates / symbols → CliEvent. Un evento `error`
## es un resultado válido (ok) con kind ERROR; solo una línea ilegible da error.
static func parse_event(line: String) -> GmResult:
	var root := _parse_json(line)
	if not root.ok:
		# {"error":{…}} suelto (por ejemplo, invalid_args antes de empezar).
		if root.error.code != CliError.BAD_OUTPUT:
			var err_ev := CliEvent.new()
			err_ev.kind = CliEvent.Kind.ERROR
			err_ev.error = root.error
			return GmResult.success(err_ev)
		return root
	if not root.value is Dictionary:
		return GmJson.bad("se esperaba un evento", line)
	var d: Dictionary = root.value
	var problems: Array[String] = []
	var ev := CliEvent.new()
	match GmJson.str_field(d, "event", problems, null):
		"step":
			ev.kind = CliEvent.Kind.STEP
			ev.message = GmJson.str_field(d, "message", problems, "")
		"warn":
			ev.kind = CliEvent.Kind.WARN
			ev.message = GmJson.str_field(d, "message", problems, "")
		"download":
			ev.kind = CliEvent.Kind.DOWNLOAD
			ev.file = GmJson.str_field(d, "file", problems, "")
			ev.done = GmJson.int_field(d, "done", problems)
			ev.total = GmJson.int_field(d, "total", problems)
		"done":
			ev.kind = CliEvent.Kind.DONE
			ev.data = d
		"error":
			ev.kind = CliEvent.Kind.ERROR
			ev.error = GmJson.error_from(d)
		var other:
			if problems.is_empty():
				problems.append("evento desconocido '%s'" % other)
	if not problems.is_empty():
		return GmJson.bad("; ".join(problems), line)
	return GmResult.success(ev)


## Resultado de `godot-manager version` → la versión del CLI ("2.1.0").
## La 1.x (bash) no tiene `version`: sale con error o imprime el uso; eso y
## cualquier versión < 2 dan el error `old_cli`.
static func parse_cli_version(job: CliJob) -> GmResult:
	if job.start_error != null:
		return GmResult.failure(job.start_error)
	var first := job.stdout.strip_edges().get_slice("\n", 0).strip_edges().trim_prefix("v")
	var looks_like_version := first.is_valid_float() or (first.get_slice(".", 0).is_valid_int() and first.contains("."))
	if job.exit_code == 0 and looks_like_version:
		var major := first.get_slice(".", 0).to_int()
		if major >= MIN_CLI_MAJOR:
			return GmResult.success(first)
		return GmResult.failure(CliError.make(OLD_CLI,
			TranslationServer.translate("Este godot-manager es la versión %s; la UI necesita la %d.x o más nueva.") % [first, MIN_CLI_MAJOR]))
	var output := (job.stdout + job.stderr).strip_edges()
	if output.length() > MAX_ORIGINAL:
		output = output.left(MAX_ORIGINAL) + "…"
	var msg := TranslationServer.translate("Este godot-manager no entiende 'version': parece una versión vieja (la 1.x, en bash). La UI necesita la %d.x o más nueva.") % MIN_CLI_MAJOR
	if job.cancelled:
		msg = TranslationServer.translate("Se canceló la prueba de godot-manager.")
	if not output.is_empty():
		msg += TranslationServer.translate("\nSalida (código %d):\n%s") % [job.exit_code, output]
	return GmResult.failure(CliError.make(OLD_CLI, msg))


## El error de un job que falló, para mostrarlo tal cual: el que no lo dejó
## arrancar; si no, el último {"error":…} o evento error de stdout; si no, el
## stderr (sin el prefijo "Error: "); si no, el código de salida.
## null si el job terminó bien o se canceló.
static func job_error(job: CliJob) -> CliError:
	if job.start_error != null:
		return job.start_error
	if job.cancelled or job.exit_code == 0:
		return null
	var lines := job.stdout.strip_edges().split("\n", false)
	if not lines.is_empty():
		var last := lines[lines.size() - 1]
		var ev := parse_event(last)
		if ev.ok and (ev.value as CliEvent).kind == CliEvent.Kind.ERROR:
			return (ev.value as CliEvent).error
		# list / which salen en varias líneas: probar con todo stdout.
		var whole := _parse_json(job.stdout)
		if not whole.ok and whole.error.code != CliError.BAD_OUTPUT:
			return whole.error
	var err := job.stderr.strip_edges()
	if not err.is_empty():
		return CliError.make(CliError.EXIT_CODE, err.trim_prefix("Error: ").trim_prefix("error: "))
	return CliError.make(CliError.EXIT_CODE, TranslationServer.translate("godot-manager terminó con código %d sin decir por qué.") % job.exit_code)


## "4.8.1-beta3" → [4, 8, 1, 0]; "3.2.3.1-rc2" → [3, 2, 3, 1].
static func version_numbers(tag: String) -> PackedInt32Array:
	var nums: PackedInt32Array = [0, 0, 0, 0]
	var parts := tag.get_slice("-", 0).split(".")
	for i in mini(parts.size(), 4):
		nums[i] = parts[i].to_int() if parts[i].is_valid_int() else 0
	return nums


## Clave para ordenar tags de más vieja a más nueva:
## [mayor, menor, parche, revisión, etapa (dev<alpha<beta<rc<stable), número de etapa].
static func version_sort_key(tag: String) -> Array[int]:
	var nums := version_numbers(tag)
	var stage := STAGES["stable"] as int
	var stage_num := 0
	var suffix := tag.get_slice("-", 1) if tag.contains("-") else "stable"
	for s: String in STAGES:
		if suffix.begins_with(s):
			stage = STAGES[s]
			var rest := suffix.substr(s.length())
			stage_num = rest.to_int() if rest.is_valid_int() else 0
			break
	return [nums[0], nums[1], nums[2], nums[3], stage, stage_num]


## true si `a` es una versión más nueva que `b`.
static func is_newer(a: String, b: String) -> bool:
	var ka := version_sort_key(a)
	var kb := version_sort_key(b)
	for i in ka.size():
		if ka[i] != kb[i]:
			return ka[i] > kb[i]
	return false


# --- Internos -----------------------------------------------------------------

## Parsea el texto entero. {"error":{…}} → failure con el CliError del CLI.
static func _parse_json(text: String) -> GmResult:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return GmResult.failure(CliError.make(CliError.BAD_OUTPUT, TranslationServer.translate("el CLI no devolvió nada")))
	var json := JSON.new()
	if json.parse(trimmed) != OK:
		var why := json.get_error_message()
		if why.length() > 80:
			why = why.left(80) + "…"
		return GmJson.bad("JSON inválido (%s, línea %d)" % [why, json.get_error_line()], text)
	var data: Variant = json.data
	if data is Dictionary and (data as Dictionary).has("error"):
		var err: Variant = (data as Dictionary)["error"]
		if err is Dictionary:
			return GmResult.failure(GmJson.error_from(err))
		return GmJson.bad("'error' no es un objeto", text)
	return GmResult.success(data)

