# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Agent Log journal: observations of every source, turn correlation, agents and retention (spec 06 1.3).
##
## A port of Unity [code]AgentLogStore[/code], extended to the two sources of master design 7.9: the editor
## client's hub ([constant SOURCE_EDITOR], in process, [method attach]) and running games
## ([code]game:<session>:<run>[/code], forwarded over the debugger, [method begin_source] / [method observe] /
## [method end_source]). Each source has its own correlator and its own epoch numbering; the store remaps every
## [code](source, source epoch)[/code] pair to a store epoch of its own ([code]store_epoch = next++[/code], source epoch
## 0 stays 0), so request ids and turns of two sources never meet. The "epoch changed -> gap marker + correlator
## reset" rule runs per source, never because two sources interleave. Event ids are renumbered to a store-wide
## increasing watermark when they repeat.
## [br][br]
## Journal entries are normalised envelope dictionaries ([code]observation_util.gd[/code]) plus [code]turn[/code]
## and [code]source[/code]. [method journal] returns them in append order; treat them as read-only.
## Retention runs after every append: per agent, the oldest completed turn is evicted while the agent has more
## completed turns or agent-scoped observations than the config allows; raw-session observations are evicted
## FIFO. [signal changed] is coalesced to one emission per frame.
## [br][br]
## The editor client is duck-typed (master design 6.4): [code]observation_hub[/code] (signal
## [code]observation(envelope)[/code], [code]acquire()[/code] / [code]release(token)[/code],
## [code]get_connection_epoch()[/code], [code]next_event_id()[/code]), [code]diagnostics_demand[/code]
## ([code]acquire()[/code] / [code]release(token)[/code]) and [code]snapshot_registered_agents()[/code].
## Pure logic: no editor classes, so it runs in unit tests.

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")
const Correlator := preload("res://addons/tryll/editor/agent_log/core/observation_correlator.gd")
const Registry := preload("res://addons/tryll/editor/agent_log/core/agent_descriptor_registry.gd")
const Config := preload("res://addons/tryll/editor/agent_log/core/agent_log_config.gd")

## Emitted (once per frame at most) after the journal, the agents or the capture state changed.
signal changed

## Capture state of the store.
enum CaptureState {
	NEVER_ATTACHED, ## Nothing captured since creation or Clear.
	CAPTURING, ## Subscribed and recording.
	PAUSED_UNSUBSCRIBED, ## Detached by Pause (or window close); data kept.
	HISTORY_DISCARDED_BY_RELOAD, ## The previous journal was lost to a plugin or script reload.
}

## Source id of the editor client's hub.
const SOURCE_EDITOR := Util.SOURCE_EDITOR
## Message of a capture-gap marker envelope.
const GAP_MESSAGE := "capture-gap"
## Engine meta set before a reload discards a journal (Unity session key
## [code]Tryll.AgentLog.HistoryDiscardedByReload[/code]); the next store consumes it.
const RELOAD_DISCARD_META := &"tryll_agent_log_history_discarded"
## Export names of [enum CaptureState] (spec 06 1.6), by value.
const CAPTURE_STATE_EXPORT_NAMES: PackedStringArray = ["idle", "capturing", "paused", "discarded"]


## Per-source correlation state.
class SourceState:
	extends RefCounted
	## Source id.
	var id: String = ""
	## The source's correlator (one per source; its state is per connection epoch).
	var correlator: Correlator = Correlator.new()
	## The source epoch the correlator currently follows (0 = none yet).
	var correlator_epoch: int = 0
	## Source epoch -> store epoch.
	var epoch_map: Dictionary = {}
	## Agent ids seen from this source (agent_id -> true).
	var agents: Dictionary = {}


## Current [enum CaptureState] (read-only).
var state: int = CaptureState.NEVER_ATTACHED
## Sticky banner flag: a reload discarded history; cleared only by [method clear] (read-only).
var history_was_discarded_by_reload: bool = false
## Completed turns evicted by retention since the last clear (read-only).
var evicted_turns: int = 0
## Observations evicted by retention since the last clear (read-only).
var evicted_observations: int = 0
## The agents of the journal.
var descriptors: Registry = Registry.new()
## Retention and layout settings (the window edits and saves it).
var config: Config = null

