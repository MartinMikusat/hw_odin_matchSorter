package match_sorter

import "core:strings"
import "core:testing"

@(test)
rank_value_and_get_match_ranking_agree_across_matrix :: proc(t: ^testing.T) {
	Case :: struct {
		value:    string,
		query:    string,
		expected: Ranking,
		exact:    bool,
	}

	cases := [?]Case{
		// Empty string edge cases
		{"", "", CASE_SENSITIVE_EQUAL, true},
		{"hello", "", STARTS_WITH, true},
		{"", "a", NO_MATCH, true},

		// Full ASCII ladder 7..0
		{"Alpha", "Alpha", CASE_SENSITIVE_EQUAL, true},
		{"Alpha", "alpha", EQUAL, true},
		{"Alpha Beta", "alp", STARTS_WITH, true},
		{"Alpha Beta", "bet", WORD_STARTS_WITH, true},
		{"Alpha Beta", "pha", CONTAINS, true},
		{"Alpha Beta Gamma", "abg", ACRONYM, true},
		{"Alpha Beta", "abta", MATCHES, false}, // > MATCHES && < ACRONYM
		{"Alpha", "z", NO_MATCH, true},
		{"Alpha", "x", NO_MATCH, true},

		// Consecutive delimiter acronyms
		{"foo - bar", "fb", ACRONYM, true},
		{"foo  bar", "fb", ACRONYM, true},
		{"--foo--bar--baz", "fbb", ACRONYM, true},
		{"alpha - beta - gamma", "bg", ACRONYM, true},

		// Single-character non-substring must not match
		{"abcdef", "z", NO_MATCH, true},
		{"αβγ", "ω", NO_MATCH, true},
		{"привет", "я", NO_MATCH, true},

		// Multi-byte UTF-8 false-positive prevention (shared UTF-8 lead bytes)
		// 'а' (D0 B0) vs 'б' (D0 B1), 'в' (D0 B2) vs 'г' (D0 B3)
		{"абв", "гд", NO_MATCH, true},
		{"альфа бета", "гд", NO_MATCH, true},
		{"альфа бета", "аб", ACRONYM, true},
		{"Альфа Бета", "альфа бета", EQUAL, true},
		{"Альфа Бета", "бета", WORD_STARTS_WITH, true},
		{"éàü", "îô", NO_MATCH, true},
		{"Žilina Čadca", "žč", ACRONYM, true},
		{"Žilina - Čadca", "žč", ACRONYM, true},
		{"日本語 テスト", "テス", WORD_STARTS_WITH, true},
		{"😀 warmup routine", "😀w", ACRONYM, true},
	}

	for tc in cases {
		r_fast := rank_value(tc.value, tc.query)
		r_full, err := get_match_ranking(tc.value, tc.query)
		testing.expect_value(t, err, Search_Error.None)
		testing.expect_value(t, r_fast, r_full)
		if tc.exact {
			testing.expect_value(t, r_fast, tc.expected)
		} else {
			testing.expect(t, r_fast > MATCHES && r_fast < ACRONYM)
		}
	}
}

@(test)
closeness_ranking_prefers_tighter_spread_and_matches_across_apis :: proc(t: ^testing.T) {
	tight := rank_value("a_b_c", "abc")
	medium := rank_value("a__b__c", "abc")
	wide := rank_value("a____b____c", "abc")

	testing.expect(t, tight > medium)
	testing.expect(t, medium > wide)
	testing.expect(t, wide > MATCHES)
	testing.expect(t, tight < ACRONYM)

	// Same ordering for non-ASCII runes
	u_tight := rank_value("ж_ш_щ", "жшщ")
	u_wide := rank_value("ж____ш____щ", "жшщ")
	testing.expect(t, u_tight > u_wide)
	testing.expect(t, u_wide > MATCHES)
	testing.expect(t, u_tight < ACRONYM)

	// Parity with get_match_ranking
	r_u_tight, err1 := get_match_ranking("ж_ш_щ", "жшщ")
	r_u_wide, err2 := get_match_ranking("ж____ш____щ", "жшщ")
	testing.expect_value(t, err1, Search_Error.None)
	testing.expect_value(t, err2, Search_Error.None)
	testing.expect_value(t, u_tight, r_u_tight)
	testing.expect_value(t, u_wide, r_u_wide)
}

@(test)
long_strings_beyond_stack_rune_limit_rank_accurately :: proc(t: ^testing.T) {
	prefix := strings.repeat("a", STACK_RUNE_LIMIT + 40, context.temp_allocator)
	long_ascii := strings.concatenate({prefix, " needle"}, context.temp_allocator)
	long_unicode := strings.concatenate({prefix, " žltý"}, context.temp_allocator)

	testing.expect_value(t, rank_value(long_ascii, "needle"), WORD_STARTS_WITH)
	r1, err1 := get_match_ranking(long_ascii, "needle")
	testing.expect_value(t, err1, Search_Error.None)
	testing.expect_value(t, r1, WORD_STARTS_WITH)

	testing.expect_value(t, rank_value(long_unicode, "žltý"), WORD_STARTS_WITH)
	r2, err2 := get_match_ranking(long_unicode, "žltý")
	testing.expect_value(t, err2, Search_Error.None)
	testing.expect_value(t, r2, WORD_STARTS_WITH)
}

