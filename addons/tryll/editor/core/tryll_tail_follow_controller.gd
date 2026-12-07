# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Follow-tail state machine of streaming lists (Chat, Agent Log), spec 04 section 15.
##
## Port of Unity's [code]TryllTailFollowController.cs[/code]. It decides only; the host adapter
## [code]editor/ui/tryll_tail_follow.gd[/code] measures the scroll position and scrolls. The threshold is
## the contract's [code]FOLLOW_TAIL_THRESHOLD[/code] (24 px).

## [code]FOLLOWING[/code]: appends scroll to the end. [code]SUSPENDED[/code]: the user scrolled up; appends leave the view alone.
enum FollowState { FOLLOWING, SUSPENDED }

## Current state; a new controller follows.
var state: FollowState = FollowState.FOLLOWING


## The user moved the view: follow again when they are within [param threshold] of the bottom, else
## suspend. Always returns false (never asks for a programmatic scroll; the user is already moving the view).
func on_user_scroll(distance_from_bottom: float, threshold: float) -> bool:
	state = FollowState.FOLLOWING if distance_from_bottom <= threshold else FollowState.SUSPENDED
	return false


## Content was appended. True (scroll to the end) only while following, so an append never yanks a
## suspended view back to the tail.
func on_append() -> bool:
	return state == FollowState.FOLLOWING


## A new stream started (the user sent, or switched agent): follow again.
func reset_following() -> void:
	state = FollowState.FOLLOWING


## True while following.
func is_following() -> bool:
	return state == FollowState.FOLLOWING
