// MathML, MathJax CHTML, KaTeX, script, and delimited TeX equation extractor.
// Mirrors `packages/dom-extractor/src/equations.js`.
namespace kxtract;

import std;
import url;

fn unicode_math_cmd(cp: u32) -> const u8[:] {
    // Greek lowercase
    if cp == 0x03B1 { return "alpha"; }
    if cp == 0x03B2 { return "beta"; }
    if cp == 0x03B3 { return "gamma"; }
    if cp == 0x03B4 { return "delta"; }
    if cp == 0x03B5 { return "epsilon"; }
    if cp == 0x03B6 { return "zeta"; }
    if cp == 0x03B7 { return "eta"; }
    if cp == 0x03B8 { return "theta"; }
    if cp == 0x03B9 { return "iota"; }
    if cp == 0x03BA { return "kappa"; }
    if cp == 0x03BB { return "lambda"; }
    if cp == 0x03BC { return "mu"; }
    if cp == 0x03BD { return "nu"; }
    if cp == 0x03BE { return "xi"; }
    if cp == 0x03C0 { return "pi"; }
    if cp == 0x03C1 { return "rho"; }
    if cp == 0x03C3 { return "sigma"; }
    if cp == 0x03C4 { return "tau"; }
    if cp == 0x03C5 { return "upsilon"; }
    if cp == 0x03C6 { return "phi"; }
    if cp == 0x03C7 { return "chi"; }
    if cp == 0x03C8 { return "psi"; }
    if cp == 0x03C9 { return "omega"; }
    // Greek uppercase
    if cp == 0x0393 { return "Gamma"; }
    if cp == 0x0394 { return "Delta"; }
    if cp == 0x0398 { return "Theta"; }
    if cp == 0x039B { return "Lambda"; }
    if cp == 0x039E { return "Xi"; }
    if cp == 0x03A0 { return "Pi"; }
    if cp == 0x03A3 { return "Sigma"; }
    if cp == 0x03A5 { return "Upsilon"; }
    if cp == 0x03A6 { return "Phi"; }
    if cp == 0x03A8 { return "Psi"; }
    if cp == 0x03A9 { return "Omega"; }
    // Operators & symbols
    if cp == 0x2211 { return "sum"; }
    if cp == 0x220F { return "prod"; }
    if cp == 0x222B { return "int"; }
    if cp == 0x221E { return "infty"; }
    if cp == 0x2202 { return "partial"; }
    if cp == 0x2207 { return "nabla"; }
    if cp == 0x00D7 { return "times"; }
    if cp == 0x22C5 || cp == 0x00B7 { return "cdot"; }
    if cp == 0x2260 { return "neq"; }
    if cp == 0x2264 { return "leq"; }
    if cp == 0x2265 { return "geq"; }
    if cp == 0x00B1 { return "pm"; }
    if cp == 0x2192 { return "rightarrow"; }
    if cp == 0x2208 { return "in"; }
    if cp == 0x2200 { return "forall"; }
    if cp == 0x2203 { return "exists"; }
    if cp == 0x2248 { return "approx"; }
    if cp == 0x2026 { return "ldots"; }
    if cp == 0x22EF { return "hdots"; }
    if cp == 0x03D5 { return "phi"; }
    if cp == 0x2213 { return "mp"; }
    if cp == 0x221A { return "sqrt"; }
    return "";
}

// Normalize Mathematical Alphanumeric Symbols (U+1D400..U+1D7FF) to ASCII/Greek (NFKC subset used by MathJax).
fn normalize_math_alnum_cp(cp: u32) -> u32 {
    // Italic / Bold / Bold-Italic Latin uppercase (A..Z)
    if cp >= 0x1D400 && cp <= 0x1D419 { return 'A' + (cp - 0x1D400); }
    if cp >= 0x1D41A && cp <= 0x1D433 { return 'a' + (cp - 0x1D41A); }
    if cp >= 0x1D434 && cp <= 0x1D44D { return 'A' + (cp - 0x1D434); }
    if cp >= 0x1D44E && cp <= 0x1D467 { return 'a' + (cp - 0x1D44E); }
    if cp == 0x210E { return 'h'; }
    if cp >= 0x1D468 && cp <= 0x1D481 { return 'A' + (cp - 0x1D468); }
    if cp >= 0x1D482 && cp <= 0x1D49B { return 'a' + (cp - 0x1D482); }
    if cp >= 0x1D5A0 && cp <= 0x1D5B9 { return 'A' + (cp - 0x1D5A0); }
    if cp >= 0x1D5BA && cp <= 0x1D5D3 { return 'a' + (cp - 0x1D5BA); }
    if cp >= 0x1D7CE && cp <= 0x1D7D7 { return '0' + (cp - 0x1D7CE); }
    return cp;
}

