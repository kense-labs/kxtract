// Pure-K date parser supporting 30+ date formats (ISO, English/French/German/Spanish
// month names, CJK YYYY年MM月DD日, dot YMD/DMY, numeric slash, Unix epoch, standalone Month Year).
// Mirrors `packages/dom-extractor/src/dates.js`, with formally verified calendar checks.
namespace kxtract;

import std;
import time;

const DATE_MIN_YEAR: i32 = 1990;
const DATE_MAX_YEAR: i32 = 2035;
const MIN_EPOCH_S: i64 = 631152000;
const MAX_EPOCH_S: i64 = 2082758399;
const MIN_EPOCH_MS: i64 = 631152000000;
const MAX_EPOCH_MS: i64 = 2082758399999;

const DATE_FMT_NONE: i32 = 0;
const DATE_FMT_ISO_DATETIME: i32 = 1;
const DATE_FMT_ISO_DATE: i32 = 2;
const DATE_FMT_FRENCH_LE: i32 = 3;
const DATE_FMT_MONTH_FIRST: i32 = 4;
const DATE_FMT_DAY_FIRST: i32 = 5;
const DATE_FMT_YEAR_FIRST: i32 = 6;
const DATE_FMT_CJK: i32 = 7;
const DATE_FMT_DOT_YMD: i32 = 8;
const DATE_FMT_DOT_DMY: i32 = 9;
const DATE_FMT_SLASH: i32 = 10;
const DATE_FMT_MONTH_YEAR: i32 = 11;
const DATE_FMT_EPOCH_S: i32 = 12;
const DATE_FMT_EPOCH_MS: i32 = 13;

struct ParsedDate {
    ok:           bool = false,
    year:         i32  = 0,
    month:        u8   = 0,
    day:          u8   = 0,
    iso:          u8[..15] = "",
    raw_start:    i64  = 0,
    raw_len:      i64  = 0,
    format_kind:  i32  = DATE_FMT_NONE,
    is_ambiguous: bool = false,
}

fn is_leap_year_i32(year: i32) -> bool
    ensures gregorian: result == (((year % 4 == 0) && (year % 100 != 0)) || (year % 400 == 0))
{
    let y: i64 = year;
    return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
}

fn month_max_day(year: i32, month: i32) -> i32
    ensures valid_range: result == 0 || (28 <= result && result <= 31)
    ensures zero_iff_invalid: (result == 0) == (month < 1 || month > 12)
{
    if month < 1 { return 0; }
    if month > 12 { return 0; }
    if month == 2 { return if is_leap_year_i32(year) { 29 } else { 28 }; }
    if month == 4 || month == 6 || month == 9 || month == 11 { return 30; }
    return 31;
}

// Formally verified exact Gregorian YMD range check given validated month_max_day.
fn is_valid_ymd_with_max(year: i32, month: i32, day: i32, max_day: i32) -> bool
    requires 0 <= max_day && max_day <= 31
    ensures valid_iff: result == (1990 <= year && year <= 2035 && 1 <= month && month <= 12 && 1 <= day && day <= max_day)
{
    if year < DATE_MIN_YEAR || year > DATE_MAX_YEAR { return false; }
    if month < 1 || month > 12 { return false; }
    if day < 1 || day > max_day { return false; }
    return true;
}

fn is_valid_ymd(year: i32, month: i32, day: i32) -> bool {
    return is_valid_ymd_with_max(year, month, day, month_max_day(year, month));
}

// Formally verified 2-digit or 4-digit year expansion (1990..2035).
fn expand_year(y: i32, digit_count: i64) -> i32
    requires digit_count == 2 || digit_count == 4
    ensures valid_or_zero: result == 0 || (1990 <= result && result <= 2035)
{
    if digit_count == 4 {
        if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR { return y; }
        return 0;
    }
    if y >= 0 && y <= 35 { return 2000 + y; }
    if y >= 90 && y <= 99 { return 1900 + y; }
    return 0;
}

fn format_iso_date(year: i32, month: u8, day: u8) -> u8[..15] {
    var buf: u8[10] = ['0'; 10];
    let y = year;
    buf[0] = ('0' + (y / 1000) % 10) as! u8;
    buf[1] = ('0' + (y / 100) % 10) as! u8;
    buf[2] = ('0' + (y / 10) % 10) as! u8;
    buf[3] = ('0' + y % 10) as! u8;
    buf[4] = '-';
    buf[5] = '0' + (month / 10);
    buf[6] = '0' + (month % 10);
    buf[7] = '-';
    buf[8] = '0' + (day / 10);
    buf[9] = '0' + (day % 10);
    var out: u8[..15] = "";
    out = buf[..10];
    return out;
}

