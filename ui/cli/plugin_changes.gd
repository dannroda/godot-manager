class_name PluginChanges
extends RefCounted
## Lo que cambiaría en el proyecto una operación sobre un plugin: la
## actualización (`plugins update --dry-run`) o volver atrás
## (`plugins rollback --dry-run`). Rutas relativas al proyecto.

var name := ""
var from_version := ""
var version := ""
## No existían: se crean.
var added: PackedStringArray = []
## Existen y se reemplazan.
var changed: PackedStringArray = []
## La versión nueva ya no los trae: se borran.
var removed: PackedStringArray = []
## Se cambiaron a mano y la versión nueva no los cambia: quedan como están.
var kept: PackedStringArray = []
## Se pisan solo con --force: ruta → por qué ("exists": no es de nadie,
## "modified": se cambió a mano, "owned": es de otro plugin).
var conflicts := {}
## Rollback: se cambiaron a mano después de actualizar y se pierden.
var lost: PackedStringArray = []
## Lo que cambió en la versión nueva, en BBCode (`notes_bbcode`) o Markdown.
var notes := ""
var notes_bbcode := false