fn append_math_symbol(cp_in: u32, out: u8[>..]&) {
    let cp = normalize_math_alnum_cp(cp_in);
    let cmd = unicode_math_cmd(cp);
    if cmd.len > 0 {
        out.push('\\');
        out.append(cmd);
        out.push(' ');
        return;
    }
    if cp == '(' || cp == '[' {
        out.append("\\left");
        out.push(cp as! u8);
        return;
    }
    if cp == ')' || cp == ']' {
        out.append("\\right");
        out.push(cp as! u8);
        return;
    }
    if cp == 0x2212 { // U+2212 minus sign
        out.push('-');
        return;
    }
    if cp >= 0x2061 && cp <= 0x2064 {
        out.push(' ');
        return;
    }
    append_utf8(cp, out);
}

fn append_math_text_symbols(s: const u8[:], out: u8[>..]&) {
    let tr = trim_ws(s);
    var i: i64 = 0;
    while i < tr.len {
        let cp, n = utf8_decode_at(tr, i);
        if n <= 0 { break; }
        append_math_symbol(cp, out);
        i += n;
    }
}

fn format_fence_delim(side: const u8[:], raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let mark = trim_ws(raw);
    if mark.len == 0 {
        out.append(side);
        out.push('.');
        return true;
    }
    if mark.len == 1 {
        let c = mark[0];
        if c == '(' || c == ')' || c == '[' || c == ']' || c == '|' || c == '.' {
            out.append(side);
            out.push(c);
            return true;
        }
        if c == '{' { out.append(side); out.append("\\{"); return true; }
        if c == '}' { out.append(side); out.append("\\}"); return true; }
        return false;
    }
    let cp, n = utf8_decode_at(mark, 0);
    if n == mark.len {
        if cp == 0x27E8 { out.append(side); out.append("\\langle "); return true; }
        if cp == 0x27E9 { out.append(side); out.append("\\rangle "); return true; }
        if cp == 0x2308 { out.append(side); out.append("\\lceil "); return true; }
        if cp == 0x2309 { out.append(side); out.append("\\rceil "); return true; }
        if cp == 0x230A { out.append(side); out.append("\\lfloor "); return true; }
        if cp == 0x230B { out.append(side); out.append("\\rfloor "); return true; }
        if cp == 0x2016 { out.append(side); out.append("\\Vert "); return true; }
    }
    return false;
}

fn format_fenced_math(tree: const DomTree&, idx: i64, p_pool: const u8[:], parts: const Span[:], out: u8[>..]&) {
    let open_raw, has_open = node_attr(tree, idx, "open");
    let close_raw, has_close = node_attr(tree, idx, "close");
    let sep_raw, has_sep = node_attr(tree, idx, "separators");
    let open_s = if has_open { open_raw } else { "(" };
    let close_s = if has_close { close_raw } else { ")" };
    let sep_s = if has_sep { sep_raw } else { "," };

    var seps: u32[>..] = [];
    var si: i64 = 0;
    while si < sep_s.len {
        let cp, n = utf8_decode_at(sep_s, si);
        if n <= 0 { break; }
        if !(cp < 128 && is_ascii_ws(cp as! u8)) { seps.push(cp); }
        si += n;
    }

    var left_f: u8[>..] = [];
    var right_f: u8[>..] = [];
    let lok = format_fence_delim("\\left", open_s, left_f);
    let rok = format_fence_delim("\\right", close_s, right_f);

    if lok && rok { out.append(left_f[..]); } else { out.append(open_s); }
    var sym_buf: u8[>..] = [];
    for pi in parts.len {
        let v = pool_get(p_pool, parts[pi]);
        if pi > 0 {
            if seps.len > 0 {
                let sidx = if pi - 1 < seps.len { pi - 1 } else { seps.len - 1 };
                sym_buf.clear();
                append_math_symbol(seps[sidx], sym_buf);
                var e = sym_buf.len;
                while e > 0 && is_ascii_ws(sym_buf[e - 1]) { e -= 1; }
                out.append(sym_buf[..e]);
            }
            out.push(' ');
        }
        out.append(v);
    }
    if lok && rok { out.append(right_f[..]); } else { out.append(close_s); }
}