@(test)
accent_stripping_covers_latin_cyrillic_ligatures_and_combining_marks :: proc(t: ^testing.T) {
	buf: [256]u8

	s1, ok1 := remove_accents_into("Crème brûlée à la carte", buf[:])
	testing.expect(t, ok1)
	testing.expect_value(t, s1, "Creme brulee a la carte")

	s2, ok2 := remove_accents_into("Ægir Œuvre Ĳssel Þorn", buf[:])
	testing.expect(t, ok2)
	testing.expect_value(t, s2, "AEgir OEuvre IJssel THorn")

	// Decomposed combining marks (e + U+0301, n + U+0303)
	s3, ok3 := remove_accents_into("Cafe\u0301 man\u0303ana", buf[:])
	testing.expect(t, ok3)
	testing.expect_value(t, s3, "Cafe manana")

	// Cyrillic ё/й/ѓ/ќ
	s4, ok4 := remove_accents_into("Ёлка Йод Ѓ Ќ", buf[:])
	testing.expect(t, ok4)
	testing.expect_value(t, s4, "Елка Иод Г К")

	// Allocating convenience helper
	owned := remove_accents("Žilina-Čadca", context.allocator)
	defer delete(owned)
	testing.expect_value(t, owned, "Zilina-Cadca")

	// Lowercase ligatures, lowercase Cyrillic, uppercase Ł -> L, and combining boundary U+0370
	s5, ok5 := remove_accents_into("æ œ ĳ þ ё й ѓ ќ Ł ł ƒ", buf[:])
	testing.expect(t, ok5)
	testing.expect_value(t, s5, "ae oe ij th е и г к L l f")

	// Exact-fit and zero-length buffer bounds
	exact2: [2]u8
	s_ex, ok_ex := remove_accents_into("Æ", exact2[:])
	testing.expect(t, ok_ex)
	testing.expect_value(t, s_ex, "AE")
	short1: [1]u8
	s_sh, ok_sh := remove_accents_into("Æ", short1[:])
	testing.expect(t, !ok_sh)
	testing.expect_value(t, s_sh, "")
	empty_buf: [0]u8
	s_em, ok_em := remove_accents_into("", empty_buf[:])
	testing.expect(t, ok_em)
	testing.expect_value(t, s_em, "")
	_, ok_em_fail := remove_accents_into("a", empty_buf[:])
	testing.expect(t, !ok_em_fail)
	testing.expect_value(t, remove_accents("", context.allocator), "")
}

@(test)
invalid_utf8_rejected_by_fast_primitives_and_accent_stripping :: proc(t: ^testing.T) {
	bad_bytes := [?]byte{0xff}
	bad := transmute(string)bad_bytes[:]
	testing.expect_value(t, rank_value(bad, bad), NO_MATCH)
	testing.expect_value(t, rank_value(bad, "\uFFFD"), NO_MATCH)
	testing.expect_value(t, rank_lowered(bad, "\uFFFD"), NO_MATCH)
	_, err := get_match_ranking(bad, "valid")
	testing.expect_value(t, err, Search_Error.Invalid_UTF8)

	buf: [16]u8
	s, ok := remove_accents_into(bad, buf[:])
	testing.expect(t, !ok)
	testing.expect_value(t, s, "")
	testing.expect_value(t, remove_accents(bad, context.allocator), "")

	// Adversarial sweep over all 256 single-byte values must never panic.
	for b in 0 ..< 256 {
		one := [1]byte{u8(b)}
		str := transmute(string)one[:]
		_ = rank_value(str, "a")
		_ = rank_lowered(str, "a")
		_, _ = remove_accents_into(str, buf[:])
	}
}

