# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends HSplitContainer
## The one two-pane split of the Tryll docks: one fixed-width pane, one that flexes (spec 05 section 0.6).
##
## Port of Unity's [code]TryllInspectorSplit.cs[/code] with the policy of
## [code]editor/core/tryll_inspector_split_math.gd[/code]. Docks never use a raw [HSplitContainer]. It owns:
## [br]- the fixed side ([constant FixedSide.SECOND] = inspector on the right, the default; [constant FixedSide.FIRST]
## for an outer filter-then-list split);
## [br]- the initial width: the stored width when one was saved, else the default, never below the minimum;
## [br]- persisting a dragged width through the setter only when it is at least the fixed pane's minimum;
## [br]- clamping the fixed pane on resize so the flex pane keeps its minimum;
## [br]- [method collapse] (snapshot the width, then hide the fixed pane so the flex pane takes everything)
## and [method restore]; a split built while its getter says hidden collapses after the first layout.
## [br][br]
## Widths, minimums and the stored width are unscaled pixels; the split multiplies by the editor scale.
## [codeblock]
## var split = TryllInspectorSplit.new().setup(list, inspector, TryllInspectorSplit.FixedSide.SECOND,
##     func(): return Contract.TIMELINE_MIN_WIDTH, func(): return Contract.INSPECTOR_MIN_WIDTH,
##     Contract.INSPECTOR_DEFAULT_WIDTH,
##     func(): return Prefs.project("Chat", "InspectorWidth", 0.0),
##     func(w): Prefs.set_project_width("Chat", "InspectorWidth", w, Contract.INSPECTOR_MIN_WIDTH),
##     func(): return inspector_visible)
## [/codeblock]

