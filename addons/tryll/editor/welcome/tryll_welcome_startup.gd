# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Opens the Welcome window once per editor session when this project needs it.
##
## Port of Unity's [code]TryllWelcomeStartup[/code] (spec 04 section 23, spec 05 section 6). The window opens when:
## [br]- the addon version changed since the window last opened in this project (first install, or an update);
## [br]- setup is not finished (the current licence is not accepted, or a released addon without its server);
## [br]- the person ticked "Show this window at startup".
## [br][br]
## Never headless, so CI and command-line runs are unaffected. The decision runs once per editor session, not per
## script reload: the flag [constant SESSION_KEY] lives in the editor-session dictionary
## ([code]tryll_editor_prefs.gd[/code] [code]session_get[/code]), which survives script reloads. "Show this window at
## startup" and the last shown version are per user and project ([code]tryll_editor_prefs.gd[/code] project scope,
## feature [code]Welcome[/code], Unity's key names). No editor classes beyond the prefs helper.

const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")
const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")
const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")

## Editor-session flag: the startup check already ran in this editor session (Unity's SessionState key).
const SESSION_KEY := "Tryll.Welcome.CheckedThisSession"
## Prefs feature of the Welcome window (project-metadata section [code]tryll_welcome[/code]).
const PREFS_FEATURE := "Welcome"
## Key of the addon version the window last opened for in this project.
const LAST_SHOWN_VERSION_KEY := "LastShownVersion"
## Key of the "Show this window at startup" choice.
const SHOW_AT_STARTUP_KEY := "ShowAtStartup"
## Runtime settings script whose [code]define_all()[/code] registers the project settings.
const SETTINGS_SCRIPT := "res://addons/tryll/runtime/core/tryll_settings.gd"


## The per-project choice "Show this window at startup" (default false).
static func show_at_startup() -> bool:
	return bool(Prefs.project(PREFS_FEATURE, SHOW_AT_STARTUP_KEY, false))


## Saves the per-project choice "Show this window at startup".
static func set_show_at_startup(on: bool) -> void:
	Prefs.set_project(PREFS_FEATURE, SHOW_AT_STARTUP_KEY, on)


## The addon version the Welcome window last opened for in this project, or [code]""[/code].
static func last_shown_version() -> String:
	var stored: Variant = Prefs.project(PREFS_FEATURE, LAST_SHOWN_VERSION_KEY, "")
	return stored if stored is String else ""


## Saves the addon version the Welcome window last opened for.
static func set_last_shown_version(version: String) -> void:
	Prefs.set_project(PREFS_FEATURE, LAST_SHOWN_VERSION_KEY, version)


## The addon version the startup rule compares ([code]TryllVersion.VERSION[/code], as Unity's
## [code]TryllVersion.Version[/code]).
static func plugin_version() -> String:
	return TryllVersion.VERSION


## The rule: open when [param version_changed] or [param show_at_startup_on], else when the licence is not
## accepted, else when [param server_state] (a [code]tryll_server_installer.gd[/code] InstallState) is
## NOT_INSTALLED.
static func should_open(version_changed: bool, licence_accepted: bool, server_state: int, show_at_startup_on: bool) -> bool:
	if version_changed or show_at_startup_on:
		return true
	if not licence_accepted:
		return true
	return server_state == Installer.InstallState.NOT_INSTALLED


## Makes sure the Tryll project settings exist before a Tryll window shows: registers every
## [code]tryll/*[/code] key with its default ([code]TryllSettings.define_all()[/code]). Godot keeps settings in
## [code]project.godot[/code], so nothing is created or saved. Does nothing when [param headless] (Unity skips
## batch mode). Returns true when the settings were registered.
static func ensure_project_settings(headless: bool) -> bool:
	if headless or not ResourceLoader.exists(SETTINGS_SCRIPT):
		return false
	var script := load(SETTINGS_SCRIPT) as Script
	if script == null:
		return false
	for method: Dictionary in script.get_script_method_list():
		if str(method.get("name", "")) == "define_all":
			script.call(&"define_all")
			return true
	return false


## The startup check (Unity [code]MaybeOpen[/code]): once per editor session and never when [param headless],
## ensures the project settings, evaluates [method should_open] for this project and, when it says so, stores the
## addon version as the last shown one and calls [param open_welcome] ([code]func()[/code]). Returns true when it
## opened the window.
static func maybe_open(open_welcome: Callable, headless: bool) -> bool:
	if headless:
		return false
	if bool(Prefs.session_get(SESSION_KEY, false)):
		return false
	Prefs.session_set(SESSION_KEY, true)
	ensure_project_settings(headless)
	var open := should_open(
		last_shown_version() != plugin_version(),
		Licence.is_accepted(),
		Installer.state(ServerPin.load_for_package() as ServerPin),
		show_at_startup())
	if not open:
		return false
	set_last_shown_version(plugin_version())
	if open_welcome.is_valid():
		open_welcome.call()
	return true