fn is_positional_math_tag(t: const u8[:]) -> bool {
    return t == "mfrac" || t == "mroot" || t == "msub" || t == "msup" ||
           t == "msubsup" || t == "munder" || t == "mover" || t == "munderover" ||
           t == "mtr" || t == "mlabeledtr" || t == "mfenced";
}

fn parse_mjx_c_codepoint(cls: const u8[:]) -> u32 {
    let hit = find_bytes(cls, "mjx-c", 0);
    if hit < 0 { return 0; }
    var p = hit + 5;
    var val: u32 = 0;
    var digits: i64 = 0;
    while p < cls.len {
        let c = cls[p];
        var d: u32 = 99;
        if c >= '0' && c <= '9' { d = c - '0'; }
        else if c >= 'a' && c <= 'f' { d = 10 + (c - 'a'); }
        else if c >= 'A' && c <= 'F' { d = 10 + (c - 'A'); }
        else { break; }
        val = (val << 4) | d;
        digits += 1;
        p += 1;
        if digits > 6 { break; }
    }
    if digits > 0 && val > 0 && val <= 0x10FFFF { return val; }
    return 0;
}

fn emit_mtext_literal(tree: const DomTree&, idx: i64, out: u8[>..]&) {
    var raw: u8[>..] = [];
    dom_raw_text(tree, idx, raw);
    // Collapse ASCII `[ \t\r\n]+` to single `' '` (preserving NBSP `\xC2\xA0`!), trim single leading/trailing ASCII `' '`
    var buf: u8[>..] = [];
    var in_ws = false;
    for i in raw.len {
        let c = raw[i];
        if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
            if !in_ws { buf.push(' '); in_ws = true; }
        } else {
            buf.push(c);
            in_ws = false;
        }
    }
    var lo: i64 = 0;
    var hi = buf.len;
    if lo < hi && buf[lo] == ' ' { lo += 1; }
    if hi > lo && buf[hi - 1] == ' ' { hi -= 1; }
    if hi > lo {
        out.append("\\text{");
        out.append(buf[lo..hi]);
        out.push('}');
    }
}

fn strip_mjx_prefix(t: const u8[:]) -> const u8[:] {
    if starts_with(t, "mjx-") { return t[4..]; }
    return t;
}

