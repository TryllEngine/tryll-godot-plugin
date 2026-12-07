# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]session[/code]: the shared editor client, settings-driven server restarts and the run model
## guard (design 7.3, 7.6, 7.8).
##
## Publishes three services for the other features:
## [br]- [code]editor_client[/code]: [code]tryll_editor_client_host.gd[/code]. [code]ensure_client()[/code] gives the
## editor's one [TryllClientNode] (created on first use under the plugin), [code]new_session(require_models)[/code]
## a [code]tryll_editor_session.gd[/code] lease helper for a dock.
## [br]- [code]server_restart[/code]: [code]tryll_editor_server_restart.gd[/code], [code]await restart(what)[/code]
## after a launch setting changed; running sessions follow its [code]restarted[/code] signal.
## [br]- [code]model_guard[/code]: [code]tryll_run_model_guard.gd[/code], [code]ensure_registered_models_ready()[/code]
## and [code]invalidate()[/code].
## [br][br]
## [method build] is the run hook: plugin.gd aggregates it into [method EditorPlugin._build], so a run waits until
## the registered models are on disk (see the guard).

const Host := preload("res://addons/tryll/editor/session/tryll_editor_client_host.gd")
const Restart := preload("res://addons/tryll/editor/session/tryll_editor_server_restart.gd")
const Guard := preload("res://addons/tryll/editor/session/tryll_run_model_guard.gd")

## Service name of the editor client host.
const EDITOR_CLIENT_SERVICE := "editor_client"
## Service name of the server restart helper.
const SERVER_RESTART_SERVICE := "server_restart"
## Service name of the run model guard.
const MODEL_GUARD_SERVICE := "model_guard"

var _ctx: RefCounted = null
var _host: Host = null
var _restart: Restart = null
var _guard: Guard = null


## Creates the host, the restart helper and the guard, and publishes them.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_host = Host.new(ctx)
	_restart = Restart.new(_host)
	_guard = Guard.new(_host, ctx)
	ctx.call(&"set_service", EDITOR_CLIENT_SERVICE, _host)
	ctx.call(&"set_service", SERVER_RESTART_SERVICE, _restart)
	ctx.call(&"set_service", MODEL_GUARD_SERVICE, _guard)


## Closes the guard's dialog, frees the editor client this feature created and removes the services.
func teardown(ctx: RefCounted) -> void:
	if _guard != null:
		_guard.dispose()
	if _host != null:
		_host.dispose()
	for pair: Array in [[EDITOR_CLIENT_SERVICE, _host], [SERVER_RESTART_SERVICE, _restart], [MODEL_GUARD_SERVICE, _guard]]:
		if pair[1] != null and is_same(ctx.call(&"get_service", pair[0]), pair[1]):
			ctx.call(&"set_service", pair[0], null)
	_guard = null
	_restart = null
	_host = null
	_ctx = null


## The run hook: false (and the check starts) while the registered models are not verified; see the guard's
## [code]on_build()[/code].
func build() -> bool:
	if _guard == null:
		return true
	return _guard.on_build()


## The editor client host published as [code]editor_client[/code].
func get_host() -> Host:
	return _host


## The restart helper published as [code]server_restart[/code].
func get_restart() -> Restart:
	return _restart


## The run model guard published as [code]model_guard[/code].
func get_guard() -> Guard:
	return _guard
