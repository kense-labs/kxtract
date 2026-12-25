// Semantic HTML/ARIA/CSS-grid table detection, span clamping, pipe-table projection,
// and allowlisted semantic <table> markup builder.
// Mirrors `packages/dom-extractor/src/document-table.js`.
namespace kxtract;

import std;

const SEC_THEAD: i32 = 1;
const SEC_TBODY: i32 = 2;
const SEC_TFOOT: i32 = 3;

struct TableCellRec {
    is_th:    bool = false,
    scope:    Span = Span { .. },
    colspan:  i64  = 1,
    rowspan:  i64  = 1,
    plain:    Span = Span { .. },
    unfolded: Span = Span { .. },
    md:       Span = Span { .. },
}

struct TableRowRec {
    section:    i32 = SEC_TBODY,
    cell_start: i64 = 0,
    cell_len:   i64 = 0,
}

struct SemanticRecord {
    is_diagram: bool = false,
    source:     Span = Span { .. },
    diagram:    Span = Span { .. },
    caption:    Span = Span { .. },
    row_start:  i64  = 0,
    row_len:    i64  = 0,
}

root struct SemanticStore {
    pool:       u8[>..]             = [],
    cells:      TableCellRec[>..]   = [],
    rows:       TableRowRec[>..]    = [],
    records:    SemanticRecord[>..] = [],
    tbl_rows:   i64[>..]            = [],
    tbl_cells:  i64[>..]            = [],
    tbl_rstart: i64[>..]            = [],
    tbl_rlen:   i64[>..]            = [],
}

// Formally verified table colspan/rowspan clamping (1..1000).
fn clamp_table_span(raw_val: i64, valid_int: bool) -> i64
    ensures valid_span: 1 <= result && result <= 1000
{
    if !valid_int { return 1; }
    if raw_val < 1 || raw_val > 1000 { return 1; }
    return raw_val;
}

fn parse_table_span_attr(tree: const DomTree&, idx: i64, key: const u8[:], aria_key: const u8[:]) -> i64 {
    let v1, ok1 = node_attr(tree, idx, key);
    let raw = if ok1 { trim_ws(v1) } else { trim_ws(node_attr_or(tree, idx, aria_key)) };
    if raw.len == 0 || raw.len > 10 { return 1; }
    var val: i64 = 0;
    for i in raw.len {
        if !is_ascii_digit(raw[i]) { return 1; }
        val = val * 10 + (raw[i] - '0');
    }
    return clamp_table_span(val, true);
}

fn is_responsive_show_class(cls: const u8[:]) -> bool {
    return contains_bytes(cls, "md:table") || contains_bytes(cls, "lg:table") || contains_bytes(cls, "xl:table") ||
           contains_bytes(cls, "md:block") || contains_bytes(cls, "lg:block") || contains_bytes(cls, "xl:block");
}

fn is_table_invisible(tree: const DomTree&, idx: i64) -> bool {
    if node_has_attr(tree, idx, "hidden") { return true; }
    let st = node_attr_or(tree, idx, "style");
    if is_hidden_style(st) { return true; }
    let cls = node_attr_or(tree, idx, "class");
    if (str_has_ws_token(cls, "hidden", false) ||
        str_has_ws_token(cls, "sr-only", false) ||
        str_has_ws_token(cls, "visually-hidden", false)) && !is_responsive_show_class(cls) {
        return true;
    }
    return false;
}

fn is_table_row_node(tree: const DomTree&, idx: i64) -> bool {
    if idx < 0 || tree.nodes[idx].is_text { return false; }
    return node_tag(tree, idx) == "tr" || node_attr_or(tree, idx, "role") == "row";
}

fn is_table_cell_node(tree: const DomTree&, idx: i64) -> bool {
    if idx < 0 || tree.nodes[idx].is_text { return false; }
    let t = node_tag(tree, idx);
    if t == "td" || t == "th" { return true; }
    let r = node_attr_or(tree, idx, "role");
    return r == "columnheader" || r == "rowheader" || r == "cell" || r == "gridcell";
}