// Keep all scratch buffers out of recursive frame (K §7.8)!
recursive fn mathml_to_tex(tree: const DomTree&, idx: i64, out: u8[>..]&,
                           parts_spans: Span[>..]&, depth: i64) {
    if idx < 0 || depth > 120 { return; }
    if tree.nodes[idx].is_text {
        append_math_text_symbols(node_tag(tree, idx), out);
        return;
    }
    let raw_tag = node_tag(tree, idx);
    let tag = strip_mjx_prefix(raw_tag);

    if tag == "c" {
        let cp = parse_mjx_c_codepoint(node_attr_or(tree, idx, "class"));
        if cp > 0 { append_math_symbol(cp, out); }
        return;
    }
    if tag == "mtext" {
        emit_mtext_literal(tree, idx, out);
        return;
    }
    if tag == "annotation" || tag == "annotation-xml" || tag == "mspace" || raw_tag == "mjx-surd" {
        return;
    }

    // MathJax `mjx-munderover` with `mjx-over` + `mjx-box`
    if raw_tag == "mjx-munderover" {
        let fc = tree.nodes[idx].first_child;
        if fc >= 0 && !tree.nodes[fc].is_text && node_tag(tree, fc) == "mjx-over" {
            let box_idx = dom_find_elem_child_tag(tree, idx, "mjx-box");
            if box_idx >= 0 {
                mathml_to_tex(tree, box_idx, out, parts_spans, depth + 1);
                out.append("^{");
                mathml_to_tex(tree, fc, out, parts_spans, depth + 1);
                out.push('}');
                return;
            }
        }
    }

    // MathJax `mjx-msubsup` with `mjx-script` (upper script before lower script)
    if raw_tag == "mjx-msubsup" {
        let scr = dom_find_elem_child_tag(tree, idx, "mjx-script");
        if scr >= 0 {
            var s0: i64 = -1;
            var s1: i64 = -1;
            var cnt: i64 = 0;
            var sc = tree.nodes[scr].first_child;
            while sc >= 0 {
                if !tree.nodes[sc].is_text && node_tag(tree, sc) != "mjx-spacer" {
                    if cnt == 0 { s0 = sc; } else if cnt == 1 { s1 = sc; }
                    cnt += 1;
                }
                sc = tree.nodes[sc].next_sibling;
            }
            if cnt == 2 && tree.nodes[idx].first_child >= 0 {
                mathml_to_tex(tree, tree.nodes[idx].first_child, out, parts_spans, depth + 1);
                out.append("_{");
                mathml_to_tex(tree, s1, out, parts_spans, depth + 1);
                out.append("}^{");
                mathml_to_tex(tree, s0, out, parts_spans, depth + 1);
                out.push('}');
                return;
            }
        }
    }

    var container = idx;
    if raw_tag == "mjx-mfrac" {
        let fc = dom_first_elem_child(tree, idx);
        if fc >= 0 && node_tag(tree, fc) == "mjx-frac" { container = fc; }
    }

    let positional = is_positional_math_tag(raw_tag);
    let base_parts = parts_spans.len;
    let base_out = out.len;

    var ch = tree.nodes[container].first_child;
    while ch >= 0 {
        let v_start = out.len;
        mathml_to_tex(tree, ch, out, parts_spans, depth + 1);
        let v_len = out.len - v_start;
        if v_len > 0 || (positional && !tree.nodes[ch].is_text) {
            parts_spans.push(Span { start: v_start, len: v_len });
        }
        ch = tree.nodes[ch].next_sibling;
    }

    // All recursive calls are finished — combine parts in a local buffer (not live across recursion).
    {
        var comb: u8[>..] = [];
        let pcount = parts_spans.len - base_parts;
        let x = if pcount >= 1 { pool_get(out[..], parts_spans[base_parts]) } else { "" };
        let y = if pcount >= 2 { pool_get(out[..], parts_spans[base_parts + 1]) } else { "" };
        let z = if pcount >= 3 { pool_get(out[..], parts_spans[base_parts + 2]) } else { "" };

        if tag == "mfenced" {
            format_fenced_math(tree, idx, out[..], parts_spans[base_parts..], comb);
        } else if tag == "mrow" {
            if pcount == 3 && x == "|" && z == "|" && starts_with(y, "\\begin{aligned}") && ends_with(y, "\\end{aligned}") {
                let inner = trim_ws(y[15..y.len - 13]);
                comb.append("\\begin{vmatrix} ");
                comb.append(inner);
                comb.append(" \\end{vmatrix}");
            } else {
                for pi in 0..pcount {
                    if pi > 0 { comb.push(' '); }
                    comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
                }
            }
        } else if tag == "mfrac" {
            if node_attr_or(tree, idx, "linethickness") == "0" {
                comb.append("\\genfrac{}{}{0pt}{}{");
            } else {
                comb.append("\\frac{");
            }
            comb.append(x);
            comb.append("}{");
            comb.append(y);
            comb.push('}');
        } else if tag == "msqrt" {
            comb.append("\\sqrt{");
            for pi in 0..pcount {
                if pi > 0 { comb.push(' '); }
                comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
            }
            comb.push('}');
        } else if tag == "mroot" {
            comb.append("\\sqrt["); comb.append(y); comb.append("]{"); comb.append(x); comb.push('}');
        } else if tag == "msub" || tag == "munder" {
            comb.append(x); comb.append("_{"); comb.append(y); comb.push('}');
        } else if tag == "msup" {
            comb.append(x); comb.append("^{"); comb.append(y); comb.push('}');
        } else if tag == "msubsup" || tag == "munderover" {
            comb.append(x);
            if y.len > 0 { comb.append("_{"); comb.append(y); comb.push('}'); }
            if z.len > 0 { comb.append("^{"); comb.append(z); comb.push('}'); }
        } else if tag == "mover" {
            comb.append("\\overset{");
            let yt = trim_ws(y);
            if yt == "\xCB\x99" || yt == "\xCC\x87" { comb.append("\\cdot"); } else { comb.append(yt); }
            comb.append("}{"); comb.append(x); comb.push('}');
        } else if tag == "mlabeledtr" {
            for pi in 1..pcount {
                if pi > 1 { comb.push(' '); }
                comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
            }
            comb.push(' ');
            comb.append(x);
        } else if tag == "mtable" {
            if pcount == 1 && dom_has_elem_child_tag(tree, idx, "mlabeledtr") {
                comb.append(x);
            } else {
                comb.append("\\begin{aligned}");
                for pi in 0..pcount {
                    if pi > 0 { comb.append(" \\\\ "); }
                    comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
                }
                comb.append("\\end{aligned}");
            }
        } else if tag == "mtr" {
            for pi in 0..pcount {
                if pi > 0 { comb.append(" & "); }
                comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
            }
        } else if tag == "mi" && node_attr_or(tree, idx, "mathvariant") == "bold" {
            comb.append("\\mathbf{");
            for pi in 0..pcount { comb.append(pool_get(out[..], parts_spans[base_parts + pi])); }
            comb.push('}');
        } else {
            let sep = if tag == "mi" || tag == "mn" || tag == "mo" { "" } else { " " };
            for pi in 0..pcount {
                if pi > 0 && sep.len > 0 { comb.append(sep); }
                comb.append(pool_get(out[..], parts_spans[base_parts + pi]));
            }
        }
        out.resize(base_out);
        out.append(comb[..]);
    }
    parts_spans.resize(base_parts);
}

