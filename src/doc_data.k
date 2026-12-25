// Explicit chart data extraction and linked-tab comparison table recovery.
// Mirrors `packages/dom-extractor/src/document-data.js`.
namespace kxtract;

import std;

fn has_ascii_digit(s: const u8[:]) -> bool {
    for i in s.len { if is_ascii_digit(s[i]) { return true; } }
    return false;
}

// Mirrors `chartData(svg)` in `document-data.js`.
// Pushes ChartItem + chart_spans into `res` if any explicit numeric points exist; returns chart index or -1.
fn extract_chart_data(tree: const DomTree&, svg_idx: i64, res: ExtractionResult&) -> i64 {
    let s_id = tree.nodes[svg_idx].node_id;
    let e_id = tree.nodes[svg_idx].stop;
    if s_id <= 0 { return -1; }

    var title: u8[>..] = [];
    clean_ws_into(node_attr_or(tree, svg_idx, "aria-label"), title);

    var axes_buf: Span[>..] = [];
    var points_buf: Span[>..] = [];
    var tmp_pool: u8[>..] = [];
    var tmp: u8[>..] = [];

    var k = s_id; // skip svg itself (s_id - 1 is svg_idx)
    while k < e_id && k < tree.order.len {
        let ni = tree.order[k];
        let nt = node_tag(tree, ni);
        if nt == "title" && title.len == 0 {
            dom_norm_text(tree, ni, title);
        }
        if nt == "text" && is_axis_label_class(node_attr_or(tree, ni, "class")) {
            dom_norm_text(tree, ni, tmp);
            axes_buf.push(pool_push(tmp_pool, tmp[..]));
        }
        let albl = node_attr_or(tree, ni, "aria-label");
        let role = node_attr_or(tree, ni, "role");
        if albl.len > 0 && node_attr_or(tree, ni, "aria-hidden") != "true" &&
           (role == "img" || role == "graphics-symbol") && has_ascii_digit(albl) {
            clean_ws_into(albl, tmp);
            points_buf.push(pool_push(tmp_pool, tmp[..]));
        }
        k += 1;
    }

    if points_buf.len == 0 { return -1; }

    var series_buf: Span[>..] = [];
    var fig = tree.nodes[svg_idx].parent;
    while fig > 0 && node_tag(tree, fig) != "figure" { fig = tree.nodes[fig].parent; }
    if fig > 0 {
        let fs = tree.nodes[fig].node_id;
        let fe = tree.nodes[fig].stop;
        if fs > 0 {
            var fk = fs - 1;
            while fk < fe && fk < tree.order.len {
                let ni = tree.order[fk];
                if node_tag(tree, ni) == "ul" &&
                   (node_attr_or(tree, ni, "aria-label") == "Series" || contains_icase(node_attr_or(tree, ni, "class"), "legend")) {
                    var ch = tree.nodes[ni].first_child;
                    while ch >= 0 {
                        if !tree.nodes[ch].is_text && node_tag(tree, ch) == "li" {
                            dom_norm_text(tree, ch, tmp);
                            series_buf.push(pool_push(tmp_pool, tmp[..]));
                        }
                        ch = tree.nodes[ch].next_sibling;
                    }
                    break;
                }
                fk += 1;
            }
        }
    }

    let axes_start = res.chart_spans.len;
    for sp in axes_buf { res.chart_spans.push(pool_push(res.pool, pool_get(tmp_pool[..], sp))); }
    let series_start = res.chart_spans.len;
    for sp in series_buf { res.chart_spans.push(pool_push(res.pool, pool_get(tmp_pool[..], sp))); }
    let points_start = res.chart_spans.len;
    for sp in points_buf { res.chart_spans.push(pool_push(res.pool, pool_get(tmp_pool[..], sp))); }

    let cid = res.charts.len;
    res.charts.push(ChartItem {
        title: pool_push(res.pool, title[..]),
        axes_start: axes_start,
        axes_len: axes_buf.len,
        series_start: series_start,
        series_len: series_buf.len,
        points_start: points_start,
        points_len: points_buf.len,
    });
    return cid;
}

