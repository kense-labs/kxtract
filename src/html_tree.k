// Fast arena-based HTML5-aware DOM tree builder, bitmask NodeContext annotator,
// readable text serializer, and lossless AtomicBlock partitioner.
// Mirrors `packages/dom-extractor/src/html-tree.js` with zero heap fragmentation.
namespace kxtract;

import std;

// NodeContext boolean flags
const CTX_IN_NAV:      u16 = 1 << 0;
const CTX_IN_FOOTER:   u16 = 1 << 1;
const CTX_IN_ASIDE:    u16 = 1 << 2;
const CTX_IN_HEADER:   u16 = 1 << 3;
const CTX_IN_MAIN:     u16 = 1 << 4;
const CTX_IN_ARTICLE:  u16 = 1 << 5;
const CTX_IN_FORM:     u16 = 1 << 6;
const CTX_IN_CODE:     u16 = 1 << 7;
const CTX_IN_BUTTON:   u16 = 1 << 8;
const CTX_IS_HIDDEN:   u16 = 1 << 9;
const CTX_IS_SR_ONLY:  u16 = 1 << 10;

// Chrome class flags bitmask (26 canonical flags)
const CHROME_BACKDROP:   u32 = 1 << 0;
const CHROME_BREADCRUMB: u32 = 1 << 1;
const CHROME_COMMENT:    u32 = 1 << 2;
const CHROME_CONSENT:    u32 = 1 << 3;
const CHROME_COOKIE:     u32 = 1 << 4;
const CHROME_DRAWER:     u32 = 1 << 5;
const CHROME_FOOTER:     u32 = 1 << 6;
const CHROME_LIGHTBOX:   u32 = 1 << 7;
const CHROME_MENU:       u32 = 1 << 8;
const CHROME_MODAL:      u32 = 1 << 9;
const CHROME_NEWSLETTER: u32 = 1 << 10;
const CHROME_OVERLAY:    u32 = 1 << 11;
const CHROME_PAGINATION: u32 = 1 << 12;
const CHROME_POPUP:      u32 = 1 << 13;
const CHROME_PROMO:      u32 = 1 << 14;
const CHROME_RECOMMEND:  u32 = 1 << 15;
const CHROME_RELATED:    u32 = 1 << 16;
const CHROME_SHARE:      u32 = 1 << 17;
const CHROME_SIDEBAR:    u32 = 1 << 18;
const CHROME_SOCIAL:     u32 = 1 << 19;
const CHROME_SUBSCRIBE:  u32 = 1 << 20;
const CHROME_TOAST:      u32 = 1 << 21;

// Extraction class flags bitmask (10 canonical flags)
const EXT_AUTHOR:        u32 = 1 << 0;
const EXT_BYLINE:        u32 = 1 << 1;
const EXT_DATE:          u32 = 1 << 2;
const EXT_PUBLISH:       u32 = 1 << 3;
const EXT_TIME:          u32 = 1 << 4;
const EXT_HEADLINE:      u32 = 1 << 5;
const EXT_TITLE:         u32 = 1 << 6;
const EXT_ENTRY_CONTENT: u32 = 1 << 7;
const EXT_POST_CONTENT:  u32 = 1 << 8;
const EXT_ARTICLE_BODY:  u32 = 1 << 9;

struct NodeContext {
    flags:  u16 = 0,
    chrome: u32 = 0,
    ext:    u32 = 0,
}

fn ctx_has(c: NodeContext, bit: u16) -> bool { return (c.flags & bit) != 0; }
fn ctx_chrome_has(c: NodeContext, bit: u32) -> bool { return (c.chrome & bit) != 0; }
fn ctx_ext_has(c: NodeContext, bit: u32) -> bool { return (c.ext & bit) != 0; }
fn ctx_chrome_count(c: NodeContext) -> i64 { return popcount(c.chrome); }

struct DomAttr {
    name:  Span = Span { .. },
    value: Span = Span { .. },
}

struct DomNode {
    is_text:      bool        = false,
    tag:          Span        = Span { .. }, // element tag (lowercase) or text content if is_text
    parent:       i64         = -1,
    first_child:  i64         = -1,
    last_child:   i64         = -1,
    next_sibling: i64         = -1,
    attr_start:   i64         = 0,
    attr_len:     i64         = 0,
    depth:        i64         = 0,
    node_id:      i64         = 0,  // 0 for #document, 1..N for elements in preorder, -1 for text
    stop:         i64         = 0,  // max node_id in subtree
    ctx:          NodeContext = NodeContext { .. },
    has_block:    bool        = false,
    is_layout:    bool        = false,
    is_prose_row: bool        = false,
}

struct AtomicBlock {
    block_id:        i64         = 0,
    elem_idx:        i64         = 0,
    tag:             Span        = Span { .. },
    text:            Span        = Span { .. },
    word_count:      i64         = 0,
    char_count:      i64         = 0,
    link_count:      i64         = 0,
    link_word_count: i64         = 0,
    ctx:             NodeContext = NodeContext { .. },
    dom_depth:       i64         = 0,
    is_hidden:       bool        = false,
}

struct DatelineItem {
    elem_idx: i64  = 0,
    text:     Span = Span { .. },
}

root struct DomTree {
    pool:       u8[>..]          = [],
    nodes:      DomNode[>..]     = [],
    attrs:      DomAttr[>..]     = [],
    order:      i64[>..]         = [], // element node indices in preorder (len = max node_id)
    blocks:     AtomicBlock[>..] = [],
    datelines:  DatelineItem[>..] = [],
}

// --- Tag classification helpers ---------------------------------------------

fn is_void_tag(t: const u8[:]) -> bool {
    return t == "area" || t == "base" || t == "br" || t == "col" || t == "embed" ||
           t == "hr" || t == "img" || t == "input" || t == "link" || t == "meta" ||
           t == "param" || t == "source" || t == "track" || t == "wbr";
}

fn is_raw_text_tag(t: const u8[:]) -> bool {
    return t == "script" || t == "style";
}

fn is_non_visible_tag(t: const u8[:]) -> bool {
    return t == "head" || t == "script" || t == "style" || t == "noscript" ||
           t == "template" || t == "svg" || t == "canvas" || t == "iframe";
}

// Formally verified HTML heading level character predicate (`'1'..'6'`).
fn is_heading_digit(c: u8) -> bool
    ensures digit_1_to_6: result == (c >= '1' && c <= '6')
{
    return c >= '1' && c <= '6';
}

fn is_heading_tag(t: const u8[:]) -> bool {
    return t.len == 2 && t[0] == 'h' && is_heading_digit(t[1]);
}

fn is_code_tag(t: const u8[:]) -> bool {
    return t == "code" || t == "pre" || t == "kbd" || t == "samp";
}

fn is_atomic_stop_tag(t: const u8[:]) -> bool {
    return t == "pre" || is_heading_tag(t) || t == "figcaption";
}

fn is_layout_marker_tag(t: const u8[:]) -> bool {
    return t == "article" || t == "main" || t == "h1" || t == "nav";
}

fn is_block_tag(t: const u8[:]) -> bool {
    return t == "p" || t == "div" || t == "li" || t == "ul" || t == "ol" ||
           t == "article" || t == "section" || t == "main" || t == "aside" ||
           t == "nav" || t == "header" || t == "footer" || t == "blockquote" ||
           t == "pre" || t == "table" || t == "tr" || t == "td" || t == "th" ||
           t == "thead" || t == "tbody" || t == "tfoot" || t == "caption" ||
           t == "figure" || t == "figcaption" || t == "form" || t == "dl" ||
           t == "dt" || t == "dd" || t == "address" || t == "details" ||
           t == "summary" || t == "dialog" || t == "fieldset" || t == "hgroup" ||
           t == "hr" || t == "body" || is_heading_tag(t);
}

fn is_readable_para_block(t: const u8[:]) -> bool {
    return is_block_tag(t) && t != "body" && t != "li" && t != "tr" && t != "td" &&
           t != "th" && t != "thead" && t != "tbody" && t != "tfoot";
}

