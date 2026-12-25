// Single-pass HTML pre-pruner: drops comments, scripts, styles, and chrome sections
// while preserving JSON-LD, TeX scripts, article/main regions, footer bylines, and React SSR slots.
// Mirrors `packages/dom-extractor/src/prune.js`.
namespace kxtract;

import std;

fn is_prune_target_tag(t: const u8[:]) -> i32 {
    // 1=script, 2=style, 3=svg, 4=nav, 5=footer, 6=noscript, 7=form, 8=aside
    if ascii_eq_icase(t, "script") { return 1; }
    if ascii_eq_icase(t, "style") { return 2; }
    if ascii_eq_icase(t, "svg") { return 3; }
    if ascii_eq_icase(t, "nav") { return 4; }
    if ascii_eq_icase(t, "footer") { return 5; }
    if ascii_eq_icase(t, "noscript") { return 6; }
    if ascii_eq_icase(t, "form") { return 7; }
    if ascii_eq_icase(t, "aside") { return 8; }
    return 0;
}

fn is_word_id(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    for i in s.len {
        let c = s[i];
        if !is_ascii_alnum(c) && c != '_' { return false; }
    }
    return true;
}

// Match trailing `$RC("B:...","S:...")` or `$RS("S:...","P:...")` inside a script tail.
fn parse_react_stream_call(tail: const u8[:], src_out: u8[>..]&, dst_out: u8[>..]&) -> bool {
    src_out.clear();
    dst_out.clear();
    let rpos = find_bytes(tail, "$R", 0);
    if rpos < 0 { return false; }
    // Scan from last "$R"
    var idx = rpos;
    var next_r = find_bytes(tail, "$R", idx + 2);
    while next_r >= 0 {
        idx = next_r;
        next_r = find_bytes(tail, "$R", idx + 2);
    }
    if idx > 0 && tail[idx - 1] != ';' { return false; }
    if idx + 6 >= tail.len { return false; }
    let kind = tail[idx + 2];
    if (kind != 'C' && kind != 'S') || tail[idx + 3] != '(' || tail[idx + 4] != '"' { return false; }
    let a1_start = idx + 5;
    let a1_end = find_bytes(tail, "\"", a1_start);
    if a1_end < 0 || a1_end + 3 >= tail.len { return false; }
    if tail[a1_end + 1] != ',' || tail[a1_end + 2] != '"' { return false; }
    let a2_start = a1_end + 3;
    let a2_end = find_bytes(tail, "\"", a2_start);
    if a2_end < 0 || a2_end + 1 >= tail.len || tail[a2_end + 1] != ')' { return false; }
    // Remainder after ')' must be optional ';' + whitespace only
    var rem = a2_end + 2;
    if rem < tail.len && tail[rem] == ';' { rem += 1; }
    while rem < tail.len {
        if !is_ascii_ws(tail[rem]) { return false; }
        rem += 1;
    }
    let a1 = tail[a1_start..a1_end];
    let a2 = tail[a2_start..a2_end];
    if kind == 'C' {
        // $RC("B:x","S:y") -> src=S:y, dst=B:x
        if !starts_with(a1, "B:") || !starts_with(a2, "S:") { return false; }
        if !is_word_id(a1[2..]) || !is_word_id(a2[2..]) { return false; }
        src_out.append(a2);
        dst_out.append(a1);
        return true;
    } else {
        // $RS("S:x","P:y") -> src=S:x, dst=P:y
        if !starts_with(a1, "S:") || !starts_with(a2, "P:") { return false; }
        if !is_word_id(a1[2..]) || !is_word_id(a2[2..]) { return false; }
        src_out.append(a1);
        dst_out.append(a2);
        return true;
    }
}

fn contains_article_or_main_tag(section: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos < section.len {
        let lt = find_bytes(section, "<", pos);
        if lt < 0 { return false; }
        if lt + 8 <= section.len && ascii_eq_icase(section[lt + 1..lt + 8], "article") {
            let after = if lt + 8 < section.len { section[lt + 8] } else { '>' };
            if !is_ascii_alnum(after) && after != '-' { return true; }
        }
        if lt + 5 <= section.len && ascii_eq_icase(section[lt + 1..lt + 5], "main") {
            let after = if lt + 5 < section.len { section[lt + 5] } else { '>' };
            if !is_ascii_alnum(after) && after != '-' { return true; }
        }
        pos = lt + 1;
    }
    return false;
}

fn svg_has_keep_signal(section: const u8[:]) -> bool {
    if contains_icase(section, "<text") || contains_icase(section, "<desc") { return true; }
    let gt = find_bytes(section, ">", 0);
    if gt > 0 {
        let open = section[..gt];
        if contains_icase(open, "aria-label=") &&
           (contains_icase(open, "role=\"img\"") || contains_icase(open, "role='img'") ||
            contains_icase(open, "role=\"graphics-symbol\"") || contains_icase(open, "role='graphics-symbol'")) {
            return true;
        }
    }
    return false;
}

fn aside_has_drop_class(section: const u8[:]) -> bool {
    let gt = find_bytes(section, ">", 0);
    if gt <= 0 { return false; }
    let open = section[..gt];
    return contains_word_icase(open, "widget") ||
           contains_word_icase(open, "post-aside") ||
           contains_word_icase(open, "footer-text-wrap");
}

