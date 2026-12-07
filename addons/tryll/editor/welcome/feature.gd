# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]welcome[/code]: the Welcome and Help & Community windows, the Welcome
## auto-open at startup, and the Developer menu.
##
## Set up by [code]plugin.gd[/code] after [code]core[/code], [code]install[/code] and [code]session[/code]
## (design 7.1, 7.3). [method setup]:
## [br]- registers the windows [code]welcome[/code] ([code]Welcome to Tryll[/code], min 500x560, first open
## 560x760) and [code]help[/code] ([code]Help & Community[/code], min 460x480, first open 540x700);
## [br]- adds the menu items [code]welcome[/code] ("Welcome") and [code]help[/code] ("Help & Community"). Opening
## the Welcome window from the menu first makes sure the project settings exist, as Unity does;
## [br]- publishes itself as the service [code]welcome[/code]: [method open_welcome] and
## [method open_if_server_missing] (for a failed server launch: a released addon without its server opens the
## Welcome window, so the fix is one click away);
## [br]- schedules the once-per-session startup check ([code]tryll_welcome_startup.gd[/code]) one call later, never
## headless;
## [br]- sets up the Developer menu ([code]editor/developer/tryll_developer_menu.gd[/code]) when that folder exists.
## Releases drop the folder, so they have neither the menu nor anything that sets the developer launch mode.
## [br][br]
## The licence gate of [code]install/feature.gd[/code] opens the Welcome window with
## [code]ctx.open("welcome")[/code] when a server start is blocked.

const WelcomeWindow := preload("res://addons/tryll/editor/welcome/tryll_welcome_window.gd")
const HelpWindow := preload("res://addons/tryll/editor/welcome/tryll_help_window.gd")
const Startup := preload("res://addons/tryll/editor/welcome/tryll_welcome_startup.gd")
const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")

## Service name of this feature.
const SERVICE := "welcome"
## Menu label of the Welcome window (Unity [code]Window/Tryll/Welcome[/code]).
const WELCOME_MENU_LABEL := "Welcome"
## The Developer menu script; loaded only when it exists (it is excluded from releases).
const DEVELOPER_MENU_PATH := "res://addons/tryll/editor/developer/tryll_developer_menu.gd"

var _ctx: RefCounted = null
var _headless: bool = false
var _developer: Object = null


## Registers the windows, menu items and service, sets up the Developer menu and schedules the startup check.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_headless = bool(ctx.call(&"is_headless"))
	ctx.call(&"register_window", WelcomeWindow.WINDOW_ID, WelcomeWindow.TITLE, WelcomeWindow.MIN_SIZE, WelcomeWindow.INITIAL_SIZE, Callable(self, &"_make_welcome"))
	ctx.call(&"register_window", HelpWindow.WINDOW_ID, HelpWindow.TITLE, HelpWindow.MIN_SIZE, HelpWindow.INITIAL_SIZE, Callable(self, &"_make_help"), HelpWindow.MENU_LABEL)
	ctx.call(&"register_menu_item", WelcomeWindow.WINDOW_ID, WELCOME_MENU_LABEL, Callable(self, &"open_welcome"))
	ctx.call(&"set_service", SERVICE, self)
	_setup_developer_menu(ctx)
	if not _headless:
		_run_startup.call_deferred()


## Tears down the Developer menu and removes the service and the Welcome menu item. The windows are removed by
## the context's [code]dispose()[/code].
func teardown(ctx: RefCounted) -> void:
	if _developer != null and is_instance_valid(_developer) and _developer.has_method(&"teardown"):
		_developer.call(&"teardown", ctx)
	_developer = null
	if is_same(ctx.call(&"get_service", SERVICE), self):
		ctx.call(&"set_service", SERVICE, null)
	if ctx.has_method(&"unregister_menu_item"):
		ctx.call(&"unregister_menu_item", WelcomeWindow.WINDOW_ID)
	_ctx = null


## Opens the Welcome window (menu entry): first makes sure the project settings exist.
func open_welcome() -> void:
	if _ctx == null:
		return
	Startup.ensure_project_settings(_headless)
	_ctx.call(&"open", WelcomeWindow.WINDOW_ID)


## Called after a failed server launch: opens the Welcome window when the addon names a server build that is not
## installed. Never headless. Returns true when it opened the window.
func open_if_server_missing() -> bool:
	if _ctx == null or _headless:
		return false
	if Installer.state(ServerPin.load_for_package() as ServerPin) != Installer.InstallState.NOT_INSTALLED:
		return false
	open_welcome()
	return true


## The Developer menu object, or null when the developer folder does not exist.
func get_developer_menu() -> Object:
	return _developer


func _setup_developer_menu(ctx: RefCounted) -> void:
	if not ResourceLoader.exists(DEVELOPER_MENU_PATH):
		return
	var script := load(DEVELOPER_MENU_PATH) as Script
	if script == null or not script.can_instantiate():
		TryllLog.warning("The Tryll Developer menu script did not load.")
		return
	_developer = script.new()
	if _developer.has_method(&"setup"):
		_developer.call(&"setup", ctx)


func _run_startup() -> void:
	if _ctx == null:
		return
	Startup.maybe_open(Callable(self, &"open_welcome"), _headless)


func _make_welcome() -> Control:
	return WelcomeWindow.new().setup(_ctx)


func _make_help() -> Control:
	return HelpWindow.new().setup(_ctx)
