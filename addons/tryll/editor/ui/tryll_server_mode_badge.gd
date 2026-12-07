# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Label
## Chip with the deployment mode the connected Tryll server reported (spec 05 section 0.6).
##
## Port of Unity's [code]TryllServerModeBadge.cs[/code]. Polls the client every 500 ms. Shown only while the
## client is connected and the server named a mode other than the default [code]client-dev[/code], so
## customers never see it. [code]tryll-dev[/code] is tinted Warn (it runs with telemetry off), any other mode Dim.
## [br][br]
## The client comes from the getter given to [method setup] (usually the editor client service). It is
## read duck-typed: [code]is_connection_open()[/code] and the [code]server_mode[/code] property of
## [code]TryllClientNode[/code].

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Poll period in seconds.
const POLL_SECONDS := 0.5
## The mode that is never shown.
const DEFAULT_MODE := "client-dev"
## The mode tinted as a warning.
const DEV_MODE := "tryll-dev"
const TOOLTIP := "Deployment mode reported by the connected Tryll server."

var _client_getter: Callable = Callable()
var _shown: String = ""
var _timer: Timer


func _init() -> void:
	visible = false
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_timer = Timer.new()
	_timer.wait_time = POLL_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Sets the function that returns the client to watch (it may return null), and refreshes at once.
func setup(client_getter: Callable) -> void:
	_client_getter = client_getter
	refresh()


## The badge text for [param connected] and [param mode], or [code]""[/code] when the badge hides.
static func caption(connected: bool, mode: String) -> String:
	if connected and not mode.is_empty() and mode != DEFAULT_MODE:
		return mode
	return ""


## Reads the client now and updates the badge (the timer calls this every 500 ms).
func refresh() -> void:
	var client: Object = null
	if _client_getter.is_valid():
		client = _client_getter.call()
	var connected := false
	var mode := ""
	if client != null and is_instance_valid(client):
		connected = client.has_method(&"is_connection_open") and bool(client.call(&"is_connection_open"))
		if &"server_mode" in client:
			mode = str(client.get(&"server_mode"))
	var shown := caption(connected, mode)
	if shown == _shown:
		return
	_shown = shown
	_restyle()


## The text shown, or [code]""[/code] when hidden.
func debug_caption() -> String:
	return _shown


func _restyle() -> void:
	if _shown.is_empty():
		visible = false
		return
	var fg := TryllTheme.warn() if _shown == DEV_MODE else TryllTheme.dim()
	text = _shown
	tooltip_text = TOOLTIP
	TryllTheme.apply_chip_style(self, fg)
	visible = true
