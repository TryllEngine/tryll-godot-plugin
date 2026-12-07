# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Content of the Welcome window ([code]Welcome to Tryll[/code], window id [code]welcome[/code]): licence acceptance,
## the one-time server download, and community links.
##
## Port of Unity's [code]TryllWelcomeWindow[/code] (spec 05 section 6). Opens from Project > Tools > Tryll >
## Welcome, by itself once per editor session when the project needs it ([code]tryll_welcome_startup.gd[/code]),
## when the editor cannot start a server because the licence is not accepted (the licence gate of
## [code]install/feature.gd[/code] calls [code]ctx.open("welcome")[/code]), and after a failed server launch while
## the server is not installed.
## [br][br]
## Layout (scrollable, padding 16/14/16/12): brand header with the logo and a [code]v<client version>[/code] pill;
## heading and intro; [code]Get started[/code] and [code]Join our Discord[/code]; a banner; the [code]Setup[/code]
## row with [code]{done} of {total} done[/code]; step card 1 [code]Licence[/code] (Accept / Withdraw, Read the
## licence, Telemetry); step card 2 [code]Server[/code] (status line, Download server, Download CUDA build, Install
## from zip…, Cancel, progress); the optional source survey card (not a numbered step and not counted in the
## setup progress; [code]tryll_welcome_survey.gd[/code]); [code]Community[/code] link chips; footer with "Show this
## window at startup" and [code]Help & Community[/code].
## [br][br]
## The survey card shows only while the licence is accepted and the person has not answered or skipped it on this
## computer. It offers the sources of [code]tryll_welcome_survey.gd[/code] [code]SOURCE_IDS[/code] as radio
## choices (one [ButtonGroup]), Send (enabled once a source is chosen) and Skip. Send hands the answer to the
## telemetry service's [code]report_survey[/code] (fire and forget; it sends nothing headless or in
## [code]tryll-dev[/code] mode), stores [code]answered[/code] and shows the Success banner; Skip stores
## [code]skipped[/code] and sends nothing. Either hides the card for good; Withdraw only hides it.
## [br][br]
## Services: [code]licence[/code] (Accept and Withdraw; [code]changed[/code] refreshes the window),
## [code]installer[/code] (download, install from zip, cancel, progress), [code]install_telemetry[/code] (one event
## after every install attempt, and the survey answer) and [code]prompts[/code] (the zip picker). A missing service
## is replaced by a local instance of the same script, so the window always works. Closing the window cancels a
## running install.
## [br][br]
## Tests use [method debug_snapshot] and the [code]debug_*[/code] methods (a headless window gets no clicks); the
## install state, pin and NVIDIA detection can be injected.

