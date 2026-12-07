# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for [TryllDialogScript] and [TryllDialogStep] (design 7.4 object table; spec 06 3.1).
##
## Checks are polymorphic resources ([TryllDialogCheck] subclasses), and Godot's array editor can only
## create a base-class element. So under a script's [code]Global Checks[/code] and a step's
## [code]Checks[/code] an [code]Add check[/code] menu offers the twelve types by their menu paths
## ([constant TryllDialogCheck.MENU_PATHS]: Text, Regex, Length, Intent, Attribute and Tools
## submenus, in [constant TryllDialogCheck.TYPE_IDS] order). Picking one appends a blank check of that
## type ([method TryllDialogCheck.create]) as one undo step.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")

## Text of the menu button.
const ADD_CHECK_TEXT := "Add check"
## Undo action name of adding a check.
const UNDO_ADD_CHECK := "Add Tryll Dialog Check"
## First item id of the submenu entries (the check items use their index in TYPE_IDS).
const SUBMENU_ID_BASE := 1000


## Puts the Add check menu after the checks list (before the property that follows it).
func parse_property(plugin: Object, object: Object, _type: int, name: String, _hint_type: int,
		_hint_string: String, _usage_flags: int, _wide: bool) -> bool:
	if Util.is_instantiating():
		return true
	if object is TryllDialogScript and name == "steps":
		plugin.call(&"add_custom_control", add_check_menu(object, "global_checks"))
	elif object is TryllDialogStep and name == "tool_results":
		plugin.call(&"add_custom_control", add_check_menu(object, "checks"))
	return false


## The Add check menu button that appends to [param owner].[param property].
static func add_check_menu(owner: Object, property: String) -> MenuButton:
	var button := MenuButton.new()
	button.name = "AddCheck_" + property
	button.text = ADD_CHECK_TEXT
	button.flat = false
	var popup := button.get_popup()
	var submenus := {}
	var ids := TryllDialogCheck.TYPE_IDS
	for i in ids.size():
		var path := TryllDialogCheck.menu_path_of(ids[i])
		var cut := path.find("/")
		var group := path.substr(0, cut) if cut > 0 else ""
		var leaf := path.substr(cut + 1) if cut > 0 else path
		if group.is_empty():
			popup.add_item(leaf, i)
			continue
		if not submenus.has(group):
			var submenu := PopupMenu.new()
			submenu.name = group
			submenu.id_pressed.connect(func(id: int) -> void: add_check(owner, property, ids[id]))
			popup.add_submenu_node_item(group, submenu, SUBMENU_ID_BASE + submenus.size())
			submenus[group] = submenu
		(submenus[group] as PopupMenu).add_item(leaf, i)
	popup.id_pressed.connect(func(id: int) -> void:
		if id >= 0 and id < ids.size():
			add_check(owner, property, ids[id]))
	return button


## The menu paths an Add check menu lists, in order (tests).
static func menu_paths(button: MenuButton) -> PackedStringArray:
	var result := PackedStringArray()
	var popup := button.get_popup()
	for i in popup.item_count:
		var submenu := popup.get_item_submenu_node(i)
		if submenu == null:
			result.append(popup.get_item_text(i))
			continue
		for j in submenu.item_count:
			result.append("%s/%s" % [popup.get_item_text(i), submenu.get_item_text(j)])
	return result


## Appends a blank check of [param type_id] to [param owner].[param property] as one undo step and
## returns it (null for an unknown type).
static func add_check(owner: Object, property: String, type_id: String) -> TryllDialogCheck:
	var check := TryllDialogCheck.create(type_id)
	if check == null or owner == null:
		return null
	var current: Variant = owner.get(property)
	if not current is Array:
		return null
	var grown: Array = (current as Array).duplicate()
	grown.append(check)
	Util.commit(UNDO_ADD_CHECK, [Util.change(owner, property, grown)], owner, [owner])
	return check
