// Role: Allocation-free accent stripping and fast string ranking primitives for match_sorter.
// Wiring: Shared by high-level `match_*` callers and SoA / incremental callers such as `hw_delta_support`.
package match_sorter

import "core:strings"
import "core:unicode/utf8"

// remove_accents_into writes `value` with diacritics and accented Latin/Cyrillic
// characters folded to base characters into caller-provided `buffer`. Returns
// `ok = false` if `buffer` is too small.
remove_accents_into :: proc(value: string, buffer: []u8) -> (normalized: string, ok: bool) {
	write_index := 0
	for current_rune in value {
		if replacement, mapped := accent_replacement(current_rune); mapped {
			if len(replacement) > len(buffer) - write_index {
				return "", false
			}
			copy(buffer[write_index:], transmute([]u8)replacement)
			write_index += len(replacement)
			continue
		}
		encoded, width := utf8.encode_rune(current_rune)
		if width > len(buffer) - write_index {
			return "", false
		}
		copy(buffer[write_index:], encoded[:width])
		write_index += width
	}
	return string(buffer[:write_index]), true
}

// remove_accents returns a newly allocated string with accents stripped.
remove_accents :: proc(value: string, allocator := context.temp_allocator) -> string {
	buf := make([]u8, max(1, len(value) * 2), allocator)
	normalized, ok := remove_accents_into(value, buf)
	if !ok {
		delete(buf, allocator)
		buf = make([]u8, max(1, len(value) * 4), allocator)
		normalized, _ = remove_accents_into(value, buf)
	}
	return normalized
}

