// Pure-K text, ASCII/UTF-8, normalization, word counting, and URL helpers for kxtract.
namespace kxtract;

import std;
import url;
import text.unicode;

fn is_ascii_ws(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 12 || c == 11;
}

fn is_ascii_alpha(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

fn is_ascii_digit(c: u8) -> bool {
    return c >= '0' && c <= '9';
}

fn is_ascii_alnum(c: u8) -> bool {
    return is_ascii_alpha(c) || is_ascii_digit(c);
}

fn is_ascii_upper(c: u8) -> bool {
    return c >= 'A' && c <= 'Z';
}

fn is_ascii_lower(c: u8) -> bool {
    return c >= 'a' && c <= 'z';
}

fn to_ascii_lower(c: u8) -> u8
    ensures lower_ok: if c >= 'A' && c <= 'Z' { result == c + 32 } else { result == c }
{
    if c >= 'A' && c <= 'Z' { return c + 32; }
    return c;
}

fn lower_into(s: const u8[:], out: u8[>..]&) {
    out.clear();
    for i in s.len {
        out.push(to_ascii_lower(s[i]));
    }
}

fn ascii_eq_icase(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if to_ascii_lower(a[i]) != to_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn starts_with(s: const u8[:], prefix: const u8[:]) -> bool {
    if prefix.len > s.len { return false; }
    return s[..prefix.len] == prefix;
}

fn starts_with_icase(s: const u8[:], prefix: const u8[:]) -> bool {
    if prefix.len > s.len { return false; }
    return ascii_eq_icase(s[..prefix.len], prefix);
}

fn ends_with(s: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len > s.len { return false; }
    return s[s.len - suffix.len..] == suffix;
}

fn find_bytes(haystack: const u8[:], needle: const u8[:], from: i64 = 0) -> i64 {
    if needle.len == 0 { return if from >= 0 && from <= haystack.len { from } else { -1 }; }
    if from < 0 || needle.len > haystack.len || from > haystack.len - needle.len { return -1; }
    let first = needle[0];
    if needle.len == 1 {
        var i = from;
        while i < haystack.len {
            if haystack[i] == first { return i; }
            i += 1;
        }
        return -1;
    }
    let limit = haystack.len - needle.len;
    var i = from;
    while i <= limit {
        if haystack[i] == first && haystack[i..i + needle.len] == needle {
            return i;
        }
        i += 1;
    }
    return -1;
}

fn find_bytes_icase(haystack: const u8[:], needle: const u8[:], from: i64 = 0) -> i64 {
    if needle.len == 0 { return if from >= 0 && from <= haystack.len { from } else { -1 }; }
    if from < 0 || needle.len > haystack.len || from > haystack.len - needle.len { return -1; }
    let limit = haystack.len - needle.len;
    let first = to_ascii_lower(needle[0]);
    var i = from;
    while i <= limit {
        if to_ascii_lower(haystack[i]) == first && ascii_eq_icase(haystack[i..i + needle.len], needle) {
            return i;
        }
        i += 1;
    }
    return -1;
}

fn contains_bytes(haystack: const u8[:], needle: const u8[:]) -> bool {
    return find_bytes(haystack, needle, 0) >= 0;
}

fn contains_icase(haystack: const u8[:], needle: const u8[:]) -> bool {
    return find_bytes_icase(haystack, needle, 0) >= 0;
}

// Match ASCII word with word boundaries on both ends (case-insensitive).
fn contains_word_icase(haystack: const u8[:], word: const u8[:]) -> bool {
    if word.len == 0 || word.len > haystack.len { return false; }
    var pos: i64 = 0;
    while pos <= haystack.len - word.len {
        let hit = find_bytes_icase(haystack, word, pos);
        if hit < 0 { return false; }
        let left_ok = hit == 0 || !is_ascii_alnum(haystack[hit - 1]);
        let end = hit + word.len;
        let right_ok = end == haystack.len || !is_ascii_alnum(haystack[end]);
        if left_ok && right_ok { return true; }
        pos = hit + 1;
    }
    return false;
}

fn trim_ws(s: const u8[:]) -> const u8[:] {
    var lo: i64 = 0;
    var hi: i64 = s.len;
    while lo < hi && is_ascii_ws(s[lo]) { lo += 1; }
    while hi > lo && is_ascii_ws(s[hi - 1]) { hi -= 1; }
    return s[lo..hi];
}

// Check if byte sequence at `s[i..]` is UTF-8 whitespace (ASCII ws, NBSP 0xC2 0xA0, ideographic space 0xE3 0x80 0x80, etc.).
fn utf8_ws_len(s: const u8[:], i: i64) -> i64 {
    if i >= s.len { return 0; }
    let b = s[i];
    if is_ascii_ws(b) { return 1; }
    if b == 0xC2 && i + 1 < s.len && s[i + 1] == 0xA0 { return 2; }
    if b == 0xE2 && i + 2 < s.len && s[i + 1] == 0x80 && (s[i + 2] >= 0x80 && s[i + 2] <= 0x8A || s[i + 2] == 0xAF) { return 3; }
    if b == 0xE3 && i + 2 < s.len && s[i + 1] == 0x80 && s[i + 2] == 0x80 { return 3; }
    if b == 0xEF && i + 2 < s.len && s[i + 1] == 0xBB && s[i + 2] == 0xBF { return 3; }
    return 0;
}

fn collapse_ws_into(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var in_space = false;
    var i: i64 = 0;
    while i < s.len {
        let wlen = utf8_ws_len(s, i);
        if wlen > 0 {
            if !in_space {
                out.push(' ');
                in_space = true;
            }
            i += wlen;
        } else {
            out.push(s[i]);
            in_space = false;
            i += 1;
        }
    }
}

fn clean_ws_into(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var in_space = false;
    var started = false;
    var i: i64 = 0;
    while i < s.len {
        let wlen = utf8_ws_len(s, i);
        if wlen > 0 {
            if started && !in_space {
                in_space = true;
            }
            i += wlen;
        } else {
            if in_space {
                out.push(' ');
                in_space = false;
            }
            out.push(s[i]);
            started = true;
            i += 1;
        }
    }
}

fn is_blank(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < s.len {
        let wlen = utf8_ws_len(s, i);
        if wlen == 0 { return false; }
        i += wlen;
    }
    return true;
}

fn append_utf8(cp: u32, out: u8[>..]&) {
    if cp < 0x80 {
        out.push(cp as! u8);
    } else if cp < 0x800 {
        out.push((0xC0 | (cp >> 6)) as! u8);
        out.push((0x80 | (cp & 0x3F)) as! u8);
    } else if cp < 0x10000 {
        out.push((0xE0 | (cp >> 12)) as! u8);
        out.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
        out.push((0x80 | (cp & 0x3F)) as! u8);
    } else if cp <= 0x10FFFF {
        out.push((0xF0 | (cp >> 18)) as! u8);
        out.push((0x80 | ((cp >> 12) & 0x3F)) as! u8);
        out.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
        out.push((0x80 | (cp & 0x3F)) as! u8);
    }
}

// Decode one UTF-8 codepoint starting at s[i], returning (codepoint, byte_len).
fn utf8_decode_at(s: const u8[:], i: i64) -> u32, i64 {
    if i < 0 || i >= s.len { return 0, 0; }
    let b0 = s[i];
    if b0 < 0x80 { return b0, 1; }
    if (b0 & 0xE0) == 0xC0 && i + 1 < s.len {
        let b1 = s[i + 1];
        if (b1 & 0xC0) == 0x80 {
            return (((b0 & 0x1F) as u32) << 6) | (b1 & 0x3F), 2;
        }
    }
    if (b0 & 0xF0) == 0xE0 && i + 2 < s.len {
        let b1 = s[i + 1];
        let b2 = s[i + 2];
        if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 {
            return (((b0 & 0x0F) as u32) << 12) | (((b1 & 0x3F) as u32) << 6) | (b2 & 0x3F), 3;
        }
    }
    if (b0 & 0xF8) == 0xF0 && i + 3 < s.len {
        let b1 = s[i + 1];
        let b2 = s[i + 2];
        let b3 = s[i + 3];
        if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 {
            return (((b0 & 0x07) as u32) << 18) | (((b1 & 0x3F) as u32) << 12) | (((b2 & 0x3F) as u32) << 6) | (b3 & 0x3F), 4;
        }
    }
    return b0, 1;
}

fn is_cjk_cp(cp: u32) -> bool {
    return (cp >= 0x4E00 && cp <= 0x9FFF) ||
           (cp >= 0x3040 && cp <= 0x309F) ||
           (cp >= 0x30A0 && cp <= 0x30FF) ||
           (cp >= 0xAC00 && cp <= 0xD7AF);
}

fn is_unicode_letter_or_digit(cp: u32) -> bool {
    if cp < 128 { return is_ascii_alnum(cp as! u8); }
    if cp >= 0x00C0 && cp <= 0x024F && cp != 0x00D7 && cp != 0x00F7 { return true; }
    if cp >= 0x0370 && cp <= 0x052F { return true; }
    if cp >= 0x0590 && cp <= 0x1FFF { return true; }
    if is_cjk_cp(cp) { return true; }
    if (cp >= 0xA000 && cp <= 0xA48C) || (cp >= 0xFB00 && cp <= 0xFB4F) { return true; }
    if (cp >= 0xFF10 && cp <= 0xFF19) || (cp >= 0xFF21 && cp <= 0xFF3A) || (cp >= 0xFF41 && cp <= 0xFF5A) { return true; }
    if (cp >= 0x10000 && cp <= 0x1342F) || (cp >= 0x14400 && cp <= 0x16FFF) || (cp >= 0x20000 && cp <= 0x2FFFF) { return true; }
    return false;
}

fn is_unicode_letter(cp: u32) -> bool {
    if cp < 128 { return is_ascii_alpha(cp as! u8); }
    return is_unicode_letter_or_digit(cp);
}

fn is_unicode_upper(cp: u32) -> bool {
    if cp >= 'A' && cp <= 'Z' { return true; }
    if cp >= 0x00C0 && cp <= 0x00D6 { return true; }
    if cp >= 0x00D8 && cp <= 0x00DE { return true; }
    return false;
}

fn unicode_lower_cp(cp: u32) -> u32 {
    if cp >= 'A' && cp <= 'Z' { return cp + 32; }
    if cp >= 0x00C0 && cp <= 0x00D6 { return cp + 32; }
    if cp >= 0x00D8 && cp <= 0x00DE { return cp + 32; }
    return cp;
}

fn has_unicode_letter(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < s.len {
        let cp, n = utf8_decode_at(s, i);
        if n <= 0 { break; }
        if is_unicode_letter(cp) { return true; }
        i += n;
    }
    return false;
}

// Mirrors webxtract's `key(s)`: lowercase alphanumeric/Unicode-letter tokens separated by single space.
fn key_normalize_into(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var need_space = false;
    var i: i64 = 0;
    while i < s.len {
        let cp, n = utf8_decode_at(s, i);
        if n <= 0 { break; }
        if is_unicode_letter_or_digit(cp) {
            if need_space && out.len > 0 { out.push(' '); }
            need_space = false;
            let lc = unicode_lower_cp(cp);
            if lc < 128 {
                out.push(lc as! u8);
            } else {
                append_utf8(lc, out);
            }
        } else if out.len > 0 {
            need_space = true;
        }
        i += n;
    }
}

// Word count matching webxtract's `wordCount(s)` (whitespace-delimited tokens, with CJK awareness when needed).
// Note: in `html-tree.js`, `wordCount` counts non-whitespace runs!
// Wait: let's check Japanese test in extract.test.js! In v10.4 `html-tree.js` lines 113-122,
// `wordCount(s)` counts whitespace-separated tokens, EXCEPT wait — why did Japanese pass?
// Because in Japanese without spaces, `wordCount` is 1 per paragraph, `b.text.length` is huge, and the v10.4 trees use BOTH `wordCount` AND `text.length`!
// So keeping `word_count` identical to `html-tree.js` ensures 100% feature parity with v10.4 weights!
fn word_count(s: const u8[:]) -> i64 {
    var total: i64 = 0;
    var in_word = false;
    var i: i64 = 0;
    while i < s.len {
        let wlen = utf8_ws_len(s, i);
        if wlen > 0 {
            in_word = false;
            i += wlen;
        } else {
            if !in_word { total += 1; }
            in_word = true;
            i += 1;
        }
    }
    return total;
}

// UTF-16 code unit length (matches JS `.length` for BMP & surrogate pairs).
fn js_str_len(s: const u8[:]) -> i64 {
    var n: i64 = 0;
    var i: i64 = 0;
    while i < s.len {
        let cp, step = utf8_decode_at(s, i);
        if step <= 0 { break; }
        n += if cp > 0xFFFF { 2 } else { 1 };
        i += step;
    }
    return n;
}

fn ratio(n: f64, d: f64) -> f64 {
    if d == 0.0 { return n; }
    return n / d;
}

// Check whether a URL is safe to emit (rejects javascript:, vbscript:, data:text/html, etc.).
fn is_safe_url(raw: const u8[:], allow_data_image: bool = false) -> bool {
    let s = trim_ws(raw);
    if s.len == 0 { return false; }
    if s[0] == '#' { return true; }
    if starts_with_icase(s, "http://") || starts_with_icase(s, "https://") ||
       starts_with_icase(s, "mailto:") || starts_with(s, "/") ||
       starts_with(s, "./") || starts_with(s, "../") {
        return true;
    }
    if allow_data_image && starts_with_icase(s, "data:image/") {
        return true;
    }
    // Check if there is a colon before any slash/question/hash -> unknown/dangerous scheme
    for i in s.len {
        let c = s[i];
        if c == '/' || c == '?' || c == '#' { return true; }
        if c == ':' { return false; }
    }
    return true;
}

fn resolve_safe_url(raw: const u8[:], base_url: const u8[:], allow_data_image: bool, out: u8[>..]&) -> bool {
    out.clear();
    let s = trim_ws(raw);
    if !is_safe_url(s, allow_data_image) { return false; }
    if starts_with_icase(s, "http://") || starts_with_icase(s, "https://") ||
       starts_with_icase(s, "mailto:") || starts_with_icase(s, "data:") || s[0] == '#' {
        out.append(s);
        return true;
    }
    if base_url.len > 0 {
        if starts_with(s, "//") {
            let colon = find_bytes(base_url, ":", 0);
            if colon > 0 {
                out.append(base_url[..colon + 1]);
                out.append(s);
                return true;
            }
        }
        if url::resolve(base_url, s, out) {
            return is_safe_url(out[..], allow_data_image);
        }
    }
    out.append(s);
    return true;
}

// Normalize camelCase / non-alnum identifiers into lowercase space-separated tokens.
// Mirrors `normalizeTokens(raw)` in `html-tree.js`.
fn normalize_tokens_into(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    if raw.len == 0 { return; }
    var has_upper = false;
    for i in raw.len {
        if is_ascii_upper(raw[i]) { has_upper = true; break; }
    }
    var need_space = false;
    for i in raw.len {
        let c = raw[i];
        if is_ascii_alnum(c) {
            var split = false;
            if has_upper && i > 0 {
                let prev = raw[i - 1];
                if (is_ascii_lower(prev) || is_ascii_digit(prev)) && is_ascii_upper(c) {
                    split = true;
                } else if is_ascii_upper(prev) && is_ascii_upper(c) && i + 1 < raw.len && is_ascii_lower(raw[i + 1]) {
                    split = true;
                }
            }
            if (need_space || split) && out.len > 0 {
                out.push(' ');
            }
            need_space = false;
            out.push(to_ascii_lower(c));
        } else if out.len > 0 {
            need_space = true;
        }
    }
}
