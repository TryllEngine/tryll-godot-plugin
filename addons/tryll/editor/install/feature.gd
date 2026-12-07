# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]install[/code]: the licence, the licence gate, docs-URL pinning, the logs folder menu item
## and the install network scripts.
##
## Set up by [code]plugin.gd[/code] right after [code]core[/code] (design 7.1). [method setup]:
## [br]- publishes the service [code]licence[/code] ([code]tryll_licence.gd[/code]: text, acceptance, Accept,
## Withdraw, signal [code]changed[/code]);
## [br]- installs the licence gate ([code]tryll_licence_gate.gd[/code]) on
## [code]TryllServerLauncher.editor_launch_block_reason[/code]; a blocked start opens the Welcome window
## ([code]welcome[/code]) once, when the Welcome feature exists and the editor is not headless;
## [br]- sets the link chip's [code]url_transform[/code] ([code]editor/ui/tryll_link.gd[/code]) to the docs-URL
## pinning of [code]tryll_version_lookup.gd[/code], so every link the tools open or show is pinned in a
## development checkout;
## [br]- registers the menu item [code]logs[/code] ([code]Open Logs Folder[/code], [code]tryll_logs_folder.gd[/code]);
## [br]- loads the network scripts of package E-install-net when their files exist and publishes each under its
## service name ([constant NET_SCRIPTS]). A script that declares an instance method [code]setup(ctx)[/code] is
## instantiated (its [code]_init[/code] takes no required arguments), set up and published as that instance;
## its optional [code]teardown(ctx)[/code] runs on [method teardown] (an installer cancels a running install
## there). A script without [code]setup[/code] is published as the [Script] itself, for its static functions.
## A net script with [code]setup(ctx)[/code] should extend [RefCounted]: it creates the nodes it needs (for
## example [HTTPRequest]) under [code]ctx.plugin[/code] in [code]setup[/code] and frees them in
## [code]teardown[/code]. The feature never adds an instance to the scene tree; an instance that is a [Node] or a
## plain [Object] is freed by the feature after its [code]teardown[/code].
## [br][br]
## Both hooks are static variables of other scripts ([code]TryllServerLauncher[/code] and the link chip). When
## one of those scripts is reloaded while the editor is open (an edit, or an addon updated in place), Godot puts
## its static variables back to their defaults. Unity's [code][InitializeOnLoad][/code] sets the hook again after
## every domain reload; here [method restore_lost_hooks] runs every frame while the feature is set up and puts a
## lost hook back. A hook another owner set is never overwritten: only an empty hook is restored.
## [br][br]
## The pin, server info, version lookup and community links are plain scripts other features preload directly.

const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")
const LicenceGate := preload("res://addons/tryll/editor/install/tryll_licence_gate.gd")
const LogsFolder := preload("res://addons/tryll/editor/install/tryll_logs_folder.gd")
const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")
const Link := preload("res://addons/tryll/editor/ui/tryll_link.gd")

## Service name of the licence.
const LICENCE_SERVICE := "licence"
## Window id of the Welcome window (package E-welcome).
const WELCOME_ID := "welcome"
## Feature script of the Welcome window; the gate opens the window only when it exists.
const WELCOME_FEATURE_PATH := "res://addons/tryll/editor/welcome/feature.gd"
## The install network scripts (package E-install-net): service name -> script path, loaded when present.
const NET_SCRIPTS := {
	"installer": "res://addons/tryll/editor/install/tryll_server_installer.gd",
	"update_check": "res://addons/tryll/editor/install/tryll_update_check.gd",
	"install_telemetry": "res://addons/tryll/editor/install/tryll_install_telemetry.gd",
}

## Test seam: when not empty, replaces [constant NET_SCRIPTS] (service name -> script path).
static var debug_net_scripts: Dictionary = {}

var _ctx: RefCounted = null
var _licence: RefCounted = null
var _gate: RefCounted = null
var _url_transform: Callable = Callable()
var _headless: bool = false
var _heal: Callable = Callable()       # restore_lost_hooks, connected to SceneTree.process_frame
var _net_services: Dictionary = {}     # service name -> published Object


## Publishes the services, installs the gate and the docs pinning, and adds the logs menu item.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_licence = Licence.new()
	ctx.call(&"set_service", LICENCE_SERVICE, _licence)

	_headless = bool(ctx.call(&"is_headless"))
	_gate = LicenceGate.new()
	_gate.call(&"install", Callable(self, &"_open_welcome"), _headless)

	_url_transform = Callable(self, &"_pin_docs_url")
	Link.url_transform = _url_transform

	_heal = Callable(self, &"restore_lost_hooks")
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_heal):
		tree.process_frame.connect(_heal)

	ctx.call(&"register_menu_item", LogsFolder.MENU_ID, LogsFolder.MENU_LABEL, Callable(self, &"_open_logs"))
	_load_net_scripts(ctx)


