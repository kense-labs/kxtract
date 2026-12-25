// Multi-source author / byline candidate extraction and 70-feature vector builder.
// Mirrors `packages/dom-extractor/research/v10/author.js`.
namespace kxtract;

import std;

const AUTHOR_FEAT_DIM: i64 = 70;
const AUTHOR_INF_DIST: i64 = 1000000000;

struct AuthorCandidate {
    value:       Span    = Span { .. },
    norm_key:    Span    = Span { .. },
    bits:        u8[23]  = [0; 23],
    hits:        i64     = 0,
    visible:     i64     = 0,
    clean:       i64     = 0,
    credit:      i64     = 0,
    first:       i64     = AUTHOR_INF_DIST,
    near:        i64     = AUTHOR_INF_DIST,
    time_dist:   i64     = AUTHOR_INF_DIST,
    prior:       i64     = 0,
    comment:     i64     = 0,
    by_hits:     i64     = 0,
    link_hits:   i64     = 0,
    linked_name: i64     = 0,
    sig_hits:    i64     = 0,
    x:           f64[70] = [0.0; 70],
}

root struct AuthorCandidates {
    pool:  u8[>..]              = [],
    items: AuthorCandidate[>..] = [],
}

fn has_profile_href(href: const u8[:]) -> bool {
    if href.len < 3 { return false; }
    return contains_icase(href, "/author/") || contains_icase(href, "/authors/") ||
           contains_icase(href, "/people/") || contains_icase(href, "/contributor/") ||
           contains_icase(href, "/contributors/") || contains_icase(href, "/profile/") ||
           contains_icase(href, "/writer/") || contains_icase(href, "/writers/") ||
           contains_icase(href, "/user/") || contains_icase(href, "/users/") ||
           contains_bytes(href, "/@");
}

fn has_calendar_hint(s: const u8[:]) -> bool {
    // 4-digit year 19xx/20xx or month abbreviation followed by space+digit
    var i: i64 = 0;
    while i + 3 < s.len {
        if (s[i] == '1' && s[i + 1] == '9' || s[i] == '2' && s[i + 1] == '0') &&
           is_ascii_digit(s[i + 2]) && is_ascii_digit(s[i + 3]) {
            let l_ok = i == 0 || !is_ascii_alnum(s[i - 1]);
            let r_ok = i + 4 == s.len || !is_ascii_alnum(s[i + 4]);
            if l_ok && r_ok { return true; }
        }
        if is_ascii_alpha(s[i]) && (i == 0 || !is_ascii_alnum(s[i - 1])) {
            var p = i;
            while p < s.len && is_ascii_alpha(s[p]) { p += 1; }
            if lookup_month_name(s[i..p]) > 0 {
                var q = p;
                if q < s.len && s[q] == '.' { q += 1; }
                if q < s.len && is_ascii_ws(s[q]) {
                    while q < s.len && is_ascii_ws(s[q]) { q += 1; }
                    if q < s.len && is_ascii_digit(s[q]) { return true; }
                }
            }
            i = p;
            continue;
        }
        i += 1;
    }
    return false;
}

