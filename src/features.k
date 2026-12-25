// Exact v10.4 feature extraction for all 8 GBDT forests:
// doc[13], title[48], date[48], author[70], root[32], and body[93].
// Mirrors `packages/dom-extractor/research/v10/features.js` + compiled v10.4 slot layout.
namespace kxtract;

import std;

struct CandItem {
    value:    Span    = Span { .. },
    raw:      Span    = Span { .. },
    norm_key: Span    = Span { .. },
    bits:     u8[12]  = [0; 12],
    hits:     i64     = 0,
    node_idx: i64     = -1,
    x:        f64[48] = [0.0; 48],
}

struct NodeAgg {
    node_idx:     i64 = -1,
    first:        i64 = 0,
    last:         i64 = 0,
    count:        i64 = 0,
    words:        i64 = 0,
    linked:       i64 = 0,
    prose:        i64 = 0,
    longest:      i64 = 0,
    paras:        i64 = 0,
    rep_count:    i64 = 0,
    rep_ordinal:  i64 = 0,
    rep_words:    i64 = 0,
}

struct RootRow {
    node_idx: i64     = -1,
    x:        f64[32] = [0.0; 32],
}

struct BodyRow {
    block_idx: i64     = 0,
    x:         f64[93] = [0.0; 93],
}

root struct PageFeatures {
    pool:        u8[>..]       = [],
    doc:         f64[13]       = [0.0; 13],
    titles:      CandItem[>..] = [],
    dates:       CandItem[>..] = [],
    body_rows:   BodyRow[>..]  = [],
    root_rows:   RootRow[>..]  = [],
    aggs:        NodeAgg[>..]  = [],
    node_to_agg: i64[>..]      = [],
}

fn add_td_cand(pool: u8[>..]&, list: CandItem[>..]&, val_in: const u8[:], raw_in: const u8[:], col: i64, node_idx: i64) {
    var clean: u8[>..] = [];
    clean_ws_into(val_in, clean);
    if clean.len == 0 || js_str_len(clean[..]) > 500 { return; }
    var kbuf: u8[>..] = [];
    key_normalize_into(clean[..], kbuf);
    if kbuf.len == 0 { return; }
    var idx: i64 = -1;
    for i in list.len {
        if pool_get(pool[..], list[i].norm_key) == kbuf[..] { idx = i; break; }
    }
    if idx < 0 {
        idx = list.len;
        let r_use = if raw_in.len > 0 { raw_in } else { clean[..] };
        list.push(CandItem {
            value: pool_push(pool, clean[..]),
            raw: pool_push(pool, r_use),
            norm_key: pool_push(pool, kbuf[..]),
            node_idx: node_idx,
            ..
        });
    }
    if col >= 0 && col < 12 { list[idx].bits[col] = 1; }
    list[idx].hits += 1;
    if node_idx >= 0 && list[idx].node_idx < 0 { list[idx].node_idx = node_idx; }
}

fn add_date_cand(pool: u8[>..]&, full_list: CandItem[>..]&, month_list: CandItem[>..]&,
                 tree: const DomTree&, raw: const u8[:], col: i64, node_idx: i64, linked: bool) {
    if raw.len == 0 || col == 2 || col == 3 { return; }
    if node_idx >= 0 {
        if ctx_has(tree.nodes[node_idx].ctx, CTX_IN_CODE) { return; }
        if dom_has_ancestor_tag(tree, node_idx, "blockquote") { return; }
    }
    let pd = parse_date_string(raw, true);
    if !pd.ok { return; }
    let rslice = if pd.raw_start >= 0 && pd.raw_start + pd.raw_len <= raw.len {
        raw[pd.raw_start..pd.raw_start + pd.raw_len]
    } else {
        raw
    };
    if pd.format_kind == DATE_FMT_MONTH_YEAR {
        if linked { return; }
        if node_idx >= 0 {
            let nt = node_tag(tree, node_idx);
            if nt == "a" || ctx_has(tree.nodes[node_idx].ctx, CTX_IN_NAV) || ctx_has(tree.nodes[node_idx].ctx, CTX_IN_FOOTER) {
                return;
            }
        }
        add_td_cand(pool, month_list, pd.iso[..], rslice, col, node_idx);
    } else {
        add_td_cand(pool, full_list, pd.iso[..], rslice, col, node_idx);
    }
}

// Match upstream `/\s+[|:•·»«‹›<>–—~\-]\s+|\s*[»«›‹|]\s*/` for pageTitle candidate splitting.
fn find_title_cand_sep(s: const u8[:], from: i64) -> i64, i64 {
    var i = from;
    while i < s.len {
        var ws_start = i;
        var p = i;
        var has_lead_ws = false;
        while p < s.len {
            let wl = utf8_ws_len(s, p);
            if wl == 0 { break; }
            has_lead_ws = true;
            p += wl;
        }
        if p >= s.len { break; }
        var sym_end: i64 = -1;
        var needs_ws = true;
        let b = s[p];
        if b == '|' { sym_end = p + 1; needs_ws = false; }
        else if b == ':' || b == '<' || b == '>' || b == '~' || b == '-' { sym_end = p + 1; }
        else if p + 1 < s.len && b == 0xC2 && (s[p + 1] == 0xBB || s[p + 1] == 0xAB) { sym_end = p + 2; needs_ws = false; }
        else if p + 1 < s.len && b == 0xC2 && s[p + 1] == 0xB7 { sym_end = p + 2; }
        else if p + 2 < s.len && b == 0xE2 && s[p + 1] == 0x80 && (s[p + 2] == 0xB9 || s[p + 2] == 0xBA) { sym_end = p + 3; needs_ws = false; }
        else if p + 2 < s.len && b == 0xE2 && s[p + 1] == 0x80 && (s[p + 2] == 0xA2 || s[p + 2] == 0x93 || s[p + 2] == 0x94) { sym_end = p + 3; }

        if sym_end > p {
            var q = sym_end;
            var has_trail_ws = false;
            while q < s.len {
                let wl = utf8_ws_len(s, q);
                if wl == 0 { break; }
                has_trail_ws = true;
                q += wl;
            }
            if !needs_ws || (has_lead_ws && has_trail_ws) {
                return ws_start, q;
            }
        }
        i = if p > i { p } else { i + 1 };
    }
    return -1, -1;
}

