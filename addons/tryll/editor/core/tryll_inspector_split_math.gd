# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Pure clamp / collapse / persist policy of the two-pane splits (spec 04 section 14).
##
## Port of Unity's [code]TryllInspectorSplitMath.cs[/code]. The widget
## [code]editor/ui/tryll_inspector_split.gd[/code] applies it with [constant DEFAULT_HANDLE_WIDTH]. All widths
## are unscaled pixels.

## Width the fixed pane gets while collapsed.
const COLLAPSE_WIDTH := 0.0
## Width of the drag handle between the panes.
const DEFAULT_HANDLE_WIDTH := 5.0


## The fixed pane's width for [param stored], kept between [param fixed_min] and what leaves the flex pane
## its [param flex_min] in [param outer_width]. An unknown outer width ([code]<= 0[/code], before the first
## layout) returns [param stored] unchanged.
static func clamp_fixed_pane(outer_width: float, stored: float, fixed_min: float, flex_min: float, handle_width: float) -> float:
	if outer_width <= 0.0:
		return stored
	var max_width := maxf(fixed_min, outer_width - flex_min - handle_width)
	return clampf(stored, fixed_min, max_width)


## True when [param width] may be saved: a collapsed or sub-minimum width is never persisted.
static func should_persist_width(width: float, fixed_min: float) -> bool:
	return width >= fixed_min


## Width of the fixed pane when the split is built: the stored width when one was saved
## ([code]> 0[/code]), else [param default_width], and never below [param fixed_min].
static func initial_fixed_width(stored: float, default_width: float, fixed_min: float) -> float:
	return maxf(fixed_min, stored if stored > 0.0 else default_width)


## Minimum width of the whole split: both pane minimums and the handle while the fixed pane is
## visible, only the flex pane's minimum while it is collapsed.
static func split_min_width(visible: bool, primary_min: float, secondary_min: float, flex_min: float, handle_width: float) -> float:
	return primary_min + secondary_min + handle_width if visible else flex_min
