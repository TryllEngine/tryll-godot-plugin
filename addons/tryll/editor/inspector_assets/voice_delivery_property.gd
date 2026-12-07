# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## The [code]Voice Delivery[/code] row of the agent inspector: [code]override_voice_delivery[/code] and
## [code]voice_delivery[/code] as one checkbox plus a picker over the voice's delivery modes (spec 04
## 7.14 item 4, Unity [code]TryllAgentComponentEditor.DrawVoiceDelivery[/code]).
##
## Options: [code]neutral (built in)[/code] (value [code]""[/code]), then the voice's mode names, then the
## current value when it is missing; every entry the voice does not define gets
## [code] (not in Voice Profile)[/code]. The current value is the live agent's delivery mode when the
## editor hosts one, else the stored override when ticked, else the voice's default (all normalised:
## [code]neutral[/code] reads as [code]""[/code]). Ticking copies the current value into the stored
## override. The picker is disabled while unticked (it then shows the voice default) or without a voice.
## A change is one undo step on the node; then the desired mode is applied to the live agent
## ([code]Applied <mode> to the live agent.[/code] / [code]Apply failed: <code> <message>[/code]) or the
## status says it is saved for the next agent.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")

## Row label.
const LABEL := "Voice Delivery"
## Row tooltip.
const TOOLTIP := "Override the Voice Profile's default delivery for this agent instance. Changing this while an agent is live applies immediately."
## Label of the built-in mode.
const NEUTRAL_LABEL := "neutral (built in)"
## Suffix of an entry the voice does not define.
const MISSING_SUFFIX := " (not in Voice Profile)"
## Status after a change without a live agent, override ticked.
const SAVED_STATUS := "Override saved for the next CreateAgent."
## Status after a change without a live agent, override unticked.
const RESTORED_STATUS := "Voice Profile default restored for the next CreateAgent."
## Status key in the shared status store.
const STATUS_KEY := "voice_delivery"
## Undo action name.
const UNDO_NAME := "Set Tryll Voice Delivery"

## Editor context (live agent lookup); set by the agent handler.
var ctx: Object = null

var _check: CheckBox
var _option: OptionButton
var _status: PanelContainer
var _modes: Array[String] = []
var _updating: bool = false


func _init() -> void:
	tooltip_text = TOOLTIP
	var row := HBoxContainer.new()
	row.name = "Line"
	add_child(row)
	_check = CheckBox.new()
	_check.name = "Override"
	_check.tooltip_text = TOOLTIP
	row.add_child(_check)
	add_focusable(_check)
	_option = OptionButton.new()
	_option.name = "Mode"
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_option.clip_text = true
	row.add_child(_option)
	add_focusable(_option)
	_status = Util.message_box("", Util.Severity.INFO, "DeliveryStatus")
	add_child(_status)
	set_bottom_editor(_status)
	_check.toggled.connect(_on_toggled)
	_option.item_selected.connect(_on_item_selected)


func _update_property() -> void:
	var node := get_edited_object()
	if node == null:
		return
	_updating = true
	var state := options_for(node, Util.live_agent_of(ctx, node))
	_modes.assign(state["values"])
	_option.clear()
	var labels: PackedStringArray = state["labels"]
	for i in labels.size():
		_option.add_item(labels[i], i)
	_option.select(int(state["selected"]))
	_option.disabled = not bool(state["enabled"]) or not bool(state["has_voice"])
	_check.button_pressed = bool(state["enabled"])
	var status := Util.get_status(node, STATUS_KEY)
	Util.set_message(_status, str(status["text"]), int(status["severity"]))
	_updating = false