const CommunityView := preload("res://addons/tryll/editor/welcome/tryll_community_view.gd")
const Startup := preload("res://addons/tryll/editor/welcome/tryll_welcome_startup.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Ui := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Formatters := preload("res://addons/tryll/editor/core/tryll_formatters.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")
const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")
const Telemetry := preload("res://addons/tryll/editor/install/tryll_install_telemetry.gd")
const Links := preload("res://addons/tryll/editor/install/tryll_community_links.gd")
const Survey := preload("res://addons/tryll/editor/welcome/tryll_welcome_survey.gd")

## Window id (the licence gate opens it under this id).
const WINDOW_ID := "welcome"
## Window title.
const TITLE := Ui.WELCOME_TITLE
## Minimum window size, unscaled pixels.
const MIN_SIZE := Vector2(500, 560)
## Size of the first open, unscaled pixels.
const INITIAL_SIZE := Vector2(560, 760)
## Window id of the Help & Community window (footer button).
const HELP_ID := "help"
## Number of setup steps (licence, server).
const SETUP_STEPS := 2
## Progress poll interval while an install runs, in seconds.
const POLL_SECONDS := 0.15

## Service names this window uses.
const LICENCE_SERVICE := "licence"
const INSTALLER_SERVICE := "installer"
const TELEMETRY_SERVICE := "install_telemetry"
const PROMPTS_SERVICE := "prompts"

## Control names (Unity's element names), for tests.
const ELEMENT_LOGO := "tryll-welcome-logo"
const ELEMENT_SETUP_PROGRESS := "tryll-welcome-setup-progress"
const ELEMENT_LICENCE_ACCEPT := "tryll-welcome-licence-accept"
const ELEMENT_LICENCE_WITHDRAW := "tryll-welcome-licence-withdraw"
const ELEMENT_LICENCE_READ := "tryll-welcome-licence-read"
const ELEMENT_LICENCE_LOCAL_COPY := "tryll-welcome-licence-local-copy"
const ELEMENT_LICENCE_PENDING := "tryll-welcome-licence-pending"
const ELEMENT_TELEMETRY := "tryll-welcome-telemetry"
const ELEMENT_DOWNLOAD_LITE := "tryll-welcome-download-lite"
const ELEMENT_DOWNLOAD_FULL := "tryll-welcome-download-full"
const ELEMENT_INSTALL_ZIP := "tryll-welcome-install-zip"
const ELEMENT_CANCEL := "tryll-welcome-cancel"
const ELEMENT_SERVER_STATUS := "tryll-welcome-server-status"
const ELEMENT_COMMUNITY := "tryll-welcome-community"
const ELEMENT_SHOW_AT_STARTUP := "tryll-welcome-show-at-startup"
const ELEMENT_OPEN_HELP := "tryll-welcome-open-help"
const ELEMENT_SURVEY := "tryll-welcome-survey"
const ELEMENT_SURVEY_SEND := "tryll-welcome-survey-send"
const ELEMENT_SURVEY_SKIP := "tryll-welcome-survey-skip"
## Prefix of a survey choice's control name; the source id follows.
const ELEMENT_SURVEY_CHOICE_PREFIX := "tryll-welcome-survey-source-"

var _ctx: RefCounted = null
var _pin: ServerPin = null
var _nvidia: bool = false
var _bundled_override: int = -1          # -1: ask the launcher; 0 / 1: injected by tests
var _installing: bool = false
var _banner_text: String = ""
var _banner_severity: int = Status.Severity.NEUTRAL
var _local_licence: Licence = null
var _local_installer: Installer = null
var _local_prompts: Prompts = null
var _connected_licence: Licence = null
var _server_color: Color = Color.WHITE

var _scroll: ScrollContainer = null
var _banner: Control = null
var _setup_progress: Label = null
var _licence_step: CommunityView.StepChrome = null
var _server_step: CommunityView.StepChrome = null
var _licence_todo: HFlowContainer = null
var _licence_done: HFlowContainer = null
var _licence_pending: Label = null
var _read_licence: Array[Button] = []
var _local_copy: Array[Button] = []
var _telemetry_buttons: Array[Button] = []
var _accept: Button = null
var _withdraw: Button = null
var _server_status: Label = null
var _download_lite: Button = null
var _download_full: Button = null
var _install_zip: Button = null
var _cancel: Button = null
var _full_hint: Label = null
var _missing_step: Label = null
var _progress: ProgressBar = null
var _progress_label: Label = null
var _community: HFlowContainer = null
var _show_at_startup: CheckBox = null
var _open_help: Button = null
var _poll: Timer = null
var _survey_card: Control = null
var _survey_choices: Array[CheckBox] = []
var _survey_send: Button = null
var _survey_skip: Button = null
var _survey_choice: String = ""         # the chosen source id, kept across a theme rebuild


## Binds the window to the editor context [param ctx], reads the pin and builds the content. Returns itself, so a
## window factory can return [code]WelcomeWindow.new().setup(ctx)[/code].
func setup(ctx: RefCounted) -> Control:
	_ctx = ctx
	name = "TryllWelcome"
	_pin = ServerPin.load_for_package() as ServerPin
	_nvidia = detect_nvidia()
	_poll = Timer.new()
	_poll.name = "ProgressPoll"
	_poll.wait_time = POLL_SECONDS
	_poll.autostart = true
	_poll.timeout.connect(_update_progress)
	add_child(_poll, false, Node.INTERNAL_MODE_FRONT)
	_build()
	refresh()
	return self


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors)
	_connect_licence()
	refresh()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors)
	_disconnect_licence()


## Window opened (editor context): re-reads the state.
func on_window_opened(_args: Dictionary) -> void:
	_connect_licence()
	refresh()


## Window closed: a running install is cancelled (a reopened window could not reach its Cancel otherwise).
func on_window_closed() -> void:
	if _installing:
		var installer := _installer_service()
		if installer != null:
			installer.cancel()


# -- Layout -------------------------------------------------------------------


