// Shared DOM query, URL, Markdown escape, code fence, and whitespace helpers for rich document extraction.
// Mirrors `packages/dom-extractor/src/document-utils.js`.
namespace kxtract;

import std;
import url;

// --- DOM traversal & class helpers ------------------------------------------

fn dom_has_class(tree: const DomTree&, idx: i64, cls_name: const u8[:]) -> bool {
    if idx < 0 || idx >= tree.nodes.len || tree.nodes[idx].is_text { return false; }
    let cls = node_attr_or(tree, idx, "class");
    if cls.len < cls_name.len { return false; }
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        if i - s == cls_name.len && cls[s..i] == cls_name { return true; }
    }
    return false;
}

fn dom_has_class_icase(tree: const DomTree&, idx: i64, cls_name: const u8[:]) -> bool {
    if idx < 0 || idx >= tree.nodes.len || tree.nodes[idx].is_text { return false; }
    let cls = node_attr_or(tree, idx, "class");
    if cls.len < cls_name.len { return false; }
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        if i - s == cls_name.len && ascii_eq_icase(cls[s..i], cls_name) { return true; }
    }
    return false;
}

fn dom_has_class_prefix(tree: const DomTree&, idx: i64, prefix: const u8[:]) -> bool {
    if idx < 0 || idx >= tree.nodes.len || tree.nodes[idx].is_text { return false; }
    let cls = node_attr_or(tree, idx, "class");
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        if i - s >= prefix.len && starts_with(cls[s..i], prefix) { return true; }
    }
    return false;
}

fn str_has_token_sep_icase(haystack: const u8[:], tok: const u8[:]) -> bool {
    if tok.len == 0 || haystack.len < tok.len { return false; }
    var pos: i64 = 0;
    while pos <= haystack.len - tok.len {
        let hit = find_bytes_icase(haystack, tok, pos);
        if hit < 0 { return false; }
        let l_ok = hit == 0 || is_ascii_ws(haystack[hit - 1]) || haystack[hit - 1] == '_' || haystack[hit - 1] == '-';
        let end = hit + tok.len;
        let r_ok = end == haystack.len || is_ascii_ws(haystack[end]) || haystack[end] == '_' || haystack[end] == '-';
        if l_ok && r_ok { return true; }
        pos = hit + 1;
    }
    return false;
}

fn str_has_ws_token(haystack: const u8[:], tok: const u8[:], icase: bool = false) -> bool {
    var i: i64 = 0;
    while i < haystack.len {
        while i < haystack.len && is_ascii_ws(haystack[i]) { i += 1; }
        let s = i;
        while i < haystack.len && !is_ascii_ws(haystack[i]) { i += 1; }
        if i - s == tok.len {
            if icase {
                if ascii_eq_icase(haystack[s..i], tok) { return true; }
            } else if haystack[s..i] == tok {
                return true;
            }
        }
    }
    return false;
}

fn dom_is_ancestor_of(tree: const DomTree&, anc: i64, node: i64) -> bool {
    if anc < 0 || node < 0 { return false; }
    var cur = tree.nodes[node].parent;
    while cur >= 0 {
        if cur == anc { return true; }
        cur = tree.nodes[cur].parent;
    }
    return false;
}

fn dom_elem_child_count(tree: const DomTree&, idx: i64) -> i64 {
    var cnt: i64 = 0;
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text { cnt += 1; }
        ch = tree.nodes[ch].next_sibling;
    }
    return cnt;
}

fn dom_first_elem_child(tree: const DomTree&, idx: i64) -> i64 {
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text { return ch; }
        ch = tree.nodes[ch].next_sibling;
    }
    return -1;
}

fn dom_next_elem_sibling(tree: const DomTree&, idx: i64) -> i64 {
    var s = tree.nodes[idx].next_sibling;
    while s >= 0 {
        if !tree.nodes[s].is_text { return s; }
        s = tree.nodes[s].next_sibling;
    }
    return -1;
}

