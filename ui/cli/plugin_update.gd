class_name PluginUpdate
extends RefCounted
## Un plugin de plugins.lock según `plugins outdated`.

var name := ""
var source := ""
## La instalada.
var version := ""
## La más nueva que anda con el Godot del proyecto ("" si ninguna).
var latest := ""
## `latest` es más nueva que la instalada.
var newer := false
var pinned := false
## La instalada ya no anda con el Godot del proyecto.
var incompatible := false
## La más nueva que no anda con el Godot del proyecto, si es más nueva que
## `latest` ("" si no hay), y qué Godot pide.
var blocked_version := ""
var blocked_min := ""
var blocked_max := ""
## De uno del Store: la más nueva del repo de GitHub de su ficha, si es más nueva
## que la del Store ("" si no), su fuente ("github:owner/repo"), qué Godot pide
## y si anda con el del proyecto.
var upstream_source := ""
var upstream_version := ""
var upstream_min := ""
var upstream_max := ""
var upstream_ok := false


## "Godot 4.6+", "Godot 4.3 a 4.5"…
func blocked_godot() -> String:
	return godot_range(blocked_min, blocked_max)


static func godot_range(low: String, high: String) -> String:
	if not low.is_empty() and not high.is_empty():
		return TranslationServer.translate("Godot %s a %s") % [low, high]
	if not low.is_empty():
		return "Godot %s+" % low
	if not high.is_empty():
		return TranslationServer.translate("Godot %s o anterior") % high
	return TranslationServer.translate("otra versión de Godot")
