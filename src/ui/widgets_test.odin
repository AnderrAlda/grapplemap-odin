package ui

import "core:math"
import "core:strings"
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

LIST_VIEW :: Rect{0, 100, 200, 100} // 5 rows of 20
LIST_ROW_H :: 20

@(test)
test_list_visible_range :: proc(t: ^testing.T) {
	s: List_State
	first, end := list_visible_range(s, 50, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 0 && end == 5)
	// middle, half a row scrolled: 6 rows touch the view
	s.scroll = 210
	first, end = list_visible_range(s, 50, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 10 && end == 16)
	// bottom
	s.scroll = list_max_scroll(50, LIST_ROW_H, LIST_VIEW)
	testing.expect_value(t, s.scroll, 900)
	first, end = list_visible_range(s, 50, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 45 && end == 50)
	// empty, and fewer rows than fit
	first, end = list_visible_range({}, 0, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 0 && end == 0)
	first, end = list_visible_range({}, 3, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 0 && end == 3)
	// 3000 rows: only the visible ones
	s.scroll = 20 * 1500
	first, end = list_visible_range(s, 3000, LIST_ROW_H, LIST_VIEW)
	testing.expect(t, first == 1500 && end == 1505)
}

@(test)
test_list_scroll_clamp_and_wheel :: proc(t: ^testing.T) {
	over := Mouse_State {
		pos = {50, 150},
	}
	s := List_State {
		scroll = 1e6,
	}
	list_update(&s, 50, LIST_ROW_H, LIST_VIEW, over, 0, 0)
	testing.expect_value(t, s.scroll, 900)
	s.scroll = -5
	list_update(&s, 50, LIST_ROW_H, LIST_VIEW, over, 0, 0)
	testing.expect_value(t, s.scroll, 0)
	// one notch down scrolls WIDGET_LIST_WHEEL_ROWS rows; not over the list: nothing
	list_update(&s, 50, LIST_ROW_H, LIST_VIEW, over, -1, 0)
	testing.expect_value(t, s.scroll, WIDGET_LIST_WHEEL_ROWS * LIST_ROW_H)
	list_update(&s, 50, LIST_ROW_H, LIST_VIEW, {pos = {500, 500}}, -1, 0)
	testing.expect_value(t, s.scroll, WIDGET_LIST_WHEEL_ROWS * LIST_ROW_H)
	// fewer rows than fit never scroll
	list_update(&s, 3, LIST_ROW_H, LIST_VIEW, over, -10, 0)
	testing.expect_value(t, s.scroll, 0)
}

@(test)
test_list_scroll_to :: proc(t: ^testing.T) {
	s := List_State {
		scroll = 200, // rows 10..14 visible
	}
	list_scroll_to(&s, 12, 50, LIST_ROW_H, LIST_VIEW)
	testing.expect_value(t, s.scroll, 200)
	list_scroll_to(&s, 7, 50, LIST_ROW_H, LIST_VIEW) // above: row 7 at the top
	testing.expect_value(t, s.scroll, 140)
	list_scroll_to(&s, 20, 50, LIST_ROW_H, LIST_VIEW) // below: row 20 at the bottom
	testing.expect_value(t, s.scroll, 320)
	list_scroll_to(&s, 49, 50, LIST_ROW_H, LIST_VIEW)
	testing.expect_value(t, s.scroll, 900)
}

@(test)
test_list_click_and_double_click :: proc(t: ^testing.T) {
	s := List_State {
		scroll = 30, // row 1 is half visible at the top
	}
	press := Mouse_State {
		pos     = {50, 125}, // y 25 in the view + 30 scroll = 55 → row 2
		down    = true,
		pressed = true,
	}
	clicked, double := list_update(&s, 50, LIST_ROW_H, LIST_VIEW, press, 0, 1.0)
	testing.expect(t, clicked == 2 && double == -1)
	testing.expect(t, s.selected == 2 && s.hovered == 2)
	clicked, double = list_update(&s, 50, LIST_ROW_H, LIST_VIEW, press, 0, 1.2)
	testing.expect(t, clicked == 2 && double == 2)
	// a third press starts over; too slow is not a double click
	_, double = list_update(&s, 50, LIST_ROW_H, LIST_VIEW, press, 0, 1.3)
	testing.expect_value(t, double, -1)
	_, double = list_update(&s, 50, LIST_ROW_H, LIST_VIEW, press, 0, 2.0)
	testing.expect_value(t, double, -1)
	// another row in time is not a double click
	press.pos.y = 135 // 35 + 30 = 65 → row 3
	clicked, double = list_update(&s, 50, LIST_ROW_H, LIST_VIEW, press, 0, 2.1)
	testing.expect(t, clicked == 3 && double == -1)
	// below the last row (2 rows: the scroll clamps to 0, y 90 → row 4): nothing
	press.pos.y = 190
	clicked, _ = list_update(&s, 2, LIST_ROW_H, LIST_VIEW, press, 0, 3)
	testing.expect(t, clicked == -1 && s.hovered == -1)
}

@(private = "file")
four_px_per_byte :: proc(s: string, _: rawptr) -> f32 {
	return 4 * f32(len(s))
}