// Find byline cue ("written by ", "posted by ", "author: ", "by ") and return (match_start, match_end).
fn find_byline_cue(s: const u8[:]) -> i64, i64 {
    var i: i64 = 0;
    while i < s.len {
        if is_ascii_alpha(s[i]) && (i == 0 || !is_ascii_alnum(s[i - 1])) {
            let rest = s[i..];
            var adv: i64 = 0;
            if starts_with_icase(rest, "written") || starts_with_icase(rest, "posted") ||
               starts_with_icase(rest, "published") || starts_with_icase(rest, "created") ||
               starts_with_icase(rest, "edited") || starts_with_icase(rest, "contributed") {
                var p = i;
                while p < s.len && is_ascii_alpha(s[p]) { p += 1; }
                var q = p;
                while q < s.len && is_ascii_ws(s[q]) { q += 1; }
                if q > p && starts_with_icase(s[q..], "by") {
                    let b_end = q + 2;
                    if b_end < s.len && !is_ascii_alnum(s[b_end]) { adv = b_end - i; }
                }
            } else if starts_with_icase(rest, "authors") && (rest.len == 7 || !is_ascii_alnum(rest[7])) {
                adv = 7;
            } else if starts_with_icase(rest, "author") && (rest.len == 6 || !is_ascii_alnum(rest[6])) {
                adv = 6;
            } else if starts_with_icase(rest, "by") && (rest.len == 2 || !is_ascii_alnum(rest[2])) {
                adv = 2;
            }
            if adv > 0 {
                var end = i + adv;
                if end < s.len && (s[end] == ':' || s[end] == '-') { end += 1; }
                var ws = end;
                while ws < s.len && is_ascii_ws(s[ws]) { ws += 1; }
                if ws > end || (end < s.len && s[end - 1] == ':') {
                    return i, ws;
                }
            }
        }
        i += 1;
    }
    return -1, -1;
}

fn strip_leading_byline_cue(raw: const u8[:]) -> const u8[:] {
    let s = trim_ws(raw);
    let ms, me = find_byline_cue(s);
    if ms == 0 && me > 0 { return trim_ws(s[me..]); }
    return s;
}

fn is_author_name_chars(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < s.len {
        let cp, step = utf8_decode_at(s, i);
        if step <= 0 { break; }
        let ok = is_unicode_letter(cp) || cp == ' ' || cp == '.' || cp == '\'' || cp == '-' || cp == 0x2019;
        if !ok { return false; }
        i += step;
    }
    return s.len > 0;
}

fn is_two_cap_words(s: const u8[:]) -> bool {
    let cp0, n0 = utf8_decode_at(s, 0);
    if n0 <= 0 || !is_unicode_upper(cp0) { return false; }
    var i = n0;
    while i < s.len {
        let cp, step = utf8_decode_at(s, i);
        if step <= 0 { break; }
        if cp == ' ' {
            if i + 1 < s.len {
                let cp2, _ = utf8_decode_at(s, i + 1);
                return is_unicode_upper(cp2);
            }
            return false;
        }
        if !(is_unicode_letter(cp) || cp == '\'' || cp == '-' || cp == 0x2019) { return false; }
        i += step;
    }
    return false;
}

fn has_digit_byte(s: const u8[:]) -> bool {
    for i in s.len { if is_ascii_digit(s[i]) { return true; } }
    return false;
}

fn has_special_sep_byte(s: const u8[:]) -> bool {
    for i in s.len {
        let c = s[i];
        if c == '|' || c == '@' || c == '/' || c == ':' { return true; }
    }
    return false;
}

fn is_team_like_name(s: const u8[:]) -> bool {
    return contains_word_icase(s, "team") || contains_word_icase(s, "staff") ||
           contains_word_icase(s, "editorial") || contains_word_icase(s, "editor") ||
           contains_word_icase(s, "editors") || contains_word_icase(s, "news") ||
           contains_word_icase(s, "blog") || contains_word_icase(s, "support");
}