fn is_all_digits(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    for i in s.len { if !is_ascii_digit(s[i]) { return false; } }
    return true;
}

fn extract_url_path(addr: const u8[:], out: u8[>..]&) {
    out.clear();
    if addr.len == 0 { return; }
    var end = addr.len;
    for i in addr.len {
        if addr[i] == '?' || addr[i] == '#' { end = i; break; }
    }
    var s = addr[..end];
    let sl2 = find_bytes(s, "//", 0);
    if sl2 >= 0 && sl2 <= 7 {
        let p_start = find_bytes(s, "/", sl2 + 2);
        s = if p_start >= 0 { s[p_start..] } else { "" };
    }
    // Simple %XX decode
    var i: i64 = 0;
    while i < s.len {
        if s[i] == '%' && i + 2 < s.len {
            let a = s[i + 1];
            let b = s[i + 2];
            var hi: i32 = -1;
            var lo: i32 = -1;
            if a >= '0' && a <= '9' { hi = a - '0'; } else if a >= 'a' && a <= 'f' { hi = 10 + (a - 'a'); } else if a >= 'A' && a <= 'F' { hi = 10 + (a - 'A'); }
            if b >= '0' && b <= '9' { lo = b - '0'; } else if b >= 'a' && b <= 'f' { lo = 10 + (b - 'a'); } else if b >= 'A' && b <= 'F' { lo = 10 + (b - 'A'); }
            if hi >= 0 && lo >= 0 {
                out.push(((hi << 4) | lo) as! u8);
                i += 3;
                continue;
            }
        }
        out.push(s[i]);
        i += 1;
    }
}

fn find_path_date(path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var i: i64 = 0;
    while i + 7 < path.len {
        if (i == 0 || path[i - 1] == '/') && (path[i] == '1' || path[i] == '2') {
            let y, p1 = read_uint_at(path, i, 4, 4);
            if y >= DATE_MIN_YEAR && y <= DATE_MAX_YEAR && p1 < path.len && (path[p1] == '/' || path[p1] == '-') {
                let m, p2 = read_uint_at(path, p1 + 1, 1, 2);
                if m >= 1 && m <= 12 && p2 < path.len && (path[p2] == '/' || path[p2] == '-') {
                    let d, p3 = read_uint_at(path, p2 + 1, 1, 2);
                    if d >= 1 && d <= 31 && (p3 == path.len || path[p3] == '/' || path[p3] == '-') {
                        if is_valid_ymd(y, m, d) {
                            let iso = format_iso_date(y, m as! u8, d as! u8);
                            out.append(iso[..]);
                            return true;
                        }
                    }
                }
            }
        }
        i += 1;
    }
    return false;
}

fn count_slug_overlap(id: const u8[:], slug_norm: const u8[:]) -> i64, i64 {
    // Returns (words_in_path, total_terms)
    var hits: i64 = 0;
    var terms: i64 = 0;
    var i: i64 = 0;
    while i < id.len {
        while i < id.len && id[i] == ' ' { i += 1; }
        if i >= id.len { break; }
        let s = i;
        while i < id.len && id[i] != ' ' { i += 1; }
        let tok = id[s..i];
        terms += 1;
        if slug_norm.len > 0 && contains_word_icase(slug_norm, tok) { hits += 1; }
    }
    return hits, terms;
}

