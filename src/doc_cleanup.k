// Document UI control removal, decorative logo filtering, quote attribution, inline gaps,
// SVG chart summaries, and list-icon filtering.
// Mirrors `packages/dom-extractor/src/document-cleanup.js`.
namespace kxtract;

import std;

fn is_interactive_class(cls: const u8[:]) -> bool {
    return str_has_token_sep_icase(cls, "carousel") ||
           str_has_token_sep_icase(cls, "slider") ||
           str_has_token_sep_icase(cls, "swiper") ||
           str_has_token_sep_icase(cls, "testimonial") ||
           str_has_token_sep_icase(cls, "testimonials") ||
           str_has_token_sep_icase(cls, "tab") ||
           str_has_token_sep_icase(cls, "tabs");
}

fn is_doc_panel(tree: const DomTree&, idx: i64) -> bool {
    if idx <= 0 || tree.nodes[idx].is_text { return false; }
    if node_attr_or(tree, idx, "role") == "tabpanel" { return true; }
    if node_attr_or(tree, idx, "aria-roledescription") == "slide" { return true; }
    return is_interactive_class(node_attr_or(tree, idx, "class"));
}

fn has_panel_ancestor(tree: const DomTree&, idx: i64) -> bool {
    var p = tree.nodes[idx].parent;
    while p > 0 {
        if is_doc_panel(tree, p) { return true; }
        p = tree.nodes[p].parent;
    }
    return false;
}

fn is_carousel_controls_class(cls: const u8[:]) -> bool {
    // `(?:carousel|slider|swiper|slide)[-_ ]*(?:navigation|controls?|dots|pagination|counter|indicators?)\b`
    for pi in 0..4 {
        let pref = if pi == 0 { "carousel" } else if pi == 1 { "slider" } else if pi == 2 { "swiper" } else { "slide" };
        var pos: i64 = 0;
        while pos < cls.len {
            let hit = find_bytes_icase(cls, pref, pos);
            if hit < 0 { break; }
            var q = hit + pref.len;
            while q < cls.len && (cls[q] == '-' || cls[q] == '_' || cls[q] == ' ') { q += 1; }
            let tail = cls[q..];
            for si in 0..8 {
                let suf = if si == 0 { "navigation" } else if si == 1 { "controls" } else if si == 2 { "control" }
                          else if si == 3 { "dots" } else if si == 4 { "pagination" } else if si == 5 { "counter" }
                          else if si == 6 { "indicators" } else { "indicator" };
                if starts_with_icase(tail, suf) && (tail.len == suf.len || !is_ascii_alnum(tail[suf.len])) {
                    return true;
                }
            }
            pos = hit + 1;
        }
    }
    return false;
}

fn is_slide_counter_text(s: const u8[:]) -> bool {
    // `^\d{1,4}\s*(?:\/|of)\s*\d{1,4}$`
    var i: i64 = 0;
    var d1: i64 = 0;
    while i < s.len && is_ascii_digit(s[i]) { i += 1; d1 += 1; }
    if d1 < 1 || d1 > 4 { return false; }
    while i < s.len && is_ascii_ws(s[i]) { i += 1; }
    if i < s.len && s[i] == '/' {
        i += 1;
    } else if i + 2 <= s.len && ascii_eq_icase(s[i..i + 2], "of") {
        i += 2;
    } else {
        return false;
    }
    while i < s.len && is_ascii_ws(s[i]) { i += 1; }
    var d2: i64 = 0;
    while i < s.len && is_ascii_digit(s[i]) { i += 1; d2 += 1; }
    return d2 >= 1 && d2 <= 4 && i == s.len;
}

fn starts_with_promo_heading(s: const u8[:]) -> bool {
    for ki in 0..9 {
        let pat = if ki == 0 { "you may also like" }
                  else if ki == 1 { "you may like" }
                  else if ki == 2 { "what to read next" }
                  else if ki == 3 { "recommended articles" }
                  else if ki == 4 { "recommended stories" }
                  else if ki == 5 { "read more" }
                  else if ki == 6 { "read next" }
                  else if ki == 7 { "related stories" }
                  else { "related articles" };
        if starts_with_icase(s, pat) && (s.len == pat.len || !is_ascii_alnum(s[pat.len])) {
            return true;
        }
    }
    return false;
}