fn add_author_cand(out: AuthorCandidates&, tree: const DomTree&, raw_s: const u8[:], source: i64,
                   node_idx: i64, heading_nid: i64, lead_nid: i64, time_nids: const i64[:]) {
    if raw_s.len == 0 || js_str_len(raw_s) > 400 { return; }
    if starts_with_icase(raw_s, "http:") || starts_with_icase(raw_s, "https:") || starts_with(raw_s, "/") { return; }
    let stripped = strip_leading_byline_cue(raw_s);
    if stripped.len == 0 { return; }

    // Split on ',', ';', '|', '·', '•', ' and ', ' & '
    var pos: i64 = 0;
    var tmp: u8[>..] = [];
    var kbuf: u8[>..] = [];
    while pos <= stripped.len {
        var next = pos;
        var sep_len: i64 = 0;
        while next < stripped.len {
            let c = stripped[next];
            if c == ',' || c == ';' || c == '|' { sep_len = 1; break; }
            if next + 1 < stripped.len && c == 0xC2 && stripped[next + 1] == 0xB7 { sep_len = 2; break; }
            if next + 2 < stripped.len && c == 0xE2 && stripped[next + 1] == 0x80 && stripped[next + 2] == 0xA2 { sep_len = 3; break; }
            if c == ' ' && next + 5 <= stripped.len && ascii_eq_icase(stripped[next..next + 5], " and ") { sep_len = 5; break; }
            if c == ' ' && next + 3 <= stripped.len && stripped[next..next + 3] == " & " { sep_len = 3; break; }
            next += 1;
        }
        var part = trim_ws(stripped[pos..next]);
        // Trim leading "and " / "& " and outer punctuation
        if starts_with_icase(part, "and ") { part = trim_ws(part[4..]); }
        else if starts_with(part, "& ") { part = trim_ws(part[2..]); }
        while part.len > 0 && (part[0] == ':' || part[0] == '[' || part[0] == '(' || is_ascii_ws(part[0])) { part = part[1..]; }
        while part.len > 0 && (part[part.len - 1] == ']' || part[part.len - 1] == ')' || is_ascii_ws(part[part.len - 1])) { part = part[..part.len - 1]; }
        clean_ws_into(part, tmp);

        if tmp.len > 0 && js_str_len(tmp[..]) <= 110 && has_unicode_letter(tmp[..]) {
            key_normalize_into(tmp[..], kbuf);
            if kbuf.len > 0 {
                var found: i64 = -1;
                for ci in out.items.len {
                    if pool_get(out.pool[..], out.items[ci].norm_key) == kbuf[..] { found = ci; break; }
                }
                if found < 0 {
                    found = out.items.len;
                    out.items.push(AuthorCandidate {
                        value: pool_push(out.pool, tmp[..]),
                        norm_key: pool_push(out.pool, kbuf[..]),
                        ..
                    });
                }
                if source >= 0 && source < 23 { out.items[found].bits[source] = 1; }
                out.items[found].hits += 1;
                if node_idx >= 0 {
                    let nd = tree.nodes[node_idx];
                    let nid = nd.node_id;
                    if nid < out.items[found].first { out.items[found].first = nid; }
                    if heading_nid > 0 {
                        let d = abs(nid - heading_nid);
                        if d < out.items[found].near { out.items[found].near = d; }
                    }
                    if lead_nid > 0 && nid < lead_nid { out.items[found].prior += 1; }
                    let lim_t = if time_nids.len < 12 { time_nids.len } else { 12 };
                    for ti in 0..lim_t {
                        let td = abs(nid - time_nids[ti]);
                        if td < out.items[found].time_dist { out.items[found].time_dist = td; }
                    }
                    if !ctx_has(nd.ctx, CTX_IS_HIDDEN) { out.items[found].visible += 1; }
                    if nd.ctx.chrome == 0 && !ctx_has(nd.ctx, CTX_IN_NAV) && !ctx_has(nd.ctx, CTX_IN_FOOTER) {
                        out.items[found].clean += 1;
                    }
                    if ctx_chrome_has(nd.ctx, CHROME_COMMENT) { out.items[found].comment += 1; }
                    let nt = node_tag(tree, node_idx);
                    if nt == "a" { out.items[found].link_hits += 1; }
                    let ms, _ = find_byline_cue(raw_s);
                    var prev_by = false;
                    if ms < 0 && nd.parent >= 0 {
                        // Check immediate previous sibling text ending with "by"
                        var prev_sib: i64 = -1;
                        var ch = tree.nodes[nd.parent].first_child;
                        while ch >= 0 && ch != node_idx {
                            prev_sib = ch;
                            ch = tree.nodes[ch].next_sibling;
                        }
                        if prev_sib >= 0 && tree.nodes[prev_sib].is_text {
                            let pt = trim_ws(node_tag(tree, prev_sib));
                            if ascii_eq_icase(pt, "by") || (pt.len >= 3 && ascii_eq_icase(pt[pt.len - 2..], "by") && !is_ascii_alnum(pt[pt.len - 3])) {
                                prev_by = true;
                            }
                        }
                    }
                    if ms >= 0 || prev_by { out.items[found].by_hits += 1; }
                    if has_profile_href(node_attr_or(tree, node_idx, "href")) { out.items[found].linked_name += 1; }
                    if ctx_ext_has(nd.ctx, EXT_BYLINE) || ctx_ext_has(nd.ctx, EXT_AUTHOR) { out.items[found].credit += 1; }
                    let rel = node_attr_or(tree, node_idx, "rel");
                    let ip = node_attr_or(tree, node_idx, "itemprop");
                    if rel == "author" || ip == "author" { out.items[found].sig_hits += 1; }
                }
            }
        }

        if sep_len == 0 { break; }
        pos = next + sep_len;
    }
}