fn dom_has_elem_child_tag(tree: const DomTree&, idx: i64, tag: const u8[:]) -> bool {
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && node_tag(tree, ch) == tag { return true; }
        ch = tree.nodes[ch].next_sibling;
    }
    return false;
}

fn dom_find_elem_child_tag(tree: const DomTree&, idx: i64, tag: const u8[:]) -> i64 {
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        if !tree.nodes[ch].is_text && node_tag(tree, ch) == tag { return ch; }
        ch = tree.nodes[ch].next_sibling;
    }
    return -1;
}

fn dom_norm_text(tree: const DomTree&, idx: i64, out: u8[>..]&) {
    var raw: u8[>..] = [];
    dom_raw_text(tree, idx, raw);
    clean_ws_into(raw[..], out);
}

fn has_letter_or_digit(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < s.len {
        let cp, n = utf8_decode_at(s, i);
        if n <= 0 { break; }
        if is_unicode_letter_or_digit(cp) { return true; }
        i += n;
    }
    return false;
}

// --- URL normalization matching `urlOf` in `document-utils.js` --------------

fn append_pct_hex(b: u8, out: u8[>..]&) {
    let hex = "0123456789abcdef";
    out.push('%');
    out.push(hex[(b >> 4) & 15]);
    out.push(hex[b & 15]);
}

fn url_of_doc(raw_in: const u8[:], base: const u8[:], is_link: bool, out: u8[>..]&) -> bool {
    out.clear();
    var s: u8[>..] = [];
    let trimmed = trim_ws(raw_in);
    for i in trimmed.len {
        let c = trimmed[i];
        if c >= 0x20 && c != 0x7F { s.push(c); }
    }
    if s.len == 0 { return false; }

    let ss = s[..];
    if ss[0] == '#' {
        if !is_link { return false; }
        for i in ss.len {
            let c = ss[i];
            if is_ascii_ws(c) || c == '(' || c == ')' || c == '<' || c == '>' || c == '\\' || c == '"' {
                append_pct_hex(c, out);
            } else {
                out.push(c);
            }
        }
        return true;
    }

    var resolved: u8[>..] = [];
    let has_abs = starts_with_icase(ss, "http://") || starts_with_icase(ss, "https://") || starts_with(ss, "//");
    let eff_base = if base.len > 0 { base } else { "https://relative.invalid/" };
    if starts_with_icase(ss, "mailto:") {
        if !is_link { return false; }
        resolved.append(ss);
    } else if starts_with_icase(ss, "http://") || starts_with_icase(ss, "https://") {
        var u = url::Url { .. };
        if !url::parse(ss, u) { return false; }
        resolved.append(ss);
    } else if starts_with(ss, "//") {
        let colon = find_bytes(eff_base, ":", 0);
        if colon <= 0 { return false; }
        resolved.append(eff_base[..colon + 1]);
        resolved.append(ss);
        var u = url::Url { .. };
        if !url::parse(resolved[..], u) { return false; }
    } else {
        // Check for disallowed scheme before slash/question/hash
        for i in ss.len {
            let c = ss[i];
            if c == '/' || c == '?' || c == '#' { break; }
            if c == ':' { return false; }
        }
        if !url::resolve(eff_base, ss, resolved) { return false; }
        if base.len == 0 && !has_abs {
            resolved.clear();
            resolved.append(ss);
        }
    }

    if !starts_with_icase(resolved[..], "http://") && !starts_with_icase(resolved[..], "https://") &&
       !(is_link && starts_with_icase(resolved[..], "mailto:")) && base.len > 0 {
        return false;
    }

    for i in resolved.len {
        let c = resolved[i];
        if is_ascii_ws(c) || c == '(' || c == ')' || c == '<' || c == '>' || c == '\\' || c == '"' {
            append_pct_hex(c, out);
        } else {
            out.push(c);
        }
    }
    return out.len > 0;
}

// --- Markdown escaping, delimiters & cleanup --------------------------------

