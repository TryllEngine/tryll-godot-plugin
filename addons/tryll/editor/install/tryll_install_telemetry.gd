# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The addon's two events: [code]tryll.server.install[/code], sent after each server install attempt, and
## [code]tryll.welcome.survey[/code], sent once when the person answers the Welcome window's source survey.
##
## Port of Unity's [code]TryllInstallTelemetry[/code] (spec 04 24.6, spec 05 5.3). Telemetry is part of the Tryll
## Runtime Licence and always on in the editor, and an install needs the licence. It never blocks or fails an
## install: one try, a 5 s timeout, errors swallowed. The properties are result codes, versions and counts only;
## no paths, names or project content.
## [br][br]
## The survey event ([method report_survey], body [method build_survey_body]) carries only the chosen source id
## and the plugin and engine versions. It goes through the same endpoint, key, install id and POST, and is never
## sent from a headless editor or when env [code]TRYLL_SERVER_MODE[/code] is [code]tryll-dev[/code] (Tryll's own
## CI and developers; [method survey_send_allowed]).
## [br][br]
## The body is the Unity JSON with [code]"engine":"godot"[/code] and [code]engine_version[/code] =
## [code]Engine.get_version_info().string[/code], built by hand so key order and number formats match Unity
## byte for byte ([method build_body]). It is POSTed to [constant ENDPOINT] (the same PostHog project and
## write-only ingest key as the server's sink) through [code]tryll_server_installer.gd[/code] [code]http[/code].
## [br][br]
## Use [method report] after an install ([code]tryll_server_installer.gd[/code] [code]download[/code] or
## [code]install_zip[/code]); it fills the event the way Unity's Welcome window does. The editor service
## [code]install_telemetry[/code] is this script (static functions only).
## [br][br]
## Seams and network: [member debug_sender] receives the JSON body instead of the HTTP send (tests); it wins over
## env [code]TRYLL_GODOT_NO_NETWORK=1[/code], which otherwise makes [method try_send] drop the event without
## creating an [HTTPRequest]. No editor classes.

const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")
const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")

## Event name.
const EVENT_NAME := "tryll.server.install"
## Event name of the Welcome window's source survey answer.
const SURVEY_EVENT_NAME := "tryll.welcome.survey"
## PostHog capture endpoint.
const ENDPOINT := "https://eu.i.posthog.com/capture/"
## Write-only PostHog ingest key (Unity [code]TryllInstallTelemetry.ProjectKey[/code]; an ingest key can only add
## events).
const PROJECT_KEY := "phc_n5RuNgNFUfjtnXiExVTAAAgpsgZSEDS3a7xAxKWMdCEU"
## The [code]engine[/code] property.
const ENGINE := "godot"
## Timeout of the POST, in seconds.
const TIMEOUT_SEC := 5.0
## Install source of a download.
const SOURCE_DOWNLOAD := "download"
## Install source of "Install from zip".
const SOURCE_ZIP := "zip"
## Channel used when the pin names none.
const DEFAULT_CHANNEL := "dev"

## The properties of one event (Unity [code]TryllInstallTelemetry.Info[/code]).
class Info:
	extends RefCounted
	## The installer result code ([code]ok[/code], [code]network[/code], ...).
	var result: String = ""
	## Server version: the pin's, else the addon's.
	var version: String = ""
	## Server variant ([code]full[/code] / [code]lite[/code]), or empty.
	var variant: String = ""
	## [code]download[/code] or [code]zip[/code].
	var source: String = ""
	## [code]public[/code], [code]test[/code] or [code]dev[/code].
	var channel: String = ""
	## Zip size in bytes.
	var bytes: int = 0
	## Install wall time in seconds.
	var seconds: float = 0.0

## Test seam: when valid, receives the JSON body ([code]func(body: String)[/code]) instead of the HTTP send. Its
## failures are ignored.
static var debug_sender: Callable = Callable()
## The node the POST runs under; the scene tree's root when null.
static var host: Node = null
## Test seam: when true, [method report_survey] treats the editor as interactive (the test editor runs headless).
## Env [code]TRYLL_SERVER_MODE[/code] still applies.
static var debug_assume_interactive: bool = false


