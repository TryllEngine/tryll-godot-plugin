# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Content of the Help & Community window (window id [code]help[/code]): what is installed, where to get help, and
## community links.
##
## Port of Unity's [code]TryllHelpWindow[/code] (spec 05 section 7). Every value in "About this install" is read
## when the window builds: the client and server versions ([code]tryll_version_lookup.gd[/code]), the wire
## protocol, and the newest release of the repo the server pin names, so the window needs no edit for a release.
## The footer opens the Welcome window and the logs folder. Links come from [code]tryll_community_links.gd[/code];
## an empty URL hides its chip.
## [br][br]
## The update row is the editor service [code]update_check[/code] ([code]tryll_update_check.gd[/code]): its
## [code]changed[/code] signal redraws the row, and on open the window checks once when
## [code]should_check_on_open(headless)[/code] says so (a repo is known, nothing cached for this editor session,
## not headless). States: [code]Not available for this build.[/code] (check button hidden), [code]Checking…[/code]
## (button disabled), [code]Could not check for updates.[/code], [code]Tryll {version} is available.[/code] with
## [code]View release[/code], [code]You have the latest version.[/code], or nothing. When the window regains focus it
## rebuilds only if the server row text changed, so scrolling and the focusing click are kept. A missing
## [code]update_check[/code] service is replaced by a local instance of the same script.

const CommunityView := preload("res://addons/tryll/editor/welcome/tryll_community_view.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Ui := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const UpdateCheck := preload("res://addons/tryll/editor/install/tryll_update_check.gd")
const ServerInfo := preload("res://addons/tryll/editor/install/tryll_server_info.gd")
const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")
const LogsFolder := preload("res://addons/tryll/editor/install/tryll_logs_folder.gd")
const Links := preload("res://addons/tryll/editor/install/tryll_community_links.gd")

## Window id.
const WINDOW_ID := "help"
## Window title.
const TITLE := Ui.HELP_TITLE
## Menu label (Project > Tools > Tryll).
const MENU_LABEL := Ui.HELP_TITLE
## Minimum window size, unscaled pixels.
const MIN_SIZE := Vector2(460, 480)
## Size of the first open, unscaled pixels.
const INITIAL_SIZE := Vector2(540, 700)
## Window id of the Welcome window (footer, and the Install button of a missing server).
const WELCOME_ID := "welcome"
## Service name of the update check.
const UPDATE_CHECK_SERVICE := "update_check"
## Width of the row labels in "About this install", unscaled pixels.
const ROW_LABEL_WIDTH := 84.0

## Control names (Unity's element names), for tests.
const ELEMENT_LOGO := "tryll-help-logo"
const ELEMENT_ABOUT := "tryll-help-about"
const ELEMENT_GET_HELP := "tryll-help-get-help"
const ELEMENT_COMMUNITY := "tryll-help-community"
const ELEMENT_INSTALL_SERVER := "tryll-help-install-server"
const ELEMENT_UPDATE_STATUS := "tryll-help-update-status"
const ELEMENT_CHECK_UPDATES := "tryll-help-check-updates"
const ELEMENT_VIEW_RELEASE := "tryll-help-view-release"
const ELEMENT_OPEN_WELCOME := "tryll-help-open-welcome"
const ELEMENT_OPEN_LOGS := "tryll-help-open-logs"
const ELEMENT_REPORT_BUG := "tryll-help-report-bug"

var _ctx: RefCounted = null
var _local_update_check: UpdateCheck = null
var _connected_check: UpdateCheck = null
var _connected_window: Window = null
var _server_text: String = ""
var _rows: Array = []                  # [label, value] pairs of "About this install"
var _update_color: Color = Color.WHITE

var _update_status: Label = null
var _check_updates: Button = null
var _view_release: Button = null
var _get_help: HFlowContainer = null
var _community: HFlowContainer = null
var _install_server: Button = null


## Binds the window to the editor context [param ctx] and builds the content. Returns itself.
func setup(ctx: RefCounted) -> Control:
	_ctx = ctx
	name = "TryllHelp"
	_build()
	return self


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors)
	_connect_update_check()
	_connect_window_focus()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors)
	_disconnect_update_check()
	_disconnect_window_focus()