// Formally verified minimum backtick fence/span delimiter length given max backtick run.
fn md_fence_from_max_run(max_run: i64, min_len: i64) -> i64
    requires max_run >= 0 && max_run <= 1000000 && min_len >= 1 && min_len <= 64
    ensures valid_delim: result >= min_len && result > max_run
{
    if max_run + 1 > min_len { return max_run + 1; }
    return min_len;
}

fn md_delimiter_len(s: const u8[:], min_len: i64 = 1) -> i64 {
    var max_run: i64 = 0;
    var run: i64 = 0;
    for i in s.len {
        if s[i] == '`' {
            run += 1;
            if run > max_run { max_run = run; }
        } else {
            run = 0;
        }
    }
    if max_run > 1000000 { max_run = 1000000; }
    let clamped_min = if min_len < 1 { 1 } else if min_len > 64 { 64 } else { min_len };
    return md_fence_from_max_run(max_run, clamped_min);
}

fn is_email_char(c: u8) -> bool {
    return is_ascii_alnum(c) || c == '.' || c == '+' || c == '-' || c == '_';
}

fn md_escape_into(s: const u8[:], out: u8[>..]&) {
    var i: i64 = 0;
    while i < s.len {
        let c = s[i];
        if c == '<' {
            // Preserve `<user@domain.tld>` autolinks
            var j = i + 1;
            var saw_at = false;
            var ok = true;
            while j < s.len && s[j] != '>' {
                if s[j] == '@' {
                    if saw_at || j == i + 1 { ok = false; break; }
                    saw_at = true;
                } else if !is_email_char(s[j]) {
                    ok = false;
                    break;
                }
                j += 1;
            }
            if ok && saw_at && j < s.len && s[j] == '>' && j > i + 3 {
                out.append(s[i..j + 1]);
                i = j + 1;
                continue;
            }
            out.append("&lt;");
        } else if c == '>' {
            out.append("&gt;");
        } else if c == '\\' || c == '`' || c == '*' || c == '_' || c == '[' || c == ']' {
            out.push('\\');
            out.push(c);
        } else {
            out.push(c);
        }
        i += 1;
    }
}

fn append_block_wrap(s: const u8[:], out: u8[>..]&) {
    if s.len == 0 { return; }
    out.append("\n\n");
    out.append(s);
    out.append("\n\n");
}

fn clean_plain_into(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    // Collapse `[ \t]*\n[ \t]*` -> `\n`, `[ \t]+` -> ` `, `\n{3,}` -> `\n\n`, then trim.
    var tmp: u8[>..] = [];
    var i: i64 = 0;
    while i < raw.len {
        let c = raw[i];
        if c == '\r' {
            i += 1;
            continue;
        }
        if c == '\n' {
            while tmp.len > 0 && (tmp[tmp.len - 1] == ' ' || tmp[tmp.len - 1] == '\t') {
                tmp.pop();
            }
            tmp.push('\n');
            i += 1;
            while i < raw.len && (raw[i] == ' ' || raw[i] == '\t') { i += 1; }
        } else if c == ' ' || c == '\t' {
            if tmp.len == 0 || tmp[tmp.len - 1] != ' ' {
                tmp.push(' ');
            }
            i += 1;
        } else {
            tmp.push(c);
            i += 1;
        }
    }
    var nl_run: i64 = 0;
    var tmp2: u8[>..] = [];
    for k in tmp.len {
        if tmp[k] == '\n' {
            nl_run += 1;
            if nl_run <= 2 { tmp2.push('\n'); }
        } else {
            nl_run = 0;
            tmp2.push(tmp[k]);
        }
    }
    out.append(trim_ws(tmp2[..]));
}

fn is_list_item_line(line: const u8[:]) -> bool {
    if line.len >= 2 && (line[0] == '-' || line[0] == '+' || line[0] == '*') && line[1] == ' ' {
        return true;
    }
    var i: i64 = 0;
    while i < line.len && is_ascii_digit(line[i]) { i += 1; }
    if i > 0 && i + 1 < line.len && line[i] == '.' && line[i + 1] == ' ' { return true; }
    return false;
}

