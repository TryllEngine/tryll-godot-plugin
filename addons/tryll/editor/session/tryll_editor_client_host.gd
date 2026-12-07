# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Owner of the editor's one [TryllClientNode]: the editor service [code]editor_client[/code] (design 7.8).
##
## The editor process has exactly one client for its tools. [method ensure_client] creates it on first use as a
## child of the Tryll [EditorPlugin] (with [code]is_editor_instance = true[/code], set before it enters the tree), or
## adopts [member TryllClientNode.editor_instance] when one already exists. The editor instance runs no start-up
## launch, uses the [code]tryll/connection/connect_max_attempts[/code] connect budget and never starts a session by
## itself; the docks bring it up through [code]tryll_editor_session.gd[/code] leases.
## [codeblock]
## var host = ctx.get_service("editor_client")
## var session = host.new_session(false)   # Model Manager, Memory, Knowledge pass false
## session.session_ready.connect(_on_ready)
## session.start()
## [/codeblock]
## The host also keeps the two facts the sessions share: the lease count of the shared connection
## ([method acquire] / [method release], one per session) and the settings the session on the client was created
## with ([method configured_settings]), so a second dock can refuse a session made with other settings.
## [method dispose] frees a client this host created; its connection closes and every listener sees
## [signal TryllClientNode.connection_changed] with [code]false[/code].

const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")

## Name of the client node under the plugin.
const CLIENT_NODE_NAME := "TryllEditorClient"

## The editor context ([code]editor/core/tryll_editor_context.gd[/code]); its plugin is the client's parent.
var ctx: RefCounted = null

var _client: TryllClientNode = null
var _has_client: bool = false
var _created_here: bool = false
var _lease_count: int = 0
var _configured: Dictionary = {}
var _pending: Dictionary = {}
var _disposed: bool = false


## [param context] is the editor context, or null (then [method ensure_client] can only adopt an existing
## editor instance).
func _init(context: RefCounted = null) -> void:
	ctx = context


## The editor client, creating it under the plugin when there is none. Returns null when it cannot be created
## (no plugin in the tree, or the host was disposed).
func ensure_client() -> TryllClientNode:
	var live := get_client()
	if live != null:
		return live
	if _disposed:
		return null
	if _is_live(TryllClientNode.editor_instance):
		_adopt(TryllClientNode.editor_instance, false)
		return _client
	var parent := _parent()
	if parent == null:
		return null
	var client := TryllClientNode.new()
	client.name = CLIENT_NODE_NAME
	client.is_editor_instance = true
	parent.add_child(client)
	if not _is_live(client):
		# Another editor instance won the registration; the new node made itself inert and frees itself.
		if _is_live(TryllClientNode.editor_instance):
			_adopt(TryllClientNode.editor_instance, false)
			return _client
		return null
	_adopt(client, true)
	return _client


## The editor client when it exists and is live, else null. Never creates one.
func get_client() -> TryllClientNode:
	# A freed client compares equal to null, so _has_client (not _client != null) says whether one was adopted.
	if _has_client and not _is_live(_client):
		_forget_client()
	return _client


## A new session helper bound to this host's context ([param require_registered_models]: Chat and Dialog Lab pass
## true, Model Manager, Memory and Knowledge pass false).
func new_session(require_registered_models: bool = true) -> RefCounted:
	return Session.new(ctx, require_registered_models)


# -- Leases -------------------------------------------------------------------


## Registers one user of [param client]'s connection ([method TryllClientNode.acquire_connection]) and counts it.
## Returns true when the lease was taken.
func acquire(client: Object) -> bool:
	if client == null or not is_instance_valid(client) or not client.has_method(&"acquire_connection"):
		return false
	client.call(&"acquire_connection")
	if client == _client:
		_lease_count += 1
	return true


## Releases a lease taken with [method acquire]; the last release closes the connection.
func release(client: Object) -> void:
	if client == null or not is_instance_valid(client) or not client.has_method(&"release_connection"):
		return
	if client == _client and _lease_count > 0:
		_lease_count -= 1
	client.call(&"release_connection")


