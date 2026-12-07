# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Inline banner of a Tryll dock for retryable failures and degraded states (spec 05 section 0.6).
##
## Port of Unity's [code]TryllBanner.cs[/code]. Hidden until [method bind] gets text; the severity is always
## explicit, never inferred from the dock. 11 px wrapping text, padding 8/5, radius 4, 4 px below.
## Error: Err on ErrBg; Warning: Warn on WarnBg; Success: Ok on OkBg; else Dim on Panel2. Named
## [code]tryll-banner[/code] (contract) for tests.

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

var _panel: PanelContainer
var _label: Label
var _severity: int = Status.Severity.NEUTRAL


func _init() -> void:
	name = Contract.NAME_BANNER
	visible = false
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel = PanelContainer.new()
	add_child(_panel)
	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.add_child(_label)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Shows [param text] with [param severity] ([code]Status.Severity[/code]). Empty text dismisses the banner.
func bind(text: String, severity: int) -> void:
	if text.is_empty():
		dismiss()
		return
	_label.text = text
	_severity = severity
	visible = true
	_restyle()


## Hides the banner and clears its text.
func dismiss() -> void:
	_label.text = ""
	visible = false


## The text shown, or [code]""[/code] when dismissed.
func debug_text() -> String:
	return _label.text if visible else ""


func _restyle() -> void:
	var fg: Color
	var fill: Color
	match _severity:
		Status.Severity.ERROR:
			fg = TryllTheme.err()
			fill = TryllTheme.err_bg()
		Status.Severity.WARNING:
			fg = TryllTheme.warn()
			fill = TryllTheme.warn_bg()
		Status.Severity.SUCCESS:
			fg = TryllTheme.ok()
			fill = TryllTheme.ok_bg()
		_:
			fg = TryllTheme.dim()
			fill = TryllTheme.panel2()
	TryllTheme.style_label(_label, fg, 11.0)
	_panel.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(fill, 4.0, Color(0, 0, 0, 0), 0, Vector4(8, 5, 8, 5)))
	add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(4.0))
