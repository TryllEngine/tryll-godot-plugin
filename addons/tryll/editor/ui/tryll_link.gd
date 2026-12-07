# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Button
## Link chip that opens an outside address, and the one place the editor tools open URLs.
##
## Port of Unity's [code]TryllCommunityView.OpenUrl / LinkChip[/code]. Every link goes through
## [method open_url]: the address first passes [member url_transform] (the docs-URL pinning hook, set by the
## install feature: an unstamped plugin inserts [code]/v<major>.<minor>[/code] into docs.tryllengine.com links),
## then [member debug_open_override] when a test set it, else [code]OS.shell_open[/code]. The chip's tooltip
## shows the transformed address ([code]mailto:[/code] stripped).
## [br][br]
## The chip: Panel2 fill, ChipHover on hover, Txt text, 1 px Line border, radius 12, 12 px side padding.

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Address rewrite applied to every link before it is opened or shown ([code]func(url: String) -> String[/code]).
## Invalid = unchanged.
static var url_transform: Callable = Callable()
## Test seam: receives the final address instead of the browser.
static var debug_open_override: Callable = Callable()

var _url: String = ""


func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pressed.connect(_on_pressed)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Sets the label and the address. Returns the chip.
func setup(label: String, url: String) -> Control:
	text = label
	_url = url
	var shown := shown_url(url)
	tooltip_text = shown.trim_prefix("mailto:") if shown.begins_with("mailto:") else shown
	_restyle()
	return self


## The address this chip opens (before the transform).
func get_url() -> String:
	return _url


## [param url] after [member url_transform].
static func shown_url(url: String) -> String:
	if url_transform.is_valid():
		return str(url_transform.call(url))
	return url


## Opens [param url] (after [member url_transform]) in the system browser or mail client. An empty address
## does nothing. Returns the address that was opened.
static func open_url(url: String) -> String:
	if url.is_empty():
		return ""
	var final_url := shown_url(url)
	if debug_open_override.is_valid():
		debug_open_override.call(final_url)
	else:
		var error := OS.shell_open(final_url)
		if error != OK:
			push_warning("[Tryll] Could not open %s (%s)." % [final_url, error_string(error)])
	return final_url


func _on_pressed() -> void:
	open_url(_url)


func _restyle() -> void:
	TryllTheme.style_button(self, TryllTheme.panel2(), TryllTheme.chip_hover_bg(), TryllTheme.txt(), TryllTheme.line(), TryllTheme.RADIUS_CHIP + 4.0, Vector4(12, 3, 12, 3))