func _build() -> void:
	for child: Node in get_children():
		if child != _poll:
			remove_child(child)
			child.queue_free()
	add_theme_stylebox_override(&"panel", CommunityView.window_background())
	var parts := CommunityView.scroll_body()
	_scroll = parts["root"]
	add_child(_scroll)
	var body: VBoxContainer = parts["body"]

	body.add_child(CommunityView.brand_header(ELEMENT_LOGO, CommunityView.client_version_chip()))
	body.add_child(CommunityView.heading(Ui.WELCOME_TITLE, 18.0))
	body.add_child(CommunityView.paragraph(Ui.WELCOME_INTRO_GODOT, true))
	var hero := CommunityView.flow_row()
	hero.name = "Hero"
	hero.add_child(CommunityView.primary_button(Ui.WELCOME_GET_STARTED, _open_getting_started))
	var discord := CommunityView.discord_button(false)
	if discord != null:
		hero.add_child(discord)
	body.add_child(hero)

	_banner = Banner.new()
	body.add_child(_banner)

	var setup_header := HBoxContainer.new()
	setup_header.name = "SetupHeader"
	setup_header.add_child(CommunityView.section_label(Ui.WELCOME_SETUP_HEADER))
	setup_header.add_child(CommunityView.spacer())
	_setup_progress = CommunityView.section_label("")
	_setup_progress.name = ELEMENT_SETUP_PROGRESS
	setup_header.add_child(_setup_progress)
	body.add_child(setup_header)

	body.add_child(_build_licence_step())
	body.add_child(_build_server_step())
	body.add_child(_build_survey_card())

	body.add_child(CommunityView.section_label(Ui.WELCOME_COMMUNITY_HEADER))
	_community = CommunityView.link_row(ELEMENT_COMMUNITY, CommunityView.community_links())
	body.add_child(_community)

	var footer := PanelContainer.new()
	footer.name = "Footer"
	var footer_box := TryllTheme.flat_box(Color(0, 0, 0, 0), 0.0, Color(0, 0, 0, 0), 0, Vector4(0, 8, 0, 0))
	footer_box.border_color = TryllTheme.line()
	footer_box.border_width_top = TryllTheme.pxi(1.0)
	footer.add_theme_stylebox_override(&"panel", footer_box)
	var footer_row := HBoxContainer.new()
	footer.add_child(footer_row)
	_show_at_startup = CheckBox.new()
	_show_at_startup.name = ELEMENT_SHOW_AT_STARTUP
	_show_at_startup.text = Ui.WELCOME_SHOW_AT_STARTUP
	_show_at_startup.focus_mode = Control.FOCUS_NONE
	_show_at_startup.set_pressed_no_signal(Startup.show_at_startup())
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
		_show_at_startup.add_theme_color_override(state, TryllTheme.txt())
	_show_at_startup.toggled.connect(_on_show_at_startup_toggled)
	footer_row.add_child(_show_at_startup)
	footer_row.add_child(CommunityView.spacer())
	_open_help = CommunityView.text_button(Ui.WELCOME_OPEN_HELP, _open_help_window, ELEMENT_OPEN_HELP)
	footer_row.add_child(_open_help)
	body.add_child(footer)


func _build_licence_step() -> Control:
	var parts := CommunityView.step_card(1, Ui.WELCOME_LICENCE_HEADER)
	_licence_step = parts["chrome"]
	var card_body: VBoxContainer = parts["body"]
	card_body.add_child(CommunityView.paragraph(Ui.WELCOME_LICENCE_BODY))
	# Its own bold line: developers worry most about what the shipped game sends.
	var players := CommunityView.paragraph(Ui.WELCOME_LICENCE_PLAYERS)
	TryllTheme.style_label(players, TryllTheme.txt(), 0.0, true)
	card_body.add_child(players)
	_licence_pending = CommunityView.paragraph(Ui.WELCOME_LICENCE_PENDING, true)
	_licence_pending.name = ELEMENT_LICENCE_PENDING
	card_body.add_child(_licence_pending)
	_read_licence.clear()
	_local_copy.clear()
	_telemetry_buttons.clear()

	_licence_todo = CommunityView.flow_row()
	_licence_todo.name = "LicenceTodo"
	_accept = CommunityView.primary_button(Ui.WELCOME_LICENCE_ACCEPT, _on_licence_changed.bind(true), ELEMENT_LICENCE_ACCEPT)
	_licence_todo.add_child(_accept)
	_add_licence_links(_licence_todo, false)
	card_body.add_child(_licence_todo)

	_licence_done = CommunityView.flow_row()
	_licence_done.name = "LicenceDone"
	var accepted := Label.new()
	accepted.name = "Accepted"
	accepted.text = "● " + Ui.WELCOME_LICENCE_ACCEPTED
	accepted.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	TryllTheme.style_label(accepted, TryllTheme.ok())
	_licence_done.add_child(accepted)
	_withdraw = CommunityView.text_button(Ui.WELCOME_LICENCE_WITHDRAW, _on_licence_changed.bind(false), ELEMENT_LICENCE_WITHDRAW)
	_licence_done.add_child(_withdraw)
	_add_licence_links(_licence_done, true)
	card_body.add_child(_licence_done)
	return parts["card"]


## "Read the licence" and "Telemetry" in [param row]: text buttons when [param as_text], else secondary buttons.
func _add_licence_links(row: Container, as_text: bool) -> void:
	var read := CommunityView.text_button(Ui.WELCOME_LICENCE_READ, _open_licence_docs, ELEMENT_LICENCE_READ) if as_text \
		else CommunityView.secondary_button(Ui.WELCOME_LICENCE_READ, _open_licence_docs, ELEMENT_LICENCE_READ)
	read.tooltip_text = CommunityView.tooltip_for(Links.licence())
	_read_licence.append(read)
	row.add_child(read)
	var local := CommunityView.text_button(Ui.WELCOME_LICENCE_LOCAL_COPY, _open_licence_local_copy, ELEMENT_LICENCE_LOCAL_COPY) if as_text \
		else CommunityView.secondary_button(Ui.WELCOME_LICENCE_LOCAL_COPY, _open_licence_local_copy, ELEMENT_LICENCE_LOCAL_COPY)
	_local_copy.append(local)
	row.add_child(local)
	var telemetry := CommunityView.text_button(Ui.WELCOME_TELEMETRY_LINK, _open_telemetry_docs, ELEMENT_TELEMETRY) if as_text \
		else CommunityView.secondary_button(Ui.WELCOME_TELEMETRY_LINK, _open_telemetry_docs, ELEMENT_TELEMETRY)
	telemetry.tooltip_text = CommunityView.tooltip_for(Links.telemetry())
	_telemetry_buttons.append(telemetry)
	row.add_child(telemetry)