fn is_quote_only_line(line: const u8[:]) -> bool {
    var i: i64 = 0;
    var saw = false;
    while i + 1 < line.len && line[i] == '>' && line[i + 1] == ' ' {
        saw = true;
        i += 2;
    }
    if !saw { return false; }
    while i < line.len && line[i] == ' ' { i += 1; }
    return i == line.len;
}

fn count_leading_backticks(line: const u8[:]) -> i64, i64 {
    var sp: i64 = 0;
    while sp < line.len && line[sp] == ' ' { sp += 1; }
    var bt: i64 = 0;
    while sp + bt < line.len && line[sp + bt] == '`' { bt += 1; }
    if bt >= 3 { return sp, bt; }
    return 0, 0;
}

fn normalize_md_line(line: const u8[:], out: u8[>..]&) {
    out.clear();
    if is_quote_only_line(line) {
        out.append(line);
        return;
    }
    // Strip leading spaces if followed by non-ws
    var s_idx: i64 = 0;
    while s_idx < line.len && line[s_idx] == ' ' { s_idx += 1; }
    let src = if s_idx < line.len { line[s_idx..] } else { line };
    // Remove space before `,` or `.` outside `$...$` unless preceded by `:` or `$`
    var buf: u8[>..] = [];
    var i: i64 = 0;
    while i < src.len {
        if src[i] == '$' {
            let end_d = find_bytes(src, "$", i + 1);
            if end_d > i + 1 && end_d - i <= 8192 {
                buf.append(src[i..end_d + 1]);
                i = end_d + 1;
                continue;
            }
        }
        if src[i] == ' ' {
            var sp_end = i;
            while sp_end < src.len && src[sp_end] == ' ' { sp_end += 1; }
            if sp_end < src.len && (src[sp_end] == ',' || src[sp_end] == '.') {
                let prev_special = i > 0 && (src[i - 1] == ':' || src[i - 1] == '$');
                if !prev_special {
                    buf.push(src[sp_end]);
                    i = sp_end + 1;
                    continue;
                }
            }
            // Collapse ` {2,}` before right smart quote `”` or `’`
            if sp_end - i >= 2 && sp_end + 2 < src.len &&
               src[sp_end] == 0xE2 && src[sp_end + 1] == 0x80 && (src[sp_end + 2] == 0x9D || src[sp_end + 2] == 0x99) {
                buf.push(' ');
                i = sp_end;
                continue;
            }
        }
        buf.push(src[i]);
        i += 1;
    }
    // Trailing space cleanup: ` {3,}$` -> ``, single trailing ` ` (not preceded by space) -> ``
    var end = buf.len;
    var trail_sp: i64 = 0;
    while end - trail_sp > 0 && buf[end - 1 - trail_sp] == ' ' { trail_sp += 1; }
    if trail_sp >= 3 || trail_sp == 1 {
        end -= trail_sp;
    }
    out.append(buf[..end]);
}

