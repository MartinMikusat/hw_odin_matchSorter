// Role: Allocation-free accent stripping and fast string ranking primitives.
// Wiring: Used directly by SoA / incremental callers (e.g. `hw_delta_support`) and internally by `match_sorter.odin`.
package match_sorter

import "core:strings"
import "core:unicode/utf8"

// remove_accents_into writes `value` with diacritics and accented Latin/Cyrillic
// characters folded to base characters into caller-provided `buffer`. Returns
// `ok = false` if `value` contains invalid UTF-8 or if `buffer` is too small.
remove_accents_into :: proc(value: string, buffer: []u8) -> (normalized: string, ok: bool) {
	write_index := 0
	offset := 0
	for offset < len(value) {
		b := value[offset]
		if b < 0x80 {
			if write_index >= len(buffer) {
				return "", false
			}
			buffer[write_index] = b
			write_index += 1
			offset += 1
			continue
		}
		current_rune, width := utf8.decode_rune(value[offset:])
		if current_rune == utf8.RUNE_ERROR && width == 1 {
			return "", false
		}
		offset += width
		if replacement, mapped := accent_replacement(current_rune); mapped {
			if len(replacement) > len(buffer) - write_index {
				return "", false
			}
			copy(buffer[write_index:], transmute([]u8)replacement)
			write_index += len(replacement)
			continue
		}
		encoded, enc_width := utf8.encode_rune(current_rune)
		if enc_width > len(buffer) - write_index {
			return "", false
		}
		copy(buffer[write_index:], encoded[:enc_width])
		write_index += enc_width
	}
	return string(buffer[:write_index]), true
}

// remove_accents returns an exact-sized newly allocated string with accents stripped,
// owned by `allocator`. Returns `""` on empty or invalid UTF-8 input.
remove_accents :: proc(value: string, allocator := context.temp_allocator) -> string {
	if len(value) == 0 {
		return ""
	}
	stack_buf: [512]u8
	if len(value) <= len(stack_buf) {
		if normalized, ok := remove_accents_into(value, stack_buf[:]); ok {
			return strings.clone(normalized, allocator)
		}
		if !valid_utf8(value) {
			return ""
		}
	}
	if !valid_utf8(value) {
		return ""
	}
	// Valid UTF-8 accent stripping never exceeds input byte length (every 2-byte
	// replacement comes from a >= 2-byte UTF-8 rune, and combining marks shrink).
	buf := make([]u8, len(value), context.temp_allocator)
	normalized, ok := remove_accents_into(value, buf)
	if !ok {
		buf = make([]u8, len(value) * 2, context.temp_allocator)
		normalized, ok = remove_accents_into(value, buf)
		if !ok {
			return ""
		}
	}
	return strings.clone(normalized, allocator)
}

@(private)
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
	case 'Ĺ', 'Ļ', 'Ľ', 'Ŀ', 'Ł':
		return "L", true
	case 'ĺ', 'ļ', 'ľ', 'ŀ', 'ł':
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
// Pure ASCII inputs fold byte-wise with zero allocations; non-ASCII inputs
// validate UTF-8 and decode/lower directly into stack rune buffers (zero
// allocations up to 256 runes). Invalid UTF-8 returns `NO_MATCH`.
rank_value :: proc(value, term: string) -> Ranking {
	v_non_ascii := has_non_ascii(value)
	t_non_ascii := has_non_ascii(term)
	if (v_non_ascii && !valid_utf8(value)) || (t_non_ascii && !valid_utf8(term)) {
		return NO_MATCH
	}
	if value == term {
		return CASE_SENSITIVE_EQUAL
	}
	if len(term) == 0 {
		return STARTS_WITH
	}
	if !v_non_ascii && !t_non_ascii {
		return rank_lowered_ascii(value, term)
	}
	v_stack: [STACK_RUNE_LIMIT]rune
	t_stack: [STACK_RUNE_LIMIT]rune
	v_runes := decode_lower_runes(value, &v_stack, context.temp_allocator)
	t_runes := decode_lower_runes(term, &t_stack, context.temp_allocator)
	return rank_lowered_runes(v_runes, t_runes)
}

// rank_lowered computes the match-sorter rank when `value` and `term` are
// already lower-cased (or ASCII). Pure ASCII inputs perform zero allocations
// and zero copies; non-ASCII inputs validate UTF-8 and use stack-buffered
// rune-exact ranking (zero allocations up to 256 runes).
rank_lowered :: proc(value, term: string) -> Ranking {
	v_non_ascii := has_non_ascii(value)
	t_non_ascii := has_non_ascii(term)
	if !v_non_ascii && !t_non_ascii {
		return rank_lowered_ascii(value, term)
	}
	if (v_non_ascii && !valid_utf8(value)) || (t_non_ascii && !valid_utf8(term)) {
		return NO_MATCH
	}
	v_stack: [STACK_RUNE_LIMIT]rune
	t_stack: [STACK_RUNE_LIMIT]rune
	v_runes := decode_lower_runes(value, &v_stack, context.temp_allocator)
	t_runes := decode_lower_runes(term, &t_stack, context.temp_allocator)
	return rank_lowered_runes(v_runes, t_runes)
}

@(private)
rank_lowered_ascii :: proc(value, term: string) -> Ranking {
	if len(term) > len(value) {
		return NO_MATCH
	}
	if len(term) == 0 {
		return EQUAL if len(value) == 0 else STARTS_WITH
	}
	first := index_of_folded(value, term, 0)
	if len(value) == len(term) && first == 0 {
		return EQUAL
	}
	if first == 0 {
		return STARTS_WITH
	}
	if first >= 0 {
		index := first
		for index >= 0 {
			if index > 0 && value[index - 1] == ' ' {
				return WORD_STARTS_WITH
			}
			index = index_of_folded(value, term, index + 1)
		}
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
index_of_folded :: proc(haystack, needle: string, start: int) -> int {
	if len(needle) == 0 {
		return start if start <= len(haystack) else -1
	}
	if len(needle) > len(haystack) {
		return -1
	}
	first := fold_ascii(needle[0])
	limit := len(haystack) - len(needle)
	for index := start; index <= limit; index += 1 {
		if fold_ascii(haystack[index]) != first {
			continue
		}
		matched := true
		for offset := 1; offset < len(needle); offset += 1 {
			if fold_ascii(haystack[index + offset]) != fold_ascii(needle[offset]) {
				matched = false
				break
			}
		}
		if matched {
			return index
		}
	}
	return -1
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
	if len(term) < 2 {
		return NO_MATCH
	}
	value_index := 0
	first_index := -1
	for term_index in 0 ..< len(term) {
		target := fold_ascii(term[term_index])
		found_index := -1
		for search_index in value_index ..< len(value) {
			if fold_ascii(value[search_index]) == target {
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
		value_index = found_index + 1
	}
	spread := value_index - first_index - 1
	if spread <= 0 {
		return NO_MATCH
	}
	return MATCHES + 1.0 / Ranking(spread)
}