fn pack_td_features(pool: const u8[:], list: CandItem[>..]&, is_date_map: bool, has_path_date: bool,
                    tree: const DomTree&, meta: const PageMetadata&, slug_norm: const u8[:],
                    h1_key: const u8[:], h1_nid: i64, last_nid: i64) {
    var brand: u8[>..] = [];
    var page_k: u8[>..] = [];
    var social_k: u8[>..] = [];
    key_normalize_into(meta_str(meta, meta.og_site_name), brand);
    key_normalize_into(meta_str(meta, meta.page_title), page_k);
    key_normalize_into(meta_str(meta, meta.og_title), social_k);
    let page_len_f: f64 = if js_str_len(page_k[..]) > 1 { js_str_len(page_k[..]) } else { 1 };
    let last_f: f64 = if last_nid > 0 { last_nid } else { 1 };

    for i in list.len {
        let v = list[i];
        let s = pool_get(pool, v.value);
        let id = pool_get(pool, v.norm_key);
        let w_in_path, n_terms = count_slug_overlap(id, slug_norm);
        let terms_f: f64 = if n_terms > 0 { n_terms } else { 1 };
        var bit_sum: i64 = 0;
        for b in 0..12 {
            list[i].x[b] = v.bits[b];
            bit_sum += v.bits[b];
        }
        var sp_words: i64 = 1;
        for si in s.len { if s[si] == ' ' { sp_words += 1; } }
        let cp0, _ = utf8_decode_at(s, 0);
        let has_n = v.node_idx >= 0;

        list[i].x[12] = v.hits;
        list[i].x[13] = bit_sum;
        list[i].x[14] = i;
        list[i].x[15] = list.len;
        list[i].x[16] = js_str_len(s);
        list[i].x[17] = sp_words;
        list[i].x[18] = if has_digit_byte(s) { 1.0 } else { 0.0 };
        list[i].x[19] = if has_special_sep_byte(s) { 1.0 } else { 0.0 };
        list[i].x[20] = if is_unicode_upper(cp0) { 1.0 } else { 0.0 };
        list[i].x[21] = if is_two_cap_words(s) { 1.0 } else { 0.0 };
        list[i].x[22] = if id == brand[..] { 1.0 } else { 0.0 };
        list[i].x[23] = if id == page_k[..] { 1.0 } else { 0.0 };
        list[i].x[24] = if id.len > 0 && contains_bytes(page_k[..], id) { 1.0 } else { 0.0 };
        list[i].x[25] = if id == social_k[..] { 1.0 } else { 0.0 };
        list[i].x[26] = if is_all_digits(s) { 1.0 } else { 0.0 };
        list[i].x[27] = if has_n && node_tag(tree, v.node_idx) == "a" { 1.0 } else { 0.0 };
        list[i].x[28] = if has_n { 1.0 } else { 0.0 };
        list[i].x[29] = if has_n { tree.nodes[v.node_idx].node_id / last_f } else { -1.0 };
        list[i].x[30] = if has_n { abs(tree.nodes[v.node_idx].node_id - h1_nid) } else { -1.0 };
        list[i].x[31] = if has_n && ctx_has(tree.nodes[v.node_idx].ctx, CTX_IS_HIDDEN) { 1.0 } else { 0.0 };
        list[i].x[32] = if has_n { ctx_chrome_count(tree.nodes[v.node_idx].ctx) } else { 0.0 };
        list[i].x[33] = if id == h1_key { 1.0 } else { 0.0 };
        list[i].x[34] = w_in_path / terms_f;
        list[i].x[35] = w_in_path;
        list[i].x[36] = if brand.len > 0 && contains_bytes(id, brand[..]) { 1.0 } else { 0.0 };
        list[i].x[37] = if has_n && ctx_has(tree.nodes[v.node_idx].ctx, CTX_IN_ARTICLE) { 1.0 } else { 0.0 };
        list[i].x[38] = if has_n && ctx_has(tree.nodes[v.node_idx].ctx, CTX_IN_HEADER) { 1.0 } else { 0.0 };
        list[i].x[39] = if has_n && ctx_has(tree.nodes[v.node_idx].ctx, CTX_IN_MAIN) { 1.0 } else { 0.0 };
        list[i].x[40] = if has_n && ctx_has(tree.nodes[v.node_idx].ctx, CTX_IN_FOOTER) { 1.0 } else { 0.0 };
        list[i].x[41] = if has_n && ctx_chrome_has(tree.nodes[v.node_idx].ctx, CHROME_COMMENT) { 1.0 } else { 0.0 };
        list[i].x[42] = if v.bits[5] != 0 && has_n && node_tag(tree, v.node_idx) == "time" { 1.0 } else { 0.0 };
        list[i].x[43] = if has_n && node_attr_or(tree, v.node_idx, "itemprop") == "datePublished" { 1.0 } else { 0.0 };
        list[i].x[44] = if has_n && node_attr_or(tree, v.node_idx, "itemprop") == "headline" { 1.0 } else { 0.0 };
        list[i].x[45] = if is_date_map && has_path_date && v.bits[9] == 1 { 1.0 } else { 0.0 };
        list[i].x[46] = if id.len > 0 && contains_bytes(social_k[..], id) { 1.0 } else { 0.0 };
        list[i].x[47] = terms_f / page_len_f;
    }
}

fn is_boilerplate_text(s: const u8[:]) -> bool {
    if starts_with_icase(s, "related") || starts_with_icase(s, "recommended") ||
       starts_with_icase(s, "subscribe") || starts_with_icase(s, "you may") ||
       starts_with_icase(s, "read more") || starts_with_icase(s, "read next") ||
       starts_with_icase(s, "more from") || starts_with_icase(s, "more like") ||
       starts_with_icase(s, "share") || starts_with_icase(s, "leave a") ||
       starts_with_icase(s, "sign up") {
        return true;
    }
    return contains_word_icase(s, "reply") || contains_word_icase(s, "replies");
}

fn ends_with_sentence_punct(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    let b = s[s.len - 1];
    if b == '.' || b == '!' || b == '?' || b == '"' { return true; }
    // UTF-8: ” (E2 80 9D), ’ (E2 80 99), 。 (E3 80 82)
    if s.len >= 3 {
        let a = s[s.len - 3];
        let m = s[s.len - 2];
        if a == 0xE2 && m == 0x80 && (b == 0x9D || b == 0x99) { return true; }
        if a == 0xE3 && m == 0x80 && b == 0x82 { return true; }
    }
    return false;
}

fn is_root_candidate_tag(t: const u8[:]) -> bool {
    return t == "#document" || t == "main" || t == "body" || t == "div" ||
           t == "article" || t == "section" || t == "form" || t == "td" || t == "blockquote";
}