// Mirrors `control(n)` in `document-cleanup.js`.
fn is_doc_control(tree: const DomTree&, idx: i64) -> bool {
    if idx <= 0 || tree.nodes[idx].is_text { return false; }
    let tag = node_tag(tree, idx);
    let role = node_attr_or(tree, idx, "role");
    if role == "tablist" || role == "tab" || role == "menubar" || role == "menu" ||
       role == "menuitem" || role == "scrollbar" {
        return true;
    }
    if role == "tabpanel" &&
       (node_attr_or(tree, idx, "aria-hidden") == "true" ||
        node_has_attr(tree, idx, "hidden") ||
        node_attr_or(tree, idx, "data-state") == "inactive" ||
        node_has_attr(tree, idx, "inert")) {
        return true;
    }
    if tag == "aside" {
        var first_nonblank: i64 = -1;
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            if !tree.nodes[ch].is_text || !is_blank(node_tag(tree, ch)) {
                first_nonblank = ch;
                break;
            }
            ch = tree.nodes[ch].next_sibling;
        }
        if first_nonblank >= 0 && dom_find_first(tree, idx, "a") >= 0 {
            var ft: u8[>..] = [];
            if tree.nodes[first_nonblank].is_text { clean_ws_into(node_tag(tree, first_nonblank), ft); }
            else { dom_norm_text(tree, first_nonblank, ft); }
            if starts_with_promo_heading(ft[..]) { return true; }
        }
    }
    if tag == "div" || tag == "span" || tag == "p" || tag == "ol" ||
       tag == "ul" || tag == "section" || tag == "li" || tag == "a" {
        let cls = node_attr_or(tree, idx, "class");
        let id = node_attr_or(tree, idx, "id");
        let hidden = node_attr_or(tree, idx, "aria-hidden") == "true";
        if hidden && !starts_with(id, "S:") && !starts_with(id, "react-") {
            var has_tablist_sib = false;
            let par = tree.nodes[idx].parent;
            if par >= 0 {
                var sib = tree.nodes[par].first_child;
                while sib >= 0 {
                    if !tree.nodes[sib].is_text && node_attr_or(tree, sib, "role") == "tablist" {
                        has_tablist_sib = true;
                        break;
                    }
                    sib = tree.nodes[sib].next_sibling;
                }
            }
            if node_attr_or(tree, idx, "aria-roledescription") == "slide" ||
               str_has_token_sep_icase(cls, "slide") || str_has_token_sep_icase(cls, "panel") ||
               str_has_token_sep_icase(cls, "pagination") || str_has_token_sep_icase(cls, "measure") ||
               str_has_token_sep_icase(cls, "counter") || str_has_token_sep_icase(cls, "dots") ||
               has_tablist_sib {
                return true;
            }
        }
        if is_carousel_controls_class(cls) { return true; }
        if (str_has_token_sep_icase(cls, "pagination") || str_has_token_sep_icase(cls, "counter") ||
            str_has_token_sep_icase(cls, "dots") || str_has_token_sep_icase(cls, "controls") ||
            str_has_token_sep_icase(cls, "indicators")) && has_panel_ancestor(tree, idx) {
            return true;
        }
        if (hidden || contains_icase(cls, "count") || contains_icase(cls, "position")) && has_panel_ancestor(tree, idx) {
            var nt: u8[>..] = [];
            dom_norm_text(tree, idx, nt);
            if is_slide_counter_text(nt[..]) { return true; }
        }
    }
    return false;
}

fn is_logo_str(s: const u8[:]) -> bool {
    return str_has_token_sep_icase(s, "logo") ||
           str_has_token_sep_icase(s, "wordmark") ||
           str_has_token_sep_icase(s, "brandmark");
}

// Mirrors `decorative(n)` in `document-cleanup.js`.
fn is_doc_decorative(tree: const DomTree&, idx: i64) -> bool {
    if idx <= 0 || tree.nodes[idx].is_text { return false; }
    let par = tree.nodes[idx].parent;
    let alt = node_attr_or(tree, idx, "alt");
    let cls = node_attr_or(tree, idx, "class");
    let pcls = if par > 0 { node_attr_or(tree, par, "class") } else { "" };
    if !(is_logo_str(alt) || is_logo_str(cls) || is_logo_str(pcls) ||
         node_attr_or(tree, idx, "role") == "presentation" ||
         node_attr_or(tree, idx, "aria-hidden") == "true") {
        return false;
    }
    var cur = par;
    var steps: i64 = 0;
    while cur > 0 && steps < 7 {
        let ct = node_tag(tree, cur);
        if ct == "figure" && dom_has_elem_child_tag(tree, cur, "figcaption") &&
           dom_find_first(tree, cur, "blockquote") < 0 {
            return false;
        }
        if is_doc_panel(tree, cur) || node_attr_or(tree, cur, "role") == "tablist" {
            return true;
        }
        if ct == "article" || ct == "main" { break; }
        if dom_has_elem_child_tag(tree, cur, "blockquote") && dom_has_elem_child_tag(tree, cur, "figcaption") {
            return true;
        }
        cur = tree.nodes[cur].parent;
        steps += 1;
    }
    return false;
}

