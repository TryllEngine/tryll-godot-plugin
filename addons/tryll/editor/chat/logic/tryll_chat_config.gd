# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Saved settings of the Tryll Chat dock (spec 05 sections 0.2 and 1.4, master design 7.8).
##
## A port of Unity [code]TryllChatConfig[/code] and the window's [code]LoadChatConfig[/code] / [code]SaveChatConfig[/code]
## rules. The values are per user and per project: editor project metadata, section [code]tryll_chat[/code], through
## [code]editor/core/tryll_editor_prefs.gd[/code] (feature [code]Chat[/code]). Unity's keys keep their names
## ([code]EnableVoice[/code], [code]VoiceSource[/code], [code]SttModelName[/code], [code]VoiceMode[/code],
## [code]InspectorWidth[/code], [code]InspectorVisible[/code], [code]MicDeviceName[/code]); the Godot-only keys are
## [code]voice_scene[/code] / [code]voice_component_path[/code] (the Voice Component slot: the scene file of the
## voice node and its NodePath relative to that scene's root, design 7.8) and [code]agent_scene[/code] /
## [code]agent_path[/code] (the agent picker, spec 05 1.6), stored as text.
## [br][br]
## Rules:
## [br]- The config "exists" when [code]EnableVoice[/code] or [code]VoiceSource[/code] was saved. When it does not,
## [method reload_for_chat] forces source Off, no STT model and push-to-talk (every other value keeps its default).
## [br]- [code]VoiceSource[/code] is the int 0 (Off), 1 (Chat) or 2 (Actor component) with no remapping: a saved 2
## loads as 2; an unknown value loads as 0.
## [br]- A config saved without [code]VoiceSource[/code] gets its source from [code]EnableVoice[/code] and whether a
## voice component was saved, and is saved again at once.
## [br]- [method save] writes every key; [code]EnableVoice[/code] is derived from the source. The inspector width is
## written only when it is at least the pane minimum, and is clamped to it on load.
## [br][br]
## Storage is a duck-typed backend: any object (or script with static methods) that has
## [code]project(feature, key, default)[/code] and [code]set_project(feature, key, value)[/code]. Null means the prefs
## helper when it exists, else a process-wide in-memory table.

const VoiceState := preload("res://addons/tryll/editor/chat/logic/tryll_chat_voice_state.gd")

## Feature name passed to the prefs helper (project metadata section [code]tryll_chat[/code]).
const FEATURE := "Chat"
## The editor prefs helper, used as the default backend when it exists.
const PREFS_PATH := "res://addons/tryll/editor/core/tryll_editor_prefs.gd"

## Key: voice on (any source but Off); kept for the "exists" and legacy rules.
const KEY_ENABLE_VOICE := "EnableVoice"
## Key: voice source int 0..2.
const KEY_VOICE_SOURCE := "VoiceSource"
## Key: STT model of the Chat source.
const KEY_STT_MODEL_NAME := "SttModelName"
## Key: voice mode int (0 push-to-talk, 1 hands-free).
const KEY_VOICE_MODE := "VoiceMode"
## Key: Turn Inspector pane width.
const KEY_INSPECTOR_WIDTH := "InspectorWidth"
## Key: Turn Inspector pane shown.
const KEY_INSPECTOR_VISIBLE := "InspectorVisible"
## Key: mic device name ("" = system default).
const KEY_MIC_DEVICE_NAME := "MicDeviceName"
## Key: the Voice Component slot (NodePath text relative to the edited scene root; "" = filled from the agent).
const KEY_VOICE_COMPONENT_PATH := "voice_component_path"
## Key: the scene file of the Voice Component node (the scene [constant KEY_VOICE_COMPONENT_PATH] is relative to).
const KEY_VOICE_SCENE := "voice_scene"
## Key: the scene file of the picked agent node.
const KEY_AGENT_SCENE := "agent_scene"
## Key: the picked agent node (NodePath text relative to that scene's root).
const KEY_AGENT_PATH := "agent_path"
## Every key, Unity's first.
const KEYS: PackedStringArray = [
	KEY_ENABLE_VOICE, KEY_VOICE_SOURCE, KEY_STT_MODEL_NAME, KEY_VOICE_MODE, KEY_INSPECTOR_WIDTH,
	KEY_INSPECTOR_VISIBLE, KEY_MIC_DEVICE_NAME, KEY_VOICE_COMPONENT_PATH, KEY_VOICE_SCENE, KEY_AGENT_SCENE,
	KEY_AGENT_PATH,
]

