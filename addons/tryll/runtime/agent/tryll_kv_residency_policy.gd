# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_kv_policy.svg")
class_name TryllKvResidencyPolicy
extends Node
## Keeps only the agents in use holding language-model KV cache, evicting the rest to reclaim VRAM.
##
## [b]This is a memory-for-latency trade, and it should be opt-in.[/b] With every agent's contexts resident,
## switching between agents is nearly free. Evicted, the first message to an agent also pays context allocation and
## a full prefill (on the order of a second or two) in exchange for a large VRAM saving. That is the right trade on a
## GPU that would otherwise not fit and the wrong one on a GPU with headroom, which is why [member enabled] exists.
## Drive it from a graphics-quality or "low VRAM" setting.
## [br][br]
## [b]Why this is in the plugin.[/b] Nothing here is game-specific, and every part of it is a mistake waiting to be
## made: forgetting the debounce turns a click through a character list into one uncancellable prefill per entry;
## forgetting the hot set punishes the most common interaction pattern there is; and forgetting that cache operations
## are idle-only produces intermittent [code]AGENT_BUSY[/code] failures that look like server bugs.
## [br][br]
## [b]Correctness never depends on this.[/b] The server restores an evicted context before the next send, so a badly
## tuned policy costs time to first token, not behaviour.
## [br][br]
## [b]Usage.[/b] Add the node anywhere, call [method register] for each [code]TryllAgent[/code] node that should
## take part (or [method register_all]), and call [method set_active] whenever the player's focus moves. Agents that
## must always stay warm (a background summariser that runs after every turn, say) should simply not be registered.
## Pair it with [code]kv_cache_initialization = DeferAllocation[/code] on the agents it manages: a context costs its
## full size the moment it is created, so never allocating it is worth more than evicting it later.
## [codeblock]
## func _ready() -> void:
##     $KvPolicy.register_all(false)   # the agents use DeferAllocation
##
## func _on_character_selected(agent: TryllAgent) -> void:
##     $KvPolicy.set_active(agent)
## [/codeblock]
## [b]Each frame[/b] the policy first asks every registered agent to send its queued message
## ([code]try_flush_pending_message()[/code]), always, even when disabled: a send can be refused for reasons unrelated
## to this policy, and a swallowed message is the worst outcome available. Then, unless it is disabled, suspended or
## backing off after an [code]AGENT_BUSY[/code], once a selection has held for [member prefill_debounce_seconds] it
## prefills the selected agent and evicts every resident agent outside the hot set that has no queued message.
## Times use [method Time.get_ticks_msec] (not scaled, not paused). The policy does nothing in the editor.
## [br][br]
## An agent is any node with [code]has_agent()[/code], [code]get_agent()[/code] (a [TryllAgentHandle]),
## [code]try_flush_pending_message()[/code] and [code]has_pending_message()[/code], as the [code]TryllAgent[/code]
## node has.

## Warning when a prefill fails with anything but AGENT_BUSY (%s = agent node name, error).
const PREFILL_FAILED_WARNING := "TryllKvResidencyPolicy: prefill failed for '%s': %s"
## Warning when an eviction fails with anything but AGENT_BUSY (%s = agent node name, error).
const EVICT_FAILED_WARNING := "TryllKvResidencyPolicy: evict failed for '%s': %s"
## Group the [code]TryllAgent[/code] nodes join while in the tree; [method register_all] reads it.
const AGENT_GROUP := TryllAgent.GROUP

## Off = every registered agent stays resident. Toggling at runtime is safe.
@export var enabled: bool = true
## Agents kept resident, including the active one. Lower saves more VRAM.
@export_range(1, 8) var hot_set_size: int = 2
## Seconds a selection must hold before prefill starts. Absorbs scrubbing through a list.
@export_range(0.0, 2.0, 0.01) var prefill_debounce_seconds: float = 0.35
## Back-off after an AgentBusy refusal.
@export_range(0.1, 5.0, 0.01) var busy_retry_seconds: float = 0.5

## Stops new prefill and eviction work while still flushing queued messages. Use it around save and restore
## transactions that need every agent lifecycle-idle. [method set_active] still updates recency while suspended, so
## resuming acts on the latest selection.
var scheduling_suspended: bool = false

## The agent most recently passed to [method set_active], or null.
var active_agent: Node:
	get:
		_prune()
		return _recency[0] if not _recency.is_empty() else null

## Test and tool seam: when valid, [code]func() -> int[/code] replaces [method Time.get_ticks_msec] as the clock in
## milliseconds.
var time_source: Callable = Callable()

