# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The agents the Agent Log knows about: labels, creation summary, diagnostics and destruction (spec 06 1.4).
##
## A port of Unity [code]AgentDescriptorRegistry[/code]. Descriptors come from three places: agent snapshots of a
## client ([method upsert_from_snapshot], with [code]from_attach[/code] when capture attaches to live agents),
## the observed CreateAgent / DestroyAgent traffic ([method upsert_from_observation]), and live label hints
## ([method apply_live_snapshots], the window's per-frame poll; in Godot also the game's [code]tryll:agents[/code]
## message). A CreateAgent request is observed before its agent id is known, so it waits in a pending table keyed by
## [code](epoch, request_id)[/code] under the label [code]"Pending agent (req N)"[/code] until the reply arrives.
## [br][br]
## [method all] keeps registry (insertion) order, which the export uses; the agent list sorts ids with
## [method ids_sorted].

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")


## One agent of the Agent Log (Unity [code]AgentDescriptor[/code]).
class Descriptor:
	extends RefCounted
	## Server agent id (0 while a CreateAgent is pending).
	var agent_id: int = 0
	## Display label: the live display name, else [code]"Agent <id>"[/code], or the pending label.
	var label: String = ""
	## Default model name of the created graph, when the CreateAgent request named one.
	var creation_summary: String = ""
	## True when the agent was created with per-turn diagnostics.
	var diagnostics_available: bool = false
	## True when the agent existed before capture began without diagnostics (agent list mark [code]*[/code]).
	var created_before_diagnostics_capture: bool = false
	## True once a DestroyAgent request or reply was seen (or its game stopped).
	var destroyed: bool = false
	## Unix time (seconds) the agent was first seen.
	var first_seen_unix: float = 0.0
	## Unix time (seconds) the agent was destroyed; 0 while it is alive (the C# null).
	var destroyed_unix: float = 0.0

	## The fields as a Dictionary (snake_case keys), for debugging and tests.
	func to_dictionary() -> Dictionary:
		return {
			"agent_id": agent_id,
			"label": label,
			"creation_summary": creation_summary,
			"diagnostics_available": diagnostics_available,
			"created_before_diagnostics_capture": created_before_diagnostics_capture,
			"destroyed": destroyed,
			"first_seen_unix": first_seen_unix,
			"destroyed_unix": destroyed_unix,
		}


var _agents: Dictionary = {}  # agent_id -> Descriptor, registry order
var _pending: Dictionary = {}  # "epoch:request_id" -> Descriptor


## The descriptor of [param agent_id], or null.
func try_get(agent_id: int) -> Descriptor:
	return _agents.get(agent_id)


## True when [param agent_id] has a descriptor.
func has_agent(agent_id: int) -> bool:
	return _agents.has(agent_id)


## Every descriptor in registry order.
func all() -> Array[Descriptor]:
	var result: Array[Descriptor] = []
	for descriptor: Descriptor in _agents.values():
		result.append(descriptor)
	return result


## Every agent id, ascending (the agent list order).
func ids_sorted() -> Array[int]:
	var ids: Array[int] = []
	for id: int in _agents.keys():
		ids.append(id)
	ids.sort()
	return ids


## Number of registered agents (pending creates not included).
func size() -> int:
	return _agents.size()


## Number of CreateAgent requests still waiting for their reply.
func pending_count() -> int:
	return _pending.size()


## True when any agent existed before capture began (the banner about agents marked [code]*[/code]).
func any_created_before_capture() -> bool:
	for descriptor: Descriptor in _agents.values():
		if descriptor.created_before_diagnostics_capture:
			return true
	return false


## Forgets every agent and pending create.
func clear() -> void:
	_agents.clear()
	_pending.clear()


## Adds or updates an agent from a client snapshot [code]{agent_id, label_hint, created_with_diagnostics,
## created_before_diagnostics_capture}[/code]. [param from_attach] is true for the snapshot taken when capture
## attaches: an agent created without diagnostics is then marked as created before capture.
func upsert_from_snapshot(snapshot: Dictionary, from_attach: bool) -> void:
	var agent_id := int(snapshot.get("agent_id", 0))
	if agent_id == 0:
		return
	var descriptor: Descriptor = _agents.get(agent_id)
	if descriptor == null:
		descriptor = _new_descriptor(agent_id, _now())
	var hint := str(snapshot.get("label_hint", ""))
	if not hint.is_empty():
		descriptor.label = hint
	elif descriptor.label.is_empty() or is_pending_label(descriptor.label):
		descriptor.label = default_label(agent_id)
	var with_diagnostics := bool(snapshot.get("created_with_diagnostics", false))
	descriptor.diagnostics_available = with_diagnostics
	if from_attach and not with_diagnostics:
		descriptor.created_before_diagnostics_capture = true
	elif bool(snapshot.get("created_before_diagnostics_capture", false)):
		descriptor.created_before_diagnostics_capture = true
	_agents[agent_id] = descriptor


