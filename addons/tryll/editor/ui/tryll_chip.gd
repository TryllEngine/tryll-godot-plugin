# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Label
## Small rounded label: 10 px text in a foreground colour on a 14 % wash with a 45 % border (spec 05 section 0.4).
##
## The control form of [code]TryllTheme.chip()[/code]. Give it a theme role name ([code]&"warn"[/code],
## [code]&"dim"[/code], ...) to have it restyle itself when the editor theme changes, or a fixed [Color].

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

var _role: StringName = &""
var _fixed: Color = Color(0, 0, 0, 0)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Sets the text and the foreground: a role name ([StringName], see [code]TryllTheme.color()[/code]) or a
## [Color]. Returns the chip.
func setup(chip_text: String, fg: Variant = &"dim") -> Control:
	text = chip_text
	set_foreground(fg)
	return self


## Changes the foreground (role name or [Color]).
func set_foreground(fg: Variant) -> void:
	if fg is Color:
		_role = &""
		_fixed = fg
	else:
		_role = StringName(str(fg))
	_restyle()


## The foreground colour in use.
func get_foreground() -> Color:
	return TryllTheme.color(_role) if not _role.is_empty() else _fixed


func _restyle() -> void:
	TryllTheme.apply_chip_style(self, get_foreground())