## Number of leases the sessions hold on the editor client's connection.
func lease_count() -> int:
	get_client()
	return _lease_count


# -- Configured settings -----------------------------------------------------


## Called by a session right before it asks the client for a session: [param settings] is
## [code]{game_name, storage_data_folder}[/code]. The first note since the last completion or disconnect wins, and the
## next successful session creation records it.
func note_session_settings(settings: Dictionary) -> void:
	# The client drops a create_session while one is in flight, so only the first request's settings describe the wire
	# session.
	if _pending.is_empty():
		_pending = settings.duplicate()


## The settings the editor client's session was created with ([code]{game_name, storage_data_folder}[/code]), or an
## empty Dictionary when no session exists or the host does not know.
func configured_settings() -> Dictionary:
	var client := get_client()
	if client == null or not client.is_session_ready():
		return {}
	return _configured.duplicate()


## True when [param settings] may share the session already created on the editor client: no session, unknown
## settings, or the same game name and storage folder (ordinal). Unity compares the same two fields.
func settings_match(settings: Dictionary) -> bool:
	var live := configured_settings()
	if live.is_empty():
		return true
	return str(live.get("game_name", "")) == str(settings.get("game_name", "")) \
		and str(live.get("storage_data_folder", "")) == str(settings.get("storage_data_folder", ""))


## Test seam: records [param settings] as the settings of the client's current session.
func debug_set_configured_settings(settings: Dictionary) -> void:
	_configured = settings.duplicate()


## Test seam: the settings noted for the session request in flight (empty when none).
func debug_pending_settings() -> Dictionary:
	return _pending.duplicate()


# -- Teardown -----------------------------------------------------------------


## Forgets the client and frees it when this host created it. Called by the session feature's teardown.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	var client := _client
	_forget_client()
	if _created_here and client != null and is_instance_valid(client) and not client.is_queued_for_deletion():
		client.queue_free()
	_created_here = false
	ctx = null


# -- Internals ----------------------------------------------------------------


func _adopt(client: TryllClientNode, created: bool) -> void:
	_client = client
	_has_client = true
	_created_here = created
	_lease_count = 0
	_configured = {}
	_pending = {}
	# Connected first, so the host records the session settings before any session hears of the completion.
	client.create_session_complete.connect(_on_create_session_complete)
	client.connection_changed.connect(_on_connection_changed)


func _forget_client() -> void:
	if _client != null and is_instance_valid(_client):
		if _client.create_session_complete.is_connected(_on_create_session_complete):
			_client.create_session_complete.disconnect(_on_create_session_complete)
		if _client.connection_changed.is_connected(_on_connection_changed):
			_client.connection_changed.disconnect(_on_connection_changed)
	_client = null
	_has_client = false
	_lease_count = 0
	_configured = {}
	_pending = {}


func _on_create_session_complete(err: TryllError) -> void:
	if err == null or not err.is_ok():
		_pending = {}
		return
	if not _pending.is_empty():
		_configured = _pending
	elif _configured.is_empty():
		# A session made without a session helper (the run guard's start_session) uses the project settings.
		_configured = Session.find_settings()
	_pending = {}


func _on_connection_changed(is_connected: bool) -> void:
	if not is_connected:
		_configured = {}
		_pending = {}


func _parent() -> Node:
	if ctx == null:
		return null
	var plugin: Variant = ctx.get(&"plugin")
	if plugin is Node and is_instance_valid(plugin) and (plugin as Node).is_inside_tree():
		return plugin as Node
	return null


# Untyped on purpose: a typed (or Object) parameter refuses a freed instance with a script error before the
# is_instance_valid check can run.
static func _is_live(client: Variant) -> bool:
	if not is_instance_valid(client):
		return false
	var node := client as TryllClientNode
	return node != null and not node.is_queued_for_deletion() and not node.is_inert()