## Window opened: checks for updates once per editor session when the service says so.
func on_window_opened(_args: Dictionary) -> void:
	_connect_update_check()
	_connect_window_focus()
	_on_focus()
	var check := _update_check()
	var headless := bool(_ctx.call(&"is_headless")) if _ctx != null else DisplayServer.get_name() == "headless"
	if check.should_check_on_open(headless):
		check.check()
	else:
		show_update_state()


func _on_host_colors() -> void:
	if _ctx != null:
		_build()


# A server can be installed or connected while this window is open. Rebuild only when the server row changed.
func _on_focus() -> void:
	if _update_status != null and server_text(ServerInfo.for_editor()) != _server_text:
		_build()


# -- Layout -------------------------------------------------------------------


func _build() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	add_theme_stylebox_override(&"panel", CommunityView.window_background())
	var parts := CommunityView.scroll_body()
	add_child(parts["root"])
	var body: VBoxContainer = parts["body"]

	body.add_child(CommunityView.brand_header(ELEMENT_LOGO, CommunityView.client_version_chip()))
	body.add_child(CommunityView.heading(Ui.HELP_TITLE, 18.0))
	body.add_child(CommunityView.paragraph(Ui.HELP_INTRO, true))
	var hero := CommunityView.flow_row()
	hero.name = "Hero"
	var discord := CommunityView.discord_button(true)
	if discord != null:
		hero.add_child(discord)
	var report_bug := CommunityView.secondary_button(Ui.HELP_REPORT_BUG, _open_report_bug, ELEMENT_REPORT_BUG)
	report_bug.tooltip_text = CommunityView.tooltip_for(Links.report_bug())
	hero.add_child(report_bug)
	body.add_child(hero)

	body.add_child(_build_about())

	var help := CommunityView.card(Ui.HELP_GET_HELP_HEADER)
	help.name = "GetHelpCard"
	_get_help = CommunityView.link_row(ELEMENT_GET_HELP, CommunityView.help_links())
	help.get_node("Body").add_child(_get_help)
	body.add_child(help)

	var community := CommunityView.card(Ui.WELCOME_COMMUNITY_HEADER)
	community.name = "CommunityCard"
	_community = CommunityView.link_row(ELEMENT_COMMUNITY, CommunityView.community_links())
	community.get_node("Body").add_child(_community)
	body.add_child(community)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	footer.add_child(CommunityView.secondary_button(Ui.HELP_OPEN_WELCOME, _open_welcome, ELEMENT_OPEN_WELCOME))
	footer.add_child(CommunityView.secondary_button(Ui.HELP_OPEN_LOGS, _open_logs, ELEMENT_OPEN_LOGS))
	body.add_child(footer)

	show_update_state()


