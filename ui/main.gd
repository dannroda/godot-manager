extends Control
## Ventana principal: barra lateral con el logo y las secciones, y la pantalla
## activa a la derecha.
## Al arrancar carga los Ajustes, los pasa a GmCli y prueba el binario; si
## falla, muestra la franja de error y las pantallas no llaman al CLI
## (escuchan GmCli.availability_changed).

const MIN_WINDOW_SIZE := Vector2i(820, 480)
## Atajos que resuelve cada pantalla (acciones del Input Map).
const SCREEN_SHORTCUTS: Array[StringName] = [&"gm_search", &"gm_refresh", &"gm_delete"]

var settings: AppSettings
## false: no carga los Ajustes ni prueba el CLI al arrancar (tests).
var check_cli_on_ready := true

@onready var _screens: Array[ScreenPanel] = [%ProjectsScreen, %InstalledScreen, %RemoteScreen, %SettingsScreen]
@onready var _nav: Array[Button] = [%NavProjects, %NavInstalled, %NavRemote, %Settings]
@onready var _banner: PanelContainer = %Banner
@onready var _banner_text: Label = %BannerText
@onready var _banner_retry: Button = %BannerRetry
@onready var _settings_screen: Control = %SettingsScreen
@onready var _output_panel: PanelContainer = %OutputPanel
@onready var _error_dialog: AcceptDialog = %ErrorDialog
@onready var _error_text: Label = %ErrorText
@onready var _unsaved_dialog: ConfirmationDialog = %UnsavedDialog
## La sección a la que se quería ir cuando se preguntó por Ajustes sin guardar.
var _leave_to := -1


## El idioma de Ajustes o, si no se eligió, inglés salvo que el sistema esté
## en español. Va en _init, antes de que los hijos armen sus textos.
func _init() -> void:
	TranslationServer.set_locale(ui_locale(OS.get_locale_language(), AppSettings.load_from().language))


## Los textos fuente están en español; cualquier otro idioma ve el inglés.
static func ui_locale(os_language: String, chosen := "") -> String:
	if chosen in ["es", "en"]:
		return chosen
	return "es" if os_language == "es" else "en"


func _ready() -> void:
	_setup_window()
	for i in _nav.size():
		_nav[i].pressed.connect(_show_screen.bind(i))
	_show_screen(0)

	%BannerSettings.pressed.connect(_open_settings)
	_banner_retry.pressed.connect(_check_cli)
	_settings_screen.update_banner = %UpdateBanner
	_settings_screen.saved.connect(func(s: AppSettings) -> void:
		settings = s
		%ProjectsScreen.set_projects_dir(s.projects_dir)
		_check_cli())
	GmCli.availability_changed.connect(_on_availability_changed)
	GmCli.job_finished.connect(_on_job_finished)
	for screen: Control in [%RemoteScreen, %InstalledScreen, %ProjectsScreen]:
		screen.install_requested.connect(func(args: PackedStringArray, title: String) -> void:
			%JobPanel.run(args, title))
	var show_count := func(n: int) -> void: %ProjectsCount.text = str(n) if n > 0 else ""
	%ProjectsScreen.count_changed.connect(show_count)
	# La lista ya se cargó en el _ready de la pantalla, antes de conectar.
	show_count.call(%ProjectsScreen.entries.size())
	%InstalledScreen.summary_changed.connect(_on_versions_summary)
	%InstalledScreen.projects_using = func(version: String) -> PackedStringArray:
		return ProjectStatus.names_using(version, %ProjectsScreen.entries, %ProjectsScreen.statuses)
	%ProjectsScreen.error_reported.connect(show_cli_error)
	%ProjectsScreen.job_started.connect(func(job: CliJob, title: String) -> void:
		%JobPanel.track(job, title))
	%UpdateBanner.update_requested.connect(_run_update)
	%InstalledScreen.tab_requested.connect(func(tab: StringName) -> void:
		var target: Control = {&"projects": %ProjectsScreen, &"installed": %InstalledScreen,
			&"remote": %RemoteScreen}.get(tab)
		if target != null:
			_show_screen(_screens.find(target)))
	_unsaved_dialog.add_button(tr("Descartar"), true, "discard")
	_unsaved_dialog.confirmed.connect(func() -> void:
		_settings_screen.save()
		_show_screen(_leave_to))
	_unsaved_dialog.custom_action.connect(func(_a: StringName) -> void:
		_unsaved_dialog.hide()
		_settings_screen.open_with(settings)
		_show_screen(_leave_to))
	_unsaved_dialog.canceled.connect(func() -> void:
		_nav[_screens.find(_settings_screen)].button_pressed = true)
	_error_dialog.add_button(tr("Ver salida"), true, "show_output")
	_error_dialog.custom_action.connect(func(action: StringName) -> void:
		if action == &"show_output":
			_error_dialog.hide()
			_output_panel.expand())

	_connect_splits()
	if not check_cli_on_ready:
		settings = AppSettings.new()
		return
	settings = AppSettings.load_from()
	_apply_split_offsets()
	settings.apply_to(GmCli)
	%ProjectsScreen.set_projects_dir(settings.projects_dir)
	_check_cli()


