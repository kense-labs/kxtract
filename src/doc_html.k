// Pure-K Markdown-to-Sanitized-HTML compiler with semantic table & static SVG diagram injection.
// Mirrors `packages/dom-extractor/src/document-html.js`.
namespace kxtract;

import std;

fn html_esc_text(s: const u8[:], out: u8[>..]&) {
    for i in s.len {
        let c = s[i];
        if c == '&' { out.append("&amp;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else { out.push(c); }
    }
}

fn html_esc_attr(s: const u8[:], out: u8[>..]&) {
    for i in s.len {
        let c = s[i];
        if c == '&' { out.append("&amp;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else if c == '"' { out.append("&quot;"); }
        else { out.push(c); }
    }
}

fn is_embed_href(href: const u8[:], embeds: const EmbedItem[:], pool: const u8[:]) -> bool {
    for e in embeds {
        if pool_get(pool, e.src) == href { return true; }
    }
    return false;
}

fn is_valid_lang_class(lang: const u8[:]) -> bool {
    if lang.len == 0 || lang.len > 40 { return false; }
    for i in lang.len {
        if !is_valid_code_lang_char(lang[i]) { return false; }
    }
    return true;
}

// Parse Markdown link/image destination `(url "title")` starting at `open_paren`.
// Returns (ok, end_pos_after_rparen, href_start, href_end, title_start, title_end).
fn parse_md_link_dest(s: const u8[:], open_paren: i64) -> bool, i64, i64, i64, i64, i64 {
    if open_paren >= s.len || s[open_paren] != '(' { return false, open_paren, 0, 0, 0, 0; }
    var p = open_paren + 1;
    while p < s.len && (s[p] == ' ' || s[p] == '\t') { p += 1; }
    let u_start = p;
    var depth: i64 = 0;
    while p < s.len {
        let c = s[p];
        if c == '\\' && p + 1 < s.len {
            p += 2;
            continue;
        }
        if c == '(' { depth += 1; p += 1; continue; }
        if c == ')' {
            if depth == 0 { break; }
            depth -= 1;
            p += 1;
            continue;
        }
        if is_ascii_ws(c) { break; }
        p += 1;
    }
    let u_end = p;
    while p < s.len && (s[p] == ' ' || s[p] == '\t') { p += 1; }
    var t_start: i64 = 0;
    var t_end: i64 = 0;
    if p < s.len && s[p] == '"' {
        p += 1;
        t_start = p;
        while p < s.len && s[p] != '"' { p += 1; }
        t_end = p;
        if p < s.len && s[p] == '"' { p += 1; }
        while p < s.len && (s[p] == ' ' || s[p] == '\t') { p += 1; }
    }
    if p >= s.len || s[p] != ')' { return false, open_paren, 0, 0, 0, 0; }
    return true, p + 1, u_start, u_end, t_start, t_end;
}

fn unescape_md_href(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i < raw.len {
        if raw[i] == '\\' && i + 1 < raw.len && (raw[i + 1] == '(' || raw[i + 1] == ')' || raw[i + 1] == '\\') {
            out.push(raw[i + 1]);
            i += 2;
        } else {
            out.push(raw[i]);
            i += 1;
        }
    }
}

fn unescape_md_alt(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i < raw.len {
        if raw[i] == '\\' && i + 1 < raw.len {
            let nx = raw[i + 1];
            if nx == '\\' || nx == '`' || nx == '*' || nx == '_' || nx == '[' || nx == ']' || nx == '<' || nx == '>' || nx == '|' {
                out.push(nx);
                i += 2;
                continue;
            }
        }
        if starts_with(raw[i..], "&lt;") { out.push('<'); i += 4; continue; }
        if starts_with(raw[i..], "&gt;") { out.push('>'); i += 4; continue; }
        if starts_with(raw[i..], "&amp;") { out.push('&'); i += 5; continue; }
        if starts_with(raw[i..], "&quot;") { out.push('"'); i += 6; continue; }
        out.push(raw[i]);
        i += 1;
    }
}

// Find closing `]` matching `[` at `open_br`, respecting nested `[...]` and `\` escapes.
fn find_matching_rbracket(s: const u8[:], open_br: i64) -> i64 {
    var depth: i64 = 1;
    var p = open_br + 1;
    while p < s.len {
        if s[p] == '\\' && p + 1 < s.len { p += 2; continue; }
        if s[p] == '[' { depth += 1; }
        else if s[p] == ']' {
            depth -= 1;
            if depth == 0 { return p; }
        }
        p += 1;
    }
    return -1;
}

fn find_closing_delim(s: const u8[:], delim: const u8[:], from: i64) -> i64 {
    var p = from;
    while p + delim.len <= s.len {
        if s[p] == '\\' && p + 1 < s.len { p += 2; continue; }
        if s[p] == '`' {
            var bt: i64 = 0;
            while p + bt < s.len && s[p + bt] == '`' { bt += 1; }
            var q = p + bt;
            var found_end = false;
            while q + bt <= s.len {
                if s[q] == '`' {
                    var bt2: i64 = 0;
                    while q + bt2 < s.len && s[q + bt2] == '`' { bt2 += 1; }
                    if bt2 == bt { p = q + bt2; found_end = true; break; }
                    q += bt2;
                    continue;
                }
                q += 1;
            }
            if !found_end { p += bt; }
            continue;
        }
        if s[p..p + delim.len] == delim {
            if delim.len == 1 && delim[0] == '*' && p + 1 < s.len && s[p + 1] == '*' {
                p += 2;
                continue;
            }
            if p > from { return p; }
        }
        p += 1;
    }
    return -1;
}

fn emit_img_html(raw_alt: const u8[:], raw_url: const u8[:], raw_title: const u8[:],
                 base: const u8[:], embeds: const EmbedItem[:], pool: const u8[:], out: u8[>..]&) {
    var alt_unesc: u8[>..] = [];
    var href_unesc: u8[>..] = [];
    var href_safe: u8[>..] = [];
    unescape_md_alt(raw_alt, alt_unesc);
    unescape_md_href(raw_url, href_unesc);
    let ok = url_of_doc(href_unesc[..], base, false, href_safe);
    if ok && is_embed_href(href_safe[..], embeds, pool) {
        out.append("<a href=\"");
        html_esc_attr(href_safe[..], out);
        out.append("\" aria-label=\"Open embedded media\">\xE2\x96\xB6</a>");
        return;
    }
    if !ok {
        html_esc_text(alt_unesc[..], out);
        return;
    }
    out.append("<img src=\"");
    html_esc_attr(href_safe[..], out);
    out.append("\" alt=\"");
    html_esc_attr(alt_unesc[..], out);
    out.push('"');
    if raw_title.len > 0 {
        out.append(" title=\"");
        html_esc_attr(raw_title, out);
        out.push('"');
    }
    out.push('>');
}

fn emit_open_link_tag(raw_url: const u8[:], raw_title: const u8[:], base: const u8[:], out: u8[>..]&) {
    var href_unesc: u8[>..] = [];
    var href_safe: u8[>..] = [];
    unescape_md_href(raw_url, href_unesc);
    let eff_base = if starts_with(href_unesc[..], "#") { "" } else { base };
    let ok = url_of_doc(href_unesc[..], eff_base, true, href_safe);
    out.append("<a");
    if ok {
        out.append(" href=\"");
        html_esc_attr(href_safe[..], out);
        out.push('"');
    }
    if raw_title.len > 0 {
        out.append(" title=\"");
        html_esc_attr(raw_title, out);
        out.push('"');
    }
    out.push('>');
}

// Inline Markdown -> allowlisted HTML compiler (mirrors marked inline + htmlparser2 allowlist).
recursive fn md_inline_to_html(s: const u8[:], base: const u8[:], embeds: const EmbedItem[:],
                               pool: const u8[:], out: u8[>..]&, depth: i64) {
    if depth > 64 { html_esc_text(s, out); return; }
    var i: i64 = 0;
    while i < s.len {
        let c = s[i];

        // Hard line break `  \n`
        if c == ' ' && i + 2 < s.len && s[i + 1] == ' ' && s[i + 2] == '\n' {
            out.append("<br>");
            i += 3;
            continue;
        }

        // Backslash escape
        if c == '\\' && i + 1 < s.len {
            let nx = s[i + 1];
            if nx == '\\' || nx == '`' || nx == '*' || nx == '_' || nx == '[' || nx == ']' ||
               nx == '(' || nx == ')' || nx == '#' || nx == '+' || nx == '-' || nx == '.' ||
               nx == '!' || nx == '|' || nx == '$' || nx == '<' || nx == '>' || nx == '~' {
                html_esc_text(s[i + 1..i + 2], out);
                i += 2;
                continue;
            }
        }

        // TeX display `$$\n...\n$$` or inline `$...$`
        if c == '$' {
            if i + 2 < s.len && s[i + 1] == '$' && s[i + 2] == '\n' {
                let end_d = find_bytes(s, "\n$$", i + 3);
                if end_d > i + 3 && end_d - (i + 3) <= 65536 {
                    out.append("<span class=\"math\">");
                    html_esc_text(s[i..end_d + 3], out);
                    out.append("</span>");
                    i = end_d + 3;
                    continue;
                }
            } else if i + 1 < s.len && s[i + 1] != '$' && !is_ascii_ws(s[i + 1]) {
                var p = i + 1;
                var end_d: i64 = -1;
                while p < s.len && s[p] != '\n' && p - i <= 8192 {
                    if s[p] == '$' && p > i + 1 {
                        if p + 1 >= s.len || !is_ascii_digit(s[p + 1]) {
                            end_d = p;
                            break;
                        }
                    }
                    p += 1;
                }
                if end_d > i + 1 {
                    out.append("<span class=\"math\">");
                    html_esc_text(s[i..end_d + 1], out);
                    out.append("</span>");
                    i = end_d + 1;
                    continue;
                }
            }
        }

        // Footnote ref `[^N]`
        if c == '[' && i + 3 < s.len && s[i + 1] == '^' && is_ascii_digit(s[i + 2]) {
            var p = i + 2;
            while p < s.len && is_ascii_digit(s[p]) && p - (i + 2) < 8 { p += 1; }
            if p < s.len && s[p] == ']' {
                let num = s[i + 2..p];
                out.append("<sup><a href=\"#fn-");
                out.append(num);
                out.append("\">");
                out.append(num);
                out.append("</a></sup>");
                i = p + 1;
                continue;
            }
        }

        // Inline code span `` `...` ``
        if c == '`' {
            var bt: i64 = 0;
            while i + bt < s.len && s[i + bt] == '`' { bt += 1; }
            var p = i + bt;
            var close_at: i64 = -1;
            while p + bt <= s.len {
                if s[p] == '`' {
                    var bt2: i64 = 0;
                    while p + bt2 < s.len && s[p + bt2] == '`' { bt2 += 1; }
                    if bt2 == bt { close_at = p; break; }
                    p += bt2;
                    continue;
                }
                p += 1;
            }
            if close_at >= i + bt {
                var inner = s[i + bt..close_at];
                if inner.len >= 2 && inner[0] == ' ' && inner[inner.len - 1] == ' ' && !is_blank(inner) {
                    inner = inner[1..inner.len - 1];
                }
                out.append("<code>");
                html_esc_text(inner, out);
                out.append("</code>");
                i = close_at + bt;
                continue;
            }
            out.append(s[i..i + bt]);
            i += bt;
            continue;
        }

        // Image `![alt](src "title")`
        if c == '!' && i + 1 < s.len && s[i + 1] == '[' {
            let rb = find_matching_rbracket(s, i + 1);
            if rb > i + 1 && rb + 1 < s.len && s[rb + 1] == '(' {
                let ok, end_p, us, ue, ts, te = parse_md_link_dest(s, rb + 1);
                if ok {
                    emit_img_html(s[i + 2..rb], s[us..ue], s[ts..te], base, embeds, pool, out);
                    i = end_p;
                    continue;
                }
            }
        }

        // Link `[text](href "title")`
        if c == '[' {
            let rb = find_matching_rbracket(s, i);
            if rb > i && rb + 1 < s.len && s[rb + 1] == '(' {
                let ok, end_p, us, ue, ts, te = parse_md_link_dest(s, rb + 1);
                if ok {
                    emit_open_link_tag(s[us..ue], s[ts..te], base, out);
                    md_inline_to_html(s[i + 1..rb], base, embeds, pool, out, depth + 1);
                    out.append("</a>");
                    i = end_p;
                    continue;
                }
            }
        }

        // Strong `**...**`
        if c == '*' && i + 1 < s.len && s[i + 1] == '*' {
            let end_d = find_closing_delim(s, "**", i + 2);
            if end_d > i + 2 {
                out.append("<strong>");
                md_inline_to_html(s[i + 2..end_d], base, embeds, pool, out, depth + 1);
                out.append("</strong>");
                i = end_d + 2;
                continue;
            }
        }

        // Em `*...*`
        if c == '*' {
            let end_d = find_closing_delim(s, "*", i + 1);
            if end_d > i + 1 {
                out.append("<em>");
                md_inline_to_html(s[i + 1..end_d], base, embeds, pool, out, depth + 1);
                out.append("</em>");
                i = end_d + 1;
                continue;
            }
        }

        // Strikethrough `~~...~~`
        if c == '~' && i + 1 < s.len && s[i + 1] == '~' {
            let end_d = find_closing_delim(s, "~~", i + 2);
            if end_d > i + 2 {
                out.append("<del>");
                md_inline_to_html(s[i + 2..end_d], base, embeds, pool, out, depth + 1);
                out.append("</del>");
                i = end_d + 2;
                continue;
            }
        }

        // Allowlisted inline HTML tags emitted by our renderer (`<br>`, `<sub>`, `</sub>`, `<sup>`, `</sup>`)
        if c == '<' {
            if starts_with_icase(s[i..], "<br>") { out.append("<br>"); i += 4; continue; }
            if starts_with_icase(s[i..], "<sub>") { out.append("<sub>"); i += 5; continue; }
            if starts_with_icase(s[i..], "</sub>") { out.append("</sub>"); i += 6; continue; }
            if starts_with_icase(s[i..], "<sup>") { out.append("<sup>"); i += 5; continue; }
            if starts_with_icase(s[i..], "</sup>") { out.append("</sup>"); i += 6; continue; }
            // Email autolink `<user@host>`
            var j = i + 1;
            var saw_at = false;
            var eok = true;
            while j < s.len && s[j] != '>' {
                if s[j] == '@' { if saw_at || j == i + 1 { eok = false; break; } saw_at = true; }
                else if !is_email_char(s[j]) { eok = false; break; }
                j += 1;
            }
            if eok && saw_at && j < s.len && s[j] == '>' && j > i + 3 {
                let addr = s[i + 1..j];
                out.append("<a href=\"mailto:");
                html_esc_attr(addr, out);
                out.append("\">");
                html_esc_text(addr, out);
                out.append("</a>");
                i = j + 1;
                continue;
            }
            out.append("&lt;");
            i += 1;
            continue;
        }

        // Pre-escaped entities emitted by `md_escape_into`: preserve `&lt;`, `&gt;`, `&amp;`, `&quot;` without double-escaping
        if c == '&' {
            if starts_with(s[i..], "&lt;") { out.append("&lt;"); i += 4; continue; }
            if starts_with(s[i..], "&gt;") { out.append("&gt;"); i += 4; continue; }
            if starts_with(s[i..], "&amp;") { out.append("&amp;"); i += 5; continue; }
            if starts_with(s[i..], "&quot;") { out.append("&quot;"); i += 6; continue; }
            out.append("&amp;");
            i += 1;
            continue;
        }

        if c == '>' { out.append("&gt;"); i += 1; continue; }
        out.push(c);
        i += 1;
    }
}

// Render semantic table record to allowlisted HTML (`tableMarkup` in `document-table.js`).
fn render_table_markup_html(store: const SemanticStore&, rec_idx: i64, base: const u8[:],
                            embeds: const EmbedItem[:], pool: const u8[:], out: u8[>..]&) {
    let rec = store.records[rec_idx];
    out.append("<table>");
    let cap = pool_get(store.pool[..], rec.caption);
    if cap.len > 0 {
        out.append("<caption>");
        md_inline_to_html(cap, base, embeds, pool, out, 0);
        out.append("</caption>");
    }
    var group: i32 = 0;
    for ri in 0..rec.row_len {
        let row = store.rows[rec.row_start + ri];
        if group != row.section {
            if group != 0 {
                out.append("</"); out.append(table_section_name(group)); out.push('>');
            }
            group = row.section;
            out.push('<'); out.append(table_section_name(group)); out.push('>');
        }
        out.append("<tr>");
        for ci in 0..row.cell_len {
            let cell = store.cells[row.cell_start + ci];
            let ctag = if cell.is_th { "th" } else { "td" };
            out.push('<'); out.append(ctag);
            let sc = pool_get(store.pool[..], cell.scope);
            if sc.len > 0 { out.append(" scope=\""); out.append(sc); out.push('"'); }
            if cell.colspan > 1 { out.append(" colspan=\""); format(out, cell.colspan); out.push('"'); }
            if cell.rowspan > 1 { out.append(" rowspan=\""); format(out, cell.rowspan); out.push('"'); }
            out.push('>');
            md_inline_to_html(pool_get(store.pool[..], cell.md), base, embeds, pool, out, 0);
            out.append("</"); out.append(ctag); out.push('>');
        }
        out.append("</tr>");
    }
    if group != 0 {
        out.append("</"); out.append(table_section_name(group)); out.push('>');
    }
    out.append("</table>");
}

fn is_hr_line(line: const u8[:]) -> bool {
    let tr = trim_ws(line);
    if tr.len < 3 { return false; }
    let ch = tr[0];
    if ch != '-' && ch != '*' && ch != '_' { return false; }
    var cnt: i64 = 0;
    for i in tr.len {
        if tr[i] == ch { cnt += 1; }
        else if tr[i] != ' ' { return false; }
    }
    return cnt >= 3;
}

fn parse_ol_prefix(line: const u8[:]) -> bool, i64, i64 {
    var i: i64 = 0;
    while i < line.len && is_ascii_digit(line[i]) && i < 9 { i += 1; }
    if i == 0 || i + 1 >= line.len || line[i] != '.' || line[i + 1] != ' ' { return false, 0, 0; }
    var v: i64 = 0;
    for k in 0..i { v = v * 10 + (line[k] - '0'); }
    return true, v, i + 2;
}

fn is_ul_prefix(line: const u8[:]) -> bool {
    return line.len >= 2 && (line[0] == '-' || line[0] == '*' || line[0] == '+') && line[1] == ' ';
}

fn parse_marker_idx(line: const u8[:], marker_prefix: const u8[:]) -> i64 {
    let tr = trim_ws(line);
    if !starts_with(tr, marker_prefix) || !ends_with(tr, "-->") { return -1; }
    let digits = tr[marker_prefix.len..tr.len - 3];
    if digits.len == 0 { return -1; }
    var v: i64 = 0;
    for i in digits.len {
        if !is_ascii_digit(digits[i]) { return -1; }
        v = v * 10 + (digits[i] - '0');
    }
    return v;
}

fn emit_block_semantic_marker(store: const SemanticStore&, rec_idx: i64, base: const u8[:],
                              embeds: const EmbedItem[:], pool: const u8[:], out: u8[>..]&) {
    if rec_idx < 0 || rec_idx >= store.records.len { return; }
    let rec = store.records[rec_idx];
    if rec.is_diagram {
        out.append(pool_get(store.pool[..], rec.diagram));
    } else {
        render_table_markup_html(store, rec_idx, base, embeds, pool, out);
    }
}

// Formally verified HTML ATX heading level validator (`1..=6` -> `'1'..'6'`).
fn heading_level_digit(h: i64) -> u8
    requires 1 <= h && h <= 6
    ensures ascii_digit: result >= '1' && result <= '6'
{
    return ('0' + h) as! u8;
}

// Formally verified recursion depth guard for Markdown block nesting.
fn can_nest_further(depth: i64, max_depth: i64) -> bool
    requires 1 <= max_depth && max_depth <= 64
    ensures depth_guard: result == (0 <= depth && depth < max_depth)
{
    return depth >= 0 && depth < max_depth;
}

fn copy_within_buf(buf: u8[>..]&, s: i64, e: i64) {
    var k = s;
    while k < e {
        buf.push(buf[k]);
        k += 1;
    }
}

fn is_gfm_table_sep(line: const u8[:]) -> bool {
    let tr = trim_ws(line);
    if tr.len < 3 || find_bytes(tr, "-", 0) < 0 || find_bytes(tr, "|", 0) < 0 { return false; }
    var seg_count: i64 = 0;
    var i: i64 = 0;
    var end_i = tr.len;
    if tr[0] == '|' { i = 1; }
    if end_i > i && tr[end_i - 1] == '|' { end_i -= 1; }
    while i <= end_i {
        var j = i;
        while j < end_i && tr[j] != '|' { j += 1; }
        let seg = trim_ws(tr[i..j]);
        if seg.len == 0 { return false; }
        var p: i64 = 0;
        var q = seg.len;
        if seg[p] == ':' { p += 1; }
        if q > p && seg[q - 1] == ':' { q -= 1; }
        if q <= p { return false; }
        while p < q {
            if seg[p] != '-' { return false; }
            p += 1;
        }
        seg_count += 1;
        i = j + 1;
    }
    return seg_count >= 1;
}

fn emit_gfm_table_row(line: const u8[:], is_header: bool, base: const u8[:],
                      embeds: const EmbedItem[:], pool: const u8[:], out: u8[>..]&) {
    let tr = trim_ws(line);
    var i: i64 = 0;
    var end_i = tr.len;
    if i < end_i && tr[i] == '|' { i += 1; }
    if end_i > i && tr[end_i - 1] == '|' {
        // Only strip unescaped trailing pipe
        var bs: i64 = 0;
        var b = end_i - 2;
        while b >= i && tr[b] == '\\' { bs += 1; b -= 1; }
        if bs % 2 == 0 { end_i -= 1; }
    }
    let tag = if is_header { "th" } else { "td" };
    out.append("<tr>");
    var cell_buf: u8[>..] = [];
    while i <= end_i {
        var j = i;
        while j < end_i {
            if tr[j] == '\\' && j + 1 < end_i { j += 2; continue; }
            if tr[j] == '|' { break; }
            j += 1;
        }
        cell_buf.clear();
        let raw_cell = trim_ws(tr[i..j]);
        var k: i64 = 0;
        while k < raw_cell.len {
            if raw_cell[k] == '\\' && k + 1 < raw_cell.len && raw_cell[k + 1] == '|' {
                cell_buf.push('|');
                k += 2;
            } else {
                cell_buf.push(raw_cell[k]);
                k += 1;
            }
        }
        out.push('<'); out.append(tag); out.push('>');
        md_inline_to_html(cell_buf[..], base, embeds, pool, out, 0);
        out.append("</"); out.append(tag); out.push('>');
        if j >= end_i { break; }
        i = j + 1;
    }
    out.append("</tr>");
}

fn is_block_start_line(line: const u8[:], marker_prefix: const u8[:]) -> bool {
    if line.len == 0 { return false; }
    if line == "$$" || line[0] == '#' || line[0] == '>' || is_hr_line(line) || is_ul_prefix(line) {
        return true;
    }
    let f_sp, f_bt = count_leading_backticks(line);
    if f_bt >= 3 && f_sp <= 3 { return true; }
    let nol, _, _ = parse_ol_prefix(line);
    if nol { return true; }
    if marker_prefix.len > 0 && parse_marker_idx(line, marker_prefix) >= 0 { return true; }
    return false;
}

// Inspect a list item's unindented body `[s..e]` to decide between:
// mode 0 = simple inline (tight single item),
// mode 1 = tight lead inline `[s..lead_end]` + nested block `[split_pos..e]`,
// mode 2 = full block recursion `[s..e]` (loose item or starts directly with a block).
fn classify_list_item(buf: const u8[:], s: i64, e: i64, marker_prefix: const u8[:]) -> i32, i64, i64 {
    var pos = s;
    var first = true;
    while pos < e {
        let nl = find_bytes(buf[..e], "\n", pos);
        let lend = if nl < 0 { e } else { nl };
        let line = buf[pos..lend];
        let next_pos = if nl < 0 { e } else { nl + 1 };
        if is_blank(line) {
            if next_pos < e { return 2, s, s; }
        } else if is_block_start_line(line, marker_prefix) {
            if first { return 2, s, s; }
            let lead_end = if pos > s && buf[pos - 1] == '\n' { pos - 1 } else { pos };
            return 1, lead_end, pos;
        } else if next_pos < e && find_bytes(line, "|", 0) >= 0 {
            let nl2 = find_bytes(buf[..e], "\n", next_pos);
            let lend2 = if nl2 < 0 { e } else { nl2 };
            if is_gfm_table_sep(buf[next_pos..lend2]) {
                if first { return 2, s, s; }
                let lead_end = if pos > s && buf[pos - 1] == '\n' { pos - 1 } else { pos };
                return 1, lead_end, pos;
            }
        }
        first = false;
        pos = next_pos;
    }
    return 0, e, e;
}

// Append unindented list item continuation lines into `buf` starting after `first_start..first_end`.
// Returns new scan position in `[start..end]`.
fn push_list_item_to_buf(buf: u8[>..]&, first_start: i64, first_end: i64, after_first: i64, end: i64) -> i64 {
    copy_within_buf(buf, first_start, first_end);
    var pos = after_first;
    while pos < end {
        let nl = find_bytes(buf[..end], "\n", pos);
        let lend = if nl < 0 { end } else { nl };
        let llen = lend - pos;
        if llen == 0 {
            // Blank line continues list item only if followed by an indented line
            let nxt = if nl < 0 { end } else { nl + 1 };
            if nxt < end && (buf[nxt] == '\t' || (nxt + 1 < end && buf[nxt] == ' ' && buf[nxt + 1] == ' ')) {
                buf.push('\n');
                pos = nxt;
                continue;
            }
            break;
        }
        if buf[pos] == '\t' {
            buf.push('\n');
            copy_within_buf(buf, pos + 1, lend);
            pos = if nl < 0 { end } else { nl + 1 };
            continue;
        }
        if llen >= 2 && buf[pos] == ' ' && buf[pos + 1] == ' ' {
            buf.push('\n');
            copy_within_buf(buf, pos + 2, lend);
            pos = if nl < 0 { end } else { nl + 1 };
            continue;
        }
        break;
    }
    return pos;
}

// Block-level Markdown -> HTML compiler with true recursive nested blockquotes & lists
// and GFM pipe-table fallback (zero non-fixed locals live across recursion, K §7.8).
recursive fn md_blocks_to_html_buf(buf: u8[>..]&, start: i64, end: i64,
                                   marker_prefix: const u8[:],
                                   store: const SemanticStore&, base: const u8[:],
                                   embeds: const EmbedItem[:], pool: const u8[:],
                                   out: u8[>..]&, depth: i64) {
    if !can_nest_further(depth, 32) || start >= end { return; }
    var pos = start;
    while pos < end {
        let nl = find_bytes(buf[..end], "\n", pos);
        let lend = if nl < 0 { end } else { nl };
        let next_pos = if nl < 0 { end } else { nl + 1 };

        if is_blank(buf[pos..lend]) {
            pos = next_pos;
            continue;
        }

        // Semantic block marker (table or static SVG diagram)
        if marker_prefix.len > 0 {
            let mid = parse_marker_idx(buf[pos..lend], marker_prefix);
            if mid >= 0 {
                emit_block_semantic_marker(store, mid, base, embeds, pool, out);
                pos = next_pos;
                continue;
            }
        }

        // Fenced code block
        let f_sp, f_bt = count_leading_backticks(buf[pos..lend]);
        if f_bt >= 3 && f_sp <= 3 {
            let lang = trim_ws(buf[pos + f_sp + f_bt..lend]);
            out.append("<pre><code");
            if is_valid_lang_class(lang) {
                out.append(" class=\"language-");
                out.append(lang);
                out.push('"');
            }
            out.push('>');
            var p = next_pos;
            var first_line = true;
            while p < end {
                let cnl = find_bytes(buf[..end], "\n", p);
                let clend = if cnl < 0 { end } else { cnl };
                let cline = buf[p..clend];
                p = if cnl < 0 { end } else { cnl + 1 };
                let _, cbt = count_leading_backticks(cline);
                if cbt >= f_bt && trim_ws(cline).len == cbt { break; }
                if !first_line { out.push('\n'); }
                first_line = false;
                html_esc_text(cline, out);
            }
            out.append("</code></pre>");
            pos = p;
            continue;
        }

        // Display math block `$$\n...\n$$`
        if buf[pos..lend] == "$$" {
            let end_m = find_bytes(buf[..end], "\n$$", next_pos);
            if end_m >= next_pos {
                let block_end = end_m + 3;
                out.append("<p><span class=\"math\">");
                html_esc_text(buf[pos..block_end], out);
                out.append("</span></p>");
                pos = if block_end < end && buf[block_end] == '\n' { block_end + 1 } else { block_end };
                continue;
            }
        }

        // ATX Heading `# .. ######`
        if buf[pos] == '#' {
            var h: i64 = 0;
            while pos + h < lend && h < 6 && buf[pos + h] == '#' { h += 1; }
            if h >= 1 && h <= 6 && pos + h < lend && buf[pos + h] == ' ' {
                let hch = heading_level_digit(h);
                out.append("<h"); out.push(hch); out.push('>');
                md_inline_to_html(trim_ws(buf[pos + h + 1..lend]), base, embeds, pool, out, 0);
                out.append("</h"); out.push(hch); out.push('>');
                pos = next_pos;
                continue;
            }
        }

        // Horizontal rule
        if is_hr_line(buf[pos..lend]) {
            out.append("<hr>");
            pos = next_pos;
            continue;
        }

        // Plain GFM pipe table fallback (`| H1 | H2 |\n| --- | --- |\n| c1 | c2 |`)
        if next_pos < end && find_bytes(buf[pos..lend], "|", 0) >= 0 {
            let nl2 = find_bytes(buf[..end], "\n", next_pos);
            let lend2 = if nl2 < 0 { end } else { nl2 };
            if is_gfm_table_sep(buf[next_pos..lend2]) {
                out.append("<table><thead>");
                emit_gfm_table_row(buf[pos..lend], true, base, embeds, pool, out);
                out.append("</thead>");
                var p = if nl2 < 0 { end } else { nl2 + 1 };
                var opened_body = false;
                while p < end {
                    let rnl = find_bytes(buf[..end], "\n", p);
                    let rlend = if rnl < 0 { end } else { rnl };
                    let rline = buf[p..rlend];
                    if is_blank(rline) || find_bytes(rline, "|", 0) < 0 { break; }
                    if !opened_body { out.append("<tbody>"); opened_body = true; }
                    emit_gfm_table_row(rline, false, base, embeds, pool, out);
                    p = if rnl < 0 { end } else { rnl + 1 };
                }
                if opened_body { out.append("</tbody>"); }
                out.append("</table>");
                pos = p;
                continue;
            }
        }

        // True recursive Blockquote `> ...`
        if buf[pos] == '>' {
            let sub_start = buf.len;
            var qpos = pos;
            while qpos < end {
                let qnl = find_bytes(buf[..end], "\n", qpos);
                let qlend = if qnl < 0 { end } else { qnl };
                if qpos >= qlend || buf[qpos] != '>' { break; }
                if buf.len > sub_start { buf.push('\n'); }
                let strip_from = if qpos + 1 < qlend && buf[qpos + 1] == ' ' { qpos + 2 } else { qpos + 1 };
                copy_within_buf(buf, strip_from, qlend);
                qpos = if qnl < 0 { end } else { qnl + 1 };
            }
            let sub_end = buf.len;
            out.append("<blockquote>");
            md_blocks_to_html_buf(buf, sub_start, sub_end, marker_prefix, store, base, embeds, pool, out, depth + 1);
            out.append("</blockquote>");
            buf.resize(sub_start);
            pos = qpos;
            continue;
        }

        // True recursive Unordered list `- ` / `* ` / `+ `
        if is_ul_prefix(buf[pos..lend]) {
            out.append("<ul>");
            var p = pos;
            while p < end {
                let lnl = find_bytes(buf[..end], "\n", p);
                let llend = if lnl < 0 { end } else { lnl };
                if !is_ul_prefix(buf[p..llend]) { break; }
                let after_l = if lnl < 0 { end } else { lnl + 1 };
                let sub_start = buf.len;
                p = push_list_item_to_buf(buf, p + 2, llend, after_l, end);
                let sub_end = buf.len;
                let mode, lead_end, split_pos = classify_list_item(buf[..], sub_start, sub_end, marker_prefix);
                out.append("<li>");
                if mode == 0 {
                    md_inline_to_html(buf[sub_start..sub_end], base, embeds, pool, out, 0);
                } else if mode == 1 {
                    if lead_end > sub_start {
                        md_inline_to_html(buf[sub_start..lead_end], base, embeds, pool, out, 0);
                    }
                    md_blocks_to_html_buf(buf, split_pos, sub_end, marker_prefix, store, base, embeds, pool, out, depth + 1);
                } else {
                    md_blocks_to_html_buf(buf, sub_start, sub_end, marker_prefix, store, base, embeds, pool, out, depth + 1);
                }
                out.append("</li>");
                buf.resize(sub_start);
            }
            out.append("</ul>");
            pos = p;
            continue;
        }

        // True recursive Ordered list `N. `
        let is_ol, ol_start, ol_off = parse_ol_prefix(buf[pos..lend]);
        if is_ol {
            out.append("<ol");
            if ol_start != 1 { out.append(" start=\""); format(out, ol_start); out.push('"'); }
            out.push('>');
            var p = pos;
            while p < end {
                let lnl = find_bytes(buf[..end], "\n", p);
                let llend = if lnl < 0 { end } else { lnl };
                let ok2, _, off2 = parse_ol_prefix(buf[p..llend]);
                if !ok2 { break; }
                let after_l = if lnl < 0 { end } else { lnl + 1 };
                let sub_start = buf.len;
                p = push_list_item_to_buf(buf, p + off2, llend, after_l, end);
                let sub_end = buf.len;
                let mode, lead_end, split_pos = classify_list_item(buf[..], sub_start, sub_end, marker_prefix);
                out.append("<li>");
                if mode == 0 {
                    md_inline_to_html(buf[sub_start..sub_end], base, embeds, pool, out, 0);
                } else if mode == 1 {
                    if lead_end > sub_start {
                        md_inline_to_html(buf[sub_start..lead_end], base, embeds, pool, out, 0);
                    }
                    md_blocks_to_html_buf(buf, split_pos, sub_end, marker_prefix, store, base, embeds, pool, out, depth + 1);
                } else {
                    md_blocks_to_html_buf(buf, sub_start, sub_end, marker_prefix, store, base, embeds, pool, out, depth + 1);
                }
                out.append("</li>");
                buf.resize(sub_start);
            }
            out.append("</ol>");
            pos = p;
            continue;
        }

        // Ordinary paragraph: collect until blank line or block start
        var p_end = next_pos;
        var last_end = lend;
        while p_end < end {
            let nnl = find_bytes(buf[..end], "\n", p_end);
            let nle = if nnl < 0 { end } else { nnl };
            let nline = buf[p_end..nle];
            if is_blank(nline) || is_block_start_line(nline, marker_prefix) { break; }
            let nnext = if nnl < 0 { end } else { nnl + 1 };
            if nnext < end && find_bytes(nline, "|", 0) >= 0 {
                let nnl2 = find_bytes(buf[..end], "\n", nnext);
                let nle2 = if nnl2 < 0 { end } else { nnl2 };
                if is_gfm_table_sep(buf[nnext..nle2]) { break; }
            }
            last_end = nle;
            p_end = nnext;
        }
        out.append("<p>");
        md_inline_to_html(buf[pos..last_end], base, embeds, pool, out, 0);
        out.append("</p>");
        pos = p_end;
    }
}

fn render_md_fragment(md_src: const u8[:], store: const SemanticStore&, use_records: bool,
                      base: const u8[:], embeds: const EmbedItem[:], pool: const u8[:], out: u8[>..]&) {
    if md_src.len == 0 { return; }
    var marker_prefix: u8[>..] = [];
    var rewritten: u8[>..] = [];

    if use_records && store.records.len > 0 {
        marker_prefix.append("<!--wx-block-");
        while contains_bytes(md_src, marker_prefix[..]) {
            marker_prefix.push('_');
        }
        var cursor: i64 = 0;
        for ri in store.records.len {
            let needle = pool_get(store.pool[..], store.records[ri].source);
            if needle.len == 0 { continue; }
            let at = find_bytes(md_src, needle, cursor);
            if at < 0 || (at > 0 && md_src[at - 1] != '\n') { continue; }
            rewritten.append(md_src[cursor..at]);
            rewritten.append(marker_prefix[..]);
            format(rewritten, ri);
            rewritten.append("-->");
            cursor = at + needle.len;
        }
        rewritten.append(md_src[cursor..]);
    } else {
        rewritten.append(md_src);
    }

    let init_end = rewritten.len;
    md_blocks_to_html_buf(rewritten, 0, init_end, marker_prefix[..], store, base, embeds, pool, out, 0);
}

// Mirrors `documentHtml(body, notes, media, base, records)` in `document-html.js`.
fn document_to_html(body_md: const u8[:], notes: const FootnoteItem[:], embeds: const EmbedItem[:],
                    pool: const u8[:], base: const u8[:], store: const SemanticStore&, out: u8[>..]&) {
    out.clear();
    render_md_fragment(body_md, store, true, base, embeds, pool, out);
    if notes.len > 0 {
        out.append("<section class=\"footnotes\"><ol>");
        for note in notes {
            out.append("<li id=\"fn-");
            format(out, note.number);
            out.append("\">");
            render_md_fragment(pool_get(pool, note.markdown), store, false, base, embeds, pool, out);
            out.append("</li>");
        }
        out.append("</ol></section>");
    }
    let tr = trim_ws(out[..]);
    if tr.len != out.len {
        var tmp: u8[>..] = [];
        tmp.append(tr);
        out.clear();
        out.append(tmp[..]);
    }
}
