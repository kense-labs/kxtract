// Full HTML5 entity decoder (2,231 named entities via O(log N) binary search +
// decimal/hex numeric character references with HTML5 Windows-1252 C1 mapping).
namespace kxtract;

import std;
import base64;
import binary;
import text.unicode;

struct EntityTable {
    loaded:   bool = false,
    count:    i64  = 0,
    k_len:    i64  = 0,
    v_len:    i64  = 0,
    raw:      u8[>..] = [],
}

fn load_entity_table(tbl: EntityTable&) -> bool {
    if tbl.loaded { return true; }
    tbl.raw.clear();
    if !base64::decode(tbl.raw, ENTITIES_B64) { return false; }
    if tbl.raw.len < 6 { return false; }
    tbl.count = binary::u16le(tbl.raw[..], 0);
    tbl.k_len = binary::u16le(tbl.raw[..], 2);
    tbl.v_len = binary::u16le(tbl.raw[..], 4);
    let need = 6 + (tbl.count + 1) * 4 + tbl.k_len + tbl.v_len;
    if tbl.raw.len != need { return false; }
    tbl.loaded = true;
    return true;
}

fn entity_key_at(tbl: const EntityTable&, idx: i64) -> const u8[:] {
    let k_off_base = 6;
    let k_data_base = 6 + (tbl.count + 1) * 4;
    let s: i64 = binary::u16le(tbl.raw[..], k_off_base + idx * 2);
    let e: i64 = binary::u16le(tbl.raw[..], k_off_base + (idx + 1) * 2);
    return tbl.raw[k_data_base + s..k_data_base + e];
}

fn entity_val_at(tbl: const EntityTable&, idx: i64) -> const u8[:] {
    let v_off_base = 6 + (tbl.count + 1) * 2;
    let v_data_base = 6 + (tbl.count + 1) * 4 + tbl.k_len;
    let s: i64 = binary::u16le(tbl.raw[..], v_off_base + idx * 2);
    let e: i64 = binary::u16le(tbl.raw[..], v_off_base + (idx + 1) * 2);
    return tbl.raw[v_data_base + s..v_data_base + e];
}

fn bytes_cmp(a: const u8[:], b: const u8[:]) -> i64 {
    let m = if a.len < b.len { a.len } else { b.len };
    for i in m {
        if a[i] < b[i] { return -1; }
        if a[i] > b[i] { return 1; }
    }
    if a.len < b.len { return -1; }
    if a.len > b.len { return 1; }
    return 0;
}

// Binary search for exact entity key (including trailing ';' when present).
fn lookup_entity(tbl: const EntityTable&, key: const u8[:]) -> i64 {
    var lo: i64 = 0;
    var hi: i64 = tbl.count - 1;
    while lo <= hi {
        let mid = lo + (hi - lo) / 2;
        let cmp = bytes_cmp(entity_key_at(tbl, mid), key);
        if cmp == 0 { return mid; }
        if cmp < 0 { lo = mid + 1; } else { hi = mid - 1; }
    }
    return -1;
}

// Formally verified HTML5 C1 control codepoint replacement (never emits NUL, surrogate, or > U+10FFFF).
fn html5_map_cp(cp: u32) -> u32
    ensures valid_scalar: result >= 1 && result <= 0x10FFFF && !(result >= 0xD800 && result <= 0xDFFF)
{
    if cp == 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) { return 0xFFFD; }
    if cp == 0x80 { return 0x20AC; }
    if cp == 0x82 { return 0x201A; }
    if cp == 0x83 { return 0x0192; }
    if cp == 0x84 { return 0x201E; }
    if cp == 0x85 { return 0x2026; }
    if cp == 0x86 { return 0x2020; }
    if cp == 0x87 { return 0x2021; }
    if cp == 0x88 { return 0x02C6; }
    if cp == 0x89 { return 0x2030; }
    if cp == 0x8A { return 0x0160; }
    if cp == 0x8B { return 0x2039; }
    if cp == 0x8C { return 0x0152; }
    if cp == 0x8E { return 0x017D; }
    if cp == 0x91 { return 0x2018; }
    if cp == 0x92 { return 0x2019; }
    if cp == 0x93 { return 0x201C; }
    if cp == 0x94 { return 0x201D; }
    if cp == 0x95 { return 0x2022; }
    if cp == 0x96 { return 0x2013; }
    if cp == 0x97 { return 0x2014; }
    if cp == 0x98 { return 0x02DC; }
    if cp == 0x99 { return 0x2122; }
    if cp == 0x9A { return 0x0161; }
    if cp == 0x9B { return 0x203A; }
    if cp == 0x9C { return 0x0153; }
    if cp == 0x9E { return 0x017E; }
    if cp == 0x9F { return 0x0178; }
    return cp;
}

