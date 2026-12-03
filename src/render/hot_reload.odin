package render

@(require) import "core:fmt"
@(require) import "core:mem"
@(require) import "core:os"
@(require) import "core:time"

// Shader hot reload (debug builds only, ADR 0008 d12): every HOT_RELOAD_INTERVAL the viewer asks whether a shader file
// under `src/render/shaders/` changed on disk and, if so, relinks the programs that use it from the files. A program
// that fails to build keeps the previous one. Not compiled into release builds; no code reload, only GLSL.
when ODIN_DEBUG {

	// HOT_RELOAD_INTERVAL (s) is the time between two looks at the files' modification times.
	HOT_RELOAD_INTERVAL :: 0.5

	// HOT_RELOAD_MAX_FILES bounds the distinct shader files of MODERN_PROGRAMS (checked by an assert at init).
	@(private)
	HOT_RELOAD_MAX_FILES :: 16

	// HOT_RELOAD_SHADER_DIR is where the sources live, next to this file (never the working directory): on another
	// machine it does not exist and the embedded copies stay.
	HOT_RELOAD_SHADER_DIR :: #directory + "shaders"

	// Hot_Reload is the poll state: the shader directory, the distinct file names of MODERN_PROGRAMS with their last
	// seen modification times (0 = not seen), and when the files were last looked at.
	Hot_Reload :: struct {
		dir:       string, // borrowed
		names:     [HOT_RELOAD_MAX_FILES]string,
		mtimes:    [HOT_RELOAD_MAX_FILES]i64, // ns since the epoch
		count:     int,
		last_poll: f64,
	}

	// hot_reload_programs_using returns the programs whose sources include the shader file `name`.
	@(private)
	hot_reload_programs_using :: proc(name: string) -> (users: bit_set[Modern_Program]) {
		for id in Modern_Program {
			d := MODERN_PROGRAMS[id]
			if d.vs.name == name || d.fs.name == name {
				users += {id}
			}
			for c in d.chunks {
				if c.name == name {
					users += {id}
				}
			}
		}
		return
	}

	@(private = "file")
	hot_reload_mtime :: proc(h: ^Hot_Reload, name: string) -> i64 {
		path, err := os.join_path({h.dir, name}, context.temp_allocator)
		if err != nil {
			return 0
		}
		defer delete(path, context.temp_allocator)
		mt, mt_err := os.modification_time_by_path(path)
		if mt_err != nil {
			return 0
		}
		return time.to_unix_nanoseconds(mt)
	}

	// hot_reload_init starts watching `dir` at time `now` (seconds): the files' current times are the baseline (the
	// embedded copies are those), so nothing reloads until a file changes.
	hot_reload_init :: proc(h: ^Hot_Reload, dir: string, now: f64) {
		h^ = {
			dir       = dir,
			last_poll = now,
		}
		add :: proc(h: ^Hot_Reload, name: string) {
			for n in h.names[:h.count] {
				if n == name {
					return
				}
			}
			assert(h.count < HOT_RELOAD_MAX_FILES, "more shader files than HOT_RELOAD_MAX_FILES")
			h.names[h.count] = name
			h.count += 1
		}
		for id in Modern_Program {
			d := MODERN_PROGRAMS[id]
			add(h, d.vs.name)
			add(h, d.fs.name)
			for c in d.chunks {
				add(h, c.name)
			}
		}
		for i in 0 ..< h.count {
			h.mtimes[i] = hot_reload_mtime(h, h.names[i])
		}
	}

	// hot_reload_due: true at most once per HOT_RELOAD_INTERVAL since the last true (or init); that call restarts the
	// interval.
	hot_reload_due :: proc(h: ^Hot_Reload, now: f64) -> bool {
		if now - h.last_poll < HOT_RELOAD_INTERVAL {
			return false
		}
		h.last_poll = now
		return true
	}

	// hot_reload_scan stats the watched files and returns the programs that use one whose time changed since the last
	// scan, each change reported once. A missing file or directory reports nothing.
	hot_reload_scan :: proc(h: ^Hot_Reload) -> (changed: bit_set[Modern_Program]) {
		for i in 0 ..< h.count {
			mt := hot_reload_mtime(h, h.names[i])
			if mt != 0 && mt != h.mtimes[i] {
				changed += hot_reload_programs_using(h.names[i])
			}
			if mt != 0 {
				h.mtimes[i] = mt
			}
		}
		return
	}

	// hot_reload_read reads shader file `name` from disk; the embedded text if it cannot be read.
	@(private = "file")
	hot_reload_read :: proc(h: ^Hot_Reload, f: Shader_File, allocator: mem.Allocator) -> string {
		path, path_err := os.join_path({h.dir, f.name}, allocator)
		if path_err != nil {
			return f.embedded
		}
		defer delete(path, allocator)
		data, err := os.read_entire_file(path, allocator)
		if err != nil {
			return f.embedded
		}
		return string(data)
	}

	// hot_reload_poll is called once per frame while the modern renderer is up: when the interval has passed and a
	// file changed, relinks the affected programs from disk. A failure keeps the old program and prints the error
	// (raylib has already printed the GLSL log); the next save retries. Reads use `allocator` and are freed here.
	hot_reload_poll :: proc(
		r: ^Modern_Renderer,
		h: ^Hot_Reload,
		now: f64,
		allocator := context.allocator,
	) {
		if !hot_reload_due(h, now) {
			return
		}
		for id in hot_reload_scan(h) {
			d := MODERN_PROGRAMS[id]
			src: Shader_Sources
			src.vs = hot_reload_read(h, d.vs, allocator)
			src.fs = hot_reload_read(h, d.fs, allocator)
			for c, i in d.chunks {
				src.chunks[i] = hot_reload_read(h, c, allocator)
			}
			src.chunk_count = len(d.chunks)
			err := modern_link_program(r, id, src, allocator)
			// Free what hot_reload_read allocated (the embedded fallbacks are not ours).
			embedded := modern_embedded_sources(id)
			free_text :: proc(text, embedded: string, allocator: mem.Allocator) {
				if raw_data(text) != raw_data(embedded) {
					delete(text, allocator)
				}
			}
			free_text(src.vs, embedded.vs, allocator)
			free_text(src.fs, embedded.fs, allocator)
			for i in 0 ..< src.chunk_count {
				free_text(src.chunks[i], embedded.chunks[i], allocator)
			}
			if err == .None {
				fmt.eprintfln("hot reload: %v reloaded", id)
			} else {
				fmt.eprintfln("hot reload: %v failed (%v), keeping the previous program", id, err)
			}
		}
	}
}
