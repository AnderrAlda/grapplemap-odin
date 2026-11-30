package ui

import "core:testing"

@(test)
test_bindings_unique :: proc(t: ^testing.T) {
	for a, i in BINDINGS {
		for b in BINDINGS[i + 1:] {
			testing.expectf(
				t,
				!(a.key == b.key && a.shift == b.shift),
				"duplicate binding %v",
				a.key,
			)
		}
	}
}

@(test)
test_action_for :: proc(t: ^testing.T) {
	a, ok := action_for(.TAB, false)
	testing.expect(t, ok && a == .Next_Transition)
	a, ok = action_for(.TAB, true)
	testing.expect(t, ok && a == .Prev_Transition)
	a, ok = action_for(.ESCAPE, false)
	testing.expect(t, ok && a == .Back)
	_, ok = action_for(.Q, false)
	testing.expect(t, !ok)
	for b in BINDINGS {
		a, ok = action_for(b.key, b.shift)
		testing.expect(t, ok && a == b.action)
	}
}
