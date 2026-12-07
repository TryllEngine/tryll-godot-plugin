# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Per-user-per-project Agent Log settings: retention limits and window layout (spec 06 1.8).
##
## A port of Unity [code]AgentLogConfig[/code] with the same key names. The values live in the editor's project
## metadata, section [code]tryll_agent_log[/code], through [code]editor/core/tryll_editor_prefs.gd[/code] (master
## design 7.2, which replaces the [code]tryll_agent_log.cfg[/code] file of the spec). No legacy migration.
## [br][br]
## Storage is a duck-typed backend: any object (or script with static methods) that has
## [code]project(feature, key, default)[/code] and [code]set_project(feature, key, value)[/code]. Without one,
## [method reload] and [method save] use the prefs helper when it exists, else a process-wide in-memory table
## (unit tests). Pane widths are written only when they are at least the pane minimum of
## [code]tryll/schema/editor_ui.json[/code], and are clamped to it on read.

## Feature name passed to the prefs helper (project metadata section [code]tryll_agent_log[/code]).
const FEATURE := "AgentLog"
## The editor prefs helper, used as the default backend when it exists.
const PREFS_PATH := "res://addons/tryll/editor/core/tryll_editor_prefs.gd"

## Key: completed turns kept per agent.
const KEY_MAX_COMPLETED_TURNS_PER_AGENT := "MaxCompletedTurnsPerAgent"
## Key: agent-scoped observations kept per agent.
const KEY_MAX_OBSERVATIONS_PER_AGENT := "MaxObservationsPerAgent"
## Key: raw-session observations kept.
const KEY_MAX_RAW_SESSION_OBSERVATIONS := "MaxRawSessionObservations"
## Key: agent list width.
const KEY_AGENT_LIST_WIDTH := "AgentListWidth"
## Key: inspector width.
const KEY_INSPECTOR_WIDTH := "InspectorWidth"
## Key: inspector pane shown.
const KEY_INSPECTOR_EXPANDED := "InspectorExpanded"
## Key: Stream | Coalesce toggle.
const KEY_COALESCE_ANSWER_TEXT := "CoalesceAnswerText"
## Key: Expand | Collapse Completed toggle.
const KEY_COLLAPSE_COMPLETED_TURNS := "CollapseCompletedTurns"
## Every key, in Unity's order.
const KEYS: PackedStringArray = [
	KEY_MAX_COMPLETED_TURNS_PER_AGENT, KEY_MAX_OBSERVATIONS_PER_AGENT, KEY_MAX_RAW_SESSION_OBSERVATIONS,
	KEY_AGENT_LIST_WIDTH, KEY_INSPECTOR_WIDTH, KEY_INSPECTOR_EXPANDED, KEY_COALESCE_ANSWER_TEXT,
	KEY_COLLAPSE_COMPLETED_TURNS,
]

## Default of [member max_completed_turns_per_agent].
const DEFAULT_MAX_COMPLETED_TURNS_PER_AGENT := 200
## Default of [member max_observations_per_agent].
const DEFAULT_MAX_OBSERVATIONS_PER_AGENT := 4000
## Default of [member max_raw_session_observations].
const DEFAULT_MAX_RAW_SESSION_OBSERVATIONS := 4000
## Default of [member agent_list_width].
const DEFAULT_AGENT_LIST_WIDTH := 180.0
## Default of [member inspector_width].
const DEFAULT_INSPECTOR_WIDTH := 320.0
## Smallest agent list width that is saved ([code]editor_ui.json[/code] [code]geometry.agent_list_min_width[/code]).
const AGENT_LIST_MIN_WIDTH := 160.0
## Smallest inspector width that is saved ([code]editor_ui.json[/code] [code]geometry.inspector_min_width[/code]).
const INSPECTOR_MIN_WIDTH := 260.0

## Completed turns kept per agent before the oldest is evicted.
var max_completed_turns_per_agent: int = DEFAULT_MAX_COMPLETED_TURNS_PER_AGENT
## Agent-scoped observations kept per agent before its oldest completed turn is evicted.
var max_observations_per_agent: int = DEFAULT_MAX_OBSERVATIONS_PER_AGENT
## Raw-session observations kept before the oldest is evicted.
var max_raw_session_observations: int = DEFAULT_MAX_RAW_SESSION_OBSERVATIONS
## Width of the agent list pane, in unscaled pixels.
var agent_list_width: float = DEFAULT_AGENT_LIST_WIDTH
## Width of the inspector pane, in unscaled pixels.
var inspector_width: float = DEFAULT_INSPECTOR_WIDTH
## True when the inspector pane is shown.
var inspector_expanded: bool = false
## Merge consecutive AnswerText observations of one turn into one row.
var coalesce_answer_text: bool = true
## Collapse completed turns the user has not expanded by hand.
var collapse_completed_turns: bool = true

