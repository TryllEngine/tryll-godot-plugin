# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends HBoxContainer
## Status row of a Tryll dock: cue glyph, caption and an optional action button (spec 05 section 0.6).
##
## Port of Unity's [code]TryllStatusBar.cs[/code]. It renders a presentation of
## [code]editor/core/tryll_status_presentation.gd[/code]: [code]●[/code] for Success / Error / Warning and
## [code]◌[/code] otherwise, so status never relies on colour alone. Cue and caption are Ok / Err / Warn by
## severity, else Dim. The button shows only when the presentation has an action and a callback was given
## (docks pass one only for Retry). Child names come from the contract ([code]tryll-status-cue[/code],
## [code]tryll-status-caption[/code], [code]tryll-status-action[/code]).

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

const CUE_FILLED := "●"
const CUE_OPEN := "◌"

var _cue: Label
var _caption: Label
var _gap: Control
var _action: Button
var _on_action: Callable = Callable()
var _severity: int = Status.Severity.NEUTRAL


func _init() -> void:
	alignment = BoxContainer.ALIGNMENT_BEGIN
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_cue = Label.new()
	_cue.name = Contract.NAME_STATUS_CUE
	_cue.text = CUE_OPEN
	add_child(_cue)
	_caption = Label.new()
	_caption.name = Contract.NAME_STATUS_CAPTION
	_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_caption.clip_text = true
	_caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_caption.autowrap_mode = TextServer.AUTOWRAP_OFF
	add_child(_caption)
	# An empty control between caption and button doubles the separation there: Unity's 8 px margin.
	_gap = Control.new()
	_gap.visible = false
	add_child(_gap)
	_action = Button.new()
	_action.name = Contract.NAME_STATUS_ACTION
	_action.visible = false
	_action.pressed.connect(_on_action_pressed)
	add_child(_action)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Shows [param presentation] ([code]{severity, caption, detail, action}[/code]). [param on_action] runs when
## the action button is pressed; without it the button stays hidden.
func bind(presentation: Dictionary, on_action: Callable = Callable()) -> void:
	_on_action = on_action
	_caption.text = str(presentation.get("caption", ""))
	_caption.tooltip_text = str(presentation.get("detail", ""))
	_severity = int(presentation.get("severity", Status.Severity.NEUTRAL))
	var action := int(presentation.get("action", Status.ActionIntent.NONE))
	if action == Status.ActionIntent.NONE or not on_action.is_valid():
		_action.visible = false
	else:
		_action.text = Status.action_text(action)
		_action.visible = true
	_gap.visible = _action.visible
	_restyle()


## The caption shown.
func debug_caption() -> String:
	return _caption.text


## The cue glyph shown.
func debug_cue() -> String:
	return _cue.text


## The action button text, or [code]""[/code] when the button is hidden.
func debug_action_text() -> String:
	return _action.text if _action.visible else ""


## Presses the action button as a click would.
func debug_click_action_for_tests() -> void:
	_on_action_pressed()


func _on_action_pressed() -> void:
	if _on_action.is_valid():
		_on_action.call()


func _severity_color() -> Color:
	match _severity:
		Status.Severity.SUCCESS:
			return TryllTheme.ok()
		Status.Severity.ERROR:
			return TryllTheme.err()
		Status.Severity.WARNING:
			return TryllTheme.warn()
	return TryllTheme.dim()


func _restyle() -> void:
	var filled := _severity == Status.Severity.SUCCESS or _severity == Status.Severity.ERROR or _severity == Status.Severity.WARNING
	_cue.text = CUE_FILLED if filled else CUE_OPEN
	var fg := _severity_color()
	TryllTheme.style_label(_cue, fg, 11.0, true)
	TryllTheme.style_label(_caption, fg, 0.0, true)
	add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	_action.custom_minimum_size = Vector2(0.0, TryllTheme.px(20.0))