fn is_pricing_grid_class(cls: const u8[:]) -> bool {
    return str_has_token_sep_icase(cls, "pricing-grid") ||
           str_has_token_sep_icase(cls, "comparison-grid") ||
           str_has_token_sep_icase(cls, "data-grid") ||
           str_has_token_sep_icase(cls, "pricing-table") ||
           str_has_token_sep_icase(cls, "comparison-table") ||
           str_has_token_sep_icase(cls, "data-table") ||
           str_has_token_sep_icase(cls, "pricinggrid") ||
           str_has_token_sep_icase(cls, "comparisongrid") ||
           str_has_token_sep_icase(cls, "datagrid") ||
           str_has_token_sep_icase(cls, "pricingtable") ||
           str_has_token_sep_icase(cls, "comparisontable") ||
           str_has_token_sep_icase(cls, "datatable") ||
           str_has_token_sep_icase(cls, "grid") ||
           str_has_token_sep_icase(cls, "table");
}

// Mirrors `tableCandidate(n)` in `document-table.js`.
fn is_table_candidate(tree: const DomTree&, idx: i64) -> bool {
    if idx <= 0 || tree.nodes[idx].is_text { return false; }
    let t = node_tag(tree, idx);
    if t == "table" { return true; }
    let r = node_attr_or(tree, idx, "role");
    if r == "table" || r == "grid" { return true; }
    if t == "div" && is_pricing_grid_class(node_attr_or(tree, idx, "class")) && dom_elem_child_count(tree, idx) >= 2 {
        return true;
    }
    return false;
}

fn has_nested_table_or_gutter(tree: const DomTree&, tbl_idx: i64) -> bool {
    let s_id = tree.nodes[tbl_idx].node_id;
    let e_id = tree.nodes[tbl_idx].stop;
    if s_id <= 0 { return false; }
    var k = s_id; // skip tbl_idx itself
    while k < e_id && k < tree.order.len {
        let q = tree.order[k];
        if node_tag(tree, q) == "table" { return true; }
        let c = node_attr_or(tree, q, "class");
        if starts_with(c, "gutter") || starts_with(c, "lntd") || starts_with(c, "rouge-gutter") {
            return true;
        }
        k += 1;
    }
    return false;
}

fn class_ends_word_icase(cls: const u8[:], word: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos <= cls.len - word.len {
        let hit = find_bytes_icase(cls, word, pos);
        if hit < 0 { return false; }
        let end = hit + word.len;
        if end == cls.len || !is_ascii_alnum(cls[end]) { return true; }
        pos = hit + 1;
    }
    return false;
}

