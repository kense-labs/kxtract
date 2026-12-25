// Unified rich document extraction engine: root & spanRange clipping, DOM cleanup,
// semantic tables, static SVG diagrams, equations, footnotes, discussions, Markdown projection,
// code tab preview, and XSS-safe allowlisted HTML serialization.
// Mirrors `packages/dom-extractor/src/document.js` + `index.js` rich pipeline.
namespace kxtract;

import std;
import url;
import json;

// --- State for rich document rendering --------------------------------------

root struct DocRenderState {
    base_url:          u8[>..]          = [],
    main_idx:          i64              = 0,
    first_heading:     i64              = -1,
    byline_idx:        i64              = -1,
    keep_heading:      bool             = false,
    heading_lo:        u8[>..]          = [],
    longform:          bool             = false,
    want_html:         bool             = false,
    in_discussion:     bool             = false,
    in_note:           bool             = false,
    in_table:          bool             = false,
    rendered_table:    bool             = false,
    cleaned_structure: bool             = false,
    last_image_key:    u8[>..]          = [],
    last_figure_idx:   i64              = -1,
    bounds:            u8[>..]          = [], // 1 if node clipped by spanRange
    authored_reading:  u8[>..]          = [], // 1 if h2..h5 is authored "Further reading"
    used_notes:        u8[>..]          = [], // indexed by note number (1-based)
    chart_by_node:     i64[>..]         = [], // per-node chart index in res.charts (-1 if none)
    list_numbers:      i64[>..]         = [], // per-li number (0 if unordered)
    seen_fig_pool:     u8[>..]          = [],
    seen_figs:         Span[>..]        = [],
    portrait_pool:     u8[>..]          = [],
    portraits:         Span[>..]        = [],
    cite_node_num:     i64[>..]         = [],
    cite_pool:         u8[>..]          = [],
    cite_hrefs:        Span[>..]        = [],
    cite_nums:         i64[>..]         = [],
}

// --- Ignored element rules (`ignored(n)` in `document.js`) ------------------

fn is_ignored_class_exact(tok: const u8[:]) -> bool {
    return ascii_eq_icase(tok, "mw-editsection") || ascii_eq_icase(tok, "ad-unit") ||
           ascii_eq_icase(tok, "display-ad") || ascii_eq_icase(tok, "blog-metadata") ||
           ascii_eq_icase(tok, "story-list") || ascii_eq_icase(tok, "button-wrapper") ||
           ascii_eq_icase(tok, "footnotes-footer") || ascii_eq_icase(tok, "footnotes-heading") ||
           ascii_eq_icase(tok, "dateline") || ascii_eq_icase(tok, "jumpto") ||
           ascii_eq_icase(tok, "gutter") || ascii_eq_icase(tok, "sidenote") ||
           ascii_eq_icase(tok, "gmail_quote") || ascii_eq_icase(tok, "gmail_signature") ||
           ascii_eq_icase(tok, "a6S") || ascii_eq_icase(tok, "ltx_note_outer") ||
           ascii_eq_icase(tok, "top-comment") || ascii_eq_icase(tok, "timezone-widget") ||
           ascii_eq_icase(tok, "frontMatter") || ascii_eq_icase(tok, "backlinks") ||
           ascii_eq_icase(tok, "css-newsletter") || ascii_eq_icase(tok, "comments-widget") ||
           starts_with_icase(tok, "articleList");
}

fn is_ignored_chrome_token(tok: const u8[:]) -> bool {
    return ascii_eq_icase(tok, "related-post") || ascii_eq_icase(tok, "related-posts") ||
           ascii_eq_icase(tok, "related-stories") || ascii_eq_icase(tok, "recommended-footer") ||
           ascii_eq_icase(tok, "sidebar") || ascii_eq_icase(tok, "breadcrumb") ||
           ascii_eq_icase(tok, "breadcrumbs") || ascii_eq_icase(tok, "post-meta") ||
           ascii_eq_icase(tok, "share-button") || ascii_eq_icase(tok, "share-buttons") ||
           ascii_eq_icase(tok, "social-share") || ascii_eq_icase(tok, "site-header") ||
           ascii_eq_icase(tok, "post-header") || ascii_eq_icase(tok, "post-footer") ||
           ascii_eq_icase(tok, "comments-area") || ascii_eq_icase(tok, "post-navigation") ||
           ascii_eq_icase(tok, "cookie-banner") || ascii_eq_icase(tok, "newsletter-signup") ||
           ascii_eq_icase(tok, "subscription-widget") || ascii_eq_icase(tok, "subscribe-form") ||
           ascii_eq_icase(tok, "byline");
}