const SplitMath := preload("res://addons/tryll/editor/core/tryll_inspector_split_math.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Which pane keeps its width.
enum FixedSide { FIRST = 0, SECOND = 1 }

## Handle width used by the clamp (unscaled pixels).
const HANDLE_WIDTH := SplitMath.DEFAULT_HANDLE_WIDTH
## A measured width this far (screen pixels) from the wanted one is corrected after a layout pass.
const CORRECTION_TOLERANCE := 1.5

var _primary: Control
var _secondary: Control
var _fixed_side: FixedSide = FixedSide.SECOND
var _primary_min: Callable = Callable()
var _secondary_min: Callable = Callable()
var _get_width: Callable = Callable()
var _set_width: Callable = Callable()
var _get_visible: Callable = Callable()
var _last_good_width: float = 0.0
var _wanted_width: float = 0.0
var _offset_bias: float = 0.0
var _corrections_left: int = 0
var _suppress_persist: bool = false
var _drag_pending: bool = false
var _collapsed: bool = false
var _configured: bool = false
var _initial_collapse_pending: bool = false


## Builds the split. [param primary] is the left pane, [param secondary] the right one. The minimums and
## getters are [Callable]s (called each time, so they may change); [param primary_min] / [param secondary_min]
## may also be plain numbers. [param set_width] receives every width worth keeping (already at least the
## minimum). Returns the split for chaining.
func setup(primary: Control, secondary: Control, fixed_side: FixedSide, primary_min: Variant, secondary_min: Variant,
		default_fixed_width: float, get_width: Callable, set_width: Callable, get_visible: Callable) -> Control:
	_primary = primary
	_secondary = secondary
	_fixed_side = fixed_side
	_primary_min = _as_callable(primary_min)
	_secondary_min = _as_callable(secondary_min)
	_get_width = get_width
	_set_width = set_width
	_get_visible = get_visible
	add_child(primary)
	add_child(secondary)
	_fixed_pane().size_flags_horizontal = Control.SIZE_FILL
	_flex_pane().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var stored := _read_stored()
	var initial := SplitMath.initial_fixed_width(stored, default_fixed_width, _fixed_min())
	_last_good_width = initial
	_configured = true
	if not dragged.is_connected(_on_dragged):
		dragged.connect(_on_dragged)
	if not sort_children.is_connected(_on_sorted):
		sort_children.connect(_on_sorted)
	if not resized.is_connected(_on_resized):
		resized.connect(_on_resized)
	_apply_constraints(true)
	_apply_width(initial)
	if not _visible_wanted():
		_initial_collapse_pending = true
		if is_inside_tree():
			_apply_initial_collapse.call_deferred()
	return self


func _ready() -> void:
	if _initial_collapse_pending:
		_apply_initial_collapse.call_deferred()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Hides the fixed pane; the flex pane takes the whole width. The width before is kept (and saved when it
## is worth keeping) so [method restore] brings it back.
func collapse() -> void:
	if not _configured or _collapsed:
		return
	_snapshot_visible_width()
	_collapsed = true
	_suppress_persist = true
	_fixed_pane().visible = false
	_apply_constraints(false)


## Shows the fixed pane again at the last good width, clamped to the current size.
func restore() -> void:
	if not _configured:
		return
	_initial_collapse_pending = false
	if not _collapsed:
		return
	_collapsed = false
	_suppress_persist = true
	_fixed_pane().visible = true
	_apply_constraints(true)
	_apply_width(_clamped_stored_width())
	_end_suppress_later()


## True while the fixed pane is collapsed.
func is_collapsed() -> bool:
	return _collapsed


## The width the split wants for the fixed pane (unscaled pixels).
func get_fixed_width() -> float:
	return _wanted_width


## Sets the fixed pane's width (clamped), as if the user dragged it there, and persists it when it is
## worth keeping.
func set_fixed_width(width: float) -> void:
	if not _configured:
		return
	var clamped := SplitMath.clamp_fixed_pane(_outer_width(), width, _fixed_min(), _flex_min(), HANDLE_WIDTH)
	_apply_width(clamped)
	if SplitMath.should_persist_width(clamped, _fixed_min()):
		_remember(clamped)


## The fixed pane's laid-out width (unscaled pixels), 0 while collapsed.
func debug_measured_fixed_width() -> float:
	var pane := _fixed_pane()
	if pane == null or not pane.visible:
		return 0.0
	return pane.size.x / _scale()


## Moves the handle as a user drag to [param width] would (the split then clamps and persists as for a
## real drag).
func debug_drag_to_for_tests(width: float) -> void:
	split_offset = _offset_for(width)
	_on_dragged(split_offset)


# ── Internals ───────────────────────────────────────────────────────────────

func _apply_initial_collapse() -> void:
	if _initial_collapse_pending and not _visible_wanted():
		_initial_collapse_pending = false
		collapse()
	_initial_collapse_pending = false


func _on_dragged(_offset: int) -> void:
	_drag_pending = true


func _on_sorted() -> void:
	if not _configured or _collapsed:
		return
	var measured := debug_measured_fixed_width()
	if _drag_pending:
		_drag_pending = false
		var outer := _outer_width()
		var clamped := SplitMath.clamp_fixed_pane(outer, measured, _fixed_min(), _flex_min(), HANDLE_WIDTH)
		if absf(clamped - measured) * _scale() > CORRECTION_TOLERANCE:
			_apply_width(clamped)
		else:
			_wanted_width = measured
		if not _suppress_persist and SplitMath.should_persist_width(clamped, _fixed_min()):
			_remember(clamped)
		return
	if _outer_width() <= 0.0:
		return
	var delta_px := (measured - _wanted_width) * _scale()
	if absf(delta_px) > CORRECTION_TOLERANCE and _corrections_left > 0 and _is_comfortable(_wanted_width):
		# The engine laid the pane out at another width than asked: learn the difference and ask again.
		# Only away from the engine's own min-size limits, where a difference is a clamp, not an offset error.
		_corrections_left -= 1
		_offset_bias += delta_px if _fixed_side == FixedSide.SECOND else -delta_px
		split_offset = _offset_for(_wanted_width)


## True when [param width] is well inside what the engine allows (both panes above their minimum sizes
## with room for any handle thickness), so a measured difference means the offset model is off.
func _is_comfortable(width: float) -> bool:
	var px := width * _scale()
	var margin := 32.0 * _scale()
	var fixed_floor := _fixed_pane().get_combined_minimum_size().x
	var flex_floor := _flex_pane().get_combined_minimum_size().x
	return px >= fixed_floor + margin and px <= size.x - flex_floor - margin


func _on_resized() -> void:
	if not _configured or _collapsed:
		return
	_apply_width(_clamped_stored_width())


func _on_host_colors_changed() -> void:
	# The split draws no colours of its own; the scale may have changed with the theme.
	if _configured:
		_apply_constraints(not _collapsed)


func _apply_width(width: float) -> void:
	_wanted_width = width
	_corrections_left = 2
	split_offset = _offset_for(width)


## The split offset that puts the handle where the fixed pane is [param width] wide. With the flex pane
## expanding and the fixed one not, Godot measures the offset from the fixed side's edge; the learned bias
## absorbs any difference.
func _offset_for(width: float) -> int:
	var px := width * _scale()
	if _fixed_side == FixedSide.SECOND:
		return roundi(-px + _offset_bias)
	return roundi(px + _offset_bias)


func _apply_constraints(visible_now: bool) -> void:
	var scale := _scale()
	var fixed_min := _fixed_min()
	var flex_min := _flex_min()
	_fixed_pane().custom_minimum_size.x = (fixed_min if visible_now else SplitMath.COLLAPSE_WIDTH) * scale
	_flex_pane().custom_minimum_size.x = flex_min * scale
	custom_minimum_size.x = SplitMath.split_min_width(visible_now, _primary_min_value(), _secondary_min_value(), flex_min, HANDLE_WIDTH) * scale


func _snapshot_visible_width() -> void:
	var width := debug_measured_fixed_width()
	if width <= 0.0:
		width = _wanted_width
	if SplitMath.should_persist_width(width, _fixed_min()):
		_remember(width)


func _remember(width: float) -> void:
	_last_good_width = width
	if _set_width.is_valid():
		_set_width.call(width)


func _clamped_stored_width() -> float:
	var stored := _last_good_width
	if not SplitMath.should_persist_width(stored, _fixed_min()):
		stored = _read_stored()
	if stored <= 0.0:
		stored = _fixed_min()
	return SplitMath.clamp_fixed_pane(_outer_width(), stored, _fixed_min(), _flex_min(), HANDLE_WIDTH)


func _end_suppress_later() -> void:
	if not is_inside_tree():
		_suppress_persist = false
		return
	await get_tree().process_frame
	if is_instance_valid(self):
		_suppress_persist = false


func _read_stored() -> float:
	if not _get_width.is_valid():
		return 0.0
	var value: Variant = _get_width.call()
	return float(value) if value is float or value is int else 0.0


func _visible_wanted() -> bool:
	return not _get_visible.is_valid() or bool(_get_visible.call())


func _outer_width() -> float:
	return size.x / _scale()


func _scale() -> float:
	return maxf(0.01, TryllTheme.editor_scale())


func _primary_min_value() -> float:
	return float(_primary_min.call()) if _primary_min.is_valid() else 0.0


func _secondary_min_value() -> float:
	return float(_secondary_min.call()) if _secondary_min.is_valid() else 0.0


func _fixed_min() -> float:
	return _primary_min_value() if _fixed_side == FixedSide.FIRST else _secondary_min_value()


func _flex_min() -> float:
	return _secondary_min_value() if _fixed_side == FixedSide.FIRST else _primary_min_value()


func _fixed_pane() -> Control:
	return _primary if _fixed_side == FixedSide.FIRST else _secondary


func _flex_pane() -> Control:
	return _secondary if _fixed_side == FixedSide.FIRST else _primary


static func _as_callable(value: Variant) -> Callable:
	if value is Callable:
		return value
	var number := float(value) if value is float or value is int else 0.0
	return func() -> float: return number
