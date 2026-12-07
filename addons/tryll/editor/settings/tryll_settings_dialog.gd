# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Content of the Tryll Settings window (window id [code]settings[/code]): the Godot form of Unity's
## [code]Project Settings > Tryll Client[/code] page.
##
## Port of Unity's [code]TryllRuntimeSettingsProvider[/code] (spec 05 section 11, spec 04 section 18). One scrollable
## form with the sections Server Process, Custom Models, Run Guard (Editor), Connection Defaults, Inference Engines,
## Telemetry, Storage, Language and Lingotion, every help text and tooltip of the Unity page in Godot wording. Every
## control edits one [code]tryll/[/code] key of [ProjectSettings] (design 6.3) and saves [code]project.godot[/code] at
## once, without undo, as Unity does. Text fields commit on Enter or when they lose focus.
## [br][br]
## Writes go through the feature ([code]feature.gd[/code] [method write_setting]), whose settings watcher validates
## the value, stores its canonical form and restarts the editor's server where Unity's page does
## ([code]"Storage data folder"[/code], [code]"Lingotion setting"[/code], [code]"Lingotion folder"[/code]). The same
## watcher handles edits made in Godot's own Project Settings dialog; the window refreshes after each processed change,
## when it opens and when it regains focus. A text field the user is editing keeps its draft.
## [br][br]
## Rules kept from Unity: the Server Build Variant row shows only when more than one server variant has an exe; an
## invalid storage folder shows its error and [code]Move to TryllStorage[/code]; the Locale popup is built from the
## languages the registered models declare (manifest) with catalog counts, and a stored value that is not offered is
## shown, never rewritten; an invalid Lingotion folder is not stored; the licence key [code]Save[/code] button is
## enabled only when the trimmed draft differs from the saved key, and saving restarts the server
## ([code]"Lingotion licence key"[/code]). Every dialog goes through the [code]prompts[/code] service.
## [br][br]
## Tests read [method debug_snapshot] and drive every control and button through the [code]debug_*_for_tests[/code]
## methods; controls are named with the [code]ELEMENT_*[/code] constants.

const Logic := preload("res://addons/tryll/editor/settings/tryll_settings_logic.gd")
const Migration := preload("res://addons/tryll/editor/settings/tryll_storage_migration.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")
const CatalogFile := preload("res://addons/tryll/editor/graph_logic/tryll_model_catalog_file.gd")

## Window id.
const WINDOW_ID := "settings"
## Window title.
const TITLE := "Tryll Settings"
## Menu label (Project > Tools > Tryll).
const MENU_LABEL := "Settings"
## Minimum window size, unscaled pixels.
const MIN_SIZE := Vector2(520, 480)
## Size of the first open, unscaled pixels.
const INITIAL_SIZE := Vector2(680, 820)
## Width of the field labels, unscaled pixels.
const LABEL_WIDTH := 210.0
## Width of the Browse and Save buttons, unscaled pixels (Unity: 70 and 60).
const BUTTON_WIDTH := 70.0
## Service name of the prompts.
const PROMPTS_SERVICE := "prompts"
## Script class the Text Provider picker accepts.
const TEXT_PROVIDER_CLASS := "TryllTextProvider"

## Control names, for tests.
const ELEMENT_AUTO_LAUNCH := "tryll-settings-auto-launch"
const ELEMENT_LLAMA_BACKEND := "tryll-settings-llama-backend"
const ELEMENT_BUILD_VARIANT := "tryll-settings-build-variant"
const ELEMENT_BUILD_VARIANT_ROW := "tryll-settings-build-variant-row"
const ELEMENT_SERVER_INFO := "tryll-settings-server-info"
const ELEMENT_CATALOG := "tryll-settings-catalog"
const ELEMENT_CATALOG_BROWSE := "tryll-settings-catalog-browse"
const ELEMENT_RUN_GUARD := "tryll-settings-run-guard"
const ELEMENT_HOST := "tryll-settings-host"
const ELEMENT_PORT := "tryll-settings-port"
const ELEMENT_CONNECT_ATTEMPTS := "tryll-settings-connect-attempts"
const ELEMENT_RETRY_DELAY := "tryll-settings-retry-delay"
const ELEMENT_GAME_NAME := "tryll-settings-game-name"
const ELEMENT_TELEMETRY_LEVEL := "tryll-settings-telemetry-level"
const ELEMENT_STORAGE_FOLDER := "tryll-settings-storage-folder"
const ELEMENT_STORAGE_ERROR := "tryll-settings-storage-error"
const ELEMENT_MOVE_STORAGE := "tryll-settings-move-storage"
const ELEMENT_SAVE_FOLDER := "tryll-settings-save-folder"
const ELEMENT_LOCALE := "tryll-settings-locale"
const ELEMENT_LOCALE_INFO := "tryll-settings-locale-info"
const ELEMENT_LOCALE_COUNT := "tryll-settings-locale-count"
const ELEMENT_LOCALE_NOTE := "tryll-settings-locale-note"
const ELEMENT_LOCALE_WARNING := "tryll-settings-locale-warning"
const ELEMENT_TEXT_PROVIDER := "tryll-settings-text-provider"
const ELEMENT_LINGOTION_ENABLED := "tryll-settings-lingotion-enabled"
const ELEMENT_LINGOTION_BODY := "tryll-settings-lingotion-body"
const ELEMENT_LINGOTION_FOLDER := "tryll-settings-lingotion-folder"
const ELEMENT_LINGOTION_BROWSE := "tryll-settings-lingotion-browse"
const ELEMENT_LINGOTION_FOLDER_ERROR := "tryll-settings-lingotion-folder-error"
const ELEMENT_LINGOTION_KEY := "tryll-settings-lingotion-key"
const ELEMENT_LINGOTION_KEY_SAVE := "tryll-settings-lingotion-key-save"

