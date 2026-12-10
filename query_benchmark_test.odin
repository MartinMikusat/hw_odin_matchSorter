package match_sorter

import "core:fmt"
import "core:testing"
import "core:time"
import mem_virtual "core:mem/virtual"

QUERY_BENCHMARK_CANDIDATES :: 10_000
QUERY_BENCHMARK_EXTRACTED_VALUES :: 4

Query_Benchmark_Item :: struct {
	values: [QUERY_BENCHMARK_EXTRACTED_VALUES]string,
}

query_benchmark_values :: proc(item: ^Query_Benchmark_Item) -> Extracted_Values {
	return many_values(item.values[:])
}

@(test)
prepared_query_benchmark :: proc(t: ^testing.T) {
	if !MATCH_SORTER_BENCHMARK { return }
	search: Search_Context
	testing.expect(t, search_context_init(&search) == nil)
	defer search_context_destroy(&search)
	items := make([]Query_Benchmark_Item, QUERY_BENCHMARK_CANDIDATES)
	defer delete(items)
	for &item, i in items {
		if i % 100 == 0 {
			item.values = {
				"žltý warmup 😀 routine",
				"timed transcript segment",
				"command palette action",
				"exercise playback control",
			}
		} else {
			item.values = {
				"voice warmup routine",
				"timed transcript segment",
				"command palette action",
				"exercise playback control",
			}
		}
	}
	keys := []Key(Query_Benchmark_Item){{getter=query_benchmark_values}}
	options := Options(Query_Benchmark_Item){keys=keys}
	temp := mem_virtual.arena_temp_begin(&search.scratch)
	defer mem_virtual.arena_temp_end(temp)
	scratch := search_scratch_allocator(&search)
	previous_temp := context.temp_allocator
	defer context.temp_allocator = previous_temp
	context.temp_allocator = scratch
	used_before := search.scratch.total_used
	started := time.now()
	ranked, search_error := rank_items(
		items,
		"žltý warmup 😀",
		options,
		scratch,
	)
	testing.expect_value(t, search_error, Search_Error.None)
	testing.expect_value(t, len(ranked), QUERY_BENCHMARK_CANDIDATES / 100)
	elapsed := time.since(started)
	fmt.printf(
		"[query-benchmark] candidates=%d extracted_values=%d scratch_bytes=%d elapsed_ns=%d matches=%d\n",
		len(items),
		len(items) * QUERY_BENCHMARK_EXTRACTED_VALUES,
		search.scratch.total_used - used_before,
		time.duration_nanoseconds(elapsed),
		len(ranked),
	)
}
