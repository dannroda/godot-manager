class_name PluginChanges
extends RefCounted
## Lo que cambiaría en el proyecto la actualización de un plugin, según
## `plugins update --dry-run`. Rutas relativas al proyecto.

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