## Default of [member inspector_width] ([code]editor_ui.json[/code] [code]geometry.inspector_default_width[/code]).
const DEFAULT_INSPECTOR_WIDTH := 400.0
## Smallest inspector width that is saved ([code]editor_ui.json[/code] [code]geometry.inspector_min_width[/code]).
const INSPECTOR_MIN_WIDTH := 260.0

## True when any voice source is chosen (derived from [member voice_source] on save).
var enable_voice: bool = false
## Voice source: 0 Off, 1 Chat, 2 Actor component.
var voice_source: int = VoiceState.SOURCE_OFF
## False when the loaded config had no [code]VoiceSource[/code] key (a config saved before the selector).
var has_voice_source: bool = false
## STT model of the Chat source.
var stt_model_name: String = ""
## Voice mode: 0 push-to-talk, 1 hands-free.
var voice_mode: int = VoiceState.MODE_PUSH_TO_TALK
## Turn Inspector pane width, in unscaled pixels.
var inspector_width: float = DEFAULT_INSPECTOR_WIDTH
## True when the Turn Inspector pane is shown.
var inspector_visible: bool = true
## Mic device name; "" is the system default.
var mic_device_name: String = ""
## The Voice Component slot as NodePath text relative to [member voice_scene]'s root; "" fills it from the agent.
var voice_component_path: String = ""
## Scene file of the Voice Component node ([code]res://...tscn[/code]); "" when none. The saved path only resolves
## in this scene.
var voice_scene: String = ""
## Scene file of the picked agent node ([code]res://...tscn[/code]); "" when none.
var agent_scene: String = ""
## Picked agent node as NodePath text relative to [member agent_scene]'s root; "" when none.
var agent_path: String = ""


## True when the Chat config was saved before: [code]EnableVoice[/code] or [code]VoiceSource[/code] exists.
static func exists(backend: Object = null) -> bool:
	var store := _backend(backend)
	return _has(store, KEY_ENABLE_VOICE) or _has(store, KEY_VOICE_SOURCE)


## Reads every saved value as stored (Unity [code]TryllChatConfig.Load[/code]) into this object: the source is
## clamped to 0..2, missing or wrongly typed values keep their defaults, [member has_voice_source] tells whether
## the source was saved. [param backend]: see the class description (null = default backend).
func reload_saved(backend: Object = null) -> void:
	var store := _backend(backend)
	enable_voice = _read_bool(store, KEY_ENABLE_VOICE, false)
	has_voice_source = _has(store, KEY_VOICE_SOURCE)
	voice_source = VoiceState.clamp_source(_read_int(store, KEY_VOICE_SOURCE, VoiceState.SOURCE_OFF))
	stt_model_name = _read_text(store, KEY_STT_MODEL_NAME)
	voice_mode = VoiceState.clamp_mode(_read_int(store, KEY_VOICE_MODE, VoiceState.MODE_PUSH_TO_TALK))
	inspector_width = maxf(INSPECTOR_MIN_WIDTH, _read_float(store, KEY_INSPECTOR_WIDTH, DEFAULT_INSPECTOR_WIDTH))
	inspector_visible = _read_bool(store, KEY_INSPECTOR_VISIBLE, true)
	mic_device_name = _read_text(store, KEY_MIC_DEVICE_NAME)
	voice_component_path = _read_text(store, KEY_VOICE_COMPONENT_PATH)
	voice_scene = _read_text(store, KEY_VOICE_SCENE)
	agent_scene = _read_text(store, KEY_AGENT_SCENE)
	agent_path = _read_text(store, KEY_AGENT_PATH)


## Loads the config Chat starts with into this object (Unity [code]LoadChatConfig[/code]). No saved config: every
## value at its default, so source Off, no STT model and push-to-talk (the agent picker and Voice Component keys,
## scenes included, are still read). A config without [code]VoiceSource[/code]: the source comes from
## [code]VoiceState.from_legacy[/code] ([code]EnableVoice[/code], a saved voice component) and the config is saved
## again at once. Otherwise the saved values, a saved 2 staying 2. Returns true when the config existed.
func reload_for_chat(backend: Object = null) -> bool:
	var store := _backend(backend)
	if not exists(store):
		_reset()
		agent_scene = _read_text(store, KEY_AGENT_SCENE)
		agent_path = _read_text(store, KEY_AGENT_PATH)
		voice_component_path = _read_text(store, KEY_VOICE_COMPONENT_PATH)
		voice_scene = _read_text(store, KEY_VOICE_SCENE)
		return false
	reload_saved(store)
	if not has_voice_source:
		voice_source = VoiceState.from_legacy(enable_voice, not voice_component_path.is_empty())
		save(store)
	return true