func _build_server_step() -> Control:
	var parts := CommunityView.step_card(2, Ui.WELCOME_SERVER_HEADER)
	_server_step = parts["chrome"]
	var card_body: VBoxContainer = parts["body"]
	_server_status = CommunityView.paragraph("")
	_server_status.name = ELEMENT_SERVER_STATUS
	card_body.add_child(_server_status)

	var buttons := CommunityView.flow_row()
	buttons.name = "ServerButtons"
	_download_lite = CommunityView.primary_button("", _start_download.bind(TryllServerCache.LITE_VARIANT), ELEMENT_DOWNLOAD_LITE)
	_download_full = CommunityView.secondary_button("", _start_download.bind(TryllServerCache.FULL_VARIANT), ELEMENT_DOWNLOAD_FULL)
	_install_zip = CommunityView.secondary_button(Ui.WELCOME_INSTALL_ZIP, _start_install_from_zip, ELEMENT_INSTALL_ZIP)
	_cancel = CommunityView.secondary_button(Ui.WELCOME_CANCEL, _cancel_install, ELEMENT_CANCEL)
	for button: Button in [_download_lite, _download_full, _install_zip, _cancel]:
		buttons.add_child(button)
	card_body.add_child(buttons)

	_full_hint = CommunityView.paragraph(Ui.WELCOME_DOWNLOAD_FULL_HINT, true)
	_full_hint.name = "FullHint"
	card_body.add_child(_full_hint)
	_missing_step = CommunityView.paragraph(Ui.WELCOME_NEEDS_LICENCE, true)
	_missing_step.name = "NeedsLicence"
	TryllTheme.style_label(_missing_step, TryllTheme.warn())
	card_body.add_child(_missing_step)
	_progress = ProgressBar.new()
	_progress.name = "Progress"
	_progress.min_value = 0.0
	_progress.max_value = 100.0
	_progress.show_percentage = false
	_progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_body.add_child(_progress)
	_progress_label = CommunityView.paragraph("", true)
	_progress_label.name = "ProgressLabel"
	card_body.add_child(_progress_label)
	return parts["card"]


## The source survey card: header, question, a Dim note, one radio choice per source, then Send and Skip.
func _build_survey_card() -> Control:
	var survey := CommunityView.card(Ui.WELCOME_SURVEY_HEADER)
	survey.name = ELEMENT_SURVEY
	_survey_card = survey
	var card_body := survey.get_node(^"Body") as VBoxContainer
	card_body.add_child(CommunityView.paragraph(Ui.WELCOME_SURVEY_QUESTION))
	card_body.add_child(CommunityView.paragraph(Ui.WELCOME_SURVEY_NOTE, true))
	var group := ButtonGroup.new()
	_survey_choices.clear()
	var choices := VBoxContainer.new()
	choices.name = "Choices"
	for source_id: String in Survey.SOURCE_IDS:
		var choice := CheckBox.new()
		choice.name = ELEMENT_SURVEY_CHOICE_PREFIX + source_id
		choice.text = Survey.source_label(source_id)
		choice.button_group = group
		choice.focus_mode = Control.FOCUS_NONE
		choice.set_pressed_no_signal(source_id == _survey_choice)
		for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			choice.add_theme_color_override(state, TryllTheme.txt())
		choice.toggled.connect(_on_survey_toggled.bind(source_id))
		_survey_choices.append(choice)
		choices.add_child(choice)
	card_body.add_child(choices)
	var actions := CommunityView.flow_row()
	actions.name = "SurveyActions"
	_survey_send = CommunityView.primary_button(Ui.WELCOME_SURVEY_SEND, _send_survey, ELEMENT_SURVEY_SEND)
	_survey_skip = CommunityView.text_button(Ui.WELCOME_SURVEY_SKIP, _skip_survey, ELEMENT_SURVEY_SKIP)
	actions.add_child(_survey_send)
	actions.add_child(_survey_skip)
	card_body.add_child(actions)
	return survey


func _on_host_colors() -> void:
	# Rebuild the static chrome so the new host colours apply; keep all state.
	if _ctx == null:
		return
	_build()
	if not _banner_text.is_empty():
		_banner.call(&"bind", _banner_text, _banner_severity)
	refresh()


func _show_banner(text: String, severity: int) -> void:
	_banner_text = text
	_banner_severity = severity
	_banner.call(&"bind", text, severity)


func _hide_banner() -> void:
	_banner_text = ""
	_banner.call(&"dismiss")


# -- State --------------------------------------------------------------------


