# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllTextEditorHooks
extends RefCounted
## Slots that let runtime text providers reach editor tools without referencing editor classes.
##
## The editor registers the real "open this Text ID" action in [member open]; runtime providers call
## [method request_open], so they never reference an editor-only class. The revision counter goes up when
## text data may have changed (a JSON file or translation was imported, a provider was edited, undo or
## redo); caches compare [method get_revision] with the value they stored to drop old text. The counter
## stays [code]0[/code] in an exported game, where nothing bumps it.

## The editor's open action, [code]func(provider: Object, table: String, id: String)[/code]. Empty until an
## editor tool sets it, and always empty in an exported game.
static var open: Callable = Callable()

static var _revision: int = 0


## Calls [member open] with [param provider], [param table] and [param id] when it is set. Returns
## [code]true[/code] when an open action ran.
static func request_open(provider: Object, table: String, id: String) -> bool:
	if not open.is_valid():
		return false
	open.call(provider, table, id)
	return true


## The current text revision. It only goes up.
static func get_revision() -> int:
	return _revision


## Marks cached text as old: the revision goes up by one.
static func bump_revision() -> void:
	_revision += 1
