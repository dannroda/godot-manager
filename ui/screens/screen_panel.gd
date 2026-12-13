class_name ScreenPanel
extends PanelContainer
## Base tipada para las secciones principales de la ventana (`main.gd`).


func handle_shortcut(_action: StringName) -> bool:
	return false


func focus_list() -> void:
	pass


func split_container() -> HSplitContainer:
	return null