## Re-reads the licence and install state and updates every row, button and pill.
func refresh() -> void:
	if _server_status == null:
		return
	var install := install_state()
	var state := int(install["state"])
	var installed_variant := str(install["variant"])
	var busy := _installing or Installer.is_busy()
	var accepted := Licence.is_accepted()
	var has_licence_file := Licence.has_file()

	# 1. Licence. Without a LICENSE.md there is nothing to read; Accept still works.
	CommunityView.show(_licence_todo, not accepted)
	CommunityView.show(_licence_done, accepted)
	CommunityView.show(_licence_pending, not has_licence_file)
	for read: Button in _read_licence:
		CommunityView.show(read, has_licence_file)
	for local: Button in _local_copy:
		CommunityView.show(local, has_licence_file)
	CommunityView.set_step(_licence_step, accepted,
		Ui.WELCOME_STEP_DONE if accepted else Ui.WELCOME_STEP_REQUIRED,
		CommunityView.Tone.OK if accepted else CommunityView.Tone.WARN)

	# 2. Server. A server on disk starts only after the licence is accepted.
	var present := state == Installer.InstallState.BUNDLED or state == Installer.InstallState.INSTALLED
	var server_ready := accepted and present
	if present and not accepted:
		_set_status("◌ " + Ui.WELCOME_SERVER_AFTER_SETUP, TryllTheme.dim())
	else:
		_set_server_status(state, installed_variant)
	if state == Installer.InstallState.NO_PIN:
		CommunityView.set_step(_server_step, false, Ui.WELCOME_STEP_UNAVAILABLE, CommunityView.Tone.NEUTRAL)
	else:
		CommunityView.set_step(_server_step, server_ready,
			Ui.WELCOME_STEP_DONE if server_ready else Ui.WELCOME_STEP_REQUIRED,
			CommunityView.Tone.OK if server_ready else CommunityView.Tone.WARN)

	var can_install := _pin != null and state != Installer.InstallState.BUNDLED
	# This editor's platform only: a Mac must never offer the Windows zip.
	var lite: ServerPin.ServerVariant = _pin.find(TryllServerCache.LITE_VARIANT, ServerPin.platform_id()) if _pin != null else null
	var full: ServerPin.ServerVariant = _pin.find(TryllServerCache.FULL_VARIANT, ServerPin.platform_id()) if _pin != null else null
	var lite_installed := state == Installer.InstallState.INSTALLED and installed_variant == TryllServerCache.LITE_VARIANT
	var full_installed := state == Installer.InstallState.INSTALLED and installed_variant == TryllServerCache.FULL_VARIANT

	CommunityView.show(_download_lite, can_install and lite != null and not lite_installed and not full_installed)
	CommunityView.show(_download_full, can_install and full != null and not full_installed and _nvidia)
	CommunityView.show(_full_hint, _download_full.visible)
	CommunityView.show(_install_zip, can_install and not full_installed)
	CommunityView.show(_cancel, busy)
	CommunityView.show(_missing_step, can_install and not accepted and state != Installer.InstallState.INSTALLED)
	if lite != null:
		_download_lite.text = Ui.WELCOME_DOWNLOAD_LITE.replace("{size}", Formatters.decimal_bytes(lite.size))
	if full != null:
		_download_full.text = Ui.WELCOME_DOWNLOAD_FULL.replace("{size}", Formatters.decimal_bytes(full.size))

	CommunityView.set_action_enabled(_download_lite, accepted and not busy)
	CommunityView.set_action_enabled(_download_full, accepted and not busy)
	CommunityView.set_action_enabled(_install_zip, accepted and not busy)
	CommunityView.show(_progress, busy)
	CommunityView.show(_progress_label, busy)

	var done := (1 if accepted else 0) + (1 if server_ready else 0)
	_setup_progress.text = Ui.WELCOME_SETUP_PROGRESS.replace("{done}", str(done)).replace("{total}", str(SETUP_STEPS))

	# 3. The optional survey: not a step, never counted above.
	CommunityView.show(_survey_card, Survey.should_show(accepted))
	if _survey_send != null:
		CommunityView.set_action_enabled(_survey_send, Survey.is_source(_survey_choice))


## The install state shown: [code]{state: InstallState, variant: String}[/code] of
## [code]tryll_server_installer.gd[/code] [code]state_for[/code] for the window's pin, with the bundled flag from
## [code]TryllServerLauncher.editor_has_bundled_server()[/code] (or the test's injected value).
func install_state() -> Dictionary:
	var bundled := TryllServerLauncher.editor_has_bundled_server() if _bundled_override < 0 else _bundled_override == 1
	return Installer.state_for(_pin, bundled)