fn str_in_spans(s: const u8[:], pool: const u8[:], list: const Span[:]) -> bool {
    if s.len == 0 { return false; }
    for sp in list {
        if pool_get(pool, sp) == s { return true; }
    }
    return false;
}

// Mirrors `comparisonTables(all)` in `document-data.js`.
fn find_comparison_tables(tree: const DomTree&, out_tables: i64[>..]&) {
    out_tables.clear();
    var linked_pool: u8[>..] = [];
    var linked_ids: Span[>..] = [];
    var cand_tables: i64[>..] = [];

    for ni in tree.order {
        if node_attr_or(tree, ni, "role") == "tab" {
            let ctrl = node_attr_or(tree, ni, "aria-controls");
            if ctrl.len > 0 { linked_ids.push(pool_push(linked_pool, ctrl)); }
        }
        if node_tag(tree, ni) == "table" && node_attr_or(tree, ni, "aria-label").len > 0 {
            cand_tables.push(ni);
        }
    }
    if linked_ids.len == 0 || cand_tables.len == 0 { return; }

    var seen_pool: u8[>..] = [];
    var seen_keys: Span[>..] = [];
    var label_buf: u8[>..] = [];
    var txt_buf: u8[>..] = [];
    var key_buf: u8[>..] = [];

    for tbl in cand_tables {
        clean_ws_into(node_attr_or(tree, tbl, "aria-label"), label_buf);
        if label_buf.len == 0 || label_buf.len > 150 { continue; }

        var has_main = false;
        var bad_anc = false;
        var first_panel: i64 = -1;
        var panels_ok = true;
        var cur = tree.nodes[tbl].parent;
        while cur > 0 {
            let ct = node_tag(tree, cur);
            let cr = node_attr_or(tree, cur, "role");
            if ct == "main" { has_main = true; }
            if ct == "nav" || ct == "footer" || ct == "aside" || ct == "dialog" ||
               ct == "template" || ct == "form" || ct == "table" {
                bad_anc = true;
                break;
            }
            if cr != "tabpanel" && (node_has_attr(tree, cur, "hidden") || node_attr_or(tree, cur, "aria-hidden") == "true" || cr == "dialog") {
                bad_anc = true;
                break;
            }
            if cr == "tabpanel" {
                let pid = node_attr_or(tree, cur, "id");
                let is_linked = str_in_spans(pid, linked_pool[..], linked_ids[..]);
                if first_panel < 0 {
                    first_panel = cur;
                    if !is_linked { panels_ok = false; }
                } else {
                    if !is_linked && node_attr_or(tree, cur, "aria-labelledby").len == 0 {
                        panels_ok = false;
                    }
                }
            }
            cur = tree.nodes[cur].parent;
        }
        if !has_main || bad_anc || first_panel < 0 || !panels_ok { continue; }

        // Require at least one `<th>` and at least one Offer/price item
        if dom_find_first(tree, tbl, "th") < 0 { continue; }
        var has_offer = false;
        let ts = tree.nodes[tbl].node_id;
        let te = tree.nodes[tbl].stop;
        if ts > 0 {
            var k = ts - 1;
            while k < te && k < tree.order.len {
                let ni = tree.order[k];
                if node_attr_or(tree, ni, "itemprop") == "price" || ends_with(node_attr_or(tree, ni, "itemtype"), "/Offer") {
                    has_offer = true;
                    break;
                }
                k += 1;
            }
        }
        if !has_offer { continue; }

        dom_norm_text(tree, tbl, txt_buf);
        key_buf.clear();
        key_buf.append(label_buf[..]);
        key_buf.push('\n');
        key_buf.append(txt_buf[..]);
        if str_in_spans(key_buf[..], seen_pool[..], seen_keys[..]) { continue; }
        seen_keys.push(pool_push(seen_pool, key_buf[..]));
        out_tables.push(tbl);
    }
}