// Extract company name for `attribution(n)` when figcaption sits next to blockquote.
fn doc_figcaption_company(tree: const DomTree&, idx: i64, out: u8[>..]&) -> bool {
    out.clear();
    let par = tree.nodes[idx].parent;
    if par <= 0 || !dom_has_elem_child_tag(tree, par, "blockquote") { return false; }

    var company: u8[>..] = [];
    // Look for `<img alt="...logo...">` inside `par`
    let s_id = tree.nodes[par].node_id;
    let e_id = tree.nodes[par].stop;
    if s_id > 0 {
        var k = s_id - 1;
        while k < e_id && k < tree.order.len {
            let ni = tree.order[k];
            if node_tag(tree, ni) == "img" {
                let alt = trim_ws(node_attr_or(tree, ni, "alt"));
                if is_logo_str(alt) {
                    var cleaned = alt;
                    if starts_with_icase(cleaned, "logo of ") { cleaned = trim_ws(cleaned[8..]); }
                    else if starts_with_icase(cleaned, "logo for ") { cleaned = trim_ws(cleaned[9..]); }
                    else if starts_with_icase(cleaned, "logo ") { cleaned = trim_ws(cleaned[5..]); }
                    if cleaned.len > 5 && ascii_eq_icase(cleaned[cleaned.len - 5..], " logo") {
                        cleaned = trim_ws(cleaned[..cleaned.len - 5]);
                    }
                    if cleaned.len > 0 { company.append(cleaned); break; }
                }
            }
            k += 1;
        }
    }

    if company.len == 0 {
        var p = par;
        var steps: i64 = 0;
        while p > 0 && steps < 6 {
            if is_doc_panel(tree, p) {
                let lbl = trim_ws(node_attr_or(tree, p, "aria-label"));
                if lbl.len > 0 && !is_ascii_digit(lbl[0]) && !contains_icase(lbl, "slide") && !contains_icase(lbl, "testimonial") {
                    company.append(lbl);
                }
                break;
            }
            p = tree.nodes[p].parent;
            steps += 1;
        }
    }

    if company.len == 0 || company.len > 90 { return false; }
    var cur_txt: u8[>..] = [];
    dom_norm_text(tree, idx, cur_txt);
    if contains_icase(cur_txt[..], company[..]) { return false; }
    out.append(company[..]);
    return true;
}

fn has_cls_prefixed_word(cls: const u8[:], word: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos <= cls.len - word.len {
        let hit = find_bytes_icase(cls, word, pos);
        if hit < 0 { return false; }
        let l_ok = hit == 0 || is_ascii_ws(cls[hit - 1]) || cls[hit - 1] == '_' || cls[hit - 1] == '-';
        let end = hit + word.len;
        let r_ok = end == cls.len || !is_ascii_alnum(cls[end]);
        if l_ok && r_ok { return true; }
        pos = hit + 1;
    }
    return false;
}

// Mirrors `inlineGap(parent, prev, next)` in `document-cleanup.js`.
fn doc_inline_gap(tree: const DomTree&, parent_idx: i64, prev_idx: i64, next_idx: i64) -> const u8[:] {
    if prev_idx < 0 || next_idx < 0 || tree.nodes[prev_idx].is_text || tree.nodes[next_idx].is_text {
        return "";
    }
    if node_tag(tree, prev_idx) != "span" || node_tag(tree, next_idx) != "span" { return ""; }
    let pt = node_tag(tree, parent_idx);
    let pr = node_attr_or(tree, parent_idx, "role");
    if pt != "th" && pt != "td" && pt != "figcaption" &&
       pr != "cell" && pr != "columnheader" && pr != "rowheader" {
        return "";
    }
    let pc = node_attr_or(tree, prev_idx, "class");
    let nc = node_attr_or(tree, next_idx, "class");
    if (has_cls_prefixed_word(pc, "category") || has_cls_prefixed_word(pc, "title") || has_cls_prefixed_word(pc, "label")) &&
       (has_cls_prefixed_word(nc, "subtitle") || has_cls_prefixed_word(nc, "benchmark") || has_cls_prefixed_word(nc, "name") || has_cls_prefixed_word(nc, "description")) {
        return " \xE2\x80\x94 ";
    }
    if has_cls_prefixed_word(nc, "qualifier") || has_cls_prefixed_word(nc, "detail") ||
       has_cls_prefixed_word(nc, "note") || has_cls_prefixed_word(nc, "unit") ||
       has_cls_prefixed_word(nc, "subtitle") {
        return " ";
    }
    var ptxt: u8[>..] = [];
    var ntxt: u8[>..] = [];
    dom_raw_text(tree, prev_idx, ptxt);
    dom_raw_text(tree, next_idx, ntxt);
    let ptr = trim_ws(ptxt[..]);
    if ptr.len > 0 && ptr[ptr.len - 1] == '%' && ntxt.len > 0 {
        let cp, _ = utf8_decode_at(ntxt[..], 0);
        if is_unicode_letter(cp) { return " "; }
    }
    return "";
}