var _journal: Dictionary = {}  # event_id -> envelope, append order
var _agent_scoped_count: Dictionary = {}  # agent_id -> count
var _by_turn: Dictionary = {}  # turn id -> Array of event ids
var _completed_turns_by_agent: Dictionary = {}  # agent_id -> Array of turn ids (FIFO, unique)
var _raw_queue: Array[int] = []
var _raw_head: int = 0
var _sources: Dictionary = {}  # source id -> SourceState
var _next_store_epoch: int = 1
var _fallback_event_id: int = 1
var _last_journal_event_id: int = 0
var _changed_pending: bool = false
var _flush_queued: bool = false

var _client: Object = null
var _hub: Object = null
var _hub_lease: Variant = null
var _demand: Object = null
var _diagnostics_lease: Variant = null


## A new store. [param store_config] defaults to a config read from the editor prefs. A pending reload-discard
## flag ([constant RELOAD_DISCARD_META]) is consumed: the store then starts in
## [constant HISTORY_DISCARDED_BY_RELOAD] with a [code]reload_discard[/code] gap marker.
func _init(store_config: Config = null) -> void:
	config = store_config
	if config == null:
		config = Config.new()
		config.reload()
	if Engine.has_meta(RELOAD_DISCARD_META) and bool(Engine.get_meta(RELOAD_DISCARD_META)):
		Engine.remove_meta(RELOAD_DISCARD_META)
		state = CaptureState.HISTORY_DISCARDED_BY_RELOAD
		history_was_discarded_by_reload = true
		_append_gap_marker(0, TryllAgentLog.GAP_REASON_RELOAD_DISCARD, "")


# ---------------------------------------------------------------------------
# Capture lifecycle
# ---------------------------------------------------------------------------

## Starts (or resumes) capture on the editor client [param client] (Unity [code]Attach[/code]): a gap marker when
## resuming from pause or switching clients, subscription and hub lease, a diagnostics lease, a snapshot of the
## live agents, state Capturing. Returns false (and logs) when the client has no observation hub.
func attach(client: Object) -> bool:
	if client == null:
		push_error("[Tryll] Agent Log: attach() needs a client.")
		return false
	var hub: Object = client.get(&"observation_hub")
	if hub == null or not hub.has_signal(&"observation"):
		push_error("[Tryll] Agent Log: the client has no observation hub; nothing can be captured.")
		return false
	var hub_epoch := int(hub.call(&"get_connection_epoch")) if hub.has_method(&"get_connection_epoch") else 0
	var editor := _source(SOURCE_EDITOR)
	if state == CaptureState.PAUSED_UNSUBSCRIBED or (is_subscribed() and not is_subscribed_to(client)):
		_append_gap_marker(_store_epoch(editor, hub_epoch), TryllAgentLog.GAP_REASON_PAUSED, SOURCE_EDITOR)
	_detach_internal(true)
	_client = client
	_hub = hub
	editor.correlator.reset_for_epoch(hub_epoch)
	editor.correlator_epoch = hub_epoch
	hub.connect(&"observation", _on_editor_observation)
	if hub.has_method(&"acquire"):
		_hub_lease = hub.call(&"acquire")
	var demand: Object = client.get(&"diagnostics_demand")
	if demand != null and demand.has_method(&"acquire"):
		_demand = demand
		_diagnostics_lease = demand.call(&"acquire")
	if client.has_method(&"snapshot_registered_agents"):
		_snapshot_agents(editor, client.call(&"snapshot_registered_agents"))
	state = CaptureState.CAPTURING
	_notify_changed()
	return true


## Stops capture and keeps the data (Unity [code]Detach[/code]): unsubscribes, releases both leases, and moves
## Capturing to PausedUnsubscribed.
func detach() -> void:
	_detach_internal(true)
	if state == CaptureState.CAPTURING:
		state = CaptureState.PAUSED_UNSUBSCRIBED
	_notify_changed()


## Detaches and wipes everything: journal, indexes, agents, sources, counters and the sticky reload flag
## (state NeverAttached).
func clear() -> void:
	_detach_internal(false)
	state = CaptureState.NEVER_ATTACHED
	history_was_discarded_by_reload = false
	_notify_changed()