@(test)
stack_rune_limit_exact_boundaries_255_256_257 :: proc(t: ^testing.T) {
	for n in ([3]int{STACK_RUNE_LIMIT - 1, STACK_RUNE_LIMIT, STACK_RUNE_LIMIT + 1}) {
		// ASCII value of exact length n ending with " xyz"
		pad := strings.repeat("a", n - 4, context.temp_allocator)
		val_ascii := strings.concatenate({pad, " xyz"}, context.temp_allocator)
		testing.expect_value(t, rank_value(val_ascii, "xyz"), WORD_STARTS_WITH)
		r1, err1 := get_match_ranking(val_ascii, "xyz")
		testing.expect_value(t, err1, Search_Error.None)
		testing.expect_value(t, r1, WORD_STARTS_WITH)

		// Unicode value of exact rune length n ending with " žčý"
		val_uni := strings.concatenate({pad, " žčý"}, context.temp_allocator)
		testing.expect_value(t, rank_value(val_uni, "žčý"), WORD_STARTS_WITH)
		r2, err2 := get_match_ranking(val_uni, "žčý")
		testing.expect_value(t, err2, Search_Error.None)
		testing.expect_value(t, r2, WORD_STARTS_WITH)

		// Query of exact length n matching identical value
		testing.expect_value(t, rank_value(val_uni, val_uni), CASE_SENSITIVE_EQUAL)
		r3, err3 := get_match_ranking(val_uni, val_uni)
		testing.expect_value(t, err3, Search_Error.None)
		testing.expect_value(t, r3, CASE_SENSITIVE_EQUAL)
	}
}

@(test)
min_max_ranking_thresholds_nil_getters_empty_items_and_lifecycle :: proc(t: ^testing.T) {
	// Lifecycle edge cases: nil init, double init, nil destroy, re-init after destroy
	testing.expect(t, search_context_init(nil) != nil)
	search_context_destroy(nil)
	ranked_result_destroy(nil)

	search: Search_Context
	testing.expect(t, search_context_init(&search) == nil)
	testing.expect(t, search_context_init(&search) == nil) // idempotent
	search_context_destroy(&search)
	search_context_destroy(&search) // idempotent
	testing.expect(t, search_context_init(&search) == nil) // re-init works
	defer search_context_destroy(&search)

	// prepared_query_destroy is clean under tracking allocator
	pq := prepare_query("Alpha", context.allocator)
	prepared_query_destroy(&pq, context.allocator)
	prepared_query_destroy(nil, context.allocator)

	// Empty items slice across all 4 match_* APIs
	empty_items: []string
	idx, e1 := match_indices(&search, empty_items, "a", Options(string){})
	defer delete(idx)
	testing.expect_value(t, e1, Search_Error.None)
	testing.expect_value(t, len(idx), 0)

	its, e2 := match_items(&search, empty_items, "a", Options(string){})
	defer delete(its)
	testing.expect_value(t, e2, Search_Error.None)
	testing.expect_value(t, len(its), 0)

	ri, e3 := match_with_rank_info(&search, empty_items, "a", Options(string){})
	defer ranked_result_destroy(&ri)
	testing.expect_value(t, e3, Search_Error.None)
	testing.expect_value(t, len(ri.items), 0)

	into := make([dynamic]int)
	defer delete(into)
	append(&into, 42)
	testing.expect_value(t, match_indices_into(&search, empty_items, "a", Options(string){}, &into), Search_Error.None)
	testing.expect_value(t, len(into), 0)

	// min_ranking + max_ranking sequential clamping & NO_MATCH not boosted
	Rec :: struct {
		name: string,
	}
	get_name :: proc(r: ^Rec) -> Extracted_Values {return single_value(r.name)}
	get_none :: proc(r: ^Rec) -> Extracted_Values {return {kind = .None}}

	recs := []Rec{{"Alpha Beta"}, {"zzzz"}}
	keys := []Key(Rec){
		{getter = nil},
		{getter = get_none},
		{
			getter = get_name,
			attributes = {
				has_min = true,
				min_ranking = EQUAL,
				has_max = true,
				max_ranking = CONTAINS,
			},
		},
	}
	res, err := match_with_rank_info(&search, recs, "abta", Options(Rec){keys = keys})
	defer ranked_result_destroy(&res)
	testing.expect_value(t, err, Search_Error.None)
	// "Alpha Beta" matches via closeness -> boosted to EQUAL (6), then clamped to CONTAINS (3).
	// "zzzz" has NO_MATCH -> must NOT be boosted by min_ranking.
	testing.expect_value(t, len(res.items), 1)
	testing.expect_value(t, res.items[0].item_index, 0)
	testing.expect_value(t, res.items[0].rank, CONTAINS)
}

@(test)
stable_sort_preserves_input_order_across_insertion_and_merge_thresholds :: proc(t: ^testing.T) {
	search: Search_Context
	testing.expect(t, search_context_init(&search) == nil)
	defer search_context_destroy(&search)

	zero_base_sort :: proc(a, b: ^string, a_info, b_info: ^Ranked_Index) -> int {
		return 0
	}

	// Test N=17 (insertion sort <= 32) and N=40 (merge sort > 32)
	for n in ([2]int{17, 40}) {
		items := make([]string, n)
		defer delete(items)
		for i in 0 ..< n {
			items[i] = "same"
		}
		indices, err := match_indices(&search, items, "same", Options(string){base_sort = zero_base_sort})
		defer delete(indices)
		testing.expect_value(t, err, Search_Error.None)
		testing.expect_value(t, len(indices), n)
		for i in 0 ..< n {
			testing.expect_value(t, indices[i], i)
		}
	}
}