## The row state of the agent [param node] with live agent [param live] (or null):
## [code]{values, labels, selected, current, enabled, has_voice}[/code].
static func options_for(node: Object, live: Object) -> Dictionary:
	var profile := node.get(&"voice") as TryllVoiceProfile
	var enabled := bool(node.get(&"override_voice_delivery"))
	var values: Array[String] = [""]
	if profile != null:
		for mode: TryllDeliveryMode in profile.delivery_modes:
			if mode != null and not mode.mode_name.is_empty() and not values.has(mode.mode_name):
				values.append(mode.mode_name)
	var stored := TryllAgentConfig.normalize_voice_delivery(str(node.get(&"voice_delivery")))
	var profile_default := TryllAgentConfig.normalize_voice_delivery(profile.default_delivery_mode if profile != null else "")
	var current: String
	if live != null:
		current = TryllAgentConfig.normalize_voice_delivery(str(live.get(&"delivery_mode")))
	elif enabled:
		current = stored
	else:
		current = profile_default
	if not values.has(current):
		values.append(current)
	var labels := PackedStringArray()
	for i in values.size():
		if i == 0:
			labels.append(NEUTRAL_LABEL)
			continue
		var defined := profile != null and profile.find_mode(values[i]) != null
		labels.append(values[i] + (MISSING_SUFFIX if profile != null and not defined else ""))
	var selected := maxi(0, values.find(current if enabled else profile_default))
	return {"values": values, "labels": labels, "selected": selected, "current": current,
			"enabled": enabled, "has_voice": profile != null}


## Applies a tick change to [param enabled] (copying the current value in when ticking).
func set_override(enabled: bool) -> void:
	var node := get_edited_object()
	if node == null:
		return
	var state := options_for(node, Util.live_agent_of(ctx, node))
	var changes: Array[Dictionary] = [Util.change(node, "override_voice_delivery", enabled)]
	if enabled and not bool(node.get(&"override_voice_delivery")):
		changes.append(Util.change(node, "voice_delivery", str(state["current"])))
	Util.commit(UNDO_NAME, changes, node, [node])
	_after_change(node)


## Picks [param mode] as the stored override (only while ticked).
func set_mode(mode: String) -> void:
	var node := get_edited_object()
	if node == null or not bool(node.get(&"override_voice_delivery")):
		return
	Util.commit(UNDO_NAME, [Util.change(node, "voice_delivery", mode)], node, [node])
	_after_change(node)


func _after_change(node: Object) -> void:
	var profile := node.get(&"voice") as TryllVoiceProfile
	var enabled := bool(node.get(&"override_voice_delivery"))
	var desired := TryllAgentConfig.normalize_voice_delivery(str(node.get(&"voice_delivery"))) if enabled \
			else TryllAgentConfig.normalize_voice_delivery(profile.default_delivery_mode if profile != null else "")
	var live := Util.live_agent_of(ctx, node)
	if live == null:
		Util.set_status(node, STATUS_KEY, SAVED_STATUS if enabled else RESTORED_STATUS, Util.Severity.INFO)
		_show_status(node)
		return
	apply_to_live(node, live, desired)


## Sends [param mode] to the live agent [param live] and records the status for [param node].
## Static, so a node or inspector freed while it waits does not stop it. Awaitable.
static func apply_to_live(node: Object, live: Object, mode: String) -> void:
	var wire := TryllVoiceProfile.NEUTRAL_MODE if mode.is_empty() else mode
	var node_ref := weakref(node)
	var result: Variant = await live.call(&"set_delivery_mode", wire)
	var held: Object = node_ref.get_ref()
	if held == null:
		return
	var err := result as TryllError if result is TryllError else TryllError.ok()
	if err.is_ok():
		Util.set_status(held, STATUS_KEY, "Applied %s to the live agent." % wire, Util.Severity.INFO)
	else:
		Util.set_status(held, STATUS_KEY, "Apply failed: %s %s" % [err.get_code_name(), err.message], Util.Severity.ERROR)
	held.call_deferred(&"notify_property_list_changed")


func _show_status(node: Object) -> void:
	var status := Util.get_status(node, STATUS_KEY)
	Util.set_message(_status, str(status["text"]), int(status["severity"]))


func _on_toggled(pressed: bool) -> void:
	if _updating:
		return
	set_override(pressed)


func _on_item_selected(index: int) -> void:
	if _updating or index < 0 or index >= _modes.size():
		return
	set_mode(_modes[index])


## Test view: [code]{labels, selected, enabled, disabled, status}[/code].
func debug_snapshot() -> Dictionary:
	var labels := PackedStringArray()
	for i in _option.item_count:
		labels.append(_option.get_item_text(i))
	return {"labels": labels, "selected": _option.selected, "enabled": _check.button_pressed,
			"disabled": _option.disabled, "status": Util.message_text(_status)}
