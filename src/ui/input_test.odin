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
	a, ok = action_for(.V, false)
	testing.expect(t, ok && a == .Toggle_Style)
	a, ok = action_for(.T, false)
	testing.expect(t, ok && a == .Cycle_Theme)
	a, ok = action_for(.G, false)
	testing.expect(t, ok && a == .Cycle_Ghost)
	_, ok = action_for(.Q, false)
	testing.expect(t, !ok)
	for b in BINDINGS {
		a, ok = action_for(b.key, b.shift)
		testing.expect(t, ok && a == b.action)
	}
}

@(test)
test_actions_from_names :: proc(t: ^testing.T) {
	a, ok := actions_from_names("M,S,Tab", context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, len(a), 3)
	if len(a) == 3 {
		testing.expect_value(t, a[0], Action.Toggle_Mirror)
		testing.expect_value(t, a[1], Action.Toggle_Swap)
		testing.expect_value(t, a[2], Action.Next_Transition)
	}
	a, ok = actions_from_names("V", context.temp_allocator)
	testing.expect(t, ok && len(a) == 1 && a[0] == .Toggle_Style)
	a, ok = actions_from_names("G", context.temp_allocator)
	testing.expect(t, ok && len(a) == 1 && a[0] == .Cycle_Ghost)
	a, ok = actions_from_names("T,T", context.temp_allocator)
	testing.expect(t, ok && len(a) == 2 && a[0] == .Cycle_Theme && a[1] == .Cycle_Theme)
	a, ok = actions_from_names("", context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, len(a), 0)
	_, ok = actions_from_names("M,Bogus", context.temp_allocator)
	testing.expect(t, !ok, "an unknown name is rejected")
	for name, act in ACTION_NAMES {
		a, ok = actions_from_names(name, context.temp_allocator)
		testing.expectf(t, ok && len(a) == 1 && a[0] == act, "name %q round-trips", name)
	}
}

@(test)
test_every_action_bound_once :: proc(t: ^testing.T) {
	// ACTION_NAMES/ACTION_HINTS are [Action]string, so the compiler wants every action there; BINDINGS is a slice,
	// so a forgotten row would only leave the action without a key.
	for a in Action {
		n := 0
		for b in BINDINGS {
			if b.action == a {
				n += 1
			}
		}
		testing.expectf(t, n == 1, "%v is bound %d times", a, n)
	}
}
