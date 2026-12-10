package match_sorter

import "core:mem"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import mem_virtual "core:mem/virtual"

MATCH_SORTER_BENCHMARK :: #config(MATCH_SORTER_BENCHMARK, false)

Ranking :: f64

NO_MATCH            :: Ranking(0)
MATCHES              :: Ranking(1)
ACRONYM              :: Ranking(2)
CONTAINS             :: Ranking(3)
WORD_STARTS_WITH     :: Ranking(4)
STARTS_WITH          :: Ranking(5)
EQUAL                :: Ranking(6)
CASE_SENSITIVE_EQUAL :: Ranking(7)

Search_Error :: enum {
	None,
	Invalid_UTF8,
}

Search_Context :: struct {
	scratch:     mem_virtual.Arena,
	initialized: bool,
}

Prepared_Query :: struct {
	original:    string,
	lower:       string,
	lower_runes: []rune,
	is_ascii:    bool,
}

Key_Attributes :: struct {
	has_threshold: bool,
	threshold:     Ranking,
	has_max:       bool,
	max_ranking:   Ranking,
	has_min:       bool,
	min_ranking:   Ranking,
}

Ranking_Info :: struct {
	ranked_value:      string,
	rank:              Ranking,
	key_index:         int,
	has_key_threshold: bool,
	key_threshold:     Ranking,
}

Ranked_Index :: struct {
	item_index:         int,
	ranked_value:       string,
	rank:               Ranking,
	key_index:          int,
	has_key_threshold: bool,
	key_threshold:     Ranking,
}

Ranked_Result :: struct {
	items:     []Ranked_Index,
	allocator: mem.Allocator,
}

Extracted_Values_Kind :: enum {
	None,
	Single,
	Many,
}

Extracted_Values :: struct {
	kind:   Extracted_Values_Kind,
	single: string,
	many:   []string,
}

Key :: struct($T: typeid) {
	getter:     proc(item: ^T) -> Extracted_Values,
	attributes: Key_Attributes,
}

Options :: struct($T: typeid) {
	keys:          []Key(T),
	has_threshold: bool,
	threshold:     Ranking,
	base_sort:     proc(a, b: ^T, a_info, b_info: ^Ranked_Index) -> int,
	sorter:        proc(items: []T, ranked: ^[dynamic]Ranked_Index),
}

search_context_init :: proc(
	search: ^Search_Context,
	reserve_size := uint(mem.Gigabyte),
	commit_size := uint(mem.Megabyte),
) -> mem.Allocator_Error {
	if search == nil {return .Invalid_Pointer}
	if search.initialized {return nil}
	err := mem_virtual.arena_init_static(&search.scratch, reserve_size, commit_size)
	if err == nil {search.initialized = true}
	return err
}

search_context_destroy :: proc(search: ^Search_Context) {
	if search == nil || !search.initialized {return}
	mem_virtual.arena_destroy(&search.scratch)
	search^ = {}
}

search_scratch_allocator :: proc(search: ^Search_Context) -> mem.Allocator {
	assert(search != nil && search.initialized, "Search_Context must be initialized")
	return mem_virtual.arena_allocator(&search.scratch)
}

@(private)
search_temp_allocator_guard_end :: proc(previous: mem.Allocator) {
	context.temp_allocator = previous
}

@(private)
@(deferred_out=search_temp_allocator_guard_end)
search_temp_allocator_guard :: proc(scratch: mem.Allocator) -> mem.Allocator {
	previous := context.temp_allocator
	context.temp_allocator = scratch
	return previous
}

valid_utf8 :: proc(value: string) -> bool {
	offset := 0
	for offset < len(value) {
		r, width := utf8.decode_rune(value[offset:])
		if r == utf8.RUNE_ERROR && width == 1 {return false}
		offset += width
	}
	return true
}

single_value :: proc(value: string) -> Extracted_Values {
	return {kind = .Single, single = value}
}

many_values :: proc(values: []string) -> Extracted_Values {
	return {kind = .Many, many = values}
}

ranked_result_destroy :: proc(result: ^Ranked_Result) {
	if result == nil || result.items == nil {return}
	for item in result.items {delete(item.ranked_value, result.allocator)}
	delete(result.items, result.allocator)
	result^ = {}
}

match_indices :: proc(
	search: ^Search_Context,
	items: []$T,
	query: string,
	options: Options(T),
	allocator := context.allocator,
) -> ([]int, Search_Error) {
	scratch := search_scratch_allocator(search)
	temp := mem_virtual.arena_temp_begin(&search.scratch)
	defer mem_virtual.arena_temp_end(temp)
	search_temp_allocator_guard(scratch)
	ranked, search_error := rank_items(items, query, options, scratch)
	if search_error != .None {return nil, search_error}
	result := make([]int, len(ranked), allocator)
	for candidate, index in ranked {result[index] = candidate.item_index}
	return result, .None
}