var _agents: Array[Node] = []
# Most recently active first; the first hot_set_size entries stay resident.
var _recency: Array[Node] = []
# instance id -> true: agents believed to hold contexts.
var _resident: Dictionary = {}
# instance id -> true: agents with a prefill or evict in flight.
var _in_flight: Dictionary = {}
var _pending_active: Node = null
var _pending_since_msec: int = 0
var _retry_after_msec: int = 0


func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	step()


## Registers [param agent]. [param starts_resident] is false when the agent was created with
## [code]DeferAllocation[/code] (nothing is allocated yet) and true otherwise. Registering an agent again does nothing.
func register(agent: Node, starts_resident: bool) -> void:
	if agent == null or not is_instance_valid(agent) or _agents.has(agent):
		return
	_agents.append(agent)
	if starts_resident:
		_resident[agent.get_instance_id()] = true


## Registers every [code]TryllAgent[/code] node in the scene tree (the [constant AGENT_GROUP] group). Convenience for
## simple setups; does nothing while this node is outside the tree.
func register_all(start_resident: bool) -> void:
	if not is_inside_tree():
		return
	for node: Node in get_tree().get_nodes_in_group(AGENT_GROUP):
		register(node, start_resident)


## Stops managing [param agent]. Does not evict or restore it.
func unregister(agent: Node) -> void:
	if agent == null:
		return
	_agents.erase(agent)
	_recency.erase(agent)
	if is_instance_valid(agent):
		_resident.erase(agent.get_instance_id())
		_in_flight.erase(agent.get_instance_id())
	if _pending_active == agent:
		_pending_active = null


## Records that something else prefilled the registered [param agent] (a restore or loading-screen warm-up), so the
## policy does not prefill it again.
func mark_resident(agent: Node) -> void:
	if agent != null and is_instance_valid(agent) and _agents.has(agent):
		_resident[agent.get_instance_id()] = true


## Tells the policy which agent the player now interacts with. Safe to call on every selection, including repeats:
## the debounce and the resident set absorb the noise. Recency is kept even while disabled, so enabling mid-session
## has a meaningful hot set.
func set_active(agent: Node) -> void:
	if agent == null or not is_instance_valid(agent):
		return
	_recency.erase(agent)
	_recency.insert(0, agent)
	_pending_active = agent
	_pending_since_msec = _now()


## Prefills every registered agent. Call it after setting [member enabled] to false, so nobody is left paying
## restore costs for a policy that no longer runs.
func restore_all() -> void:
	_prune()
	for agent: Node in _agents.duplicate():
		_ensure_resident(agent)


## True when [param agent] is registered.
func is_registered(agent: Node) -> bool:
	return agent != null and _agents.has(agent)


## True when the policy believes [param agent] holds its KV contexts.
func is_resident(agent: Node) -> bool:
	return agent != null and is_instance_valid(agent) and _resident.has(agent.get_instance_id())


## True while a prefill or eviction the policy started for [param agent] has not answered.
func is_in_flight(agent: Node) -> bool:
	return agent != null and is_instance_valid(agent) and _in_flight.has(agent.get_instance_id())


## The registered agents, most recently active first for those passed to [method set_active].
func get_recency() -> Array[Node]:
	_prune()
	return _recency.duplicate()


## One frame of the policy (called from [method Node._process]): flush every agent's queued message, then schedule
## the prefill and evictions of a selection that has held long enough.
func step() -> void:
	_prune()
	for agent: Node in _agents.duplicate():
		if is_instance_valid(agent) and agent.has_method(&"try_flush_pending_message"):
			agent.call(&"try_flush_pending_message")
	if scheduling_suspended or not enabled or _agents.is_empty():
		return
	var now := _now()
	if now < _retry_after_msec:
		return
	if _pending_active != null and is_instance_valid(_pending_active) \
			and now - _pending_since_msec >= roundi(prefill_debounce_seconds * 1000.0):
		var target := _pending_active
		_pending_active = null
		_ensure_resident(target)
		_evict_cold()


# Prefills [param agent] unless it is already resident, busy or has no live agent.
func _ensure_resident(agent: Node) -> void:
	if agent == null or not is_instance_valid(agent) or not _has_live_agent(agent):
		return
	var id := agent.get_instance_id()
	if _resident.has(id) or _in_flight.has(id):
		return
	var handle := _handle_of(agent)
	if handle == null:
		return
	_in_flight[id] = true
	_prefill_detached(handle, weakref(self), weakref(agent), id)