func _build_about() -> Control:
	var about := CommunityView.card(Ui.HELP_ABOUT_HEADER)
	about.name = ELEMENT_ABOUT
	var about_body: VBoxContainer = about.get_node("Body")
	_rows.clear()
	_install_server = null

	# Technical values only (versions, variant and backend names); every sentence comes from the UI contract.
	_add_row(about_body, Ui.HELP_ROW_CLIENT, VersionLookup.client())

	var server: RefCounted = ServerInfo.for_editor()
	_server_text = server_text(server)
	var server_row := _add_row(about_body, Ui.HELP_ROW_SERVER, _server_text)
	if int(server.get(&"source")) == ServerInfo.SourceKind.MISSING:
		TryllTheme.style_label(server_row["value"], TryllTheme.warn())
		_install_server = CommunityView.text_button(Ui.HELP_INSTALL_SERVER, _open_welcome, ELEMENT_INSTALL_SERVER)
		(server_row["row"] as Container).add_child(_install_server)

	var client_protocol := TryllVersion.protocol_version()
	var protocol := _add_row(about_body, Ui.HELP_ROW_PROTOCOL, str(client_protocol))
	var server_protocol := int(server.get(&"protocol_version"))
	if server_protocol != 0 and server_protocol != client_protocol:
		var mismatch := Label.new()
		mismatch.name = "ProtocolMismatch"
		mismatch.text = Ui.HELP_PROTOCOL_MISMATCH.replace("{protocol}", str(server_protocol))
		TryllTheme.style_label(mismatch, TryllTheme.warn())
		(protocol["row"] as Container).add_child(mismatch)

	var updates := _add_row(about_body, Ui.HELP_ROW_UPDATES, "")
	_update_status = updates["value"]
	_update_status.name = ELEMENT_UPDATE_STATUS
	_view_release = CommunityView.text_button(Ui.HELP_VIEW_RELEASE, _open_release, ELEMENT_VIEW_RELEASE)
	(updates["row"] as Container).add_child(_view_release)
	_check_updates = CommunityView.text_button(Ui.HELP_CHECK_UPDATES, _check_for_updates, ELEMENT_CHECK_UPDATES)
	(updates["row"] as Container).add_child(_check_updates)
	return about


func _add_row(parent: Container, label_text: String, value: String) -> Dictionary:
	var row := HFlowContainer.new()
	row.add_theme_constant_override(&"h_separation", TryllTheme.pxi(8.0))
	row.custom_minimum_size.y = TryllTheme.px(22.0)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = TryllTheme.px(ROW_LABEL_WIDTH)
	TryllTheme.style_label(label, TryllTheme.dim())
	row.add_child(label)
	var text := Label.new()
	text.text = value
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(text, TryllTheme.txt())
	row.add_child(text)
	parent.add_child(row)
	_rows.append([label_text, value])
	return {"row": row, "value": text}


## The server row text: [code]Not installed[/code] when no server exists, [code]Bundled with the plugin[/code] when
## no version is known, else the version, then [code] · [/code] and the variant and backends when known.
## [param server] is a [code]tryll_server_info.gd[/code] object.
static func server_text(server: RefCounted) -> String:
	if int(server.get(&"source")) == ServerInfo.SourceKind.MISSING:
		return Ui.HELP_SERVER_MISSING
	var version := VersionLookup.server(server)
	if version.is_empty():
		return Ui.HELP_SERVER_BUNDLED
	var details := str(server.call(&"details"))
	return version if details.is_empty() else version + ServerInfo.SEPARATOR + details


# -- Updates ------------------------------------------------------------------


## Redraws the update row from the [code]update_check[/code] service.
func show_update_state() -> void:
	if _update_status == null:
		return
	var check := _update_check()
	CommunityView.show(_check_updates, check.check_visible())
	CommunityView.show(_view_release, check.view_release_visible())
	CommunityView.set_action_enabled(_check_updates, check.check_enabled())
	var color := TryllTheme.dim()
	match check.get_state():
		UpdateCheck.State.FAILED:
			color = TryllTheme.warn()
		UpdateCheck.State.UPDATE_AVAILABLE:
			color = TryllTheme.accent()
		UpdateCheck.State.UP_TO_DATE:
			color = TryllTheme.ok()
	_update_status.text = check.status_text()
	_update_color = color
	TryllTheme.style_label(_update_status, color)


func _update_check() -> UpdateCheck:
	var published: Object = _ctx.call(&"get_service", UPDATE_CHECK_SERVICE) if _ctx != null else null
	if published is UpdateCheck:
		return published
	if _local_update_check == null:
		_local_update_check = UpdateCheck.new()
		_local_update_check.setup(_ctx)
	return _local_update_check


func _connect_update_check() -> void:
	var check := _update_check()
	if check == _connected_check:
		return
	_disconnect_update_check()
	if not check.changed.is_connected(show_update_state):
		check.changed.connect(show_update_state)
	_connected_check = check