match_indices_into :: proc(
	search: ^Search_Context,
	items: []$T,
	query: string,
	options: Options(T),
	result: ^[dynamic]int,
) -> Search_Error {
	assert(result != nil, "Result buffer must not be nil")
	scratch := search_scratch_allocator(search)
	temp := mem_virtual.arena_temp_begin(&search.scratch)
	defer mem_virtual.arena_temp_end(temp)
	search_temp_allocator_guard(scratch)
	ranked, search_error := rank_items(items, query, options, scratch)
	if search_error != .None {return search_error}
	clear(result)
	for candidate in ranked {append(result, candidate.item_index)}
	return .None
}

match_items :: proc(
	search: ^Search_Context,
	items: []$T,
	query: string,
	options: Options(T),
	allocator := context.allocator,
) -> ([]T, Search_Error) {
	indices, search_error := match_indices(search, items, query, options, allocator)
	if search_error != .None {return nil, search_error}
	defer delete(indices, allocator)
	result := make([]T, len(indices), allocator)
	for item_index, index in indices {result[index] = items[item_index]}
	return result, .None
}

match_with_rank_info :: proc(
	search: ^Search_Context,
	items: []$T,
	query: string,
	options: Options(T),
	allocator := context.allocator,
) -> (Ranked_Result, Search_Error) {
	scratch := search_scratch_allocator(search)
	temp := mem_virtual.arena_temp_begin(&search.scratch)
	defer mem_virtual.arena_temp_end(temp)
	search_temp_allocator_guard(scratch)
	ranked, search_error := rank_items(items, query, options, scratch)
	if search_error != .None {return {}, search_error}
	result := Ranked_Result{
		items = make([]Ranked_Index, len(ranked), allocator),
		allocator = allocator,
	}
	cloned_count := 0
	succeeded := false
	defer if !succeeded {
		for i in 0 ..< cloned_count {
			delete(result.items[i].ranked_value, allocator)
		}
		delete(result.items, allocator)
	}
	for candidate, index in ranked {
		result.items[index] = candidate
		result.items[index].ranked_value =
			strings.clone(candidate.ranked_value, allocator)
		cloned_count = index + 1
	}
	succeeded = true
	return result, .None
}

@(private)
rank_items :: proc(
	items: []$T,
	query: string,
	options: Options(T),
	allocator: mem.Allocator,
) -> ([]Ranked_Index, Search_Error) {
	if !valid_utf8(query) {return nil, .Invalid_UTF8}
	prepared_query := prepare_query(query, context.temp_allocator)
	initial_cap := min(len(items), 64)
	ranked := make([dynamic]Ranked_Index, 0, initial_cap, allocator)
	succeeded := false
	defer if !succeeded {delete(ranked)}
	threshold := MATCHES
	if options.has_threshold {threshold = options.threshold}

	for &item, item_index in items {
		best := Ranking_Info{rank = NO_MATCH, key_index = -1}
		if len(options.keys) == 0 {
			when T == string {
				if !valid_utf8(item) {return nil, .Invalid_UTF8}
				best.ranked_value = item
				best.rank = get_match_ranking_prepared(item, &prepared_query)
			}
		} else {
			flattened_key_index := 0
			key_loop: for key in options.keys {
				if key.getter == nil {continue}
				extracted := key.getter(&item)
				#partial switch extracted.kind {
				case .None:
					continue
				case .Single:
					if !valid_utf8(extracted.single) {
						return nil, .Invalid_UTF8
					}
					consider_ranking(
						extracted.single,
						&prepared_query,
						key.attributes,
						threshold,
						flattened_key_index,
						&best,
					)
					flattened_key_index += 1
				case .Many:
					for value in extracted.many {
						if !valid_utf8(value) {return nil, .Invalid_UTF8}
						consider_ranking(
							value,
							&prepared_query,
							key.attributes,
							threshold,
							flattened_key_index,
							&best,
						)
						flattened_key_index += 1
					}
				}
			}
		}

		item_threshold := threshold
		if best.has_key_threshold {item_threshold = best.key_threshold}
		if best.rank >= item_threshold {
			append(&ranked, Ranked_Index{
				item_index = item_index,
				ranked_value = best.ranked_value,
				rank = best.rank,
				key_index = best.key_index,
				has_key_threshold = best.has_key_threshold,
				key_threshold = best.key_threshold,
			})
		}
	}

	if options.sorter != nil {
		options.sorter(items, &ranked)
	} else {
		stable_sort(ranked[:], items, options.base_sort, allocator)
	}
	succeeded = true
	return ranked[:], .None
}