func _set_server_status(state: int, installed_variant: String) -> void:
	match state:
		Installer.InstallState.BUNDLED:
			_set_status("● " + Ui.WELCOME_SERVER_BUNDLED, TryllTheme.ok())
		Installer.InstallState.INSTALLED:
			var version := _pin.version if _pin != null else TryllVersion.VERSION
			_set_status("● " + Ui.WELCOME_SERVER_INSTALLED.replace("{version}", version).replace("{variant}", installed_variant), TryllTheme.ok())
		Installer.InstallState.NOT_INSTALLED:
			_set_status("◌ " + Ui.WELCOME_SERVER_MISSING, TryllTheme.warn())
		_:
			_set_status("◌ " + Ui.WELCOME_SERVER_NO_PIN, TryllTheme.dim())


func _set_status(text: String, color: Color) -> void:
	_server_status.text = text
	_server_color = color
	TryllTheme.style_label(_server_status, color)


func _update_progress() -> void:
	if not _installing or _progress == null:
		return
	var fraction := Installer.progress()
	var downloading := fraction > 0.0 and fraction < 1.0
	_progress.value = fraction * 100.0
	_progress_label.text = Ui.WELCOME_DOWNLOADING.replace("{percent}", str(Formatters.round_half_even(fraction * 100.0))) \
		if downloading else Ui.WELCOME_INSTALLING


## True when [param vendor] or [param adapter_name] names an NVIDIA GPU (any case).
static func is_nvidia(vendor: String, adapter_name: String) -> bool:
	return vendor.to_lower().contains("nvidia") or adapter_name.to_lower().contains("nvidia")


## True when the editor renders on an NVIDIA GPU ([code]RenderingServer[/code] adapter vendor or name).
static func detect_nvidia() -> bool:
	return is_nvidia(RenderingServer.get_video_adapter_vendor(), RenderingServer.get_video_adapter_name())


# -- Services -----------------------------------------------------------------


func _licence_service() -> Licence:
	var published: Object = _ctx.call(&"get_service", LICENCE_SERVICE) if _ctx != null else null
	if published is Licence:
		return published
	if _local_licence == null:
		_local_licence = Licence.new()
	return _local_licence


func _installer_service() -> Installer:
	var published: Object = _ctx.call(&"get_service", INSTALLER_SERVICE) if _ctx != null else null
	if published is Installer:
		return published
	if _local_installer == null:
		_local_installer = Installer.new()
		if _ctx != null:
			_local_installer.setup(_ctx)
	return _local_installer


func _prompts_service() -> Object:
	var published: Object = _ctx.call(&"get_service", PROMPTS_SERVICE) if _ctx != null else null
	if published != null:
		return published
	if _local_prompts == null:
		_local_prompts = Prompts.new()
	return _local_prompts


func _telemetry_service() -> Object:
	var published: Object = _ctx.call(&"get_service", TELEMETRY_SERVICE) if _ctx != null else null
	return published if published != null else Telemetry


func _connect_licence() -> void:
	var licence := _licence_service()
	if licence == _connected_licence:
		return
	_disconnect_licence()
	if licence != null and not licence.changed.is_connected(refresh):
		licence.changed.connect(refresh)
	_connected_licence = licence


func _disconnect_licence() -> void:
	if _connected_licence != null and is_instance_valid(_connected_licence) and _connected_licence.changed.is_connected(refresh):
		_connected_licence.changed.disconnect(refresh)
	_connected_licence = null


# -- Actions ------------------------------------------------------------------


## Accept, or Withdraw (which also stops the server this editor started). The licence's [code]changed[/code]
## signal refreshes the window. Awaitable.
func _on_licence_changed(accepted: bool) -> void:
	_connect_licence()
	var licence := _licence_service()
	await licence.set_accepted(accepted)


func _on_survey_toggled(on: bool, source_id: String) -> void:
	if on:
		_survey_choice = source_id
	elif _survey_choice == source_id:
		_survey_choice = ""
	refresh()


## Send: hands the chosen source to the telemetry service (fire and forget; it decides whether this editor may
## send), stores [code]answered[/code], hides the card and shows the thanks banner. Does nothing without a choice
## (the button is disabled then) or once the survey is done.
func _send_survey() -> void:
	if not Survey.is_source(_survey_choice) or Survey.is_done():
		return
	_telemetry_service().call(&"report_survey", _survey_choice)
	Survey.save(Survey.ANSWERED)
	_show_banner(Ui.WELCOME_SURVEY_THANKS, Status.Severity.SUCCESS)
	refresh()


## Skip: stores [code]skipped[/code] and hides the card. Nothing is sent.
func _skip_survey() -> void:
	if Survey.is_done():
		return
	Survey.save(Survey.SKIPPED)
	refresh()


func _on_show_at_startup_toggled(on: bool) -> void:
	Startup.set_show_at_startup(on)


func _open_getting_started() -> void:
	CommunityView.open_url(Links.getting_started())


## The online telemetry page: what the server sends and why.
func _open_telemetry_docs() -> void:
	CommunityView.open_url(Links.telemetry())


## "Read the licence": the licence page of the docs site (pinned to this version).
func _open_licence_docs() -> void:
	CommunityView.open_url(Links.licence())


