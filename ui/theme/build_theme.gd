extends SceneTree
## Genera res://theme/app_theme.tres: paleta oscura para toda la app (tipos
## base de Godot y variaciones propias). Se aplica a todo el proyecto mediante
## gui/theme/custom en project.godot (ventanas, diálogos, popups y tooltips).
## Uso: godot --headless --path . --script res://theme/build_theme.gd

const OUT := "res://theme/app_theme.tres"

const RADIUS := 3
const BG := Color("#15171b")
const SIDEBAR := Color("#1b1e23")
const SURFACE := Color("#21252c")
const SURFACE_HOVER := Color("#2a3039")
const SURFACE_PRESSED := Color("#1a1e24")
const INPUT_BG := Color("#121418")
const LINE := Color("#272b31")
const LINE_STRONG := Color("#363c46")
const NAV_ACTIVE := Color("#262b33")
const TEXT := Color("#e8eaed")
const TEXT_DIM := Color("#b8bec7")
const TEXT_MUTED := Color("#828994")
const ACCENT := Color("#70bafa")
const ON_ACCENT := Color("#0f1a24")
## Colores de estado: errores y acciones que borran, avisos, resultados bien.
const DANGER := Color("#ff8a80")
const WARNING := Color("#ffb44d")
const SUCCESS := Color("#8fd18f")
const OUTPUT_DIM := Color("#8b919b")