fn is_p_closing_tag(t: const u8[:]) -> bool {
    return is_block_tag(t) && t != "body" && t != "caption" && t != "summary" &&
           t != "tbody" && t != "td" && t != "tfoot" && t != "th" && t != "thead" && t != "tr";
}

fn is_p_scope_barrier(t: const u8[:]) -> bool {
    return t == "#document" || t == "html" || t == "body" || t == "template" || t == "button" ||
           t == "table" || t == "thead" || t == "tbody" || t == "tfoot" || t == "tr" || t == "td" || t == "th" || t == "caption" ||
           t == "article" || t == "section" || t == "div" || t == "li" || t == "blockquote" ||
           t == "aside" || t == "nav" || t == "header" || t == "footer" || t == "main" ||
           t == "form" || t == "figure" || t == "figcaption" || t == "details" || t == "dialog" ||
           t == "fieldset" || t == "dd" || t == "dt" || t == "dl" || t == "ol" || t == "ul" ||
           t == "pre" || t == "address" || t == "hgroup";
}

fn is_endtag_barrier(t: const u8[:]) -> bool {
    return t == "#document" || t == "html" || t == "body" || t == "table" ||
           t == "thead" || t == "tbody" || t == "tfoot" || t == "tr" || t == "td" || t == "th" || t == "template";
}

fn is_table_struct_tag(t: const u8[:]) -> bool {
    return t == "table" || t == "thead" || t == "tbody" || t == "tfoot" ||
           t == "tr" || t == "td" || t == "th" || t == "caption" || t == "colgroup";
}

// --- Attribute & NodeContext helpers ----------------------------------------

fn node_tag(tree: const DomTree&, idx: i64) -> const u8[:] {
    return pool_get(tree.pool[..], tree.nodes[idx].tag);
}

fn node_attr(tree: const DomTree&, idx: i64, name: const u8[:]) -> const u8[:], bool {
    let nd = tree.nodes[idx];
    for i in nd.attr_start..nd.attr_start + nd.attr_len {
        if pool_get(tree.pool[..], tree.attrs[i].name) == name {
            return pool_get(tree.pool[..], tree.attrs[i].value), true;
        }
    }
    return "", false;
}

fn node_attr_or(tree: const DomTree&, idx: i64, name: const u8[:]) -> const u8[:] {
    let v, ok = node_attr(tree, idx, name);
    return if ok { v } else { "" };
}

fn node_has_attr(tree: const DomTree&, idx: i64, name: const u8[:]) -> bool {
    let _, ok = node_attr(tree, idx, name);
    return ok;
}

fn is_sr_only_class(cls: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        let tok = cls[s..i];
        if tok.len >= 6 {
            if ascii_eq_icase(tok, "sr-only") || ascii_eq_icase(tok, "sr_only") || ascii_eq_icase(tok, "sronly") ||
               ascii_eq_icase(tok, "visually-hidden") || ascii_eq_icase(tok, "visually_hidden") || ascii_eq_icase(tok, "visuallyhidden") ||
               ascii_eq_icase(tok, "screen-reader-text") || ascii_eq_icase(tok, "screen-reader-only") ||
               ascii_eq_icase(tok, "a11y-hidden") || ascii_eq_icase(tok, "u-visually-hidden") || ascii_eq_icase(tok, "offscreen") {
                return true;
            }
        }
    }
    return false;
}

fn is_hidden_style(style: const u8[:]) -> bool {
    if style.len < 12 { return false; }
    var pos: i64 = 0;
    while pos < style.len {
        var end = find_bytes(style, ";", pos);
        if end < 0 { end = style.len; }
        let decl = trim_ws(style[pos..end]);
        let colon = find_bytes(decl, ":", 0);
        if colon > 0 {
            let prop = trim_ws(decl[..colon]);
            var val = trim_ws(decl[colon + 1..]);
            if ends_with(val, "!important") { val = trim_ws(val[..val.len - 10]); }
            if ascii_eq_icase(prop, "display") && ascii_eq_icase(val, "none") { return true; }
            if ascii_eq_icase(prop, "visibility") && ascii_eq_icase(val, "hidden") { return true; }
        }
        pos = end + 1;
    }
    return false;
}

fn extract_chrome_flags(norm: const u8[:], in_code: bool) -> u32 {
    if norm.len == 0 { return 0; }
    var out: u32 = 0;
    let skip_overlay = contains_word_icase(norm, "image overlay") || contains_word_icase(norm, "hero overlay");
    let skip_sidebar = contains_bytes(norm, "with sidebar") || contains_bytes(norm, "has sidebar") ||
                       contains_bytes(norm, "and sidebar") || contains_bytes(norm, "no sidebar") ||
                       contains_bytes(norm, "sidebar enabled") || contains_bytes(norm, "sidebar layout") ||
                       contains_bytes(norm, "sidebar wrapper") || contains_bytes(norm, "sidebar grid");
    var i: i64 = 0;
    while i < norm.len {
        while i < norm.len && norm[i] == ' ' { i += 1; }
        let s = i;
        while i < norm.len && norm[i] != ' ' { i += 1; }
        let tok = norm[s..i];
        if tok == "backdrop" { out |= CHROME_BACKDROP; }
        else if tok == "breadcrumb" || tok == "breadcrumbs" { out |= CHROME_BREADCRUMB; }
        else if (tok == "comment" || tok == "comments") && !in_code { out |= CHROME_COMMENT; }
        else if tok == "consent" { out |= CHROME_CONSENT; }
        else if tok == "cookie" || tok == "cookies" || tok == "cookiebanner" { out |= CHROME_COOKIE; }
        else if tok == "drawer" { out |= CHROME_DRAWER; }
        else if tok == "footer" { out |= CHROME_FOOTER; }
        else if tok == "lightbox" { out |= CHROME_LIGHTBOX; }
        else if tok == "menu" { out |= CHROME_MENU; }
        else if tok == "modal" { out |= CHROME_MODAL; }
        else if tok == "newsletter" { out |= CHROME_NEWSLETTER; }
        else if tok == "overlay" && !skip_overlay { out |= CHROME_OVERLAY; }
        else if tok == "pagination" { out |= CHROME_PAGINATION; }
        else if tok == "popup" { out |= CHROME_POPUP; }
        else if tok == "promo" { out |= CHROME_PROMO; }
        else if tok == "recommend" || tok == "recommendation" || tok == "recommendations" || tok == "recommended" { out |= CHROME_RECOMMEND; }
        else if tok == "related" { out |= CHROME_RELATED; }
        else if tok == "share" { out |= CHROME_SHARE; }
        else if tok == "sidebar" && !skip_sidebar { out |= CHROME_SIDEBAR; }
        else if tok == "social" { out |= CHROME_SOCIAL; }
        else if tok == "subscribe" { out |= CHROME_SUBSCRIBE; }
        else if tok == "toast" { out |= CHROME_TOAST; }
    }
    return out;
}

fn extract_ext_flags(norm: const u8[:]) -> u32 {
    if norm.len == 0 { return 0; }
    var out: u32 = 0;
    var i: i64 = 0;
    var prev_s: i64 = 0;
    var prev_e: i64 = 0;
    while i < norm.len {
        while i < norm.len && norm[i] == ' ' { i += 1; }
        let s = i;
        while i < norm.len && norm[i] != ' ' { i += 1; }
        let tok = norm[s..i];
        let prev = norm[prev_s..prev_e];
        if tok == "author" || tok == "authors" || tok == "contributor" || tok == "contributors" || tok == "writer" {
            out |= EXT_AUTHOR;
        }
        if tok == "byline" || (prev == "by" && tok == "line") { out |= EXT_BYLINE; }
        if tok == "date" || tok == "dateline" || tok == "timestamp" ||
           (prev == "posted" && tok == "on") || (prev == "last" && tok == "edited") {
            out |= EXT_DATE;
        }
        if (tok == "publish" || tok == "published" || tok == "publishing" || tok == "pubdate") && prev != "status" {
            out |= EXT_PUBLISH;
        }
        if (prev == "pub" && tok == "date") || (prev == "date" && tok == "published") { out |= EXT_PUBLISH; }
        if (tok == "time" || tok == "datetime") && prev != "read" && prev != "reading" { out |= EXT_TIME; }
        if tok == "headline" { out |= EXT_HEADLINE; }
        if tok == "title" { out |= EXT_TITLE; }
        if prev == "entry" && tok == "content" { out |= EXT_ENTRY_CONTENT; }
        if (prev == "post" || prev == "blog") && (tok == "content" || tok == "body") { out |= EXT_POST_CONTENT; }
        if tok == "prose" ||
           ((prev == "article" && (tok == "body" || tok == "content")) ||
            (prev == "story" && tok == "body") ||
            (prev == "main" && tok == "content") ||
            (prev == "markdown" && tok == "body")) {
            out |= EXT_ARTICLE_BODY;
        }
        prev_s = s;
        prev_e = i;
    }
    return out;
}

