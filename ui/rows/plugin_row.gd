class_name PluginRow
extends PanelContainer
## Una fila del panel de plugins de un proyecto: nombre, de dónde viene, avisos
## y los botones de lo que se puede hacer con él. Avisa con señales; quien la
## arma (ProjectPlugins) corre los comandos.

signal enabled_toggled(on: bool)
signal update_pressed
signal switch_pressed
signal rollback_pressed
signal link_pressed
signal pin_pressed
signal remove_pressed

## Uno sin carpeta solo se puede desactivar: el toggle queda apagado aunque no haya nada corriendo.
var _toggle_locked := false

@onready var _title: Label = %Title
@onready var _meta: Label = %Meta
@onready var _note: Label = %UpdateNote
@onready var _problems: VBoxContainer = %Problems
@onready var _enabled: CheckButton = %Enabled
@onready var _update: Button = %Update
@onready var _switch: Button = %Switch
@onready var _rollback: Button = %Rollback
@onready var _link: Button = %Link
@onready var _pin: Button = %Pin
@onready var _remove: Button = %Remove
@onready var _actions: HFlowContainer = $Box/Actions


func _ready() -> void:
	_enabled.toggled.connect(func(on: bool) -> void: enabled_toggled.emit(on))
	_update.pressed.connect(func() -> void: update_pressed.emit())
	_switch.pressed.connect(func() -> void: switch_pressed.emit())
	_rollback.pressed.connect(func() -> void: rollback_pressed.emit())
	_link.pressed.connect(func() -> void: link_pressed.emit())
	_pin.pressed.connect(func() -> void: pin_pressed.emit())
	_remove.pressed.connect(func() -> void: remove_pressed.emit())


## Llena la fila (una vez, recién agregada al árbol). `u`: lo último de
## `plugins outdated` para este plugin, o null. Los botones que no van se sacan.
func show_plugin(p: ProjectPlugin, u: PluginUpdate) -> void:
	var version := p.locked_version if p.pending or p.asset else p.version
	_title.text = p.display_name() + ("  " + version if not version.is_empty() else "")
	# La descripción va en el tooltip de la fila: en el panel ocupaba media pantalla.
	tooltip_text = _title.text + ("\n\n" + p.description if not p.description.is_empty() else "")
	var bits: PackedStringArray = []
	if p.pending:
		bits.append(tr("sin instalar"))
	elif p.asset:
		bits.append(tr("Recursos (sin plugin de editor)"))
		bits.append(ProjectPlugins.folders_summary(p.folders))
	else:
		bits.append("addons/" + p.id)
		if not p.author.is_empty():
			bits.append(p.author)
	if p.is_managed():
		bits.append(p.source)
		if p.pinned:
			bits.append(tr("fijado"))
	_meta.text = " · ".join(bits)
	_meta.tooltip_text = p.path if not p.asset else tr("No trae plugin.cfg: son archivos para el proyecto (arte, sonido, scripts…), no hay nada que activar.") + "\n\n" + "\n".join(p.folders)
	if u != null:
		var notes: PackedStringArray = []
		if u.newer:
			notes.append(tr("Nueva: %s") % u.latest)
		elif not u.latest.is_empty():
			notes.append(tr("Última: %s") % u.latest)
		if not u.blocked_version.is_empty():
			notes.append(tr("%s pide %s") % [u.blocked_version, u.blocked_godot()])
		if u.incompatible:
			notes.append(tr("la instalada no está verificada para el Godot del proyecto"))
		if not u.upstream_version.is_empty():
			notes.append(tr("En GitHub: %s") % u.upstream_version if u.upstream_ok
				else tr("En GitHub: %s (pide %s)") % [u.upstream_version, PluginUpdate.godot_range(u.upstream_min, u.upstream_max)])
		_note.text = " · ".join(notes)
		_note.visible = not notes.is_empty()
		# Al día y nada más que decir: en gris, el azul es para las novedades.
		if notes.size() == 1 and not u.newer and not u.latest.is_empty():
			_note.theme_type_variation = &"DimLabel"
	for problem in p.problems:
		var warn := Label.new()
		warn.name = "Problem"
		warn.text = "⚠ " + problem
		warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		warn.theme_type_variation = &"WarningLabel"
		_problems.add_child(warn)

	if p.pending or p.asset:
		_drop(_enabled)
	else:
		_enabled.set_pressed_no_signal(p.enabled)
		_toggle_locked = p.missing and not p.enabled
		_enabled.disabled = _toggle_locked
	if u != null and u.newer and not p.pinned:
		_update.tooltip_text = tr("Instala %s (no pisa archivos cambiados a mano)") % u.latest
	else:
		_drop(_update)
	if u != null and u.upstream_ok and not u.upstream_version.is_empty() and not p.pinned:
		_switch.tooltip_text = tr("Pasa a instalarlo desde %s: instala %s encima") % [u.upstream_source, u.upstream_version]
	else:
		_drop(_switch)
	if p.is_managed() and not p.rollback_version.is_empty():
		_rollback.tooltip_text = tr("Vuelve a %s, la versión de antes de la última actualización") % p.rollback_version
	else:
		_drop(_rollback)
	if p.is_managed() or p.missing:
		_drop(_link)
	if p.is_managed() and not p.pending:
		_pin.text = tr("Dejar de fijar") if p.pinned else tr("Fijar versión")
		_pin.tooltip_text = tr("Vuelve a seguir la versión más nueva que ande") if p.pinned \
			else tr("Queda en %s: Actualizar no lo toca") % p.locked_version
	else:
		_drop(_pin)
	if p.asset:
		_remove.text = tr("Desinstalar…")
		_remove.tooltip_text = tr("Borra sus carpetas")
	elif p.pending:
		_remove.text = tr("Quitar")
		_remove.tooltip_text = tr("Lo saca de plugins.json")
	else:
		_remove.text = tr("Quitar") if p.missing else tr("Desinstalar…")
		_remove.tooltip_text = tr("Lo saca de project.godot") if p.missing else tr("Lo desactiva y borra su carpeta")
	# Desinstalar borra carpetas; Quitar solo saca la entrada.
	if p.asset or not (p.pending or p.missing):
		_remove.theme_type_variation = &"DangerButton"


## Apaga los botones mientras corre un comando.
func set_busy(value: bool) -> void:
	# Los que quedan: _drop() sacó los que no van con este plugin.
	for b: BaseButton in _actions.get_children():
		b.disabled = value or (is_instance_valid(_enabled) and b == _enabled and _toggle_locked)


## Saca un botón que no va con este plugin (no queda oculto: los tests y el
## foco no lo encuentran).
func _drop(button: BaseButton) -> void:
	if button == _enabled:
		_enabled = null
	button.get_parent().remove_child(button)
	button.free()