const _SHOWN_META := &"tryll_shown"

var _ctx: RefCounted = null
var _feature: Object = null
var _local_prompts: Prompts = null
var _connected_window: Window = null
var _connected_watcher: Object = null
var _locale_values: PackedStringArray = PackedStringArray()
var _lingotion_draft_invalid: bool = false
var _key_draft_seen: bool = false

var _auto_launch: CheckBox = null
var _llama_backend: OptionButton = null
var _build_variant_row: Control = null
var _build_variant: OptionButton = null
var _server_info: Banner = null
var _catalog: LineEdit = null
var _run_guard: CheckBox = null
var _host: LineEdit = null
var _port: SpinBox = null
var _connect_attempts: SpinBox = null
var _retry_delay: SpinBox = null
var _game_name: LineEdit = null
var _telemetry_level: OptionButton = null
var _storage_folder: LineEdit = null
var _storage_error: Banner = null
var _move_storage: Button = null
var _save_folder: LineEdit = null
var _locale: OptionButton = null
var _locale_info: Banner = null
var _locale_count: Label = null
var _locale_note: Label = null
var _locale_warning: Banner = null
var _text_provider: EditorResourcePicker = null
var _lingotion_enabled: CheckBox = null
var _lingotion_body: VBoxContainer = null
var _lingotion_folder: LineEdit = null
var _lingotion_folder_error: Banner = null
var _lingotion_key: LineEdit = null
var _lingotion_key_save: Button = null


## Binds the window to the editor context [param ctx] and the settings [param feature] ([code]feature.gd[/code]; may
## be null, then writes only save and nothing restarts) and builds the form. Returns itself.
func setup(ctx: RefCounted, feature: Object = null) -> Control:
	_ctx = ctx
	_feature = feature
	name = "TryllSettings"
	_build()
	refresh()
	return self


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors)
	if not ProjectSettings.settings_changed.is_connected(refresh):
		ProjectSettings.settings_changed.connect(refresh)
	_connect_watcher()
	_connect_window_focus()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors)
	if ProjectSettings.settings_changed.is_connected(refresh):
		ProjectSettings.settings_changed.disconnect(refresh)
	_disconnect_watcher()
	_disconnect_window_focus()


## Window opened: re-reads every setting, the manifest and the catalog.
func on_window_opened(_args: Dictionary) -> void:
	_connect_window_focus()
	_key_draft_seen = false
	refresh()


# A host-colour change rebuilds the form, which makes a new, empty licence key field. The key draft is carried over
# (or, when no draft was shown yet, refresh() fills the saved key), so an empty field never enables Save and a Save
# or Enter can never delete the saved key by accident.
func _on_host_colors() -> void:
	var had_draft := _key_draft_seen and is_instance_valid(_lingotion_key)
	var key_draft := _lingotion_key.text if had_draft else ""
	_build()
	if had_draft:
		_lingotion_key.text = key_draft
	else:
		_key_draft_seen = false
	refresh()


# -- Layout -------------------------------------------------------------------