func _init() -> void:
	var t := Theme.new()

	# Inter en toda la app; los títulos, con peso 600 (es una fuente variable).
	# JetBrains Mono para versiones y comandos. Licencias: theme/fonts/*-OFL.txt.
	var inter: FontFile = load("res://theme/fonts/InterVariable.ttf")
	t.default_font = inter
	var strong := FontVariation.new()
	strong.base_font = inter
	strong.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 600}
	var mono: FontFile = load("res://theme/fonts/JetBrainsMono-Regular.ttf")

	_style_base_controls(t)

	_variant(t, "DimLabel", "Label")
	t.set_color("font_color", "DimLabel", Color(1, 1, 1, 0.6))
	_variant(t, "TitleLabel", "Label")
	t.set_font_size("font_size", "TitleLabel", 18)
	t.set_font("font", "TitleLabel", strong)
	# Nombre de una versión (filas de Versiones y Descargar).
	_variant(t, "VersionLabel", "Label")
	t.set_font_size("font_size", "VersionLabel", 16)
	t.set_font("font", "VersionLabel", mono)
	_variant(t, "CommandLabel", "Label")
	t.set_font("font", "CommandLabel", mono)

	_variant(t, "SectionTitle", "Label")
	t.set_font_size("font_size", "SectionTitle", 17)
	t.set_color("font_color", "SectionTitle", Color(1, 1, 1, 1))
	t.set_font("font", "SectionTitle", strong)

	_variant(t, "AccentButton", "Button")
	t.set_stylebox("normal", "AccentButton", _box(ACCENT, RADIUS + 3, 12, 6))
	t.set_stylebox("hover", "AccentButton", _box(ACCENT.lightened(0.15), RADIUS + 3, 12, 6))
	t.set_stylebox("pressed", "AccentButton", _box(ACCENT.darkened(0.15), RADIUS + 3, 12, 6))
	t.set_stylebox("disabled", "AccentButton", _box(Color("#2a3a4a"), RADIUS + 3, 12, 6))
	t.set_stylebox("focus", "AccentButton", _focus_ring(RADIUS + 3, ACCENT.lightened(0.35)))
	for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
			"font_hover_pressed_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		t.set_color(c, "AccentButton", ON_ACCENT)
	t.set_color("font_disabled_color", "AccentButton", Color("#7c91a6"))
	t.set_color("icon_disabled_color", "AccentButton", Color("#7c91a6"))

	_variant(t, "AppBackground", "Panel")
	t.set_stylebox("panel", "AppBackground", _box(BG, 0))
	_variant(t, "Sidebar", "PanelContainer")
	var side := _box(SIDEBAR, 0, 12, 18)
	side.border_width_right = 1
	side.border_color = LINE
	t.set_stylebox("panel", "Sidebar", side)
	_variant(t, "JobCard", "PanelContainer")
	var card := _box(Color("#181b20"), RADIUS + 7, 12, 12)
	card.set_border_width_all(1)
	card.border_color = Color("#2c3139")
	t.set_stylebox("panel", "JobCard", card)
	_variant(t, "JobProgress", "ProgressBar")
	t.set_stylebox("background", "JobProgress", _box(Color("#2c3139"), 2, 0, 0))
	t.set_stylebox("fill", "JobProgress", _box(ACCENT, 2, 0, 0))
	_variant(t, "JobTitle", "Label")
	t.set_font_size("font_size", "JobTitle", 14)
	t.set_font("font", "JobTitle", strong)
	t.set_color("font_color", "JobTitle", TEXT)
	# Contador gris y badge ámbar (actualizaciones) a la derecha de la sección.
	_variant(t, "NavCount", "Label")
	t.set_font_size("font_size", "NavCount", 13)
	t.set_color("font_color", "NavCount", Color("#9aa1ab"))
	_variant(t, "NavBadge", "Label")
	t.set_font_size("font_size", "NavBadge", 12)
	t.set_color("font_color", "NavBadge", Color("#1d1405"))
	t.set_stylebox("normal", "NavBadge", _box(Color("#f0a24a"), 9, 7, 0))
	_variant(t, "BrandLabel", "Label")
	t.set_font_size("font_size", "BrandLabel", 16)
	t.set_font("font", "BrandLabel", strong)
	t.set_color("font_color", "BrandLabel", TEXT)

	# Entradas de la barra lateral: planas, la activa (pressed) con fondo.
	_variant(t, "NavButton", "Button")
	t.set_stylebox("normal", "NavButton", _box(Color.TRANSPARENT, RADIUS + 5, 10, 9))
	t.set_stylebox("hover", "NavButton", _box(Color(1, 1, 1, 0.05), RADIUS + 5, 10, 9))
	t.set_stylebox("pressed", "NavButton", _box(NAV_ACTIVE, RADIUS + 5, 10, 9))
	t.set_stylebox("hover_pressed", "NavButton", _box(NAV_ACTIVE, RADIUS + 5, 10, 9))
	var nav_focus := _box(Color.TRANSPARENT, RADIUS + 5)
	nav_focus.draw_center = false
	nav_focus.set_border_width_all(1)
	nav_focus.border_color = ACCENT
	t.set_stylebox("focus", "NavButton", nav_focus)
	t.set_constant("h_separation", "NavButton", 10)
	for c: String in ["font_color", "icon_normal_color"]:
		t.set_color(c, "NavButton", TEXT_DIM)
	for c: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color",
			"icon_focus_color"]:
		t.set_color(c, "NavButton", Color.WHITE)

	_variant(t, "TopBar", "PanelContainer")
	var top := StyleBoxEmpty.new()
	top.content_margin_left = 12
	top.content_margin_right = 12
	top.content_margin_top = 6
	top.content_margin_bottom = 6
	t.set_stylebox("panel", "TopBar", top)
	_variant(t, "ScreenPanel", "PanelContainer")
	t.set_stylebox("panel", "ScreenPanel", StyleBoxEmpty.new())
	_variant(t, "GroupTitle", "Label")
	t.set_font_size("font_size", "GroupTitle", 13)
	t.set_color("font_color", "GroupTitle", Color("#9aa1ab"))
	var group := StyleBoxEmpty.new()
	group.content_margin_left = 12
	group.content_margin_top = 10
	group.content_margin_bottom = 2
	t.set_stylebox("normal", "GroupTitle", group)
	_variant(t, "ScreenTitle", "Label")
	t.set_font_size("font_size", "ScreenTitle", 22)
	t.set_font("font", "ScreenTitle", strong)
	t.set_color("font_color", "ScreenTitle", TEXT)
	# Panel de la derecha con lo seleccionado y sus acciones.
	_variant(t, "Inspector", "PanelContainer")
	var insp := _box(SIDEBAR, RADIUS + 5, 16, 16)
	insp.set_border_width_all(1)
	insp.border_color = LINE
	t.set_stylebox("panel", "Inspector", insp)
	_variant(t, "ListPanel", "PanelContainer")
	t.set_stylebox("panel", "ListPanel", _box(Color(0, 0, 0, 0.25), RADIUS, 6, 6))
	_variant(t, "RowPanel", "PanelContainer")
	t.set_stylebox("panel", "RowPanel", _box(Color.TRANSPARENT, RADIUS, 12, 8))
	_variant(t, "RowPanelHover", "PanelContainer")
	t.set_stylebox("panel", "RowPanelHover", _box(Color(1, 1, 1, 0.05), RADIUS, 12, 8))
	_variant(t, "RowPanelSelected", "PanelContainer")
	var sel := _box(Color("#222833"), RADIUS, 12, 8)
	sel.set_border_width_all(1)
	sel.border_color = Color("#3b5674")
	t.set_stylebox("panel", "RowPanelSelected", sel)
	_variant(t, "RowPanelFocused", "PanelContainer")
	var row_focus := _box(Color("#222833"), RADIUS, 12, 8)
	row_focus.set_border_width_all(1)
	row_focus.border_color = ACCENT
	t.set_stylebox("panel", "RowPanelFocused", row_focus)
	_variant(t, "SettingsSection", "PanelContainer")
	var section := _box(SIDEBAR, RADIUS + 5, 16, 14)
	section.set_border_width_all(1)
	section.border_color = LINE
	t.set_stylebox("panel", "SettingsSection", section)
	_variant(t, "ErrorBanner", "PanelContainer")
	var banner := _box(Color("#4a2328"), 0, 12, 8)
	banner.border_width_bottom = 1
	banner.border_color = Color("#a8474f")
	t.set_stylebox("panel", "ErrorBanner", banner)
	# Textos de estado y botones que borran.
	for v: Array in [["ErrorLabel", DANGER], ["WarningLabel", WARNING], ["SuccessLabel", SUCCESS],
			["InfoLabel", ACCENT]]:
		_variant(t, v[0], "Label")
		t.set_color("font_color", v[0], v[1])
	_variant(t, "DangerButton", "Button")
	for c: String in ["font_color", "font_focus_color", "icon_normal_color", "icon_focus_color"]:
		t.set_color(c, "DangerButton", DANGER)
	for c: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		t.set_color(c, "DangerButton", DANGER.lightened(0.2))
	t.set_stylebox("hover", "DangerButton", _bordered(Color("#3a2226"), DANGER.darkened(0.3), RADIUS + 2, 10, 6))
	_variant(t, "Tag", "PanelContainer")
	t.set_stylebox("panel", "Tag", _box(Color(1, 1, 1, 0.1), RADIUS, 6, 1))
	_variant(t, "ThumbInitials", "Label")
	t.set_font_size("font_size", "ThumbInitials", 26)
	_variant(t, "BadgeLabel", "Label")
	t.set_font_size("font_size", "BadgeLabel", 12)
	t.set_color("cmd_color", "OutputPanel", ACCENT)
	t.set_color("error_color", "OutputPanel", DANGER)
	t.set_color("ok_color", "OutputPanel", SUCCESS)
	t.set_color("dim_color", "OutputPanel", OUTPUT_DIM)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://theme"))
	var err := ResourceSaver.save(t, OUT)
	if err != OK:
		push_error("No se pudo guardar %s: %s" % [OUT, error_string(err)])
		quit(1)
		return
	print("Tema guardado en ", OUT)
	quit(0)