## Ctrl+Tab / Ctrl+Shift+Tab (también Ctrl+RePág/AvPág) cambian de sección.
## Va en _input porque si no la navegación de foco se come el Tab.
func _input(event: InputEvent) -> void:
	if _dialog_open() or not event is InputEventKey:
		return
	var step := 0
	if event.is_action_pressed(&"gm_next_tab", true, true):
		step = 1
	elif event.is_action_pressed(&"gm_prev_tab", true, true):
		step = -1
	if step != 0:
		_show_screen(posmod(current_screen() + step, _screens.size()))
		get_viewport().set_input_as_handled()


## Ctrl+F, F5 y Supr: los maneja la sección visible (`handle_shortcut`). En
## _unhandled_input, así un campo de texto con foco se queda con Supr.
func _unhandled_input(event: InputEvent) -> void:
	if _dialog_open() or not event is InputEventKey:
		return
	for action: StringName in SCREEN_SHORTCUTS:
		if event.is_action_pressed(action, false, true):
			var screen := _screens[current_screen()]
			if screen.handle_shortcut(action):
				get_viewport().set_input_as_handled()
			return


## Hay un diálogo abierto: los atajos no tocan la pantalla de atrás. Los
## diálogos son ventanas nativas (embed_subwindows=false), salvo en headless.
func _dialog_open() -> bool:
	for w: Node in find_children("*", "Window", true, false):
		if (w as Window).visible:
			return true
	return false


func current_screen() -> int:
	return _nav.find(_nav[0].button_group.get_pressed_button())


func _show_screen(index: int) -> void:
	# Salir de Ajustes con cambios: pregunta antes (guardar, descartar o seguir).
	var leaving_settings := _settings_screen.visible and _screens[index] != _settings_screen
	if leaving_settings and _settings_screen.has_changes():
		_leave_to = index
		_unsaved_dialog.popup_centered()
		_unsaved_dialog.get_cancel_button().grab_focus()
		return
	# button_pressed suelta las otras del grupo (set_pressed_no_signal no) y no
	# emite `pressed`, así que no vuelve a entrar acá.
	_nav[index].button_pressed = true
	# Ajustes se llena con lo guardado cada vez que se entra: lo que no se
	# guardó se descarta.
	if _screens[index] == _settings_screen and settings != null:
		_settings_screen.open_with(settings)
	for i in _screens.size():
		_screens[i].visible = i == index
	# Al cambiar de sección con el teclado, el foco va a su lista (o búsqueda).
	var screen := _screens[index]
	screen.focus_list.call_deferred()


func _open_settings() -> void:
	_show_screen(_screens.find(_settings_screen))


func _managed_splits() -> Dictionary:
	return {
		"sidebar": %Layout,
		"projects": (%ProjectsScreen as ScreenPanel).split_container(),
		"installed": (%InstalledScreen as ScreenPanel).split_container(),
		"remote": (%RemoteScreen as ScreenPanel).split_container(),
	}


func _connect_splits() -> void:
	var splits := _managed_splits()
	for key: String in splits:
		var split: HSplitContainer = splits[key]
		split.drag_ended.connect(_on_split_drag_ended.bind(key, split))


func _apply_split_offsets() -> void:
	if settings == null:
		return
	var splits := _managed_splits()
	for key: String in splits:
		if settings.split_offsets.has(key):
			(splits[key] as HSplitContainer).split_offset = int(settings.split_offsets[key])


func _on_split_drag_ended(key: String, split: HSplitContainer) -> void:
	if settings == null:
		return
	settings.split_offsets[key] = split.split_offset
	if check_cli_on_ready:
		settings.save()