@(private)
consider_ranking :: proc(
	value: string,
	query: ^Prepared_Query,
	attributes: Key_Attributes,
	default_threshold: Ranking,
	key_index: int,
	best: ^Ranking_Info,
) {
	rank := get_match_ranking_prepared(value, query)
	if attributes.has_min && rank < attributes.min_ranking && rank >= MATCHES {
		rank = attributes.min_ranking
	}
	if attributes.has_max && rank > attributes.max_ranking {
		rank = attributes.max_ranking
	}
	key_threshold := attributes.threshold if attributes.has_threshold else default_threshold
	if rank < key_threshold {
		return
	}
	if rank > best.rank {
		best^ = {
			ranked_value = value,
			rank = rank,
			key_index = key_index,
			has_key_threshold = attributes.has_threshold,
			key_threshold = attributes.threshold,
		}
	}
}

@(private)
stable_sort :: proc(
	ranked: []Ranked_Index,
	items: []$T,
	base_sort: proc(a, b: ^T, a_info, b_info: ^Ranked_Index) -> int,
	allocator: mem.Allocator,
) {
	if len(ranked) < 2 {return}
	if len(ranked) <= 32 {
		for i := 1; i < len(ranked); i += 1 {
			cur := ranked[i]
			j := i - 1
			for j >= 0 && compare_ranked(&ranked[j], &cur, items, base_sort) > 0 {
				ranked[j + 1] = ranked[j]
				j -= 1
			}
			ranked[j + 1] = cur
		}
		return
	}
	buffer := make([]Ranked_Index, len(ranked), allocator)
	defer delete(buffer, allocator)
	source := ranked
	destination := buffer
	width := 1
	for width < len(ranked) {
		for start := 0; start < len(ranked); start += width*2 {
			middle := min(start+width, len(ranked))
			end := min(start+width*2, len(ranked))
			left, right, output := start, middle, start
			for left < middle && right < end {
				comparison := compare_ranked(
					&source[left],
					&source[right],
					items,
					base_sort,
				)
				if comparison <= 0 {
					destination[output] = source[left]
					left += 1
				} else {
					destination[output] = source[right]
					right += 1
				}
				output += 1
			}
			for left < middle {
				destination[output] = source[left]
				left += 1
				output += 1
			}
			for right < end {
				destination[output] = source[right]
				right += 1
				output += 1
			}
		}
		source, destination = destination, source
		width *= 2
	}
	if raw_data(source) != raw_data(ranked) {copy(ranked, source)}
}

@(private)
compare_ranked :: proc(
	a, b: ^Ranked_Index,
	items: []$T,
	base_sort: proc(a, b: ^T, a_info, b_info: ^Ranked_Index) -> int,
) -> int {
	if a.rank != b.rank {return -1 if a.rank > b.rank else 1}
	if a.key_index != b.key_index {
		return -1 if a.key_index < b.key_index else 1
	}
	if base_sort != nil {
		return base_sort(
			&items[a.item_index],
			&items[b.item_index],
			a,
			b,
		)
	}
	return strings.compare(a.ranked_value, b.ranked_value)
}

get_match_ranking :: proc(test_value, query: string) -> (Ranking, Search_Error) {
	if !valid_utf8(test_value) || !valid_utf8(query) {
		return NO_MATCH, .Invalid_UTF8
	}
	prepared_query := prepare_query(query, context.temp_allocator)
	return get_match_ranking_prepared(test_value, &prepared_query), .None
}

@(private)
STACK_RUNE_LIMIT :: 256

@(private)
decode_lower_runes :: proc(
	value: string,
	stack_buf: ^[STACK_RUNE_LIMIT]rune,
	allocator := context.temp_allocator,
) -> []rune {
	// Single-pass decode + lower directly into stack_buf; spill to allocator only if > STACK_RUNE_LIMIT.
	n := 0
	offset := 0
	for offset < len(value) {
		b := value[offset]
		r: rune
		if b < 0x80 {
			r = rune(fold_ascii(b))
			offset += 1
		} else {
			decoded, width := utf8.decode_rune(value[offset:])
			r = unicode.to_lower(decoded)
			offset += width
		}
		if n < STACK_RUNE_LIMIT {
			stack_buf[n] = r
			n += 1
		} else {
			dyn := make([dynamic]rune, STACK_RUNE_LIMIT + 1, max(STACK_RUNE_LIMIT * 2, len(value)), allocator)
			copy(dyn[:STACK_RUNE_LIMIT], stack_buf[:])
			dyn[STACK_RUNE_LIMIT] = r
			for offset < len(value) {
				nb := value[offset]
				if nb < 0x80 {
					append(&dyn, rune(fold_ascii(nb)))
					offset += 1
				} else {
					decoded, width := utf8.decode_rune(value[offset:])
					append(&dyn, unicode.to_lower(decoded))
					offset += width
				}
			}
			return dyn[:]
		}
	}
	return stack_buf[:n]
}

