package ui

import "app:core"
import "core:slice"
import "core:unicode/utf8"
import rl "vendor:raylib"

// The bundled UI font (docs/ASSETS.md: Inter Regular, SIL OFL 1.1), embedded in the binary. Plan #202.
FONT_FILE :: #load("../../assets/fonts/Inter-Regular.ttf")
FONT_FILE_TYPE :: ".ttf"

// Layout size of the HUD text in screen units (the raster size is this times the window's DPI scale).
FONT_SIZE :: 16
FONT_ASCII_FIRST :: 32
FONT_ASCII_LAST :: 126

// font_codepoints is what the atlas must hold: ASCII 32..126 plus every non-ASCII rune of the node and sequence
// descriptions (`¼`, `‘`…) and the ellipsis `…` the widgets draw. Sorted, no duplicates. A rune the font lacks draws
// raylib's `?` fallback: never a crash (spec, "Font glyphs").
font_codepoints :: proc(g: ^core.Graph, allocator := context.allocator) -> []rune {
	out := make([dynamic]rune, 0, 128, allocator)
	for r in FONT_ASCII_FIRST ..= FONT_ASCII_LAST {
		append(&out, rune(r))
	}
	append(&out, ELLIPSIS)
	for n in g.nodes {
		add_non_ascii(&out, n.description)
	}
	for e in g.edges {
		add_non_ascii(&out, e.sequence.description)
	}
	slice.sort(out[:])
	// Dedupe the sorted slice in place.
	k := 0
	for r, i in out {
		if i == 0 || r != out[k - 1] {
			out[k] = r
			k += 1
		}
	}
	resize(&out, k)
	return out[:]
}

@(private = "file")
add_non_ascii :: proc(out: ^[dynamic]rune, lines: []string) {
	for line in lines {
		for r in line {
			if r > FONT_ASCII_LAST && r != utf8.RUNE_ERROR {
				append(out, r)
			}
		}
	}
}

// font_load rasterises the embedded TTF at `FONT_SIZE` × `dpi_scale` (`GetWindowScaleDPI().y`): with
// `FLAG_WINDOW_HIGHDPI` raylib already scales screen coordinates, so only the raster grows (crisp glyphs) and the layout
// stays in screen units. Needs the window open. Free with `font_unload`.
font_load :: proc(codepoints: []rune, dpi_scale: f32) -> rl.Font {
	scale := max(dpi_scale, 1)
	f := rl.LoadFontFromMemory(
		FONT_FILE_TYPE,
		raw_data(FONT_FILE),
		i32(len(FONT_FILE)),
		i32(f32(FONT_SIZE) * scale),
		raw_data(codepoints),
		i32(len(codepoints)),
	)
	rl.SetTextureFilter(f.texture, .BILINEAR)
	return f
}

font_unload :: proc(f: rl.Font) {
	rl.UnloadFont(f)
}