recursive fn unwrap_table_rows(tree: const DomTree&, node: i64, out: i64[>..]&, depth: i64) {
    var ch = tree.nodes[node].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && !is_table_invisible(tree, ch) {
            if is_table_row_node(tree, ch) {
                out.push(ch);
            } else if depth < 4 && (node_tag(tree, ch) == "div" || node_tag(tree, ch) == "span") &&
                      !is_table_cell_node(tree, ch) {
                unwrap_table_rows(tree, ch, out, depth + 1);
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

recursive fn unwrap_table_cells(tree: const DomTree&, node: i64, is_grid: bool, out: i64[>..]&, depth: i64) {
    var ch = tree.nodes[node].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && !is_table_invisible(tree, ch) {
            let cls = node_attr_or(tree, ch, "class");
            let grid_cell = is_grid && (class_ends_word_icase(cls, "cell") || class_ends_word_icase(cls, "col") || class_ends_word_icase(cls, "header"));
            if is_table_cell_node(tree, ch) || grid_cell {
                out.push(ch);
            } else if depth < 4 && (node_tag(tree, ch) == "div" || node_tag(tree, ch) == "span") &&
                      !is_table_row_node(tree, ch) {
                unwrap_table_cells(tree, ch, is_grid, out, depth + 1);
            }
        }
        ch = tree.nodes[ch].next_sibling;
    }
}

// Check if `s` is a single dash/symbol/math symbol (`^[\p{Pd}\p{So}\p{Sm}]$`).
fn is_single_status_symbol(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    let cp, n = utf8_decode_at(s, 0);
    if n != s.len { return false; }
    // ASCII dashes/math: -, +, =, ~, |, <, >
    if cp == '-' || cp == '+' || cp == '=' || cp == '~' || cp == '|' || cp == '<' || cp == '>' { return true; }
    // Unicode dashes: U+2010..U+2015, U+2212
    if (cp >= 0x2010 && cp <= 0x2015) || cp == 0x2212 { return true; }
    // Symbols / checkmarks / crosses / dingbats: U+2190..U+2BFF (arrows, math, geometric, misc symbols, dingbats incl ✓ 2713, ✔ 2714, ✕ 2715, ✖ 2716, ✗ 2717, ✘ 2718)
    if cp >= 0x2190 && cp <= 0x2BFF { return true; }
    if cp == 0x00D7 || cp == 0x00F7 || cp == 0x00B1 { return true; }
    return false;
}

fn find_paired_sr_status(tree: const DomTree&, cell_idx: i64, sym_md: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !is_single_status_symbol(sym_md) { return false; }
    let cs = tree.nodes[cell_idx].node_id;
    let ce = tree.nodes[cell_idx].stop;
    if cs <= 0 { return false; }
    var tmp: u8[>..] = [];
    var k = cs - 1;
    while k < ce && k < tree.order.len {
        let v = tree.order[k];
        let vc = node_attr_or(tree, v, "class");
        if (str_has_ws_token(vc, "sr-only", false) ||
            str_has_ws_token(vc, "visually-hidden", false) ||
            str_has_ws_token(vc, "screen-reader-text", false)) &&
           node_attr_or(tree, v, "aria-hidden") != "true" &&
           dom_elem_child_count(tree, v) == 0 {
            let par = tree.nodes[v].parent;
            if par >= 0 {
                var paired = false;
                var q = tree.nodes[par].first_child;
                while q >= 0 {
                    if !tree.nodes[q].is_text && node_attr_or(tree, q, "aria-hidden") == "true" {
                        dom_norm_text(tree, q, tmp);
                        if tmp[..] == sym_md { paired = true; break; }
                    }
                    q = tree.nodes[q].next_sibling;
                }
                if paired {
                    dom_norm_text(tree, v, tmp);
                    if tmp.len > 0 && tmp.len <= 100 && has_letter_or_digit(tmp[..]) {
                        out.append(tmp[..]);
                        return true;
                    }
                }
            }
        }
        k += 1;
    }
    return false;
}

fn sanitize_table_cell_md(raw_md: const u8[:], out: u8[>..]&) {
    out.clear();
    // Collapse ` *\n+` -> `<br>`
    var i: i64 = 0;
    while i < raw_md.len {
        if raw_md[i] == ' ' {
            var sp = i;
            while sp < raw_md.len && raw_md[sp] == ' ' { sp += 1; }
            if sp < raw_md.len && raw_md[sp] == '\n' {
                while sp < raw_md.len && raw_md[sp] == '\n' { sp += 1; }
                out.append("<br>");
                i = sp;
                continue;
            }
        }
        if raw_md[i] == '\n' {
            var sp = i;
            while sp < raw_md.len && raw_md[sp] == '\n' { sp += 1; }
            out.append("<br>");
            i = sp;
            continue;
        }
        out.push(raw_md[i]);
        i += 1;
    }
}

fn escape_pipe_md(s: const u8[:], out: u8[>..]&) {
    for i in s.len {
        if s[i] == '|' { out.append("\\|"); }
        else { out.push(s[i]); }
    }
}

fn table_section_name(sec: i32) -> const u8[:] {
    if sec == SEC_THEAD { return "thead"; }
    if sec == SEC_TFOOT { return "tfoot"; }
    return "tbody";
}

// Formally verified overflow-safe cumulative table cell budget guard (max 100,000 cells).
fn table_slots_within_budget(used: i64, add_cols: i64) -> bool
    requires 0 <= used && used <= 100000 && 1 <= add_cols && add_cols <= 1000
    ensures budget_iff: result == (used + add_cols <= 100000)
{
    return used <= 100000 - add_cols;
}

// Build Markdown pipe table + plain text + optional SemanticRecord from populated matrix rows in `store`.
// Returns true if emitted (and appends plain/md to outputs).
fn finalize_table_matrix(store: SemanticStore&, row_start: i64, row_len: i64,
                         cap_plain: const u8[:], cap_md: const u8[:],
                         record_html: bool, plain_out: u8[>..]&, md_out: u8[>..]&) {
    plain_out.clear();
    md_out.clear();

    // Build plain text: rows separated by `\n`, cells by `" "`
    var plain_body: u8[>..] = [];
    for ri in 0..row_len {
        if ri > 0 { plain_body.push('\n'); }
        let row = store.rows[row_start + ri];
        for ci in 0..row.cell_len {
            if ci > 0 { plain_body.push(' '); }
            plain_body.append(pool_get(store.pool[..], store.cells[row.cell_start + ci].plain));
        }
    }

    // Reserve pipe-table slots across colspan/rowspan with 100,000 cell safety bound
    var occupied: i64[>..] = [];
    var line_pool: u8[>..] = [];
    var part_spans: Span[>..] = [];
    var row_pstart: i64[>..] = [];
    var row_plen: i64[>..] = [];
    var width: i64 = 0;
    var overflow = false;
    var esc_buf: u8[>..] = [];

    for ri in 0..row_len {
        let p_s = part_spans.len;
        let row = store.rows[row_start + ri];
        var col: i64 = 0;
        for ci in 0..row.cell_len {
            let cell = store.cells[row.cell_start + ci];
            while col < occupied.len && occupied[col] > ri {
                part_spans.push(Span { .. });
                col += 1;
            }
            let need_cols = col + cell.colspan;
            if need_cols > 100000 || row_len > 100000 || need_cols * row_len > 100000 ||
               part_spans.len > 100000 || !table_slots_within_budget(part_spans.len, cell.colspan) {
                overflow = true;
                break;
            }
            for j in 0..cell.colspan {
                if col >= occupied.len { occupied.resize(col + 1, 0); }
                occupied[col] = ri + cell.rowspan;
                if j == 0 {
                    esc_buf.clear();
                    escape_pipe_md(pool_get(store.pool[..], cell.md), esc_buf);
                    part_spans.push(pool_push(line_pool, esc_buf[..]));
                } else {
                    part_spans.push(Span { .. });
                }
                col += 1;
            }
        }
        if overflow { break; }
        if col > width { width = col; }
        row_pstart.push(p_s);
        row_plen.push(col);
    }

    if overflow {
        append_block_wrap(plain_body[..], plain_out);
        var fb_md: u8[>..] = [];
        for ri in 0..row_len {
            if ri > 0 { fb_md.append("\n\n"); }
            let row = store.rows[row_start + ri];
            for ci in 0..row.cell_len {
                if ci > 0 { fb_md.push(' '); }
                fb_md.append(pool_get(store.pool[..], store.cells[row.cell_start + ci].md));
            }
        }
        append_block_wrap(fb_md[..], md_out);
        return;
    }

    var md_tbl: u8[>..] = [];
    for ri in 0..row_len {
        if ri > 0 { md_tbl.push('\n'); }
        md_tbl.append("| ");
        let ps = row_pstart[ri];
        let pl = row_plen[ri];
        for ci in 0..width {
            if ci > 0 { md_tbl.append(" | "); }
            if ci < pl { md_tbl.append(pool_get(line_pool[..], part_spans[ps + ci])); }
        }
        md_tbl.append(" |");
        if ri == 0 {
            md_tbl.append("\n| ");
            for ci in 0..width {
                if ci > 0 { md_tbl.append(" | "); }
                md_tbl.append("---");
            }
            md_tbl.append(" |");
        }
    }

    var raw_plain: u8[>..] = [];
    if cap_plain.len > 0 { append_block_wrap(cap_plain, raw_plain); }
    append_block_wrap(plain_body[..], raw_plain);

    var raw_md: u8[>..] = [];
    if cap_md.len > 0 {
        var cm_norm: u8[>..] = [];
        clean_ws_into(cap_md, cm_norm);
        append_block_wrap(cm_norm[..], raw_md);
    }
    append_block_wrap(md_tbl[..], raw_md);

    var clean_p: u8[>..] = [];
    var clean_m: u8[>..] = [];
    clean_plain_into(raw_plain[..], clean_p);
    normalize_markdown(raw_md[..], clean_m);

    if record_html {
        store.records.push(SemanticRecord {
            is_diagram: false,
            source: pool_push(store.pool, clean_m[..]),
            caption: if cap_md.len > 0 { pool_push(store.pool, cap_md) } else { Span { .. } },
            row_start: row_start,
            row_len: row_len,
            ..
        });
    }

    append_block_wrap(clean_p[..], plain_out);
    append_block_wrap(clean_m[..], md_out);
}