func _build() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.bg()))
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: StringName in [&"margin_left", &"margin_right"]:
		margin.add_theme_constant_override(side, TryllTheme.pxi(16.0))
	for side: StringName in [&"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, TryllTheme.pxi(12.0))
	scroll.add_child(margin)
	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", TryllTheme.pxi(14.0))
	margin.add_child(body)

	_build_server(_section(body, Logic.SECTION_SERVER))
	_build_custom_models(_section(body, Logic.SECTION_CUSTOM_MODELS))
	_build_run_guard(_section(body, Logic.SECTION_RUN_GUARD))
	_build_connection(_section(body, Logic.SECTION_CONNECTION))
	_section(body, Logic.SECTION_ENGINES).add_child(_info(Logic.ENGINES_INFO, Status.Severity.NEUTRAL))
	_build_telemetry(_section(body, Logic.SECTION_TELEMETRY))
	_build_storage(_section(body, Logic.SECTION_STORAGE))
	_build_language(_section(body, Logic.SECTION_LANGUAGE))
	_build_lingotion(_section(body, Logic.SECTION_LINGOTION))


func _build_server(section: VBoxContainer) -> void:
	_auto_launch = _check_box(ELEMENT_AUTO_LAUNCH, TryllSettings.KEY_AUTO_LAUNCH)
	section.add_child(_row(Logic.LABEL_AUTO_LAUNCH, _doc(TryllSettings.KEY_AUTO_LAUNCH), _auto_launch))
	_llama_backend = _option_button(ELEMENT_LLAMA_BACKEND, Logic.LLAMA_BACKEND_CHOICES, _on_llama_backend_selected)
	section.add_child(_row(Logic.LABEL_LLAMA_BACKEND, Logic.TOOLTIP_LLAMA_BACKEND, _llama_backend))
	_build_variant = _option_button(ELEMENT_BUILD_VARIANT, Logic.BUILD_VARIANT_CHOICES, _on_build_variant_selected)
	_build_variant_row = _row(Logic.LABEL_BUILD_VARIANT, _doc(TryllSettings.KEY_BUILD_VARIANT), _build_variant)
	_build_variant_row.name = ELEMENT_BUILD_VARIANT_ROW
	section.add_child(_build_variant_row)
	_server_info = _info("", Status.Severity.NEUTRAL)
	_server_info.name = ELEMENT_SERVER_INFO
	section.add_child(_server_info)


func _build_custom_models(section: VBoxContainer) -> void:
	section.add_child(_note(Logic.CUSTOM_MODELS_HELP))
	_catalog = _line_edit(ELEMENT_CATALOG, _commit_catalog)
	var browse := _button(ELEMENT_CATALOG_BROWSE, Logic.BUTTON_BROWSE, _browse_catalog)
	section.add_child(_row(Logic.LABEL_CATALOG, _doc(TryllSettings.KEY_USER_CATALOG_PATH), _catalog, browse))


func _build_run_guard(section: VBoxContainer) -> void:
	_run_guard = _check_box(ELEMENT_RUN_GUARD, TryllSettings.KEY_RUN_MODEL_GUARD)
	section.add_child(_row(Logic.LABEL_RUN_GUARD, _doc(TryllSettings.KEY_RUN_MODEL_GUARD), _run_guard))


func _build_connection(section: VBoxContainer) -> void:
	_host = _line_edit(ELEMENT_HOST, _commit_text.bind(ELEMENT_HOST, TryllSettings.KEY_HOST))
	section.add_child(_row(Logic.LABEL_HOST, _doc(TryllSettings.KEY_HOST), _host))
	_port = _spin_box(ELEMENT_PORT, TryllSettings.KEY_PORT, 1.0, 65535.0, 1.0, false)
	section.add_child(_row(Logic.LABEL_PORT, _doc(TryllSettings.KEY_PORT), _port))
	_connect_attempts = _spin_box(ELEMENT_CONNECT_ATTEMPTS, TryllSettings.KEY_CONNECT_MAX_ATTEMPTS, 1.0, 1000.0, 1.0, true)
	section.add_child(_row(Logic.LABEL_CONNECT_ATTEMPTS, _doc(TryllSettings.KEY_CONNECT_MAX_ATTEMPTS), _connect_attempts))
	_retry_delay = _spin_box(ELEMENT_RETRY_DELAY, TryllSettings.KEY_CONNECT_RETRY_DELAY_SECONDS, 0.0, 60.0, 0.1, true)
	section.add_child(_row(Logic.LABEL_RETRY_DELAY, _doc(TryllSettings.KEY_CONNECT_RETRY_DELAY_SECONDS), _retry_delay))


func _build_telemetry(section: VBoxContainer) -> void:
	_game_name = _line_edit(ELEMENT_GAME_NAME, _commit_text.bind(ELEMENT_GAME_NAME, TryllSettings.KEY_GAME_NAME))
	_game_name.placeholder_text = str(TryllSettings.def_of(TryllSettings.KEY_GAME_NAME).get("hint_string", ""))
	section.add_child(_row(Logic.LABEL_GAME_NAME, _doc(TryllSettings.KEY_GAME_NAME), _game_name))
	section.add_child(_note(Logic.GAME_NAME_HELP))
	_telemetry_level = _option_button(ELEMENT_TELEMETRY_LEVEL, Logic.TELEMETRY_LEVEL_CHOICES, _on_telemetry_level_selected)
	section.add_child(_row(Logic.LABEL_TELEMETRY_LEVEL, _doc(TryllSettings.KEY_TELEMETRY_LEVEL), _telemetry_level))
	section.add_child(_note(Logic.TELEMETRY_HELP))


func _build_storage(section: VBoxContainer) -> void:
	section.add_child(_info(Logic.STORAGE_INFO, Status.Severity.NEUTRAL))
	_storage_folder = _line_edit(ELEMENT_STORAGE_FOLDER, _commit_storage)
	section.add_child(_row(Logic.LABEL_STORAGE_FOLDER, _doc(TryllSettings.KEY_STORAGE_DATA_FOLDER), _storage_folder))
	_storage_error = _info("", Status.Severity.ERROR)
	_storage_error.name = ELEMENT_STORAGE_ERROR
	section.add_child(_storage_error)
	_move_storage = _button(ELEMENT_MOVE_STORAGE, Logic.BUTTON_MOVE_STORAGE, _move_to_tryll_storage)
	_move_storage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_move_storage.custom_minimum_size.x = 0.0
	section.add_child(_move_storage)
	_save_folder = _line_edit(ELEMENT_SAVE_FOLDER, _commit_text.bind(ELEMENT_SAVE_FOLDER, TryllSettings.KEY_SAVE_FOLDER))
	section.add_child(_row(Logic.LABEL_SAVE_FOLDER, _doc(TryllSettings.KEY_SAVE_FOLDER), _save_folder))


func _build_language(section: VBoxContainer) -> void:
	_locale_info = _info("", Status.Severity.NEUTRAL)
	_locale_info.name = ELEMENT_LOCALE_INFO
	section.add_child(_locale_info)
	_locale = _option_button(ELEMENT_LOCALE, PackedStringArray(), _on_locale_selected)
	section.add_child(_row(Logic.LABEL_LOCALE, _doc(TryllSettings.KEY_LOCALE), _locale))
	_locale_count = _mini_label(ELEMENT_LOCALE_COUNT)
	section.add_child(_indented(_locale_count))
	_locale_note = _note("")
	_locale_note.name = ELEMENT_LOCALE_NOTE
	section.add_child(_locale_note)
	_locale_warning = _info("", Status.Severity.WARNING)
	_locale_warning.name = ELEMENT_LOCALE_WARNING
	section.add_child(_locale_warning)
	_text_provider = EditorResourcePicker.new()
	_text_provider.name = ELEMENT_TEXT_PROVIDER
	_text_provider.base_type = TEXT_PROVIDER_CLASS
	_text_provider.editable = true
	_text_provider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_provider.resource_changed.connect(_on_text_provider_changed)
	section.add_child(_row(Logic.LABEL_TEXT_PROVIDER, _doc(TryllSettings.KEY_TEXT_PROVIDER), _text_provider))
	section.add_child(_note(Logic.TEXT_PROVIDER_HELP))


func _build_lingotion(section: VBoxContainer) -> void:
	_lingotion_enabled = _check_box(ELEMENT_LINGOTION_ENABLED, TryllSettings.KEY_LINGOTION_ENABLED)
	section.add_child(_row(Logic.LABEL_LINGOTION_ENABLED, Logic.TOOLTIP_LINGOTION_ENABLED, _lingotion_enabled))
	_lingotion_body = VBoxContainer.new()
	_lingotion_body.name = ELEMENT_LINGOTION_BODY
	_lingotion_body.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	section.add_child(_lingotion_body)
	_lingotion_body.add_child(_info(Logic.LINGOTION_INFO, Status.Severity.NEUTRAL))
	_lingotion_folder = _line_edit(ELEMENT_LINGOTION_FOLDER, _commit_lingotion_folder)
	var browse := _button(ELEMENT_LINGOTION_BROWSE, Logic.BUTTON_BROWSE, _browse_lingotion_folder)
	_lingotion_body.add_child(_row(Logic.LABEL_LINGOTION_FOLDER, Logic.TOOLTIP_LINGOTION_FOLDER, _lingotion_folder, browse))
	_lingotion_folder_error = _info("", Status.Severity.ERROR)
	_lingotion_folder_error.name = ELEMENT_LINGOTION_FOLDER_ERROR
	_lingotion_body.add_child(_lingotion_folder_error)
	_lingotion_body.add_child(_note(Logic.LINGOTION_FOLDER_HELP))
	_lingotion_key = LineEdit.new()
	_lingotion_key.name = ELEMENT_LINGOTION_KEY
	_lingotion_key.secret = true
	_lingotion_key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lingotion_key.text_changed.connect(_on_key_draft_changed)
	_lingotion_key.text_submitted.connect(_on_key_submitted)
	_lingotion_key_save = _button(ELEMENT_LINGOTION_KEY_SAVE, Logic.BUTTON_SAVE, _save_licence_key)
	_lingotion_body.add_child(_row(Logic.LABEL_LINGOTION_KEY, Logic.TOOLTIP_LINGOTION_KEY, _lingotion_key, _lingotion_key_save))


# -- Widget builders ------------------------------------------------------------


func _section(parent: VBoxContainer, title: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.name = title.replace(" ", "").replace("(", "").replace(")", "")
	section.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	var heading := Label.new()
	heading.name = "Title"
	heading.text = title
	TryllTheme.style_label(heading, TryllTheme.txt(), 13.0, true)
	section.add_child(heading)
	parent.add_child(section)
	return section


func _row(label_text: String, tooltip: String, control: Control, extra: Control = null) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	var label := Label.new()
	label.name = "Label"
	label.text = label_text
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.custom_minimum_size.x = TryllTheme.px(LABEL_WIDTH)
	label.clip_text = true
	TryllTheme.style_label(label, TryllTheme.txt())
	row.add_child(label)
	control.tooltip_text = tooltip
	if not (control is CheckBox):
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	if extra != null:
		row.add_child(extra)
	return row


func _indented(control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	var spacer := Control.new()
	spacer.custom_minimum_size.x = TryllTheme.px(LABEL_WIDTH)
	row.add_child(spacer)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


func _info(text: String, severity: int) -> Banner:
	var banner := Banner.new()
	banner.bind(text, severity)
	return banner


func _note(text: String) -> Label:
	var label := TryllTheme.muted(text)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _mini_label(element: String) -> Label:
	var label := Label.new()
	label.name = element
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(label, TryllTheme.dim(), 10.0)
	return label


func _check_box(element: String, key: String) -> CheckBox:
	var box := CheckBox.new()
	box.name = element
	box.toggled.connect(_on_check_toggled.bind(key))
	return box


func _option_button(element: String, choices: PackedStringArray, on_selected: Callable) -> OptionButton:
	var option := OptionButton.new()
	option.name = element
	option.fit_to_longest_item = false
	option.clip_text = true
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for choice: String in choices:
		option.add_item(choice)
	option.item_selected.connect(on_selected)
	return option


func _line_edit(element: String, commit: Callable) -> LineEdit:
	var edit := LineEdit.new()
	edit.name = element
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_submitted.connect(func(_text: String) -> void: commit.call())
	edit.focus_exited.connect(commit)
	return edit


func _spin_box(element: String, key: String, min_value: float, max_value: float, step: float, or_greater: bool) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = element
	spin.min_value = min_value
	spin.max_value = max_value
	spin.step = step
	spin.allow_greater = or_greater
	spin.rounded = step >= 1.0
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.value_changed.connect(_on_spin_changed.bind(key))
	return spin


func _button(element: String, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.name = element
	button.text = text
	button.custom_minimum_size.x = TryllTheme.px(BUTTON_WIDTH)
	button.pressed.connect(on_pressed)
	return button


func _doc(key: String) -> String:
	return str(TryllSettings.def_of(key).get("doc", ""))


# -- Refresh --------------------------------------------------------------------


## Re-reads every setting, the manifest and the catalog and updates the controls. A text field the user is editing
## keeps its draft.
func refresh() -> void:
	if _auto_launch == null:
		return
	_auto_launch.set_pressed_no_signal(TryllSettings.auto_launch())
	_llama_backend.select(Logic.llama_backend_index(TryllSettings.llama_cpp_backend()))
	_build_variant.select(clampi(TryllSettings.build_variant(), 0, Logic.BUILD_VARIANT_CHOICES.size() - 1))
	_build_variant_row.visible = Logic.shows_build_variant(TryllServerLauncher.editor_available_variants())
	_server_info.bind(Logic.server_info(TryllServerLauncher.editor_has_bundled_server()), Status.Severity.NEUTRAL)
	_sync_line(_catalog, TryllSettings.user_models_catalog_path())
	_run_guard.set_pressed_no_signal(TryllSettings.run_model_guard())
	_sync_line(_host, str(TryllSettings.get_value(TryllSettings.KEY_HOST)))
	_port.set_value_no_signal(float(TryllSettings.port()))
	_connect_attempts.set_value_no_signal(float(TryllSettings.connect_max_attempts()))
	_retry_delay.set_value_no_signal(TryllSettings.connect_retry_delay_seconds())
	_sync_line(_game_name, TryllSettings.game_name())
	_telemetry_level.select(clampi(TryllSettings.telemetry_level(), 0, Logic.TELEMETRY_LEVEL_CHOICES.size() - 1))
	_refresh_storage()
	_sync_line(_save_folder, TryllSettings.save_folder())
	_refresh_language()
	_refresh_text_provider()
	_refresh_lingotion()


func _refresh_storage() -> void:
	_sync_line(_storage_folder, TryllSettings.storage_data_folder())
	var check := Logic.check_storage_folder(TryllPathUtil.project_root(), TryllSettings.storage_data_folder())
	if bool(check["ok"]):
		_storage_error.dismiss()
		_move_storage.visible = false
	else:
		_storage_error.bind(str(check["error"]), Status.Severity.ERROR)
		_move_storage.visible = true


func _refresh_language() -> void:
	var state := Logic.language_state(Env.manifest(), CatalogFile.is_available(), CatalogFile.counts_by_language(), CatalogFile.model_count(), TryllSettings.locale())
	_locale_info.bind(str(state["info"]), Status.Severity.NEUTRAL)
	var options: Dictionary = state["options"]
	var labels: PackedStringArray = options["labels"]
	_locale_values = options["values"]
	_locale.clear()
	for label: String in labels:
		_locale.add_item(label)
	_locale.select(int(options["index"]))
	_locale_count.text = str(state["count_text"])
	_locale_count.get_parent().visible = not _locale_count.text.is_empty()
	_locale_note.text = str(state["note"])
	_locale_note.visible = not _locale_note.text.is_empty()
	_locale_warning.bind(str(state["warning"]), Status.Severity.WARNING)


func _refresh_text_provider() -> void:
	var path := TryllSettings.text_provider_path()
	var current := _text_provider.edited_resource
	if path.is_empty():
		if current != null:
			_text_provider.edited_resource = null
		return
	if current != null and current.resource_path == path:
		return
	_text_provider.edited_resource = _stored_text_provider()


# The stored text provider when it is one (a resource of another type is not shown: the picker only accepts
# TryllTextProvider), else null.
func _stored_text_provider() -> Resource:
	var resource := TryllSettings.text_provider()
	return resource if resource is TryllTextProvider else null


func _refresh_lingotion() -> void:
	var enabled := TryllSettings.lingotion_enabled()
	_lingotion_enabled.set_pressed_no_signal(enabled)
	_lingotion_body.visible = enabled
	var stored := TryllSettings.lingotion_folder()
	_sync_line(_lingotion_folder, stored)
	var draft_invalid := _lingotion_draft_invalid and _lingotion_folder.text != stored
	if not draft_invalid:
		_lingotion_draft_invalid = false
	var invalid := draft_invalid or Logic.normalized_lingotion_folder(stored).is_empty()
	if invalid:
		_lingotion_folder_error.bind(Logic.LINGOTION_FOLDER_ERROR, Status.Severity.ERROR)
	else:
		_lingotion_folder_error.dismiss()
	if not _key_draft_seen:
		_lingotion_key.text = TryllSettings.read_lingotion_licence_key()
		_key_draft_seen = true
	_update_key_save()


# A field the user changed since it was last filled keeps its draft while it has focus.
func _sync_line(edit: LineEdit, value: String) -> void:
	var shown := str(edit.get_meta(_SHOWN_META, edit.text))
	if edit.has_focus() and edit.text != shown:
		return
	_set_line(edit, value)


func _set_line(edit: LineEdit, value: String) -> void:
	if edit.text != value:
		edit.text = value
	edit.set_meta(_SHOWN_META, value)


# -- Writes ---------------------------------------------------------------------


func _write(key: String, value: Variant) -> void:
	if _feature != null and is_instance_valid(_feature) and _feature.has_method(&"write_setting"):
		_feature.call(&"write_setting", key, value)
	else:
		Logic.write_setting(key, value)
	refresh()


func _on_check_toggled(on: bool, key: String) -> void:
	if bool(TryllSettings.get_value(key)) == on:
		return
	_write(key, on)


func _on_spin_changed(value: float, key: String) -> void:
	var def := TryllSettings.def_of(key)
	var typed: Variant = int(round(value)) if int(def.get("type", TYPE_FLOAT)) == TYPE_INT else value
	if TryllSettings.get_value(key) == typed:
		return
	_write(key, typed)


func _on_llama_backend_selected(index: int) -> void:
	if index == Logic.llama_backend_index(TryllSettings.llama_cpp_backend()):
		return
	_write(TryllSettings.KEY_LLAMA_CPP_BACKEND, Logic.llama_backend_value(index))


func _on_build_variant_selected(index: int) -> void:
	if index == TryllSettings.build_variant():
		return
	_write(TryllSettings.KEY_BUILD_VARIANT, index)


func _on_telemetry_level_selected(index: int) -> void:
	if index == TryllSettings.telemetry_level():
		return
	_write(TryllSettings.KEY_TELEMETRY_LEVEL, index)


func _on_locale_selected(index: int) -> void:
	if index < 0 or index >= _locale_values.size():
		return
	var value := _locale_values[index]
	if value == TryllSettings.locale():
		return
	_write(TryllSettings.KEY_LOCALE, value)


func _commit_text(element: String, key: String) -> void:
	var edit := find_child(element, true, false) as LineEdit
	if edit == null:
		return
	var value := edit.text
	_set_line(edit, value)
	if str(TryllSettings.get_value(key)) == value:
		return
	_write(key, value)


func _commit_catalog() -> void:
	var value := _catalog.text
	_set_line(_catalog, value)
	if TryllSettings.user_models_catalog_path() == value:
		return
	_write(TryllSettings.KEY_USER_CATALOG_PATH, value)


func _commit_storage() -> void:
	var typed := _storage_folder.text
	var check := Logic.check_storage_folder(TryllPathUtil.project_root(), typed)
	var value: String = str(check["relative"]) if bool(check["ok"]) else typed
	if value != TryllSettings.storage_data_folder():
		_write(TryllSettings.KEY_STORAGE_DATA_FOLDER, value)
	_set_line(_storage_folder, TryllSettings.storage_data_folder())
	_refresh_storage()


func _commit_lingotion_folder() -> void:
	var typed := _lingotion_folder.text
	var normalized := Logic.normalized_lingotion_folder(typed)
	if normalized.is_empty():
		_lingotion_draft_invalid = true
		_lingotion_folder.set_meta(_SHOWN_META, TryllSettings.lingotion_folder())
		_lingotion_folder_error.bind(Logic.LINGOTION_FOLDER_ERROR, Status.Severity.ERROR)
		return
	_lingotion_draft_invalid = false
	if normalized != TryllSettings.lingotion_folder():
		_write(TryllSettings.KEY_LINGOTION_FOLDER, normalized)
	_set_line(_lingotion_folder, TryllSettings.lingotion_folder())
	_refresh_lingotion()


func _on_text_provider_changed(resource: Resource) -> void:
	if resource == null:
		if not TryllSettings.text_provider_path().is_empty():
			_write(TryllSettings.KEY_TEXT_PROVIDER, "")
		return
	var path := resource.resource_path
	if path.is_empty() or path.contains("::"):
		TryllLog.warning(Logic.TEXT_PROVIDER_UNSAVED)
		_text_provider.edited_resource = _stored_text_provider() if not TryllSettings.text_provider_path().is_empty() else null
		return
	if path == TryllSettings.text_provider_path():
		return
	_write(TryllSettings.KEY_TEXT_PROVIDER, path)


func _on_key_draft_changed(_text: String) -> void:
	_update_key_save()


func _on_key_submitted(_text: String) -> void:
	if not _lingotion_key_save.disabled:
		_save_licence_key()


func _update_key_save() -> void:
	_lingotion_key_save.disabled = _lingotion_key.text.strip_edges() == TryllSettings.read_lingotion_licence_key()


# -- Actions --------------------------------------------------------------------


func _browse_catalog() -> void:
	var project := TryllPathUtil.project_root()
	var picked := str(await _prompts().open_file(Logic.CATALOG_DIALOG_TITLE, project, Logic.CATALOG_EXTENSION))
	if picked.is_empty():
		return
	var result := TryllPathUtil.normalize_user_models_catalog_path(project, picked)
	if not bool(result["ok"]):
		await _prompts().notify(Logic.CATALOG_DIALOG_TITLE, str(result["error"]), "OK")
		return
	var error := TryllSettings.try_set_user_models_catalog_path(str(result["relative"]))
	if not error.is_ok():
		TryllLog.warning(error.message)
	_set_line(_catalog, TryllSettings.user_models_catalog_path())
	_notify_watcher()
	refresh()


func _move_to_tryll_storage() -> void:
	_commit_storage()
	var result: Dictionary
	if _feature != null and is_instance_valid(_feature) and _feature.has_method(&"move_to_tryll_storage"):
		result = await _feature.call(&"move_to_tryll_storage")
	else:
		result = Migration.try_move_to_tryll_storage(TryllPathUtil.project_root(), TryllSettings.storage_data_folder())
		if bool(result["ok"]):
			Logic.write_setting(TryllSettings.KEY_STORAGE_DATA_FOLDER, TryllSettings.DEFAULT_STORAGE_DATA_FOLDER)
	if bool(result["ok"]):
		TryllLog.info(Logic.MOVED_LOG)
	else:
		var error := str(result.get("error", ""))
		await _prompts().notify(Logic.MOVE_TITLE, error if not error.is_empty() else Logic.MOVE_FAILED_FALLBACK, "OK")
	_set_line(_storage_folder, TryllSettings.storage_data_folder())
	refresh()


func _browse_lingotion_folder() -> void:
	var storage_root := TryllSettings.resolve_storage_root()
	var start := storage_root
	var current := Logic.normalized_lingotion_folder(_lingotion_folder.text)
	if not current.is_empty() and DirAccess.dir_exists_absolute(storage_root.path_join(current)):
		start = storage_root.path_join(current)
	if not DirAccess.dir_exists_absolute(storage_root):
		DirAccess.make_dir_recursive_absolute(storage_root)
	var picked := str(await _prompts().open_dir(Logic.LINGOTION_DIALOG_TITLE, start))
	if picked.is_empty():
		return
	var result := TryllPathUtil.lingotion_folder_from_picked(storage_root, picked)
	if not bool(result["ok"]):
		await _prompts().notify(Logic.LINGOTION_NOTIFY_TITLE, str(result["error"]), "OK")
		return
	_lingotion_folder.text = str(result["relative"])
	_commit_lingotion_folder()


func _save_licence_key() -> void:
	var draft := _lingotion_key.text
	if draft.strip_edges() == TryllSettings.read_lingotion_licence_key():
		return
	var written := TryllSettings.write_lingotion_licence_key(draft)
	if written != OK:
		TryllLog.warning("The Lingotion licence key could not be saved (%s)." % error_string(written))
	_lingotion_key.text = TryllSettings.read_lingotion_licence_key()
	_update_key_save()
	if _feature != null and is_instance_valid(_feature) and _feature.has_method(&"request_restart"):
		_feature.call(&"request_restart", Logic.REASON_LINGOTION_KEY)


func _notify_watcher() -> void:
	var watcher := _watcher()
	if watcher != null:
		watcher.call(&"process_now")


func _prompts() -> Object:
	var published: Object = _ctx.call(&"get_service", PROMPTS_SERVICE) if _ctx != null else null
	if published != null:
		return published
	if _local_prompts == null:
		_local_prompts = Prompts.new()
	return _local_prompts


func _watcher() -> Object:
	if _feature != null and is_instance_valid(_feature) and _feature.has_method(&"get_watcher"):
		return _feature.call(&"get_watcher")
	return null


func _connect_watcher() -> void:
	var watcher := _watcher()
	if watcher == _connected_watcher:
		return
	_disconnect_watcher()
	if watcher != null and watcher.has_signal(&"processed") and not watcher.is_connected(&"processed", refresh):
		watcher.connect(&"processed", refresh)
	_connected_watcher = watcher


func _disconnect_watcher() -> void:
	if _connected_watcher != null and is_instance_valid(_connected_watcher) and _connected_watcher.is_connected(&"processed", refresh):
		_connected_watcher.disconnect(&"processed", refresh)
	_connected_watcher = null


func _connect_window_focus() -> void:
	var window := get_window() if is_inside_tree() else null
	if window == _connected_window:
		return
	_disconnect_window_focus()
	if window != null and not window.focus_entered.is_connected(refresh):
		window.focus_entered.connect(refresh)
	_connected_window = window


func _disconnect_window_focus() -> void:
	if _connected_window != null and is_instance_valid(_connected_window) and _connected_window.focus_entered.is_connected(refresh):
		_connected_window.focus_entered.disconnect(refresh)
	_connected_window = null


# -- Debug surface for headless window tests ------------------------------------


## The window state for tests: every control's value and visibility, the help and error boxes, the Locale options
## and the licence key Save state.
func debug_snapshot() -> Dictionary:
	var locale_labels := PackedStringArray()
	for i in _locale.item_count:
		locale_labels.append(_locale.get_item_text(i))
	var provider := _text_provider.edited_resource
	return {
		"auto_launch": _auto_launch.button_pressed,
		"llama_backend": _llama_backend.get_item_text(_llama_backend.selected),
		"build_variant_visible": _build_variant_row.visible,
		"build_variant": _build_variant.get_item_text(_build_variant.selected),
		"server_info": _server_info.debug_text(),
		"catalog": _catalog.text,
		"run_guard": _run_guard.button_pressed,
		"host": _host.text,
		"port": int(_port.value),
		"connect_attempts": int(_connect_attempts.value),
		"retry_delay": _retry_delay.value,
		"game_name": _game_name.text,
		"telemetry_level": _telemetry_level.get_item_text(_telemetry_level.selected),
		"storage_folder": _storage_folder.text,
		"storage_error": _storage_error.debug_text(),
		"move_storage_visible": _move_storage.visible,
		"save_folder": _save_folder.text,
		"locale_info": _locale_info.debug_text(),
		"locale_options": locale_labels,
		"locale_index": _locale.selected,
		"locale_count": _locale_count.text if _locale_count.get_parent().visible else "",
		"locale_note": _locale_note.text if _locale_note.visible else "",
		"locale_warning": _locale_warning.debug_text(),
		"text_provider": provider.resource_path if provider != null else "",
		"lingotion_enabled": _lingotion_enabled.button_pressed,
		"lingotion_body_visible": _lingotion_body.visible,
		"lingotion_folder": _lingotion_folder.text,
		"lingotion_folder_error": _lingotion_folder_error.debug_text(),
		"lingotion_key_save_enabled": not _lingotion_key_save.disabled,
	}


## The control named [param element] (an [code]ELEMENT_*[/code] constant), or null.
func debug_control(element: String) -> Control:
	return find_child(element, true, false) as Control


## Types [param text] into the text field [param element] and commits it (Enter).
func debug_set_text_for_tests(element: String, text: String) -> void:
	var edit := debug_control(element) as LineEdit
	if edit == null:
		return
	edit.text = text
	edit.text_submitted.emit(text)


## Sets the check box [param element] as a click would.
func debug_toggle_for_tests(element: String, on: bool) -> void:
	var box := debug_control(element) as CheckBox
	if box != null:
		box.button_pressed = on


## Picks item [param index] of the popup [param element] as a click would.
func debug_select_for_tests(element: String, index: int) -> void:
	var option := debug_control(element) as OptionButton
	if option == null or index < 0 or index >= option.item_count:
		return
	option.select(index)
	option.item_selected.emit(index)


## Sets the number field [param element] as typing would.
func debug_set_value_for_tests(element: String, value: float) -> void:
	var spin := debug_control(element) as SpinBox
	if spin != null:
		spin.value = value


## Assigns [param resource] in the Text Provider picker as a pick would (null clears it).
func debug_pick_text_provider_for_tests(resource: Resource) -> void:
	_text_provider.edited_resource = resource
	_text_provider.resource_changed.emit(resource)


## Runs what the Catalog "Browse" button does. Awaitable.
func debug_browse_catalog_for_tests() -> void:
	await _browse_catalog()


## Runs what "Move to TryllStorage" does. Awaitable.
func debug_move_storage_for_tests() -> void:
	await _move_to_tryll_storage()


## Runs what the Lingotion folder "Browse" button does. Awaitable.
func debug_browse_lingotion_for_tests() -> void:
	await _browse_lingotion_folder()


## Types [param draft] into the licence key field and presses "Save" when it is enabled. Returns whether it was.
func debug_save_licence_key_for_tests(draft: String) -> bool:
	_lingotion_key.text = draft
	_update_key_save()
	if _lingotion_key_save.disabled:
		return false
	_save_licence_key()
	return true