# Awaits the prefill outside the policy, so a policy freed meanwhile leaves no dropped coroutine behind; the agent
# still gets its queued message flushed.
static func _prefill_detached(handle: Object, policy_ref: WeakRef, agent_ref: WeakRef, id: int) -> void:
	var reply: TryllReply = await handle.call(&"prefill_kv_cache")
	var agent := agent_ref.get_ref() as Node
	var policy := policy_ref.get_ref() as TryllKvResidencyPolicy
	if policy != null:
		policy._finish_prefill(agent, id, reply)
	elif agent != null and agent.has_method(&"try_flush_pending_message"):
		agent.call(&"try_flush_pending_message")


func _finish_prefill(agent: Node, id: int, reply: TryllReply) -> void:
	_in_flight.erase(id)
	if agent == null:
		return
	if agent.has_method(&"try_flush_pending_message"):
		agent.call(&"try_flush_pending_message")
	if not _agents.has(agent):
		return
	if reply != null and reply.is_ok():
		_resident[id] = true
		return
	if reply != null and reply.error != null and reply.error.code == TryllErrorCode.AGENT_BUSY:
		_defer()
		return
	# Anything else is not actionable here: the next send restores the context anyway, so report it and let that
	# turn pay the cost rather than retrying blindly.
	TryllLog.warning(PREFILL_FAILED_WARNING % [agent.name, reply.error if reply != null else null])


# Evicts every resident agent outside the hot set that has no queued message and nothing in flight.
func _evict_cold() -> void:
	var hot_count := mini(hot_set_size, _recency.size())
	for agent: Node in _agents.duplicate():
		if not is_instance_valid(agent) or not _has_live_agent(agent):
			continue
		var hot := false
		for i in hot_count:
			if _recency[i] == agent:
				hot = true
				break
		if hot:
			continue
		var id := agent.get_instance_id()
		if not _resident.has(id) or _in_flight.has(id):
			continue
		# A queued message is about to need this cache: evicting now would make the player wait for a restore of
		# exactly what was just thrown away.
		if agent.has_method(&"has_pending_message") and bool(agent.call(&"has_pending_message")):
			continue
		_evict(agent)


func _evict(agent: Node) -> void:
	var handle := _handle_of(agent)
	if handle == null:
		return
	var id := agent.get_instance_id()
	_in_flight[id] = true
	_evict_detached(handle, weakref(self), weakref(agent), id)


# Awaits the eviction outside the policy (see _prefill_detached).
static func _evict_detached(handle: Object, policy_ref: WeakRef, agent_ref: WeakRef, id: int) -> void:
	var reply: TryllReply = await handle.call(&"evict_kv_cache")
	var policy := policy_ref.get_ref() as TryllKvResidencyPolicy
	if policy != null:
		policy._finish_evict(agent_ref.get_ref() as Node, id, reply)


func _finish_evict(agent: Node, id: int, reply: TryllReply) -> void:
	_in_flight.erase(id)
	if agent == null or not _agents.has(agent):
		return
	if reply != null and reply.is_ok():
		_resident.erase(id)
		return
	if reply != null and reply.error != null and reply.error.code == TryllErrorCode.AGENT_BUSY:
		_defer()
		return
	TryllLog.warning(EVICT_FAILED_WARNING % [agent.name, reply.error if reply != null else null])


# Backs off after an AGENT_BUSY and re-arms the most recent selection, so the deferred work is retried.
func _defer() -> void:
	var now := _now()
	_retry_after_msec = now + roundi(busy_retry_seconds * 1000.0)
	_prune()
	if _pending_active == null and not _recency.is_empty():
		_pending_active = _recency[0]
		_pending_since_msec = now


func _now() -> int:
	if time_source.is_valid():
		return int(time_source.call())
	return Time.get_ticks_msec()


# Forgets agents that were freed.
func _prune() -> void:
	for list: Array[Node] in [_agents, _recency]:
		for i in range(list.size() - 1, -1, -1):
			if not is_instance_valid(list[i]):
				list.remove_at(i)
	if _pending_active != null and not is_instance_valid(_pending_active):
		_pending_active = null


static func _has_live_agent(agent: Node) -> bool:
	if agent.has_method(&"has_agent"):
		return bool(agent.call(&"has_agent"))
	var handle := _handle_of(agent)
	return handle != null and handle.is_valid()


static func _handle_of(agent: Node) -> Object:
	var value: Variant = null
	if agent.has_method(&"get_agent"):
		value = agent.call(&"get_agent")
	else:
		value = agent.get(&"agent")
	return value as Object if value is Object else null