fn fill_summary(z: NodeAgg, total_free: f64, n_blocks: f64, longest_idx: i64, out: f64[10]&) {
    out[0] = z.count;
    out[1] = z.words;
    out[2] = ratio(z.linked, z.words);
    out[3] = ratio(z.prose, total_free);
    out[4] = z.longest;
    out[5] = z.paras;
    out[6] = ratio(z.words, z.count);
    out[7] = ratio(z.first, n_blocks);
    out[8] = ratio(z.last + 1, n_blocks);
    out[9] = if z.first <= longest_idx && z.last >= longest_idx { 1.0 } else { 0.0 };
}

fn compute_depth_stats(tree: const DomTree&, path_nodes: const i64[:], out: f64[6]&) {
    var sig: u8[>..] = [];
    let lim = if path_nodes.len < 5 { path_nodes.len } else { 5 };
    for j in 0..lim {
        let ni = path_nodes[j];
        if j > 0 { sig.push(' '); }
        sig.append(node_attr_or(tree, ni, "class"));
        sig.push(' ');
        sig.append(node_attr_or(tree, ni, "id"));
        sig.push(' ');
        sig.append(node_attr_or(tree, ni, "role"));
    }
    let s = sig[..];
    out[0] = if contains_icase(s, "comment") || contains_icase(s, "reply") || contains_icase(s, "replies") || contains_icase(s, "discussion") || contains_icase(s, "thread") { 1.0 } else { 0.0 };
    out[1] = if contains_icase(s, "recommend") || contains_icase(s, "related") || contains_icase(s, "popular") || contains_icase(s, "trending") || contains_icase(s, "suggest") || contains_icase(s, "newsletter") || contains_icase(s, "widget") || contains_icase(s, "social") || contains_icase(s, "sidebar") || contains_icase(s, "promo") || contains_icase(s, "carousel") || contains_icase(s, "breadcrumb") { 1.0 } else { 0.0 };
    out[2] = if contains_icase(s, "byline") || contains_icase(s, "author") || contains_icase(s, "posted") || contains_icase(s, "dateline") || contains_icase(s, "meta-") || contains_icase(s, "meta_") || contains_icase(s, "meta ") || contains_icase(s, "timestamp") { 1.0 } else { 0.0 };
    out[3] = if contains_icase(s, "entry-content") || contains_icase(s, "entry_content") || contains_icase(s, "post-body") || contains_icase(s, "post_body") || contains_icase(s, "post-content") || contains_icase(s, "post_content") || contains_icase(s, "article-body") || contains_icase(s, "article_body") || contains_icase(s, "article-text") || contains_icase(s, "article-content") || contains_icase(s, "prose") || contains_icase(s, "rich-text") || contains_icase(s, "richtext") { 1.0 } else { 0.0 };
    out[4] = if contains_icase(s, "figure") || contains_icase(s, "caption") || contains_icase(s, "photo") || contains_icase(s, "credit") || contains_icase(s, "image") { 1.0 } else { 0.0 };
    out[5] = if contains_icase(s, "menu") || contains_icase(s, "nav") || contains_icase(s, "share") || contains_icase(s, "footer") || contains_icase(s, "banner") || contains_icase(s, "advert") { 1.0 } else { 0.0 };
}