fn make_parsed_date(year: i32, month: i32, day: i32, rstart: i64, rlen: i64, fmt: i32, ambiguous: bool = false) -> ParsedDate {
    if !is_valid_ymd(year, month, day) { return ParsedDate { .. }; }
    let m = month as! u8;
    let d = day as! u8;
    return ParsedDate {
        ok: true,
        year: year,
        month: m,
        day: d,
        iso: format_iso_date(year, m, d),
        raw_start: rstart,
        raw_len: rlen,
        format_kind: fmt,
        is_ambiguous: ambiguous,
    };
}

fn lookup_month_name(tok: const u8[:]) -> i32 {
    if tok.len < 3 || tok.len > 14 { return 0; }
    var lo: u8[..16] = "";
    var tmp: u8[>..] = [];
    for i in tok.len {
        let b = tok[i];
        if b == '.' { continue; }
        tmp.push(to_ascii_lower(b));
    }
    let s = tmp[..];
    // English
    if s == "january" || s == "jan" || s == "janvier" || s == "janv" || s == "januar" || s == "enero" || s == "ene" { return 1; }
    if s == "february" || s == "feb" || s == "fevrier" || s == "fevr" || s == "fev" || s == "februar" || s == "febrero" ||
       s == "f\xC3\xA9vrier" || s == "f\xC3\xA9vr" || s == "f\xC3\xA9v" { return 2; }
    if s == "march" || s == "mar" || s == "mars" || s == "maerz" || s == "mrz" || s == "marzo" || s == "m\xC3\xA4rz" { return 3; }
    if s == "april" || s == "apr" || s == "avril" || s == "avr" || s == "abril" { return 4; }
    if s == "may" || s == "mai" || s == "mayo" { return 5; }
    if s == "june" || s == "jun" || s == "juin" || s == "juni" || s == "junio" { return 6; }
    if s == "july" || s == "jul" || s == "juillet" || s == "juil" || s == "juli" || s == "julio" { return 7; }
    if s == "august" || s == "aug" || s == "aout" || s == "ao\xC3\xBBt" || s == "agosto" { return 8; }
    if s == "september" || s == "sept" || s == "sep" || s == "septembre" || s == "septiembre" || s == "setiembre" { return 9; }
    if s == "october" || s == "oct" || s == "octobre" || s == "oktober" || s == "okt" || s == "octubre" { return 10; }
    if s == "november" || s == "nov" || s == "novembre" || s == "noviembre" { return 11; }
    if s == "december" || s == "dec" || s == "decembre" || s == "d\xC3\xA9cembre" || s == "d\xC3\xA9c" || s == "dezember" || s == "dez" || s == "diciembre" || s == "dic" { return 12; }
    if s == "j\xC3\xA4nner" { return 1; }
    return 0;
}

fn read_uint_at(s: const u8[:], pos: i64, min_d: i64, max_d: i64) -> i32, i64 {
    var i = pos;
    var val: i32 = 0;
    var cnt: i64 = 0;
    while i < s.len && is_ascii_digit(s[i]) && cnt < max_d {
        val = val * 10 + (s[i] - '0');
        i += 1;
        cnt += 1;
    }
    if cnt < min_d { return -1, pos; }
    return val, i;
}

fn is_word_or_date_sep_before(s: const u8[:], pos: i64) -> bool {
    if pos <= 0 { return true; }
    let c = s[pos - 1];
    return !is_ascii_alnum(c) && c != '_' && c != '.' && c != '/' && c != '-';
}

fn is_word_or_date_sep_after(s: const u8[:], pos: i64) -> bool {
    if pos >= s.len { return true; }
    let c = s[pos];
    return !is_ascii_alnum(c) && c != '_' && c != '/' && c != '-';
}

