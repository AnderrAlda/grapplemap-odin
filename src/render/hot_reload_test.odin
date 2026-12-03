package render

@(require) import "core:os"
@(require) import "core:testing"
@(require) import "core:time"

when ODIN_DEBUG {

	@(test)
	test_hot_reload_programs_using_hand_written :: proc(t: ^testing.T) {
		// The shared SDF chunk is in the body and shadow programs; the AO chunk in the mat and body ones; modern_body.vs
		// is the vertex shader of both the body and the shadow program.
		testing.expect_value(
			t,
			hot_reload_programs_using("modern_sdf.glsl"),
			bit_set[Modern_Program]{.Body, .Shadow},
		)
		testing.expect_value(
			t,
			hot_reload_programs_using("modern_ao.glsl"),
			bit_set[Modern_Program]{.Mat, .Body},
		)
		testing.expect_value(
			t,
			hot_reload_programs_using("modern_body.vs"),
			bit_set[Modern_Program]{.Body, .Shadow},
		)
		testing.expect_value(
			t,
			hot_reload_programs_using("modern_shadow.fs"),
			bit_set[Modern_Program]{.Shadow},
		)
		testing.expect_value(
			t,
			hot_reload_programs_using("modern_bg.fs"),
			bit_set[Modern_Program]{.Bg},
		)
		testing.expect_value(
			t,
			hot_reload_programs_using("reference.fs"),
			bit_set[Modern_Program]{},
		)
	}

	@(test)
	test_hot_reload_programs_using_matches_table :: proc(t: ^testing.T) {
		for id in Modern_Program {
			d := MODERN_PROGRAMS[id]
			testing.expect(t, id in hot_reload_programs_using(d.vs.name))
			testing.expect(t, id in hot_reload_programs_using(d.fs.name))
			for c in d.chunks {
				testing.expect(t, id in hot_reload_programs_using(c.name))
			}
		}
		// Every watched file belongs to at least one program.
		h: Hot_Reload
		hot_reload_init(&h, "", 0)
		testing.expect(t, h.count > 0)
		for name in h.names[:h.count] {
			testing.expect(t, hot_reload_programs_using(name) != {})
		}
	}

	@(test)
	test_hot_reload_interval_gating :: proc(t: ^testing.T) {
		h: Hot_Reload
		hot_reload_init(&h, "", 10)
		testing.expect(t, !hot_reload_due(&h, 10))
		testing.expect(t, !hot_reload_due(&h, 10 + HOT_RELOAD_INTERVAL * 0.99))
		testing.expect(t, hot_reload_due(&h, 10 + HOT_RELOAD_INTERVAL))
		// The next one counts from the poll, not from init.
		testing.expect(t, !hot_reload_due(&h, 10 + HOT_RELOAD_INTERVAL * 1.5))
		testing.expect(t, hot_reload_due(&h, 10 + HOT_RELOAD_INTERVAL * 2))
	}

	@(test)
	test_hot_reload_scan_reports_changes_once :: proc(t: ^testing.T) {
		dir, dir_err := os.make_directory_temp("", "gm_hot_reload_*", context.allocator)
		testing.expect_value(t, dir_err, nil)
		defer {
			os.remove_all(dir)
			delete(dir)
		}
		file := MODERN_PROGRAMS[.Bg].fs.name
		path, _ := os.join_path({dir, file}, context.allocator)
		defer delete(path)
		testing.expect_value(t, os.write_entire_file(path, "#version 330\n"), nil)

		h: Hot_Reload
		hot_reload_init(&h, dir, 0)
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{})

		later := time.time_add(time.now(), time.Hour)
		testing.expect_value(t, os.change_times(path, later, later), nil)
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{.Bg})
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{})

		// A save to a shared chunk reports every program that uses it.
		chunk, _ := os.join_path({dir, "modern_sdf.glsl"}, context.allocator)
		defer delete(chunk)
		testing.expect_value(t, os.write_entire_file(chunk, "// chunk\n"), nil)
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{.Body, .Shadow})
	}

	@(test)
	test_hot_reload_missing_dir_is_silent :: proc(t: ^testing.T) {
		h: Hot_Reload
		hot_reload_init(&h, "/nonexistent/gm_hot_reload", 0)
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{})
		testing.expect_value(t, hot_reload_scan(&h), bit_set[Modern_Program]{})
	}
}