fn compact_mjx_tex(s: const u8[:], out: u8[>..]&) {
    // `[ \t\r\n]+` -> `' '`, ` }` -> `}`, `\left( ` -> `\left(`, ` \right)` -> `\right)`, `(\\[a-zA-Z]+) ([_^])` -> `$1$2`
    var step1: u8[>..] = [];
    var in_ws = false;
    for i in s.len {
        let c = s[i];
        if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
            if !in_ws { step1.push(' '); in_ws = true; }
        } else {
            step1.push(c);
            in_ws = false;
        }
    }
    out.clear();
    var i: i64 = 0;
    while i < step1.len {
        if step1[i] == ' ' && i + 1 < step1.len && step1[i + 1] == '}' {
            i += 1;
            continue;
        }
        if starts_with(step1[i..], "\\left( ") {
            out.append("\\left(");
            i += 7;
            continue;
        }
        if starts_with(step1[i..], " \\right)") {
            out.append("\\right)");
            i += 8;
            continue;
        }
        if step1[i] == '\\' && i + 1 < step1.len && is_ascii_alpha(step1[i + 1]) {
            var p = i + 1;
            while p < step1.len && is_ascii_alpha(step1[p]) { p += 1; }
            out.append(step1[i..p]);
            if p + 1 < step1.len && step1[p] == ' ' && (step1[p + 1] == '_' || step1[p + 1] == '^') {
                i = p + 1;
            } else {
                i = p;
            }
            continue;
        }
        out.push(step1[i]);
        i += 1;
    }
}

fn replace_nbsp_with_space(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i < s.len {
        if i + 1 < s.len && s[i] == 0xC2 && s[i + 1] == 0xA0 {
            out.push(' ');
            i += 2;
        } else {
            out.push(s[i]);
            i += 1;
        }
    }
}