fn extract_page_features(tree: const DomTree&, meta: const PageMetadata&, url_in: const u8[:],
                         build_roots: bool, feat: PageFeatures&) {
    feat.pool.clear();
    feat.titles.clear();
    feat.dates.clear();
    feat.body_rows.clear();
    feat.root_rows.clear();
    feat.aggs.clear();
    feat.node_to_agg.clear();

    let n = tree.blocks.len;
    let body_idx = dom_find_first(tree, 0, "body");
    let end_stop = if body_idx >= 0 { 0 } else { -1 };
    let h1_idx = dom_find_first(tree, 0, "h1");
    let h1_nid = if h1_idx >= 0 { tree.nodes[h1_idx].node_id } else { 0 };

    // Prose before/after max arrays
    var prose_before: i64[>..] = [];
    var prose_after: i64[>..] = [];
    prose_before.push(0);
    prose_after.push(0);
    var total_words: i64 = 0;
    var total_links: i64 = 0;
    var longest: i64 = 0;
    var h1_blocks: i64 = 0;
    var p_blocks: i64 = 0;

    for i in n {
        let b = tree.blocks[i];
        total_words += b.word_count;
        total_links += b.link_word_count;
        if b.word_count > tree.blocks[longest].word_count { longest = i; }
        let bt = pool_get(tree.pool[..], b.tag);
        if bt == "h1" { h1_blocks += 1; }
        if bt == "p" { p_blocks += 1; }
        let plen = b.word_count - b.link_word_count;
        let prev = prose_before[prose_before.len - 1];
        prose_before.push(if plen > prev { plen } else { prev });
    }
    var j = n - 1;
    while j >= 0 {
        let b = tree.blocks[j];
        let plen = b.word_count - b.link_word_count;
        let prev = prose_after[prose_after.len - 1];
        prose_after.push(if plen > prev { plen } else { prev });
        j -= 1;
    }

    var article_count: i64 = 0;
    for ni in tree.order {
        if node_tag(tree, ni) == "article" { article_count += 1; }
    }

    // Document-level 13 features (L[0..12])
    feat.doc[0] = n;
    feat.doc[1] = total_words;
    feat.doc[2] = ratio(total_links, total_words);
    feat.doc[3] = if n > 0 { tree.blocks[longest].word_count } else { 0 };
    feat.doc[4] = h1_blocks;
    feat.doc[5] = p_blocks;
    feat.doc[6] = article_count;
    feat.doc[7] = meta.jsonld_articles.len;
    feat.doc[8] = if meta_str(meta, meta.og_type) == "article" { 1.0 } else { 0.0 };
    feat.doc[9] = meta.meta_dates.len;
    feat.doc[10] = meta.meta_authors.len;
    feat.doc[11] = if meta.og_title.len > 0 { 1.0 } else { 0.0 };
    feat.doc[12] = ratio(total_words, n);

    // Aggregate block stats up DOM ancestor chains
    feat.node_to_agg.resize(tree.nodes.len, -1);
    for i in n {
        let b = tree.blocks[i];
        let is_p: i64 = if pool_get(tree.pool[..], b.tag) == "p" { 1 } else { 0 };
        var p = b.elem_idx;
        while p >= 0 && p != end_stop {
            var ai = feat.node_to_agg[p];
            if ai < 0 {
                ai = feat.aggs.len;
                feat.node_to_agg[p] = ai;
                feat.aggs.push(NodeAgg { node_idx: p, first: i, last: i, .. });
            }
            feat.aggs[ai].last = i;
            feat.aggs[ai].count += 1;
            feat.aggs[ai].words += b.word_count;
            feat.aggs[ai].linked += b.link_word_count;
            feat.aggs[ai].prose += b.word_count - b.link_word_count;
            if b.word_count > feat.aggs[ai].longest { feat.aggs[ai].longest = b.word_count; }
            feat.aggs[ai].paras += is_p;
            p = tree.nodes[p].parent;
        }
    }

    // Sibling repetition grouping per parent + (tag + " " + class)
    for ai in feat.aggs.len {
        let ni = feat.aggs[ai].node_idx;
        let par = tree.nodes[ni].parent;
        if par < 0 { continue; }
        let ntag = node_tag(tree, ni);
        let ncls = node_attr_or(tree, ni, "class");
        var cnt: i64 = 0;
        var ord: i64 = 0;
        var sw: i64 = 0;
        // Scan siblings of `ni` under `par`
        var sib = tree.nodes[par].first_child;
        while sib >= 0 {
            let sai = feat.node_to_agg[sib];
            if sai >= 0 && node_tag(tree, sib) == ntag && node_attr_or(tree, sib, "class") == ncls {
                if sib == ni { ord = cnt; }
                cnt += 1;
                sw += feat.aggs[sai].words;
            }
            sib = tree.nodes[sib].next_sibling;
        }
        feat.aggs[ai].rep_count = cnt;
        feat.aggs[ai].rep_ordinal = ord;
        feat.aggs[ai].rep_words = sw;
    }

    let total_free: f64 = total_words - total_links;
    let n_f: f64 = n;

    // Prefix sum of prose words
    var prefix: i64[>..] = [];
    prefix.push(0);
    for b in tree.blocks {
        prefix.push(prefix[prefix.len - 1] + b.word_count - b.link_word_count);
    }

    // Build exact 93-feature body rows matching v10.4 weights
    var path_nodes: i64[>..] = [];
    var dstats: f64[6] = [0.0; 6];
    var sum1: f64[10] = [0.0; 10];
    var sum2: f64[10] = [0.0; 10];
    for i in n {
        let b = tree.blocks[i];
        let p = b.elem_idx;
        let pnd = tree.nodes[p];
        let btxt = pool_get(tree.pool[..], b.text);
        let btag = pool_get(tree.pool[..], b.tag);

        path_nodes.clear();
        var cur = p;
        while cur >= 0 && cur != end_stop {
            path_nodes.push(cur);
            cur = tree.nodes[cur].parent;
        }
        compute_depth_stats(tree, path_nodes[..], dstats);

        let a1 = if path_nodes.len > 1 { feat.node_to_agg[path_nodes[1]] } else { -1 };
        let a2 = if path_nodes.len > 2 { feat.node_to_agg[path_nodes[2]] } else { -1 };
        let u1 = if a1 >= 0 { a1 } else if path_nodes.len > 0 { feat.node_to_agg[path_nodes[0]] } else { -1 };
        let u2 = if a2 >= 0 { a2 } else { u1 };
        for si in 0..10 { sum1[si] = 0.0; sum2[si] = 0.0; }
        if u1 >= 0 { fill_summary(feat.aggs[u1], total_free, n_f, longest, sum1); }
        if u2 >= 0 { fill_summary(feat.aggs[u2], total_free, n_f, longest, sum2); }

        // Count blocks with identical text
        var text_cnt: i64 = 0;
        for bi in n {
            if pool_get(tree.pool[..], tree.blocks[bi].text) == btxt { text_cnt += 1; }
        }

        let par_idx = pnd.parent;
        let par_tag = if par_idx >= 0 { node_tag(tree, par_idx) } else { "" };

        var row = BodyRow { block_idx: i, .. };
        row.x[0] = pnd.depth;
        row.x[1] = if ctx_has(pnd.ctx, CTX_IN_MAIN) { 1.0 } else { 0.0 };
        row.x[2] = if ctx_has(pnd.ctx, CTX_IN_ARTICLE) { 1.0 } else { 0.0 };
        row.x[3] = if ctx_has(pnd.ctx, CTX_IN_ASIDE) { 1.0 } else { 0.0 };
        row.x[4] = if ctx_has(pnd.ctx, CTX_IN_NAV) { 1.0 } else { 0.0 };
        row.x[5] = if ctx_has(pnd.ctx, CTX_IN_HEADER) { 1.0 } else { 0.0 };
        row.x[6] = if ctx_has(pnd.ctx, CTX_IN_FOOTER) { 1.0 } else { 0.0 };
        row.x[7] = ctx_chrome_count(pnd.ctx);
        row.x[8] = if ctx_chrome_has(pnd.ctx, CHROME_COMMENT) { 1.0 } else { 0.0 };
        row.x[9] = if ctx_chrome_has(pnd.ctx, CHROME_NEWSLETTER) { 1.0 } else { 0.0 };
        row.x[10] = if ctx_has(pnd.ctx, CTX_IS_HIDDEN) { 1.0 } else { 0.0 };
        row.x[11] = if ctx_ext_has(pnd.ctx, EXT_AUTHOR) { 1.0 } else { 0.0 };
        row.x[12] = if ctx_ext_has(pnd.ctx, EXT_TITLE) { 1.0 } else { 0.0 };
        row.x[13] = if ctx_ext_has(pnd.ctx, EXT_POST_CONTENT) { 1.0 } else { 0.0 };
        row.x[14] = if ctx_ext_has(pnd.ctx, EXT_ENTRY_CONTENT) { 1.0 } else { 0.0 };
        row.x[15] = if ctx_ext_has(pnd.ctx, EXT_ARTICLE_BODY) { 1.0 } else { 0.0 };
        for di in 0..6 { row.x[16 + di] = dstats[di]; }
        row.x[22] = if a1 >= 0 { feat.aggs[a1].rep_count } else { 0 };
        row.x[23] = if a1 >= 0 { ratio(feat.aggs[a1].words, feat.aggs[a1].rep_words) } else { 0.0 };
        row.x[24] = if a2 >= 0 { feat.aggs[a2].rep_count } else { 0 };
        row.x[25] = if a2 >= 0 { feat.aggs[a2].rep_ordinal } else { 0 };
        row.x[26] = if a2 >= 0 { ratio(feat.aggs[a2].words, feat.aggs[a2].rep_words) } else { 0.0 };
        row.x[27] = if is_boilerplate_text(btxt) { 1.0 } else { 0.0 };
        row.x[28] = if ends_with_sentence_punct(btxt) { 1.0 } else { 0.0 };
        row.x[29] = i;
        row.x[30] = b.word_count;
        row.x[31] = b.link_word_count;
        row.x[32] = ratio(b.link_word_count, b.word_count);
        row.x[33] = if btag == "p" { 1.0 } else { 0.0 };
        row.x[34] = if btag == "li" { 1.0 } else { 0.0 };
        row.x[35] = if btag == "table" { 1.0 } else { 0.0 };
        row.x[36] = if btag == "pre" { 1.0 } else { 0.0 };
        row.x[37] = if btag == "div" { 1.0 } else { 0.0 };
        row.x[38] = if ctx_has(b.ctx, CTX_IN_CODE) { 1.0 } else { 0.0 };
        row.x[39] = text_cnt;
        row.x[40] = ratio(prefix[i], total_free);
        row.x[41] = ratio(prefix[i + 1], total_free);
        row.x[42] = pnd.node_id - h1_nid;
        row.x[43] = path_nodes.len;
        row.x[44] = prose_before[i];
        row.x[45] = prose_after[n - i - 1];
        row.x[46] = if par_tag == "article" { 1.0 } else { 0.0 };
        row.x[47] = if par_tag == "main" { 1.0 } else { 0.0 };
        row.x[48] = if btag == "figcaption" { 1.0 } else { 0.0 };
        row.x[49] = b.char_count;
        row.x[50] = if i >= 2 && tree.nodes[tree.blocks[i - 2].elem_idx].parent == par_idx { 1.0 } else { 0.0 };
        row.x[51] = if i >= 1 { tree.blocks[i - 1].link_word_count } else { -1 };
        row.x[52] = if i >= 1 && tree.nodes[tree.blocks[i - 1].elem_idx].parent == par_idx { 1.0 } else { 0.0 };
        row.x[53] = if i >= 1 && pool_get(tree.pool[..], tree.blocks[i - 1].tag) == "p" { 1.0 } else { 0.0 };
        row.x[54] = if i + 1 < n { tree.blocks[i + 1].word_count } else { -1 };
        row.x[55] = if i + 1 < n && tree.nodes[tree.blocks[i + 1].elem_idx].parent == par_idx { 1.0 } else { 0.0 };
        row.x[56] = if i + 1 < n && pool_get(tree.pool[..], tree.blocks[i + 1].tag) == "p" { 1.0 } else { 0.0 };
        row.x[57] = if i + 2 < n && tree.nodes[tree.blocks[i + 2].elem_idx].parent == par_idx { 1.0 } else { 0.0 };
        let w3_lo = if i > 3 { i - 3 } else { 0 };
        let w3_hi = if i + 4 < n { i + 4 } else { n };
        let w10_lo = if i > 10 { i - 10 } else { 0 };
        let w10_hi = if i + 11 < n { i + 11 } else { n };
        row.x[58] = prefix[i] - prefix[w3_lo];
        row.x[59] = prefix[w3_hi] - prefix[i + 1];
        row.x[60] = prefix[i] - prefix[w10_lo];
        row.x[61] = prefix[w10_hi] - prefix[i + 1];
        for si in 0..9 { row.x[62 + si] = sum1[si]; }
        for si in 0..9 { row.x[71 + si] = sum2[si]; }
        for di in 0..13 { row.x[80 + di] = feat.doc[di]; }
        feat.body_rows.push(row);
    }

    // Build exact 32-feature root rows when rich mode is enabled
    if build_roots && n > 0 {
        var heading_key: u8[>..] = [];
        let hk_src = if meta.og_title.len > 0 { meta_str(meta, meta.og_title) } else { meta_str(meta, meta.page_title_stripped) };
        key_normalize_into(hk_src, heading_key);
        var sum_z: f64[10] = [0.0; 10];
        var sig_buf: u8[>..] = [];
        var intro_k: u8[>..] = [];
        for z in feat.aggs {
            let ni = z.node_idx;
            let ptag = node_tag(tree, ni);
            if !is_root_candidate_tag(ptag) { continue; }
            fill_summary(z, total_free, n_f, longest, sum_z);
            let par_idx = tree.nodes[ni].parent;
            let par_ai = if par_idx >= 0 { feat.node_to_agg[par_idx] } else { -1 };

            sig_buf.clear();
            sig_buf.append(node_attr_or(tree, ni, "class"));
            sig_buf.push(' ');
            sig_buf.append(node_attr_or(tree, ni, "id"));
            sig_buf.push(' ');
            sig_buf.append(node_attr_or(tree, ni, "data-testid"));
            let sig = sig_buf[..];

            var sig_par: u8[>..] = [];
            sig_par.append(sig);
            sig_par.push(' ');
            if par_idx >= 0 { sig_par.append(node_attr_or(tree, par_idx, "class")); }

            let b0 = pool_get(tree.pool[..], tree.blocks[z.first].text);
            let b0_lim = if b0.len > 48 { 48 } else { b0.len };
            key_normalize_into(b0[..b0_lim], intro_k);

            var rr = RootRow { node_idx: ni, .. };
            for si in 0..7 { rr.x[si] = sum_z[si]; }
            rr.x[7] = if par_ai >= 0 { feat.aggs[par_ai].rep_count } else { 0 };
            rr.x[8] = if par_ai >= 0 { ratio(feat.aggs[par_ai].words, feat.aggs[par_ai].rep_words) } else { 0.0 };
            rr.x[9] = if node_has_attr(tree, ni, "hidden") { 1.0 } else { 0.0 };
            rr.x[10] = if contains_icase(sig, "content") || contains_icase(sig, "body") || contains_icase(sig, "text") || contains_icase(sig, "prose") || contains_icase(sig, "markdown") { 1.0 } else { 0.0 };
            rr.x[11] = if contains_icase(sig, "post") || contains_icase(sig, "article") || contains_icase(sig, "story") || contains_icase(sig, "entry") || contains_icase(sig, "document") || contains_icase(sig, "message") { 1.0 } else { 0.0 };
            rr.x[12] = if contains_icase(sig_par[..], "permalink") || contains_icase(sig_par[..], "primary") || contains_icase(sig_par[..], "detail") { 1.0 } else { 0.0 };
            rr.x[13] = if ctx_has(tree.nodes[ni].ctx, CTX_IN_ARTICLE) { 1.0 } else { 0.0 };
            rr.x[14] = if h1_nid > 0 && tree.nodes[ni].node_id < h1_nid && tree.nodes[ni].stop >= h1_nid { 1.0 } else { 0.0 };
            rr.x[15] = if par_ai >= 0 { ratio(z.words, feat.aggs[par_ai].words) } else { z.words };
            rr.x[16] = ratio(z.count, n_f);
            rr.x[17] = ratio(z.words, total_words);
            rr.x[18] = prose_before[z.first];
            rr.x[19] = prose_after[n - 1 - z.last];
            rr.x[20] = if heading_key.len > 0 && intro_k.len > 0 && contains_bytes(heading_key[..], intro_k[..]) { 1.0 } else { 0.0 };
            rr.x[21] = if par_ai >= 0 && feat.aggs[par_ai].count == z.count { 1.0 } else { 0.0 };
            rr.x[22] = feat.doc[0];
            rr.x[23] = feat.doc[2];
            rr.x[24] = feat.doc[3];
            rr.x[25] = feat.doc[4];
            rr.x[26] = feat.doc[5];
            rr.x[27] = feat.doc[6];
            rr.x[28] = feat.doc[8];
            rr.x[29] = feat.doc[9];
            rr.x[30] = feat.doc[10];
            rr.x[31] = feat.doc[12];
            feat.root_rows.push(rr);
        }
    }

    // Build title, date, and author candidates
    let addr = if meta.canonical_url.len > 0 { meta_str(meta, meta.canonical_url) }
               else if meta.og_url.len > 0 { meta_str(meta, meta.og_url) }
               else { url_in };
    var url_path: u8[>..] = [];
    var slug_norm: u8[>..] = [];
    extract_url_path(addr, url_path);
    key_normalize_into(url_path[..], slug_norm);

    var h1_txt: u8[>..] = [];
    var h1_key: u8[>..] = [];
    if h1_idx >= 0 {
        dom_readable_text(tree, h1_idx, h1_txt, false);
        key_normalize_into(h1_txt[..], h1_key);
    }

    var full_dates: CandItem[>..] = [];
    var month_dates: CandItem[>..] = [];

    if meta.og_title.len > 0 { add_td_cand(feat.pool, feat.titles, meta_str(meta, meta.og_title), "", 0, -1); }
    if meta.page_title_stripped.len > 0 { add_td_cand(feat.pool, feat.titles, meta_str(meta, meta.page_title_stripped), "", 1, -1); }
    if meta.page_title.len > 0 {
        let pt = meta_str(meta, meta.page_title);
        add_td_cand(feat.pool, feat.titles, pt, "", 2, -1);
        let s0, e0 = find_title_cand_sep(pt, 0);
        if s0 >= 0 {
            add_td_cand(feat.pool, feat.titles, pt[..s0], "", 8, -1);
            var le = e0;
            var p = e0;
            while p < pt.len {
                let s1, e1 = find_title_cand_sep(pt, p);
                if s1 < 0 { break; }
                le = e1; p = e1;
            }
            add_td_cand(feat.pool, feat.titles, pt[le..], "", 9, -1);
        }
    }
    if meta.twitter_title.len > 0 { add_td_cand(feat.pool, feat.titles, meta_str(meta, meta.twitter_title), "", 3, -1); }

    for art in meta.jsonld_articles {
        if art.headline.len > 0 { add_td_cand(feat.pool, feat.titles, meta_str(meta, art.headline), "", 4, -1); }
        if art.name.len > 0 { add_td_cand(feat.pool, feat.titles, meta_str(meta, art.name), "", 5, -1); }
        if art.date_published.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, meta_str(meta, art.date_published), 0, -1, false); }
        if art.date_created.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, meta_str(meta, art.date_created), 1, -1, false); }
        if art.date_modified.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, meta_str(meta, art.date_modified), 2, -1, false); }
    }
    for md in meta.meta_dates {
        add_date_cand(feat.pool, full_dates, month_dates, tree, meta_str(meta, md.raw_value), if md.is_modified_only { 3 } else { 4 }, -1, false);
    }

    var pdate_buf: u8[>..] = [];
    let has_path_date = find_path_date(url_path[..], pdate_buf);
    if has_path_date {
        add_date_cand(feat.pool, full_dates, month_dates, tree, pdate_buf[..], 9, -1, false);
    }

    var ntxt: u8[>..] = [];
    for ni in tree.order {
        let tag = node_tag(tree, ni);
        let ip = node_attr_or(tree, ni, "itemprop");
        let nm = node_attr_or(tree, ni, "name");
        let dt_attr = node_attr_or(tree, ni, "datetime");
        let c_attr = node_attr_or(tree, ni, "content");
        if ip == "datePublished" || ip == "dateCreated" ||
           (tag == "meta" && (ascii_eq_icase(nm, "date") || ascii_eq_icase(nm, "published") || ascii_eq_icase(nm, "pubdate") || ascii_eq_icase(nm, "pub-date") || ascii_eq_icase(nm, "publish-time") || ascii_eq_icase(nm, "published_time") || ascii_eq_icase(nm, "dc.date.published"))) {
            if c_attr.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, c_attr, 10, ni, false); }
            else if dt_attr.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, dt_attr, 10, ni, false); }
            else { dom_readable_text(tree, ni, ntxt, false); add_date_cand(feat.pool, full_dates, month_dates, tree, ntxt[..], 10, ni, false); }
        }
        if ip == "headline" {
            if c_attr.len > 0 { add_td_cand(feat.pool, feat.titles, c_attr, "", 10, ni); }
            else { dom_readable_text(tree, ni, ntxt, false); add_td_cand(feat.pool, feat.titles, ntxt[..], "", 10, ni); }
        }
        if tag == "h3" {
            dom_readable_text(tree, ni, ntxt, false);
            add_td_cand(feat.pool, feat.titles, ntxt[..], "", 11, ni);
        }
        if tag == "time" || dt_attr.len > 0 {
            if dt_attr.len > 0 { add_date_cand(feat.pool, full_dates, month_dates, tree, dt_attr, 5, ni, false); }
            else { dom_readable_text(tree, ni, ntxt, false); add_date_cand(feat.pool, full_dates, month_dates, tree, ntxt[..], 5, ni, false); }
        }
        if tag == "h1" || tag == "h2" {
            dom_readable_text(tree, ni, ntxt, false);
            add_td_cand(feat.pool, feat.titles, ntxt[..], "", if tag == "h1" { 6 } else { 7 }, ni);
        }
    }

    for b in tree.blocks {
        let bt = pool_get(tree.pool[..], b.text);
        let nl = find_bytes(bt, "\n", 0);
        if nl > 0 && nl < 180 {
            let my = is_month_year_only(bt[..nl]);
            if my.ok { add_date_cand(feat.pool, full_dates, month_dates, tree, bt[..nl], 8, b.elem_idx, false); }
        }
        if b.char_count > 180 { continue; }
        if has_digit_byte(bt) {
            let col: i64 = if ctx_ext_has(b.ctx, EXT_PUBLISH) { 6 }
                           else if ctx_ext_has(b.ctx, EXT_TIME) { 7 }
                           else { 8 };
            add_date_cand(feat.pool, full_dates, month_dates, tree, bt, col, b.elem_idx, b.link_word_count > 0);
        }
    }
    for dl in tree.datelines {
        add_date_cand(feat.pool, full_dates, month_dates, tree, pool_get(tree.pool[..], dl.text), 8, dl.elem_idx, false);
    }

    // Prefer full dates if any exist, otherwise month-only dates
    if full_dates.len > 0 {
        for fd in full_dates { feat.dates.push(fd); }
    } else {
        for md in month_dates { feat.dates.push(md); }
    }

    let last_nid = if n > 0 { tree.nodes[tree.blocks[n - 1].elem_idx].node_id } else { 1 };
    pack_td_features(feat.pool[..], feat.titles, false, has_path_date, tree, meta, slug_norm[..], h1_key[..], h1_nid, last_nid);
    pack_td_features(feat.pool[..], feat.dates, full_dates.len > 0, has_path_date, tree, meta, slug_norm[..], h1_key[..], h1_nid, last_nid);
}