func _disconnect_update_check() -> void:
	if _connected_check != null and is_instance_valid(_connected_check) and _connected_check.changed.is_connected(show_update_state):
		_connected_check.changed.disconnect(show_update_state)
	_connected_check = null


func _connect_window_focus() -> void:
	var window := get_window() if is_inside_tree() else null
	if window == _connected_window:
		return
	_disconnect_window_focus()
	if window != null and not window.focus_entered.is_connected(_on_focus):
		window.focus_entered.connect(_on_focus)
	_connected_window = window


func _disconnect_window_focus() -> void:
	if _connected_window != null and is_instance_valid(_connected_window) and _connected_window.focus_entered.is_connected(_on_focus):
		_connected_window.focus_entered.disconnect(_on_focus)
	_connected_window = null


# -- Actions ------------------------------------------------------------------


func _check_for_updates() -> void:
	await _update_check().check()


func _open_release() -> void:
	CommunityView.open_url(_update_check().release_url())


func _open_report_bug() -> void:
	CommunityView.open_url(Links.report_bug())


func _open_welcome() -> void:
	if _ctx != null:
		_ctx.call(&"open", WELCOME_ID)


func _open_logs() -> void:
	LogsFolder.open()


# -- Debug surface for headless window tests ----------------------------------


## The window state for tests: [code]{owner_phase, local_op, caption, detail, banner, rows, update_status,
## update_color, check_visible, check_enabled, view_release_visible, install_server_visible, protocol_mismatch,
## get_help_count, community_count}[/code]. [code]rows[/code] are [code][label, value][/code] pairs.
func debug_snapshot() -> Dictionary:
	var mismatch := find_child("ProtocolMismatch", true, false) as Label
	return {
		"owner_phase": "Idle",
		"local_op": "checking" if _update_check().is_checking() else "idle",
		"caption": debug_update_status(),
		"detail": "",
		"banner": "",
		"rows": debug_rows(),
		"update_status": debug_update_status(),
		"update_color": _update_color,
		"check_visible": debug_check_updates_visible(),
		"check_enabled": _check_updates != null and not _check_updates.disabled,
		"view_release_visible": debug_view_release_visible(),
		"install_server_visible": _install_server != null and _install_server.visible,
		"protocol_mismatch": mismatch.text if mismatch != null else "",
		"get_help_count": debug_get_help_button_count(),
		"community_count": debug_community_button_count(),
	}


## The [code][label, value][/code] pairs of "About this install".
func debug_rows() -> Array:
	return _rows.duplicate(true)


## Number of community chips.
func debug_community_button_count() -> int:
	return _community.get_child_count() if _community != null else 0


## Number of "Get help" chips.
func debug_get_help_button_count() -> int:
	return _get_help.get_child_count() if _get_help != null else 0


## True when "Check for updates" shows.
func debug_check_updates_visible() -> bool:
	return _check_updates != null and _check_updates.visible


## True when "View release" shows.
func debug_view_release_visible() -> bool:
	return _view_release != null and _view_release.visible


## The update status text.
func debug_update_status() -> String:
	return _update_status.text if _update_status != null else ""


## The logo texture, or null.
func debug_logo() -> Texture2D:
	var logo := find_child(ELEMENT_LOGO, true, false) as TextureRect
	return logo.texture if logo != null else null


## Sets the releases repo of the update check (clears its cached newest version, as Unity's test hook does).
func debug_set_repo_for_tests(repo: String) -> void:
	_update_check().set_repo(repo)
	show_update_state()


## Runs what "Check for updates" does. Awaitable.
func debug_check_for_updates_for_tests() -> void:
	await _check_for_updates()


## Runs what "View release" does.
func debug_view_release_for_tests() -> void:
	_open_release()


## Runs what the window does when it regains focus.
func debug_focus_for_tests() -> void:
	_on_focus()


## Runs what the window does when it opens.
func debug_open_for_tests() -> void:
	on_window_opened({})