func _style_base_controls(t: Theme) -> void:
	t.set_color("font_color", "Label", TEXT)

	# Botones (OptionButton y MenuButton heredan de Button).
	t.set_stylebox("normal", "Button", _bordered(SURFACE, LINE_STRONG, RADIUS + 2, 10, 6))
	t.set_stylebox("hover", "Button", _bordered(SURFACE_HOVER, LINE_STRONG.lightened(0.12), RADIUS + 2, 10, 6))
	t.set_stylebox("pressed", "Button", _bordered(SURFACE_PRESSED, ACCENT, RADIUS + 2, 10, 6))
	t.set_stylebox("hover_pressed", "Button", _bordered(SURFACE_PRESSED, ACCENT, RADIUS + 2, 10, 6))
	t.set_stylebox("disabled", "Button", _bordered(Color("#191c21"), LINE, RADIUS + 2, 10, 6))
	t.set_stylebox("focus", "Button", _focus_ring(RADIUS + 2, ACCENT))
	for c: String in ["font_color", "icon_normal_color"]:
		t.set_color(c, "Button", TEXT)
	for c: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color",
			"icon_focus_color"]:
		t.set_color(c, "Button", Color.WHITE)
	t.set_color("font_disabled_color", "Button", TEXT_MUTED)
	t.set_color("icon_disabled_color", "Button", TEXT_MUTED)

	# CheckBox y CheckButton (interruptor) sin caja de botón de fondo.
	var cb_empty := _empty(4, 4)
	for type: String in ["CheckBox", "CheckButton"]:
		for st: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			t.set_stylebox(st, type, cb_empty)
		t.set_stylebox("focus", type, _focus_ring(RADIUS + 1, ACCENT))
		t.set_color("font_color", type, TEXT)
		t.set_color("font_hover_color", type, Color.WHITE)
		t.set_color("font_pressed_color", type, TEXT)
		t.set_color("font_hover_pressed_color", type, Color.WHITE)
		t.set_color("font_focus_color", type, Color.WHITE)
		t.set_color("font_disabled_color", type, TEXT_MUTED)
	# El icono "sin tildar" por defecto no se ve sobre el fondo oscuro. El del
	# CheckButton es el interruptor apagado: uno propio con la pista visible.
	var switch_off := _switch_off_icon()
	t.set_icon("unchecked", "CheckButton", switch_off)
	t.set_icon("unchecked_disabled", "CheckButton", switch_off)
	var box := _unchecked_icon(false)
	var radio := _unchecked_icon(true)
	t.set_icon("unchecked", "CheckBox", box)
	t.set_icon("unchecked_disabled", "CheckBox", box)
	t.set_icon("radio_unchecked", "CheckBox", radio)
	t.set_icon("radio_unchecked_disabled", "CheckBox", radio)
	t.set_icon("unchecked", "Tree", box)
	t.set_icon("unchecked_disabled", "Tree", box)
	t.set_icon("unchecked", "PopupMenu", box)
	t.set_icon("radio_unchecked", "PopupMenu", radio)

	# Campos de texto.
	t.set_stylebox("normal", "LineEdit", _bordered(INPUT_BG, LINE_STRONG, RADIUS + 2, 8, 5))
	t.set_stylebox("focus", "LineEdit", _bordered(INPUT_BG, ACCENT, RADIUS + 2, 8, 5))
	t.set_stylebox("read_only", "LineEdit", _bordered(Color("#17191e"), LINE, RADIUS + 2, 8, 5))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_uneditable_color", "LineEdit", TEXT_MUTED)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_MUTED)
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("selection_color", "LineEdit", Color(ACCENT, 0.3))

	# Menús desplegables y contextuales (OptionButton, MenuButton, RowMenu).
	t.set_stylebox("panel", "PopupMenu", _bordered(SIDEBAR, LINE_STRONG, RADIUS + 3, 4, 4))
	t.set_stylebox("hover", "PopupMenu", _box(NAV_ACTIVE, RADIUS + 1, 8, 5))
	t.set_stylebox("separator", "PopupMenu", _line(LINE))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_color("font_disabled_color", "PopupMenu", TEXT_MUTED)
	t.set_color("font_separator_color", "PopupMenu", TEXT_MUTED)

	# Listas (diálogos de cambiar versión y liberar espacio).
	t.set_stylebox("panel", "ItemList", _bordered(INPUT_BG, LINE, RADIUS + 2, 4, 4))
	t.set_stylebox("selected", "ItemList", _bordered(Color("#222833"), Color("#3b5674"), RADIUS + 1, 8, 5))
	t.set_stylebox("selected_focus", "ItemList", _bordered(Color("#222833"), ACCENT, RADIUS + 1, 8, 5))
	t.set_stylebox("hovered", "ItemList", _box(Color(1, 1, 1, 0.05), RADIUS + 1, 8, 5))
	t.set_stylebox("focus", "ItemList", _focus_ring(RADIUS + 2, ACCENT))
	t.set_color("font_color", "ItemList", TEXT)
	t.set_color("font_selected_color", "ItemList", Color.WHITE)
	t.set_color("font_hovered_color", "ItemList", Color.WHITE)

	# Salida del CLI (OutputPanel).
	t.set_stylebox("normal", "RichTextLabel", _bordered(INPUT_BG, LINE, RADIUS + 2, 8, 6))
	t.set_stylebox("focus", "RichTextLabel", _bordered(INPUT_BG, ACCENT, RADIUS + 2, 8, 6))
	t.set_color("default_color", "RichTextLabel", TEXT)
	t.set_color("selection_color", "RichTextLabel", Color(ACCENT, 0.3))

	# Diálogos (AcceptDialog, ConfirmationDialog) y ventanas.
	t.set_stylebox("panel", "AcceptDialog", _box(BG, 0, 14, 14))
	t.set_color("title_color", "Window", TEXT)

	# Tooltips (viven en el Window raíz).
	t.set_stylebox("panel", "TooltipPanel", _bordered(SIDEBAR, LINE_STRONG, RADIUS + 2, 8, 5))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", 13)

	# Separadores, barras de progreso, scrollbars y divisores.
	t.set_stylebox("separator", "HSeparator", _line(LINE))
	t.set_stylebox("separator", "VSeparator", _line(LINE, true))
	t.set_stylebox("background", "ProgressBar", _box(Color("#2c3139"), RADIUS, 0, 0))
	t.set_stylebox("fill", "ProgressBar", _box(ACCENT, RADIUS, 0, 0))
	for bar: String in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", bar, _empty(3, 3))
		t.set_stylebox("grabber", bar, _box(Color("#3a414c"), 4, 0, 0))
		t.set_stylebox("grabber_highlight", bar, _box(Color("#525c6b"), 4, 0, 0))
		t.set_stylebox("grabber_pressed", bar, _box(ACCENT, 4, 0, 0))
	t.set_constant("autohide", "HSplitContainer", 1)
	t.set_constant("minimum_grab_thickness", "HSplitContainer", 6)
	t.set_stylebox("split_bar_background", "HSplitContainer", StyleBoxEmpty.new())
	t.set_stylebox("panel", "Panel", _box(BG, 0))
	t.set_stylebox("panel", "PanelContainer", _bordered(SIDEBAR, LINE, RADIUS + 2, 10, 10))