// Match standalone `Month YYYY` (e.g., "March 2011", "January 2012").
fn is_month_year_only(raw: const u8[:]) -> ParsedDate {
    let s = trim_ws(raw);
    if s.len < 8 || s.len > 24 { return ParsedDate { .. }; }
    var i: i64 = 0;
    while i < s.len && !is_ascii_ws(s[i]) { i += 1; }
    let mon = lookup_month_name(s[..i]);
    if mon == 0 { return ParsedDate { .. }; }
    while i < s.len && is_ascii_ws(s[i]) { i += 1; }
    let y, end = read_uint_at(s, i, 4, 4);
    if y < DATE_MIN_YEAR || y > DATE_MAX_YEAR || end != s.len { return ParsedDate { .. }; }
    // Compute offsets relative to `raw`
    var lead: i64 = 0;
    while lead < raw.len && is_ascii_ws(raw[lead]) { lead += 1; }
    return make_parsed_date(y, mon, 1, lead, s.len, DATE_FMT_MONTH_YEAR);
}

fn parse_epoch_date(raw: const u8[:]) -> ParsedDate {
    let s = trim_ws(raw);
    if s.len != 10 && s.len != 13 { return ParsedDate { .. }; }
    var v: i64 = 0;
    for i in s.len {
        if !is_ascii_digit(s[i]) { return ParsedDate { .. }; }
        v = v * 10 + (s[i] - '0');
    }
    let is_ms = s.len == 13;
    if is_ms {
        if v < MIN_EPOCH_MS || v > MAX_EPOCH_MS { return ParsedDate { .. }; }
        let dt = time::unix_to_utc(v / 1000);
        return make_parsed_date(dt.year, dt.month, dt.day, 0, raw.len, DATE_FMT_EPOCH_MS);
    } else {
        if v < MIN_EPOCH_S || v > MAX_EPOCH_S { return ParsedDate { .. }; }
        let dt = time::unix_to_utc(v);
        return make_parsed_date(dt.year, dt.month, dt.day, 0, raw.len, DATE_FMT_EPOCH_S);
    }
}

fn skip_ordinal_suffix(s: const u8[:], pos: i64) -> i64 {
    if pos + 2 <= s.len {
        let two = s[pos..pos + 2];
        if ascii_eq_icase(two, "st") || ascii_eq_icase(two, "nd") ||
           ascii_eq_icase(two, "rd") || ascii_eq_icase(two, "th") || ascii_eq_icase(two, "er") {
            return pos + 2;
        }
    }
    return pos;
}

struct DateMatch {
    prio: i32 = 99,
    d:    ParsedDate = ParsedDate { .. },
}

fn push_date_match(matches: DateMatch[>..]&, prio: i32, cand: ParsedDate) {
    if cand.ok {
        matches.push(DateMatch { prio: prio, d: cand });
    }
}

// Formally verified half-open interval overlap predicate for date span deduplication.
fn date_spans_overlap(s1: i64, e1: i64, s2: i64, e2: i64) -> bool
    requires s1 <= e1 && s2 <= e2
    ensures overlap_iff: result == (s1 < e2 && s2 < e1)
{
    return !(e1 <= s2 || s1 >= e2);
}

fn pick_earliest_date_match(matches: DateMatch[>..]&) -> ParsedDate {
    if matches.len == 0 { return ParsedDate { .. }; }
    for a in 1..matches.len {
        let key = matches[a];
        var b = a - 1;
        while b >= 0 {
            let cur = matches[b];
            let swap = (key.prio < cur.prio) ||
                       (key.prio == cur.prio && key.d.raw_len > cur.d.raw_len) ||
                       (key.prio == cur.prio && key.d.raw_len == cur.d.raw_len && key.d.raw_start < cur.d.raw_start);
            if !swap { break; }
            matches[b + 1] = cur;
            b -= 1;
        }
        matches[b + 1] = key;
    }
    var kept: DateMatch[>..] = [];
    for m in matches {
        let ms = m.d.raw_start;
        let me = ms + m.d.raw_len;
        var overlaps = false;
        for k in kept {
            let ks = k.d.raw_start;
            let ke = ks + k.d.raw_len;
            if ms <= me && ks <= ke && date_spans_overlap(ms, me, ks, ke) { overlaps = true; break; }
        }
        if !overlaps { kept.push(m); }
    }
    var best = kept[0].d;
    for ki in 1..kept.len {
        if kept[ki].d.raw_start < best.raw_start {
            best = kept[ki].d;
        }
    }
    return best;
}