fn should_use_id_for_chrome(tag: const u8[:], raw_id: const u8[:]) -> bool {
    if raw_id.len == 0 || is_heading_tag(tag) || tag == "article" { return false; }
    if tag == "section" {
        var norm: u8[>..] = [];
        normalize_tokens_into(raw_id, norm);
        if norm.len == 0 { return false; }
        let wc = word_count(norm[..]);
        if wc >= 4 { return false; }
        if wc >= 3 && (contains_word_icase(norm[..], "the") || contains_word_icase(norm[..], "of") ||
                       contains_word_icase(norm[..], "in") || contains_word_icase(norm[..], "to") ||
                       contains_word_icase(norm[..], "and") || contains_word_icase(norm[..], "for")) {
            return false;
        }
    }
    return true;
}

fn compute_element_context(tree: const DomTree&, idx: i64, tag: const u8[:], parent_ctx: NodeContext,
                           ctx_norm: u8[>..]&, ctx_tmp: u8[>..]&) -> NodeContext {
    var ctx = parent_ctx;
    if tag == "nav" { ctx.flags |= CTX_IN_NAV; }
    else if tag == "footer" { ctx.flags |= CTX_IN_FOOTER; }
    else if tag == "aside" { ctx.flags |= CTX_IN_ASIDE; }
    else if tag == "header" { ctx.flags |= CTX_IN_HEADER; }
    else if tag == "main" { ctx.flags |= CTX_IN_MAIN; }
    else if tag == "article" { ctx.flags |= CTX_IN_ARTICLE; }
    else if tag == "form" { ctx.flags |= CTX_IN_FORM; }
    else if tag == "button" { ctx.flags |= CTX_IN_BUTTON; }
    if is_code_tag(tag) { ctx.flags |= CTX_IN_CODE; }
    if tag == "time" { ctx.ext |= EXT_TIME; }

    let nd = tree.nodes[idx];
    if nd.attr_len == 0 { return ctx; }

    // Single-pass scan over element attributes (avoids 10x repeated linear scans)
    var sp_role = Span { .. };
    var sp_cls = Span { .. };
    var sp_ah = Span { .. };
    var sp_style = Span { .. };
    var sp_id = Span { .. };
    var sp_testid = Span { .. };
    var sp_itemprop = Span { .. };
    var sp_rel = Span { .. };
    var sp_aria = Span { .. };
    var has_hidden_attr = false;
    for ai in nd.attr_start..nd.attr_start + nd.attr_len {
        let an = pool_get(tree.pool[..], tree.attrs[ai].name);
        let av = tree.attrs[ai].value;
        if an == "class" { if sp_cls.len == 0 { sp_cls = av; } }
        else if an == "id" { if sp_id.len == 0 { sp_id = av; } }
        else if an == "role" { if sp_role.len == 0 { sp_role = av; } }
        else if an == "hidden" { has_hidden_attr = true; }
        else if an == "aria-hidden" { if sp_ah.len == 0 { sp_ah = av; } }
        else if an == "style" { if sp_style.len == 0 { sp_style = av; } }
        else if an == "data-testid" { if sp_testid.len == 0 { sp_testid = av; } }
        else if an == "itemprop" { if sp_itemprop.len == 0 { sp_itemprop = av; } }
        else if an == "rel" { if sp_rel.len == 0 { sp_rel = av; } }
        else if an == "aria-label" { if sp_aria.len == 0 { sp_aria = av; } }
    }

    let role = trim_ws(pool_get(tree.pool[..], sp_role));
    if role.len > 0 {
        if ascii_eq_icase(role, "navigation") { ctx.flags |= CTX_IN_NAV; }
        else if ascii_eq_icase(role, "contentinfo") { ctx.flags |= CTX_IN_FOOTER; }
        else if ascii_eq_icase(role, "complementary") { ctx.flags |= CTX_IN_ASIDE; }
        else if ascii_eq_icase(role, "banner") { ctx.flags |= CTX_IN_HEADER; }
        else if ascii_eq_icase(role, "main") { ctx.flags |= CTX_IN_MAIN; }
        else if ascii_eq_icase(role, "article") { ctx.flags |= CTX_IN_ARTICLE; }
        else if ascii_eq_icase(role, "search") { ctx.flags |= CTX_IN_FORM; }
        else if ascii_eq_icase(role, "button") { ctx.flags |= CTX_IN_BUTTON; }
    }

    let cls = pool_get(tree.pool[..], sp_cls);
    if cls.len > 0 && is_sr_only_class(cls) { ctx.flags |= CTX_IS_SR_ONLY; }

    if !ctx_has(ctx, CTX_IS_HIDDEN) {
        if has_hidden_attr {
            ctx.flags |= CTX_IS_HIDDEN;
        } else {
            let ah = trim_ws(pool_get(tree.pool[..], sp_ah));
            if ah.len > 0 && ascii_eq_icase(ah, "true") {
                ctx.flags |= CTX_IS_HIDDEN;
            } else {
                let st = pool_get(tree.pool[..], sp_style);
                if st.len > 0 && is_hidden_style(st) { ctx.flags |= CTX_IS_HIDDEN; }
            }
        }
    }

    if tag != "#document" && tag != "html" && tag != "body" {
        let in_code = ctx_has(ctx, CTX_IN_CODE);
        if cls.len > 0 {
            normalize_tokens_into(cls, ctx_norm);
            ctx.chrome |= extract_chrome_flags(ctx_norm[..], in_code);
            ctx.ext |= extract_ext_flags(ctx_norm[..]);
        }
        let raw_id = pool_get(tree.pool[..], sp_id);
        let testid = pool_get(tree.pool[..], sp_testid);
        if raw_id.len > 0 || role.len > 0 || testid.len > 0 {
            ctx_tmp.clear();
            if raw_id.len > 0 && should_use_id_for_chrome(tag, raw_id) { ctx_tmp.append(raw_id); ctx_tmp.push(' '); }
            if role.len > 0 { ctx_tmp.append(role); ctx_tmp.push(' '); }
            if testid.len > 0 { ctx_tmp.append(testid); }
            if ctx_tmp.len > 0 {
                normalize_tokens_into(ctx_tmp[..], ctx_norm);
                ctx.chrome |= extract_chrome_flags(ctx_norm[..], in_code);
            }
        }
        let itemprop = pool_get(tree.pool[..], sp_itemprop);
        let rel = pool_get(tree.pool[..], sp_rel);
        let aria = pool_get(tree.pool[..], sp_aria);
        if raw_id.len > 0 || itemprop.len > 0 || rel.len > 0 || testid.len > 0 || aria.len > 0 {
            ctx_tmp.clear();
            if raw_id.len > 0 && !is_heading_tag(tag) && tag != "article" { ctx_tmp.append(raw_id); ctx_tmp.push(' '); }
            if itemprop.len > 0 { ctx_tmp.append(itemprop); ctx_tmp.push(' '); }
            if rel.len > 0 { ctx_tmp.append(rel); ctx_tmp.push(' '); }
            if testid.len > 0 { ctx_tmp.append(testid); ctx_tmp.push(' '); }
            if aria.len > 0 { ctx_tmp.append(aria); }
            if ctx_tmp.len > 0 {
                normalize_tokens_into(ctx_tmp[..], ctx_norm);
                ctx.ext |= extract_ext_flags(ctx_norm[..]);
            }
        }
    }
    return ctx;
}

