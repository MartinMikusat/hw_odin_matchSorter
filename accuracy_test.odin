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
}
