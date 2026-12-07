# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Storage file picker (tag [code]file_picker=<plain|embedded|voice>[/code]; spec 04 7.7, Unity
## [code]TryllFilePickerDrawer[/code]).
##
## Row: a path field (commits on Enter or focus loss) and a [code]...[/code] browse button. The
## stored value is always relative to the storage root with forward slashes; typed [code]\[/code]
## becomes [code]/[/code]. An absolute path or one containing [code]..[/code] gets the invalid tint
## (the server rejects it). Browse resolves the storage root fresh, creates it when missing, opens a
## file dialog with the field's filters through the [code]prompts[/code] service and stores the
## result relative to the root; a file outside the root is not stored and logs a warning. The
## button is disabled while the Storage Data Folder setting is invalid.
## [br][br]
## Translation guard: when a typed or picked path sits inside [code]loc/<lang>/[/code], a dialog
## offers to link the default file instead (Tryll finds the translation beside it on its own). A
## value that still points into [code]loc/<lang>/[/code] gets an amber underline and a tooltip.

const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")

## Translation folder name (server [code]kLocFolder[/code] in StoragePathResolver.h).
const LOC_FOLDER := "loc"
## Title of the browse dialog.
const DIALOG_TITLE := "Select storage file"
## Browse button text.
const BROWSE_TEXT := "..."
## Browse tooltip while the storage folder setting is valid.
const BROWSE_TOOLTIP := "Browse for a storage file under the project storage root (TryllStorage by default)."
## Browse tooltip while the storage folder setting is invalid (Godot wording of the Unity text).
const BROWSE_DISABLED_TOOLTIP := "Fix Storage Data Folder in Project > Tools > Tryll > Settings first (must be a folder inside the project, not under addons/; use Move to TryllStorage)."
## Title of the translation guard dialog.
const GUARD_TITLE := "Tryll — link the default file?"
## OK button of the translation guard dialog.
const GUARD_OK := "Link default file"
## Cancel button of the translation guard dialog.
const GUARD_CANCEL := "Keep this translation"
## Field name of the embedded storage config (JSON filter).
const EMBEDDED_FIELD := "embedded_string_storage"
## Field name of a voice clip (WAV filter).
const REFERENCE_VOICE_FIELD := "reference_voice"
## Class whose path field is a LoRA adapter (GGUF filter).
const LORA_ADAPTER_CLASS := "TryllLoraAdapter"

var _edit: LineEdit
var _browse: Button
var _underline: ColorRect
var _busy: bool = false


## True for a value the server rejects: absolute ([code]/[/code], [code]\[/code], a drive letter)
## or containing [code]..[/code]. Empty is valid.
static func is_invalid_path(value: String) -> bool:
	if value.is_empty():
		return false
	if value[0] == "/" or value[0] == "\\":
		return true
	if value.length() >= 2 and value[1] == ":":
		return true
	return value.contains("..")


## Typed text as stored: backslashes become forward slashes.
static func normalize_typed(text: String) -> String:
	return text.replace("\\", "/")


## The translation language of [param relative] when it sits inside [code]loc/<lang>/[/code]
## (with at least one more part), as [code]{language, default_path}[/code]; empty when it does not.
## [code]default_path[/code] is the path without the [code]loc/<lang>[/code] pair.
static func localized_folder_language(relative: String) -> Dictionary:
	if relative.is_empty():
		return {}
	var parts := relative.split("/")
	for i in range(0, parts.size() - 2):
		if parts[i] != LOC_FOLDER or parts[i + 1].is_empty():
			continue
		var rebuilt := PackedStringArray()
		for j in parts.size():
			if j != i and j != i + 1:
				rebuilt.append(parts[j])
		return {"language": parts[i + 1], "default_path": "/".join(rebuilt)}
	return {}


## Filters of the browse dialog as label / extension pairs ([code]tryll_editor_prompts.gd
## open_file_filters[/code]) for field [param field] declared on [param owner_class].
static func filters_for(field: String, owner_class: String) -> PackedStringArray:
	if field.nocasecmp_to(EMBEDDED_FIELD) == 0:
		return PackedStringArray(["Embedded storage config", "json", "All files", "*"])
	if owner_class == LORA_ADAPTER_CLASS:
		return PackedStringArray(["LoRA adapters", "gguf", "All files", "*"])
	if field == REFERENCE_VOICE_FIELD:
		return PackedStringArray(["Voice clips", "wav", "All files", "*"])
	return PackedStringArray(["Plain storage files", "txt,json,mm.json", "All files", "*"])


## [param absolute_path] relative to [param root] with forward slashes, as [code]{ok, relative}[/code].
## Not ok when the file is outside the root (another drive, above it) or the result is invalid.
static func relative_to_root(root: String, absolute_path: String) -> Dictionary:
	var clean_root := root.replace("\\", "/").simplify_path().trim_suffix("/")
	var clean_path := absolute_path.replace("\\", "/").simplify_path()
	var prefix := clean_root + "/"
	if clean_root.is_empty() or not clean_path.to_lower().begins_with(prefix.to_lower()):
		return {"ok": false, "relative": clean_path}
	var relative := clean_path.substr(prefix.length())
	return {"ok": not relative.is_empty() and not is_invalid_path(relative), "relative": relative}


## Message of the translation guard dialog for [param relative] in [code]loc/<language>/[/code].
static func guard_message(relative: String, language: String, default_path: String) -> String:
	return ("'%s' is a translation inside 'loc/%s/'.\n\nLink the default file instead?\n\n    %s\n\n" \
			+ "Tryll looks in 'loc/<language>/' beside the linked file automatically, so linking the default " \
			+ "picks up this '%s' translation when the session runs in that language — and falls back to the " \
			+ "default elsewhere.\n\nLinking the translation directly would use '%s' in every language.") \
			% [relative, language, default_path, language, language]


