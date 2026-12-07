# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]turn_inspector[/code]: publishes the Turn Inspector factory service.
##
## The service [code]turn_inspector[/code] is an instance of [code]turn_inspection.gd[/code]. Chat, the Agent Log and
## the Dialog Lab reach it through [code]ctx.get_service("turn_inspector")[/code] (and must accept [code]null[/code]):
## [code]empty(hint)[/code], [code]from_chat_turn(...)[/code] and [code]from_lab(...)[/code] build inspections, and
## [code]new_view()[/code] creates the shared view control that draws them. The feature owns no dock or menu item.

const TurnInspection := preload("res://addons/tryll/editor/turn_inspector/turn_inspection.gd")

## Service name of the factory.
const SERVICE := "turn_inspector"

var _factory: RefCounted = null


## Publishes the factory service.
func setup(ctx: RefCounted) -> void:
	_factory = TurnInspection.new()
	ctx.call(&"set_service", SERVICE, _factory)


## Removes the service when it is still the one this feature published.
func teardown(ctx: RefCounted) -> void:
	if _factory != null and is_same(ctx.call(&"get_service", SERVICE), _factory):
		ctx.call(&"set_service", SERVICE, null)
	_factory = null
