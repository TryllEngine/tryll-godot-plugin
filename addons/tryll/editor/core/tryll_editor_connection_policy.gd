# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Wait-versus-fail and lease rules of docks that use the shared editor connection (spec 04 section 11).
##
## Port of Unity's [code]TryllEditorConnectionPolicy.cs[/code]: pure functions, so tests lock the contract
## without driving docks. GDScript has no [code]ref[/code] parameters, so [method acquire_once] returns the
## new lease flag instead of writing it.


## A transient disconnect while the owner is still starting is not terminal while it has connect
## retries left.
static func should_wait_for_owner_retry(is_starting: bool, retries_remaining: bool) -> bool:
	return is_starting and retries_remaining


## Acquires the shared connection exactly once per dock lease: calls [code]client.acquire_connection()[/code]
## when [param client] is valid and [param acquired] is false. Returns the new value of the lease flag
## (true after an acquire, else [param acquired] unchanged).
static func acquire_once(client: Object, acquired: bool) -> bool:
	if client == null or not is_instance_valid(client) or acquired:
		return acquired
	if client.has_method(&"acquire_connection"):
		client.call(&"acquire_connection")
		return true
	return acquired


## A dock that already holds the shared connection must not bind or acquire again.
static func should_bind_and_acquire(already_acquired: bool) -> bool:
	return not already_acquired


## Retry a failed local list or refresh only while the dock holds the lease and the owner session is ready.
static func should_retry_local_work(already_acquired: bool, session_ready: bool) -> bool:
	return already_acquired and session_ready