## Writes every value to [param backend] (null = default backend), as Unity's [code]SaveChatConfig[/code]:
## [code]EnableVoice[/code] = the source is not Off, [code]VoiceSource[/code] always written. An inspector width below
## the pane minimum (a collapsed pane) is not written, so the last good width stays saved.
func save(backend: Object = null) -> void:
	var store := _backend(backend)
	voice_source = VoiceState.clamp_source(voice_source)
	enable_voice = VoiceState.is_voice_enabled(voice_source)
	has_voice_source = true
	_write(store, KEY_ENABLE_VOICE, enable_voice)
	_write(store, KEY_VOICE_SOURCE, voice_source)
	_write(store, KEY_STT_MODEL_NAME, stt_model_name)
	_write(store, KEY_VOICE_MODE, VoiceState.clamp_mode(voice_mode))
	if inspector_width >= INSPECTOR_MIN_WIDTH:
		_write(store, KEY_INSPECTOR_WIDTH, inspector_width)
	_write(store, KEY_INSPECTOR_VISIBLE, inspector_visible)
	_write(store, KEY_MIC_DEVICE_NAME, mic_device_name)
	_write(store, KEY_VOICE_COMPONENT_PATH, voice_component_path)
	_write(store, KEY_VOICE_SCENE, voice_scene)
	_write(store, KEY_AGENT_SCENE, agent_scene)
	_write(store, KEY_AGENT_PATH, agent_path)


## [member voice_component_path] as a NodePath (empty when unset).
func voice_component_node_path() -> NodePath:
	return NodePath(voice_component_path)


## [member agent_path] as a NodePath (empty when unset).
func agent_node_path() -> NodePath:
	return NodePath(agent_path)


## Every value as a Dictionary keyed by the stored key names (plus [code]has_voice_source[/code]).
func to_dictionary() -> Dictionary:
	return {
		KEY_ENABLE_VOICE: enable_voice,
		KEY_VOICE_SOURCE: voice_source,
		KEY_STT_MODEL_NAME: stt_model_name,
		KEY_VOICE_MODE: voice_mode,
		KEY_INSPECTOR_WIDTH: inspector_width,
		KEY_INSPECTOR_VISIBLE: inspector_visible,
		KEY_MIC_DEVICE_NAME: mic_device_name,
		KEY_VOICE_COMPONENT_PATH: voice_component_path,
		KEY_VOICE_SCENE: voice_scene,
		KEY_AGENT_SCENE: agent_scene,
		KEY_AGENT_PATH: agent_path,
		"has_voice_source": has_voice_source,
	}


func _reset() -> void:
	enable_voice = false
	voice_source = VoiceState.SOURCE_OFF
	has_voice_source = false
	stt_model_name = ""
	voice_mode = VoiceState.MODE_PUSH_TO_TALK
	inspector_width = DEFAULT_INSPECTOR_WIDTH
	inspector_visible = true
	mic_device_name = ""
	voice_component_path = ""
	voice_scene = ""
	agent_scene = ""
	agent_path = ""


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


static func _has(store: Object, key: String) -> bool:
	var marker := RefCounted.new()
	return not is_same(store.call(&"project", FEATURE, key, marker), marker)


static func _read(store: Object, key: String, default_value: Variant) -> Variant:
	return store.call(&"project", FEATURE, key, default_value)


static func _read_int(store: Object, key: String, default_value: int) -> int:
	var value: Variant = _read(store, key, default_value)
	if value is int:
		return value
	if value is float and not is_nan(value) and not is_inf(value):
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


static func _read_text(store: Object, key: String) -> String:
	var value: Variant = _read(store, key, "")
	if value is String or value is StringName or value is NodePath:
		return str(value)
	return ""


static func _write(store: Object, key: String, value: Variant) -> void:
	store.call(&"set_project", FEATURE, key, value)
