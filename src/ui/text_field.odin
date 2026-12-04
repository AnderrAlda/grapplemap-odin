package ui

import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import rl "vendor:raylib"

// The single-line text field of the search panel (ADR 0009 d2/d7): UTF-8 at a cursor, no selection, no IME, no undo.
// `text_field_apply` is pure and tested; `draw_text_field` only reads.

// A paste or a long typing run stops here, cut on a rune boundary.
TEXT_FIELD_MAX_BYTES :: 256
@(private = "file")
LINE_SEPARATOR :: '\u2028'
@(private = "file")
PARAGRAPH_SEPARATOR :: '\u2029'
WIDGET_FIELD_COLOR :: rl.Color{36, 41, 54, 245}
WIDGET_FIELD_FOCUS_COLOR :: rl.Color{64, 130, 220, 255}
WIDGET_FIELD_BORDER :: 1
WIDGET_CARET_WIDTH :: 2

Edit_Key :: enum {
	Backspace,
	Delete,
	Left,
	Right,
	Home,
	End,
	Word_Backspace,
}

// Text_Input is one frame of input for a focused field, filled by the shell: the typed runes (`GetCharPressed`), the
// edit keys pressed and the clipboard text when Ctrl+V was pressed ("" otherwise).
Text_Input :: struct {
	runes: []rune,
	keys:  bit_set[Edit_Key],
	paste: string,
}

// Text_Field: `buf` is UTF-8; `cursor` is a byte offset, always on a rune boundary. The zero value is an empty field.
Text_Field :: struct {
	buf:    [dynamic]u8,
	cursor: int,
}

text_field_text :: proc(f: ^Text_Field) -> string {
	return string(f.buf[:])
}

text_field_destroy :: proc(f: ^Text_Field) {
	delete(f.buf)
	f^ = {}
}

// text_field_apply applies one frame: typed runes, then the paste, then the edit keys in `Edit_Key` order (two edit
// keys in one frame are rare; a fixed order keeps it deterministic). Control characters and line breaks are dropped.
// Once a rune does not fit, the rest of the frame's text is dropped too, so the field keeps a prefix of it.
text_field_apply :: proc(f: ^Text_Field, input: Text_Input) -> (changed: bool) {
	full := false
	for r in input.runes {
		if full {
			break
		}
		changed |= field_insert(f, r, &full)
	}
	for r in input.paste {
		if full {
			break
		}
		changed |= field_insert(f, r, &full)
	}
	text := text_field_text(f)
	for k in input.keys {
		switch k {
		case .Backspace:
			if f.cursor > 0 {
				_, n := utf8.decode_last_rune_in_string(text[:f.cursor])
				remove_range(&f.buf, f.cursor - n, f.cursor)
				f.cursor -= n
				changed = true
			}
		case .Delete:
			if f.cursor < len(f.buf) {
				_, n := utf8.decode_rune_in_string(text[f.cursor:])
				remove_range(&f.buf, f.cursor, f.cursor + n)
				changed = true
			}
		case .Left:
			if f.cursor > 0 {
				_, n := utf8.decode_last_rune_in_string(text[:f.cursor])
				f.cursor -= n
			}
		case .Right:
			if f.cursor < len(f.buf) {
				_, n := utf8.decode_rune_in_string(text[f.cursor:])
				f.cursor += n
			}
		case .Home:
			f.cursor = 0
		case .End:
			f.cursor = len(f.buf)
		case .Word_Backspace:
			start := word_start_before(text, f.cursor)
			if start < f.cursor {
				remove_range(&f.buf, start, f.cursor)
				f.cursor = start
				changed = true
			}
		}
		text = text_field_text(f)
	}
	return
}

// word_start_before: from `cursor`, skip white space backwards, then everything else up to the previous white space.
@(private = "file")
word_start_before :: proc(text: string, cursor: int) -> int {
	i := cursor
	for skipping_space in ([]bool{true, false}) {
		for i > 0 {
			r, n := utf8.decode_last_rune_in_string(text[:i])
			if unicode.is_white_space(r) != skipping_space {
				break
			}
			i -= n
		}
	}
	return i
}

// field_insert inserts `r` at the cursor; false (nothing inserted) for a control character, a line or paragraph
// separator, invalid UTF-8, or when the field is full (then `full^` is set).
@(private = "file")
field_insert :: proc(f: ^Text_Field, r: rune, full: ^bool) -> bool {
	if unicode.is_control(r) ||
	   r == utf8.RUNE_ERROR ||
	   r == LINE_SEPARATOR ||
	   r == PARAGRAPH_SEPARATOR {
		return false
	}
	bytes, n := utf8.encode_rune(r)
	if len(f.buf) + n > TEXT_FIELD_MAX_BYTES {
		full^ = true
		return false
	}
	inject_at_elems(&f.buf, f.cursor, ..bytes[:n])
	f.cursor += n
	return true
}

// draw_text_field draws the box, the text scrolled left just enough to keep the cursor in view, a caret when
// `focused`, and `placeholder` (dimmed) when the field is empty. Runes outside the atlas draw as raylib's fallback.
// Clips with raylib's scissor, which does not nest: it ends any scissor the caller had set.
draw_text_field :: proc(
	font: rl.Font,
	r: Rect,
	f: ^Text_Field,
	focused: bool,
	placeholder: string,
) {
	rr := to_rl(r)
	rl.DrawRectangleRounded(rr, HUD_ROUNDNESS, HUD_ROUND_SEGMENTS, WIDGET_FIELD_COLOR)
	if focused {
		rl.DrawRectangleRoundedLinesEx(
			rr,
			HUD_ROUNDNESS,
			HUD_ROUND_SEGMENTS,
			WIDGET_FIELD_BORDER,
			WIDGET_FIELD_FOCUS_COLOR,
		)
	}
	inner := Rect{r.x + HUD_TEXT_PADDING, r.y, max(r.w - 2 * HUD_TEXT_PADDING, 0), r.h}
	ty := r.y + (r.h - FONT_SIZE) / 2
	text := text_field_text(f)
	if len(text) == 0 && !focused {
		draw_text_fit(font, placeholder, r, HUD_TEXT_DISABLED_COLOR)
		return
	}
	caret_x := text_width(font, text[:f.cursor])
	scroll := max(caret_x + WIDGET_CARET_WIDTH - inner.w, 0)
	rl.BeginScissorMode(i32(inner.x), i32(inner.y), i32(inner.w), i32(inner.h))
	defer rl.EndScissorMode()
	cs := strings.clone_to_cstring(text, context.temp_allocator)
	rl.DrawTextEx(font, cs, {inner.x - scroll, ty}, FONT_SIZE, HUD_TEXT_SPACING, HUD_TEXT_COLOR)
	if focused {
		rl.DrawRectangleRec(
			{inner.x - scroll + caret_x, ty, WIDGET_CARET_WIDTH, FONT_SIZE},
			HUD_TEXT_COLOR,
		)
	}
}

// text_width is the drawn width of `s` at the HUD size.
@(private)
text_width :: proc(font: rl.Font, s: string) -> f32 {
	cs := strings.clone_to_cstring(s, context.temp_allocator)
	return rl.MeasureTextEx(font, cs, FONT_SIZE, HUD_TEXT_SPACING).x
}