## Sends the event for one install attempt, filled as Unity's Welcome window does: version = the pin's (the
## addon's without a pin), variant = the result's (else [param requested_variant]), channel = the pin's (else
## [constant DEFAULT_CHANNEL]), bytes and seconds from the result. [param result] is a
## [code]tryll_server_installer.gd[/code] Result; [param pin] a [code]tryll_server_pin.gd[/code] object or null;
## [param source] [constant SOURCE_DOWNLOAD] or [constant SOURCE_ZIP]. Returns the event that was sent.
static func report(result: Installer.Result, pin: Object, requested_variant: String, source: String) -> Info:
	var info := info_for(result, pin, requested_variant, source)
	try_send(info)
	return info


## The event [method report] sends, without sending it.
static func info_for(result: Installer.Result, pin: Object, requested_variant: String, source: String) -> Info:
	var info := Info.new()
	info.result = result.code if result != null else Installer.CODE_EXTRACT_FAILED
	var pin_version: Variant = pin.get(&"version") if pin != null else null
	info.version = str(pin_version) if pin_version is String else TryllVersion.VERSION
	var result_variant := result.variant if result != null else ""
	info.variant = result_variant if not result_variant.is_empty() else requested_variant
	info.source = source
	var pin_channel: Variant = pin.get(&"channel") if pin != null else null
	info.channel = str(pin_channel) if pin_channel is String and not str(pin_channel).is_empty() else DEFAULT_CHANNEL
	info.bytes = result.bytes if result != null else 0
	info.seconds = result.seconds if result != null else 0.0
	return info


## Sends [param info] without waiting (fire and forget). Must run on the main thread (reads the install id from
## the user store). Never reports an error. With [code]TRYLL_GODOT_NO_NETWORK=1[/code] and no
## [member debug_sender] (or the installer's transport seam) nothing is sent.
static func try_send(info: Info) -> void:
	if info == null:
		return
	_deliver(build_body(info, Licence.install_id(), engine_version(), Time.get_unix_time_from_system()))


## Sends the survey answer [param source_id] (an id of [code]tryll_welcome_survey.gd[/code]
## [code]SOURCE_IDS[/code]) without waiting, like [method try_send]. Sends nothing when
## [method survey_send_allowed] says no for this editor (headless, or env [code]TRYLL_SERVER_MODE[/code]
## [code]tryll-dev[/code]). Returns true when the event was handed to the sender. Main thread only.
static func report_survey(source_id: String) -> bool:
	var headless := DisplayServer.get_name() == "headless" and not debug_assume_interactive
	if not survey_send_allowed(headless, OS.get_environment(TryllServerLauncher.SERVER_MODE_ENV)):
		return false
	_deliver(build_survey_body(source_id, Licence.install_id(), VersionLookup.client(), engine_version(),
		Time.get_unix_time_from_system()))
	return true


## True when the survey event may be sent: never from a [param headless] editor (batch runs and CI), never when
## [param server_mode] (env [code]TRYLL_SERVER_MODE[/code]) is [code]tryll-dev[/code] (as
## [code]TryllServerLauncher.normalize_launch_mode[/code] reads it).
static func survey_send_allowed(headless: bool, server_mode: String) -> bool:
	if headless:
		return false
	return TryllServerLauncher.normalize_launch_mode(server_mode) != TryllServerLauncher.TRYLL_DEV_MODE


## [code]Engine.get_version_info().string[/code], e.g. [code]4.7.2-stable (official)[/code].
static func engine_version() -> String:
	return str(Engine.get_version_info().get("string", ""))


## The JSON body of [param info] for [param distinct_id] (the install id), [param engine_version_text] and the
## UTC time [param unix_seconds], byte for byte as Unity builds it: [code]api_key, event, distinct_id,
## timestamp[/code] (.NET round-trip format), then [code]properties[/code] with
## [code]$process_person_profile: false[/code], the strings [code]result, version, variant, source, channel,
## engine, engine_version[/code], [code]bytes[/code] and [code]duration_s[/code] (seconds rounded to 0.1, half to
## even, in .NET's shortest form).
static func build_body(info: Info, distinct_id: String, engine_version_text: String, unix_seconds: float) -> String:
	var parts := _event_head(EVENT_NAME, distinct_id, unix_seconds)
	var props := [
		["result", info.result],
		["version", info.version],
		["variant", info.variant],
		["source", info.source],
		["channel", info.channel],
		["engine", ENGINE],
		["engine_version", engine_version_text],
	]
	for pair: Array in props:
		parts.append("," + quote(str(pair[0])) + ":" + quote(str(pair[1])))
	parts.append(",\"bytes\":" + str(info.bytes))
	parts.append(",\"duration_s\":" + format_seconds(info.seconds))
	parts.append("}}")
	return "".join(parts)