## Tooltip of a value that links the [param language] translation directly.
static func pinned_tooltip(language: String) -> String:
	return ("This links a '%s' translation directly, so it is used in every language. Link the default " \
			+ "file instead — Tryll finds the 'loc/<language>/' copy on its own.") % language


## Warning (without the [code][Tryll][/code] prefix) for a picked file outside [param root].
static func outside_root_message(root: String) -> String:
	return ("Selected file is outside the storage root '%s'. Set Project > Tools > Tryll > Settings → " \
			+ "Storage Data Folder to the folder that contains your storage files (default TryllStorage). " \
			+ "File not stored.") % root


## True when the Storage Data Folder setting resolves (the browse button is enabled).
static func storage_root_ok() -> bool:
	if Env.debug_override_for_tests.has("storage_root"):
		return true
	return bool(TryllSettings.validate_storage_data_folder().get("ok", false))


func _build() -> void:
	var column := VBoxContainer.new()
	column.name = "FilePickerColumn"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 0)
	add_child(column)
	var row := HBoxContainer.new()
	row.name = "FilePickerRow"
	row.add_theme_constant_override(&"separation", Style.pxi(Style.BROWSE_GAP))
	column.add_child(row)
	_edit = LineEdit.new()
	_edit.name = "PathEdit"
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_edit)
	add_focusable(_edit)
	_edit.text_submitted.connect(_on_text_submitted)
	_edit.focus_exited.connect(_on_focus_exited)
	_browse = Button.new()
	_browse.name = "BrowseButton"
	_browse.text = BROWSE_TEXT
	_browse.custom_minimum_size = Vector2(Style.px(Style.BROWSE_WIDTH), 0.0)
	row.add_child(_browse)
	add_focusable(_browse)
	_browse.pressed.connect(_on_browse_pressed)
	_underline = ColorRect.new()
	_underline.name = "LocaleUnderline"
	_underline.color = Style.LOCALE_PINNED_UNDERLINE
	_underline.custom_minimum_size = Vector2(0.0, Style.px(Style.UNDERLINE_HEIGHT))
	_underline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_underline.visible = false
	column.add_child(_underline)


func _update_property() -> void:
	_updating = true
	var current := read_text()
	if not _edit.has_focus() or _edit.text == current:
		_edit.text = current
	var invalid := is_invalid_path(current)
	set_invalid(invalid)
	var pinned := {} if invalid else localized_folder_language(current)
	_underline.visible = not pinned.is_empty()
	_edit.tooltip_text = pinned_tooltip(str(pinned["language"])) if not pinned.is_empty() else ""
	var ok := storage_root_ok()
	_browse.disabled = not ok
	_browse.tooltip_text = BROWSE_TOOLTIP if ok else BROWSE_DISABLED_TOOLTIP
	_updating = false


## The browse filters of this field.
func filters() -> PackedStringArray:
	var object := get_edited_object()
	var owner_class := object.get_class() if object != null else ""
	return filters_for(str(property_name()), owner_class)


## Commits typed [param text]: normalises slashes, runs the translation guard and stores the value.
## Awaitable; returns the stored value.
func commit_typed(text: String) -> String:
	var value := normalize_typed(text)
	if value == read_text():
		_edit.text = value
		return value
	_busy = true
	value = await offer_default_path(value)
	_busy = false
	_store(value)
	return value


## Opens the file dialog and stores the picked file. Awaitable; returns the stored value, or
## [code]""[/code] when nothing was stored (cancelled, or outside the storage root).
func browse() -> String:
	var root := Env.storage_root()
	if not DirAccess.dir_exists_absolute(root):
		DirAccess.make_dir_recursive_absolute(root)
	var start_dir := root if DirAccess.dir_exists_absolute(root) else Env.project_root()
	_busy = true
	var picked := str(await prompts().open_file_filters(DIALOG_TITLE, start_dir, filters()))
	_busy = false
	if picked.is_empty():
		return ""
	var result := relative_to_root(root, picked)
	if not bool(result["ok"]):
		TryllLog.warning(outside_root_message(root))
		return ""
	_busy = true
	var value := await offer_default_path(str(result["relative"]))
	_busy = false
	_store(value)
	return value


## The translation guard: [param relative] unchanged, or its default path when it sits in
## [code]loc/<lang>/[/code] and the user chose to link the default file. Awaitable.
func offer_default_path(relative: String) -> String:
	var found := localized_folder_language(relative)
	if found.is_empty():
		return relative
	var use_default := bool(await prompts().confirm(GUARD_TITLE,
			guard_message(relative, str(found["language"]), str(found["default_path"])), GUARD_OK, GUARD_CANCEL))
	return str(found["default_path"]) if use_default else relative


func _store(value: String) -> void:
	_edit.text = value
	if value != read_text():
		write_value(value)


func _on_text_submitted(text: String) -> void:
	if not _busy:
		commit_typed(text)


func _on_focus_exited() -> void:
	if _updating or _busy:
		return
	if normalize_typed(_edit.text) != read_text():
		commit_typed(_edit.text)


func _on_browse_pressed() -> void:
	if not _busy:
		browse()


## Test view: [code]{text, invalid, pinned_language, browse_enabled, browse_tooltip, filters}[/code].
func debug_snapshot() -> Dictionary:
	var pinned := localized_folder_language(read_text())
	return {
		"text": _edit.text,
		"invalid": is_invalid(),
		"pinned_language": str(pinned.get("language", "")) if _underline.visible else "",
		"browse_enabled": not _browse.disabled,
		"browse_tooltip": _browse.tooltip_text,
		"filters": filters(),
	}