fn is_axis_label_class(cls: const u8[:]) -> bool {
    return contains_icase(cls, "axis-label") || contains_icase(cls, "axis_label") || contains_icase(cls, "axislabel");
}

fn is_numeric_tick_label(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    var i: i64 = 0;
    if s[i] == '-' || s[i] == '+' { i += 1; }
    else if i + 2 < s.len && s[i] == 0xE2 && s[i + 1] == 0x88 && s[i + 2] == 0x92 { i += 3; } // U+2212 minus
    if i >= s.len || !is_ascii_digit(s[i]) { return false; }
    i += 1;
    while i < s.len && (is_ascii_digit(s[i]) || s[i] == '.' || s[i] == ',') { i += 1; }
    if i < s.len && s[i] == '%' { i += 1; }
    return i == s.len;
}

// Mirrors `chart(n)` in `document-cleanup.js`. Returns (plain, md, is_multiline_summary).
fn doc_svg_chart_summary(tree: const DomTree&, svg_idx: i64, plain_out: u8[>..]&, md_out: u8[>..]&) -> bool {
    plain_out.clear();
    md_out.clear();
    var desc: u8[>..] = [];
    var labels: u8[>..] = [];
    var axes: u8[>..] = [];
    var points: u8[>..] = [];
    var ticks_cnt: i64 = 0;
    var axes_cnt: i64 = 0;
    var pts_cnt: i64 = 0;
    var tmp: u8[>..] = [];
    var title: u8[>..] = [];
    title.append(node_attr_or(tree, svg_idx, "aria-label"));

    let s_id = tree.nodes[svg_idx].node_id;
    let e_id = tree.nodes[svg_idx].stop;
    if s_id > 0 {
        var k = s_id - 1;
        while k < e_id && k < tree.order.len {
            let ni = tree.order[k];
            let nt = node_tag(tree, ni);
            if nt == "desc" {
                dom_norm_text(tree, ni, desc);
            } else if nt == "title" && title.len == 0 {
                dom_norm_text(tree, ni, title);
            } else if nt == "text" {
                dom_norm_text(tree, ni, tmp);
                if tmp.len > 0 {
                    if labels.len > 0 { labels.push(' '); }
                    labels.append(tmp[..]);
                    let tc = node_attr_or(tree, ni, "class");
                    if is_axis_label_class(tc) {
                        if axes.len > 0 { axes.append(" / "); }
                        axes.append(tmp[..]);
                        axes_cnt += 1;
                    } else if contains_icase(tc, "tick") || is_numeric_tick_label(tmp[..]) {
                        ticks_cnt += 1;
                    } else {
                        if points.len > 0 { points.append(", "); }
                        points.append(tmp[..]);
                        pts_cnt += 1;
                    }
                }
            }
            k += 1;
        }
    }

    var fig_idx: i64 = -1;
    var p = tree.nodes[svg_idx].parent;
    var steps: i64 = 0;
    while p > 0 && steps < 5 {
        if node_tag(tree, p) == "figure" { fig_idx = p; break; }
        p = tree.nodes[p].parent;
        steps += 1;
    }

    var named = title.len > 0;
    if named && fig_idx >= 0 {
        let fc = dom_find_first(tree, fig_idx, "figcaption");
        if fc >= 0 {
            dom_raw_text(tree, fc, tmp);
            if contains_bytes(tmp[..], title[..]) { named = false; }
        }
    }

    let cls = node_attr_or(tree, svg_idx, "class");
    if axes_cnt > 0 || (ticks_cnt >= 3 && (title.len > 0 || desc.len > 0 || contains_icase(cls, "chart") || contains_icase(cls, "plot"))) {
        var summary: u8[>..] = [];
        if named { summary.append(title[..]); }
        if desc.len > 0 {
            if summary.len > 0 { summary.push('\n'); }
            summary.append(desc[..]);
        }
        if axes_cnt > 0 {
            if summary.len > 0 { summary.push('\n'); }
            summary.append("Axes: ");
            summary.append(axes[..]);
        }
        if pts_cnt > 0 {
            if summary.len > 0 { summary.push('\n'); }
            if axes_cnt > 0 { summary.append("Labels: "); }
            summary.append(points[..]);
        }
        if fig_idx >= 0 {
            let fs = tree.nodes[fig_idx].node_id;
            let fe = tree.nodes[fig_idx].stop;
            if fs > 0 {
                var k = fs - 1;
                while k < fe && k < tree.order.len {
                    let ni = tree.order[k];
                    if node_tag(tree, ni) == "ul" && (node_attr_or(tree, ni, "aria-label") == "Series" || contains_icase(node_attr_or(tree, ni, "class"), "legend")) {
                        var ser: u8[>..] = [];
                        var ch = tree.nodes[ni].first_child;
                        while ch >= 0 {
                            if !tree.nodes[ch].is_text {
                                dom_norm_text(tree, ch, tmp);
                                if tmp.len > 0 {
                                    if ser.len > 0 { ser.append(", "); }
                                    ser.append(tmp[..]);
                                }
                            }
                            ch = tree.nodes[ch].next_sibling;
                        }
                        if ser.len > 0 {
                            if summary.len > 0 { summary.push('\n'); }
                            summary.append("Series: ");
                            summary.append(ser[..]);
                        }
                        break;
                    }
                    k += 1;
                }
            }
        }
        if summary.len > 0 {
            append_block_wrap(summary[..], plain_out);
            var esc: u8[>..] = [];
            md_escape_into(summary[..], esc);
            var md_s: u8[>..] = [];
            for i in esc.len {
                if esc[i] == '\n' { md_s.append("  \n"); }
                else { md_s.push(esc[i]); }
            }
            append_block_wrap(md_s[..], md_out);
            return contains_bytes(summary[..], "\n");
        }
    }

    let s = if desc.len > 0 { desc[..] } else if labels.len > 0 { labels[..] } else if named { title[..] } else { "" };
    if s.len > 0 {
        plain_out.append(s);
        md_escape_into(s, md_out);
    }
    return false;
}