// --- Streaming HTML5-aware DOM parser ---------------------------------------

fn dom_append_child(tree: DomTree&, parent_idx: i64, child_idx: i64) {
    let last = tree.nodes[parent_idx].last_child;
    if last < 0 {
        tree.nodes[parent_idx].first_child = child_idx;
    } else {
        tree.nodes[last].next_sibling = child_idx;
    }
    tree.nodes[parent_idx].last_child = child_idx;
}

fn close_in_scope(tree: const DomTree&, stack: i64[>..]&, target_kind: i32) {
    // target_kind: 1=p, 2=li, 3=dt/dd, 4=tr, 5=td/th, 6=tsection, 7=option, 8=optgroup, 9=head
    var i = stack.len - 1;
    while i >= 1 {
        let t = node_tag(tree, stack[i]);
        var hit = false;
        var barrier = false;
        if target_kind == 1 { hit = t == "p"; barrier = is_p_scope_barrier(t); }
        else if target_kind == 2 { hit = t == "li"; barrier = t == "#document" || t == "html" || t == "body" || t == "ul" || t == "ol" || t == "menu" || t == "dir" || t == "table" || t == "td" || t == "th" || t == "template"; }
        else if target_kind == 3 { hit = t == "dt" || t == "dd"; barrier = t == "#document" || t == "html" || t == "body" || t == "dl" || t == "table" || t == "td" || t == "th" || t == "template"; }
        else if target_kind == 4 { hit = t == "tr"; barrier = t == "#document" || t == "html" || t == "body" || t == "table" || t == "thead" || t == "tbody" || t == "tfoot" || t == "template"; }
        else if target_kind == 5 { hit = t == "td" || t == "th"; barrier = t == "#document" || t == "html" || t == "body" || t == "tr" || t == "table" || t == "thead" || t == "tbody" || t == "tfoot" || t == "template"; }
        else if target_kind == 6 { hit = t == "thead" || t == "tbody" || t == "tfoot"; barrier = t == "#document" || t == "html" || t == "body" || t == "table" || t == "template"; }
        else if target_kind == 7 { hit = t == "option"; barrier = t == "#document" || t == "html" || t == "body" || t == "select" || t == "optgroup" || t == "datalist" || t == "template"; }
        else if target_kind == 8 { hit = t == "option" || t == "optgroup"; barrier = t == "#document" || t == "html" || t == "body" || t == "select" || t == "template"; }
        else if target_kind == 9 { hit = t == "head"; barrier = t == "#document" || t == "html"; }
        if hit {
            stack.resize(i);
            return;
        }
        if barrier { return; }
        i -= 1;
    }
}

fn dom_push_text_bytes(tree: DomTree&, parent_idx: i64, bytes: const u8[:]) {
    if bytes.len == 0 { return; }
    // Coalesce adjacent text nodes under the same parent (HTML5 DOM invariant)
    let lc = tree.nodes[parent_idx].last_child;
    if lc >= 0 && tree.nodes[lc].is_text {
        let prev_sp = tree.nodes[lc].tag;
        if prev_sp.start + prev_sp.len == tree.pool.len {
            tree.pool.append(bytes);
            tree.nodes[lc].tag.len += bytes.len;
        } else {
            let new_start = tree.pool.len;
            var k = prev_sp.start;
            let prev_end = prev_sp.start + prev_sp.len;
            while k < prev_end {
                tree.pool.push(tree.pool[k]);
                k += 1;
            }
            tree.pool.append(bytes);
            tree.nodes[lc].tag = Span { start: new_start, len: prev_sp.len + bytes.len };
        }
        return;
    }
    let sp = pool_push(tree.pool, bytes);
    let idx = tree.nodes.len;
    tree.nodes.push(DomNode {
        is_text: true,
        tag: sp,
        parent: parent_idx,
        depth: tree.nodes[parent_idx].depth + 1,
        node_id: -1,
        stop: -1,
        ctx: tree.nodes[parent_idx].ctx,
        ..
    });
    dom_append_child(tree, parent_idx, idx);
}

fn dom_push_text(tree: DomTree&, ent: const EntityTable&, parent_idx: i64, raw: const u8[:],
                 decode: bool, txt_buf: u8[>..]&) {
    if raw.len == 0 { return; }
    if !decode || find_bytes(raw, "&", 0) < 0 {
        dom_push_text_bytes(tree, parent_idx, raw);
        return;
    }
    txt_buf.clear();
    decode_html_entities(ent, raw, txt_buf, false);
    dom_push_text_bytes(tree, parent_idx, txt_buf[..]);
}