accent_replacement :: proc(value: rune) -> (replacement: string, mapped: bool) {
	switch value {
	case 0x0300..=0x036f:
		return "", true
	case 'À', 'Á', 'Â', 'Ã', 'Ä', 'Å', 'Ấ', 'Ắ', 'Ẳ', 'Ẵ', 'Ặ', 'Ầ', 'Ằ', 'Ȃ', 'Ả', 'Ạ', 'Ẩ', 'Ẫ', 'Ậ', 'Ā', 'Ă', 'Ą', 'Ǎ', 'Ǻ', 'Ȁ':
		return "A", true
	case 'à', 'á', 'â', 'ã', 'ä', 'å', 'ấ', 'ắ', 'ẳ', 'ẵ', 'ặ', 'ầ', 'ằ', 'ȃ', 'ả', 'ạ', 'ẩ', 'ẫ', 'ậ', 'ā', 'ă', 'ą', 'ǎ', 'ǻ', 'ȁ':
		return "a", true
	case 'Æ', 'Ǽ':
		return "AE", true
	case 'æ', 'ǽ':
		return "ae", true
	case 'Ç', 'Ḉ', 'Ć', 'Ĉ', 'Ċ', 'Č':
		return "C", true
	case 'ç', 'ḉ', 'ć', 'ĉ', 'ċ', 'č':
		return "c", true
	case 'Ð', 'Ď', 'Đ', 'Ḑ':
		return "D", true
	case 'ð', 'ď', 'đ', 'ḑ':
		return "d", true
	case 'È', 'É', 'Ê', 'Ë', 'Ế', 'Ḗ', 'Ề', 'Ḕ', 'Ḝ', 'Ȇ', 'Ẻ', 'Ẽ', 'Ẹ', 'Ể', 'Ễ', 'Ệ', 'Ē', 'Ĕ', 'Ė', 'Ę', 'Ě', 'Ȅ', 'Ȩ', 'Ɛ':
		return "E", true
	case 'è', 'é', 'ê', 'ë', 'ế', 'ḗ', 'ề', 'ḕ', 'ḝ', 'ȇ', 'ẻ', 'ẽ', 'ẹ', 'ể', 'ễ', 'ệ', 'ē', 'ĕ', 'ė', 'ę', 'ě', 'ȅ', 'ȩ', 'ɛ':
		return "e", true
	case 'ƒ':
		return "f", true
	case 'Ĝ', 'Ǵ', 'Ğ', 'Ġ', 'Ģ', 'Ǧ':
		return "G", true
	case 'ĝ', 'ǵ', 'ğ', 'ġ', 'ģ', 'ǧ':
		return "g", true
	case 'Ĥ', 'Ħ', 'Ḫ', 'Ȟ', 'Ḩ':
		return "H", true
	case 'ĥ', 'ħ', 'ḫ', 'ȟ', 'ḩ':
		return "h", true
	case 'Ì', 'Í', 'Î', 'Ï', 'Ḯ', 'Ȋ', 'Ỉ', 'Ị', 'Ĩ', 'Ī', 'Ĭ', 'Į', 'İ', 'Ǐ', 'Ȉ', 'Ɨ':
		return "I", true
	case 'ì', 'í', 'î', 'ï', 'ḯ', 'ȋ', 'ỉ', 'ị', 'ĩ', 'ī', 'ĭ', 'į', 'ı', 'ǐ', 'ȉ', 'ɨ':
		return "i", true
	case 'Ĳ':
		return "IJ", true
	case 'ĳ':
		return "ij", true
	case 'Ĵ':
		return "J", true
	case 'ĵ', 'ǰ':
		return "j", true
	case 'Ķ', 'Ḱ', 'Ǩ':
		return "K", true
	case 'ķ', 'ḱ', 'ǩ':
		return "k", true
	case 'Ĺ', 'Ļ', 'Ľ', 'Ŀ':
		return "L", true
	case 'ĺ', 'ļ', 'ľ', 'ŀ', 'Ł', 'ł':
		return "l", true
	case 'Ḿ':
		return "M", true
	case 'ḿ':
		return "m", true
	case 'Ñ', 'Ń', 'Ņ', 'Ň', 'Ǹ':
		return "N", true
	case 'ñ', 'ń', 'ņ', 'ň', 'ŉ', 'ǹ':
		return "n", true
	case 'Ò', 'Ó', 'Ô', 'Õ', 'Ö', 'Ø', 'Ố', 'Ṍ', 'Ṓ', 'Ȏ', 'Ỏ', 'Ọ', 'Ổ', 'Ỗ', 'Ộ', 'Ờ', 'Ở', 'Ỡ', 'Ớ', 'Ợ', 'Ō', 'Ŏ', 'Ő', 'Ơ', 'Ǒ', 'Ǿ', 'Ồ', 'Ṑ', 'Ȍ':
		return "O", true
	case 'ò', 'ó', 'ô', 'õ', 'ö', 'ø', 'ố', 'ṍ', 'ṓ', 'ȏ', 'ỏ', 'ọ', 'ổ', 'ỗ', 'ộ', 'ờ', 'ở', 'ỡ', 'ớ', 'ợ', 'ō', 'ŏ', 'ő', 'ơ', 'ǒ', 'ǿ', 'ồ', 'ṑ', 'ȍ':
		return "o", true
	case 'Œ':
		return "OE", true
	case 'œ':
		return "oe", true
	case 'Ṕ':
		return "P", true
	case 'ṕ':
		return "p", true
	case 'Ŕ', 'Ŗ', 'Ř', 'Ȑ', 'Ȓ':
		return "R", true
	case 'ŕ', 'ŗ', 'ř', 'ȑ', 'ȓ':
		return "r", true
	case 'Ś', 'Ŝ', 'Ş', 'Ș', 'Š', 'Ṥ', 'Ṧ':
		return "S", true
	case 'ś', 'ŝ', 'ş', 'ș', 'š', 'ṥ', 'ṧ', 'ſ':
		return "s", true
	case 'Ţ', 'Ț', 'Ť', 'Ŧ':
		return "T", true
	case 'ţ', 'ț', 'ť', 'ŧ':
		return "t", true
	case 'Þ':
		return "TH", true
	case 'þ':
		return "th", true
	case 'Ù', 'Ú', 'Û', 'Ü', 'Ủ', 'Ụ', 'Ử', 'Ữ', 'Ự', 'Ũ', 'Ū', 'Ŭ', 'Ů', 'Ű', 'Ų', 'Ȗ', 'Ư', 'Ǔ', 'Ǖ', 'Ǘ', 'Ǚ', 'Ǜ', 'Ứ', 'Ṹ', 'Ừ', 'Ȕ':
		return "U", true
	case 'ù', 'ú', 'û', 'ü', 'ủ', 'ụ', 'ử', 'ữ', 'ự', 'ũ', 'ū', 'ŭ', 'ů', 'ű', 'ų', 'ȗ', 'ư', 'ǔ', 'ǖ', 'ǘ', 'ǚ', 'ǜ', 'ứ', 'ṹ', 'ừ', 'ȕ':
		return "u", true
	case 'Ŵ', 'Ẃ', 'Ẁ':
		return "W", true
	case 'ŵ', 'ẃ', 'ẁ':
		return "w", true
	case 'Ý', 'Ŷ', 'Ÿ', 'Ỳ':
		return "Y", true
	case 'ý', 'ÿ', 'ŷ', 'ỳ':
		return "y", true
	case 'Ź', 'Ż', 'Ž':
		return "Z", true
	case 'ź', 'ż', 'ž':
		return "z", true
	case 'Ѓ':
		return "Г", true
	case 'ѓ':
		return "г", true
	case 'Ќ':
		return "К", true
	case 'ќ':
		return "к", true
	case 'Й':
		return "И", true
	case 'й':
		return "и", true
	case 'Ё':
		return "Е", true
	case 'ё':
		return "е", true
	}
	return "", false
}