fn parse_leading_float(s: const u8[:]) -> f64, bool {
    let tr = trim_ws(s);
    if tr.len == 0 { return 0.0, false; }
    var i: i64 = 0;
    var val: f64 = 0.0;
    var saw = false;
    while i < tr.len && is_ascii_digit(tr[i]) {
        val = val * 10.0 + (tr[i] - '0');
        i += 1;
        saw = true;
    }
    if i < tr.len && tr[i] == '.' {
        i += 1;
        var frac: f64 = 0.1;
        while i < tr.len && is_ascii_digit(tr[i]) {
            val += (tr[i] - '0') * frac;
            frac *= 0.1;
            i += 1;
            saw = true;
        }
    }
    return val, saw;
}

// Mirrors `listIcon(n)` in `document-cleanup.js`.
fn is_doc_list_icon(tree: const DomTree&, idx: i64) -> bool {
    if node_attr_or(tree, idx, "role").len > 0 || node_attr_or(tree, idx, "aria-label").len > 0 {
        return false;
    }
    let par = tree.nodes[idx].parent;
    if par <= 0 { return false; }
    let pt = node_tag(tree, par);
    let pr = node_attr_or(tree, par, "role");
    let pc = node_attr_or(tree, par, "class");
    if pt != "li" && pr != "listitem" && !str_has_token_sep_icase(pc, "item") {
        return false;
    }
    let w, wok = parse_leading_float(node_attr_or(tree, idx, "width"));
    let h, hok = parse_leading_float(node_attr_or(tree, idx, "height"));
    if !wok || !hok || w > 32.0 || h > 32.0 { return false; }
    if dom_find_first(tree, idx, "text") >= 0 { return false; }
    if dom_find_first(tree, idx, "desc") < 0 { return false; }
    return dom_elem_child_count(tree, par) > 1;
}
