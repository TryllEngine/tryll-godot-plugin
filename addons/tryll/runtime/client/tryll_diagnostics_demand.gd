# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllDiagnosticsDemand
extends RefCounted
## Counted demand for agent diagnostics on one client.
##
## While at least one lease is held, every agent the client creates is created with
## [code]enable_diagnostics = true[/code], whatever the caller asked for. The Agent Log and the Chat hold a lease
## while they capture, so the turns they show carry the server's route and timing data.
## [br][br]
## [codeblock]
## var demand: TryllDiagnosticsDemand = TryllClientNode.get_instance().diagnostics_demand
## var token := demand.acquire()
## # ... agents created now report diagnostics ...
## demand.release(token)
## [/codeblock]
## Releasing a token twice, or a token this demand never gave out, does nothing.

var _leases: Dictionary = {}
var _next_token: int = 1


## Takes a lease and returns its token (never 0). Keep it and pass it to [method release].
func acquire() -> int:
	var token := _next_token
	_next_token += 1
	_leases[token] = true
	return token


## Gives back the lease of [param token]. A second release of the same token, or an unknown token, is ignored.
func release(token: int) -> void:
	_leases.erase(token)


## True while at least one lease is held.
func is_active() -> bool:
	return not _leases.is_empty()


## Number of leases held now.
func lease_count() -> int:
	return _leases.size()
