# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The one place Tryll editor features keep their preferences (spec 05 section 0.2, spec 04 section 9).
##
## Three scopes:
## [br]- [b]Per user and project[/b] ([method project] / [method set_project]): editor project metadata,
## section [code]tryll_<feature>[/code] ([code]EditorSettings.set_project_metadata[/code]; stored in the project's
## [code].godot/editor/[/code], so no project hash is needed). Keys keep Unity's names ([code]InspectorWidth[/code],
## [code]VoiceSource[/code], ...).
## [br]- [b]Per user, all projects[/b] ([method global] / [method set_global]): [code]TryllUserStore[/code]
## (honours [code]TRYLL_GODOT_USER_DIR[/code]).
## [br]- [b]Editor session[/b] ([method session_get] / [method session_set]): the dictionary behind the editor
## context's [code]session[/code]; survives script reloads, lost when the editor restarts.
## [br][br]
## Width keys go through [method set_project_width], which refuses a collapsed or sub-minimum width, and
## [method project_width], which clamps on read. Outside the editor (unit tests, [code]--script[/code] runs)
## the project scope falls back to an in-memory table, so the rules stay testable headless.

const SplitMath := preload("res://addons/tryll/editor/core/tryll_inspector_split_math.gd")

## Engine meta of the editor-session dictionary (the same one the editor context exposes as [code]session[/code]).
const SESSION_META := &"tryll_editor_session"
## Prefix of the project-metadata section of a feature.
const SECTION_PREFIX := "tryll_"

## Project-scope values used when no editor is running: section -> {key: value}.
static var _memory_project: Dictionary = {}


## The per-user-per-project value [param key] of [param feature] ([code]"Chat"[/code], [code]"ModelManager"[/code], ...),
## or [param default_value] when it was never saved.
static func project(feature: String, key: String, default_value: Variant = null) -> Variant:
	var section := project_section(feature)
	var settings := _editor_settings()
	if settings != null:
		return settings.call(&"get_project_metadata", section, key, default_value)
	var table: Dictionary = _memory_project.get(section, {})
	return table.get(key, default_value)


## Saves the per-user-per-project [param value] of [param key] for [param feature].
static func set_project(feature: String, key: String, value: Variant) -> void:
	var section := project_section(feature)
	var settings := _editor_settings()
	if settings != null:
		settings.call(&"set_project_metadata", section, key, value)
		return
	if not _memory_project.has(section):
		_memory_project[section] = {}
	(_memory_project[section] as Dictionary)[key] = value


## True when [param key] of [param feature] was saved in the project scope.
static func has_project(feature: String, key: String) -> bool:
	var marker := RefCounted.new()
	return not is_same(project(feature, key, marker), marker)


## A stored pane width, never below [param min_width]; [param default_width] when none was saved or the
## stored value is not a number.
static func project_width(feature: String, key: String, default_width: float, min_width: float) -> float:
	var stored: Variant = project(feature, key, default_width)
	var width := default_width
	if stored is float or stored is int:
		width = float(stored)
	return maxf(min_width, width)


## Saves a pane width only when it is at least [param min_width] (a collapsed or dragged-too-small pane is
## never persisted). Returns true when it was written.
static func set_project_width(feature: String, key: String, width: float, min_width: float) -> bool:
	if not SplitMath.should_persist_width(width, min_width):
		return false
	set_project(feature, key, width)
	return true


## The user-global value [param key] of [param section] ([code]TryllUserStore[/code]), or [param default_value].
static func global(section: String, key: String, default_value: Variant = null) -> Variant:
	return TryllUserStore.get_value(section, key, default_value)


## Saves a user-global value; [code]null[/code] erases it. Returns the store's error code.
static func set_global(section: String, key: String, value: Variant) -> Error:
	return TryllUserStore.set_value(section, key, value)


## Erases a user-global value. Returns the store's error code.
static func erase_global(section: String, key: String) -> Error:
	return TryllUserStore.erase_value(section, key)


## The editor-session dictionary (shared with the editor context's [code]session[/code]).
static func session() -> Dictionary:
	if not Engine.has_meta(SESSION_META):
		Engine.set_meta(SESSION_META, {})
	return Engine.get_meta(SESSION_META)


## The editor-session value [param key], or [param default_value]. Keys are free-form; use the Unity
## names ([code]Tryll.Welcome.CheckedThisSession[/code], [code]Tryll.Help.LatestVersion[/code]).
static func session_get(key: String, default_value: Variant = null) -> Variant:
	return session().get(key, default_value)


## Sets an editor-session value; [code]null[/code] erases it.
static func session_set(key: String, value: Variant) -> void:
	if value == null:
		session().erase(key)
	else:
		session()[key] = value


## The project-metadata section of [param feature]: [code]tryll_<feature>[/code], lower-cased with
## [code]_[/code] between words ([code]ModelManager[/code] -> [code]tryll_model_manager[/code]).
static func project_section(feature: String) -> String:
	return SECTION_PREFIX + feature.to_snake_case()


## True when the project scope is backed by the editor's project metadata (false in unit tests).
static func is_editor_backed() -> bool:
	return _editor_settings() != null


## Clears the in-memory project scope used outside the editor (tests).
static func debug_reset_memory_for_tests() -> void:
	_memory_project.clear()


static func _editor_settings() -> Object:
	# EditorInterface exists only in the editor process (not in --script runs or games).
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	var editor_interface := Engine.get_singleton(&"EditorInterface")
	if editor_interface == null:
		return null
	return editor_interface.call(&"get_editor_settings")