fn parse_html(html: const u8[:], ent: const EntityTable&, tree: DomTree&) {
    tree.pool.clear();
    tree.nodes.clear();
    tree.attrs.clear();
    tree.order.clear();
    tree.blocks.clear();
    tree.datelines.clear();

    let doc_tag = pool_push(tree.pool, "#document");
    tree.nodes.push(DomNode {
        is_text: false,
        tag: doc_tag,
        parent: -1,
        depth: 0,
        node_id: 0,
        stop: 0,
        ..
    });

    var stack: i64[>..] = [];
    stack.push(0);

    var tag_buf: u8[>..] = [];
    var k_buf: u8[>..] = [];
    var v_buf: u8[>..] = [];
    var txt_buf: u8[>..] = [];
    var ctx_norm: u8[>..] = [];
    var ctx_tmp: u8[>..] = [];
    var i: i64 = 0;
    let n = html.len;

    while i < n {
        let lt = find_bytes(html, "<", i);
        if lt < 0 {
            dom_push_text(tree, ent, stack[stack.len - 1], html[i..], true, txt_buf);
            break;
        }
        if lt > i {
            dom_push_text(tree, ent, stack[stack.len - 1], html[i..lt], true, txt_buf);
        }
        if lt + 1 >= n {
            dom_push_text(tree, ent, stack[stack.len - 1], "<", false, txt_buf);
            break;
        }

        let next = html[lt + 1];
        // Comments / Doctype / CDATA
        if next == '!' {
            if lt + 3 < n && html[lt + 2] == '-' && html[lt + 3] == '-' {
                let end_c = find_bytes(html, "-->", lt + 4);
                i = if end_c >= 0 { end_c + 3 } else { n };
            } else if lt + 8 < n && starts_with_icase(html[lt + 2..], "[CDATA[") {
                let end_cd = find_bytes(html, "]]>", lt + 9);
                if end_cd >= 0 {
                    dom_push_text(tree, ent, stack[stack.len - 1], html[lt + 9..end_cd], false, txt_buf);
                    i = end_cd + 3;
                } else {
                    i = n;
                }
            } else {
                let gt = find_bytes(html, ">", lt + 2);
                i = if gt >= 0 { gt + 1 } else { n };
            }
            continue;
        }
        if next == '?' {
            let gt = find_bytes(html, ">", lt + 2);
            i = if gt >= 0 { gt + 1 } else { n };
            continue;
        }

        let is_close = next == '/';
        var p = if is_close { lt + 2 } else { lt + 1 };
        if p >= n || !is_ascii_alpha(html[p]) {
            dom_push_text(tree, ent, stack[stack.len - 1], "<", false, txt_buf);
            i = lt + 1;
            continue;
        }
        let tstart = p;
        while p < n && !is_ascii_ws(html[p]) && html[p] != '/' && html[p] != '>' { p += 1; }
        lower_into(html[tstart..p], tag_buf);

        if is_close {
            let gt = find_bytes(html, ">", p);
            if gt < 0 { i = n; break; }
            let tag = tag_buf[..];
            if !is_void_tag(tag) {
                let is_root_or_tbl = is_endtag_barrier(tag) || is_table_struct_tag(tag);
                var si = stack.len - 1;
                while si >= 1 {
                    let cur_tag = node_tag(tree, stack[si]);
                    if cur_tag == tag {
                        stack.resize(si);
                        break;
                    }
                    if !is_root_or_tbl && is_endtag_barrier(cur_tag) { break; }
                    if (cur_tag == "html" || cur_tag == "body") && tag != "html" && tag != "body" { break; }
                    si -= 1;
                }
            }
            i = gt + 1;
            continue;
        }

        // Single-pass HTML5 attribute parser (only enters quote mode right after `=`)
        let attr_start = tree.attrs.len;
        var a = p;
        while a < n && html[a] != '>' {
            while a < n && (is_ascii_ws(html[a]) || html[a] == '/') { a += 1; }
            if a >= n || html[a] == '>' { break; }
            let ks = a;
            while a < n && !is_ascii_ws(html[a]) && html[a] != '=' && html[a] != '/' && html[a] != '>' { a += 1; }
            if a == ks { a += 1; continue; }
            lower_into(html[ks..a], k_buf);
            while a < n && is_ascii_ws(html[a]) { a += 1; }
            v_buf.clear();
            if a < n && html[a] == '=' {
                a += 1;
                while a < n && is_ascii_ws(html[a]) { a += 1; }
                if a < n && (html[a] == '"' || html[a] == '\'') {
                    let qt = html[a];
                    a += 1;
                    let vs = a;
                    while a < n && html[a] != qt { a += 1; }
                    decode_html_entities(ent, html[vs..a], v_buf, true);
                    if a < n { a += 1; }
                } else {
                    let vs = a;
                    while a < n && !is_ascii_ws(html[a]) && html[a] != '>' { a += 1; }
                    decode_html_entities(ent, html[vs..a], v_buf, true);
                }
            }
            let ksp = pool_push(tree.pool, k_buf[..]);
            let vsp = pool_push(tree.pool, v_buf[..]);
            tree.attrs.push(DomAttr { name: ksp, value: vsp });
        }
        if a >= n {
            tree.attrs.resize(attr_start);
            i = n;
            break;
        }
        let gt = a;
        let tag_end = gt + 1;
        let attr_len = tree.attrs.len - attr_start;

        // Implied closing tags per HTML5
        let tag = tag_buf[..];
        if is_p_closing_tag(tag) { close_in_scope(tree, stack, 1); }
        if tag == "li" { close_in_scope(tree, stack, 2); }
        else if tag == "dt" || tag == "dd" { close_in_scope(tree, stack, 3); }
        else if tag == "tr" { close_in_scope(tree, stack, 4); }
        else if tag == "td" || tag == "th" { close_in_scope(tree, stack, 5); }
        else if tag == "thead" || tag == "tbody" || tag == "tfoot" { close_in_scope(tree, stack, 6); }
        else if tag == "option" { close_in_scope(tree, stack, 7); }
        else if tag == "optgroup" { close_in_scope(tree, stack, 8); }
        else if tag == "body" { close_in_scope(tree, stack, 9); }

        let parent_idx = stack[stack.len - 1];

        let nid = tree.order.len + 1;
        let tsp = pool_push(tree.pool, tag);
        let idx = tree.nodes.len;
        tree.nodes.push(DomNode {
            is_text: false,
            tag: tsp,
            parent: parent_idx,
            attr_start: attr_start,
            attr_len: attr_len,
            depth: tree.nodes[parent_idx].depth + 1,
            node_id: nid,
            stop: nid,
            ..
        });
        tree.nodes[idx].ctx = compute_element_context(tree, idx, tag, tree.nodes[parent_idx].ctx, ctx_norm, ctx_tmp);
        dom_append_child(tree, parent_idx, idx);
        tree.order.push(idx);

        // Raw text tags (<script>, <style>, <title>, <textarea>)
        if is_raw_text_tag(tag) || tag == "title" || tag == "textarea" {
            let close_pat = if tag == "script" { "</script>" }
                            else if tag == "style" { "</style>" }
                            else if tag == "textarea" { "</textarea>" }
                            else { "</title>" };
            let end_raw = find_bytes_icase(html, close_pat, tag_end);
            let raw_end = if end_raw >= 0 { end_raw } else { n };
            if raw_end > tag_end {
                dom_push_text(tree, ent, idx, html[tag_end..raw_end], tag == "title" || tag == "textarea", txt_buf);
            }
            i = if end_raw >= 0 { end_raw + close_pat.len } else { n };
            continue;
        }

        let self_closing = gt > p && html[gt - 1] == '/';
        var in_foreign = false;
        if self_closing {
            var fi = stack.len - 1;
            while fi >= 1 {
                let ft = node_tag(tree, stack[fi]);
                if ft == "svg" || ft == "math" { in_foreign = true; break; }
                fi -= 1;
            }
        }
        if !is_void_tag(tag) && !(self_closing && (in_foreign || tag == "svg" || tag == "math" || tag == "path" || tag == "rect" || tag == "circle" || tag == "line" || tag == "polygon" || tag == "use" || tag == "ellipse" || tag == "polyline" || tag == "mrow")) {
            stack.push(idx);
        }
        i = tag_end;
    }

    // Close contiguous subtree `stop` ranges in one backward pass (matches V2Node!)
    var oi = tree.order.len - 1;
    while oi >= 0 {
        let ni = tree.order[oi];
        let p_idx = tree.nodes[ni].parent;
        if p_idx >= 0 && tree.nodes[ni].stop > tree.nodes[p_idx].stop {
            tree.nodes[p_idx].stop = tree.nodes[ni].stop;
        }
        oi -= 1;
    }
}

// --- Tree query helpers -----------------------------------------------------

fn dom_find_first(tree: const DomTree&, root_idx: i64, tag: const u8[:]) -> i64 {
    if root_idx == 0 {
        for ni in tree.order {
            if node_tag(tree, ni) == tag { return ni; }
        }
        return -1;
    }
    let start_id = tree.nodes[root_idx].node_id;
    let stop_id = tree.nodes[root_idx].stop;
    if start_id <= 0 { return -1; }
    var k = start_id - 1;
    while k < stop_id && k < tree.order.len {
        let ni = tree.order[k];
        if node_tag(tree, ni) == tag { return ni; }
        k += 1;
    }
    return -1;
}

fn dom_has_ancestor_tag(tree: const DomTree&, idx: i64, tag: const u8[:]) -> bool {
    var cur = tree.nodes[idx].parent;
    while cur > 0 {
        if node_tag(tree, cur) == tag { return true; }
        cur = tree.nodes[cur].parent;
    }
    return false;
}

fn dom_is_descendant(tree: const DomTree&, anc_idx: i64, node_idx: i64) -> bool {
    let nid = tree.nodes[node_idx].node_id;
    return nid >= tree.nodes[anc_idx].node_id && nid <= tree.nodes[anc_idx].stop;
}

// --- Text serialization (raw_text, spaced_text, readable_text) --------------

fn is_no_space_before(c: u8) -> bool {
    return c == ',' || c == '.' || c == ';' || c == ':' || c == '!' || c == '?' || c == ')' || c == ']' || c == '}';
}

fn is_no_space_after(c: u8) -> bool {
    return c == '(' || c == '[' || c == '{';
}