@(test)
test_chip_close :: proc(t: ^testing.T) {
	l := chip_layout("guard", .Include, 10, 20, four_px_per_byte, nil)
	testing.expect_value(t, l.rect.w, HUD_TEXT_PADDING + 20 + WIDGET_CHIP_CLOSE_WIDTH)
	testing.expect_value(t, l.close.x + l.close.w, l.rect.x + l.rect.w)
	cx := l.close.x + l.close.w / 2
	testing.expect(t, chip_update(l, {pos = {cx, 30}, pressed = true}))
	testing.expect(t, !chip_update(l, {pos = {cx, 30}})) // hover alone
	testing.expect(t, !chip_update(l, {pos = {l.rect.x + 5, 30}, pressed = true})) // on the label
	testing.expect(t, !chip_update(l, {pos = {cx, 60}, pressed = true}))
	// exclude chips read `-tag` and are one prefix wider
	testing.expect_value(t, chip_text("guard", .Exclude), "-guard")
	e := chip_layout("guard", .Exclude, 10, 20, four_px_per_byte, nil)
	testing.expect_value(t, e.rect.w, l.rect.w + 4)
}

@(test)
test_tabs :: proc(t: ^testing.T) {
	bar := Rect{10, 0, 100, 24}
	tabs := tabs_layout(bar, 3)
	testing.expect_value(t, len(tabs), 3)
	testing.expect_value(t, tabs[0].x, bar.x)
	eps :: 1e-4
	for i in 1 ..< len(tabs) {
		testing.expect(t, abs(tabs[i].x - (tabs[i - 1].x + tabs[i - 1].w)) < eps)
	}
	testing.expect(t, abs(tabs[2].x + tabs[2].w - (bar.x + bar.w)) < eps)
	testing.expect_value(t, tabs_update(tabs, {pos = {12, 5}, pressed = true}), 0)
	testing.expect_value(t, tabs_update(tabs, {pos = {60, 5}, pressed = true}), 1)
	testing.expect_value(t, tabs_update(tabs, {pos = {109, 5}, pressed = true}), 2)
	testing.expect_value(t, tabs_update(tabs, {pos = {60, 5}}), -1)
	testing.expect_value(t, tabs_update(tabs, {pos = {60, 30}, pressed = true}), -1)
}

// The linear version `ellipsize` replaced (every prefix, longest first); the oracle for the binary search.
@(private = "file")
ellipsize_linear :: proc(
	text: string,
	max_w: f32,
	width: proc(s: string, data: rawptr) -> f32,
) -> string {
	if width(text, nil) <= max_w {
		return text
	}
	if width("…", nil) > max_w {
		return ""
	}
	ends := make([dynamic]int, 0, len(text), context.temp_allocator)
	for _, i in text {
		append(&ends, i)
	}
	for k := len(ends) - 1; k >= 0; k -= 1 {
		cand := strings.concatenate({text[:ends[k]], "…"}, context.temp_allocator)
		if width(cand, nil) <= max_w {
			return cand
		}
	}
	return "…"
}

// Different advance per rune (monotone: every advance is >= 0), like a proportional font.
@(private = "file")
varied_width :: proc(s: string, _: rawptr) -> f32 {
	w: f32
	for r in s {
		switch r {
		case 'i', 'l', ' ':
			w += 0.5
		case 'W', 'M':
			w += 2
		case '¼', '¾', '‘', '’':
			w += 1.5
		case '…':
			w += 1.25
		case:
			w += 1
		}
	}
	return w
}

@(test)
test_ellipsize_matches_linear :: proc(t: ^testing.T) {
	texts := []string {
		"",
		"a",
		"abcdef",
		"illiWMilli wide and narrow",
		"¼¾‘’x¼¾‘’xyz",
		"The quick brown fox jumps over the lazy dog, again and again",
		"…",
	}
	for text in texts {
		total := varied_width(text, nil)
		for w := f32(0); w <= total + 2; w += 0.25 {
			defer free_all(context.temp_allocator)
			want := ellipsize_linear(text, w, varied_width)
			got := ellipsize(text, w, varied_width, nil)
			testing.expectf(t, got == want, "text %q w %v: got %q want %q", text, w, got, want)
			got = ellipsize(text, w, rune_width, nil)
			want = ellipsize_linear(text, w, rune_width)
			testing.expectf(
				t,
				got == want,
				"text %q w %v (unit): got %q want %q",
				text,
				w,
				got,
				want,
			)
		}
	}
}

@(private = "file")
Counter :: struct {
	calls: int,
}

@(private = "file")
counting_width :: proc(s: string, data: rawptr) -> f32 {
	(^Counter)(data).calls += 1
	return rune_width(s, nil)
}

@(test)
test_ellipsize_measure_count :: proc(t: ^testing.T) {
	text, _ := strings.repeat("a", 200, context.temp_allocator)
	c: Counter
	got := ellipsize(text, 100, counting_width, &c)
	testing.expect_value(t, len(got), len("…") + 99)
	// whole text, the ellipsis, then a binary search over 200 prefixes
	limit := 2 + int(math.ceil(math.log2(f64(201))))
	testing.expectf(t, c.calls <= limit, "%d measures, limit %d", c.calls, limit)
	free_all(context.temp_allocator)
}

@(test)
test_scissor_cuts_take :: proc(t: ^testing.T) {
	_ = scissor_cuts_take()
	count_scissor_cut()
	count_scissor_cut()
	testing.expect_value(t, scissor_cuts_take(), 2)
	testing.expect_value(t, scissor_cuts_take(), 0)
}