// Parse earliest non-overlapping date mention in `raw` (mirrors `parseDateString` in `dates.js`).
fn parse_date_string(raw: const u8[:], allow_epoch: bool = true) -> ParsedDate {
    let s = trim_ws(raw);
    if s.len < 6 { return ParsedDate { .. }; }
    if allow_epoch {
        let ep = parse_epoch_date(s);
        if ep.ok { return ep; }
    }

    var matches: DateMatch[>..] = [];

    // 1 & 2: ISO datetime / ISO date YYYY-MM-DD or YYYY/MM/DD
    var i: i64 = 0;
    while i + 7 < s.len {
        if is_ascii_digit(s[i]) && (s[i] == '1' || s[i] == '2') && is_word_or_date_sep_before(s, i) {
            let y, p1 = read_uint_at(s, i, 4, 4);
            if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR && p1 < s.len && (s[p1] == '-' || s[p1] == '/') {
                let sep = s[p1];
                let m, p2 = read_uint_at(s, p1 + 1, 1, 2);
                if m >= 1 && m <= 12 && p2 < s.len && s[p2] == sep {
                    let d, p3 = read_uint_at(s, p2 + 1, 1, 2);
                    if d >= 1 && d <= 31 {
                        // Check ISO datetime suffix T HH:MM...
                        var end = p3;
                        var prio: i32 = 2;
                        var fmt = DATE_FMT_ISO_DATE;
                        if sep == '-' && p3 < s.len && (s[p3] == 'T' || s[p3] == 't' || s[p3] == ' ') {
                            var tp = p3 + 1;
                            while tp < s.len && s[tp] == ' ' { tp += 1; }
                            let hh, tp1 = read_uint_at(s, tp, 1, 2);
                            if hh >= 0 && tp1 < s.len && s[tp1] == ':' {
                                let mm, tp2 = read_uint_at(s, tp1 + 1, 2, 2);
                                if mm >= 0 {
                                    end = tp2;
                                    if end < s.len && s[end] == ':' {
                                        let ss, tp3 = read_uint_at(s, end + 1, 2, 2);
                                        if ss >= 0 {
                                            end = tp3;
                                            if end < s.len && s[end] == '.' {
                                                end += 1;
                                                while end < s.len && is_ascii_digit(s[end]) { end += 1; }
                                            }
                                        }
                                    }
                                    while end < s.len && s[end] == ' ' { end += 1; }
                                    if end < s.len && (s[end] == 'Z' || s[end] == 'z') {
                                        end += 1;
                                    } else if end < s.len && (s[end] == '+' || s[end] == '-') {
                                        let zh, zp1 = read_uint_at(s, end + 1, 2, 2);
                                        if zh >= 0 {
                                            var zp = zp1;
                                            if zp < s.len && s[zp] == ':' { zp += 1; }
                                            let zm, zp2 = read_uint_at(s, zp, 2, 2);
                                            if zm >= 0 { end = zp2; }
                                        }
                                    }
                                    prio = 1;
                                    fmt = DATE_FMT_ISO_DATETIME;
                                }
                            }
                        }
                        if is_word_or_date_sep_after(s, end) && !(end < s.len && s[end] == '.' && end + 1 < s.len && is_ascii_digit(s[end + 1])) {
                            push_date_match(matches, prio, make_parsed_date(y, m, d, i, end - i, fmt));
                        }
                    }
                }
            }
        }
        i += 1;
    }

    // 2: French `le DD/MM/YY` or `le DD/MM/YYYY`
    if contains_bytes(s, "/") {
        i = 0;
        while i + 8 < s.len {
            if (s[i] == 'l' || s[i] == 'L') && (s[i + 1] == 'e' || s[i + 1] == 'E') &&
               is_word_or_date_sep_before(s, i) && is_ascii_ws(s[i + 2]) {
                var p = i + 2;
                while p < s.len && is_ascii_ws(s[p]) { p += 1; }
                let d, p1 = read_uint_at(s, p, 1, 2);
                if d >= 1 && d <= 31 && p1 < s.len && s[p1] == '/' {
                    let m, p2 = read_uint_at(s, p1 + 1, 1, 2);
                    if m >= 1 && m <= 12 && p2 < s.len && s[p2] == '/' {
                        let ry, p3 = read_uint_at(s, p2 + 1, 2, 4);
                        let ylen = p3 - (p2 + 1);
                        if (ylen == 2 || ylen == 4) && is_word_or_date_sep_after(s, p3) {
                            let y = expand_year(ry, ylen);
                            if y > 0 {
                                push_date_match(matches, 2, make_parsed_date(y, m, d, i, p3 - i, DATE_FMT_FRENCH_LE, false));
                            }
                        }
                    }
                }
            }
            i += 1;
        }
    }

    // 3: Month-first (April 10, 2025) & Day-first (19 March 2022) & 4: Year-first (2025 April 10)
    i = 0;
    while i < s.len {
        if is_ascii_alpha(s[i]) && (i == 0 || !is_ascii_alnum(s[i - 1])) {
            var p = i;
            while p < s.len && (is_ascii_alpha(s[p]) || s[p] >= 0x80) { p += 1; }
            let tok = s[i..p];
            let mon = lookup_month_name(tok);
            if mon > 0 {
                var q = p;
                if q < s.len && s[q] == '.' { q += 1; }
                // Case A: Month D, YYYY
                var ws = q;
                while ws < s.len && is_ascii_ws(s[ws]) { ws += 1; }
                if ws > q && ws < s.len && is_ascii_digit(s[ws]) {
                    let d, p2 = read_uint_at(s, ws, 1, 2);
                    if d >= 1 && d <= 31 {
                        var p3 = skip_ordinal_suffix(s, p2);
                        if p3 < s.len && s[p3] == '.' { p3 += 1; }
                        while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                        if p3 < s.len && s[p3] == ',' {
                            p3 += 1;
                            while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                        }
                        let y, p4 = read_uint_at(s, p3, 4, 4);
                        if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR && (p4 >= s.len || !is_ascii_digit(s[p4])) {
                            push_date_match(matches, 3, make_parsed_date(y, mon, d, i, p4 - i, DATE_FMT_MONTH_FIRST));
                        }
                    }
                }
                // Case B: D [de] Month [de|,] YYYY — look backward for day before `i`
                var bi = i - 1;
                while bi >= 0 && is_ascii_ws(s[bi]) { bi -= 1; }
                // Optional "de" before month
                if bi >= 2 && ascii_eq_icase(s[bi - 1..bi + 1], "de") && (bi - 2 < 0 || is_ascii_ws(s[bi - 2])) {
                    bi -= 2;
                    while bi >= 0 && is_ascii_ws(s[bi]) { bi -= 1; }
                }
                if bi >= 0 && s[bi] == '.' { bi -= 1; }
                // Skip ordinal suffix backwards
                if bi >= 2 && (ascii_eq_icase(s[bi - 1..bi + 1], "th") || ascii_eq_icase(s[bi - 1..bi + 1], "st") ||
                               ascii_eq_icase(s[bi - 1..bi + 1], "nd") || ascii_eq_icase(s[bi - 1..bi + 1], "rd") ||
                               ascii_eq_icase(s[bi - 1..bi + 1], "er")) {
                    bi -= 2;
                }
                if bi >= 0 && is_ascii_digit(s[bi]) {
                    var dstart = bi;
                    while dstart > 0 && is_ascii_digit(s[dstart - 1]) { dstart -= 1; }
                    let dlen = bi - dstart + 1;
                    if dlen == 1 || dlen == 2 {
                        let d, _ = read_uint_at(s, dstart, 1, 2);
                        if d >= 1 && d <= 31 && is_word_or_date_sep_before(s, dstart) {
                            var p3 = q;
                            while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                            if p3 < s.len && s[p3] == ',' {
                                p3 += 1;
                                while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                            } else if p3 + 3 <= s.len && ascii_eq_icase(s[p3..p3 + 2], "de") && is_ascii_ws(s[p3 + 2]) {
                                p3 += 2;
                                while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                            }
                            let y, p4 = read_uint_at(s, p3, 4, 4);
                            if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR && (p4 >= s.len || !is_ascii_digit(s[p4])) {
                                push_date_match(matches, 3, make_parsed_date(y, mon, d, dstart, p4 - dstart, DATE_FMT_DAY_FIRST));
                            }
                        }
                    } else if dlen == 4 {
                        // Case C: YYYY[,] Month D
                        let y, _ = read_uint_at(s, dstart, 4, 4);
                        if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR && ws > q && ws < s.len && is_ascii_digit(s[ws]) {
                            let d, p2 = read_uint_at(s, ws, 1, 2);
                            let p3 = skip_ordinal_suffix(s, p2);
                            if d >= 1 && d <= 31 && (p3 >= s.len || !is_ascii_digit(s[p3])) {
                                push_date_match(matches, 4, make_parsed_date(y, mon, d, dstart, p3 - dstart, DATE_FMT_YEAR_FIRST));
                            }
                        }
                    }
                }
            }
            i = p;
            continue;
        }
        i += 1;
    }

    // 4: CJK YYYY年M月D日
    var cjk_from: i64 = 0;
    while cjk_from < s.len {
        let yr_pos = find_bytes(s, "年", cjk_from);
        if yr_pos < 0 { break; }
        cjk_from = yr_pos + 3;
        if yr_pos >= 4 {
            var ys = yr_pos;
            while ys > 0 && is_ascii_ws(s[ys - 1]) { ys -= 1; }
            if ys >= 4 {
                let y, _ = read_uint_at(s, ys - 4, 4, 4);
                var p = yr_pos + 3; // "年" is 3 UTF-8 bytes
                while p < s.len && is_ascii_ws(s[p]) { p += 1; }
                let m, p2_init = read_uint_at(s, p, 1, 2);
                var p2 = p2_init;
                while p2 < s.len && is_ascii_ws(s[p2]) { p2 += 1; }
                if m >= 1 && m <= 12 && starts_with(s[p2..], "月") {
                    var p3 = p2 + 3;
                    while p3 < s.len && is_ascii_ws(s[p3]) { p3 += 1; }
                    let d, p4_init = read_uint_at(s, p3, 1, 2);
                    var p4 = p4_init;
                    while p4 < s.len && is_ascii_ws(s[p4]) { p4 += 1; }
                    if d >= 1 && d <= 31 && starts_with(s[p4..], "日") {
                        push_date_match(matches, 4, make_parsed_date(y, m, d, ys - 4, (p4 + 3) - (ys - 4), DATE_FMT_CJK));
                    }
                }
            }
        }
    }

    // 5: Dot YMD / DMY
    if contains_bytes(s, ".") {
        i = 0;
        while i + 5 < s.len {
            if is_ascii_digit(s[i]) && is_word_or_date_sep_before(s, i) {
                let a, p1 = read_uint_at(s, i, 1, 4);
                let alen = p1 - i;
                if a >= 0 && p1 < s.len && s[p1] == '.' {
                    let b, p2 = read_uint_at(s, p1 + 1, 1, 2);
                    if b >= 1 && b <= 12 && p2 < s.len && s[p2] == '.' {
                        let c, p3 = read_uint_at(s, p2 + 1, 1, 4);
                        let clen = p3 - (p2 + 1);
                        if c >= 0 && is_word_or_date_sep_after(s, p3) {
                            if alen == 4 && clen <= 2 {
                                push_date_match(matches, 5, make_parsed_date(a, b, c, i, p3 - i, DATE_FMT_DOT_YMD));
                            } else if alen <= 2 && clen == 4 {
                                push_date_match(matches, 5, make_parsed_date(c, b, a, i, p3 - i, DATE_FMT_DOT_DMY));
                            }
                        }
                    }
                }
            }
            i += 1;
        }
    }

    // 6: Numeric slash a/b/y
    if contains_bytes(s, "/") {
        i = 0;
        while i + 5 < s.len {
            if is_ascii_digit(s[i]) && is_word_or_date_sep_before(s, i) {
                let a, p1 = read_uint_at(s, i, 1, 2);
                if a >= 1 && p1 < s.len && s[p1] == '/' {
                    let b, p2 = read_uint_at(s, p1 + 1, 1, 2);
                    if b >= 1 && p2 < s.len && s[p2] == '/' {
                        let ry, p3 = read_uint_at(s, p2 + 1, 2, 4);
                        let ylen = p3 - (p2 + 1);
                        if (ylen == 2 || ylen == 4) && is_word_or_date_sep_after(s, p3) {
                            let y = expand_year(ry, ylen);
                            if y > 0 {
                                var m: i32 = 0;
                                var d: i32 = 0;
                                var ambig = false;
                                if a > 12 && b <= 12 { m = b; d = a; }
                                else if b > 12 && a <= 12 { m = a; d = b; }
                                else if a <= 12 && b <= 12 { m = a; d = b; ambig = a != b; }
                                push_date_match(matches, 6, make_parsed_date(y, m, d, i, p3 - i, DATE_FMT_SLASH, ambig));
                            }
                        }
                    }
                }
            }
            i += 1;
        }
    }

    if matches.len > 0 {
        return pick_earliest_date_match(matches);
    }

    // 7: Standalone Month YYYY fallback
    let my = is_month_year_only(s);
    if my.ok { return my; }
    return ParsedDate { .. };
}