## "Open local copy": the LICENSE.md shipped with the addon, in the OS handler.
func _open_licence_local_copy() -> void:
	CommunityView.open_file(Licence.licence_path())


func _open_help_window() -> void:
	if _ctx != null:
		_ctx.call(&"open", HELP_ID)


func _start_download(variant: String) -> void:
	await _run_install(Telemetry.SOURCE_DOWNLOAD, variant, "")


func _start_install_from_zip() -> void:
	var prompts := _prompts_service()
	var path := str(await prompts.call(&"open_file", Ui.WELCOME_INSTALL_ZIP, "", "zip"))
	if path.is_empty():
		return
	await _run_install(Telemetry.SOURCE_ZIP, "", path)


func _cancel_install() -> void:
	var installer := _installer_service()
	if installer != null:
		installer.cancel()


## Runs one install: refused (with the Warning banner) while the licence is not accepted, ignored while an install
## runs. Afterwards one telemetry event is sent and the Success or Error banner shows ([code]cancelled[/code] shows
## nothing). Awaitable.
func _run_install(source: String, variant: String, zip_path: String) -> void:
	if _installing or Installer.is_busy():
		return
	# The download needs only the licence.
	if not Licence.is_accepted():
		_show_banner(Ui.WELCOME_NEEDS_LICENCE, Status.Severity.WARNING)
		return

	_installing = true
	_hide_banner()
	refresh()
	_update_progress()
	# The services are fetched before the await and passed in, so the static coroutine still sends the telemetry
	# event when this window content is freed meanwhile (for example the plugin is disabled mid-download).
	var result := await _install_and_report(_installer_service(), _telemetry_service(), _pin, source, variant, zip_path)
	_installing = false

	if result.ok:
		_show_banner(Ui.WELCOME_INSTALL_DONE, Status.Severity.SUCCESS)
	elif result.code != Installer.CODE_CANCELLED:
		_show_banner(Ui.WELCOME_INSTALL_FAILED.replace("{reason}", result.message), Status.Severity.ERROR)
	refresh()


## Runs one install ([param source] download or zip) and always sends its one telemetry event (spec 05 5.3), even
## when the window content is freed during the await: a static coroutine has no instance to lose. Returns the
## installer's result (a failure result when the installer returned none).
static func _install_and_report(installer: Installer, telemetry: Object, pin: ServerPin, source: String,
		variant: String, zip_path: String) -> Installer.Result:
	var result: Installer.Result = null
	if source == Telemetry.SOURCE_DOWNLOAD:
		result = await installer.download(pin, variant)
	else:
		result = await installer.install_zip(pin, zip_path, "")
	if result == null:
		result = Installer.Result.fail(Installer.CODE_EXTRACT_FAILED, "The server installer returned no result.")
	telemetry.call(&"report", result, pin, variant, source)
	return result


# -- Debug surface for headless window tests ----------------------------------


## The window state for tests (Unity [code]DebugSnapshot[/code] plus every button):
## [code]{owner_phase, local_op, caption, detail, banner, rows, status_line, status_color, setup_progress,
## licence_step, server_step, licence_accept_visible, licence_done_visible, licence_pending_visible,
## read_licence_visible, missing_step, full_hint_visible, progress_visible, progress_text, survey_visible,
## survey_choice, survey_sources, buttons}[/code]. [code]rows[/code] is the status line, then the community link
## labels. [code]survey_sources[/code] lists the survey choices as [code][id, label][/code] in display order.
## [code]buttons[/code] maps a button key (accept, withdraw, read_licence, local_copy, telemetry, download_lite,
## download_full, install_zip, cancel, open_help, survey_send, survey_skip, get_started, join_discord) to
## [code]{visible, enabled, text}[/code], where visible means shown inside its row.
func debug_snapshot() -> Dictionary:
	var rows: Array = [_server_status.text if _server_status != null else ""]
	for pair: Array in CommunityView.community_links():
		rows.append(str(pair[0]))
	var buttons := {
		"accept": _button_state(_accept),
		"withdraw": _button_state(_withdraw),
		"read_licence": _first_shown(_read_licence),
		"local_copy": _first_shown(_local_copy),
		"telemetry": _first_shown(_telemetry_buttons),
		"download_lite": _button_state(_download_lite),
		"download_full": _button_state(_download_full),
		"install_zip": _button_state(_install_zip),
		"cancel": _button_state(_cancel),
		"open_help": _button_state(_open_help),
		"survey_send": _button_state(_survey_send),
		"survey_skip": _button_state(_survey_skip),
	}
	var hero := _find(&"Hero")
	if hero != null:
		for child: Node in hero.get_children():
			var button := child as Button
			if button == null:
				continue
			buttons["get_started" if button.text == Ui.WELCOME_GET_STARTED else "join_discord"] = _button_state(button)
	return {
		"owner_phase": "Idle",
		"local_op": "installing" if _installing else "idle",
		"caption": _server_status.text if _server_status != null else "",
		"detail": "",
		"banner": debug_banner_text(),
		"rows": rows,
		"status_line": _server_status.text if _server_status != null else "",
		"status_color": _server_color,
		"setup_progress": _setup_progress.text if _setup_progress != null else "",
		"licence_step": _licence_step.status_pill.text if _licence_step != null else "",
		"server_step": _server_step.status_pill.text if _server_step != null else "",
		"licence_accept_visible": _shown(_licence_todo),
		"licence_done_visible": _shown(_licence_done),
		"licence_pending_visible": _shown(_licence_pending),
		"read_licence_visible": bool((buttons["read_licence"] as Dictionary)["visible"]),
		"missing_step": _missing_step.text if _shown(_missing_step) else "",
		"full_hint_visible": _shown(_full_hint),
		"progress_visible": _shown(_progress),
		"progress_text": _progress_label.text if _shown(_progress_label) else "",
		"survey_visible": _shown(_survey_card),
		"survey_choice": _survey_choice,
		"survey_sources": _survey_sources(),
		"buttons": buttons,
	}