## Updates the registry from one journaled envelope: CreateAgent requests and replies, DestroyAgent requests
## and replies. Other envelopes are ignored.
func upsert_from_observation(env: Dictionary) -> void:
	if env.is_empty():
		return
	var create := Util.body(&"CreateAgentRequest")
	var destroy := Util.body(&"DestroyAgentRequest")
	var agent_id := int(env.get("agent_id", 0))
	if Util.is_request(env, create):
		_upsert_pending_create(env)
		return
	if Util.is_request(env, destroy):
		if agent_id != 0:
			mark_destroyed(agent_id)
		return
	if Util.is_reply_to(env, create, true):
		_upsert_from_create_ok(env)
		return
	if Util.is_reply_to(env, create, false):
		_pending.erase(_pending_key(env))
		return
	if (Util.is_reply_to(env, destroy, true) or Util.is_reply_to(env, destroy, false)) and agent_id != 0:
		mark_destroyed(agent_id)


## Sets the label of [param agent_id] to [param label_hint] (creates the descriptor when missing). An empty hint
## or id 0 does nothing.
func apply_label_hint(agent_id: int, label_hint: String) -> void:
	if agent_id == 0 or label_hint.is_empty():
		return
	var descriptor: Descriptor = _agents.get(agent_id)
	if descriptor == null:
		descriptor = _new_descriptor(agent_id, _now())
	descriptor.label = label_hint
	_agents[agent_id] = descriptor


## Replaces a leftover [code]"Pending agent (req N)"[/code] label of [param agent_id] with [code]"Agent <id>"[/code].
func promote_pending_label(agent_id: int) -> void:
	if agent_id == 0:
		return
	var descriptor: Descriptor = _agents.get(agent_id)
	if descriptor == null or not is_pending_label(descriptor.label):
		return
	descriptor.label = default_label(agent_id)


## Marks [param agent_id] destroyed (keeps the first destruction time; creates an [code]"Agent <id>"[/code]
## descriptor when unknown).
func mark_destroyed(agent_id: int) -> void:
	var descriptor: Descriptor = _agents.get(agent_id)
	if descriptor == null:
		descriptor = _new_descriptor(agent_id, _now())
		descriptor.label = default_label(agent_id)
	descriptor.destroyed = true
	if descriptor.destroyed_unix <= 0.0:
		descriptor.destroyed_unix = _now()
	_agents[agent_id] = descriptor


## The window's live-label poll over agent snapshots (Unity [code]RefreshLiveAgentLabels[/code]): a non-empty
## [code]label_hint[/code] that differs from the stored label (or names an unknown agent) is applied; otherwise a
## pending label is promoted. Returns true when a label was applied.
func apply_live_snapshots(snapshots: Array) -> bool:
	var changed := false
	for item: Variant in snapshots:
		if not (item is Dictionary):
			continue
		var snapshot: Dictionary = item
		var agent_id := int(snapshot.get("agent_id", 0))
		var hint := str(snapshot.get("label_hint", ""))
		if not hint.is_empty():
			var descriptor: Descriptor = _agents.get(agent_id)
			if descriptor == null or descriptor.label != hint:
				apply_label_hint(agent_id, hint)
				changed = true
		else:
			promote_pending_label(agent_id)
	return changed


## True for a label that still waits for its CreateAgent reply.
static func is_pending_label(label: String) -> bool:
	return label.begins_with(Util.PENDING_LABEL_PREFIX)


## The default label of an agent: [code]"Agent <id>"[/code].
static func default_label(agent_id: int) -> String:
	return "Agent %d" % agent_id


func _upsert_pending_create(env: Dictionary) -> void:
	var key := _pending_key(env)
	var agent_id := int(env.get("agent_id", 0))
	var descriptor: Descriptor = _pending.get(key)
	if descriptor == null:
		descriptor = _new_descriptor(agent_id, _seen_time(env))
	if agent_id != 0:
		descriptor.agent_id = agent_id
	descriptor.diagnostics_available = bool(env.get("enable_diagnostics", false))
	var model := str(env.get("graph_default_model_name", ""))
	if not model.is_empty():
		descriptor.creation_summary = model
	if descriptor.label.is_empty():
		descriptor.label = default_label(agent_id) if agent_id != 0 \
			else "%s%d)" % [Util.PENDING_LABEL_PREFIX, int(env.get("request_id", 0))]
	_pending[key] = descriptor


func _upsert_from_create_ok(env: Dictionary) -> void:
	var agent_id := int(env.get("agent_id", 0))
	if agent_id == 0:
		return
	var key := _pending_key(env)
	var descriptor: Descriptor = _pending.get(key)
	if descriptor != null:
		_pending.erase(key)
	else:
		descriptor = _agents.get(agent_id)
		if descriptor == null:
			descriptor = _new_descriptor(agent_id, _seen_time(env))
	descriptor.agent_id = agent_id
	# CreateAgent is observed with agent id 0, so the pending label is "Pending agent (req N)".
	# Always promote it to a real label on success.
	if descriptor.label.is_empty() or is_pending_label(descriptor.label):
		descriptor.label = default_label(agent_id)
	_agents[agent_id] = descriptor


static func _new_descriptor(agent_id: int, first_seen: float) -> Descriptor:
	var descriptor := Descriptor.new()
	descriptor.agent_id = agent_id
	descriptor.first_seen_unix = first_seen
	return descriptor


static func _pending_key(env: Dictionary) -> String:
	return "%d:%d" % [int(env.get("connection_epoch", 0)), int(env.get("request_id", 0))]


static func _seen_time(env: Dictionary) -> float:
	var wall := float(env.get("wall_time_unix", 0.0))
	return wall if wall > 0.0 else _now()


static func _now() -> float:
	return Time.get_unix_time_from_system()