## Removes everything [method setup] added, in reverse order.
func teardown(ctx: RefCounted) -> void:
	if _heal.is_valid():
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.process_frame.is_connected(_heal):
			tree.process_frame.disconnect(_heal)
	_heal = Callable()
	_unload_net_scripts(ctx)
	if ctx.has_method(&"unregister_menu_item"):
		ctx.call(&"unregister_menu_item", LogsFolder.MENU_ID)
	if Link.url_transform == _url_transform:
		Link.url_transform = Callable()
	_url_transform = Callable()
	if _gate != null:
		_gate.call(&"uninstall")
	_gate = null
	if _licence != null and is_same(ctx.call(&"get_service", LICENCE_SERVICE), _licence):
		ctx.call(&"set_service", LICENCE_SERVICE, null)
	_licence = null
	_ctx = null


## The licence service this feature published, or [code]null[/code] before [method setup].
func get_licence() -> RefCounted:
	return _licence


## The licence gate this feature installed, or [code]null[/code] before [method setup].
func get_gate() -> RefCounted:
	return _gate


## Puts back a hook that a script reload emptied: the licence gate on
## [code]TryllServerLauncher.editor_launch_block_reason[/code] and the docs-URL pinning on the link chip's
## [code]url_transform[/code]. Only an empty hook is restored, so a hook another owner set stays. Runs every frame
## while the feature is set up (two Callable checks); does nothing before [method setup] or after
## [method teardown]. Returns true when it restored a hook.
func restore_lost_hooks() -> bool:
	var restored := false
	if _gate != null and not TryllServerLauncher.editor_launch_block_reason.is_valid():
		_gate.call(&"install", Callable(self, &"_open_welcome"), _headless)
		restored = true
	if _url_transform.is_valid() and not Link.url_transform.is_valid():
		Link.url_transform = _url_transform
		restored = true
	return restored


func _load_net_scripts(ctx: RefCounted) -> void:
	var scripts: Dictionary = debug_net_scripts if not debug_net_scripts.is_empty() else NET_SCRIPTS
	for service_name: String in scripts:
		var path := str(scripts[service_name])
		if not ResourceLoader.exists(path):
			continue
		var script := load(path) as Script
		if script == null:
			TryllLog.warning("The install script '%s' did not load." % path)
			continue
		var published: Object = script
		if _declares_method(script, "setup") and script.can_instantiate():
			var instance: Object = script.new()
			instance.call(&"setup", ctx)
			published = instance
		_net_services[service_name] = published
		ctx.call(&"set_service", service_name, published)


func _unload_net_scripts(ctx: RefCounted) -> void:
	var names: Array = _net_services.keys()
	names.reverse()
	for service_name: String in names:
		var published: Object = _net_services[service_name]
		if published != null and is_instance_valid(published) and not published is Script \
				and published.has_method(&"teardown"):
			published.call(&"teardown", ctx)
		if is_same(ctx.call(&"get_service", service_name), published):
			ctx.call(&"set_service", service_name, null)
		_free_instance(published)
	_net_services.clear()


# Frees a published net-script instance that reference counting does not free: a Node is queued for deletion
# (it also leaves its parent then), a plain Object is freed at once. Scripts and RefCounted instances are left to
# reference counting; an instance its own teardown already freed or queued is skipped.
static func _free_instance(published: Object) -> void:
	if published == null or not is_instance_valid(published) or published is Script or published is RefCounted:
		return
	if published is Node:
		var node := published as Node
		if not node.is_queued_for_deletion():
			node.queue_free()
	else:
		published.free()


static func _declares_method(script: Script, method: String) -> bool:
	for entry: Dictionary in script.get_script_method_list():
		if str(entry.get("name", "")) == method and (int(entry.get("flags", 0)) & METHOD_FLAG_STATIC) == 0:
			return true
	return false


func _open_logs() -> void:
	LogsFolder.open()


func _pin_docs_url(url: String) -> String:
	return VersionLookup.pin_docs_url(url)


func _open_welcome() -> void:
	if _ctx == null or not ResourceLoader.exists(WELCOME_FEATURE_PATH):
		return
	_ctx.call(&"open", WELCOME_ID)