fn normalize_markdown(md_in: const u8[:], out: u8[>..]&) {
    out.clear();
    let trimmed = trim_ws(md_in);
    if trimmed.len == 0 { return; }

    var line_pool: u8[>..] = [];
    var line_spans: Span[>..] = [];
    var norm_buf: u8[>..] = [];
    var in_math = false;
    var fence: i64 = 0;
    var blank = false;

    var pos: i64 = 0;
    while pos <= trimmed.len {
        let nl = find_bytes(trimmed, "\n", pos);
        let lend = if nl < 0 { trimmed.len } else { nl };
        let line = trimmed[pos..lend];
        pos = if nl < 0 { trimmed.len + 1 } else { nl + 1 };

        let m_sp, m_bt = count_leading_backticks(line);
        if fence > 0 {
            line_spans.push(pool_push(line_pool, line));
            if m_bt >= fence && trim_ws(line).len == m_bt { fence = 0; }
            continue;
        }
        if m_bt >= 3 {
            if blank && m_sp == 0 && line_spans.len >= 2 {
                let prev2 = pool_get(line_pool[..], line_spans[line_spans.len - 2]);
                if is_list_item_line(prev2) {
                    line_spans.pop();
                }
            }
            fence = m_bt;
        }
        if line == "$$" {
            if !in_math && blank && line_spans.len >= 2 {
                let prev2 = pool_get(line_pool[..], line_spans[line_spans.len - 2]);
                if prev2 == "$$" {
                    line_spans[line_spans.len - 1] = pool_push(line_pool, " ");
                }
            }
            line_spans.push(pool_push(line_pool, line));
            blank = false;
            in_math = !in_math;
            continue;
        }
        if in_math {
            line_spans.push(pool_push(line_pool, line));
            continue;
        }
        if line == "  " {
            var keep_two = false;
            if line_spans.len >= 1 {
                let prev1 = pool_get(line_pool[..], line_spans[line_spans.len - 1]);
                if ends_with(prev1, "  ") { keep_two = true; }
            }
            if !keep_two && blank && line_spans.len >= 2 {
                let prev2 = pool_get(line_pool[..], line_spans[line_spans.len - 2]);
                if ends_with(prev2, "|") { keep_two = true; }
            }
            if keep_two {
                let last = if line_spans.len > 0 { pool_get(line_pool[..], line_spans[line_spans.len - 1]) } else { "" };
                if last != "  " { line_spans.push(pool_push(line_pool, line)); }
                continue;
            }
        }
        if is_blank(line) {
            if !blank {
                line_spans.push(Span { .. });
                blank = true;
            }
        } else {
            normalize_md_line(line, norm_buf);
            line_spans.push(pool_push(line_pool, norm_buf[..]));
            blank = false;
        }
    }

    for i in line_spans.len {
        if i > 0 { out.push('\n'); }
        out.append(pool_get(line_pool[..], line_spans[i]));
    }
}

fn is_tab_expand_lang(lang: const u8[:]) -> bool {
    return ascii_eq_icase(lang, "js") || ascii_eq_icase(lang, "javascript") ||
           ascii_eq_icase(lang, "ts") || ascii_eq_icase(lang, "typescript") ||
           ascii_eq_icase(lang, "json") || ascii_eq_icase(lang, "css") ||
           ascii_eq_icase(lang, "java") || ascii_eq_icase(lang, "c") ||
           ascii_eq_icase(lang, "cpp") || ascii_eq_icase(lang, "csharp") ||
           ascii_eq_icase(lang, "go");
}

fn code_has_leading_tab(code: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos < code.len {
        var i = pos;
        while i < code.len && code[i] == ' ' { i += 1; }
        if i < code.len && code[i] == '\t' { return true; }
        let nl = find_bytes(code, "\n", pos);
        if nl < 0 { break; }
        pos = nl + 1;
    }
    return false;
}

fn code_has_multiline_str_hazard(code: const u8[:]) -> bool {
    if contains_bytes(code, "`") || contains_bytes(code, "\"\"\"") ||
       contains_bytes(code, "@\"") || contains_bytes(code, "R\"") ||
       contains_bytes(code, "\\\n") || contains_bytes(code, "\\\r\n") {
        return true;
    }
    return false;
}

fn expand_leading_tabs_4(code: const u8[:], out: u8[>..]&) {
    out.clear();
    var pos: i64 = 0;
    while pos <= code.len {
        let nl = find_bytes(code, "\n", pos);
        let lend = if nl < 0 { code.len } else { nl };
        let line = code[pos..lend];
        var i: i64 = 0;
        var col: i64 = 0;
        while i < line.len && (line[i] == ' ' || line[i] == '\t') {
            if line[i] == '\t' {
                let add = 4 - (col % 4);
                for _ in 0..add { out.push(' '); }
                col += add;
            } else {
                out.push(' ');
                col += 1;
            }
            i += 1;
        }
        out.append(line[i..]);
        if nl >= 0 { out.push('\n'); pos = nl + 1; } else { break; }
    }
}

