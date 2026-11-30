package ui

import "core:testing"

R :: Rect{10, 10, 100, 20}

@(test)
test_rect_contains :: proc(t: ^testing.T) {
	testing.expect(t, rect_contains(R, {10, 10}))
	testing.expect(t, rect_contains(R, {109, 29}))
	testing.expect(t, !rect_contains(R, {110, 20}))
	testing.expect(t, !rect_contains(R, {50, 9}))
}

@(test)
test_button_click :: proc(t: ^testing.T) {
	in_, out := [2]f32{50, 20}, [2]f32{500, 500}
	s: Button_State
	// press and release inside
	testing.expect(t, !button_update(&s, R, {pos = in_, down = true, pressed = true}))
	testing.expect(t, button_update(&s, R, {pos = in_, released = true}))
	// press inside, release outside
	button_update(&s, R, {pos = in_, down = true, pressed = true})
	testing.expect(t, !button_update(&s, R, {pos = out, released = true}))
	// press outside, release inside
	button_update(&s, R, {pos = out, down = true, pressed = true})
	testing.expect(t, !button_update(&s, R, {pos = in_, released = true}))
	// a release alone never clicks
	testing.expect(t, !button_update(&s, R, {pos = in_, released = true}))
}

@(test)
test_slider_drag :: proc(t: ^testing.T) {
	s: Slider_State
	// no press → nothing
	_, changed, began, ended := slider_update(&s, R, {pos = {50, 20}})
	testing.expect(t, !changed && !began && !ended)
	// press on the track sets the value from x
	v: f64
	v, changed, began, ended = slider_update(&s, R, {pos = {60, 20}, down = true, pressed = true})
	testing.expect(t, changed && began && !ended)
	testing.expect_value(t, v, 0.5)
	// drag outside clamps
	v, changed, began, ended = slider_update(&s, R, {pos = {900, 400}, down = true})
	testing.expect(t, changed && !began && !ended)
	testing.expect_value(t, v, 1.0)
	v, _, _, _ = slider_update(&s, R, {pos = {-50, 20}, down = true})
	testing.expect_value(t, v, 0.0)
	// release ends once
	_, changed, began, ended = slider_update(&s, R, {pos = {35, 20}, released = true})
	testing.expect(t, changed && !began && ended)
	_, changed, began, ended = slider_update(&s, R, {pos = {35, 20}})
	testing.expect(t, !changed && !began && !ended)
}

@(test)
test_slider_press_outside :: proc(t: ^testing.T) {
	s: Slider_State
	_, changed, began, _ := slider_update(&s, R, {pos = {500, 500}, down = true, pressed = true})
	testing.expect(t, !changed && !began)
}

@(private = "file")
rune_width :: proc(s: string, _: rawptr) -> f32 {
	n := 0
	for _ in s {
		n += 1
	}
	return f32(n)
}

@(test)
test_ellipsize :: proc(t: ^testing.T) {
	testing.expect_value(t, ellipsize("abc", 3, rune_width, nil), "abc")
	testing.expect_value(t, ellipsize("abcdef", 4, rune_width, nil), "abc…")
	// multi-byte runes are never cut
	testing.expect_value(t, ellipsize("¼¾‘’x", 3, rune_width, nil), "¼¾…")
	testing.expect_value(t, ellipsize("abcdef", 1, rune_width, nil), "…")
	testing.expect_value(t, ellipsize("abcdef", 0.5, rune_width, nil), "")
}