## The banner text, or [code]""[/code] when none shows.
func debug_banner_text() -> String:
	return str(_banner.call(&"debug_text")) if _banner != null else ""


## The logo texture, or null.
func debug_logo() -> Texture2D:
	var logo := _find(StringName(ELEMENT_LOGO)) as TextureRect
	return logo.texture if logo != null else null


## Number of community chips.
func debug_community_button_count() -> int:
	return _community.get_child_count() if _community != null else 0


## Replaces the pin (a [code]tryll_server_pin.gd[/code] object or null) and refreshes.
func debug_set_pin_for_tests(pin: ServerPin) -> void:
	_pin = pin
	refresh()


## Injects the bundled-server flag: true / false, or null to ask the launcher again. Refreshes.
func debug_set_bundled_for_tests(bundled: Variant) -> void:
	_bundled_override = -1 if bundled == null else (1 if bool(bundled) else 0)
	refresh()


## Injects the NVIDIA detection. Refreshes.
func debug_set_nvidia_for_tests(nvidia: bool) -> void:
	_nvidia = nvidia
	refresh()


## Runs what Accept ([param accepted] true) or Withdraw does. Awaitable.
func debug_set_licence_for_tests(accepted: bool) -> void:
	await _on_licence_changed(accepted)


## Runs what the Telemetry button does.
func debug_open_telemetry_for_tests() -> void:
	_open_telemetry_docs()


## Runs what Get started does.
func debug_get_started_for_tests() -> void:
	_open_getting_started()


## Re-reads the licence file and the state (after a test swapped the file or the cache).
func debug_refresh_for_tests() -> void:
	refresh()


## Runs what a Download button does for [param variant]. Awaitable.
func debug_download_for_tests(variant: String) -> void:
	await _start_download(variant)


## Runs what Install from zip… does (the picker goes through the prompts service). Awaitable.
func debug_install_from_zip_for_tests() -> void:
	await _start_install_from_zip()


## Runs what Cancel does.
func debug_cancel_for_tests() -> void:
	_cancel_install()


## Runs what the "Show this window at startup" box does when set to [param on].
func debug_set_show_at_startup_for_tests(on: bool) -> void:
	_show_at_startup.button_pressed = on


## True while this window runs an install.
func debug_installing() -> bool:
	return _installing


## Clicks the survey choice of [param source_id] (as a click on its radio button).
func debug_choose_survey_for_tests(source_id: String) -> void:
	for choice: CheckBox in _survey_choices:
		if choice.name == ELEMENT_SURVEY_CHOICE_PREFIX + source_id:
			choice.button_pressed = true


## Clicks Send of the survey card; a disabled Send does nothing, as a real click.
func debug_survey_send_for_tests() -> void:
	if _survey_send != null and not _survey_send.disabled:
		_survey_send.pressed.emit()


## Clicks Skip of the survey card.
func debug_survey_skip_for_tests() -> void:
	if _survey_skip != null and not _survey_skip.disabled:
		_survey_skip.pressed.emit()


func _survey_sources() -> Array:
	var sources: Array = []
	for choice: CheckBox in _survey_choices:
		sources.append([str(choice.name).trim_prefix(ELEMENT_SURVEY_CHOICE_PREFIX), choice.text])
	return sources


func _button_state(button: Button) -> Dictionary:
	if button == null:
		return {"visible": false, "enabled": false, "text": ""}
	return {"visible": _shown(button), "enabled": not button.disabled, "text": button.text}


func _first_shown(buttons: Array[Button]) -> Dictionary:
	for button: Button in buttons:
		if _shown(button):
			return _button_state(button)
	return _button_state(buttons[0] if not buttons.is_empty() else null)


# True when [param control] and every parent up to this window content are visible (the window itself may be
# hidden).
func _shown(control: Control) -> bool:
	var node: Node = control
	while node != null and node != self:
		var item := node as CanvasItem
		if item != null and not item.visible:
			return false
		node = node.get_parent()
	return control != null


func _find(node_name: StringName) -> Node:
	return find_child(String(node_name), true, false)
