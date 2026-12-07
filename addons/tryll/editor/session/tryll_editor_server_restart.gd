# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Restarts the editor's server after a launch setting changed: the editor service [code]server_restart[/code].
##
## Port of Unity's [code]TryllEditorServerRestart[/code] (spec 05 0.7). [method TryllServerLauncher.try_launch] alone
## is not enough: while the shared editor connection still holds the old server, that server never idles out, the
## new one has to fall back to a free port and the open docks keep talking to the old one. So [method restart] drops
## the editor client's connection, stops the server this editor started, starts it again with the new settings and,
## one frame later, emits [signal restarted]; every running [code]tryll_editor_session.gd[/code] then stops and
## starts again on the new server.
## [codeblock]
## var restart = ctx.get_service("server_restart")
## await restart.restart("Storage folder")
## [/codeblock]

const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")

## Emitted on the main thread one frame after a restart, once the new server is launched.
signal restarted

## The editor client host ([code]tryll_editor_client_host.gd[/code]); its client is disconnected before the kill.
var host: RefCounted = null

## Test seam: replaces [method TryllServerLauncher.is_running] (a Callable returning bool) when valid.
var debug_is_running: Callable = Callable()


## [param client_host] is the session feature's editor client host (may be null: then nothing is disconnected).
func _init(client_host: RefCounted = null) -> void:
	host = client_host


## Restarts the server this editor started so changed launch settings take effect; [param what] names the setting
## for the log (for example [code]"Lingotion folder"[/code]). Does nothing when no server this editor spawned is
## running: the next launch uses the new settings anyway. Awaitable.
func restart(what: String) -> void:
	if not _is_running():
		return
	TryllLog.info("%s changed: restarting the server." % what)
	var client: Object = host.call(&"get_client") if host != null else null
	if Licence.should_disconnect(client) and client.has_method(&"close_connection"):
		client.call(&"close_connection")
	await TryllServerLauncher.kill()
	var reply: TryllReply = await TryllServerLauncher.try_launch()
	if not reply.is_ok():
		TryllLog.error("%s changed, but the server did not restart: %s" % [what, reply.error.message])
		return
	call_deferred(&"raise_restarted")


## Emits [signal restarted] now. [method restart] calls it one frame after a successful relaunch; tests call it to
## simulate a restart.
func raise_restarted() -> void:
	restarted.emit()


func _is_running() -> bool:
	if debug_is_running.is_valid():
		return bool(debug_is_running.call())
	return TryllServerLauncher.is_running()