// Mirrors `codePreview(md, blocks)` in `document-utils.js`.
fn apply_code_preview(md: const u8[:], blocks: const CodeBlockItem[:], pool: const u8[:], out: u8[>..]&) {
    out.clear();
    if !contains_bytes(md, "\t") {
        out.append(md);
        return;
    }
    var cursor: i64 = 0;
    var needle: u8[>..] = [];
    var display: u8[>..] = [];
    for blk in blocks {
        let lang = pool_get(pool, blk.language);
        let code = pool_get(pool, blk.code);
        if !is_tab_expand_lang(lang) || !code_has_leading_tab(code) || code_has_multiline_str_hazard(code) {
            continue;
        }
        let flen = md_delimiter_len(code, 3);
        needle.clear();
        for _ in 0..flen { needle.push('`'); }
        needle.append(lang);
        needle.push('\n');
        let prefix_len = needle.len;
        needle.append(code);
        needle.push('\n');
        for _ in 0..flen { needle.push('`'); }

        let at = find_bytes(md, needle[..], cursor);
        if at < 0 || (at > 0 && md[at - 1] != '\n') { continue; }
        let start = at + prefix_len;
        expand_leading_tabs_4(code, display);
        out.append(md[cursor..start]);
        out.append(display[..]);
        cursor = start + code.len;
    }
    out.append(md[cursor..]);
}

// --- Code block language & clean source extraction (`fenced`) ---------------

fn is_valid_code_lang_char(c: u8) -> bool {
    return is_ascii_alnum(c) || c == '_' || c == '#' || c == '+' || c == '.' || c == '-';
}

fn find_lang_in_class(cls: const u8[:], out: u8[>..]&) -> bool {
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        let tok = cls[s..i];
        var pref: i64 = 0;
        if starts_with(tok, "language-") && tok.len > 9 { pref = 9; }
        else if starts_with(tok, "lang-") && tok.len > 5 { pref = 5; }
        if pref > 0 {
            var e = pref;
            while e < tok.len && is_valid_code_lang_char(tok[e]) { e += 1; }
            if e > pref {
                out.clear();
                out.append(tok[pref..e]);
                return true;
            }
        }
    }
    return false;
}

fn is_code_gutter_class(cls: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        let tok = cls[s..i];
        if starts_with_icase(tok, "lineno") || ascii_eq_icase(tok, "code__header") ||
           ascii_eq_icase(tok, "hover-container") || ascii_eq_icase(tok, "line-numbers-rows") ||
           ascii_eq_icase(tok, "line-number-rows") || ascii_eq_icase(tok, "gutter") ||
           ascii_eq_icase(tok, "rouge-gutter") || ascii_eq_icase(tok, "ln") ||
           ascii_eq_icase(tok, "lnt") || ascii_eq_icase(tok, "hljs-ln-numbers") {
            return true;
        }
    }
    return false;
}

fn is_digits_only_ws(s: const u8[:]) -> bool {
    let tr = trim_ws(s);
    if tr.len == 0 { return false; }
    for i in tr.len { if !is_ascii_digit(tr[i]) { return false; } }
    return true;
}

recursive fn fenced_raw_walk(tree: const DomTree&, idx: i64, out: u8[>..]&, lang_out: u8[>..]&, depth: i64) {
    if depth > 160 { return; }
    if tree.nodes[idx].is_text {
        out.append(node_tag(tree, idx));
        return;
    }
    let tag = node_tag(tree, idx);
    if tag == "br" { out.push('\n'); return; }
    let cls = node_attr_or(tree, idx, "class");
    if tag == "script" || tag == "style" || tag == "button" || tag == "svg" || is_code_gutter_class(cls) {
        return;
    }
    let style = node_attr_or(tree, idx, "style");
    if contains_icase(style, "user-select:") && contains_icase(style, "none") ||
       contains_bytes(cls, "select-none") || contains_bytes(cls, "text-primary-44") {
        var check_digits = false;
        {
            var tbuf: u8[>..] = [];
            dom_raw_text(tree, idx, tbuf);
            check_digits = is_digits_only_ws(tbuf[..]);
        }
        if check_digits { return; }
    }
    if lang_out.len == 0 {
        let dl = node_attr_or(tree, idx, "data-lang");
        if dl.len > 0 { lang_out.append(dl); }
        else { let _ = find_lang_in_class(cls, lang_out); }
    }
    let before = out.len;
    var ch = tree.nodes[idx].first_child;
    while ch >= 0 {
        fenced_raw_walk(tree, ch, out, lang_out, depth + 1);
        ch = tree.nodes[ch].next_sibling;
    }
    if tag == "tr" || contains_bytes(cls, "ec-line") || contains_bytes(cls, "flex-row") {
        while out.len > before && (out[out.len - 1] == ' ' || out[out.len - 1] == '\t') { out.pop(); }
        out.push('\n');
    }
}

