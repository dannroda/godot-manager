class_name GmJson
extends RefCounted
## Lectura tipada y segura de campos JSON para GmParse.

const MAX_ORIGINAL := 240


static func error_from(d: Dictionary) -> CliError:
	var extra := d.duplicate()
	extra.erase("code")
	extra.erase("message")
	extra.erase("event")
	var code: Variant = d.get("code", "")
	var message: Variant = d.get("message", "")
	return CliError.make(str(code), str(message), extra)


static func bad(why: String, original: String) -> GmResult:
	var shown := original.strip_edges()
	if shown.length() > MAX_ORIGINAL:
		shown = shown.left(MAX_ORIGINAL) + "…"
	var msg := TranslationServer.translate("Salida inesperada del CLI: %s\n%s") % [why, shown]
	return GmResult.failure(CliError.make(CliError.BAD_OUTPUT, msg, {"original": original}))


## `fallback` null = campo obligatorio.
static func str_field(d: Dictionary, key: String, problems: Array[String], fallback: Variant) -> String:
	if not d.has(key) or d[key] == null:
		if fallback == null:
			problems.append("falta '%s'" % key)
			return ""
		return fallback
	if not d[key] is String:
		problems.append("'%s' no es texto" % key)
		return ""
	return d[key]


static func bool_field(d: Dictionary, key: String, problems: Array[String], fallback: bool) -> bool:
	if not d.has(key) or d[key] == null:
		return fallback
	if not d[key] is bool:
		problems.append("'%s' no es true/false" % key)
		return fallback
	return d[key]


## Números del JSON (llegan como float) a int; falta → 0.
static func int_field(d: Dictionary, key: String, problems: Array[String]) -> int:
	if not d.has(key) or d[key] == null:
		return 0
	var v: Variant = d[key]
	if v is int:
		return v
	if v is float and is_equal_approx(v, roundf(v)):
		return int(v)
	problems.append("'%s' no es un entero" % key)
	return 0


static func arr_field(d: Dictionary, key: String, problems: Array[String], required: bool) -> Array:
	if not d.has(key) or d[key] == null:
		if required:
			problems.append("falta '%s'" % key)
		return []
	if not d[key] is Array:
		problems.append("'%s' no es una lista" % key)
		return []
	return d[key]


static func str_list(d: Dictionary, key: String, problems: Array[String]) -> PackedStringArray:
	var out: PackedStringArray = []
	for item: Variant in arr_field(d, key, problems, false):
		if item is String:
			out.append(item)
		else:
			problems.append("'%s' tiene algo que no es texto" % key)
			break
	return out