## Call before the plugin is disabled or its scripts reload (Unity [code]OnBeforeAssemblyReload[/code]): sets the
## reload-discard flag when there was history or capture, then drops everything and enters
## HistoryDiscardedByReload.
func discard_for_reload() -> void:
	if not _journal.is_empty() or state == CaptureState.CAPTURING or state == CaptureState.PAUSED_UNSUBSCRIBED:
		Engine.set_meta(RELOAD_DISCARD_META, true)
	_detach_internal(false)
	state = CaptureState.HISTORY_DISCARDED_BY_RELOAD
	history_was_discarded_by_reload = true
	_notify_changed()


## True while subscribed to an editor client's hub.
func is_subscribed() -> bool:
	return _hub != null


## True while subscribed to [param client]'s hub (detects a stale subscription after the client was replaced).
func is_subscribed_to(client: Object) -> bool:
	return is_subscribed() and client != null and is_same(_client, client)


# ---------------------------------------------------------------------------
# Sources
# ---------------------------------------------------------------------------

## Starts capture of another source (a running game; master design 7.9): a gap marker when resuming from pause,
## a fresh correlator on [param source_epoch], descriptors from [param agent_snapshots] (as an attach snapshot),
## state Capturing.
func begin_source(source_id: String, source_epoch: int = 0, agent_snapshots: Array = []) -> void:
	var src := _source(source_id)
	if state == CaptureState.PAUSED_UNSUBSCRIBED:
		_append_gap_marker(_store_epoch(src, source_epoch), TryllAgentLog.GAP_REASON_PAUSED, source_id)
	src.correlator.reset_for_epoch(source_epoch)
	src.correlator_epoch = source_epoch
	_snapshot_agents(src, agent_snapshots)
	state = CaptureState.CAPTURING
	_notify_changed()


## Ends a source (the game stopped): a [code]paused[/code] gap marker on the source's current epoch, and every agent
## seen from it is marked destroyed. The source's state is dropped. Does nothing for an unknown source or for
## the editor source (use [method detach]).
func end_source(source_id: String) -> void:
	if source_id == SOURCE_EDITOR or not _sources.has(source_id):
		return
	var src: SourceState = _sources[source_id]
	_append_gap_marker(_store_epoch(src, src.correlator_epoch), TryllAgentLog.GAP_REASON_PAUSED, source_id)
	for agent_id: int in src.agents.keys():
		var descriptor := descriptors.try_get(agent_id)
		if descriptor == null or not descriptor.destroyed:
			descriptors.mark_destroyed(agent_id)
	_sources.erase(source_id)
	_notify_changed()


## Journals one envelope of [param source_id] (Unity [code]OnObservation[/code]): epoch remap, per-source gap
## marker and correlator reset on an epoch change, correlation, append. [param env] itself is not changed.
func observe(env: Dictionary, source_id: String = SOURCE_EDITOR) -> void:
	if env.is_empty():
		return
	var copy := Util.normalize(env)
	var src := _source(source_id)
	var source_epoch := int(copy["connection_epoch"])
	if source_epoch != src.correlator_epoch:
		if src.correlator_epoch != 0 and not bool(copy["is_capture_gap"]):
			_append_gap_marker(_store_epoch(src, source_epoch), TryllAgentLog.GAP_REASON_EPOCH_CHANGE, source_id)
		src.correlator.reset_for_epoch(source_epoch)
		src.correlator_epoch = source_epoch
	copy["connection_epoch"] = _store_epoch(src, source_epoch)
	copy["source"] = source_id
	src.correlator.correlate(copy)
	if int(copy["agent_id"]) != 0:
		src.agents[int(copy["agent_id"])] = true
	_append_envelope(copy)


## Applies live agent label hints of [param source_id] (the window's per-frame poll, or a game's
## [code]tryll:agents[/code] message). Returns true when a label changed.
func apply_agent_snapshots(snapshots: Array, source_id: String = SOURCE_EDITOR) -> bool:
	var src := _source(source_id)
	for item: Variant in snapshots:
		if item is Dictionary and int((item as Dictionary).get("agent_id", 0)) != 0:
			src.agents[int((item as Dictionary)["agent_id"])] = true
	var label_changed := descriptors.apply_live_snapshots(snapshots)
	if label_changed:
		_notify_changed()
	return label_changed


## The store epoch of [param source_epoch] of [param source_id], or -1 when that pair was never seen.
func store_epoch_of(source_id: String, source_epoch: int) -> int:
	if source_epoch == 0:
		return 0
	var src: SourceState = _sources.get(source_id)
	if src == null:
		return -1
	return int(src.epoch_map.get(source_epoch, -1))