fn extract_fenced_code(tree: const DomTree&, idx: i64, lang_out: u8[>..]&, code_out: u8[>..]&) -> bool {
    lang_out.clear();
    code_out.clear();
    let cls = node_attr_or(tree, idx, "class");
    let l1 = node_attr_or(tree, idx, "language");
    let l2 = node_attr_or(tree, idx, "data-lang");
    let l3 = node_attr_or(tree, idx, "data-language");
    if l1.len > 0 { lang_out.append(l1); }
    else if l2.len > 0 { lang_out.append(l2); }
    else if l3.len > 0 { lang_out.append(l3); }
    else if !find_lang_in_class(cls, lang_out) && dom_has_class(tree, idx, "lean") {
        lang_out.append("lean");
    }
    if lang_out.len == 0 {
        var p = tree.nodes[idx].parent;
        while p > 0 {
            let pc = node_attr_or(tree, p, "class");
            if find_lang_in_class(pc, lang_out) { break; }
            p = tree.nodes[p].parent;
        }
    }

    var raw: u8[>..] = [];
    fenced_raw_walk(tree, idx, raw, lang_out, 0);

    // Strip single leading `\n` and trailing `\n+`
    var lo: i64 = 0;
    if raw.len > 0 && raw[0] == '\n' { lo = 1; }
    var hi = raw.len;
    while hi > lo && raw[hi - 1] == '\n' { hi -= 1; }
    if hi <= lo { return false; }

    var body: u8[>..] = [];
    if node_tag(tree, idx) == "table" {
        var pos = lo;
        while pos < hi {
            let nl = find_bytes(raw[..hi], "\n", pos);
            let lend = if nl < 0 { hi } else { nl };
            if !is_blank(raw[pos..lend]) {
                if body.len > 0 { body.push('\n'); }
                body.append(raw[pos..lend]);
            }
            pos = if nl < 0 { hi } else { nl + 1 };
        }
    } else {
        body.append(raw[lo..hi]);
    }

    if is_blank(body[..]) { return false; }
    if lang_out[..] == "plaintext" || starts_with(lang_out[..], "highlight-source-") {
        lang_out.clear();
    }
    // Validate language token `^[\w#+.-]{1,40}$`
    if lang_out.len > 40 { lang_out.clear(); }
    for i in lang_out.len {
        if !is_valid_code_lang_char(lang_out[i]) { lang_out.clear(); break; }
    }
    code_out.append(body[..]);
    return true;
}

// Word count matching `document-metadata.js` (`words(body)` — CJK-aware fallback).
fn count_words_doc(body: const u8[:]) -> i64 {
    if body.len == 0 { return 0; }
    var has_cjk = false;
    var i: i64 = 0;
    while i < body.len {
        let cp, n = utf8_decode_at(body, i);
        if n <= 0 { break; }
        if is_cjk_cp(cp) { has_cjk = true; break; }
        i += n;
    }
    if !has_cjk { return word_count(body); }
    var total: i64 = 0;
    var in_ascii = false;
    i = 0;
    while i < body.len {
        let cp, n = utf8_decode_at(body, i);
        if n <= 0 { break; }
        if is_cjk_cp(cp) {
            total += 1;
            in_ascii = false;
        } else if is_unicode_letter_or_digit(cp) {
            if !in_ascii { total += 1; in_ascii = true; }
        } else {
            in_ascii = false;
        }
        i += n;
    }
    return total;
}