// rank_value computes the match-sorter 0..7 rank of `value` against `term`.
// ASCII inputs are folded byte-wise with zero allocations; non-ASCII inputs
// use rune-exact ranking (stack-buffered for normal string lengths).
rank_value :: proc(value, term: string) -> Ranking {
	if value == term {
		return CASE_SENSITIVE_EQUAL
	}
	if len(term) == 0 {
		return STARTS_WITH
	}
	if !has_non_ascii(value) && !has_non_ascii(term) {
		return rank_lowered_ascii(value, term)
	}
	v := strings.to_lower(value, context.temp_allocator)
	t := strings.to_lower(term, context.temp_allocator)
	return rank_lowered_unicode(v, t)
}

// rank_lowered computes the match-sorter rank when `value` and `term` are
// already lower-cased (or ASCII). Pure ASCII inputs perform zero allocations
// and zero copies; non-ASCII inputs use rune-exact ranking.
rank_lowered :: proc(value, term: string) -> Ranking {
	if !has_non_ascii(value) && !has_non_ascii(term) {
		return rank_lowered_ascii(value, term)
	}
	return rank_lowered_unicode(value, term)
}

@(private)
rank_lowered_ascii :: proc(value, term: string) -> Ranking {
	if len(term) > len(value) {
		return NO_MATCH
	}
	if equal_folded(value, term) {
		return EQUAL
	}
	if starts_with_folded(value, term) {
		return STARTS_WITH
	}
	if word_starts_with_folded(value, term) {
		return WORD_STARTS_WITH
	}
	if contains_folded(value, term) {
		return CONTAINS
	}
	if len(term) == 1 {
		return NO_MATCH
	}
	if acronym_contains_folded(value, term) {
		return ACRONYM
	}
	return closeness_rank_folded(value, term)
}

