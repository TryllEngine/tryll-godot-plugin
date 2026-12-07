# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Finds the newest release of the addon's releases repo, and keeps the Help & Community window's update row.
##
## Port of Unity's [code]TryllUpdateCheck[/code] (spec 04 24.5, spec 05 5.4) plus the update logic of
## [code]TryllHelpWindow[/code]. [method latest_version] does not use the GitHub REST API (60 anonymous calls an
## hour per address): it sends [code]HEAD <repo>/releases/latest[/code] without following redirects (10 s timeout,
## User-Agent [code]TryllGodot/<version>[/code]); GitHub answers with a redirect to
## [code].../releases/tag/vX.Y.Z[/code], and [method parse_location] reads the version from that
## [code]Location[/code]. Any failure gives [code]""[/code]. The request carries no data about the person or the
## project. The version comparison is [code]tryll_version_lookup.gd[/code] [code]is_newer[/code].
## [br][br]
## As the editor service [code]update_check[/code] (published by [code]install/feature.gd[/code]), an instance holds
## the check state of the Help window: the releases repo ([code]tryll_community_links.gd[/code]
## [code]resolve_releases_repo[/code] of the addon's pin), whether a check runs or failed, and the newest version,
## cached for the editor session under the Unity key [constant SESSION_KEY]. [method get_state],
## [method status_text] and the [code]*_visible[/code] functions give what the window shows; [signal changed] fires
## when any of it changes.
## [br][br]
## Network: with env [code]TRYLL_GODOT_NO_NETWORK=1[/code] [method latest_version] returns [code]""[/code] at once
## (the "offline" result: a failed check) and creates no [HTTPRequest]. Tests inject responses through
## [code]tryll_server_installer.gd[/code] [code]debug_transport[/code], or replace the whole lookup with
## [member debug_latest_override]. No editor classes.

const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")
const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")
const Links := preload("res://addons/tryll/editor/install/tryll_community_links.gd")
const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")
const Ui := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## Emitted when the state, the newest version or the repo changed.
signal changed

## What the update row of the Help window shows ([method get_state]).
enum State {
	## No releases repo is known (no pin, or a download host that is not a GitHub release).
	UNAVAILABLE,
	## A repo is known but no check has finished in this editor session.
	IDLE,
	## A check is running.
	CHECKING,
	## The last check failed (offline, no redirect, unreadable tag).
	FAILED,
	## A newer release than this addon exists.
	UPDATE_AVAILABLE,
	## This addon is the newest release.
	UP_TO_DATE,
}

## Editor-session key of the newest version (Unity's SessionState key).
const SESSION_KEY := "Tryll.Help.LatestVersion"
## Timeout of the HEAD request, in seconds.
const TIMEOUT_SEC := 10.0

## Test seam: when valid, replaces [method latest_version] in [method check]: [code]func(repo: String) -> String[/code]
## (may await; [code]""[/code] = failed).
static var debug_latest_override: Callable = Callable()

## The node the request runs under ([code]ctx.plugin[/code] after [method setup]); the tree root when null.
var host: Node = null

var _repo: String = ""
var _checking: bool = false
var _failed: bool = false
var _cancel: Installer.CancelToken = null

static var _tag_in_location: RegEx = null


## Editor service setup: requests run under [code]ctx.plugin[/code], and the repo comes from the addon's pin.
func setup(ctx: RefCounted) -> void:
	var plugin: Variant = ctx.get(&"plugin") if ctx != null else null
	host = plugin as Node if plugin is Node else null
	_repo = Links.resolve_releases_repo(ServerPin.load_for_package())


## Editor service teardown: stops a running check (its result is dropped).
func teardown(_ctx: RefCounted) -> void:
	if _cancel != null:
		_cancel.request()
	host = null


# -- Lookup -------------------------------------------------------------------


## The newest released version of [param repo_url] (without a leading [code]v[/code]), or [code]""[/code] on any
## failure (no repo, offline, no redirect, a [code]Location[/code] without a release tag). Awaitable.
## [param cancel_token] (a [code]tryll_server_installer.gd[/code] CancelToken) stops the request.
static func latest_version(repo_url: String, request_host: Node = null, cancel_token: Installer.CancelToken = null) -> String:
	if repo_url.is_empty() or not Installer.network_ready():
		return ""
	var response: Dictionary = await Installer.http({
		"url": latest_url(repo_url),
		"method": HTTPClient.METHOD_HEAD,
		"headers": PackedStringArray(["User-Agent: " + Installer.user_agent()]),
		"max_redirects": 0,
		"timeout": TIMEOUT_SEC,
	}, cancel_token, request_host)
	if bool(response["cancelled"]) or bool(response["offline"]):
		return ""
	return parse_location(Installer.header_value(response["headers"], "Location"))