// Formally verified ASCII hex digit to nibble value (0..15 if valid, 16 if invalid).
fn hex_nibble_val(c: u8) -> u8
    ensures valid_nibble: result <= 16
{
    let lo = to_ascii_lower(c);
    if lo >= '0' && lo <= '9' { return lo - '0'; }
    if lo >= 'a' && lo <= 'f' { return lo - 'a' + 10; }
    return 16;
}

fn decode_percent_into(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i < s.len {
        if s[i] == '%' && i + 2 < s.len {
            let hi = hex_nibble_val(s[i + 1]);
            let lo = hex_nibble_val(s[i + 2]);
            if hi <= 15 && lo <= 15 {
                out.push(((hi << 4) | lo));
                i += 3;
                continue;
            }
        }
        if s[i] == '+' { out.push(' '); }
        else { out.push(s[i]); }
        i += 1;
    }
}

fn alt_has_tex_cmd(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i + 1 < s.len {
        if s[i] == '\\' && is_ascii_alpha(s[i + 1]) { return true; }
        i += 1;
    }
    return false;
}

fn extract_image_formula(alt: const u8[:], src_url: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if alt_has_tex_cmd(alt) {
        out.append(alt);
        return true;
    }
    var u = url::Url { .. };
    if !url::parse(src_url, u) { return false; }
    if u.host[..] == "codecogs.com" || ends_with(u.host[..], ".codecogs.com") {
        if u.query.len > 0 {
            decode_percent_into(u.query[..], out);
            return out.len > 0;
        }
        return false;
    }
    if contains_bytes(u.query[..], "cht=tx") {
        let cp = find_bytes(u.query[..], "chl=", 0);
        if cp >= 0 {
            let vs = cp + 4;
            var ve = find_bytes(u.query[..], "&", vs);
            if ve < 0 { ve = u.query.len; }
            if ve > vs {
                decode_percent_into(u.query[vs..ve], out);
                return out.len > 0;
            }
        }
    }
    let fp = find_bytes(u.path[..], "/formula/", 0);
    if fp >= 0 && fp + 9 < u.path.len {
        decode_percent_into(u.path[fp + 9..], out);
        return out.len > 0;
    }
    return false;
}