recursive fn dom_raw_text_walk(tree: const DomTree&, idx: i64, out: u8[>..]&, depth: i64) {
    if depth > 128 { return; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            out.append(node_tag(tree, ch));
        } else {
            let ct = node_tag(tree, ch);
            if ct == "br" { out.push('\n'); }
            else if !is_non_visible_tag(ct) { dom_raw_text_walk(tree, ch, out, depth + 1); }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn dom_raw_text(tree: const DomTree&, idx: i64, out: u8[>..]&) {
    out.clear();
    dom_raw_text_walk(tree, idx, out, 0);
}

fn append_spaced_chunk(out: u8[>..]&, raw: const u8[:]) {
    if raw.len == 0 { return; }
    var col: u8[>..] = [];
    collapse_ws_into(raw, col);
    if col.len == 0 { return; }
    if out.len == 0 {
        let st = trim_ws(col[..]);
        if st.len > 0 { out.append(st); }
        else if col[0] == ' ' && col.len > 1 { out.append(col[1..]); }
        return;
    }
    let prev_last = out[out.len - 1];
    if prev_last == ' ' || col[0] == ' ' {
        if prev_last == ' ' && col[0] == ' ' {
            if col.len > 1 { out.append(col[1..]); }
        } else {
            out.append(col[..]);
        }
    } else {
        if !is_no_space_before(col[0]) && !is_no_space_after(prev_last) {
            out.push(' ');
        }
        out.append(col[..]);
    }
}

recursive fn dom_spaced_walk(tree: const DomTree&, idx: i64, out: u8[>..]&, depth: i64) {
    if depth > 128 { return; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            append_spaced_chunk(out, node_tag(tree, ch));
        } else {
            let ct = node_tag(tree, ch);
            if !is_non_visible_tag(ct) {
                if ct == "br" { append_spaced_chunk(out, " "); }
                else { dom_spaced_walk(tree, ch, out, depth + 1); }
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn dom_spaced_text(tree: const DomTree&, idx: i64, out: u8[>..]&) {
    out.clear();
    if is_raw_text_tag(node_tag(tree, idx)) {
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            if tree.nodes[ch].is_text { out.append(node_tag(tree, ch)); }
            ch = tree.nodes[ch].next_sibling;
        }
        let tr = trim_ws(out[..]);
        if tr.len < out.len {
            var tmp: u8[>..] = [];
            tmp.append(tr);
            out.clear();
            out.append(tmp[..]);
        }
        return;
    }
    dom_spaced_walk(tree, idx, out, 0);
    while out.len > 0 && out[out.len - 1] == ' ' { out.pop(); }
}

recursive fn extract_pre_walk(tree: const DomTree&, idx: i64, out: u8[>..]&, depth: i64) {
    if depth > 128 { return; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            out.append(node_tag(tree, ch));
        } else {
            let ct = node_tag(tree, ch);
            if is_non_visible_tag(ct) { ch = tree.nodes[ch].next_sibling; continue; }
            if ct == "br" { out.push('\n'); ch = tree.nodes[ch].next_sibling; continue; }
            let is_line = ct == "div" || ct == "p" || ct == "li" || ct == "tr";
            let before = out.len;
            extract_pre_walk(tree, ch, out, depth + 1);
            if is_line && out.len > before && out[out.len - 1] != '\n' { out.push('\n'); }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn dom_pre_text(tree: const DomTree&, idx: i64, out: u8[>..]&) {
    var raw: u8[>..] = [];
    extract_pre_walk(tree, idx, raw, 0);
    // Normalize CRLF/CR to LF and trim leading/trailing blank lines
    var norm: u8[>..] = [];
    var i: i64 = 0;
    while i < raw.len {
        if raw[i] == '\r' {
            norm.push('\n');
            if i + 1 < raw.len && raw[i + 1] == '\n' { i += 2; } else { i += 1; }
        } else {
            norm.push(raw[i]);
            i += 1;
        }
    }
    // Find first non-blank line start and last non-blank line end
    var lo: i64 = 0;
    while lo < norm.len {
        var nl = find_bytes(norm[..], "\n", lo);
        let lend = if nl < 0 { norm.len } else { nl };
        if !is_blank(norm[lo..lend]) { break; }
        lo = if nl < 0 { norm.len } else { nl + 1 };
    }
    var hi: i64 = norm.len;
    while hi > lo {
        var prev_nl: i64 = hi - 1;
        while prev_nl >= lo && norm[prev_nl] != '\n' { prev_nl -= 1; }
        let lstart = if prev_nl < lo { lo } else { prev_nl + 1 };
        if !is_blank(norm[lstart..hi]) { break; }
        hi = if prev_nl < lo { lo } else { prev_nl };
    }
    out.clear();
    if hi > lo { out.append(norm[lo..hi]); }
}

recursive fn collect_direct_rows(tree: const DomTree&, idx: i64, rows: i64[>..]&, depth: i64) {
    if depth > 32 { return; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text {
            let ct = node_tag(tree, ch);
            if ct == "tr" { rows.push(ch); }
            else if ct == "thead" || ct == "tbody" || ct == "tfoot" {
                collect_direct_rows(tree, ch, rows, depth + 1);
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn collect_direct_cells(tree: const DomTree&, row_idx: i64, cells: i64[>..]&) {
    cells.clear();
    var ch = tree.nodes[row_idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text {
            let ct = node_tag(tree, ch);
            if ct == "td" || ct == "th" { cells.push(ch); }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn dom_table_readable(tree: const DomTree&, tbl_idx: i64, out: u8[>..]&) {
    out.clear();
    var rows: i64[>..] = [];
    collect_direct_rows(tree, tbl_idx, rows, 0);
    if rows.len == 0 {
        dom_spaced_text(tree, tbl_idx, out);
        return;
    }
    // Check caption
    var cap: u8[>..] = [];
    var ch = tree.nodes[tbl_idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && node_tag(tree, ch) == "caption" {
            dom_spaced_text(tree, ch, cap);
            break;
        }
        ch = tree.nodes[ch].next_sibling;
    }
    if cap.len > 0 { out.append(cap[..]); }
    var cells: i64[>..] = [];
    var cell_txt: u8[>..] = [];
    var row_line: u8[>..] = [];
    var emitted_rows: i64 = 0;
    for r in rows {
        collect_direct_cells(tree, r, cells);
        row_line.clear();
        for ci in cells {
            dom_spaced_text(tree, ci, cell_txt);
            if cell_txt.len > 0 {
                if row_line.len > 0 { row_line.append(" | "); }
                row_line.append(cell_txt[..]);
            }
        }
        if row_line.len > 0 {
            if emitted_rows == 0 && cap.len > 0 { out.append("\n\n"); }
            else if emitted_rows > 0 { out.push('\n'); }
            out.append(row_line[..]);
            emitted_rows += 1;
        }
    }
}

fn normalize_readable_newlines(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    // Strip spaces/tabs around '\n', collapse 3+ '\n' to '\n\n', trim outer ws
    var i: i64 = 0;
    var nl_run: i64 = 0;
    while i < raw.len {
        if raw[i] == '\n' {
            while out.len > 0 && (out[out.len - 1] == ' ' || out[out.len - 1] == '\t') { out.pop(); }
            nl_run += 1;
            if nl_run <= 2 && out.len > 0 { out.push('\n'); }
            i += 1;
            while i < raw.len && (raw[i] == ' ' || raw[i] == '\t') { i += 1; }
        } else {
            nl_run = 0;
            out.push(raw[i]);
            i += 1;
        }
    }
    while out.len > 0 && is_ascii_ws(out[out.len - 1]) { out.pop(); }
    var lo: i64 = 0;
    while lo < out.len && is_ascii_ws(out[lo]) { lo += 1; }
    if lo > 0 {
        var tmp: u8[>..] = [];
        tmp.append(out[lo..]);
        out.clear();
        out.append(tmp[..]);
    }
}

fn append_readable_inline(out: u8[>..]&, raw: const u8[:], after_el: bool, col: u8[>..]&) {
    collapse_ws_into(raw, col);
    if col.len == 0 { return; }
    if out.len == 0 {
        let st = if col[0] == ' ' { col[1..] } else { col[..] };
        if st.len > 0 { out.append(st); }
        return;
    }
    let last = out[out.len - 1];
    if last == '\n' || last == ' ' {
        if col[0] == ' ' {
            if col.len > 1 { out.append(col[1..]); }
        } else {
            out.append(col[..]);
        }
        return;
    }
    if col[0] == ' ' {
        out.append(col[..]);
        return;
    }
    if after_el && !is_no_space_before(col[0]) && !is_no_space_after(last) {
        out.push(' ');
    }
    out.append(col[..]);
}

recursive fn first_visible_byte(tree: const DomTree&, idx: i64, depth: i64) -> u8 {
    if depth > 64 { return 0; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            let t = trim_ws(node_tag(tree, ch));
            if t.len > 0 { return t[0]; }
        } else {
            let ct = node_tag(tree, ch);
            if !is_non_visible_tag(ct) && ct != "br" {
                let b = first_visible_byte(tree, ch, depth + 1);
                if b != 0 { return b; }
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
    return 0;
}

recursive fn readable_walk(tree: const DomTree&, idx: i64, prose_only: bool, in_code: bool,
                         out: u8[>..]&, col: u8[>..]&, depth: i64) {
    if depth > 128 { return; }
    var prev_el = false;
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            let txt = node_tag(tree, ch);
            if txt.len == 0 { ch = tree.nodes[ch].next_sibling; continue; }
            if is_blank(txt) {
                if out.len > 0 && out[out.len - 1] != ' ' && out[out.len - 1] != '\n' { out.push(' '); }
                prev_el = false;
            } else {
                append_readable_inline(out, txt, false, col);
                prev_el = false;
            }
        } else {
            let ct = node_tag(tree, ch);
            if is_non_visible_tag(ct) { ch = tree.nodes[ch].next_sibling; continue; }
            if ct == "br" {
                out.push('\n');
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if prose_only && (ct == "pre" || ct == "table") {
                out.append("\n\n");
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if ct == "pre" {
                var ptxt: u8[>..] = [];
                dom_pre_text(tree, ch, ptxt);
                if ptxt.len > 0 { out.append("\n\n"); out.append(ptxt[..]); out.append("\n\n"); }
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if ct == "table" {
                var ttxt: u8[>..] = [];
                dom_table_readable(tree, ch, ttxt);
                if ttxt.len > 0 { out.append("\n\n"); out.append(ttxt[..]); out.append("\n\n"); }
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if ct == "li" {
                if out.len > 0 && out[out.len - 1] != '\n' { out.push('\n'); }
                readable_walk(tree, ch, prose_only, in_code, out, col, depth + 1);
                if out.len > 0 && out[out.len - 1] != '\n' { out.push('\n'); }
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if is_readable_para_block(ct) {
                out.append("\n\n");
                readable_walk(tree, ch, prose_only, in_code, out, col, depth + 1);
                out.append("\n\n");
                prev_el = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            let child_code = in_code || is_code_tag(ct);
            let before = out.len;
            if prev_el && !child_code && out.len > 0 && out[out.len - 1] != ' ' && out[out.len - 1] != '\n' {
                let fb = first_visible_byte(tree, ch, 0);
                if fb != 0 && !is_no_space_before(fb) && !is_no_space_after(out[out.len - 1]) {
                    out.push(' ');
                }
            }
            readable_walk(tree, ch, prose_only, child_code, out, col, depth + 1);
            if out.len > before { prev_el = true; }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn dom_readable_text(tree: const DomTree&, idx: i64, out: u8[>..]&, prose_only: bool = false) {
    out.clear();
    let tag = node_tag(tree, idx);
    if tag == "pre" { dom_pre_text(tree, idx, out); return; }
    if tag == "table" { dom_table_readable(tree, idx, out); return; }
    var raw: u8[>..] = [];
    var col: u8[>..] = [];
    readable_walk(tree, idx, prose_only, is_code_tag(tag), raw, col, 0);
    normalize_readable_newlines(raw[..], out);
}

// --- AtomicBlock partitioner ------------------------------------------------

recursive fn count_links_walk(tree: const DomTree&, idx: i64, inside_a: bool,
                              link_count: i64&, link_words: i64&, depth: i64) {
    if depth > 128 || tree.nodes[idx].is_text { return; }
    let tag = node_tag(tree, idx);
    if is_non_visible_tag(tag) { return; }
    if tag == "a" {
        link_count += 1;
        if !inside_a {
            var tmp: u8[>..] = [];
            dom_spaced_text(tree, idx, tmp);
            if tmp.len > 0 { link_words += word_count(tmp[..]); }
        }
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text { count_links_walk(tree, ch, true, link_count, link_words, depth + 1); }
            ch = tree.nodes[ch].next_sibling;
        }
        return;
    }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text { count_links_walk(tree, ch, inside_a, link_count, link_words, depth + 1); }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn count_links_for_items(tree: const DomTree&, primary_idx: i64, items: const i64[:], total_words: i64) -> i64, i64 {
    let in_link_anc = dom_has_ancestor_tag(tree, primary_idx, "a") || node_tag(tree, primary_idx) == "a";
    var lc: i64 = 0;
    var lw: i64 = 0;
    for it in items {
        if !tree.nodes[it].is_text {
            count_links_walk(tree, it, in_link_anc, lc, lw, 0);
        }
    }
    if in_link_anc {
        if lc < 1 { lc = 1; }
        lw = total_words;
    } else if lw > total_words {
        lw = total_words;
    }
    return lc, lw;
}

recursive fn collect_leaf_ctx(tree: const DomTree&, idx: i64, first_set: bool&, acc: NodeContext&, depth: i64) {
    if depth > 128 { return; }
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if tree.nodes[ch].is_text {
            if !is_blank(node_tag(tree, ch)) {
                let c = tree.nodes[idx].ctx;
                if !first_set { acc = c; first_set = true; }
                else {
                    acc.flags &= c.flags;
                    acc.chrome &= c.chrome;
                    acc.ext &= c.ext;
                }
            }
        } else if !is_non_visible_tag(node_tag(tree, ch)) {
            collect_leaf_ctx(tree, ch, first_set, acc, depth + 1);
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

fn effective_block_ctx(tree: const DomTree&, primary_idx: i64, items: const i64[:]) -> NodeContext {
    var first_set = false;
    var acc = tree.nodes[primary_idx].ctx;
    for it in items {
        if tree.nodes[it].is_text {
            if !is_blank(node_tag(tree, it)) {
                let c = tree.nodes[primary_idx].ctx;
                if !first_set { acc = c; first_set = true; }
                else {
                    acc.flags &= c.flags;
                    acc.chrome &= c.chrome;
                    acc.ext &= c.ext;
                }
            }
        } else if !is_non_visible_tag(node_tag(tree, it)) {
            collect_leaf_ctx(tree, it, first_set, acc, 0);
        }
    }
    return acc;
}

fn emit_block(tree: DomTree&, elem_idx: i64, items: const i64[:], tag_override: const u8[:], clean_txt: const u8[:]) {
    if clean_txt.len == 0 { return; }
    let words = word_count(clean_txt);
    let lc, lw = count_links_for_items(tree, elem_idx, items, words);
    let ctx = effective_block_ctx(tree, elem_idx, items);
    let tag_sp = pool_push(tree.pool, tag_override);
    let txt_sp = pool_push(tree.pool, clean_txt);
    let bid = tree.blocks.len;
    tree.blocks.push(AtomicBlock {
        block_id: bid,
        elem_idx: elem_idx,
        tag: tag_sp,
        text: txt_sp,
        word_count: words,
        char_count: js_str_len(clean_txt),
        link_count: lc,
        link_word_count: lw,
        ctx: ctx,
        dom_depth: tree.nodes[elem_idx].depth,
        is_hidden: ctx_has(ctx, CTX_IS_HIDDEN),
    });
}

fn format_inline_run(tree: const DomTree&, items: const i64[:], out: u8[>..]&) {
    var raw: u8[>..] = [];
    var col: u8[>..] = [];
    var sub: u8[>..] = [];
    var prev_el = false;
    for it in items {
        if tree.nodes[it].is_text {
            let txt = node_tag(tree, it);
            if is_blank(txt) {
                if raw.len > 0 && raw[raw.len - 1] != ' ' && raw[raw.len - 1] != '\n' { raw.push(' '); }
                prev_el = false;
            } else {
                append_readable_inline(raw, txt, false, col);
                prev_el = false;
            }
        } else {
            let ct = node_tag(tree, it);
            if is_non_visible_tag(ct) { continue; }
            if ct == "br" { raw.push('\n'); prev_el = false; continue; }
            dom_readable_text(tree, it, sub, false);
            if sub.len == 0 { continue; }
            if prev_el && raw.len > 0 && raw[raw.len - 1] != ' ' && raw[raw.len - 1] != '\n' {
                if !is_no_space_before(sub[0]) && !is_no_space_after(raw[raw.len - 1]) { raw.push(' '); }
            }
            raw.append(sub[..]);
            prev_el = true;
        }
    }
    normalize_readable_newlines(raw[..], out);
}

fn flush_inline_pending(tree: DomTree&, container_idx: i64, pending: i64[>..]&, prose: bool) {
    if pending.len == 0 { return; }
    var filt: i64[>..] = [];
    for it in pending {
        if !tree.nodes[it].is_text && is_non_visible_tag(node_tag(tree, it)) { continue; }
        filt.push(it);
    }
    pending.clear();
    var lo: i64 = 0;
    var hi = filt.len;
    while lo < hi && tree.nodes[filt[lo]].is_text && is_blank(node_tag(tree, filt[lo])) { lo += 1; }
    while hi > lo && tree.nodes[filt[hi - 1]].is_text && is_blank(node_tag(tree, filt[hi - 1])) { hi -= 1; }
    if lo >= hi { return; }
    let trimmed = filt[lo..hi];
    var clean: u8[>..] = [];
    format_inline_run(tree, trimmed, clean);
    if clean.len == 0 { return; }
    let primary = if trimmed.len == 1 && !tree.nodes[trimmed[0]].is_text { trimmed[0] } else { container_idx };
    if prose {
        let my = is_month_year_only(clean[..]);
        if my.ok {
            let sp = pool_push(tree.pool, clean[..]);
            tree.datelines.push(DatelineItem { elem_idx: primary, text: sp });
            return;
        }
    }
    let tag_s = if prose { "p" } else { "#inline" };
    emit_block(tree, primary, trimmed, tag_s, clean[..]);
}

fn count_long_paras(text: const u8[:]) -> i64 {
    var cnt: i64 = 0;
    var pos: i64 = 0;
    while pos < text.len {
        var sep = find_bytes(text, "\n\n", pos);
        let end = if sep < 0 { text.len } else { sep };
        if js_str_len(text[pos..end]) >= 100 { cnt += 1; }
        pos = if sep < 0 { text.len } else { sep + 2 };
    }
    return cnt;
}

recursive fn extract_blocks_walk(tree: DomTree&, idx: i64, prose_in: bool, pending: i64[>..]&, depth: i64) {
    if depth > 128 { return; }
    var prose = prose_in;
    let tag_sp = tree.nodes[idx].tag;
    let tag = pool_get(tree.pool[..], tag_sp);
    if tag == "td" && tree.nodes[idx].parent >= 0 && tree.nodes[tree.nodes[idx].parent].is_prose_row {
        var st: u8[>..] = [];
        dom_spaced_text(tree, idx, st);
        let words = word_count(st[..]);
        var one: i64[1] = [idx];
        let _, lw = count_links_for_items(tree, idx, one[..], words);
        if words > 0 && lw >= words { return; }
        prose = true;
    }
    if tag != "#document" && is_non_visible_tag(tag) { return; }
    if is_atomic_stop_tag(tag) {
        var clean: u8[>..] = [];
        dom_readable_text(tree, idx, clean, false);
        var one: i64[1] = [idx];
        let tag_copy = pool_get(tree.pool[..], tag_sp);
        var tbuf: u8[>..] = [];
        tbuf.append(tag_copy);
        emit_block(tree, idx, one[..], tbuf[..], clean[..]);
        return;
    }
    if tag == "table" && !tree.nodes[idx].is_layout {
        if prose && dom_find_first(tree, idx, "a") >= 0 && dom_find_first(tree, idx, "img") >= 0 {
            var rows: i64[>..] = [];
            collect_direct_rows(tree, idx, rows, 0);
            if rows.len == 1 {
                var st: u8[>..] = [];
                dom_spaced_text(tree, idx, st);
                if js_str_len(st[..]) < 100 { return; }
            }
        }
        var clean: u8[>..] = [];
        dom_readable_text(tree, idx, clean, false);
        var one: i64[1] = [idx];
        emit_block(tree, idx, one[..], "table", clean[..]);
        return;
    }
    if !prose && is_block_tag(tag) && tag != "body" && !tree.nodes[idx].has_block {
        var clean: u8[>..] = [];
        dom_readable_text(tree, idx, clean, false);
        var one: i64[1] = [idx];
        var tbuf: u8[>..] = [];
        tbuf.append(pool_get(tree.pool[..], tag_sp));
        emit_block(tree, idx, one[..], tbuf[..], clean[..]);
        return;
    }

    var br = false;
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        let ch_is_text = tree.nodes[ch].is_text;
        let ch_tag = if ch_is_text { "" } else { node_tag(tree, ch) };
        if prose {
            if br && ch_is_text && is_blank(node_tag(tree, ch)) {
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            if !ch_is_text && ch_tag == "br" && br {
                flush_inline_pending(tree, idx, pending, true);
                br = false;
                ch = tree.nodes[ch].next_sibling;
                continue;
            }
            br = !ch_is_text && ch_tag == "br";
        }
        if ch_is_text {
            pending.push(ch);
            ch = tree.nodes[ch].next_sibling;
            continue;
        }
        if is_non_visible_tag(ch_tag) {
            ch = tree.nodes[ch].next_sibling;
            continue;
        }
        let descend = is_block_tag(ch_tag) || tree.nodes[ch].has_block ||
                      (prose && ch_tag == "font" && dom_find_first(tree, ch, "br") >= 0);
        if descend {
            flush_inline_pending(tree, idx, pending, prose);
            extract_blocks_walk(tree, ch, prose, pending, depth + 1);
        } else {
            pending.push(ch);
        }
        ch = tree.nodes[ch].next_sibling;
    }
    flush_inline_pending(tree, idx, pending, prose);
}

fn extract_blocks(tree: DomTree&) {
    tree.blocks.clear();
    tree.datelines.clear();

    // Find top-level <body> elements (not inside another body or non-visible tag)
    var roots: i64[>..] = [];
    for ni in tree.order {
        if node_tag(tree, ni) == "body" {
            var bad = false;
            var p = tree.nodes[ni].parent;
            while p > 0 {
                let pt = node_tag(tree, p);
                if pt == "body" || is_non_visible_tag(pt) { bad = true; break; }
                p = tree.nodes[p].parent;
            }
            if !bad { roots.push(ni); }
        }
    }
    if roots.len == 0 { roots.push(0); }

    // Bottom-up pass over preorder elements (reverse order is valid post-order!)
    var oi = tree.order.len - 1;
    while oi >= 0 {
        let ni = tree.order[oi];
        let nt = node_tag(tree, ni);
        if is_non_visible_tag(nt) { oi -= 1; continue; }
        var cb = false;
        var cl = false;
        var ch = tree.nodes[ni].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text {
                let ct = node_tag(tree, ch);
                if !is_non_visible_tag(ct) {
                    if is_block_tag(ct) || tree.nodes[ch].has_block { cb = true; }
                    if is_layout_marker_tag(ct) || tree.nodes[ch].is_layout { cl = true; }
                    if nt == "table" && (ct == "div" || ct == "section") && tree.nodes[ch].has_block { cl = true; }
                }
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if nt == "table" && !cl {
            var rows: i64[>..] = [];
            collect_direct_rows(tree, ni, rows, 0);
            if rows.len == 1 && dom_find_first(tree, ni, "th") < 0 && dom_find_first(tree, ni, "caption") < 0 {
                var cells: i64[>..] = [];
                collect_direct_cells(tree, rows[0], cells);
                var ptxt: u8[>..] = [];
                for ci in cells {
                    dom_readable_text(tree, ci, ptxt, true);
                    if count_long_paras(ptxt[..]) >= 3 {
                        tree.nodes[rows[0]].is_prose_row = true;
                        cl = true;
                        break;
                    }
                }
            }
        }
        tree.nodes[ni].has_block = cb;
        tree.nodes[ni].is_layout = cl;
        oi -= 1;
    }

    var pending: i64[>..] = [];
    for r in roots {
        extract_blocks_walk(tree, r, false, pending, 0);
    }
}