## Interruptor apagado de 32×16 (como el de Godot): pista gris y perilla a la izquierda.
func _switch_off_icon() -> ImageTexture:
	var img := Image.create_empty(32, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 32:
			var p := Vector2(x + 0.5, y + 0.5)
			# Distancia a la cápsula de la pista y al círculo de la perilla.
			var track := 7.5 - p.distance_to(Vector2(clampf(p.x, 8.0, 24.0), 8.0))
			var knob := 5.0 - p.distance_to(Vector2(8.0, 8.0))
			var c := Color.TRANSPARENT
			if track >= 0.0:
				c = LINE_STRONG.lerp(TEXT_MUTED, clampf(1.0 - track, 0.0, 1.0) * 0.6)
				c.a = clampf(track + 0.5, 0.0, 1.0)
			if knob >= -0.5:
				var k := TEXT_DIM
				k.a = clampf(knob + 0.5, 0.0, 1.0)
				c = c.blend(k)
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)


## Casilla (o círculo) vacía de 16 px: fondo de campo y borde visible.
func _unchecked_icon(round: bool) -> ImageTexture:
	const SIZE := 16
	var img := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var c := Vector2(SIZE, SIZE) / 2.0
	for y in SIZE:
		for x in SIZE:
			var p := Vector2(x + 0.5, y + 0.5)
			var edge: float
			if round:
				edge = 7.0 - p.distance_to(c)
			else:
				edge = minf(minf(p.x - 1.0, SIZE - 1.0 - p.x), minf(p.y - 1.0, SIZE - 1.0 - p.y))
			if edge < 0.0:
				continue
			img.set_pixel(x, y, TEXT_MUTED if edge < 1.0 else INPUT_BG)
	return ImageTexture.create_from_image(img)