## The ids of the known sources, in first-seen order.
func source_ids() -> PackedStringArray:
	return PackedStringArray(_sources.keys())


## The source state of [param source_id] (for tests and diagnostics), or null.
func get_source_state(source_id: String) -> SourceState:
	return _sources.get(source_id)


# ---------------------------------------------------------------------------
# Queries
# ---------------------------------------------------------------------------

## The journal in append order (envelope dictionaries; do not change them).
func journal() -> Array:
	return _journal.values()


## Number of journaled envelopes.
func journal_size() -> int:
	return _journal.size()


## The envelope with [param event_id], or an empty Dictionary.
func try_get_by_event_id(event_id: int) -> Dictionary:
	return _journal.get(event_id, {})


## The retained envelopes of turn [param turn], in journal order.
func turn_envelopes(turn: String) -> Array:
	var result := []
	for event_id: int in _by_turn.get(turn, []):
		if _journal.has(event_id):
			result.append(_journal[event_id])
	return result


## Completed turns retained for [param agent_id].
func get_completed_turn_count(agent_id: int) -> int:
	return (_completed_turns_by_agent.get(agent_id, []) as Array).size()


## Completed turns retained over all agents (the All Agents status line).
func get_total_completed_turn_count() -> int:
	var total := 0
	for turns: Array in _completed_turns_by_agent.values():
		total += turns.size()
	return total


## Agent-scoped observations retained for [param agent_id].
func get_agent_observation_count(agent_id: int) -> int:
	return int(_agent_scoped_count.get(agent_id, 0))


## The export name of the capture state: [code]capturing[/code], [code]paused[/code], [code]discarded[/code] or
## [code]idle[/code].
func capture_state_name() -> String:
	return CAPTURE_STATE_EXPORT_NAMES[0] if state == CaptureState.NEVER_ATTACHED else CAPTURE_STATE_EXPORT_NAMES[state]


## The export agent list (spec 06 1.6, Unity [code]AgentsFrom[/code]): every descriptor with id != 0 in registry
## order, then agents seen only in [param events] (label [code]""[/code]); each with [code]{agent_id, epoch, label,
## created_seq, destroyed_seq, diagnostics, created_before_diagnostics_capture, completed_turns}[/code]
## ([code]created_seq[/code] / [code]destroyed_seq[/code] are null when unknown).
func export_agents(events: Array) -> Array:
	var agents := []
	var seen := {}
	for descriptor: Registry.Descriptor in descriptors.all():
		if descriptor.agent_id == 0:
			continue
		seen[descriptor.agent_id] = true
		agents.append(_describe_for_export(descriptor, descriptor.agent_id, events))
	for item: Variant in events:
		var agent_id := int((item as Dictionary).get("agent_id", 0))
		if agent_id == 0 or seen.has(agent_id):
			continue
		seen[agent_id] = true
		agents.append(_describe_for_export(null, agent_id, events))
	return agents


## The store's part of the [code]TryllAgentLog.write_document[/code] snapshot: [code]capture_state,
## history_discarded, selected_agent_id, max_turns, max_observations, max_raw, evicted_turns, evicted_observations,
## agents, events[/code]. The caller adds the host, project and server keys.
func export_snapshot(selected_agent_id: int = 0) -> Dictionary:
	var events := journal()
	return {
		"capture_state": capture_state_name(),
		"history_discarded": history_was_discarded_by_reload,
		"selected_agent_id": selected_agent_id,
		"max_turns": config.max_completed_turns_per_agent,
		"max_observations": config.max_observations_per_agent,
		"max_raw": config.max_raw_session_observations,
		"evicted_turns": evicted_turns,
		"evicted_observations": evicted_observations,
		"agents": export_agents(events),
		"events": events,
	}


## Emits a pending [signal changed] now instead of at the end of the frame.
func flush_changed() -> void:
	_flush_changed()


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

func _on_editor_observation(env: Dictionary) -> void:
	observe(env, SOURCE_EDITOR)


func _source(source_id: String) -> SourceState:
	var src: SourceState = _sources.get(source_id)
	if src == null:
		src = SourceState.new()
		src.id = source_id
		_sources[source_id] = src
	return src