@(private)
get_match_ranking_prepared :: proc(
	test_value: string,
	query: ^Prepared_Query,
) -> Ranking {
	if query == nil {return NO_MATCH}
	if test_value == query.original {return CASE_SENSITIVE_EQUAL}
	if len(query.lower_runes) == 0 {return STARTS_WITH}

	// Fast zero-allocation ASCII path (single has_non_ascii scan).
	if query.is_ascii {
		if len(query.lower) > len(test_value) {return NO_MATCH}
		if !has_non_ascii(test_value) {
			return rank_lowered_ascii(test_value, query.lower)
		}
	}

	// Single-pass lower + decode into stack buffer (zero allocations up to STACK_RUNE_LIMIT).
	stack_runes: [STACK_RUNE_LIMIT]rune
	test_runes := decode_lower_runes(test_value, &stack_runes, context.temp_allocator)
	return rank_lowered_runes(test_runes, query.lower_runes)
}

@(private)
rank_lowered_runes :: proc(test_runes, needle_runes: []rune) -> Ranking {
	if len(needle_runes) > len(test_runes) {return NO_MATCH}
	if len(needle_runes) == 0 {
		return EQUAL if len(test_runes) == 0 else STARTS_WITH
	}
	first := index_of_runes(test_runes, needle_runes, 0)
	if len(test_runes) == len(needle_runes) && first == 0 {return EQUAL}
	if first == 0 {return STARTS_WITH}
	if first >= 0 {
		index := first
		for index >= 0 {
			if index > 0 && test_runes[index-1] == ' ' {
				return WORD_STARTS_WITH
			}
			index = index_of_runes(test_runes, needle_runes, index+1)
		}
		return CONTAINS
	}
	if len(needle_runes) == 1 {return NO_MATCH}
	if acronym_contains_runes(test_runes, needle_runes) {return ACRONYM}
	return get_closeness_ranking(test_runes, needle_runes)
}

prepare_query :: proc(
	query: string,
	allocator := context.temp_allocator,
) -> Prepared_Query {
	lower := strings.to_lower(query, allocator)
	lower_runes := utf8.string_to_runes(lower, allocator)
	is_ascii := !has_non_ascii(query)
	if is_ascii {
		for r in lower_runes {
			if r >= 0x80 {
				is_ascii = false
				break
			}
		}
	}
	return {
		original = query,
		lower = lower,
		lower_runes = lower_runes,
		is_ascii = is_ascii,
	}
}

prepared_query_destroy :: proc(query: ^Prepared_Query, allocator := context.allocator) {
	if query == nil {return}
	delete(query.lower, allocator)
	delete(query.lower_runes, allocator)
	query^ = {}
}

@(private)
acronym_contains_runes :: proc(value, needle: []rune) -> bool {
	if len(needle) == 0 {return true}
	for i := 0; i < len(value); i += 1 {
		cur := value[i]
		if cur == ' ' || cur == '-' {continue}
		prev_delim := i == 0 || value[i - 1] == ' ' || value[i - 1] == '-'
		if !prev_delim || cur != needle[0] {continue}

		matched := 1
		if matched == len(needle) {return true}
		for j := i + 1; j < len(value); j += 1 {
			c := value[j]
			if c == ' ' || c == '-' {continue}
			if value[j - 1] != ' ' && value[j - 1] != '-' {continue}
			if c != needle[matched] {break}
			matched += 1
			if matched == len(needle) {return true}
		}
	}
	return false
}

@(private)
index_of_runes :: proc(haystack, needle: []rune, start: int) -> int {
	if len(needle) == 0 {return start if start <= len(haystack) else -1}
	first := needle[0]
	limit := len(haystack) - len(needle)
	for index := start; index <= limit; index += 1 {
		if haystack[index] != first {continue}
		matches := true
		for offset := 1; offset < len(needle); offset += 1 {
			if haystack[index+offset] != needle[offset] {
				matches = false
				break
			}
		}
		if matches {return index}
	}
	return -1
}

@(private)
get_closeness_ranking :: proc(test, needle: []rune) -> Ranking {
	if len(needle) < 2 {return NO_MATCH}
	first := -1
	for i := 0; i < len(test); i += 1 {
		if test[i] == needle[0] {
			first = i
			break
		}
	}
	if first < 0 {return NO_MATCH}
	cursor := first + 1
	for i := 1; i < len(needle); i += 1 {
		found := -1
		for j := cursor; j < len(test); j += 1 {
			if test[j] == needle[i] {
				found = j
				break
			}
		}
		if found < 0 {return NO_MATCH}
		cursor = found + 1
	}
	spread := cursor - first - 1
	if spread <= 0 {return NO_MATCH}
	return MATCHES + 1.0 / Ranking(spread)
}