// Mirrors `equation(n)` in `equations.js`. Returns (ok, display).
fn extract_equation(tree: const DomTree&, idx: i64, latex_out: u8[>..]&) -> bool, bool {
    latex_out.clear();
    if idx <= 0 || tree.nodes[idx].is_text { return false, false; }
    let t = node_tag(tree, idx);
    let c = node_attr_or(tree, idx, "class");

    var src: u8[>..] = [];
    var converted = false;
    var disp = node_attr_or(tree, idx, "display") == "block" ||
               node_attr_or(tree, idx, "display") == "true" ||
               contains_bytes(c, "math-display") || contains_bytes(c, "math-block") ||
               contains_bytes(c, "katex-display") || contains_bytes(c, "aligncenter");

    let dm = node_attr_or(tree, idx, "data-math");
    let dt = node_attr_or(tree, idx, "data-tex");
    let dl = node_attr_or(tree, idx, "data-latex");
    if dm.len > 0 { src.append(dm); }
    else if dt.len > 0 { src.append(dt); }
    else if dl.len > 0 { src.append(dl); }
    else if contains_bytes(c, "hurmet-tex") && node_attr_or(tree, idx, "data-entry").len > 0 {
        src.append(node_attr_or(tree, idx, "data-entry"));
    }

    if src.len == 0 {
        if t == "img" && str_has_ws_token(c, "latex", true) && node_attr_or(tree, idx, "alt").len > 0 &&
           (contains_bytes(node_attr_or(tree, idx, "src"), "latex.php") || contains_bytes(node_attr_or(tree, idx, "src"), "latex=")) {
            src.append(node_attr_or(tree, idx, "alt"));
        } else if t == "img" && (contains_bytes(node_attr_or(tree, idx, "alt"), "\\") ||
                                 contains_icase(node_attr_or(tree, idx, "src"), "codecogs") ||
                                 contains_bytes(node_attr_or(tree, idx, "src"), "/formula/") ||
                                 contains_bytes(node_attr_or(tree, idx, "src"), "cht=tx")) {
            let _ = extract_image_formula(node_attr_or(tree, idx, "alt"), node_attr_or(tree, idx, "src"), src);
        } else if t == "script" && starts_with(node_attr_or(tree, idx, "type"), "math/tex") {
            dom_raw_text(tree, idx, src);
            disp = contains_bytes(node_attr_or(tree, idx, "type"), "display");
        } else if t == "math" || t == "mjx-container" ||
                  str_has_ws_token(c, "katex", false) ||
                  str_has_ws_token(c, "katex-display", false) ||
                  str_has_ws_token(c, "mwe-math-element", false) {
            let m_idx = if t == "math" { idx } else { dom_find_first(tree, idx, "math") };
            var ann_idx: i64 = -1;
            let s_id = tree.nodes[idx].node_id;
            let e_id = tree.nodes[idx].stop;
            if s_id > 0 {
                var k = s_id - 1;
                while k < e_id && k < tree.order.len {
                    let ni = tree.order[k];
                    if node_tag(tree, ni) == "annotation" && contains_icase(node_attr_or(tree, ni, "encoding"), "tex") {
                        ann_idx = ni;
                        break;
                    }
                    k += 1;
                }
            }
            if m_idx >= 0 && node_attr_or(tree, m_idx, "display") == "block" && !contains_bytes(c, "mwe-math-element") {
                disp = true;
            }
            if m_idx >= 0 {
                let alt = trim_ws(node_attr_or(tree, m_idx, "alttext"));
                if alt.len > 0 { src.append(alt); }
            }
            if src.len == 0 && ann_idx >= 0 {
                var atmp: u8[>..] = [];
                dom_raw_text(tree, ann_idx, atmp);
                let tr = trim_ws(atmp[..]);
                if tr.len > 0 { src.append(tr); }
            }
            if src.len == 0 {
                let target = if m_idx >= 0 { m_idx } else { dom_find_first(tree, idx, "mjx-math") };
                if target >= 0 {
                    var ps: Span[>..] = [];
                    mathml_to_tex(tree, target, src, ps, 0);
                    converted = true;
                }
            }
        }
    }

    if src.len == 0 { return false, false; }

    var tmp: u8[>..] = [];
    if t == "mjx-container" && converted {
        compact_mjx_tex(src[..], tmp);
        src.clear();
        src.append(tmp[..]);
    }
    if converted {
        replace_nbsp_with_space(src[..], tmp);
        src.clear();
        src.append(tmp[..]);
    }
    var trimmed = trim_ws(src[..]);
    if starts_with(trimmed, "{\\displaystyle ") && ends_with(trimmed, "}") {
        trimmed = trim_ws(trimmed[15..trimmed.len - 1]);
    }
    if trimmed.len == 0 { return false, false; }
    latex_out.append(trimmed);
    return true, disp;
}

fn eq_has_html_tag(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i + 2 < s.len {
        if s[i] == '<' {
            var p = i + 1;
            if s[p] == '/' { p += 1; }
            if p < s.len && is_ascii_alpha(s[p]) && find_bytes(s, ">", p + 1) > p {
                return true;
            }
        }
        i += 1;
    }
    return false;
}

// Mirrors `mathMarkdown({ latex, display })` in `equations.js`.
fn format_math_markdown(latex: const u8[:], display: bool, out: u8[>..]&) {
    out.clear();
    if eq_has_html_tag(latex) {
        let flen = md_delimiter_len(latex, 3);
        out.append("\n\n");
        for _ in 0..flen { out.push('`'); }
        out.push('\n');
        out.append(latex);
        out.push('\n');
        for _ in 0..flen { out.push('`'); }
        out.append("\n\n");
        return;
    }
    if display {
        out.append("\n\n$$\n");
        out.append(latex);
        out.append("\n$$\n\n");
    } else {
        out.push('$');
        out.append(latex);
        out.push('$');
    }
}

fn is_currency_math_inner(s: const u8[:]) -> bool {
    // `^\d[\d,.]*\s+`
    if s.len == 0 || !is_ascii_digit(s[0]) { return false; }
    var i: i64 = 1;
    while i < s.len && (is_ascii_digit(s[i]) || s[i] == ',' || s[i] == '.') { i += 1; }
    return i < s.len && is_ascii_ws(s[i]);
}