fn extract_author_candidates(meta: const PageMetadata&, tree: const DomTree&, out: AuthorCandidates&) {
    out.pool.clear();
    out.items.clear();

    let h1_idx = dom_find_first(tree, 0, "h1");
    let heading_nid = if h1_idx >= 0 { tree.nodes[h1_idx].node_id } else { 0 };
    var lead_nid: i64 = 0;
    for b in tree.blocks {
        if pool_get(tree.pool[..], b.tag) == "p" && b.word_count > 12 &&
           !ctx_has(b.ctx, CTX_IS_HIDDEN) && !ctx_has(b.ctx, CTX_IN_NAV) {
            lead_nid = tree.nodes[b.elem_idx].node_id;
            break;
        }
    }
    let end_nid = if tree.blocks.len > 0 { tree.nodes[tree.blocks[tree.blocks.len - 1].elem_idx].node_id } else { 1 };
    let end_f: f64 = if end_nid > 0 { end_nid } else { 1 };

    var time_nids: i64[>..] = [];
    for ni in tree.order {
        if node_tag(tree, ni) == "time" { time_nids.push(tree.nodes[ni].node_id); }
    }

    // 1. JSON-LD authors
    for art in meta.jsonld_articles {
        for ai in art.authors_start..art.authors_start + art.authors_len {
            let au = meta.jsonld_authors[ai];
            let src: i64 = if au.entity_type == ENTITY_PERSON { 0 }
                           else if au.entity_type == ENTITY_ORG { 1 }
                           else { 2 };
            add_author_cand(out, tree, meta_str(meta, au.name), src, -1, heading_nid, lead_nid, time_nids[..]);
        }
    }
    // 2. Meta authors & site name
    for ma in meta.meta_authors {
        if !ma.is_url {
            add_author_cand(out, tree, meta_str(meta, ma.value), 3, -1, heading_nid, lead_nid, time_nids[..]);
        }
    }
    if meta.og_site_name.len > 0 {
        add_author_cand(out, tree, meta_str(meta, meta.og_site_name), 18, -1, heading_nid, lead_nid, time_nids[..]);
    }

    // 3. DOM nodes
    var txt_buf: u8[>..] = [];
    for ni in tree.order {
        let tag = node_tag(tree, ni);
        if tag == "meta" {
            let ip = node_attr_or(tree, ni, "itemprop");
            let prop = node_attr_or(tree, ni, "property");
            let nm = node_attr_or(tree, ni, "name");
            let content = node_attr_or(tree, ni, "content");
            let key_a = if ip.len > 0 { ip } else if prop.len > 0 { prop } else { nm };
            if content.len > 0 {
                if contains_word_icase(key_a, "author") || starts_with_icase(key_a, "creator") {
                    add_author_cand(out, tree, content, 9, -1, heading_nid, lead_nid, time_nids[..]);
                }
                let np = if nm.len > 0 { nm } else { prop };
                if ascii_eq_icase(np, "fediverse:creator") || ascii_eq_icase(np, "twitter:site") ||
                   ascii_eq_icase(np, "byl") || ascii_eq_icase(np, "byline") || ascii_eq_icase(np, "dc.creator.name") {
                    add_author_cand(out, tree, content, 20, -1, heading_nid, lead_nid, time_nids[..]);
                }
                if nm == "twitter:creator" {
                    add_author_cand(out, tree, content, 10, -1, heading_nid, lead_nid, time_nids[..]);
                }
            }
        }
        if tag == "a" {
            let href = node_attr_or(tree, ni, "href");
            if starts_with_icase(href, "mailto:") {
                dom_readable_text(tree, ni, txt_buf, false);
                add_author_cand(out, tree, txt_buf[..], 19, ni, heading_nid, lead_nid, time_nids[..]);
            }
            if (href == "/" || href == "./") && ctx_has(tree.nodes[ni].ctx, CTX_IN_HEADER) {
                dom_readable_text(tree, ni, txt_buf, false);
                add_author_cand(out, tree, txt_buf[..], 21, ni, heading_nid, lead_nid, time_nids[..]);
            }
            if contains_word_icase(node_attr_or(tree, ni, "rel"), "me") {
                dom_readable_text(tree, ni, txt_buf, false);
                add_author_cand(out, tree, txt_buf[..], 14, ni, heading_nid, lead_nid, time_nids[..]);
            }
            if has_profile_href(href) {
                dom_readable_text(tree, ni, txt_buf, false);
                add_author_cand(out, tree, txt_buf[..], 5, ni, heading_nid, lead_nid, time_nids[..]);
            }
            let atitle = node_attr_or(tree, ni, "title");
            if starts_with_icase(atitle, "posts by ") || starts_with_icase(atitle, "articles by ") || starts_with_icase(atitle, "more by ") {
                let byp = find_bytes_icase(atitle, "by ", 0);
                if byp >= 0 {
                    add_author_cand(out, tree, atitle[byp + 3..], 11, ni, heading_nid, lead_nid, time_nids[..]);
                }
            }
        }
        let ip = node_attr_or(tree, ni, "itemprop");
        let rel = node_attr_or(tree, ni, "rel");
        if ip == "name" {
            var has_au_anc = false;
            var p = tree.nodes[ni].parent;
            while p > 0 {
                let pip = node_attr_or(tree, p, "itemprop");
                if pip == "author" || pip == "creator" { has_au_anc = true; break; }
                p = tree.nodes[p].parent;
            }
            if has_au_anc {
                let c = node_attr_or(tree, ni, "content");
                if c.len > 0 { add_author_cand(out, tree, c, 15, ni, heading_nid, lead_nid, time_nids[..]); }
                else {
                    dom_readable_text(tree, ni, txt_buf, false);
                    add_author_cand(out, tree, txt_buf[..], 15, ni, heading_nid, lead_nid, time_nids[..]);
                }
            }
        }
        if tag == "img" {
            let alt = node_attr_or(tree, ni, "alt");
            let cls_src = node_attr_or(tree, ni, "class");
            let src = node_attr_or(tree, ni, "src");
            if alt.len > 0 && (contains_icase(cls_src, "avatar") || contains_icase(cls_src, "author") || contains_icase(cls_src, "profile") ||
                               contains_icase(src, "avatar") || contains_icase(src, "author") || contains_icase(src, "profile")) {
                add_author_cand(out, tree, alt, 16, ni, heading_nid, lead_nid, time_nids[..]);
            }
        }
        if rel == "author" || ip == "author" {
            let c = node_attr_or(tree, ni, "content");
            if c.len > 0 { add_author_cand(out, tree, c, 4, ni, heading_nid, lead_nid, time_nids[..]); }
            else {
                dom_readable_text(tree, ni, txt_buf, false);
                add_author_cand(out, tree, txt_buf[..], 4, ni, heading_nid, lead_nid, time_nids[..]);
            }
        }
        if (tag == "a" || tag == "span" || tag == "b" || tag == "strong" || tag == "small" || tag == "address" || tag == "em" || tag == "i") &&
           (ctx_ext_has(tree.nodes[ni].ctx, EXT_AUTHOR) || ctx_ext_has(tree.nodes[ni].ctx, EXT_BYLINE)) {
            dom_readable_text(tree, ni, txt_buf, false);
            add_author_cand(out, tree, txt_buf[..], 6, ni, heading_nid, lead_nid, time_nids[..]);
        }
    }

    // 4. Blocks (short blocks <= 220 chars)
    for b in tree.blocks {
        let s = pool_get(tree.pool[..], b.text);
        if b.char_count > 220 { continue; }
        let ni = b.elem_idx;
        let has_au = ctx_ext_has(b.ctx, EXT_AUTHOR) || ctx_ext_has(b.ctx, EXT_BYLINE);
        if has_au { add_author_cand(out, tree, s, 7, ni, heading_nid, lead_nid, time_nids[..]); }
        let ms, me = find_byline_cue(s);
        let has_cal = has_calendar_hint(s);
        var cue_ok = false;
        if ms >= 0 {
            if ms == 0 || has_au || has_cal { cue_ok = true; }
            else {
                let prev = trim_ws(s[..ms]);
                if prev.len > 0 {
                    let lc = prev[prev.len - 1];
                    if lc == '|' || lc == ':' || lc == '-' { cue_ok = true; }
                }
            }
        }
        if cue_ok { add_author_cand(out, tree, s[me..], 8, ni, heading_nid, lead_nid, time_nids[..]); }
        if b.word_count > 1 && b.word_count <= 5 && is_author_name_chars(s) {
            add_author_cand(out, tree, s, 12, ni, heading_nid, lead_nid, time_nids[..]);
        }
        if cue_ok || has_au || has_cal {
            var ch = tree.nodes[ni].first_child;
            while ch >= 0 {
                if tree.nodes[ch].is_text {
                    let ct = trim_ws(node_tag(tree, ch));
                    if ct.len > 0 && ct != s {
                        add_author_cand(out, tree, ct, 17, ni, heading_nid, lead_nid, time_nids[..]);
                    }
                }
                ch = tree.nodes[ch].next_sibling;
            }
        }
    }

    // 5. Compute relative features & pack 70-element vectors
    let count_all = out.items.len;
    if count_all == 0 { return; }

    var brand: u8[>..] = [];
    var title_k: u8[>..] = [];
    key_normalize_into(meta_str(meta, meta.og_site_name), brand);
    key_normalize_into(meta_str(meta, meta.page_title), title_k);

    var max_hits: i64 = 1;
    var max_levels: i64 = 0;
    var closest: i64 = AUTHOR_INF_DIST;
    var earliest: i64 = -1;
    var c0: i64 = 0;
    var c3: i64 = 0;
    var c5: i64 = 0;
    var c6: i64 = 0;
    var c8: i64 = 0;
    var named: i64 = 0;

    for i in count_all {
        let z = out.items[i];
        if z.hits > max_hits { max_hits = z.hits; }
        var lv: i64 = 0;
        for b in 0..23 { lv += z.bits[b]; }
        if lv > max_levels { max_levels = lv; }
        let ld = min(z.near, z.time_dist);
        if ld < closest { closest = ld; }
        if earliest < 0 && (z.credit > 0 || z.by_hits > 0 || z.sig_hits > 0 || z.linked_name > 0) {
            earliest = i;
        }
        c0 += z.bits[0];
        c3 += z.bits[3];
        c5 += z.bits[5];
        c6 += z.bits[6];
        c8 += z.bits[8];
        if z.bits[0] != 0 || z.bits[1] != 0 || z.bits[2] != 0 || z.bits[3] != 0 || z.bits[4] != 0 {
            named += 1;
        }
    }

    for i in count_all {
        let z = out.items[i];
        let s = pool_get(out.pool[..], z.value);
        let k = pool_get(out.pool[..], z.norm_key);
        var lv: i64 = 0;
        for b in 0..23 {
            out.items[i].x[b] = z.bits[b];
            lv += z.bits[b];
        }
        let ld = min(z.near, z.time_dist);
        let d_near: f64 = if z.near < AUTHOR_INF_DIST { z.near } else { -1 };
        let d_time: f64 = if z.time_dist < AUTHOR_INF_DIST { z.time_dist } else { -1 };
        let d_first: f64 = if z.first < AUTHOR_INF_DIST { z.first } else { -1 };
        let cp0, _ = utf8_decode_at(s, 0);
        let last_ch = if s.len > 0 { s[s.len - 1] } else { 0 };
        // Space-split count for JS `s.split(" ").length`
        var sp_words: i64 = 1;
        for si in s.len { if s[si] == ' ' { sp_words += 1; } }

        out.items[i].x[23] = if ld == closest { 1.0 } else { 0.0 };
        out.items[i].x[24] = if i == earliest { 1.0 } else { 0.0 };
        out.items[i].x[25] = c0;
        out.items[i].x[26] = c3;
        out.items[i].x[27] = c5;
        out.items[i].x[28] = c6;
        out.items[i].x[29] = c8;
        out.items[i].x[30] = z.hits;
        out.items[i].x[31] = lv;
        out.items[i].x[32] = i;
        out.items[i].x[33] = count_all;
        out.items[i].x[34] = js_str_len(s);
        out.items[i].x[35] = sp_words;
        out.items[i].x[36] = if has_digit_byte(s) { 1.0 } else { 0.0 };
        out.items[i].x[37] = if has_special_sep_byte(s) { 1.0 } else { 0.0 };
        out.items[i].x[38] = if is_unicode_upper(cp0) { 1.0 } else { 0.0 };
        out.items[i].x[39] = if is_two_cap_words(s) { 1.0 } else { 0.0 };
        out.items[i].x[40] = if has_calendar_hint(s) { 1.0 } else { 0.0 };
        out.items[i].x[41] = if k == brand[..] { 1.0 } else { 0.0 };
        out.items[i].x[42] = if k.len > 0 && contains_bytes(title_k[..], k) { 1.0 } else { 0.0 };
        out.items[i].x[43] = (z.hits as f64) / max_hits;
        out.items[i].x[44] = lv - max_levels;
        out.items[i].x[45] = named;
        out.items[i].x[46] = if brand.len > 0 && k.len > 0 && contains_bytes(brand[..], k) { 1.0 } else { 0.0 };
        out.items[i].x[47] = if brand.len > 0 && contains_bytes(k, brand[..]) { 1.0 } else { 0.0 };
        out.items[i].x[48] = if s.len > 0 && s[0] == '@' { 1.0 } else { 0.0 };
        out.items[i].x[49] = if z.bits[18] != 0 && z.visible > 0 { 1.0 } else { 0.0 };
        out.items[i].x[50] = z.visible;
        out.items[i].x[51] = z.clean;
        out.items[i].x[52] = z.credit;
        out.items[i].x[53] = z.comment;
        out.items[i].x[54] = z.by_hits;
        out.items[i].x[55] = z.prior;
        out.items[i].x[56] = z.link_hits;
        out.items[i].x[57] = z.linked_name;
        out.items[i].x[58] = z.sig_hits;
        out.items[i].x[59] = d_near;
        out.items[i].x[60] = d_time;
        out.items[i].x[61] = d_first;
        out.items[i].x[62] = d_first / end_f;
        out.items[i].x[63] = (z.clean as f64) / z.hits;
        out.items[i].x[64] = (z.comment as f64) / z.hits;
        out.items[i].x[65] = if lead_nid > 0 { 1.0 } else { 0.0 };
        out.items[i].x[66] = if heading_nid > 0 { 1.0 } else { 0.0 };
        out.items[i].x[67] = if is_team_like_name(s) { 1.0 } else { 0.0 };
        out.items[i].x[68] = if last_ch == '.' || last_ch == '!' || last_ch == '?' { 1.0 } else { 0.0 };
        out.items[i].x[69] = if is_author_name_chars(s) { 1.0 } else { 0.0 };
    }
}