// Decode HTML5 named and numeric entities in `s`, appending decoded UTF-8 to `out`.
// Fast path: if no '&' is present, copies `s` directly in one chunk.
fn decode_html_entities(tbl: const EntityTable&, s: const u8[:], out: u8[>..]&, in_attr: bool = false) {
    let first_amp = find_bytes(s, "&", 0);
    if first_amp < 0 {
        out.append(s);
        return;
    }
    var i: i64 = 0;
    while i < s.len {
        let amp = find_bytes(s, "&", i);
        if amp < 0 {
            out.append(s[i..]);
            break;
        }
        if amp > i { out.append(s[i..amp]); }
        i = amp;

        // Numeric reference &#... or &#x...
        if i + 2 < s.len && s[i + 1] == '#' {
            var pos = i + 2;
            var is_hex = false;
            if s[pos] == 'x' || s[pos] == 'X' {
                is_hex = true;
                pos += 1;
            }
            let dstart = pos;
            var cp: u32 = 0;
            while pos < s.len {
                let c = s[pos];
                if is_hex {
                    var d: u32 = 0;
                    if c >= '0' && c <= '9' { d = c - '0'; }
                    else if c >= 'a' && c <= 'f' { d = 10 + (c - 'a'); }
                    else if c >= 'A' && c <= 'F' { d = 10 + (c - 'A'); }
                    else { break; }
                    if cp <= 0x10FFFF { cp = (cp << 4) | d; }
                } else {
                    if c >= '0' && c <= '9' {
                        if cp <= 0x10FFFF { cp = cp * 10 + (c - '0'); }
                    } else { break; }
                }
                pos += 1;
            }
            if pos > dstart {
                if pos < s.len && s[pos] == ';' { pos += 1; }
                let mapped = html5_map_cp(cp);
                append_utf8(mapped, out);
                i = pos;
                continue;
            }
            out.push('&');
            i += 1;
            continue;
        }

        // Named reference (up to 32 chars + optional ';')
        var matched = false;
        if tbl.loaded && i + 2 < s.len && is_ascii_alpha(s[i + 1]) {
            let max_end = if i + 34 < s.len { i + 34 } else { s.len };
            var semi: i64 = -1;
            var j = i + 1;
            while j < max_end {
                let c = s[j];
                if c == ';' { semi = j; break; }
                if !is_ascii_alnum(c) { break; }
                j += 1;
            }
            if semi > i + 1 {
                let idx = lookup_entity(tbl, s[i + 1..semi + 1]);
                if idx >= 0 {
                    out.append(entity_val_at(tbl, idx));
                    i = semi + 1;
                    matched = true;
                }
            }
            if !matched {
                // Try longest legacy prefix without semicolon (unless in attribute followed by alnum or '=')
                var k = j;
                while k > i + 1 {
                    let next_bad = in_attr && k < s.len && (is_ascii_alnum(s[k]) || s[k] == '=');
                    if !next_bad {
                        let idx = lookup_entity(tbl, s[i + 1..k]);
                        if idx >= 0 {
                            out.append(entity_val_at(tbl, idx));
                            i = k;
                            matched = true;
                            break;
                        }
                    }
                    k -= 1;
                }
            }
        }
        if !matched {
            out.push('&');
            i += 1;
        }
    }
}
