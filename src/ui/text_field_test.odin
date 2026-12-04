package ui

import "core:strings"
import "core:testing"
import "core:unicode/utf8"

@(private = "file")
field_with :: proc(text: string, cursor: int) -> (f: Text_Field) {
	append(&f.buf, text)
	f.cursor = cursor
	return
}

@(private = "file")
type_runes :: proc(f: ^Text_Field, s: string) -> bool {
	rs := make([dynamic]rune, context.temp_allocator)
	for r in s {
		append(&rs, r)
	}
	return text_field_apply(f, {runes = rs[:]})
}

@(private = "file")
press :: proc(f: ^Text_Field, k: Edit_Key) -> bool {
	return text_field_apply(f, {keys = {k}})
}

@(test)
test_text_field_insert :: proc(t: ^testing.T) {
	f: Text_Field
	defer text_field_destroy(&f)
	testing.expect(t, type_runes(&f, "ac"))
	testing.expect_value(t, text_field_text(&f), "ac")
	testing.expect_value(t, f.cursor, 2)
	// middle, multi-byte
	f.cursor = 1
	type_runes(&f, "é")
	testing.expect_value(t, text_field_text(&f), "aéc")
	testing.expect_value(t, f.cursor, 3)
	// start
	f.cursor = 0
	type_runes(&f, "ñ¼")
	testing.expect_value(t, text_field_text(&f), "ñ¼aéc")
	// end, a 4-byte emoji
	f.cursor = len(f.buf)
	type_runes(&f, "🥋")
	testing.expect_value(t, text_field_text(&f), "ñ¼aéc🥋")
	testing.expect_value(t, f.cursor, len(f.buf))
	// control characters are not text
	testing.expect(t, !type_runes(&f, "\n\t"))
}

@(test)
test_text_field_delete_one_rune :: proc(t: ^testing.T) {
	f := field_with("aé🥋b", 3) // after `é`
	defer text_field_destroy(&f)
	testing.expect(t, press(&f, .Backspace))
	testing.expect_value(t, text_field_text(&f), "a🥋b")
	testing.expect_value(t, f.cursor, 1)
	testing.expect(t, press(&f, .Delete))
	testing.expect_value(t, text_field_text(&f), "ab")
	testing.expect_value(t, f.cursor, 1)
	// at the ends: no-ops
	f.cursor = 0
	testing.expect(t, !press(&f, .Backspace))
	f.cursor = len(f.buf)
	testing.expect(t, !press(&f, .Delete))
	testing.expect_value(t, text_field_text(&f), "ab")
}

@(test)
test_text_field_cursor_moves :: proc(t: ^testing.T) {
	f := field_with("é🥋x", 0)
	defer text_field_destroy(&f)
	want := []int{2, 6, 7, 7}
	for w in want {
		testing.expect(t, !press(&f, .Right))
		testing.expect_value(t, f.cursor, w)
	}
	for w in ([]int{6, 2, 0, 0}) {
		press(&f, .Left)
		testing.expect_value(t, f.cursor, w)
	}
	press(&f, .End)
	testing.expect_value(t, f.cursor, len(f.buf))
	press(&f, .Home)
	testing.expect_value(t, f.cursor, 0)
}

@(test)
test_text_field_word_backspace :: proc(t: ^testing.T) {
	f := field_with("foo bar  ", 9)
	defer text_field_destroy(&f)
	testing.expect(t, press(&f, .Word_Backspace))
	testing.expect_value(t, text_field_text(&f), "foo ")
	testing.expect_value(t, f.cursor, 4)
	press(&f, .Word_Backspace)
	testing.expect_value(t, text_field_text(&f), "")
	// at the start: no-op
	g := field_with("foo", 0)
	defer text_field_destroy(&g)
	testing.expect(t, !press(&g, .Word_Backspace))
	testing.expect_value(t, text_field_text(&g), "foo")
	// from the middle of a word, multi-byte
	h := field_with("añb ñoño", 8) // after `ño`
	defer text_field_destroy(&h)
	press(&h, .Word_Backspace)
	testing.expect_value(t, text_field_text(&h), "añb ño")
	testing.expect_value(t, h.cursor, 5)
}

@(test)
test_text_field_paste :: proc(t: ^testing.T) {
	f := field_with("ab", 1)
	defer text_field_destroy(&f)
	testing.expect(t, text_field_apply(&f, {paste = "x\ny\tz\r\n\u2028\u2029\xff"}))
	testing.expect_value(t, text_field_text(&f), "axyzb")
	testing.expect_value(t, f.cursor, 4)
}

@(test)
test_text_field_max_length :: proc(t: ^testing.T) {
	f: Text_Field
	defer text_field_destroy(&f)
	// one byte short of full, then a 2-byte rune does not fit
	text_field_apply(
		&f,
		{paste = strings.repeat("a", TEXT_FIELD_MAX_BYTES - 1, context.temp_allocator)},
	)
	testing.expect(t, !text_field_apply(&f, {paste = "éé"}))
	testing.expect_value(t, len(f.buf), TEXT_FIELD_MAX_BYTES - 1)
	testing.expect(t, type_runes(&f, "b"))
	testing.expect_value(t, len(f.buf), TEXT_FIELD_MAX_BYTES)
	// a giant multi-byte paste stops on a rune boundary
	g: Text_Field
	defer text_field_destroy(&g)
	text_field_apply(
		&g,
		{paste = strings.repeat("é🥋", TEXT_FIELD_MAX_BYTES, context.temp_allocator)},
	)
	paste := strings.repeat("é🥋", TEXT_FIELD_MAX_BYTES, context.temp_allocator)
	testing.expect(t, len(g.buf) <= TEXT_FIELD_MAX_BYTES)
	testing.expect(t, utf8.valid_string(text_field_text(&g)))
	testing.expect(t, strings.has_prefix(paste, text_field_text(&g)))
	// a shorter rune after one that did not fit is not inserted either
	h: Text_Field
	defer text_field_destroy(&h)
	text_field_apply(
		&h,
		{paste = strings.repeat("a", TEXT_FIELD_MAX_BYTES - 1, context.temp_allocator)},
	)
	testing.expect(t, !text_field_apply(&h, {paste = "éa"}))
	testing.expect_value(t, len(h.buf), TEXT_FIELD_MAX_BYTES - 1)
	testing.expect_value(t, g.cursor, len(g.buf))
}

@(test)
test_text_field_frame_order :: proc(t: ^testing.T) {
	// runes, then paste, then edit keys: `a` typed and Backspace in one frame leave the text as it was
	f := field_with("xy", 1)
	defer text_field_destroy(&f)
	text_field_apply(&f, {runes = {'a'}, keys = {.Backspace}})
	testing.expect_value(t, text_field_text(&f), "xy")
	testing.expect_value(t, f.cursor, 1)
	text_field_apply(&f, {runes = {'a'}, paste = "b", keys = {.Home}})
	testing.expect_value(t, text_field_text(&f), "xaby")
	testing.expect_value(t, f.cursor, 0)
}