## The JSON body of the survey answer [param source_id] for [param distinct_id] (the install id),
## [param plugin_version] (the client version the Welcome window's version pill shows), [param engine_version_text]
## and the UTC time [param unix_seconds]: [code]api_key, event, distinct_id, timestamp[/code] as in
## [method build_body], then [code]properties[/code] with [code]$process_person_profile: false[/code] and the
## strings [code]source, plugin_version, engine, engine_version[/code].
static func build_survey_body(source_id: String, distinct_id: String, plugin_version: String,
		engine_version_text: String, unix_seconds: float) -> String:
	var parts := _event_head(SURVEY_EVENT_NAME, distinct_id, unix_seconds)
	var props := [
		["source", source_id],
		["plugin_version", plugin_version],
		["engine", ENGINE],
		["engine_version", engine_version_text],
	]
	for pair: Array in props:
		parts.append("," + quote(str(pair[0])) + ":" + quote(str(pair[1])))
	parts.append("}}")
	return "".join(parts)


# The start of an event body, up to and including "$process_person_profile":false inside the open properties.
static func _event_head(event_name: String, distinct_id: String, unix_seconds: float) -> PackedStringArray:
	var parts := PackedStringArray()
	parts.append("{\"api_key\":" + quote(PROJECT_KEY))
	parts.append(",\"event\":" + quote(event_name))
	parts.append(",\"distinct_id\":" + quote(distinct_id))
	parts.append(",\"timestamp\":" + quote(Licence.utc_iso(unix_seconds)))
	parts.append(",\"properties\":{\"$process_person_profile\":false")
	return parts


## [param seconds] as .NET writes [code]Math.Round(seconds, 1)[/code] with the invariant culture: half to even,
## no trailing [code].0[/code] ([code]12.34[/code] gives [code]12.3[/code], [code]3.0[/code] gives [code]3[/code]).
## NaN and infinities give [code]0[/code].
static func format_seconds(seconds: float) -> String:
	if is_nan(seconds) or is_inf(seconds):
		return "0"
	var tenths := _round_half_even(seconds * 10.0)
	var negative := tenths < 0
	var magnitude := absi(tenths)
	@warning_ignore("integer_division")
	var text := str(magnitude / 10)
	if magnitude % 10 != 0:
		text += "." + str(magnitude % 10)
	return ("-" + text) if negative and magnitude != 0 else text


## [param value] as a JSON string the way Unity's [code]Quote[/code] writes it: [code]"[/code], [code]\[/code],
## newline, carriage return and tab escaped, other control characters as [code]\u00XX[/code], everything else
## as is.
static func quote(value: String) -> String:
	var out := PackedStringArray(["\""])
	for i in value.length():
		var c := value.unicode_at(i)
		match c:
			0x22:
				out.append("\\\"")
			0x5C:
				out.append("\\\\")
			0x0A:
				out.append("\\n")
			0x0D:
				out.append("\\r")
			0x09:
				out.append("\\t")
			_:
				if c < 0x20:
					out.append("\\u%04x" % c)
				else:
					out.append(value.substr(i, 1))
	out.append("\"")
	return "".join(out)


# Hands [param body] to the debug sender, else POSTs it when the network is allowed; never reports an error.
static func _deliver(body: String) -> void:
	if debug_sender.is_valid():
		debug_sender.call(body)
		return
	if not Installer.network_ready():
		return
	_post(body)


# One POST, never awaited by the caller; any failure is dropped.
static func _post(body: String) -> void:
	await Installer.http({
		"url": ENDPOINT,
		"method": HTTPClient.METHOD_POST,
		"headers": PackedStringArray([
			"Content-Type: application/json; charset=utf-8",
			"User-Agent: " + Installer.user_agent(),
		]),
		"body": body,
		"max_redirects": 0,
		"timeout": TIMEOUT_SEC,
	}, null, host)


static func _round_half_even(value: float) -> int:
	var lower := floorf(value)
	var fraction := value - lower
	var result := int(lower)
	if fraction > 0.5 or (fraction == 0.5 and result % 2 != 0):
		result += 1
	return result