## [code]<repo>/releases/latest[/code], with the repo's trailing slashes removed.
static func latest_url(repo_url: String) -> String:
	return repo_url.rstrip("/") + "/releases/latest"


## The version in a release redirect ([code].../releases/tag/v0.9.1[/code] gives [code]0.9.1[/code]), or
## [code]""[/code] when [param location] is not one.
static func parse_location(location: String) -> String:
	if location.is_empty():
		return ""
	if _tag_in_location == null:
		_tag_in_location = RegEx.create_from_string("/releases/tag/v?(?<version>[0-9][0-9A-Za-z.\\-+]*)$")
	var found := _tag_in_location.search(location)
	return found.get_string("version") if found != null else ""


## True when [param candidate] is a newer release than [param current] ([code]tryll_version_lookup.gd[/code]).
static func is_newer(candidate: String, current: String) -> bool:
	return VersionLookup.is_newer(candidate, current)


# -- Help window state --------------------------------------------------------


## The releases repo the check uses ([code]""[/code] = none).
func get_repo() -> String:
	return _repo


## Sets the releases repo (the Help window and tests); clears the cached newest version, as Unity's
## [code]DebugSetRepoForTests[/code] does. Emits [signal changed].
func set_repo(repo_url: String) -> void:
	_repo = repo_url
	_failed = false
	Prefs.session_set(SESSION_KEY, null)
	changed.emit()


## The newest version found in this editor session, or [code]""[/code].
func get_latest() -> String:
	return str(Prefs.session_get(SESSION_KEY, ""))


## True while [method check] runs.
func is_checking() -> bool:
	return _checking


## True when the last [method check] failed.
func has_failed() -> bool:
	return _failed


## The row state for this addon's version [param current] (default [code]TryllVersion.VERSION[/code], as Unity).
func get_state(current: String = TryllVersion.VERSION) -> State:
	if _repo.is_empty():
		return State.UNAVAILABLE
	if _checking:
		return State.CHECKING
	if _failed:
		return State.FAILED
	var latest := get_latest()
	if not latest.is_empty() and is_newer(latest, current):
		return State.UPDATE_AVAILABLE
	if not latest.is_empty():
		return State.UP_TO_DATE
	return State.IDLE


## The status text of the update row (Unity's Help window strings; [code]""[/code] before the first check).
func status_text(current: String = TryllVersion.VERSION) -> String:
	match get_state(current):
		State.UNAVAILABLE:
			return Ui.HELP_UPDATES_UNAVAILABLE
		State.CHECKING:
			return Ui.HELP_CHECKING
		State.FAILED:
			return Ui.HELP_UPDATE_FAILED
		State.UPDATE_AVAILABLE:
			return Ui.HELP_UPDATE_AVAILABLE.replace("{version}", get_latest())
		State.UP_TO_DATE:
			return Ui.HELP_UP_TO_DATE
	return ""


## True when the "Check for updates" button shows (a repo is known).
func check_visible() -> bool:
	return not _repo.is_empty()


## True when the "Check for updates" button is enabled (no check running).
func check_enabled() -> bool:
	return not _checking


## True when the "View release" button shows: a newer release was found by a check that did not fail.
func view_release_visible(current: String = TryllVersion.VERSION) -> bool:
	return get_state(current) == State.UPDATE_AVAILABLE


## The page "View release" opens: [code]<repo>/releases/latest[/code].
func release_url() -> String:
	return latest_url(_repo)


## True when the Help window should check on open: a repo is known, nothing was found in this session yet, and the
## editor is not headless (Unity skips batch mode).
func should_check_on_open(headless: bool) -> bool:
	return get_latest().is_empty() and not _repo.is_empty() and not headless


## Runs one check (Unity [code]CheckForUpdatesAsync[/code]): nothing when one runs or no repo is known; else the
## state goes to [constant State.CHECKING], then to the result. A found version is cached for the editor session.
## Awaitable; emits [signal changed] at the start and the end.
func check() -> void:
	if _checking or _repo.is_empty():
		return
	_checking = true
	_failed = false
	changed.emit()
	var token := Installer.CancelToken.new()
	_cancel = token
	var latest := ""
	if debug_latest_override.is_valid():
		var overridden: Variant = await debug_latest_override.call(_repo)
		latest = str(overridden) if overridden is String else ""
	else:
		latest = await latest_version(_repo, host, token)
	if _cancel == token:
		_cancel = null
	if token.is_requested():
		_checking = false
		return
	_checking = false
	_failed = latest.is_empty()
	if not latest.is_empty():
		Prefs.session_set(SESSION_KEY, latest)
	changed.emit()