func _check_cli() -> void:
	_banner_retry.disabled = true
	await GmCli.check()
	if not is_instance_valid(self):
		return
	_banner_retry.disabled = false


## Aviso con el mensaje del CLI tal cual. Los jobs del chequeo de versión no
## avisan (ya los muestra la franja) y los que la pantalla maneja tampoco;
## `needs_confirmation` no es un error: lo pregunta el panel de progreso.
func _on_job_finished(job: CliJob) -> void:
	if not job.notify_on_error or job.args == GmCommands.cli_version():
		return
	var err := GmParse.job_error(job)
	if err == null or err.code == "needs_confirmation":
		return
	show_cli_error(err.message)


func show_cli_error(message: String) -> void:
	_error_text.text = message
	_error_dialog.popup_centered()
	_error_dialog.get_ok_button().grab_focus()


func _on_availability_changed(ok: bool, message: String) -> void:
	_banner.visible = not ok
	# Abajo, con la default: arriba le cortaba el título a la barra lateral.
	%AppVersion.visible = not GmCli.cli_version.is_empty()
	%AppVersion.text = tr("godot-manager %s") % GmCli.cli_version
	%AppVersion.tooltip_text = %AppVersion.text
	_banner_text.text = message
	# Versiones carga sola al mostrarse; acá se pide antes para que la barra
	# lateral tenga la default y las actualizaciones desde el arranque.
	if ok:
		%InstalledScreen.refresh()
	if ok and not %UpdateBanner.updated:
		%UpdateBanner.check_if_due(settings)


## Barra lateral: la default abajo y un badge con las versiones que tienen
## una más nueva de su serie.
func _on_versions_summary(default_name: String, updates: int) -> void:
	%DefaultVersion.visible = not default_name.is_empty()
	%DefaultVersion.text = tr("Por defecto: %s") % default_name
	%DefaultVersion.tooltip_text = %DefaultVersion.text
	%UpdatesBadge.visible = updates > 0
	%UpdatesBadge.text = str(updates)


## Actualiza godot-manager en el panel de progreso; al terminar, el CLI ya es
## otro: se vuelve a probar (versión nueva) y la franja ofrece reiniciar.
func _run_update(args: PackedStringArray, title: String) -> void:
	var job: CliJob = %JobPanel.run(args, title)
	if job == null:
		return
	if not job.is_done():
		await job.finished
	if not is_instance_valid(self):
		return
	%UpdateBanner.on_update_finished(job)
	if job.succeeded():
		_check_cli()


var _scale_factor := 1.0


func _exit_tree() -> void:
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _on_node_added(n: Node) -> void:
	if n is Window and n != get_window():
		(n as Window).content_scale_factor = _scale_factor


## Escala la interfaz en pantallas HiDPI, como hace el Project Manager con su
## "auto" de escala, y fija el tamaño mínimo de la ventana.
func _setup_window() -> void:
	var window := get_window()
	_scale_factor = ui_scale_for(DisplayServer.screen_get_scale(), DisplayServer.screen_get_dpi())
	var factor := _scale_factor
	window.content_scale_factor = factor
	# Los diálogos son ventanas nativas y no heredan la escala: se la pone cada una.
	for w: Node in find_children("*", "Window", true, false):
		(w as Window).content_scale_factor = factor
	if not get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.connect(_on_node_added)
	window.min_size = Vector2i(Vector2(MIN_WINDOW_SIZE) * factor)
	if factor > 1.0 and not window.mode in [Window.MODE_MAXIMIZED, Window.MODE_FULLSCREEN]:
		var screen := DisplayServer.window_get_current_screen()
		var usable := DisplayServer.screen_get_usable_rect(screen)
		var wanted := Vector2i(Vector2(window.size) * factor).min(usable.size)
		window.size = wanted
		window.position = usable.position + Vector2i(Vector2(usable.size - wanted) * 0.5)


## screen_get_scale() solo da algo distinto de 1 en macOS y Wayland; en X11 y
## Windows se mira el DPI, con los mismos cortes que el editor.
static func ui_scale_for(screen_scale: float, dpi: int) -> float:
	if screen_scale > 1.0:
		return screen_scale
	if dpi >= 192:
		return 2.0
	if dpi >= 144:
		return 1.5
	return 1.0