fn trim_page(s: const u8[:], preserve: bool, out: u8[>..]&) {
    out.clear();
    var work: u8[>..] = [];
    var pair_pool: u8[>..] = [];
    var pairs: StreamPair[>..] = [];
    var pairs_overflow = false;
    var src_buf: u8[>..] = [];
    var dst_buf: u8[>..] = [];

    var pos: i64 = 0;
    var cur: i64 = 0;
    var active_kind: i32 = 0;
    var level: i64 = 0;
    var begin: i64 = 0;
    let n = s.len;

    while cur < n {
        let lt = find_bytes(s, "<", cur);
        if lt < 0 { break; }
        if lt + 1 >= n { break; }

        // HTML comment <!-- ... -->
        if lt + 3 < n && s[lt + 1] == '!' && s[lt + 2] == '-' && s[lt + 3] == '-' {
            let end_c = find_bytes(s, "-->", lt + 4);
            if end_c < 0 {
                out.clear();
                out.append(s);
                return;
            }
            cur = end_c + 3;
            if active_kind == 0 {
                work.append(s[pos..lt]);
                pos = cur;
            }
            continue;
        }

        let is_close = s[lt + 1] == '/';
        var p = if is_close { lt + 2 } else { lt + 1 };
        let tstart = p;
        while p < n && is_ascii_alpha(s[p]) { p += 1; }
        let tname = s[tstart..p];
        if p < n && (is_ascii_digit(s[p]) || s[p] == '-' || s[p] == '_') {
            cur = lt + 1;
            continue;
        }
        let kind = is_prune_target_tag(tname);
        if kind == 0 {
            cur = lt + 1;
            continue;
        }

        // Scan to closing '>' respecting quotes
        var q: u8 = 0;
        var gt = p;
        var bad = false;
        while gt < n {
            let c = s[gt];
            if q != 0 {
                if c == q { q = 0; }
            } else if c == '"' || c == '\'' {
                q = c;
            } else if c == '>' {
                break;
            } else if c == '<' {
                bad = true;
                break;
            }
            gt += 1;
        }
        if bad || gt >= n {
            cur = lt + 1;
            continue;
        }
        let tag_end = gt + 1;
        let open_tag = s[lt..tag_end];

        // Raw text tags: script (1), style (2)
        if kind == 1 || kind == 2 {
            if is_close {
                cur = tag_end;
                continue;
            }
            let close_pat = if kind == 1 { "</script>" } else { "</style>" };
            let j = find_bytes_icase(s, close_pat, tag_end);
            if j < 0 {
                out.clear();
                out.append(s);
                return;
            }
            let is_jsonld = kind == 1 && contains_icase(open_tag, "ld+json");
            let is_tex = kind == 1 && preserve && contains_icase(open_tag, "math/tex");
            if !pairs_overflow && kind == 1 && active_kind == 0 && !is_jsonld {
                let tail_start = if j - 128 > tag_end { j - 128 } else { tag_end };
                if parse_react_stream_call(s[tail_start..j], src_buf, dst_buf) {
                    // Upsert pair by src_id
                    var replaced = false;
                    for pi in pairs.len {
                        if pool_get(pair_pool[..], pairs[pi].src_id) == src_buf[..] {
                            pairs[pi].dst_id = pool_push(pair_pool, dst_buf[..]);
                            replaced = true;
                            break;
                        }
                    }
                    if !replaced {
                        pairs.push(StreamPair {
                            src_id: pool_push(pair_pool, src_buf[..]),
                            dst_id: pool_push(pair_pool, dst_buf[..]),
                        });
                    }
                    if pairs.len > 64 {
                        pairs_overflow = true;
                        pairs.clear();
                    }
                }
            }
            cur = j + close_pat.len;
            if active_kind == 0 && !is_jsonld && !is_tex {
                work.append(s[pos..lt]);
                pos = cur;
            }
            continue;
        }

        // Auxiliary container tags: svg(3), nav(4), footer(5), noscript(6), form(7), aside(8)
        if active_kind == 0 {
            if is_close || (gt > p && s[gt - 1] == '/') {
                cur = tag_end;
                continue;
            }
            active_kind = kind;
            level = 1;
            begin = lt;
            work.append(s[pos..lt]);
        } else if kind == active_kind {
            if !is_close {
                level += 1;
            } else {
                level -= 1;
                if level == 0 {
                    let section = s[begin..tag_end];
                    var keep = contains_article_or_main_tag(section);
                    if !keep && kind == 7 && section.len > 12000 { keep = true; }
                    if !keep && preserve {
                        if kind == 6 { keep = true; }
                        else if kind == 8 && (!aside_has_drop_class(section) || contains_icase(section, "footnote") || contains_icase(section, "footdef")) { keep = true; }
                        else if kind == 3 && svg_has_keep_signal(section) { keep = true; }
                        else if kind == 5 && (contains_icase(section, "footnote") || contains_icase(section, "footdef")) { keep = true; }
                    }
                    if !keep && kind == 5 && (contains_icase(section, "author") || contains_icase(section, "byline") || contains_icase(section, "ld+json")) {
                        keep = true;
                    }
                    if keep {
                        work.append(section);
                    } else {
                        work.push(' ');
                    }
                    active_kind = 0;
                    pos = tag_end;
                }
            }
        }
        cur = tag_end;
    }

    if active_kind != 0 {
        out.clear();
        out.append(s);
        return;
    }
    work.append(s[pos..]);
    if !pairs_overflow && pairs.len > 0 {
        restore_sections(work[..], pair_pool[..], pairs[..], out);
    } else {
        out.append(work[..]);
    }
}