func _variant(t: Theme, name: StringName, base: StringName) -> void:
	t.set_type_variation(name, base)


func _bordered(color: Color, border: Color, radius: int = RADIUS, margin_h: int = -1, margin_v: int = -1) -> StyleBoxFlat:
	var b := _box(color, radius, margin_h, margin_v)
	b.set_border_width_all(1)
	b.border_color = border
	return b


func _focus_ring(radius: int, color: Color) -> StyleBoxFlat:
	var b := _bordered(Color.TRANSPARENT, color, radius)
	b.draw_center = false
	return b


func _empty(margin_h: int, margin_v: int) -> StyleBoxEmpty:
	var e := StyleBoxEmpty.new()
	e.content_margin_left = margin_h
	e.content_margin_right = margin_h
	e.content_margin_top = margin_v
	e.content_margin_bottom = margin_v
	return e


func _line(color: Color, vertical := false) -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = color
	l.thickness = 1
	l.vertical = vertical
	return l


func _box(color: Color, radius: int = RADIUS, margin_h: int = -1, margin_v: int = -1) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = color
	b.set_corner_radius_all(radius)
	if margin_h >= 0:
		b.content_margin_left = margin_h
		b.content_margin_right = margin_h
	if margin_v >= 0:
		b.content_margin_top = margin_v
		b.content_margin_bottom = margin_v
	return b
