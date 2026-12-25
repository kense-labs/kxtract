// Redundant byline/credit line detection and author portrait exclusion.
// Mirrors `packages/dom-extractor/src/document-byline.js`.
namespace kxtract;

import std;

fn strip_by_prefix(s: const u8[:]) -> const u8[:], bool {
    var p: i64 = 0;
    if starts_with_icase(s, "page by ") { p = 8; }
    else if starts_with_icase(s, "article by ") { p = 11; }
    else if starts_with_icase(s, "written by ") { p = 11; }
    else if starts_with_icase(s, "posted by ") { p = 10; }
    else if starts_with_icase(s, "by ") { p = 3; }
    else { return s, false; }
    while p < s.len && is_ascii_ws(s[p]) { p += 1; }
    return s[p..], true;
}

fn strip_date_label_prefix(s: const u8[:]) -> const u8[:] {
    var cur = s;
    // Optional leading domain token `[\w.-]+\.[a-z]{2,}\.?\s+`
    var sp = find_bytes(cur, " ", 0);
    if sp > 3 {
        let tok = cur[..sp];
        if contains_bytes(tok, ".") {
            var ok = true;
            for i in tok.len {
                let c = tok[i];
                if !(is_ascii_alnum(c) || c == '.' || c == '-' || c == '_') { ok = false; break; }
            }
            if ok {
                let rest = trim_ws(cur[sp + 1..]);
                if starts_with_icase(rest, "last ") || starts_with_icase(rest, "published") || starts_with_icase(rest, "updated") {
                    cur = rest;
                }
            }
        }
    }
    if starts_with_icase(cur, "last ") {
        cur = trim_ws(cur[5..]);
    }
    if starts_with_icase(cur, "published") {
        cur = cur[9..];
    } else if starts_with_icase(cur, "updated") {
        cur = cur[7..];
    } else {
        return s;
    }
    if starts_with_icase(cur, " on") && (cur.len == 3 || cur[3] == ':' || is_ascii_ws(cur[3])) {
        cur = cur[3..];
    }
    var p: i64 = 0;
    while p < cur.len && (cur[p] == ':' || cur[p] == ' ') { p += 1; }
    return cur[p..];
}

// Mirrors `creditLine(heading, model, published)` in `document-byline.js`.
fn find_credit_line(tree: const DomTree&, heading_idx: i64, res: const ExtractionResult&) -> i64 {
    if heading_idx < 0 || !res.has_published_at || res.authors.len != 1 { return -1; }
    var nxt = tree.nodes[heading_idx].next_sibling;
    while nxt >= 0 && tree.nodes[nxt].is_text && is_blank(node_tag(tree, nxt)) {
        nxt = tree.nodes[nxt].next_sibling;
    }
    if nxt < 0 || tree.nodes[nxt].is_text || node_tag(tree, nxt) != "p" { return -1; }
    if dom_elem_child_count(tree, nxt) != 1 { return -1; }
    let sm = dom_first_elem_child(tree, nxt);
    if sm < 0 || node_tag(tree, sm) != "small" { return -1; }

    var label: u8[>..] = [];
    var sm_txt: u8[>..] = [];
    dom_norm_text(tree, nxt, label);
    dom_norm_text(tree, sm, sm_txt);
    if label.len == 0 || label.len > 180 || label[..] != sm_txt[..] { return -1; }

    let author = pool_get(res.pool[..], res.authors[0]);
    let body, had_by = strip_by_prefix(label[..]);
    if !had_by || !starts_with(body, author) { return -1; }

    var rest = body[author.len..];
    var p: i64 = 0;
    while p < rest.len {
        let c = rest[p];
        if c == ' ' || c == ',' || c == '.' || c == '|' || c == '-' {
            p += 1;
        } else if p + 1 < rest.len && c == 0xC2 && rest[p + 1] == 0xB7 {
            p += 2;
        } else {
            break;
        }
    }
    let date_str = strip_date_label_prefix(rest[p..]);
    let m = parse_date_string(date_str, false);
    if !m.ok || m.is_ambiguous || m.iso[..] != res.published_at[..] { return -1; }
    if m.raw_start != 0 || m.raw_len != date_str.len { return -1; }
    let pm = parse_date_string(res.published_str[..], true);
    if !pm.ok || pm.iso[..] != res.published_at[..] { return -1; }
    return nxt;
}

// Mirrors `authorPortraits(all, authors)` in `document-byline.js`.
fn collect_author_portraits(tree: const DomTree&, res: const ExtractionResult&,
                            pool_out: u8[>..]&, srcs_out: Span[>..]&) {
    srcs_out.clear();
    if res.authors.len == 0 { return; }
    var cbuf: u8[>..] = [];
    for ni in tree.order {
        if node_tag(tree, ni) != "img" { continue; }
        let alt, has_alt = node_attr(tree, ni, "alt");
        if !has_alt || alt.len != 0 { continue; }
        let src = node_attr_or(tree, ni, "src");
        if src.len == 0 || starts_with_icase(src, "data:") { continue; }
        let par = tree.nodes[ni].parent;
        if par <= 0 { continue; }
        let pt = node_tag(tree, par);
        if pt != "div" && pt != "span" && pt != "header" && pt != "a" { continue; }
        var total_kids: i64 = 0;
        var ch = tree.nodes[par].first_child;
        while ch >= 0 { total_kids += 1; ch = tree.nodes[ch].next_sibling; }
        if total_kids > 10 { continue; }

        var matched = false;
        ch = tree.nodes[par].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text && node_tag(tree, ch) != "img" {
                var has_author_text = false;
                var tc = tree.nodes[ch].first_child;
                while tc >= 0 {
                    if tree.nodes[tc].is_text {
                        clean_ws_into(node_tag(tree, tc), cbuf);
                        for ai in res.authors.len {
                            if cbuf[..] == pool_get(res.pool[..], res.authors[ai]) {
                                has_author_text = true;
                                break;
                            }
                        }
                    }
                    if has_author_text { break; }
                    tc = tree.nodes[tc].next_sibling;
                }
                if has_author_text {
                    dom_norm_text(tree, ch, cbuf);
                    if cbuf.len <= 120 { matched = true; break; }
                }
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if matched {
            srcs_out.push(pool_push(pool_out, src));
        }
    }
}

fn is_author_portrait_src(src: const u8[:], pool: const u8[:], srcs: const Span[:]) -> bool {
    for sp in srcs {
        if pool_get(pool, sp) == src { return true; }
    }
    return false;
}