fn is_doc_ignored(tree: const DomTree&, idx: i64) -> bool {
    if idx <= 0 || tree.nodes[idx].is_text { return false; }
    let t = node_tag(tree, idx);
    if t == "head" || t == "meta" || t == "title" || t == "script" || t == "style" ||
       t == "template" || t == "canvas" || t == "form" || t == "input" || t == "select" ||
       t == "textarea" || t == "button" || t == "nav" || t == "footer" || t == "object" ||
       t == "embed" || t == "iframe" || t == "audio" || t == "video" {
        return true;
    }
    let nd = tree.nodes[idx];
    if nd.attr_len == 0 && t != "section" && t != "ul" { return false; }

    var sp_c = Span { .. };
    var sp_id = Span { .. };
    var sp_role = Span { .. };
    var sp_al = Span { .. };
    var sp_ah = Span { .. };
    var sp_style = Span { .. };
    var has_hidden = false;
    for ai in nd.attr_start..nd.attr_start + nd.attr_len {
        let an = pool_get(tree.pool[..], tree.attrs[ai].name);
        let av = tree.attrs[ai].value;
        if an == "class" { if sp_c.len == 0 { sp_c = av; } }
        else if an == "id" { if sp_id.len == 0 { sp_id = av; } }
        else if an == "role" { if sp_role.len == 0 { sp_role = av; } }
        else if an == "aria-label" { if sp_al.len == 0 { sp_al = av; } }
        else if an == "aria-hidden" { if sp_ah.len == 0 { sp_ah = av; } }
        else if an == "style" { if sp_style.len == 0 { sp_style = av; } }
        else if an == "hidden" { has_hidden = true; }
    }
    let c = pool_get(tree.pool[..], sp_c);
    let id = pool_get(tree.pool[..], sp_id);
    let role = pool_get(tree.pool[..], sp_role);
    let style = pool_get(tree.pool[..], sp_style);

    if t == "ul" && sp_al.len > 0 && ascii_eq_icase(pool_get(tree.pool[..], sp_al), "tags") {
        var all_links = true;
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text {
                if dom_find_first(tree, ch, "a") < 0 && dom_find_first(tree, ch, "button") < 0 {
                    all_links = false;
                    break;
                }
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if all_links { return true; }
    }
    if t == "table" && (id == "toc" || (c.len > 0 && str_has_ws_token(c, "toc", false))) {
        let a_idx = dom_find_first(tree, idx, "a");
        if a_idx >= 0 && starts_with(node_attr_or(tree, a_idx, "href"), "#") { return true; }
    }
    if c.len > 0 {
        if starts_with(c, "digestPostEmbed-") || starts_with(c, "infobox") { return true; }
        if str_has_ws_token(c, "md:hidden", false) || str_has_ws_token(c, "lg:hidden", false) ||
           str_has_ws_token(c, "xl:hidden", false) {
            return true;
        }
        // Preserve desktop-visible Tailwind `hidden md:block` / `hidden md:table`
        if (t == "p" || t == "table" || (t == "div" && str_has_ws_token(c, "hidden", false) &&
            (dom_find_first(tree, idx, "table") >= 0 || dom_find_first(tree, idx, "svg") >= 0))) &&
           str_has_ws_token(c, "hidden", false) &&
           (str_has_ws_token(c, "sm:block", false) || str_has_ws_token(c, "md:block", false) ||
            str_has_ws_token(c, "lg:block", false) || str_has_ws_token(c, "xl:block", false) ||
            str_has_ws_token(c, "sm:table", false) || str_has_ws_token(c, "md:table", false) ||
            str_has_ws_token(c, "lg:table", false) || str_has_ws_token(c, "xl:table", false) ||
            str_has_ws_token(c, "sm:flex", false) || str_has_ws_token(c, "md:flex", false) ||
            str_has_ws_token(c, "sm:grid", false) || str_has_ws_token(c, "md:grid", false)) &&
           !has_hidden && !contains_bytes(style, "display:none") {
            return false;
        }
    }
    if role.len > 0 {
        if role == "status" && pool_get(tree.pool[..], sp_ah) == "true" { return true; }
        if role == "tooltip" || role == "navigation" || role == "banner" || role == "contentinfo" || role == "dialog" {
            return true;
        }
    }
    if c.len > 0 {
        var ci: i64 = 0;
        while ci < c.len {
            while ci < c.len && is_ascii_ws(c[ci]) { ci += 1; }
            let s = ci;
            while ci < c.len && !is_ascii_ws(c[ci]) { ci += 1; }
            if ci > s && is_ignored_class_exact(c[s..ci]) { return true; }
        }
    }
    if id.len > 0 && (ends_with(id, "sidebar") || ends_with(id, "footer") || ends_with(id, "feedback-widget") || ends_with(id, "toc-header")) {
        if id == "sidebar" || id == "footer" || id == "feedback-widget" || id == "toc-header" ||
           contains_bytes(id, "-sidebar") || contains_bytes(id, "_sidebar") ||
           contains_bytes(id, "-footer") || contains_bytes(id, "_footer") ||
           contains_bytes(id, "-feedback-widget") || contains_bytes(id, "-toc-header") {
            return true;
        }
    }
    if t == "section" {
        var nt: u8[>..] = [];
        dom_norm_text(tree, idx, nt);
        if starts_with_icase(nt[..], "related posts") || starts_with_icase(nt[..], "related articles") ||
           starts_with_icase(nt[..], "more stories") {
            return true;
        }
    }
    if t == "ul" && dom_elem_child_count(tree, idx) >= 4 {
        var all_ext_short = true;
        var ch = tree.nodes[idx].first_child;
        var lbuf: u8[>..] = [];
        while ch >= 0 {
            if !tree.nodes[ch].is_text {
                if node_tag(tree, ch) != "li" { all_ext_short = false; break; }
                let a = dom_find_first(tree, ch, "a");
                if a < 0 { all_ext_short = false; break; }
                let ah = node_attr_or(tree, a, "href");
                if !starts_with_icase(ah, "http://") && !starts_with_icase(ah, "https://") { all_ext_short = false; break; }
                dom_raw_text(tree, ch, lbuf);
                if lbuf.len >= 85 { all_ext_short = false; break; }
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if all_ext_short { return true; }
    }
    if (id.len > 0 && (starts_with(id, "S:") || starts_with(id, "react-"))) ||
       (c.len > 0 && (contains_icase(c, "footnote") || contains_icase(c, "endnote") || contains_icase(c, "callout-content"))) {
        return false;
    }
    if has_hidden || (style.len > 0 && is_hidden_style(style)) { return true; }
    if c.len > 0 {
        var ci2: i64 = 0;
        while ci2 < c.len {
            while ci2 < c.len && is_ascii_ws(c[ci2]) { ci2 += 1; }
            let s = ci2;
            while ci2 < c.len && !is_ascii_ws(c[ci2]) { ci2 += 1; }
            if ci2 > s {
                let tok = c[s..ci2];
                if tok == "hidden" || tok == "sr-only" || tok == "visually-hidden" ||
                   tok == "screen-reader-text" || tok == "sidenote" || tok == "line-numbers" ||
                   tok == "skip-link" || is_ignored_chrome_token(tok) {
                    return true;
                }
            }
        }
    }
    if id.len > 0 && is_ignored_chrome_token(id) { return true; }
    return false;
}

// --- Image candidate extraction (`picture` + `attachments` in `document.js`) -

fn is_placeholder_img_url(u: const u8[:]) -> bool {
    if contains_bytes(u, "/cleardot.gif") { return true; }
    let mp = find_bytes(u, "/max/", 0);
    if mp >= 0 {
        var p = mp + 5;
        var d: i64 = 0;
        while p < u.len && is_ascii_digit(u[p]) { p += 1; d += 1; }
        if (d == 1 || d == 2) && p < u.len && u[p] == '/' {
            let qp = find_bytes(u, "?q=", p + 1);
            if qp > p && qp + 3 < u.len && is_ascii_digit(u[qp + 3]) { return true; }
        }
    }
    return false;
}

fn push_srcset_sorted(srcset: const u8[:], pool: u8[>..]&, cands: Span[>..]&) {
    if srcset.len == 0 || starts_with_icase(trim_ws(srcset), "data:") { return; }
    var urls: Span[>..] = [];
    var scores: f64[>..] = [];
    var pos: i64 = 0;
    while pos < srcset.len {
        while pos < srcset.len && (is_ascii_ws(srcset[pos]) || srcset[pos] == ',') { pos += 1; }
        if pos >= srcset.len { break; }
        let us = pos;
        while pos < srcset.len && !is_ascii_ws(srcset[pos]) {
            if srcset[pos] == ',' && pos + 1 < srcset.len && (is_ascii_ws(srcset[pos + 1]) || starts_with_icase(srcset[pos + 1..], "http://") || starts_with_icase(srcset[pos + 1..], "https://")) {
                break;
            }
            pos += 1;
        }
        let ue = pos;
        while pos < srcset.len && is_ascii_ws(srcset[pos]) { pos += 1; }
        var sc: f64 = 1.0;
        if pos < srcset.len && srcset[pos] != ',' {
            let ds = pos;
            while pos < srcset.len && srcset[pos] != ',' { pos += 1; }
            let v, ok = parse_leading_float(srcset[ds..pos]);
            if ok { sc = v; }
        }
        if ue > us {
            urls.push(pool_push(pool, srcset[us..ue]));
            scores.push(sc);
        }
    }
    // Simple insertion sort descending by score
    for i in 1..urls.len {
        let ku = urls[i];
        let ks = scores[i];
        var j = i;
        while j > 0 && scores[j - 1] < ks {
            urls[j] = urls[j - 1];
            scores[j] = scores[j - 1];
            j -= 1;
        }
        urls[j] = ku;
        scores[j] = ks;
    }
    for u in urls { cands.push(u); }
}

fn extract_picture(tree: const DomTree&, idx: i64, base: const u8[:], src_out: u8[>..]&, alt_out: u8[>..]&) -> bool {
    src_out.clear();
    alt_out.clear();
    clean_ws_into(node_attr_or(tree, idx, "alt"), alt_out);

    var cpool: u8[>..] = [];
    var cands: Span[>..] = [];
    let d_src = node_attr_or(tree, idx, "data-src");
    let d_orig = node_attr_or(tree, idx, "data-original");
    let d_lazy = node_attr_or(tree, idx, "data-lazy-src");
    if d_src.len > 0 { cands.push(pool_push(cpool, d_src)); }
    if d_orig.len > 0 { cands.push(pool_push(cpool, d_orig)); }
    if d_lazy.len > 0 { cands.push(pool_push(cpool, d_lazy)); }

    push_srcset_sorted(node_attr_or(tree, idx, "data-srcset"), cpool, cands);
    push_srcset_sorted(node_attr_or(tree, idx, "data-lazy-srcset"), cpool, cands);
    let par = tree.nodes[idx].parent;
    if par > 0 && node_tag(tree, par) == "picture" {
        var ch = tree.nodes[par].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text && node_tag(tree, ch) == "source" {
                push_srcset_sorted(node_attr_or(tree, ch, "srcset"), cpool, cands);
            }
            ch = tree.nodes[ch].next_sibling;
        }
    }
    push_srcset_sorted(node_attr_or(tree, idx, "srcset"), cpool, cands);
    let src_a = node_attr_or(tree, idx, "src");
    let loader_a = node_attr_or(tree, idx, "data-image-loader");
    if src_a.len > 0 { cands.push(pool_push(cpool, src_a)); }
    if loader_a.len > 0 { cands.push(pool_push(cpool, loader_a)); }

    var resolved: u8[>..] = [];
    for sp in cands {
        let raw = trim_ws(pool_get(cpool[..], sp));
        if raw.len == 0 { continue; }
        if url_of_doc(raw, base, false, resolved) && !is_placeholder_img_url(resolved[..]) {
            src_out.append(resolved[..]);
            break;
        }
    }

    if par > 0 && dom_has_class(tree, par, "media-gallery__item-thumbnail") {
        if url_of_doc(node_attr_or(tree, par, "href"), base, false, resolved) && !is_placeholder_img_url(resolved[..]) {
            src_out.clear();
            src_out.append(resolved[..]);
        }
    }

    if src_out.len == 0 { return false; }
    let w, wok = parse_leading_float(node_attr_or(tree, idx, "width"));
    let h, hok = parse_leading_float(node_attr_or(tree, idx, "height"));
    if contains_word_icase(alt_out[..], "avatar") && wok && hok && w <= 64.0 && h <= 64.0 { return false; }
    if alt_out.len == 0 && wok && hok && w == 1.0 && h == 1.0 { return false; }
    let cls = node_attr_or(tree, idx, "class");
    if contains_icase(cls, "avatar") || contains_icase(cls, "emoji") || contains_icase(cls, "tracking-pixel") {
        return false;
    }
    return true;
}

fn image_dedup_key(src: const u8[:], out: u8[>..]&) {
    out.clear();
    let qpos = find_bytes(src, "?", 0);
    var base = if qpos >= 0 { src[..qpos] } else { src };
    // Strip extension `.webp|.jpg|.jpeg|.png|.avif`
    var stripped = base;
    if base.len > 5 && (ascii_eq_icase(base[base.len - 5..], ".webp") ||
                        ascii_eq_icase(base[base.len - 5..], ".jpeg") ||
                        ascii_eq_icase(base[base.len - 5..], ".avif")) {
        stripped = base[..base.len - 5];
    } else if base.len > 4 && (ascii_eq_icase(base[base.len - 4..], ".jpg") ||
                               ascii_eq_icase(base[base.len - 4..], ".png")) {
        stripped = base[..base.len - 4];
    } else {
        out.append(src);
        return;
    }
    // Strip optional `-small|-medium|-large|-\d+x\d+`
    if stripped.len > 6 && ascii_eq_icase(stripped[stripped.len - 6..], "-small") { stripped = stripped[..stripped.len - 6]; }
    else if stripped.len > 7 && ascii_eq_icase(stripped[stripped.len - 7..], "-medium") { stripped = stripped[..stripped.len - 7]; }
    else if stripped.len > 6 && ascii_eq_icase(stripped[stripped.len - 6..], "-large") { stripped = stripped[..stripped.len - 6]; }
    out.append(stripped);
}

// Mirrors `attachments(main, base, lead)` in `document.js`.
fn append_note_attachments(tree: const DomTree&, main_idx: i64, base: const u8[:], lead_img: const u8[:],
                           res: ExtractionResult&, md_out: u8[>..]&) {
    for oi in 0..2 {
        let owner = if oi == 0 { main_idx } else { tree.nodes[main_idx].parent };
        if owner <= 0 { continue; }
        let op = tree.nodes[owner].parent;
        if op < 0 { continue; }
        if oi == 1 {
            var fc_cnt: i64 = 0;
            var ch = tree.nodes[owner].first_child;
            while ch >= 0 {
                if !tree.nodes[ch].is_text && dom_has_class_prefix(tree, ch, "feedCommentBody-") {
                    fc_cnt += 1;
                }
                ch = tree.nodes[ch].next_sibling;
            }
            if fc_cnt > 1 { break; }
        }
        let grid = dom_next_elem_sibling(tree, owner);
        if grid < 0 || !dom_has_class_prefix(tree, grid, "imageGrid-") ||
           node_attr_or(tree, grid, "aria-hidden") == "true" ||
           is_doc_ignored(tree, grid) || is_doc_control(tree, grid) {
            continue;
        }
        var att_pool: u8[>..] = [];
        var att_srcs: Span[>..] = [];
        var att_alts: Span[>..] = [];
        var isrc: u8[>..] = [];
        var ialt: u8[>..] = [];
        let gs = tree.nodes[grid].node_id;
        let ge = tree.nodes[grid].stop;
        if gs > 0 {
            var k = gs - 1;
            while k < ge && k < tree.order.len {
                let n = tree.order[k];
                if node_tag(tree, n) == "img" && !is_doc_decorative(tree, n) {
                    var anc = n;
                    while anc != grid && anc > 0 && !is_doc_ignored(tree, anc) && !is_doc_control(tree, anc) &&
                          node_attr_or(tree, anc, "aria-hidden") != "true" {
                        anc = tree.nodes[anc].parent;
                    }
                    if anc == grid && extract_picture(tree, n, base, isrc, ialt) {
                        if !str_in_spans(isrc[..], att_pool[..], att_srcs[..]) {
                            att_srcs.push(pool_push(att_pool, isrc[..]));
                            att_alts.push(pool_push(att_pool, ialt[..]));
                        }
                    }
                }
                k += 1;
            }
        }
        if att_srcs.len == 1 && lead_img.len > 0 && pool_get(att_pool[..], att_alts[0]).len == 0 {
            att_srcs[0] = pool_push(att_pool, lead_img);
        }
        for ai in att_srcs.len {
            let s = pool_get(att_pool[..], att_srcs[ai]);
            let a = pool_get(att_pool[..], att_alts[ai]);
            var known = false;
            for img in res.images {
                if pool_get(res.pool[..], img.src) == s { known = true; break; }
            }
            if known { continue; }
            res.images.push(ImageItem { src: pool_push(res.pool, s), alt: pool_push(res.pool, a) });
            md_out.append("\n\n![");
            md_escape_into(a, md_out);
            md_out.append("](");
            md_out.append(s);
            md_out.push(')');
        }
        return;
    }
}

// --- spanRange clipping & root selection (`Xl` + `spanRange`) ---------------

fn is_span_prunable_block_tag(t: const u8[:]) -> bool {
    return t == "p" || t == "li" || t == "div" || t == "span" || is_heading_tag(t) ||
           t == "a" || t == "dd" || t == "dt" || t == "section" || t == "address" || t == "header";
}

fn is_span_kept_class(c: const u8[:]) -> bool {
    return c == "caption" || c == "callout-title" || c == "callout-indicator" ||
           c == "heading" || c == "heading-anchor";
}

fn is_adjacent_media_tag(t: const u8[:]) -> bool {
    return t == "img" || t == "picture" || t == "figure" || t == "pre" ||
           t == "math" || t == "mjx-container" || t == "iframe";
}

fn select_root_and_bounds(tree: const DomTree&, feat: const PageFeatures&, bundle: const ModelBundle&,
                          is_article: bool, selected_blocks: const i64[:],
                          notes: const NoteIndex&, st: DocRenderState&) -> i64 {
    var art_cnt: i64 = 0;
    var single_art: i64 = -1;
    var first_main: i64 = -1;
    for ni in tree.order {
        let t = node_tag(tree, ni);
        if t == "article" { art_cnt += 1; single_art = ni; }
        else if t == "main" && first_main < 0 { first_main = ni; }
    }
    let landmark = if art_cnt == 1 { single_art } else { first_main };
    let clip = is_article && selected_blocks.len > 0 && eval_forest(bundle, MODEL_COMPLETE, feat.doc[..]) < 0.5;
    if !clip {
        var best_idx: i64 = -1;
        var best_p: f64 = 0.0;
        for rr in feat.root_rows {
            let ni = rr.node_idx;
            var is_inactive_tab = false;
            if ctx_has(tree.nodes[ni].ctx, CTX_IS_HIDDEN) {
                var p = ni;
                while p > 0 {
                    if node_attr_or(tree, p, "role") == "tabpanel" { is_inactive_tab = true; break; }
                    p = tree.nodes[p].parent;
                }
            }
            if is_inactive_tab { continue; }
            let sc = eval_forest(bundle, MODEL_ROOT, rr.x[..]);
            if sc > best_p { best_p = sc; best_idx = ni; }
        }
        if best_idx >= 0 && best_p >= 0.5 { return best_idx; }
        if landmark >= 0 { return landmark; }
        let b = dom_find_first(tree, 0, "body");
        return if b >= 0 { b } else { 0 };
    }

    var container = if landmark >= 0 { landmark } else { dom_find_first(tree, 0, "body") };
    if container < 0 { container = 0; }
    let c_lo = tree.nodes[container].node_id;
    let c_hi = tree.nodes[container].stop;

    var picked: i64[>..] = [];
    for bid in selected_blocks {
        let el = tree.blocks[bid].elem_idx;
        let nid = tree.nodes[el].node_id;
        if c_lo <= nid && nid <= c_hi { picked.push(bid); }
    }
    if picked.len == 0 {
        for bid in selected_blocks { picked.push(bid); }
    }

    let first_el = tree.blocks[picked[0]].elem_idx;
    let last_el = tree.blocks[picked[picked.len - 1]].elem_idx;
    let lo = tree.nodes[first_el].node_id;
    let hi = tree.nodes[last_el].stop;

    var in_first_path: u8[>..] = [];
    in_first_path.resize(tree.nodes.len, 0);
    var p = tree.nodes[first_el].parent;
    while p >= 0 {
        in_first_path[p] = 1;
        p = tree.nodes[p].parent;
    }

    var chosen: u8[>..] = [];
    chosen.resize(tree.nodes.len, 0);
    for bid in picked { chosen[tree.blocks[bid].elem_idx] = 1; }

    // Prune unselected atomic prose blocks inside [lo..hi]
    for b in tree.blocks {
        let el = b.elem_idx;
        if chosen[el] != 0 || !is_span_prunable_block_tag(pool_get(tree.pool[..], b.tag)) { continue; }
        if is_span_kept_class(node_attr_or(tree, el, "class")) { continue; }
        let nid = tree.nodes[el].node_id;
        if nid < lo || nid > hi { continue; }
        // Check rich/chosen descendant inside `el`
        var has_rich = false;
        let es = tree.nodes[el].node_id;
        let ee = tree.nodes[el].stop;
        if es > 0 {
            var k = es; // skip el itself
            while k < ee && k < tree.order.len {
                let q = tree.order[k];
                let qt = node_tag(tree, q);
                if chosen[q] != 0 || qt == "img" || qt == "pre" || qt == "math" || qt == "sup" ||
                   qt == "iframe" || qt == "code" || qt == "table" {
                    has_rich = true;
                    break;
                }
                k += 1;
            }
        }
        if has_rich { continue; }
        st.bounds[el] = 1;
    }

    if in_first_path[container] == 0 || !dom_is_ancestor_of(tree, container, last_el) {
        let b = dom_find_first(tree, 0, "body");
        container = if b >= 0 { b } else { 0 };
    }

    for n in tree.order {
        let nid = tree.nodes[n].node_id;
        if ((nid < lo && in_first_path[n] == 0) || nid > hi) && notes.def_num[n] == 0 {
            st.bounds[n] = 1;
        }
    }

    // Preserve adjacent media/figures/pre/math/iframe right before first_el or right after last_el (skipping `<br>`)
    for ei in 0..2 {
        let edge = if ei == 0 { first_el } else { last_el };
        let par = tree.nodes[edge].parent;
        if par < 0 { continue; }
        var sibs: i64[>..] = [];
        var edge_pos: i64 = -1;
        var ch = tree.nodes[par].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text {
                if ch == edge { edge_pos = sibs.len; }
                sibs.push(ch);
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if edge_pos < 0 { continue; }
        for di in 0..2 {
            let delta: i64 = if di == 0 { -1 } else { 1 };
            var j = edge_pos + delta;
            while j >= 0 && j < sibs.len {
                let adj = sibs[j];
                let at = node_tag(tree, adj);
                if at == "br" { j += delta; continue; }
                if !is_adjacent_media_tag(at) { break; }
                let as_id = tree.nodes[adj].node_id;
                let ae_id = tree.nodes[adj].stop;
                if as_id > 0 {
                    var k = as_id - 1;
                    while k < ae_id && k < tree.order.len {
                        st.bounds[tree.order[k]] = 0;
                        k += 1;
                    }
                }
                j += delta;
            }
        }
    }

    return container;
}

// --- Semantic table rendering (`documentTable` in `document-table.js`) ------

fn collect_table_structure(tree: const DomTree&, tbl_idx: i64, is_grid: bool, sem: SemanticStore&) -> bool, i64, i64 {
    let base_r = sem.tbl_rows.len;
    let base_c = sem.tbl_cells.len;
    var ch = tree.nodes[tbl_idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && !is_table_invisible(tree, ch) {
            let ct = node_tag(tree, ch);
            if is_table_row_node(tree, ch) {
                sem.tbl_rows.push(ch);
            } else if ct == "thead" || ct == "tbody" || ct == "tfoot" || node_attr_or(tree, ch, "role") == "rowgroup" {
                var thead_has_cell = false;
                if ct == "thead" {
                    var c2 = tree.nodes[ch].first_child;
                    while c2 >= 0 {
                        if !tree.nodes[c2].is_text && is_table_cell_node(tree, c2) { thead_has_cell = true; break; }
                        c2 = tree.nodes[c2].next_sibling;
                    }
                }
                if thead_has_cell { sem.tbl_rows.push(ch); }
                else { unwrap_table_rows(tree, ch, sem.tbl_rows, 0); }
            } else if is_grid && (class_ends_word_icase(node_attr_or(tree, ch, "class"), "header") ||
                                  class_ends_word_icase(node_attr_or(tree, ch, "class"), "row")) {
                sem.tbl_rows.push(ch);
            } else if is_grid {
                sem.tbl_rows.resize(base_r);
                return false, base_r, base_c;
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
    let n_rows = sem.tbl_rows.len - base_r;
    if n_rows == 0 { return false, base_r, base_c; }

    var tmp_cells: i64[>..] = [];
    for ri in 0..n_rows {
        tmp_cells.clear();
        unwrap_table_cells(tree, sem.tbl_rows[base_r + ri], is_grid, tmp_cells, 0);
        sem.tbl_rstart.push(sem.tbl_cells.len);
        sem.tbl_rlen.push(tmp_cells.len);
        for c in tmp_cells { sem.tbl_cells.push(c); }
    }

    if is_grid {
        let first_len = sem.tbl_rlen[base_r];
        if first_len < 2 {
            sem.tbl_rows.resize(base_r); sem.tbl_rstart.resize(base_r); sem.tbl_rlen.resize(base_r); sem.tbl_cells.resize(base_c);
            return false, base_r, base_c;
        }
        for ri in 0..n_rows {
            if sem.tbl_rlen[base_r + ri] != first_len || sem.tbl_rlen[base_r + ri] != dom_elem_child_count(tree, sem.tbl_rows[base_r + ri]) {
                sem.tbl_rows.resize(base_r); sem.tbl_rstart.resize(base_r); sem.tbl_rlen.resize(base_r); sem.tbl_cells.resize(base_c);
                return false, base_r, base_c;
            }
        }
        let hc1 = node_attr_or(tree, sem.tbl_rows[base_r], "class");
        let hc2 = node_attr_or(tree, sem.tbl_cells[sem.tbl_rstart[base_r]], "class");
        if !contains_icase(hc1, "header") && !contains_icase(hc2, "header") {
            sem.tbl_rows.resize(base_r); sem.tbl_rstart.resize(base_r); sem.tbl_rlen.resize(base_r); sem.tbl_cells.resize(base_c);
            return false, base_r, base_c;
        }
    }
    return true, base_r, base_c;
}

fn is_redundant_tbl_row(tree: const DomTree&, sem: const SemanticStore&, base_r: i64, ri: i64, n_rows: i64) -> bool {
    let row_idx = sem.tbl_rows[base_r + ri];
    let cs = sem.tbl_rstart[base_r + ri];
    let cl = sem.tbl_rlen[base_r + ri];
    let rcls = node_attr_or(tree, row_idx, "class");
    if !(node_attr_or(tree, row_idx, "aria-hidden") == "true" ||
         contains_icase(rcls, "mobile") || contains_icase(rcls, "label-row") || contains_icase(rcls, "responsive")) {
        return false;
    }
    if ri + 1 >= n_rows || sem.tbl_rlen[base_r + ri + 1] <= 1 { return false; }
    let ncs = sem.tbl_rstart[base_r + ri + 1];
    let ncl = sem.tbl_rlen[base_r + ri + 1];
    var tmp1: u8[>..] = [];
    var tmp2: u8[>..] = [];
    dom_norm_text(tree, sem.tbl_cells[cs], tmp1);
    dom_norm_text(tree, sem.tbl_cells[ncs], tmp2);
    if tmp1.len == 0 || tmp1[..] != tmp2[..] { return false; }
    for ci in 1..cl {
        dom_norm_text(tree, sem.tbl_cells[cs + ci], tmp2);
        if tmp2.len > 0 { return false; }
    }
    for ci in 1..ncl {
        dom_norm_text(tree, sem.tbl_cells[ncs + ci], tmp2);
        if tmp2.len > 0 { return true; }
    }
    return false;
}

fn determine_tbl_row_section(tree: const DomTree&, tbl_idx: i64, sem: const SemanticStore&,
                             base_r: i64, ri: i64, is_grid: bool) -> i32 {
    let row_idx = sem.tbl_rows[base_r + ri];
    let cs = sem.tbl_rstart[base_r + ri];
    let cl = sem.tbl_rlen[base_r + ri];
    var sec = SEC_TBODY;
    if node_tag(tree, row_idx) == "thead" {
        sec = SEC_THEAD;
    } else {
        var p = tree.nodes[row_idx].parent;
        while p > 0 && p != tbl_idx {
            let pt = node_tag(tree, p);
            if pt == "thead" { sec = SEC_THEAD; break; }
            if pt == "tfoot" { sec = SEC_TFOOT; break; }
            if pt == "tbody" { sec = SEC_TBODY; break; }
            p = tree.nodes[p].parent;
        }
    }
    if sec == SEC_TBODY && ri == 0 {
        var all_hdr = is_grid;
        if !all_hdr {
            all_hdr = true;
            for ci in 0..cl {
                let cn = sem.tbl_cells[cs + ci];
                if node_tag(tree, cn) != "th" && node_attr_or(tree, cn, "role") != "columnheader" {
                    all_hdr = false; break;
                }
            }
        }
        var has_row_scope = false;
        for ci in 0..cl {
            if node_attr_or(tree, sem.tbl_cells[cs + ci], "scope") == "row" { has_row_scope = true; break; }
        }
        if all_hdr && !has_row_scope { sec = SEC_THEAD; }
    }
    return sec;
}

fn push_rendered_table_cell(tree: const DomTree&, cidx: i64, is_grid: bool, sec: i32,
                            raw_p: const u8[:], raw_m: const u8[:], sem: SemanticStore&) -> bool, bool {
    let role = node_attr_or(tree, cidx, "role");
    let is_th = node_tag(tree, cidx) == "th" || role == "columnheader" || role == "rowheader" || (is_grid && sec == SEC_THEAD);
    let raw_scope = node_attr_or(tree, cidx, "scope");
    let scope_s = if raw_scope == "row" || raw_scope == "col" || raw_scope == "rowgroup" || raw_scope == "colgroup" { raw_scope }
                  else if role == "columnheader" { "col" }
                  else if role == "rowheader" { "row" }
                  else { "" };

    var clean_p: u8[>..] = [];
    var clean_m: u8[>..] = [];
    clean_plain_into(raw_p, clean_p);
    normalize_markdown(raw_m, clean_m);

    var sr_buf: u8[>..] = [];
    if find_paired_sr_status(tree, cidx, clean_m[..], sr_buf) {
        clean_p.clear(); clean_p.append(sr_buf[..]);
        clean_m.clear(); md_escape_into(sr_buf[..], clean_m);
    }
    if clean_m.len == 0 {
        let al = node_attr_or(tree, cidx, "aria-label");
        if al.len > 0 {
            clean_ws_into(al, clean_p);
            clean_m.clear(); md_escape_into(clean_p[..], clean_m);
        }
    }

    var cell_md: u8[>..] = [];
    sanitize_table_cell_md(clean_m[..], cell_md);
    let has_md = cell_md.len > 0;

    sem.cells.push(TableCellRec {
        is_th: is_th,
        scope: if scope_s.len > 0 { pool_push(sem.pool, scope_s) } else { Span { .. } },
        colspan: parse_table_span_attr(tree, cidx, "colspan", "aria-colspan"),
        rowspan: parse_table_span_attr(tree, cidx, "rowspan", "aria-rowspan"),
        plain: pool_push(sem.pool, clean_p[..]),
        unfolded: pool_push(sem.pool, clean_m[..]),
        md: pool_push(sem.pool, cell_md[..]),
    });
    return has_md, is_th;
}

recursive fn doc_render_table(tree: const DomTree&, tbl_idx: i64, notes: const NoteIndex&, sem: SemanticStore&,
                              st: DocRenderState&, res: ExtractionResult&,
                              plain_out: u8[>..]&, md_out: u8[>..]&, depth: i64) -> bool {
    if depth > 120 { return false; }
    let native = node_tag(tree, tbl_idx) == "table";
    if native && has_nested_table_or_gutter(tree, tbl_idx) { return false; }
    let is_grid = !native && node_attr_or(tree, tbl_idx, "role").len == 0;

    let ok_struct, base_r, base_c = collect_table_structure(tree, tbl_idx, is_grid, sem);
    if !ok_struct { return false; }
    let n_rows = sem.tbl_rows.len - base_r;

    let was_in_table = st.in_table;
    st.in_table = !native || dom_find_first(tree, tbl_idx, "th") >= 0;

    let mat_row_start = sem.rows.len;
    var has_any_md = false;
    var all_single_td = true;

    for ri in 0..n_rows {
        let cs = sem.tbl_rstart[base_r + ri];
        let cl = sem.tbl_rlen[base_r + ri];
        if cl == 0 { continue; }
        if is_redundant_tbl_row(tree, sem, base_r, ri, n_rows) { continue; }
        let sec = determine_tbl_row_section(tree, tbl_idx, sem, base_r, ri, is_grid);
        let mat_cell_start = sem.cells.len;
        if cl != 1 { all_single_td = false; }

        for ci in 0..cl {
            let cidx = sem.tbl_cells[cs + ci];
            let cp0 = plain_out.len;
            let cm0 = md_out.len;
            doc_render_children(tree, cidx, notes, sem, st, res, plain_out, md_out, depth + 1);
            let cell_has_md, cell_is_th = push_rendered_table_cell(tree, cidx, is_grid, sec, plain_out[cp0..], md_out[cm0..], sem);
            plain_out.resize(cp0);
            md_out.resize(cm0);
            if cell_has_md { has_any_md = true; }
            if cell_is_th { all_single_td = false; }
        }

        sem.rows.push(TableRowRec {
            section: sec,
            cell_start: mat_cell_start,
            cell_len: sem.cells.len - mat_cell_start,
        });
    }

    // Pop structure frame from scratch stacks
    sem.tbl_rows.resize(base_r);
    sem.tbl_rstart.resize(base_r);
    sem.tbl_rlen.resize(base_r);
    sem.tbl_cells.resize(base_c);

    let mat_row_len = sem.rows.len - mat_row_start;
    if mat_row_len == 0 {
        st.in_table = was_in_table;
        return false;
    }
    if !has_any_md {
        st.in_table = was_in_table;
        return true;
    }

    // Render caption using same `plain_out`/`md_out` storage, save to `sem.pool`
    let cap_idx = dom_find_elem_child_tag(tree, tbl_idx, "caption");
    var cap_p_sp = Span { .. };
    var cap_m_sp = Span { .. };
    if cap_idx >= 0 {
        let cp0 = plain_out.len;
        let cm0 = md_out.len;
        doc_render_children(tree, cap_idx, notes, sem, st, res, plain_out, md_out, depth + 1);
        {
            var cap_p: u8[>..] = [];
            var cap_m: u8[>..] = [];
            clean_plain_into(plain_out[cp0..], cap_p);
            normalize_markdown(md_out[cm0..], cap_m);
            cap_p_sp = pool_push(sem.pool, cap_p[..]);
            cap_m_sp = pool_push(sem.pool, cap_m[..]);
        }
        plain_out.resize(cp0);
        md_out.resize(cm0);
    }

    st.in_table = was_in_table;

    // Single-column layout table without caption or math -> unwrap as paragraphs
    if cap_idx < 0 && all_single_td && dom_find_first(tree, tbl_idx, "math") < 0 {
        for ri in 0..mat_row_len {
            let cell = sem.cells[sem.rows[mat_row_start + ri].cell_start];
            if ri > 0 {
                plain_out.append("\n\n");
                md_out.append("\n\n");
            }
            plain_out.append(pool_get(sem.pool[..], cell.plain));
            md_out.append(pool_get(sem.pool[..], cell.unfolded));
        }
        return true;
    }

    {
        var cap_p_copy: u8[>..] = [];
        var cap_m_copy: u8[>..] = [];
        cap_p_copy.append(pool_get(sem.pool[..], cap_p_sp));
        cap_m_copy.append(pool_get(sem.pool[..], cap_m_sp));
        var tbl_p: u8[>..] = [];
        var tbl_m: u8[>..] = [];
        finalize_table_matrix(sem, mat_row_start, mat_row_len, cap_p_copy[..], cap_m_copy[..], st.want_html, tbl_p, tbl_m);
        plain_out.append(tbl_p[..]);
        md_out.append(tbl_m[..]);
    }
    st.rendered_table = true;
    if !native {
        st.cleaned_structure = true;
    } else {
        let ts = tree.nodes[tbl_idx].node_id;
        let te = tree.nodes[tbl_idx].stop;
        if ts > 0 {
            var k = ts - 1;
            while k < te && k < tree.order.len {
                let q = tree.order[k];
                if node_tag(tree, q) == "tr" && node_attr_or(tree, q, "aria-hidden") == "true" {
                    st.cleaned_structure = true;
                    break;
                }
                k += 1;
            }
        }
    }
    return true;
}

// --- Core unified (plain, md) recursive renderer ----------------------------

fn is_single_letter_str(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    let cp, n = utf8_decode_at(s, 0);
    return n == s.len && is_unicode_letter(cp);
}

fn ends_with_fn_ref_md(s: const u8[:]) -> bool {
    if s.len < 4 || s[s.len - 1] != ']' { return false; }
    var p = s.len - 2;
    var d: i64 = 0;
    while p >= 0 && is_ascii_digit(s[p]) { p -= 1; d += 1; }
    return d > 0 && p >= 1 && s[p] == '^' && s[p - 1] == '[';
}

fn is_cite_punct_only(s: const u8[:]) -> bool {
    for i in s.len {
        let c = s[i];
        if !(is_ascii_ws(c) || c == ',' || c == ';' || c == '[' || c == ']') { return false; }
    }
    return true;
}

// Formally verified callout fold character predicate (`'+'` or `'-'`).
fn is_callout_fold_char(c: u8) -> bool
    ensures fold_iff: result == (c == '+' || c == '-')
{
    return c == '+' || c == '-';
}

fn is_valid_callout_kind(s: const u8[:]) -> bool {
    return ascii_eq_icase(s, "info") || ascii_eq_icase(s, "warning") || ascii_eq_icase(s, "danger") ||
           ascii_eq_icase(s, "success") || ascii_eq_icase(s, "tip") || ascii_eq_icase(s, "note") ||
           ascii_eq_icase(s, "caution") || ascii_eq_icase(s, "important") || ascii_eq_icase(s, "error");
}

fn detect_callout_kind(tree: const DomTree&, idx: i64, out: u8[>..]&) -> bool {
    out.clear();
    let dc = trim_ws(node_attr_or(tree, idx, "data-callout"));
    if dc.len > 0 { out.append(dc); return true; }
    let c = node_attr_or(tree, idx, "class");
    var i: i64 = 0;
    var prev_admon = false;
    while i < c.len {
        while i < c.len && is_ascii_ws(c[i]) { i += 1; }
        let s = i;
        while i < c.len && !is_ascii_ws(c[i]) { i += 1; }
        let tok = c[s..i];
        if prev_admon && is_valid_callout_kind(tok) {
            out.append(tok);
            return true;
        }
        prev_admon = ascii_eq_icase(tok, "admonition");
        if starts_with_icase(tok, "callout-") && is_valid_callout_kind(tok[8..]) {
            out.append(tok[8..]);
            return true;
        }
        if starts_with_icase(tok, "alert-") && is_valid_callout_kind(tok[6..]) {
            out.append(tok[6..]);
            return true;
        }
    }
    return false;
}

fn has_callout_title_desc(tree: const DomTree&, idx: i64) -> bool {
    let s_id = tree.nodes[idx].node_id;
    let e_id = tree.nodes[idx].stop;
    if s_id <= 0 { return false; }
    var k = s_id - 1;
    while k < e_id && k < tree.order.len {
        let qc = node_attr_or(tree, tree.order[k], "class");
        if contains_bytes(qc, "alert-heading") || contains_bytes(qc, "alert-title") ||
           contains_bytes(qc, "admonition-title") || contains_bytes(qc, "callout-title") {
            return true;
        }
        k += 1;
    }
    return false;
}

fn append_bbcode_text(s: const u8[:], trim_trail_nl: bool, plain_out: u8[>..]&,
                      md_out: u8[>..]&, esc_buf: u8[>..]&) {
    var e = s.len;
    if trim_trail_nl {
        while e > 0 && s[e - 1] == '\n' { e -= 1; }
    }
    plain_out.append(s[..e]);
    if trim_trail_nl && e < s.len { plain_out.push('\n'); }
    esc_buf.clear();
    md_escape_into(s[..e], esc_buf);
    for k in esc_buf.len {
        if esc_buf[k] == '\r' { continue; }
        if esc_buf[k] == '\n' { md_out.append("  \n"); } else { md_out.push(esc_buf[k]); }
    }
    if trim_trail_nl && e < s.len { md_out.push('\n'); }
}

// Mirrors `announcement(data, base, embeds)` in `document.js` (Steam BBCode JSON).
fn render_partner_announcement(raw_json: const u8[:], base: const u8[:], res: ExtractionResult&,
                               plain_out: u8[>..]&, md_out: u8[>..]&) -> bool {
    var doc_nodes: json::Node[>..] = [];
    var decoded_strs: u8[>..] = [];
    let root_j, _ = json::parse(raw_json, doc_nodes, decoded_strs);
    guard root_j else { return false; }
    var first_obj: json::Node? = null;
    match root_j.val {
        Arr => { first_obj .= root_j.first; },
        _ => { return false; },
    }
    let ab = json_obj_get(first_obj, "announcement_body");
    let bn = json_obj_get(ab, "body");
    guard bn else { return false; }
    var body_buf: u8[>..] = [];
    match bn.val {
        Str s => { body_buf.append(s.s); },
        _ => { return false; },
    }
    let body = body_buf[..];
    if body.len == 0 { return false; }

    var i: i64 = 0;
    var href_buf: u8[>..] = [];
    var esc_buf: u8[>..] = [];
    while i < body.len {
        let lb = find_bytes(body, "[", i);
        if lb < 0 {
            let tail = body[i..];
            plain_out.append(tail);
            md_escape_into(tail, md_out);
            break;
        }
        let rb = find_bytes(body, "]", lb + 1);
        if rb < 0 {
            let tail = body[i..];
            plain_out.append(tail);
            md_escape_into(tail, md_out);
            break;
        }
        let before = body[i..lb];
        let tag_in = body[lb + 1..rb];
        let is_yt = starts_with_icase(tag_in, "previewyoutube=");
        let is_end_p = tag_in == "/p";

        append_bbcode_text(before, is_yt || is_end_p, plain_out, md_out, esc_buf);

        if starts_with_icase(tag_in, "url=") {
            var u_lo: i64 = 4;
            var u_hi: i64 = tag_in.len;
            if u_hi - u_lo >= 2 && tag_in[u_lo] == '"' && tag_in[u_hi - 1] == '"' {
                u_lo += 1;
                u_hi -= 1;
            }
            let close_u = find_bytes_icase(body, "[/url]", rb + 1);
            if close_u >= rb + 1 {
                let lbl = body[rb + 1..close_u];
                plain_out.append(lbl);
                esc_buf.clear();
                md_escape_into(lbl, esc_buf);
                if url_of_doc(tag_in[u_lo..u_hi], base, true, href_buf) {
                    md_out.push('['); md_out.append(esc_buf[..]); md_out.append("]("); md_out.append(href_buf[..]); md_out.push(')');
                } else {
                    md_out.append(esc_buf[..]);
                }
                i = close_u + 6;
                continue;
            }
        } else if is_yt {
            let v_lo: i64 = if tag_in.len > 15 && tag_in[15] == '"' { 16 } else { 15 };
            var v_hi: i64 = v_lo;
            while v_hi < tag_in.len && (is_ascii_alnum(tag_in[v_hi]) || tag_in[v_hi] == '_' || tag_in[v_hi] == '-') { v_hi += 1; }
            if v_hi > v_lo {
                href_buf.clear();
                href_buf.append("https://www.youtube.com/watch?v=");
                href_buf.append(tag_in[v_lo..v_hi]);
                res.embeds.push(EmbedItem { src: pool_push(res.pool, href_buf[..]) });
                if md_out.len > 0 && md_out[md_out.len - 1] == '\n' { md_out.push('\n'); } else { md_out.append("\n\n"); }
                md_out.append("![]("); md_out.append(href_buf[..]); md_out.append(")\n\n");
            }
        }
        i = rb + 1;
    }
    return true;
}

fn is_nested_toc_ul(tree: const DomTree&, idx: i64) -> bool {
    let s_id = tree.nodes[idx].node_id;
    let e_id = tree.nodes[idx].stop;
    if s_id <= 0 { return false; }
    var has_nested_ul = false;
    var link_cnt: i64 = 0;
    var k = s_id; // skip idx itself
    while k < e_id && k < tree.order.len {
        let q = tree.order[k];
        let qt = node_tag(tree, q);
        if qt == "ul" { has_nested_ul = true; }
        else if qt == "a" {
            if !starts_with(node_attr_or(tree, q, "href"), "#") { return false; }
            link_cnt += 1;
        }
        k += 1;
    }
    return has_nested_ul && link_cnt >= 4;
}

fn format_blockquote_md(raw_md: const u8[:], label: const u8[:], out: u8[>..]&) {
    var norm_md: u8[>..] = [];
    normalize_markdown(raw_md, norm_md);
    var body: u8[>..] = [];
    body.append(label);
    if label.len > 0 {
        // Collapse blank lines right after the callout title line (`> [!kind] Title\n> Body`)
        let nl0 = find_bytes(norm_md[..], "\n", 0);
        if nl0 >= 0 {
            body.append(norm_md[..nl0]);
            var rest = nl0 + 1;
            while rest < norm_md.len && (norm_md[rest] == '\n' || norm_md[rest] == ' ') { rest += 1; }
            if rest < norm_md.len {
                body.push('\n');
                body.append(norm_md[rest..]);
            }
        } else {
            body.append(norm_md[..]);
        }
    } else {
        body.append(norm_md[..]);
    }
    var q: u8[>..] = [];
    var pos: i64 = 0;
    while pos <= body.len {
        let nl = find_bytes(body[..], "\n", pos);
        let lend = if nl < 0 { body.len } else { nl };
        if pos > 0 { q.push('\n'); }
        q.append("> ");
        q.append(body[pos..lend]);
        if nl < 0 { break; }
        pos = nl + 1;
    }
    append_block_wrap(q[..], out);
}

fn format_li_md(prefix: const u8[:], raw_md: const u8[:], out: u8[>..]&) {
    let tr = trim_ws(raw_md);
    out.push('\n');
    out.append(prefix);
    var pos: i64 = 0;
    while pos < tr.len {
        let nl = find_bytes(tr, "\n", pos);
        if nl < 0 {
            out.append(tr[pos..]);
            break;
        }
        var line_end = nl;
        while line_end > pos && tr[line_end - 1] == ' ' { line_end -= 1; }
        out.append(tr[pos..line_end]);
        var next_p = nl + 1;
        var extra_nl = false;
        while next_p < tr.len && (tr[next_p] == '\n' || tr[next_p] == ' ' || tr[next_p] == '\t') {
            if tr[next_p] == '\n' { extra_nl = true; }
            next_p += 1;
        }
        if next_p >= tr.len { break; }
        let rest = tr[next_p..];
        if extra_nl && !is_list_item_line(rest) {
            out.append("\n\n\t");
        } else {
            out.append("\n\t");
        }
        pos = next_p;
    }
}

fn link_first_figure_img(md: const u8[:], href: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var pos: i64 = 0;
    while pos < md.len {
        let nl = find_bytes(md, "\n", pos);
        let lend = if nl < 0 { md.len } else { nl };
        let line = md[pos..lend];
        if starts_with(line, "![") && ends_with(line, ")") && contains_bytes(line, "](") {
            out.append(md[..pos]);
            out.push('[');
            out.append(line);
            out.append("](");
            out.append(href);
            out.push(')');
            out.append(md[lend..]);
            return true;
        }
        if nl < 0 { break; }
        pos = nl + 1;
    }
    return false;
}

fn check_tail_heading(tree: const DomTree&, ch: i64, parent_idx: i64, notes: const NoteIndex&, st: const DocRenderState&) -> bool {
    if tree.nodes[ch].is_text { return false; }
    let t = node_tag(tree, ch);
    if !is_heading_tag(t) && !dom_has_class(tree, ch, "mw-heading") { return false; }
    var lbl: u8[>..] = [];
    dom_norm_text(tree, ch, lbl);
    let s = lbl[..];
    if ascii_eq_icase(s, "related articles") || ascii_eq_icase(s, "see also") { return true; }
    if ascii_eq_icase(s, "further reading") && st.authored_reading[ch] == 0 { return true; }
    if ascii_eq_icase(s, "references") && notes.defs.len > 0 && !dom_has_class(tree, parent_idx, "ltx_bibliography") {
        return true;
    }
    return false;
}

fn is_italic_power_sup(tree: const DomTree&, prev_idx: i64, child_idx: i64) -> bool {
    if prev_idx < 0 || tree.nodes[prev_idx].is_text || tree.nodes[child_idx].is_text { return false; }
    if node_tag(tree, child_idx) != "sup" { return false; }
    let pt = node_tag(tree, prev_idx);
    if pt != "i" && pt != "em" { return false; }
    if !dom_has_elem_child_tag(tree, child_idx, "em") && !dom_has_elem_child_tag(tree, child_idx, "i") {
        return false;
    }
    var t1: u8[>..] = [];
    var t2: u8[>..] = [];
    dom_raw_text(tree, prev_idx, t1);
    dom_raw_text(tree, child_idx, t2);
    return is_single_letter_str(t1[..]) && is_single_letter_str(t2[..]);
}

recursive fn doc_render_children(tree: const DomTree&, idx: i64, notes: const NoteIndex&,
                                 sem: SemanticStore&, st: DocRenderState&,
                                 res: ExtractionResult&, plain_out: u8[>..]&, md_out: u8[>..]&,
                                 depth: i64) {
    if depth > 160 { return; }
    let parent_tag = node_tag(tree, idx);
    if parent_tag == "ol" {
        var num: i64 = 1;
        let st_attr = trim_ws(node_attr_or(tree, idx, "start"));
        if st_attr.len > 0 && is_all_digits(st_attr) {
            num = 0;
            for i in st_attr.len { num = num * 10 + (st_attr[i] - '0'); }
        }
        var c = tree.nodes[idx].first_child;
        while c >= 0 {
            if !tree.nodes[c].is_text && node_tag(tree, c) == "li" {
                st.list_numbers[c] = num;
                num += 1;
            }
            c = tree.nodes[c].next_sibling;
        }
    }

    var tail = false;
    var prev_idx: i64 = -1;
    var prev_md_len: i64 = md_out.len;
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text {
            let t = node_tag(tree, ch);
            if is_heading_tag(t) || dom_has_class(tree, ch, "mw-heading") {
                tail = check_tail_heading(tree, ch, idx, notes, st);
            }
        }
        if tail { ch = tree.nodes[ch].next_sibling; continue; }

        if tree.nodes[ch].is_text {
            let txt = node_tag(tree, ch);
            if is_blank(txt) && (parent_tag == "ul" || parent_tag == "ol") {
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if is_blank(txt) && (parent_tag == "span" || parent_tag == "small") && dom_has_class(tree, idx, "container") {
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if txt.len > 0 {
                let cp0, _ = utf8_decode_at(txt, 0);
                if is_unicode_letter_or_digit(cp0) && md_out.len > prev_md_len && ends_with_fn_ref_md(md_out[..]) {
                    plain_out.push(' ');
                    md_out.push(' ');
                }
                if is_unicode_letter(cp0) && prev_idx >= 0 && !tree.nodes[prev_idx].is_text {
                    let pt = node_tag(tree, prev_idx);
                    if (pt == "math" || pt == "mjx-container") && md_out.len > 0 && md_out[md_out.len - 1] == '$' {
                        plain_out.push(' ');
                        md_out.push(' ');
                    }
                }
            }
        }

        let p_before = plain_out.len;
        let m_before = md_out.len;
        doc_render_node(tree, ch, false, notes, sem, st, res, plain_out, md_out, depth + 1);

        // Insert thin space `\u2009` for `<em>x</em><sup><em>y</em></sup>` or `doc_inline_gap`
        if md_out.len > m_before && m_before > prev_md_len {
            let power = is_italic_power_sup(tree, prev_idx, ch);
            let gap = if power { "\xE2\x80\x89" } else { doc_inline_gap(tree, idx, prev_idx, ch) };
            if gap.len > 0 {
                // Splice `gap` before the newly appended child output (no recursion here!)
                {
                    var p_tail: u8[>..] = [];
                    var m_tail: u8[>..] = [];
                    p_tail.append(plain_out[p_before..]);
                    m_tail.append(md_out[m_before..]);
                    plain_out.resize(p_before);
                    plain_out.append(gap);
                    plain_out.append(p_tail[..]);
                    md_out.resize(m_before);
                    md_out.append(gap);
                    md_out.append(m_tail[..]);
                }
            }
        }

        prev_idx = ch;
        ch = tree.nodes[ch].next_sibling;
    }
}

fn emit_iframe_embed(tree: const DomTree&, idx: i64, st: DocRenderState&, res: ExtractionResult&, md_out: u8[>..]&) {
    var src: u8[>..] = [];
    if !url_of_doc(node_attr_or(tree, idx, "src"), st.base_url[..], false, src) { return; }
    var u = url::Url { .. };
    if !url::parse(src[..], u) { return; }
    let host = u.host[..];
    var final_src: u8[>..] = [];
    if (host == "youtube.com" || ends_with(host, ".youtube.com") ||
        host == "youtube-nocookie.com" || ends_with(host, ".youtube-nocookie.com")) &&
       starts_with(u.path[..], "/embed/") {
        let rest = u.path[7..];
        var e: i64 = 0;
        while e < rest.len && (is_ascii_alnum(rest[e]) || rest[e] == '_' || rest[e] == '-') { e += 1; }
        if e > 0 {
            final_src.append("https://www.youtube.com/watch?v=");
            final_src.append(rest[..e]);
        }
    } else if host == "platform.twitter.com" && contains_bytes(u.query[..], "id=") {
        let ip = find_bytes(u.query[..], "id=", 0);
        var p = ip + 3;
        let ds = p;
        while p < u.query.len && is_ascii_digit(u.query[p]) { p += 1; }
        if p > ds {
            final_src.append("https://x.com/i/status/");
            final_src.append(u.query[ds..p]);
        }
    } else if host == "x.com" || ends_with(host, ".x.com") ||
              host == "twitter.com" || ends_with(host, ".twitter.com") ||
              host == "vimeo.com" || ends_with(host, ".vimeo.com") {
        final_src.append(src[..]);
    } else {
        return;
    }
    if final_src.len == 0 { return; }
    res.embeds.push(EmbedItem { src: pool_push(res.pool, final_src[..]) });
    var b: u8[>..] = [];
    b.append("![]("); b.append(final_src[..]); b.push(')');
    append_block_wrap(b[..], md_out);
}

fn emit_img_node(tree: const DomTree&, idx: i64, st: DocRenderState&, res: ExtractionResult&,
                 plain_out: u8[>..]&, md_out: u8[>..]&) {
    if is_doc_decorative(tree, idx) { return; }
    let alt_raw, has_alt = node_attr(tree, idx, "alt");
    let src_raw = node_attr_or(tree, idx, "src");
    if has_alt && alt_raw.len == 0 && is_author_portrait_src(src_raw, st.portrait_pool[..], st.portraits[..]) &&
       !dom_has_ancestor_tag(tree, idx, "figure") && !dom_has_ancestor_tag(tree, idx, "picture") {
        return;
    }

    var isrc: u8[>..] = [];
    var ialt: u8[>..] = [];
    if !extract_picture(tree, idx, st.base_url[..], isrc, ialt) { return; }

    // Longform Twitter: upgrade `pbs.twimg.com/media/` `name=small|medium` -> `name=large`
    if st.longform && starts_with(isrc[..], "https://pbs.twimg.com/media/") {
        let p1 = find_bytes(isrc[..], "name=small", 0);
        let p2 = find_bytes(isrc[..], "name=medium", 0);
        if p1 >= 0 {
            var nu: u8[>..] = [];
            nu.append(isrc[..p1]); nu.append("name=large"); nu.append(isrc[p1 + 10..]);
            isrc.clear(); isrc.append(nu[..]);
        } else if p2 >= 0 {
            var nu: u8[>..] = [];
            nu.append(isrc[..p2]); nu.append("name=large"); nu.append(isrc[p2 + 11..]);
            isrc.clear(); isrc.append(nu[..]);
        }
    }

    var key: u8[>..] = [];
    image_dedup_key(isrc[..], key);
    var fig_idx: i64 = -1;
    var p = tree.nodes[idx].parent;
    while p > 0 {
        if node_tag(tree, p) == "figure" { fig_idx = p; break; }
        p = tree.nodes[p].parent;
    }
    let par = tree.nodes[idx].parent;
    let par_tag = if par > 0 { node_tag(tree, par) } else { "" };
    if key[..] == st.last_image_key[..] && par_tag != "p" &&
       (fig_idx < 0 || fig_idx == st.last_figure_idx || !dom_has_elem_child_tag(tree, fig_idx, "figcaption")) {
        return;
    }
    st.last_image_key.clear();
    st.last_image_key.append(key[..]);
    st.last_figure_idx = fig_idx;

    res.images.push(ImageItem {
        src: pool_push(res.pool, isrc[..]),
        alt: pool_push(res.pool, ialt[..]),
    });

    // Only emit `alt` as standalone caption when inside `<noscript>` without figcaption or `<blockquote><figure>` without figcaption
    var emit_alt_cap = false;
    if ialt.len > 0 {
        if par_tag == "noscript" && (fig_idx < 0 || dom_find_first(tree, fig_idx, "figcaption") < 0) {
            emit_alt_cap = true;
        } else if par_tag == "figure" && tree.nodes[par].parent > 0 &&
                  node_tag(tree, tree.nodes[par].parent) == "blockquote" &&
                  dom_find_first(tree, par, "figcaption") < 0 {
            emit_alt_cap = true;
        }
    }

    var markup: u8[>..] = [];
    markup.append("![");
    md_escape_into(ialt[..], markup);
    markup.append("](");
    markup.append(isrc[..]);
    markup.push(')');

    var inline_img = par_tag == "p";
    if !inline_img && par_tag == "article" {
        var c = tree.nodes[par].first_child;
        while c >= 0 {
            if c != idx && !tree.nodes[c].is_text && node_tag(tree, c) == "img" { inline_img = true; break; }
            c = tree.nodes[c].next_sibling;
        }
    }

    if emit_alt_cap {
        append_block_wrap(ialt[..], plain_out);
    } else {
        plain_out.push(' ');
    }
    if inline_img { md_out.append(markup[..]); }
    else { append_block_wrap(markup[..], md_out); }
    if emit_alt_cap {
        var esc_c: u8[>..] = [];
        md_escape_into(ialt[..], esc_c);
        append_block_wrap(esc_c[..], md_out);
    }
}

fn emit_svg_node(tree: const DomTree&, idx: i64, sem: SemanticStore&, st: DocRenderState&, res: ExtractionResult&,
                 plain_out: u8[>..]&, md_out: u8[>..]&) {
    let role = node_attr_or(tree, idx, "role");
    if (role == "graphics-symbol" && !st.in_table) || is_doc_list_icon(tree, idx) { return; }
    if is_doc_decorative(tree, idx) { return; }

    var ch_p: u8[>..] = [];
    var ch_m: u8[>..] = [];
    let is_multi = doc_svg_chart_summary(tree, idx, ch_p, ch_m);

    let cid = if idx < st.chart_by_node.len { st.chart_by_node[idx] } else { -1 };
    if cid >= 0 {
        st.cleaned_structure = true;
        let chart = res.charts[cid];
        append_block_wrap(trim_ws(ch_p[..]), plain_out);
        var pts_p: u8[>..] = [];
        var pts_m: u8[>..] = [];
        var esc_tmp: u8[>..] = [];
        for pi in 0..chart.points_len {
            let pt = pool_get(res.pool[..], res.chart_spans[chart.points_start + pi]);
            if pi > 0 { pts_p.push('\n'); pts_m.push('\n'); }
            pts_p.append(pt);
            pts_m.append("- ");
            esc_tmp.clear();
            md_escape_into(pt, esc_tmp);
            for ei in esc_tmp.len {
                if esc_tmp[ei] == '$' { pts_m.append("\\$"); }
                else { pts_m.push(esc_tmp[ei]); }
            }
        }
        append_block_wrap(pts_p[..], plain_out);
        append_block_wrap(trim_ws(ch_m[..]), md_out);
        append_block_wrap(pts_m[..], md_out);
        return;
    }

    if is_multi {
        st.cleaned_structure = true;
    } else if !st.in_table && tree.nodes[idx].parent > 0 && node_tag(tree, tree.nodes[idx].parent) != "p" &&
              role != "graphics-symbol" {
        var diag_src: u8[>..] = [];
        var diag_html: u8[>..] = [];
        if build_static_diagram(tree, idx, diag_src, diag_html) {
            if st.want_html {
                sem.records.push(SemanticRecord {
                    is_diagram: true,
                    source: pool_push(sem.pool, diag_src[..]),
                    diagram: pool_push(sem.pool, diag_html[..]),
                    ..
                });
            }
            append_block_wrap(ch_p[..], plain_out);
            append_block_wrap(diag_src[..], md_out);
            return;
        }
    }

    plain_out.append(ch_p[..]);
    md_out.append(ch_m[..]);
}

fn check_figure_dup(tree: const DomTree&, idx: i64, st: DocRenderState&) -> bool {
    let cap = dom_find_elem_child_tag(tree, idx, "figcaption");
    if cap < 0 { return false; }
    let img = dom_find_first(tree, idx, "img");
    if img < 0 { return false; }
    // Ensure there is only 1 `<img>` inside this figure
    let fs = tree.nodes[idx].node_id;
    let fe = tree.nodes[idx].stop;
    if fs > 0 {
        var k = fs - 1;
        while k < fe && k < tree.order.len {
            let q = tree.order[k];
            if q != img && node_tag(tree, q) == "img" { return false; }
            k += 1;
        }
    }
    var isrc: u8[>..] = [];
    var ialt: u8[>..] = [];
    if !extract_picture(tree, img, st.base_url[..], isrc, ialt) { return false; }
    var cap_txt: u8[>..] = [];
    dom_norm_text(tree, cap, cap_txt);
    var key: u8[>..] = [];
    key.append(isrc[..]);
    key.push('\n');
    key.append(cap_txt[..]);
    if str_in_spans(key[..], st.seen_fig_pool[..], st.seen_figs[..]) { return true; }
    st.seen_figs.push(pool_push(st.seen_fig_pool, key[..]));
    return false;
}

fn emit_fenced_block_node(tree: const DomTree&, idx: i64, res: ExtractionResult&, plain_out: u8[>..]&, md_out: u8[>..]&) {
    var lang: u8[>..] = [];
    var code: u8[>..] = [];
    if !extract_fenced_code(tree, idx, lang, code) { return; }
    let flen = md_delimiter_len(code[..], 3);
    res.code_blocks.push(CodeBlockItem {
        language: pool_push(res.pool, lang[..]),
        code: pool_push(res.pool, code[..]),
    });
    append_block_wrap(code[..], plain_out);
    var fblk: u8[>..] = [];
    for _ in 0..flen { fblk.push('`'); }
    fblk.append(lang[..]);
    fblk.push('\n');
    fblk.append(code[..]);
    fblk.push('\n');
    for _ in 0..flen { fblk.push('`'); }
    append_block_wrap(fblk[..], md_out);
}

fn emit_note_ref_marker(num: i64, st: DocRenderState&, plain_out: u8[>..]&, md_out: u8[>..]&) {
    if num >= 0 && num < st.used_notes.len { st.used_notes[num] = 1; }
    plain_out.append(" ["); format(plain_out, num); plain_out.append("] ");
    md_out.append("[^"); format(md_out, num); md_out.push(']');
}

fn try_emit_equation_node(tree: const DomTree&, idx: i64, res: ExtractionResult&,
                          plain_out: u8[>..]&, md_out: u8[>..]&) -> bool {
    var latex: u8[>..] = [];
    let ok, disp_init = extract_equation(tree, idx, latex);
    if !ok { return false; }
    var disp = disp_init;
    if node_tag(tree, idx) == "math" {
        var p = tree.nodes[idx].parent;
        while p > 0 {
            let pc = node_attr_or(tree, p, "class");
            if str_has_ws_token(pc, "ltx_equation", false) || str_has_ws_token(pc, "ltx_equationgroup", false) {
                disp = true;
                break;
            }
            p = tree.nodes[p].parent;
        }
    }
    res.equations.push(EquationItem { latex: pool_push(res.pool, latex[..]), display: disp });
    var mm: u8[>..] = [];
    format_math_markdown(latex[..], disp, mm);
    plain_out.push(' '); plain_out.append(latex[..]); plain_out.push(' ');
    md_out.append(mm[..]);
    return true;
}

fn wrap_emphasis_node(tree: const DomTree&, idx: i64, notes: const NoteIndex&, res: const ExtractionResult&,
                      p0: i64, m0: i64, plain_out: u8[>..]&, md_out: u8[>..]&) {
    let t = node_tag(tree, idx);
    let mark = if t == "b" || t == "strong" { "**" } else { "*" };
    var p_sub: u8[>..] = [];
    var m_sub: u8[>..] = [];
    p_sub.append(plain_out[p0..]);
    m_sub.append(md_out[m0..]);

    // Find prev and next sibling of `idx`
    let par = tree.nodes[idx].parent;
    var prev_s: i64 = -1;
    let next_s = tree.nodes[idx].next_sibling;
    if par >= 0 {
        var c = tree.nodes[par].first_child;
        while c >= 0 && c != idx {
            prev_s = c;
            c = tree.nodes[c].next_sibling;
        }
    }

    var gap_sp = false;
    let m_ends_ws = m_sub.len > 0 && is_ascii_ws(m_sub[m_sub.len - 1]);
    let p_ends_ws = p_sub.len > 0 && is_ascii_ws(p_sub[p_sub.len - 1]);
    if (m_ends_ws || (dom_elem_child_count(tree, idx) > 0 && p_ends_ws)) && next_s >= 0 {
        if !tree.nodes[next_s].is_text && node_tag(tree, next_s) == "a" {
            gap_sp = true;
        } else {
            var nt: u8[>..] = [];
            if tree.nodes[next_s].is_text { nt.append(node_tag(tree, next_s)); }
            else { dom_raw_text(tree, next_s, nt); }
            if nt.len > 0 {
                let cp0, _ = utf8_decode_at(nt[..], 0);
                if cp0 == ')' || is_unicode_letter_or_digit(cp0) { gap_sp = true; }
            }
        }
    }

    if prev_s >= 0 && !tree.nodes[prev_s].is_text && node_tag(tree, prev_s) == "sup" {
        var pt: u8[>..] = [];
        dom_raw_text(tree, prev_s, pt);
        if is_all_digits(pt[..]) {
            plain_out.resize(p0);
            plain_out.push(' ');
            plain_out.append(p_sub[..]);
            md_out.resize(m0);
            md_out.push(' ');
            md_out.append(mark);
            md_out.append(trim_ws(m_sub[..]));
            md_out.append(mark);
            return;
        }
    }

    var lead_sp = false;
    if m_sub.len > 0 && is_ascii_ws(m_sub[0]) && prev_s >= 0 {
        if !tree.nodes[prev_s].is_text && (node_attr_or(tree, prev_s, "role") == "doc-noteref" || notes.ref_num[prev_s] > 0) {
            lead_sp = true;
        } else {
            var pt: u8[>..] = [];
            if tree.nodes[prev_s].is_text { pt.append(node_tag(tree, prev_s)); }
            else { dom_raw_text(tree, prev_s, pt); }
            if pt.len > 0 {
                let last_b = pt[pt.len - 1];
                if is_ascii_alnum(last_b) || last_b >= 0x80 { lead_sp = true; }
            }
        }
    }

    let _ = res.equations.len;
    md_out.resize(m0);
    if lead_sp { md_out.push(' '); }
    md_out.append(mark);
    md_out.append(trim_ws(m_sub[..]));
    md_out.append(mark);
    if gap_sp { md_out.push(' '); }
}

fn wrap_anchor_node(tree: const DomTree&, idx: i64, st: const DocRenderState&,
                    p0: i64, m0: i64, plain_out: u8[>..]&, md_out: u8[>..]&) {
    if dom_has_ancestor_tag(tree, idx, "h1") || dom_has_ancestor_tag(tree, idx, "h2") ||
       dom_has_ancestor_tag(tree, idx, "h3") || dom_has_ancestor_tag(tree, idx, "h4") ||
       dom_has_ancestor_tag(tree, idx, "h5") || dom_has_ancestor_tag(tree, idx, "h6") {
        return;
    }
    var p_sub: u8[>..] = [];
    var m_sub: u8[>..] = [];
    p_sub.append(plain_out[p0..]);
    m_sub.append(md_out[m0..]);

    let raw_href = node_attr_or(tree, idx, "href");
    var href: u8[>..] = [];
    let eff_base = if starts_with(raw_href, "#") { "" } else { st.base_url[..] };
    let has_href = url_of_doc(raw_href, eff_base, true, href);

    if contains_bytes(m_sub[..], "![") {
        if contains_bytes(trim_ws(m_sub[..]), "\n") && dom_find_first(tree, idx, "figure") >= 0 {
            if has_href {
                var linked: u8[>..] = [];
                if link_first_figure_img(m_sub[..], href[..], linked) {
                    md_out.resize(m0);
                    md_out.append(linked[..]);
                }
            }
            return;
        }
        if has_href {
            md_out.resize(m0);
            var b: u8[>..] = [];
            b.push('['); b.append(trim_ws(m_sub[..])); b.append("]("); b.append(href[..]); b.push(')');
            append_block_wrap(b[..], md_out);
        }
        return;
    }

    // Don't wrap block elements inside inline link syntax
    let s_id = tree.nodes[idx].node_id;
    let e_id = tree.nodes[idx].stop;
    if s_id > 0 {
        var k = s_id;
        while k < e_id && k < tree.order.len {
            if is_block_tag(node_tag(tree, tree.order[k])) { return; }
            k += 1;
        }
    }

    if !has_href { return; }

    // Escape `%28` / `%29` -> `\(` / `\)`
    var href_esc: u8[>..] = [];
    var hi: i64 = 0;
    while hi < href.len {
        if hi + 2 < href.len && href[hi] == '%' && href[hi + 1] == '2' && href[hi + 2] == '8' {
            href_esc.append("\\("); hi += 3;
        } else if hi + 2 < href.len && href[hi] == '%' && href[hi + 1] == '2' && href[hi + 2] == '9' {
            href_esc.append("\\)"); hi += 3;
        } else {
            href_esc.push(href[hi]); hi += 1;
        }
    }

    let lead = if p_sub.len > 0 && is_ascii_ws(p_sub[0]) && tree.nodes[idx].parent > 0 &&
                  node_tag(tree, tree.nodes[idx].parent) == "span" { " " } else { "" };
    let title_a = node_attr_or(tree, idx, "title");
    var title_ok = title_a.len > 0;
    for ti in title_a.len {
        let c = title_a[ti];
        if c == '<' || c == '>' || c == '"' || c == '\n' || c == '\\' { title_ok = false; break; }
    }

    md_out.resize(m0);
    md_out.append(lead);
    md_out.push('[');
    md_out.append(trim_ws(m_sub[..]));
    md_out.append("](");
    md_out.append(href_esc[..]);
    if title_ok {
        md_out.append(" \"");
        md_out.append(title_a);
        md_out.push('"');
    }
    md_out.push(')');
}

// Keep all non-fixed locals out of recursive frame (K §7.8)!
recursive fn doc_render_node(tree: const DomTree&, idx: i64, is_note: bool, notes: const NoteIndex&,
                             sem: SemanticStore&, st: DocRenderState&,
                             res: ExtractionResult&, plain_out: u8[>..]&, md_out: u8[>..]&, depth: i64) {
    if idx < 0 || depth > 160 { return; }
    if tree.nodes[idx].is_text {
        {
            var tp: u8[>..] = [];
            var tm: u8[>..] = [];
            scan_math_text(node_tag(tree, idx), res, tp, tm);
            plain_out.append(tp[..]);
            md_out.append(tm[..]);
        }
        return;
    }

    let t = node_tag(tree, idx);
    let c = node_attr_or(tree, idx, "class");

    if !st.in_discussion && !st.in_note && !st.in_table && st.bounds[idx] != 0 &&
       !(idx == st.first_heading && st.keep_heading &&
         (tree.nodes[idx].parent == st.main_idx || dom_find_first(tree, idx, "br") >= 0)) &&
       !dom_has_class(tree, idx, "single_post__excerpt") {
        return;
    }
    if tree.nodes[idx].depth > 160 || (!is_note && (notes.skip[idx] != 0 || notes.def_num[idx] > 0)) {
        return;
    }

    // LaTeXML multi-citation `<cite class="ltx_cite">[<a href="#b">2</a>, <a href="#a">1</a>]</cite>`
    if t == "cite" && dom_has_class(tree, idx, "ltx_cite") {
        var all_refs = true;
        var ref_cnt: i64 = 0;
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            if tree.nodes[ch].is_text {
                if !is_cite_punct_only(node_tag(tree, ch)) { all_refs = false; break; }
            } else {
                if notes.ref_num[ch] == 0 { all_refs = false; break; }
                ref_cnt += 1;
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if all_refs && ref_cnt > 0 {
            var ch2 = tree.nodes[idx].first_child;
            var first = true;
            while ch2 >= 0 {
                if !tree.nodes[ch2].is_text {
                    if !first { plain_out.push(' '); md_out.push(' '); }
                    first = false;
                    emit_note_ref_marker(notes.ref_num[ch2], st, plain_out, md_out);
                }
                ch2 = tree.nodes[ch2].next_sibling;
            }
            return;
        }
    }

    if idx < st.cite_node_num.len && st.cite_node_num[idx] > 0 {
        emit_note_ref_marker(st.cite_node_num[idx], st, plain_out, md_out);
        return;
    }

    if notes.ref_num[idx] > 0 {
        emit_note_ref_marker(notes.ref_num[idx], st, plain_out, md_out);
        return;
    }

    if try_emit_equation_node(tree, idx, res, plain_out, md_out) {
        return;
    }

    // `ltx_equationgroup` / `ltx_equation` table containing `<math>`
    if t == "table" && (str_has_ws_token(c, "ltx_equation", false) ||
                        str_has_ws_token(c, "ltx_equationgroup", false) ||
                        str_has_ws_token(c, "ltx_eqn_table", false)) {
        let s_id = tree.nodes[idx].node_id;
        let e_id = tree.nodes[idx].stop;
        if s_id > 0 && dom_find_first(tree, idx, "math") >= 0 {
            var k = s_id - 1;
            while k < e_id && k < tree.order.len {
                let q = tree.order[k];
                if node_tag(tree, q) == "math" {
                    let _ = try_emit_equation_node(tree, q, res, plain_out, md_out);
                }
                k += 1;
            }
            return;
        }
    }

    if t == "iframe" {
        emit_iframe_embed(tree, idx, st, res, md_out);
        return;
    }

    // Disclosure button inside table header (`<button aria-expanded>`)
    if t == "button" && st.in_table && node_has_attr(tree, idx, "aria-expanded") {
        let par = tree.nodes[idx].parent;
        if par > 0 {
            let pt = node_tag(tree, par);
            let pr = node_attr_or(tree, par, "role");
            if pt == "th" || pr == "rowheader" || pr == "columnheader" || node_attr_or(tree, par, "aria-colspan").len > 0 {
                doc_render_children(tree, idx, notes, sem, st, res, plain_out, md_out, depth + 1);
                return;
            }
        }
    }

    if idx != st.main_idx && !is_note && is_doc_control(tree, idx) {
        if !node_has_attr(tree, idx, "hidden") &&
           (node_attr_or(tree, idx, "aria-hidden") == "true" ||
            node_attr_or(tree, idx, "role") == "tablist" || t == "aside") {
            st.cleaned_structure = true;
        }
        return;
    }
    if idx != st.main_idx && !is_note && is_doc_ignored(tree, idx) {
        return;
    }

    if t == "figcaption" {
        var has_comp = false;
        let p0 = plain_out.len;
        let m0 = md_out.len;
        {
            var comp: u8[>..] = [];
            has_comp = doc_figcaption_company(tree, idx, comp);
        }
        if has_comp {
            doc_render_children(tree, idx, notes, sem, st, res, plain_out, md_out, depth + 1);
            {
                var comp: u8[>..] = [];
                if doc_figcaption_company(tree, idx, comp) {
                    var p_sub: u8[>..] = [];
                    var m_sub: u8[>..] = [];
                    p_sub.append(trim_ws(plain_out[p0..]));
                    m_sub.append(trim_ws(md_out[m0..]));
                    if p_sub.len > 0 {
                        st.cleaned_structure = true;
                        plain_out.resize(p0);
                        p_sub.append(", "); p_sub.append(comp[..]);
                        append_block_wrap(p_sub[..], plain_out);

                        md_out.resize(m0);
                        m_sub.append(", "); md_escape_into(comp[..], m_sub);
                        append_block_wrap(m_sub[..], md_out);
                        return;
                    }
                }
            }
            return;
        }
    }

    if (idx == st.first_heading && !st.keep_heading) || idx == st.byline_idx {
        return;
    }

    // Backlink / permalink anchors
    if t == "a" && starts_with(node_attr_or(tree, idx, "href"), "#") {
        var is_anchor_sym = false;
        {
            var nt: u8[>..] = [];
            dom_norm_text(tree, idx, nt);
            is_anchor_sym = nt[..] == "#" || nt[..] == "\xC2\xB6" || nt[..] == "\xC2\xA7" ||
                            starts_with_back_arrow(nt[..]);
        }
        if is_anchor_sym { return; }
    }

    if str_has_ws_token(c, "permalink-widget", true) || str_has_ws_token(c, "headerlink", true) ||
       str_has_ws_token(c, "heading-anchor", true) || str_has_ws_token(c, "footnote-definition-label", true) ||
       str_has_ws_token(c, "upper-deck", true) || str_has_ws_token(c, "breadcrumb", true) ||
       str_has_ws_token(c, "date-label", true) || str_has_ws_token(c, "mw-cite-backlink", true) {
        return;
    }

    // Duplicate `<h1>` matching firstHeading
    if t == "h1" && idx != st.first_heading && st.heading_lo.len > 0 {
        var dup_h1 = false;
        {
            var nt: u8[>..] = [];
            var lo: u8[>..] = [];
            dom_norm_text(tree, idx, nt);
            lower_into(nt[..], lo);
            dup_h1 = lo[..] == st.heading_lo[..];
        }
        if dup_h1 { return; }
    }

    // Nested anchor-only TOC `<ul>` (e.g. Gwern page TOC)
    if t == "ul" && is_nested_toc_ul(tree, idx) { return; }

    // Steam partner event BBCode JSON
    if node_attr_or(tree, idx, "data-partnereventstore").len > 0 {
        if render_partner_announcement(node_attr_or(tree, idx, "data-partnereventstore"), st.base_url[..], res, plain_out, md_out) {
            return;
        }
    }

    // `<noscript>` only kept when it contains `<img>`
    if t == "noscript" && dom_find_first(tree, idx, "img") < 0 { return; }

    // Twitter `markdown-code-block` wrapper -> render inner `<pre>` directly (drops stray `"js"` label)
    if t == "div" && node_attr_or(tree, idx, "data-testid") == "markdown-code-block" {
        let pre = dom_find_first(tree, idx, "pre");
        if pre >= 0 {
            doc_render_node(tree, pre, false, notes, sem, st, res, plain_out, md_out, depth + 1);
            return;
        }
    }

    if t == "figure" && check_figure_dup(tree, idx, st) { return; }

    if t == "img" {
        emit_img_node(tree, idx, st, res, plain_out, md_out);
        return;
    }
    if t == "svg" {
        emit_svg_node(tree, idx, sem, st, res, plain_out, md_out);
        return;
    }
    if t == "br" {
        plain_out.push('\n');
        md_out.append("  \n");
        return;
    }
    if t == "hr" {
        plain_out.push('\n');
        append_block_wrap("---", md_out);
        return;
    }

    if t == "div" && dom_has_class(tree, idx, "code-block") && node_attr_or(tree, idx, "data-lang").len == 0 {
        let pre = dom_find_first(tree, idx, "pre");
        if pre >= 0 {
            doc_render_node(tree, pre, false, notes, sem, st, res, plain_out, md_out, depth + 1);
            return;
        }
    }

    if t == "pre" || (t == "table" && contains_word_icase(c, "highlight")) ||
       (t == "div" && contains_word_icase(c, "code-block") && node_attr_or(tree, idx, "data-lang").len > 0) {
        emit_fenced_block_node(tree, idx, res, plain_out, md_out);
        return;
    }

    if t == "code" && dom_find_first(tree, idx, "pre") < 0 && dom_find_first(tree, idx, "table") < 0 {
        if dom_has_class(tree, idx, "block") || contains_bytes(node_attr_or(tree, idx, "style"), "white-space: pre") ||
           contains_bytes(node_attr_or(tree, idx, "style"), "white-space:pre") || dom_find_first(tree, idx, "br") >= 0 {
            emit_fenced_block_node(tree, idx, res, plain_out, md_out);
            return;
        }
        {
            var raw_c: u8[>..] = [];
            dom_raw_text(tree, idx, raw_c);
            let dlen = md_delimiter_len(raw_c[..], 1);
            plain_out.append(raw_c[..]);
            for _ in 0..dlen { md_out.push('`'); }
            md_out.append(raw_c[..]);
            for _ in 0..dlen { md_out.push('`'); }
        }
        return;
    }

    if is_table_candidate(tree, idx) {
        if doc_render_table(tree, idx, notes, sem, st, res, plain_out, md_out, depth + 1) {
            return;
        }
    }

    // Default container: render children first, then wrap
    let p0 = plain_out.len;
    let m0 = md_out.len;
    doc_render_children(tree, idx, notes, sem, st, res, plain_out, md_out, depth + 1);
    if is_blank(md_out[m0..]) { return; }

    if t == "a" {
        wrap_anchor_node(tree, idx, st, p0, m0, plain_out, md_out);
        return;
    }

    if (t == "b" || t == "strong" || t == "i" || t == "em") &&
       !dom_has_ancestor_tag(tree, idx, "h1") && !dom_has_ancestor_tag(tree, idx, "h2") &&
       !dom_has_ancestor_tag(tree, idx, "h3") && !dom_has_ancestor_tag(tree, idx, "h4") &&
       !dom_has_ancestor_tag(tree, idx, "h5") && !dom_has_ancestor_tag(tree, idx, "h6") {
        wrap_emphasis_node(tree, idx, notes, res, p0, m0, plain_out, md_out);
        return;
    }

    if t == "sub" || (t == "sup" && !contains_bytes(md_out[m0..], "[^")) {
        {
            var m_sub: u8[>..] = [];
            m_sub.append(md_out[m0..]);
            md_out.resize(m0);
            md_out.push('<'); md_out.append(t); md_out.push('>');
            md_out.append(m_sub[..]);
            md_out.append("</"); md_out.append(t); md_out.push('>');
        }
        return;
    }

    if t == "del" || t == "s" {
        {
            var m_sub: u8[>..] = [];
            m_sub.append(trim_ws(md_out[m0..]));
            md_out.resize(m0);
            md_out.append("~~"); md_out.append(m_sub[..]); md_out.append("~~");
        }
        return;
    }

    if t == "li" && !is_note {
        {
            var p_sub: u8[>..] = [];
            var m_sub: u8[>..] = [];
            p_sub.append(trim_ws(plain_out[p0..]));
            m_sub.append(md_out[m0..]);
            plain_out.resize(p0);
            plain_out.push('\n');
            plain_out.append(p_sub[..]);

            var pref: u8[>..] = [];
            let lnum = if idx < st.list_numbers.len { st.list_numbers[idx] } else { 0 };
            if lnum > 0 { format(pref, lnum, ". "); } else { pref.append("- "); }
            md_out.resize(m0);
            format_li_md(pref[..], m_sub[..], md_out);
        }
        return;
    }

    if is_heading_tag(t) {
        {
            var h_lvl = (t[1] - '0') as i64;
            if h_lvl < 2 { h_lvl = 2; }
            var p_sub: u8[>..] = [];
            var m_sub: u8[>..] = [];
            p_sub.append(trim_ws(plain_out[p0..]));
            clean_ws_into(md_out[m0..], m_sub);
            plain_out.resize(p0);
            append_block_wrap(p_sub[..], plain_out);

            var hbuf: u8[>..] = [];
            for _ in 0..h_lvl { hbuf.push('#'); }
            hbuf.push(' ');
            // Escape leading `N. `
            var d: i64 = 0;
            while d < m_sub.len && is_ascii_digit(m_sub[d]) { d += 1; }
            if d > 0 && d + 1 < m_sub.len && m_sub[d] == '.' && m_sub[d + 1] == ' ' {
                hbuf.append(m_sub[..d]); hbuf.append("\\. "); hbuf.append(m_sub[d + 2..]);
            } else {
                hbuf.append(m_sub[..]);
            }
            md_out.resize(m0);
            append_block_wrap(hbuf[..], md_out);
        }
        return;
    }

    {
        var callout_kind: u8[>..] = [];
        let is_callout = detect_callout_kind(tree, idx, callout_kind);
        if is_callout || t == "blockquote" {
            var p_sub: u8[>..] = [];
            var m_sub: u8[>..] = [];
            p_sub.append(plain_out[p0..]);
            m_sub.append(md_out[m0..]);
            var lbl: u8[>..] = [];
            if is_callout {
                lbl.append("[!");
                md_escape_into(callout_kind[..], lbl);
                lbl.push(']');
                let fold = node_attr_or(tree, idx, "data-callout-fold");
                if fold.len == 1 && is_callout_fold_char(fold[0]) { lbl.push(fold[0]); }
                lbl.push(' ');
                if !has_callout_title_desc(tree, idx) {
                    var ctitle: u8[>..] = [];
                    ctitle.append(callout_kind[..]);
                    if ctitle.len > 0 && ctitle[0] >= 'a' && ctitle[0] <= 'z' { ctitle[0] = ctitle[0] - 32; }
                    var m2: u8[>..] = [];
                    m2.append(ctitle[..]); m2.push('\n'); m2.append(trim_ws(m_sub[..]));
                    m_sub.clear(); m_sub.append(m2[..]);
                    var p2: u8[>..] = [];
                    p2.append(ctitle[..]); p2.push(' '); p2.append(p_sub[..]);
                    p_sub.clear(); p_sub.append(p2[..]);
                }
            }
            plain_out.resize(p0);
            if is_callout {
                var pf: u8[>..] = [];
                pf.append(callout_kind[..]); pf.push(' '); pf.append(p_sub[..]);
                append_block_wrap(pf[..], plain_out);
            } else {
                append_block_wrap(trim_ws(p_sub[..]), plain_out);
            }
            md_out.resize(m0);
            format_blockquote_md(m_sub[..], lbl[..], md_out);
            return;
        }
    }

    if is_block_tag(t) || node_attr_or(tree, idx, "data-as") == "p" {
        {
            var p_sub: u8[>..] = [];
            var m_sub: u8[>..] = [];
            p_sub.append(trim_ws(plain_out[p0..]));
            m_sub.append(trim_ws(md_out[m0..]));
            plain_out.resize(p0);
            append_block_wrap(p_sub[..], plain_out);
            md_out.resize(m0);
            append_block_wrap(m_sub[..], md_out);
        }
    }
}

// --- Top-level rich document orchestrator -----------------------------------

fn strip_leading_num_dot(s: const u8[:]) -> const u8[:] {
    var i: i64 = 0;
    while i < s.len && is_ascii_digit(s[i]) { i += 1; }
    if i > 0 && i + 1 < s.len && s[i] == '.' && is_ascii_ws(s[i + 1]) {
        i += 1;
        while i < s.len && is_ascii_ws(s[i]) { i += 1; }
        return s[i..];
    }
    return s;
}

fn ends_with_note_digits(id: const u8[:]) -> bool {
    let np = find_bytes_icase(id, "note", 0);
    if np < 0 || np + 4 >= id.len { return false; }
    return is_all_digits(id[np + 4..]);
}

fn is_pdf_link_label(s: const u8[:]) -> bool {
    var cur = trim_ws(s);
    if starts_with_icase(cur, "view ") { cur = trim_ws(cur[5..]); }
    else if starts_with_icase(cur, "download ") { cur = trim_ws(cur[9..]); }
    else if starts_with_icase(cur, "full text ") { cur = trim_ws(cur[10..]); }
    return ascii_eq_icase(cur, "pdf") || ascii_eq_icase(cur, "pdf version");
}

fn is_pdf_href(h: const u8[:]) -> bool {
    let p = find_bytes_icase(h, ".pdf", 0);
    if p < 0 { return false; }
    let e = p + 4;
    return e == h.len || h[e] == '?' || h[e] == '#';
}

fn render_rich_document(tree: const DomTree&, meta: const PageMetadata&, feat: const PageFeatures&,
                        bundle: const ModelBundle&, opts: const ExtractOptions&,
                        selected_blocks: const i64[:], res: ExtractionResult&) {
    res.is_rich = true;

    var st = DocRenderState { want_html: opts.want_html, .. };
    var notes = NoteIndex { .. };
    var sem = SemanticStore { .. };
    compute_document_metadata(tree, meta, opts.url[..], res, st.base_url);

    let n_nodes = tree.nodes.len;
    st.bounds.resize(n_nodes, 0);
    st.authored_reading.resize(n_nodes, 0);
    st.chart_by_node.resize(n_nodes, -1);
    st.list_numbers.resize(n_nodes, 0);

    collect_notes(tree, st.base_url[..], notes);
    st.cite_node_num.resize(n_nodes, 0);
    {
        var ch_buf: u8[>..] = [];
        for ni in tree.order {
            if node_attr_or(tree, ni, "data-testid") != "webpage-citation-pill" { continue; }
            let ca = dom_find_first(tree, ni, "a");
            if ca < 0 { continue; }
            if !url_of_doc(node_attr_or(tree, ca, "href"), st.base_url[..], false, ch_buf) { continue; }
            if !starts_with_icase(ch_buf[..], "http://") && !starts_with_icase(ch_buf[..], "https://") { continue; }
            var found_num: i64 = 0;
            for ci in st.cite_hrefs.len {
                if pool_get(st.cite_pool[..], st.cite_hrefs[ci]) == ch_buf[..] {
                    found_num = st.cite_nums[ci];
                    break;
                }
            }
            if found_num == 0 {
                found_num = notes.defs.len + st.cite_hrefs.len + 1;
                st.cite_hrefs.push(pool_push(st.cite_pool, ch_buf[..]));
                st.cite_nums.push(found_num);
            }
            st.cite_node_num[ni] = found_num;
        }
    }
    st.used_notes.resize(notes.defs.len + st.cite_hrefs.len + 16, 0);

    st.main_idx = select_root_and_bounds(tree, feat, bundle, res.is_article, selected_blocks, notes, st);
    st.longform = node_attr_or(tree, st.main_idx, "data-testid") == "twitterArticleRichTextView";

    // Retain authored "Further reading" bibliography (heading + >=60 char intro <p> + <ul>/<ol>)
    {
        var hbuf: u8[>..] = [];
        for h in tree.order {
            let ht = node_tag(tree, h);
            if !(ht == "h2" || ht == "h3" || ht == "h4" || ht == "h5") { continue; }
            dom_norm_text(tree, h, hbuf);
            if !ascii_eq_icase(hbuf[..], "further reading") { continue; }
            if !dom_is_ancestor_of(tree, st.main_idx, h) { continue; }
            let s1 = dom_next_elem_sibling(tree, h);
            let s2 = if s1 >= 0 { dom_next_elem_sibling(tree, s1) } else { -1 };
            if s1 < 0 || s2 < 0 || node_tag(tree, s1) != "p" { continue; }
            let s2t = node_tag(tree, s2);
            if s2t != "ul" && s2t != "ol" { continue; }
            dom_norm_text(tree, s1, hbuf);
            if hbuf.len < 60 { continue; }
            st.authored_reading[h] = 1;
            var cur = h;
            while cur >= 0 {
                let ct = node_tag(tree, cur);
                if cur != h && ct != "p" && ct != "ul" && ct != "ol" { break; }
                let cs = tree.nodes[cur].node_id;
                let ce = tree.nodes[cur].stop;
                if cs > 0 {
                    var k = cs - 1;
                    while k < ce && k < tree.order.len { st.bounds[tree.order[k]] = 0; k += 1; }
                }
                cur = dom_next_elem_sibling(tree, cur);
            }
        }
    }

    // Extract explicit SVG chart data inside `main` (excluding aside/template/nav/footer/button/dialog)
    let m_lo = tree.nodes[st.main_idx].node_id;
    let m_hi = tree.nodes[st.main_idx].stop;
    for ni in tree.order {
        if node_tag(tree, ni) != "svg" { continue; }
        let nid = tree.nodes[ni].node_id;
        if nid < m_lo || nid > m_hi { continue; }
        var bad = false;
        var p = tree.nodes[ni].parent;
        while p > 0 {
            let pt = node_tag(tree, p);
            if pt == "aside" || pt == "template" || pt == "nav" || pt == "footer" || pt == "button" || pt == "dialog" {
                bad = true; break;
            }
            p = tree.nodes[p].parent;
        }
        if bad { continue; }
        let cid = extract_chart_data(tree, ni, res);
        if cid >= 0 { st.chart_by_node[ni] = cid; }
    }

    // First heading & redundant credit line & heading retention check
    st.first_heading = dom_find_first(tree, st.main_idx, "h1");
    st.byline_idx = find_credit_line(tree, st.first_heading, res);
    collect_author_portraits(tree, res, st.portrait_pool, st.portraits);

    var title_lo: u8[>..] = [];
    var og_lo: u8[>..] = [];
    lower_into(meta_str(meta, meta.page_title), title_lo);
    lower_into(meta_str(meta, meta.og_title), og_lo);
    let page_name = if title_lo.len > 0 { title_lo[..] } else { og_lo[..] };
    if st.first_heading >= 0 {
        var ht: u8[>..] = [];
        dom_norm_text(tree, st.first_heading, ht);
        lower_into(ht[..], st.heading_lo);
    }
    let h_lo = st.heading_lo[..];
    var is_site_suffix = false;
    if page_name.len > h_lo.len && h_lo.len > 0 && starts_with(page_name, h_lo) {
        let rem = trim_ws(page_name[h_lo.len..]);
        if rem.len > 2 && (rem[0] == '-' || rem[0] == '|' || rem[0] == '/' ||
           (rem.len >= 3 && rem[0] == 0xE2 && rem[1] == 0x80 && (rem[2] == 0x93 || rem[2] == 0x94)) ||
           (rem.len >= 2 && rem[0] == 0xC2 && rem[1] == 0xB7)) {
            is_site_suffix = true;
        }
    }
    let generic_t = page_name == "chatgpt" || page_name == "untitled" || contains_icase(page_name, "footnote-definition");
    st.keep_heading = st.first_heading >= 0 && !dom_has_class(tree, st.first_heading, "page-header") &&
                      !contains_bytes(og_lo[..], "{{") && h_lo.len > 0 && page_name.len > 0 &&
                      !generic_t && page_name != h_lo && og_lo[..] != h_lo && !is_site_suffix &&
                      !starts_with(h_lo, "http://") && !starts_with(h_lo, "https://");

    // Render discussion OR main document
    var plain_raw: u8[>..] = [];
    var md_raw: u8[>..] = [];
    var linked_md: u8[>..] = [];

    st.in_discussion = true;
    let is_thread, _ = try_render_discussion(tree, notes, sem, st, res, plain_raw, md_raw, linked_md);
    st.in_discussion = false;

    var letter_meta: i64 = -1;
    if !is_thread && dom_has_class(tree, st.main_idx, "letter-body") && tree.nodes[st.main_idx].parent > 0 {
        var ch = tree.nodes[tree.nodes[st.main_idx].parent].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text && dom_has_class(tree, ch, "email-meta") { letter_meta = ch; break; }
            ch = tree.nodes[ch].next_sibling;
        }
    }

    if !is_thread {
        if letter_meta >= 0 {
            doc_render_node(tree, letter_meta, false, notes, sem, st, res, plain_raw, md_raw, 0);
        }
        doc_render_node(tree, st.main_idx, false, notes, sem, st, res, plain_raw, md_raw, 0);
        if letter_meta >= 0 && tree.nodes[st.main_idx].parent > 0 {
            var ch = tree.nodes[tree.nodes[st.main_idx].parent].first_child;
            var lfooter: i64 = -1;
            while ch >= 0 {
                if !tree.nodes[ch].is_text && dom_has_class(tree, ch, "letter-footer") { lfooter = ch; break; }
                ch = tree.nodes[ch].next_sibling;
            }
            if lfooter >= 0 {
                var fc = tree.nodes[lfooter].first_child;
                var sp_b: u8[>..] = [];
                var sm_b: u8[>..] = [];
                while fc >= 0 {
                    if !tree.nodes[fc].is_text {
                        let fcc = node_attr_or(tree, fc, "class");
                        if contains_word_icase(fcc, "signature-delimiter") || contains_word_icase(fcc, "signature-detail") {
                            sp_b.clear(); sm_b.clear();
                            doc_render_node(tree, fc, false, notes, sem, st, res, sp_b, sm_b, 0);
                            append_block_wrap(trim_ws(sp_b[..]), plain_raw);
                            let tr_sm = trim_ws(sm_b[..]);
                            if tr_sm == "--" { append_block_wrap("\\--", md_raw); }
                            else { append_block_wrap(tr_sm, md_raw); }
                        }
                    }
                    fc = tree.nodes[fc].next_sibling;
                }
            }
        }
    }

    // Longform Twitter article hero image (`tweetPhoto` before `twitterArticleRichTextView`)
    if st.longform && !is_thread {
        var view = tree.nodes[st.main_idx].parent;
        while view > 0 && node_attr_or(tree, view, "data-testid") != "twitterArticleReadView" {
            view = tree.nodes[view].parent;
        }
        if view > 0 {
            let vs = tree.nodes[view].node_id;
            let ve = tree.nodes[view].stop;
            let main_nid = tree.nodes[st.main_idx].node_id;
            var hero_img: i64 = -1;
            if vs > 0 {
                var k = vs - 1;
                while k < ve && k < tree.order.len {
                    let q = tree.order[k];
                    if tree.nodes[q].node_id < main_nid && node_attr_or(tree, q, "data-testid") == "tweetPhoto" {
                        hero_img = dom_find_first(tree, q, "img");
                        break;
                    }
                    k += 1;
                }
            }
            if hero_img >= 0 {
                let start_imgs = res.images.len;
                var hp: u8[>..] = [];
                var hm: u8[>..] = [];
                emit_img_node(tree, hero_img, st, res, hp, hm);
                if hm.len > 0 {
                    if res.images.len > start_imgs {
                        // Move hero image to front
                        let hero_item = res.images[res.images.len - 1];
                        var ii = res.images.len - 1;
                        while ii > 0 { res.images[ii] = res.images[ii - 1]; ii -= 1; }
                        res.images[0] = hero_item;
                    }
                    var combined: u8[>..] = [];
                    combined.append(hm[..]);
                    combined.append(md_raw[..]);
                    md_raw.clear();
                    md_raw.append(combined[..]);
                }
            }
        }
    }

    // Paper `.pdf` download link recovery when equations exist and bounds clipped it
    if !is_thread && res.equations.len > 0 {
        var ch = tree.nodes[st.main_idx].first_child;
        var lbuf: u8[>..] = [];
        var hbuf: u8[>..] = [];
        while ch >= 0 {
            if !tree.nodes[ch].is_text && st.bounds[ch] != 0 && !is_doc_ignored(tree, ch) && !is_doc_control(tree, ch) {
                let ct = node_tag(tree, ch);
                if ct == "a" || ct == "span" || ct == "p" {
                    dom_norm_text(tree, ch, lbuf);
                    if is_pdf_link_label(lbuf[..]) {
                        let a_idx = if ct == "a" { ch } else { dom_find_first(tree, ch, "a") };
                        if a_idx >= 0 && is_pdf_href(node_attr_or(tree, a_idx, "href")) &&
                           !is_doc_ignored(tree, a_idx) && !is_doc_control(tree, a_idx) &&
                           url_of_doc(node_attr_or(tree, a_idx, "href"), st.base_url[..], false, hbuf) &&
                           !contains_bytes(md_raw[..], hbuf[..]) {
                            var pre_m: u8[>..] = [];
                            var pre_p: u8[>..] = [];
                            var lnk: u8[>..] = [];
                            lnk.push('['); md_escape_into(lbuf[..], lnk); lnk.append("]("); lnk.append(hbuf[..]); lnk.push(')');
                            append_block_wrap(lnk[..], pre_m);
                            pre_m.append(md_raw[..]);
                            md_raw.clear(); md_raw.append(pre_m[..]);
                            append_block_wrap(lbuf[..], pre_p);
                            pre_p.append(plain_raw[..]);
                            plain_raw.clear(); plain_raw.append(pre_p[..]);
                            break;
                        }
                    }
                }
            }
            ch = tree.nodes[ch].next_sibling;
        }
    }

    // Recover linked-tab comparison tables if no table was rendered yet
    if !is_thread && !st.rendered_table {
        var comp_tbls: i64[>..] = [];
        find_comparison_tables(tree, comp_tbls);
        var lbl_b: u8[>..] = [];
        var hdr_b: u8[>..] = [];
        for tbl in comp_tbls {
            if is_doc_ignored(tree, tbl) || is_doc_control(tree, tbl) { continue; }
            var tp: u8[>..] = [];
            var tm: u8[>..] = [];
            st.in_table = true;
            let ok_t = doc_render_table(tree, tbl, notes, sem, st, res, tp, tm, 0);
            st.in_table = false;
            if !ok_t || tm.len == 0 { continue; }
            clean_ws_into(node_attr_or(tree, tbl, "aria-label"), lbl_b);
            hdr_b.clear();
            hdr_b.append("### ");
            md_escape_into(lbl_b[..], hdr_b);
            append_block_wrap(hdr_b[..], md_raw);
            md_raw.append(tm[..]);
            append_block_wrap(lbl_b[..], plain_raw);
            plain_raw.append(tp[..]);
            st.cleaned_structure = true;
        }
    }

    // Snapshot body markdown before appending footnote definitions (used for HTML body)
    var md_body_before_notes: u8[>..] = [];
    md_body_before_notes.append(md_raw[..]);

    // Emit used footnotes
    var fn_p_raw: u8[>..] = [];
    var fn_m_raw: u8[>..] = [];
    var fn_p: u8[>..] = [];
    var fn_m: u8[>..] = [];
    for def_ent in notes.defs {
        let num = def_ent.number;
        let used = num > 0 && num < st.used_notes.len && st.used_notes[num] != 0;
        let mw_cite = starts_with(node_attr_or(tree, def_ent.node, "id"), "cite_note") &&
                      dom_has_class(tree, st.main_idx, "mw-parser-output");
        if !used && !mw_cite { continue; }

        st.in_note = true;
        fn_p_raw.clear(); fn_m_raw.clear();
        doc_render_node(tree, def_ent.node, true, notes, sem, st, res, fn_p_raw, fn_m_raw, 0);
        for ci in 0..def_ent.cont_len {
            let cn = notes.cont_nodes[def_ent.cont_start + ci];
            doc_render_node(tree, cn, true, notes, sem, st, res, fn_p_raw, fn_m_raw, 0);
        }
        st.in_note = false;

        clean_plain_into(fn_p_raw[..], fn_p);
        normalize_markdown(fn_m_raw[..], fn_m);

        var p_slice: const u8[:] = fn_p[..];
        var m_slice: const u8[:] = fn_m[..];
        if node_tag(tree, def_ent.node) == "p" && ends_with_note_digits(node_attr_or(tree, def_ent.node, "id")) {
            var npref: u8[>..] = [];
            format(npref, num, ". ");
            if starts_with(p_slice, npref[..]) {
                p_slice = strip_leading_num_dot(p_slice);
                m_slice = strip_leading_num_dot(m_slice);
            }
        }
        if node_attr_or(tree, def_ent.node, "class") == "footnote-footer" && starts_with(p_slice, ".") {
            p_slice = trim_ws(p_slice[1..]);
            if starts_with(m_slice, ".") { m_slice = trim_ws(m_slice[1..]); }
        }
        if p_slice.len == 0 && m_slice.len == 0 { continue; }

        res.footnotes.push(FootnoteItem {
            number: num,
            text: pool_push(res.pool, p_slice),
            markdown: pool_push(res.pool, m_slice),
        });
        var fl_p: u8[>..] = [];
        fl_p.push('['); format(fl_p, num); fl_p.append("] "); fl_p.append(p_slice);
        append_block_wrap(fl_p[..], plain_raw);

        var fl_m: u8[>..] = [];
        fl_m.append("[^"); format(fl_m, num); fl_m.append("]: "); fl_m.append(m_slice);
        append_block_wrap(fl_m[..], md_raw);
    }

    // Emit used webpage-citation-pill footnotes
    for ci in st.cite_hrefs.len {
        let num = st.cite_nums[ci];
        if num <= 0 || num >= st.used_notes.len || st.used_notes[num] == 0 { continue; }
        let chref = pool_get(st.cite_pool[..], st.cite_hrefs[ci]);
        var cu = url::Url { .. };
        if !url::parse(chref, cu) || cu.host.len == 0 { continue; }
        let h_raw = cu.host[..];
        let lbl = if starts_with_icase(h_raw, "www.") { h_raw[4..] } else { h_raw };
        var cm: u8[>..] = [];
        cm.push('['); md_escape_into(lbl, cm); cm.append("]("); cm.append(chref); cm.push(')');
        res.footnotes.push(FootnoteItem {
            number: num,
            text: pool_push(res.pool, lbl),
            markdown: pool_push(res.pool, cm[..]),
        });
        var fl_p: u8[>..] = [];
        fl_p.push('['); format(fl_p, num); fl_p.append("] "); fl_p.append(lbl);
        append_block_wrap(fl_p[..], plain_raw);
        var fl_m: u8[>..] = [];
        fl_m.append("[^"); format(fl_m, num); fl_m.append("]: "); fl_m.append(cm[..]);
        append_block_wrap(fl_m[..], md_raw);
    }

    var plain_final: u8[>..] = [];
    var md_final: u8[>..] = [];
    clean_plain_into(plain_raw[..], plain_final);
    normalize_markdown(md_raw[..], md_final);

    // Substack note attachments (`feedCommentBody-` + sibling `imageGrid-`)
    if dom_has_class_prefix(tree, st.main_idx, "feedCommentBody-") {
        let lead = if res.has_image { res.image[..] } else { "" };
        append_note_attachments(tree, st.main_idx, st.base_url[..], lead, res, md_final);
    }

    // Lead image fallback to first body image
    if !res.has_image && res.images.len > 0 {
        res.has_image = true;
        res.image.append(pool_get(res.pool[..], res.images[0].src));
    }

    // Effective bodyText projection: `plain || model.bodyText`
    var body_eff: u8[>..] = [];
    if plain_final.len > 0 { body_eff.append(plain_final[..]); }
    else if res.has_body_text { body_eff.append(res.body_text[..]); }

    res.word_count = count_words_doc(body_eff[..]);

    if opts.want_text {
        if body_eff.len > 0 {
            res.has_body_text = true;
            res.body_text.clear();
            res.body_text.append(body_eff[..]);
        }
    } else {
        res.has_body_text = false;
        res.body_text.clear();
    }

    // HTML projection from shared Markdown (before codePreview tab expansion)
    if opts.want_html {
        var html_src: u8[>..] = [];
        if is_thread && linked_md.len > 0 {
            normalize_markdown(linked_md[..], html_src);
        } else if res.footnotes.len > 0 {
            normalize_markdown(md_body_before_notes[..], html_src);
        } else if md_final.len > 0 {
            html_src.append(md_final[..]);
        } else if body_eff.len > 0 {
            md_escape_into(body_eff[..], html_src);
        }
        res.has_html = true;
        document_to_html(html_src[..], res.footnotes[..], res.embeds[..], res.pool[..], st.base_url[..], sem, res.html);
    }

    // Markdown projection (with 4-col tab stops via codePreview)
    if opts.want_markdown {
        res.has_markdown = true;
        res.markdown.clear();
        if md_final.len > 0 {
            if res.code_blocks.len > 0 {
                apply_code_preview(md_final[..], res.code_blocks[..], res.pool[..], res.markdown);
            } else {
                res.markdown.append(md_final[..]);
            }
        } else if body_eff.len > 0 {
            md_escape_into(body_eff[..], res.markdown);
        }
    }

    res.extractor_type = if is_thread { EXTRACTOR_DISCUSSION }
                         else if letter_meta >= 0 { EXTRACTOR_EMAIL }
                         else if res.is_article { EXTRACTOR_ARTICLE }
                         else { EXTRACTOR_DOCUMENT };
}
