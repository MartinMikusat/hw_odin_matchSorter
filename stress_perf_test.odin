package match_sorter

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:testing"
import "core:time"

Counting_Allocator :: struct {
	backing:    mem.Allocator,
	allocs:     int,
	bytes:      int,
}

@(private="file")
counting_allocator_proc :: proc(
	data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location: runtime.Source_Code_Location = #caller_location,
) -> ([]byte, mem.Allocator_Error) {
	state := (^Counting_Allocator)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if size > 0 {
			state.allocs += 1
			state.bytes += size
		}
	}
	return state.backing.procedure(
		state.backing.data, mode, size, alignment, old_memory, old_size, location,
	)
}

@(test)
fast_ascii_and_stack_unicode_paths_perform_zero_allocations :: proc(t: ^testing.T) {
	counter := Counting_Allocator{backing = context.allocator}
	counting := mem.Allocator{procedure = counting_allocator_proc, data = &counter}
	prev_alloc := context.allocator
	prev_temp := context.temp_allocator
	context.allocator = counting
	context.temp_allocator = counting
	defer {
		context.allocator = prev_alloc
		context.temp_allocator = prev_temp
	}

	buf: [128]u8
	for _ in 0 ..< 1000 {
		norm, ok := remove_accents_into("Žilina-Čadca Station 42", buf[:])
		testing.expect(t, ok)
		_ = rank_value(norm, "zilina")
		_ = rank_value("Alpha - Beta - Gamma", "abg")
		_ = rank_value("Command Palette Action", "cpa")
		_ = rank_lowered("alpha beta gamma", "bg")
		// Unicode rank_value and rank_lowered within STACK_RUNE_LIMIT must also allocate 0 bytes.
		_ = rank_value("Альфа Бета Гамма", "абг")
		_ = rank_lowered("альфа бета гамма", "абг")
	}

	testing.expect_value(t, counter.allocs, 0)
	testing.expect_value(t, counter.bytes, 0)
}

@(test)
repeated_queries_have_flat_arena_memory_pressure :: proc(t: ^testing.T) {
	search: Search_Context
	testing.expect(t, search_context_init(&search) == nil)
	defer search_context_destroy(&search)

	ITEM_COUNT :: 2_000
	items := make([]Query_Benchmark_Item, ITEM_COUNT)
	defer delete(items)
	for &item, i in items {
		switch i % 4 {
		case 0:
			item.values = {"voice warmup routine", "timed transcript segment", "command palette action", "exercise playback control"}
		case 1:
			item.values = {"charger serial 113244737", "Žilina - Čadca depot", "iccid 890123456789", "fleet diagnostics"}
		case 2:
			item.values = {"alpha - beta - gamma", "delta epsilon zeta", "quick jump flash", "background task queue"}
		case 3:
			item.values = {"альфа бета", "café résumé", "日本語 テスト", "status overview panel"}
		}
	}

	keys := []Key(Query_Benchmark_Item){{getter = query_benchmark_values}}
	options := Options(Query_Benchmark_Item){keys = keys}
	results := make([dynamic]int, 0, ITEM_COUNT)
	defer delete(results)

	queries := [?]string{"cpa", "warmup", "zil", "žč", "113244", "аб", "z", "palette action"}
	expected_counts := [len(queries)]int{}

	// Warmup pass establishes peak arena commit and records exact per-query hit counts.
	for q, qi in queries {
		testing.expect_value(t, match_indices_into(&search, items, q, options, &results), Search_Error.None)
		testing.expect_value(t, search.scratch.total_used, uint(0))
		expected_counts[qi] = len(results)
	}
	testing.expect_value(t, expected_counts[0], 1000) // "cpa": 500 acronym + 500 closeness ("quiCk jumP flAsh")
	testing.expect_value(t, expected_counts[3], 500) // "žč"
	testing.expect_value(t, expected_counts[5], 500) // "аб"
	committed_after_warmup := search.scratch.curr_block.committed

	// 200 sustained queries must not grow committed memory, leave residual usage, or drift in results.
	for iter in 0 ..< 200 {
		qi := iter % len(queries)
		testing.expect_value(t, match_indices_into(&search, items, queries[qi], options, &results), Search_Error.None)
		testing.expect_value(t, len(results), expected_counts[qi])
		testing.expect_value(t, search.scratch.total_used, uint(0))
	}
	testing.expect_value(t, search.scratch.curr_block.committed, committed_after_warmup)
}

@(test)
throughput_benchmarks_suite :: proc(t: ^testing.T) {
	if !MATCH_SORTER_BENCHMARK {return}

	search: Search_Context
	testing.expect(t, search_context_init(&search) == nil)
	defer search_context_destroy(&search)

	items := make([]Query_Benchmark_Item, QUERY_BENCHMARK_CANDIDATES)
	defer delete(items)
	for &item, i in items {
		if i % 100 == 0 {
			item.values = {"command palette action", "žltý warmup 😀 routine", "charger station alpha", "exercise playback control"}
		} else {
			item.values = {"voice warmup routine", "timed transcript segment", "background worker pool", "exercise playback control"}
		}
	}
	keys := []Key(Query_Benchmark_Item){{getter = query_benchmark_values}}
	options := Options(Query_Benchmark_Item){keys = keys}
	results := make([dynamic]int, 0, QUERY_BENCHMARK_CANDIDATES)
	defer delete(results)

	// 1. ASCII query over 10k items x 4 values
	t0 := time.now()
	RUNS :: 10
	for _ in 0 ..< RUNS {
		testing.expect_value(t, match_indices_into(&search, items, "cpa", options, &results), Search_Error.None)
		testing.expect(t, len(results) > 0)
	}
	ascii_ns := time.duration_nanoseconds(time.since(t0)) / RUNS

	// 2. Unicode query over 10k items x 4 values (100 matches)
	t1 := time.now()
	for _ in 0 ..< RUNS {
		testing.expect_value(t, match_indices_into(&search, items, "žltý warmup 😀", options, &results), Search_Error.None)
		testing.expect_value(t, len(results), 100)
	}
	unicode_ns := time.duration_nanoseconds(time.since(t1)) / RUNS

	// 3. Direct SoA rank_value over 40k strings
	t2 := time.now()
	hits := 0
	for _ in 0 ..< RUNS {
		hits = 0
		for item in items {
			for v in item.values {
				if rank_value(v, "cpa") >= MATCHES {
					hits += 1
				}
			}
		}
		testing.expect_value(t, hits, 10200)
	}
	direct_ns := time.duration_nanoseconds(time.since(t2)) / RUNS

	// 4. Accent stripping throughput over 10k accented strings
	buf: [128]u8
	t3 := time.now()
	for _ in 0 ..< RUNS {
		for _ in 0 ..< QUERY_BENCHMARK_CANDIDATES {
			_, _ = remove_accents_into("Žilina-Čadca Crème Brûlée Station 42", buf[:])
		}
	}
	accent_ns := time.duration_nanoseconds(time.since(t3)) / RUNS

	fmt.printf(
		"[bench] ascii_10k_x4=%d.%02dms unicode_10k_x4=%d.%02dms direct_40k=%d.%02dms accents_10k=%d.%02dms hits=%d\n",
		ascii_ns / 1_000_000, (ascii_ns % 1_000_000) / 10_000,
		unicode_ns / 1_000_000, (unicode_ns % 1_000_000) / 10_000,
		direct_ns / 1_000_000, (direct_ns % 1_000_000) / 10_000,
		accent_ns / 1_000_000, (accent_ns % 1_000_000) / 10_000,
		hits,
	)
}