func _store_epoch(src: SourceState, source_epoch: int) -> int:
	if source_epoch == 0:
		return 0
	if not src.epoch_map.has(source_epoch):
		src.epoch_map[source_epoch] = _next_store_epoch
		_next_store_epoch += 1
	return int(src.epoch_map[source_epoch])


func _snapshot_agents(src: SourceState, snapshots: Variant) -> void:
	if not (snapshots is Array):
		return
	for item: Variant in snapshots:
		if not (item is Dictionary):
			continue
		descriptors.upsert_from_snapshot(item, true)
		var agent_id := int((item as Dictionary).get("agent_id", 0))
		if agent_id != 0:
			src.agents[agent_id] = true


func _allocate_event_id() -> int:
	if _hub != null and _hub.has_method(&"next_event_id"):
		return int(_hub.call(&"next_event_id"))
	var id := _fallback_event_id
	_fallback_event_id += 1
	return id


func _append_gap_marker(store_epoch: int, reason: int, source_id: String) -> void:
	var marker := Util.new_envelope()
	marker["event_id"] = _allocate_event_id()
	marker["connection_epoch"] = store_epoch
	marker["direction"] = Util.DIRECTION_OUTBOUND
	marker["scope"] = Util.SCOPE_RAW_SESSION
	marker["wall_time_unix"] = Time.get_unix_time_from_system()
	# monotonic_usec stays 0 (as in Unity): hub envelopes carry the relay tap's steady clock, which does not
	# share a base with Godot's engine ticks, so the document writer must fall back to wall time for markers.
	marker["is_synthetic_marker"] = true
	marker["is_capture_gap"] = true
	marker["is_local"] = true
	marker["message"] = GAP_MESSAGE
	marker["frame"] = TryllAgentLog.make_gap_frame(reason)
	marker["source"] = source_id
	_append_envelope(marker)


func _append_envelope(stored: Dictionary) -> void:
	# The event id is the selection and index key: normalise it at the journal boundary, so a fresh hub (or
	# another source) whose counter restarts never overwrites an older entry.
	var event_id := int(stored["event_id"])
	if event_id == 0 or event_id <= _last_journal_event_id:
		event_id = _last_journal_event_id + 1
		stored["event_id"] = event_id
	_last_journal_event_id = event_id
	if _fallback_event_id <= _last_journal_event_id:
		_fallback_event_id = _last_journal_event_id + 1
	_journal[event_id] = stored
	_index(stored)
	descriptors.upsert_from_observation(stored)
	var turn := str(stored["turn"])
	var agent_id := int(stored["agent_id"])
	if int(stored["direction"]) != Util.DIRECTION_OUTBOUND and not turn.is_empty() and agent_id != 0 \
			and Util.is_turn_terminal(stored):
		_register_completed_turn(agent_id, turn)
	_apply_retention()
	_notify_changed()


func _index(env: Dictionary) -> void:
	var event_id := int(env["event_id"])
	if _counts_toward_agent(env):
		var agent_id := int(env["agent_id"])
		_agent_scoped_count[agent_id] = int(_agent_scoped_count.get(agent_id, 0)) + 1
	var turn := str(env["turn"])
	if not turn.is_empty():
		if not _by_turn.has(turn):
			_by_turn[turn] = []
		(_by_turn[turn] as Array).append(event_id)
	if _counts_toward_raw(env):
		_raw_queue.append(event_id)


static func _counts_toward_agent(env: Dictionary) -> bool:
	return int(env["agent_id"]) != 0 and not bool(env["is_capture_gap"]) and int(env["scope"]) == Util.SCOPE_CURATED_AGENT


static func _counts_toward_raw(env: Dictionary) -> bool:
	return not bool(env["is_capture_gap"]) and int(env["scope"]) == Util.SCOPE_RAW_SESSION


func _register_completed_turn(agent_id: int, turn: String) -> void:
	if not _completed_turns_by_agent.has(agent_id):
		_completed_turns_by_agent[agent_id] = []
	var turns: Array = _completed_turns_by_agent[agent_id]
	if not turns.has(turn):
		turns.append(turn)


func _apply_retention() -> void:
	for agent_id: int in _completed_turns_by_agent.keys():
		while _should_evict_agent_turn(agent_id):
			if not _evict_oldest_completed_turn(agent_id):
				break
	while _raw_queue.size() - _raw_head > config.max_raw_session_observations:
		var oldest := _raw_queue[_raw_head]
		_raw_head += 1
		# Skip entries already unlinked (for example evicted with a turn).
		if not _journal.has(oldest):
			continue
		evicted_observations += 1
		_unlink(oldest)
	if _raw_head > 1024 and _raw_head * 2 > _raw_queue.size():
		_raw_queue = _raw_queue.slice(_raw_head)
		_raw_head = 0