@(private="file")
rank_lowered_unicode :: proc(value, term: string) -> Ranking {
	v_count := utf8.rune_count_in_string(value)
	t_count := utf8.rune_count_in_string(term)
	if t_count > v_count {
		return NO_MATCH
	}
	v_stack: [STACK_RUNE_LIMIT]rune
	t_stack: [STACK_RUNE_LIMIT]rune
	v_runes: []rune
	t_runes: []rune
	if v_count <= STACK_RUNE_LIMIT {
		n := 0
		for r in value {
			v_stack[n] = r
			n += 1
		}
		v_runes = v_stack[:n]
	} else {
		v_runes = utf8.string_to_runes(value, context.temp_allocator)
	}
	if t_count <= STACK_RUNE_LIMIT {
		n := 0
		for r in term {
			t_stack[n] = r
			n += 1
		}
		t_runes = t_stack[:n]
	} else {
		t_runes = utf8.string_to_runes(term, context.temp_allocator)
	}
	return rank_lowered_runes(v_runes, t_runes)
}

@(private)
fold_ascii :: proc(value: u8) -> u8 {
	if value >= 'A' && value <= 'Z' {
		return value + ('a' - 'A')
	}
	return value
}

@(private)
has_non_ascii :: proc(value: string) -> bool {
	for b in transmute([]u8)value {
		if b >= 0x80 {
			return true
		}
	}
	return false
}

@(private="file")
equal_folded :: proc(left, right: string) -> bool {
	if len(left) != len(right) {
		return false
	}
	for i in 0 ..< len(left) {
		if fold_ascii(left[i]) != fold_ascii(right[i]) {
			return false
		}
	}
	return true
}

@(private="file")
starts_with_folded :: proc(value, prefix: string) -> bool {
	if len(prefix) > len(value) {
		return false
	}
	return equal_folded(value[:len(prefix)], prefix)
}

@(private="file")
contains_folded :: proc(value, needle: string) -> bool {
	if len(needle) == 0 {
		return true
	}
	if len(needle) > len(value) {
		return false
	}
	last_start := len(value) - len(needle)
	for start in 0 ..= last_start {
		if equal_folded(value[start:start + len(needle)], needle) {
			return true
		}
	}
	return false
}

@(private="file")
word_starts_with_folded :: proc(value, term: string) -> bool {
	if len(term) == 0 || len(term) + 1 > len(value) {
		return false
	}
	last_start := len(value) - len(term)
	for start in 1 ..= last_start {
		if value[start - 1] == ' ' && equal_folded(value[start:start + len(term)], term) {
			return true
		}
	}
	return false
}

@(private="file")
acronym_contains_folded :: proc(value, term: string) -> bool {
	if len(term) == 0 {
		return true
	}
	for value_index in 0 ..< len(value) {
		cur := value[value_index]
		if cur == ' ' || cur == '-' {
			continue
		}
		is_acronym_char := value_index == 0 || value[value_index - 1] == ' ' || value[value_index - 1] == '-'
		if !is_acronym_char || fold_ascii(cur) != fold_ascii(term[0]) {
			continue
		}
		term_index := 1
		if term_index == len(term) {
			return true
		}
		for next_index in value_index + 1 ..< len(value) {
			c := value[next_index]
			if c == ' ' || c == '-' {
				continue
			}
			if value[next_index - 1] != ' ' && value[next_index - 1] != '-' {
				continue
			}
			if fold_ascii(c) != fold_ascii(term[term_index]) {
				break
			}
			term_index += 1
			if term_index == len(term) {
				return true
			}
		}
	}
	return false
}

@(private="file")
closeness_rank_folded :: proc(value, term: string) -> Ranking {
	if len(term) == 0 {
		return MATCHES
	}
	matching_count := 0
	value_index := 0
	first_index := -1
	for term_index in 0 ..< len(term) {
		found_index := -1
		for search_index in value_index ..< len(value) {
			if fold_ascii(value[search_index]) == fold_ascii(term[term_index]) {
				found_index = search_index
				break
			}
		}
		if found_index < 0 {
			return NO_MATCH
		}
		if first_index < 0 {
			first_index = found_index
		}
		matching_count += 1
		value_index = found_index + 1
	}
	spread := value_index - first_index - 1
	if spread <= 0 {
		return NO_MATCH
	}
	return MATCHES + (Ranking(matching_count) / Ranking(len(term))) / Ranking(spread)
}