// Mirrors `mathText(raw, equations)` in `equations.js`.
fn scan_math_text(raw: const u8[:], res: ExtractionResult&, plain_out: u8[>..]&, md_out: u8[>..]&) {
    plain_out.clear();
    md_out.clear();
    // Collapse `[ \t\n\r\f\u00a0]+` -> `' '`
    var s: u8[>..] = [];
    var in_ws = false;
    var ri: i64 = 0;
    while ri < raw.len {
        let b = raw[ri];
        if b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == 12 {
            if !in_ws { s.push(' '); in_ws = true; }
            ri += 1;
        } else if b == 0xC2 && ri + 1 < raw.len && raw[ri + 1] == 0xA0 {
            if !in_ws { s.push(' '); in_ws = true; }
            ri += 2;
        } else {
            s.push(b);
            in_ws = false;
            ri += 1;
        }
    }
    plain_out.append(s[..]);

    let ss = s[..];
    if !contains_bytes(ss, "$") && !contains_bytes(ss, "\\") {
        md_escape_into(ss, md_out);
        return;
    }

    var start: i64 = 0;
    var i: i64 = 0;
    var mm: u8[>..] = [];
    while i < ss.len {
        var matched = false;
        var m_end: i64 = i;
        var inner_s: i64 = 0;
        var inner_e: i64 = 0;
        var disp = false;

        if i + 1 < ss.len && ss[i] == '$' && ss[i + 1] == '$' {
            let close = find_bytes(ss, "$$", i + 2);
            if close > i + 2 && close - (i + 2) <= 8192 {
                let tr = trim_ws(ss[i + 2..close]);
                if tr.len > 0 {
                    matched = true;
                    inner_s = i + 2; inner_e = close; m_end = close + 2;
                    disp = trim_ws(ss) == ss[i..m_end];
                }
            }
        } else if i + 1 < ss.len && ss[i] == '\\' && ss[i + 1] == '[' {
            let close = find_bytes(ss, "\\]", i + 2);
            if close > i + 2 && close - (i + 2) <= 8192 {
                let tr = trim_ws(ss[i + 2..close]);
                if tr.len > 0 {
                    matched = true;
                    inner_s = i + 2; inner_e = close; m_end = close + 2;
                    disp = true;
                }
            }
        } else if i + 1 < ss.len && ss[i] == '\\' && ss[i + 1] == '(' {
            let close = find_bytes(ss, "\\)", i + 2);
            if close > i + 2 && close - (i + 2) <= 2048 {
                let tr = trim_ws(ss[i + 2..close]);
                if tr.len > 0 {
                    matched = true;
                    inner_s = i + 2; inner_e = close; m_end = close + 2;
                    disp = false;
                }
            }
        } else if ss[i] == '$' && (i == 0 || (ss[i - 1] != '\\' && ss[i - 1] != '$')) &&
                  i + 1 < ss.len && !is_ascii_ws(ss[i + 1]) && ss[i + 1] != '$' {
            let close = find_bytes(ss, "$", i + 1);
            if close > i + 1 && close - (i + 1) <= 1024 && (close + 1 >= ss.len || !is_ascii_digit(ss[close + 1])) {
                let raw_in = ss[i + 1..close];
                let tr = trim_ws(raw_in);
                if tr.len > 0 && !is_ascii_ws(raw_in[raw_in.len - 1]) && !is_currency_math_inner(tr) {
                    matched = true;
                    inner_s = i + 1; inner_e = close; m_end = close + 1;
                    disp = false;
                }
            }
        }

        if matched {
            if i > start { md_escape_into(ss[start..i], md_out); }
            let latex = trim_ws(ss[inner_s..inner_e]);
            res.equations.push(EquationItem { latex: pool_push(res.pool, latex), display: disp });
            format_math_markdown(latex, disp, mm);
            md_out.append(mm[..]);
            start = m_end;
            i = m_end;
        } else {
            i += 1;
        }
    }
    if start < ss.len { md_escape_into(ss[start..], md_out); }
}
