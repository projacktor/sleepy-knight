class_name WidgetReplay
extends RefCounted
## Applies native widget taps exactly once, then acknowledges them.
##
## Order matters for crash safety: each tap is applied through
## GameState.apply_pending_action, which persists `appliedWidgetIds` together with
## the game change, and only then are the IDs acknowledged in Android preferences.
## A process death between those steps replays the tap, but the saved journal
## returns "duplicate" and it is acknowledged without a second turn.

const TERMINAL := ["applied", "stale", "duplicate", "invalid"]


static func drain(store: Object, bridge: Object, now_ms: int = -1) -> Dictionary:
	var summary := {
		"peeked": 0, "applied": 0, "stale": 0, "duplicate": 0,
		"invalid": 0, "save_failed": 0, "acked": false,
	}
	if store == null or bridge == null:
		return summary
	var actions: Array = bridge.peek_pending_widget_actions()
	summary.peeked = actions.size()
	if actions.is_empty():
		summary.acked = true
		return summary
	var acknowledged: Array[String] = []
	for action: Variant in actions:
		if not action is Dictionary:
			continue
		var outcome: Dictionary = store.apply_pending_action(action, now_ms)
		var status: String = outcome.get("status", "invalid")
		summary[status] = int(summary.get(status, 0)) + 1
		var unique_id: String = outcome.get("uniqueId", "")
		if status in TERMINAL and not unique_id.is_empty():
			acknowledged.append(unique_id)
	if acknowledged.is_empty():
		return summary
	summary.acked = bridge.ack_widget_actions(acknowledged)
	return summary