## Reads every value from [param backend] (see the class description; null = default backend). A missing or
## wrongly typed value keeps its default.
func reload(backend: Object = null) -> void:
	var store := _backend(backend)
	max_completed_turns_per_agent = _read_int(store, KEY_MAX_COMPLETED_TURNS_PER_AGENT, DEFAULT_MAX_COMPLETED_TURNS_PER_AGENT)
	max_observations_per_agent = _read_int(store, KEY_MAX_OBSERVATIONS_PER_AGENT, DEFAULT_MAX_OBSERVATIONS_PER_AGENT)
	max_raw_session_observations = _read_int(store, KEY_MAX_RAW_SESSION_OBSERVATIONS, DEFAULT_MAX_RAW_SESSION_OBSERVATIONS)
	agent_list_width = maxf(AGENT_LIST_MIN_WIDTH, _read_float(store, KEY_AGENT_LIST_WIDTH, DEFAULT_AGENT_LIST_WIDTH))
	inspector_width = maxf(INSPECTOR_MIN_WIDTH, _read_float(store, KEY_INSPECTOR_WIDTH, DEFAULT_INSPECTOR_WIDTH))
	inspector_expanded = _read_bool(store, KEY_INSPECTOR_EXPANDED, false)
	coalesce_answer_text = _read_bool(store, KEY_COALESCE_ANSWER_TEXT, true)
	collapse_completed_turns = _read_bool(store, KEY_COLLAPSE_COMPLETED_TURNS, true)


## Writes every value to [param backend] (null = default backend). A width below its pane minimum (a
## collapsed or dragged-too-small pane) is not written, so the last good width stays saved.
func save(backend: Object = null) -> void:
	var store := _backend(backend)
	_write(store, KEY_MAX_COMPLETED_TURNS_PER_AGENT, max_completed_turns_per_agent)
	_write(store, KEY_MAX_OBSERVATIONS_PER_AGENT, max_observations_per_agent)
	_write(store, KEY_MAX_RAW_SESSION_OBSERVATIONS, max_raw_session_observations)
	if agent_list_width >= AGENT_LIST_MIN_WIDTH:
		_write(store, KEY_AGENT_LIST_WIDTH, agent_list_width)
	if inspector_width >= INSPECTOR_MIN_WIDTH:
		_write(store, KEY_INSPECTOR_WIDTH, inspector_width)
	_write(store, KEY_INSPECTOR_EXPANDED, inspector_expanded)
	_write(store, KEY_COALESCE_ANSWER_TEXT, coalesce_answer_text)
	_write(store, KEY_COLLAPSE_COMPLETED_TURNS, collapse_completed_turns)


## Every value as a Dictionary keyed by the Unity key names.
func to_dictionary() -> Dictionary:
	return {
		KEY_MAX_COMPLETED_TURNS_PER_AGENT: max_completed_turns_per_agent,
		KEY_MAX_OBSERVATIONS_PER_AGENT: max_observations_per_agent,
		KEY_MAX_RAW_SESSION_OBSERVATIONS: max_raw_session_observations,
		KEY_AGENT_LIST_WIDTH: agent_list_width,
		KEY_INSPECTOR_WIDTH: inspector_width,
		KEY_INSPECTOR_EXPANDED: inspector_expanded,
		KEY_COALESCE_ANSWER_TEXT: coalesce_answer_text,
		KEY_COLLAPSE_COMPLETED_TURNS: collapse_completed_turns,
	}


## Clears the in-memory table used when neither a backend nor the prefs helper is available (tests).
static func debug_reset_memory_for_tests() -> void:
	MemoryBackend.table.clear()


## The in-memory fallback backend (process-wide table).
class MemoryBackend:
	extends RefCounted

	## Process-wide values: key -> value.
	static var table: Dictionary = {}

	## The stored value of [param key], or [param default_value].
	func project(_feature: String, key: String, default_value: Variant = null) -> Variant:
		return table.get(key, default_value)

	## Stores [param value] under [param key].
	func set_project(_feature: String, key: String, value: Variant) -> void:
		table[key] = value


static func _backend(backend: Object) -> Object:
	if backend != null:
		return backend
	if ResourceLoader.exists(PREFS_PATH):
		var prefs := load(PREFS_PATH)
		if prefs != null:
			return prefs
	return MemoryBackend.new()


static func _read(store: Object, key: String, default_value: Variant) -> Variant:
	return store.call(&"project", FEATURE, key, default_value)


static func _read_int(store: Object, key: String, default_value: int) -> int:
	var value: Variant = _read(store, key, default_value)
	if value is int or value is float:
		return int(value)
	return default_value


static func _read_float(store: Object, key: String, default_value: float) -> float:
	var value: Variant = _read(store, key, default_value)
	if value is int or value is float:
		return float(value)
	return default_value


static func _read_bool(store: Object, key: String, default_value: bool) -> bool:
	var value: Variant = _read(store, key, default_value)
	if value is bool:
		return value
	if value is int:
		return value != 0
	return default_value


static func _write(store: Object, key: String, value: Variant) -> void:
	store.call(&"set_project", FEATURE, key, value)
