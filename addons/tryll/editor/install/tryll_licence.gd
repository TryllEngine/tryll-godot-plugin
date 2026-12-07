# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Tryll Runtime Licence in the editor: its text, the person's acceptance, Accept and Withdraw.
##
## Port of Unity's [code]TryllLicence[/code] (spec 04 24.4, spec 05 5.1). The install feature publishes one
## instance as the editor service [code]licence[/code]; the Welcome window, the Help window and the session code
## use it, and [signal changed] tells open windows to refresh.
## [br][br]
## Reading is the runtime's [code]TryllLicenceState[/code] (the same rules a game run from the editor uses):
## [code]LICENSE.md[/code] in the addon, else the repo's [code]docs/legal/LICENSE.md[/code] in a development
## checkout; the version is [code]sha256:[/code] plus 16 hex digits of the normalised text, or
## [code]evaluation-draft[/code] without a file. The acceptance is user-global and lives only in
## [code]TryllUserStore[/code] (section [code]welcome[/code]: [code]licence_accepted_version[/code],
## [code]licence_accepted_at[/code], [code]install_id[/code]), so it follows the person across projects and the
## game process reads the same value. The licence includes telemetry, which is always on in the editor, so there
## is no separate usage-data choice.
## [br][br]
## [method withdraw] removes the acceptance, disconnects the editor client when it is connected or still trying
## to connect, and kills the server this editor spawned ([code]await TryllServerLauncher.kill()[/code]). A server
## another process started is left alone. No editor classes.

const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")

## Emitted on the main thread after [method accept] and after [method withdraw] finished.
signal changed

## [code]TryllUserStore[/code] section of the acceptance and the install id.
const SECTION := TryllLicenceState.SECTION
## Key of the accepted licence version.
const ACCEPTED_VERSION_KEY := TryllLicenceState.ACCEPTED_VERSION_KEY
## Key of the acceptance time (UTC, ISO 8601 round-trip format).
const ACCEPTED_AT_KEY := TryllLicenceState.ACCEPTED_AT_KEY
## Key of the random install id.
const INSTALL_ID_KEY := "install_id"
## Version of an addon without [code]LICENSE.md[/code] (evaluation only).
const EVALUATION_VERSION := TryllLicenceState.EVALUATION_VERSION
## Name of the licence file.
const FILE_NAME := TryllLicenceState.FILE_NAME

## Test seam: replaces stopping the editor's server on [method withdraw] ([code]func()[/code]; it may await).
static var debug_stop_server: Callable = Callable()


# -- Reading ------------------------------------------------------------------


## Absolute path of the licence file (it may not exist).
static func licence_path() -> String:
	return TryllLicenceState.licence_path()


## True when the addon (or the development checkout) has a licence file.
static func has_file() -> bool:
	return TryllLicenceState.has_file()


## The licence text, or [code]""[/code] when there is no readable file.
static func load_text() -> String:
	return TryllLicenceState.licence_text()


## The version of the current licence text, or [constant EVALUATION_VERSION] without a file.
static func current_version() -> String:
	return TryllLicenceState.current_version()


## The stable version of [param text]: [code]sha256:[/code] and the first 16 hex digits of the SHA-256 of its
## UTF-8 bytes after dropping a BOM, turning CRLF and CR into LF and trimming trailing whitespace.
static func version_of(text: String) -> String:
	return TryllLicenceState.version_of(text)


## The accepted licence version, or [code]""[/code].
static func accepted_version() -> String:
	return TryllLicenceState.accepted_version()


## When the licence was accepted (UTC, ISO 8601), or [code]""[/code].
static func accepted_at() -> String:
	var value: Variant = TryllUserStore.get_value(SECTION, ACCEPTED_AT_KEY, "")
	return value if value is String else ""


## True when the current licence version is accepted (any change of the text asks again).
static func is_accepted() -> bool:
	return TryllLicenceState.is_accepted()


## Random id for the plugin's own events: 32 lower-case hex digits, made on first use and stored user-global.
## Never derived from the machine.
static func install_id() -> String:
	var stored: Variant = TryllUserStore.get_value(SECTION, INSTALL_ID_KEY, "")
	if stored is String and not (stored as String).is_empty():
		return stored
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var err := TryllUserStore.set_value(SECTION, INSTALL_ID_KEY, id)
	if err != OK:
		TryllLog.warning("Could not store the Tryll install id (%s)." % error_string(err))
	return id


# -- Accept and withdraw ------------------------------------------------------


## Stores the current licence version and the acceptance time, then emits [signal changed]. Returns the store's
## result.
func accept() -> Error:
	var err := TryllUserStore.set_value(SECTION, ACCEPTED_VERSION_KEY, current_version())
	if err == OK:
		err = TryllUserStore.set_value(SECTION, ACCEPTED_AT_KEY, utc_now_iso())
	if err != OK:
		TryllLog.warning("Could not store the licence acceptance (%s)." % error_string(err))
	changed.emit()
	return err


## Removes the acceptance and stops the editor's server ([method stop_editor_server]), then emits
## [signal changed]. Awaitable; returns the result of the server stop. Later launches are blocked until the
## person accepts again.
func withdraw() -> TryllError:
	var erased := TryllUserStore.erase_value(SECTION, ACCEPTED_VERSION_KEY)
	var erased_at := TryllUserStore.erase_value(SECTION, ACCEPTED_AT_KEY)
	if erased != OK or erased_at != OK:
		TryllLog.warning("Could not remove the licence acceptance (%s)." % error_string(erased if erased != OK else erased_at))
	var result: TryllError = TryllError.ok()
	if debug_stop_server.is_valid():
		await debug_stop_server.call()
	else:
		result = await stop_editor_server()
	changed.emit()
	return result


## Unity's [code]SetAccepted(bool)[/code]: [method accept] or [method withdraw]. Awaitable.
func set_accepted(accepted: bool) -> void:
	if accepted:
		accept()
	else:
		await withdraw()


## Drops the editor client's connection when [method should_disconnect] says so (every Tryll window sees a
## disconnect, and a connect that is still trying cannot reach the server again), then kills the server this
## editor spawned. Awaitable; returns the kill result.
static func stop_editor_server() -> TryllError:
	var client := VersionLookup.current_client()
	if should_disconnect(client) and client.has_method(&"close_connection"):
		client.call(&"close_connection")
	return await TryllServerLauncher.kill()


## True when [param client] (a [code]TryllClientNode[/code] or [code]null[/code]) is connected or still trying to
## connect: an open connection, connect retries left, a session start pending or a connect attempt in flight.
static func should_disconnect(client: Object) -> bool:
	if client == null or not is_instance_valid(client):
		return false
	for query: StringName in [&"is_connection_open", &"has_connect_retries_remaining", &"is_session_start_pending", &"is_worker_alive"]:
		if client.has_method(query) and bool(client.call(query)):
			return true
	return false


## The current UTC time in the .NET round-trip format [code]yyyy-MM-ddTHH:mm:ss.fffffffZ[/code].
static func utc_now_iso() -> String:
	return utc_iso(Time.get_unix_time_from_system())


## [param unix_seconds] (UTC) in the .NET round-trip format [code]yyyy-MM-ddTHH:mm:ss.fffffffZ[/code].
static func utc_iso(unix_seconds: float) -> String:
	var whole := floori(unix_seconds)
	var ticks := clampi(floori((unix_seconds - float(whole)) * 10000000.0), 0, 9999999)
	return "%s.%07dZ" % [Time.get_datetime_string_from_unix_time(whole), ticks]