func _should_evict_agent_turn(agent_id: int) -> bool:
	if get_completed_turn_count(agent_id) > config.max_completed_turns_per_agent:
		return true
	return int(_agent_scoped_count.get(agent_id, 0)) > config.max_observations_per_agent


func _evict_oldest_completed_turn(agent_id: int) -> bool:
	var turns: Array = _completed_turns_by_agent.get(agent_id, [])
	if turns.is_empty():
		return false
	var turn: String = turns.pop_front()
	if turns.is_empty():
		_completed_turns_by_agent.erase(agent_id)
	var members: Array = _by_turn.get(turn, [])
	evicted_observations += members.size()
	evicted_turns += 1
	_by_turn.erase(turn)
	for event_id: int in members:
		_unlink(event_id)
	return true


func _unlink(event_id: int) -> void:
	if not _journal.has(event_id):
		return
	var env: Dictionary = _journal[event_id]
	if _counts_toward_agent(env):
		var agent_id := int(env["agent_id"])
		var count := int(_agent_scoped_count.get(agent_id, 0))
		if count <= 1:
			_agent_scoped_count.erase(agent_id)
		else:
			_agent_scoped_count[agent_id] = count - 1
	# The raw FIFO may still hold this id; retention skips ids that are gone. Turn membership was already removed
	# by the turn eviction that called this.
	_journal.erase(event_id)


func _detach_internal(retain_data: bool) -> void:
	if _hub != null:
		if _hub.is_connected(&"observation", _on_editor_observation):
			_hub.disconnect(&"observation", _on_editor_observation)
		if _hub_lease != null and _hub.has_method(&"release"):
			_hub.call(&"release", _hub_lease)
	_hub = null
	_hub_lease = null
	if _demand != null and _diagnostics_lease != null and _demand.has_method(&"release"):
		_demand.call(&"release", _diagnostics_lease)
	_demand = null
	_diagnostics_lease = null
	_client = null
	if not retain_data:
		_journal.clear()
		_agent_scoped_count.clear()
		_by_turn.clear()
		_completed_turns_by_agent.clear()
		_raw_queue.clear()
		_raw_head = 0
		_last_journal_event_id = 0
		_fallback_event_id = 1
		evicted_turns = 0
		evicted_observations = 0
		descriptors.clear()
		_sources.clear()
		_next_store_epoch = 1


func _describe_for_export(descriptor: Registry.Descriptor, agent_id: int, events: Array) -> Dictionary:
	var created_before := descriptor != null and descriptor.created_before_diagnostics_capture
	var agent := {
		"agent_id": agent_id,
		"epoch": 0,
		"label": descriptor.label if descriptor != null else "",
		"created_seq": null,
		"destroyed_seq": null,
		"diagnostics": descriptor != null and descriptor.diagnostics_available,
		"created_before_diagnostics_capture": created_before,
		"completed_turns": get_completed_turn_count(agent_id),
	}
	var create := Util.body(&"CreateAgentRequest")
	var destroy := Util.body(&"DestroyAgentRequest")
	var first_event_id: Variant = null
	for item: Variant in events:
		var env: Dictionary = item
		if int(env.get("agent_id", 0)) != agent_id:
			continue
		if first_event_id == null:
			first_event_id = int(env.get("event_id", 0))
		if int(agent["epoch"]) == 0:
			agent["epoch"] = int(env.get("connection_epoch", 0))
		if not created_before and agent["created_seq"] == null and Util.is_request(env, create):
			agent["created_seq"] = int(env.get("event_id", 0))
		if Util.is_request(env, destroy):
			agent["destroyed_seq"] = int(env.get("event_id", 0))
	if not created_before and agent["created_seq"] == null and first_event_id != null:
		agent["created_seq"] = first_event_id
	return agent


func _notify_changed() -> void:
	_changed_pending = true
	if _flush_queued:
		return
	_flush_queued = true
	_flush_changed.call_deferred()


func _flush_changed() -> void:
	_flush_queued = false
	if not _changed_pending:
		return
	_changed_pending = false
	changed.emit()
