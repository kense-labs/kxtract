// Static SVG diagram sanitizer with Tailwind/CSS-var color and typography resolution.
// Mirrors `packages/dom-extractor/src/document-diagram.js`.
namespace kxtract;

import std;

fn is_svg_allowed_tag(t: const u8[:]) -> bool {
    return t == "svg" || t == "g" || t == "circle" || t == "ellipse" || t == "line" ||
           t == "path" || t == "polygon" || t == "polyline" || t == "rect" ||
           t == "text" || t == "tspan" || t == "title" || t == "desc";
}

fn is_svg_shape_tag(t: const u8[:]) -> bool {
    return t == "circle" || t == "rect" || t == "line" || t == "path" ||
           t == "polygon" || t == "ellipse" || t == "polyline";
}

fn is_svg_geom_attr(k: const u8[:]) -> bool {
    return k == "x" || k == "y" || k == "x1" || k == "x2" || k == "y1" || k == "y2" ||
           k == "cx" || k == "cy" || k == "r" || k == "rx" || k == "ry" || k == "dx" || k == "dy" ||
           k == "width" || k == "height" || k == "viewbox" || k == "stroke-width" ||
           k == "stroke-dasharray" || k == "opacity" || k == "fill-opacity" ||
           k == "stroke-opacity" || k == "font-size" || k == "points";
}

fn lookup_palette_shades(color: const u8[:]) -> const u8[:] {
    if color == "slate" { return "94a3b864748b475569"; }
    if color == "gray" { return "9ca3af6b72804b5563"; }
    if color == "zinc" { return "a1a1aa71717a52525b"; }
    if color == "neutral" { return "a3a3a3737373525252"; }
    if color == "stone" { return "a8a29e78716c57534e"; }
    if color == "red" { return "f87171ef4444dc2626"; }
    if color == "orange" { return "fb923cf97316ea580c"; }
    if color == "amber" { return "fbbf24f59e0bd97706"; }
    if color == "yellow" { return "facc15eab308ca8a04"; }
    if color == "lime" { return "a3e63584cc1665a30d"; }
    if color == "green" { return "4ade8022c55e16a34a"; }
    if color == "emerald" { return "34d39910b981059669"; }
    if color == "teal" { return "2dd4bf14b8a60d9488"; }
    if color == "cyan" { return "22d3ee06b6d40891b2"; }
    if color == "sky" { return "38bdf80ea5e90284c7"; }
    if color == "blue" { return "60a5fa3b82f62563eb"; }
    if color == "indigo" { return "818cf86366f14f46e5"; }
    if color == "violet" { return "a78bfa8b5cf67c3aed"; }
    if color == "purple" { return "c084fca855f79333ea"; }
    if color == "fuchsia" { return "e879f9d946efc026d3"; }
    if color == "pink" { return "f472b6ec4899db2777"; }
    if color == "rose" { return "fb7185f43f5ee11d48"; }
    return "";
}

fn resolve_svg_paint(name: const u8[:], fallback: const u8[:], out: u8[>..]&) {
    out.clear();
    if name == "none" || name == "white" || name == "black" || name == "transparent" {
        out.append(name);
        return;
    }
    if starts_with(name, "background-color") && (name.len == 16 || !is_ascii_alnum(name[16])) {
        out.append("Canvas");
        return;
    }
    var s = name;
    if starts_with(s, "color-") { s = s[6..]; }
    if s.len >= 5 && ends_with(s, "00") && s[s.len - 4] == '-' {
        let d = s[s.len - 3];
        if d >= '4' && d <= '6' {
            let cname = s[..s.len - 4];
            let shades = lookup_palette_shades(cname);
            if shades.len == 18 {
                let idx = (d - '4') as i64;
                out.push('#');
                out.append(shades[idx * 6..(idx + 1) * 6]);
                return;
            }
        }
    }
    out.append(fallback);
}

fn lookup_font_weight(name: const u8[:]) -> const u8[:] {
    if name == "normal" { return "400"; }
    if name == "medium" { return "500"; }
    if name == "semibold" { return "600"; }
    if name == "bold" { return "700"; }
    if name == "extrabold" { return "800"; }
    if name == "black" { return "900"; }
    return "";
}

fn is_valid_svg_attr(k: const u8[:], v: const u8[:]) -> bool {
    if is_svg_geom_attr(k) {
        if v.len == 0 || v.len > 220 { return false; }
        for i in v.len {
            let c = v[i];
            if !(is_ascii_digit(c) || is_ascii_ws(c) || c == '-' || c == '+' || c == '.' || c == ',' || c == '%' || c == 'e' || c == 'E') {
                return false;
            }
        }
        return true;
    }
    if k == "preserveaspectratio" {
        if v == "none" { return true; }
        if v.len < 8 { return false; }
        // `x(Min|Mid|Max)Y(Min|Mid|Max)( (meet|slice))?`
        return v[0] == 'x' && contains_bytes(v, "Y");
    }
    if k == "d" {
        if v.len == 0 || v.len > 12000 { return false; }
        for i in v.len {
            let c = v[i];
            let ok = is_ascii_digit(c) || c == ' ' || c == ',' || c == '.' || c == '+' || c == '-' ||
                     c == 'M' || c == 'm' || c == 'L' || c == 'l' || c == 'H' || c == 'h' ||
                     c == 'V' || c == 'v' || c == 'C' || c == 'c' || c == 'S' || c == 's' ||
                     c == 'Q' || c == 'q' || c == 'T' || c == 't' || c == 'A' || c == 'a' ||
                     c == 'Z' || c == 'z' || c == 'E' || c == 'e';
            if !ok { return false; }
        }
        return true;
    }
    if k == "fill" || k == "stroke" {
        if v.len == 0 { return false; }
        if v[0] == '#' {
            if v.len < 4 || v.len > 9 { return false; }
            for i in 1..v.len {
                let c = v[i];
                if !(is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) { return false; }
            }
            return true;
        }
        for i in v.len { if !is_ascii_alpha(v[i]) { return false; } }
        return true;
    }
    if k == "transform" {
        if v.len < 6 || contains_icase(v, "url(") { return false; }
        var p: i64 = 0;
        while p < v.len {
            while p < v.len && is_ascii_ws(v[p]) { p += 1; }
            if p >= v.len { break; }
            let rest = v[p..];
            var flen: i64 = 0;
            if starts_with(rest, "translate(") { flen = 10; }
            else if starts_with(rest, "scale(") { flen = 6; }
            else if starts_with(rest, "rotate(") { flen = 7; }
            else if starts_with(rest, "matrix(") { flen = 7; }
            else if starts_with(rest, "skewX(") { flen = 6; }
            else if starts_with(rest, "skewY(") { flen = 6; }
            else { return false; }
            p += flen;
            let a_start = p;
            while p < v.len && v[p] != ')' {
                let c = v[p];
                if !(is_ascii_digit(c) || is_ascii_ws(c) || c == '-' || c == '+' || c == '.' || c == ',' || c == 'e' || c == 'E') {
                    return false;
                }
                p += 1;
            }
            if p >= v.len || p == a_start { return false; }
            p += 1;
        }
        return true;
    }
    if k == "text-anchor" || k == "dominant-baseline" {
        if v.len == 0 { return false; }
        for i in v.len { if !((v[i] >= 'a' && v[i] <= 'z') || v[i] == '-') { return false; } }
        return true;
    }
    if k == "xmlns" { return v == "http://www.w3.org/2000/svg"; }
    return false;
}

fn append_accessible_name(label: const u8[:], out: u8[>..]&) {
    var norm_lbl: u8[>..] = [];
    clean_ws_into(label, norm_lbl);
    out.append(" role=\"img\" aria-label=\"");
    for i in norm_lbl.len {
        let c = norm_lbl[i];
        if c == '&' { out.append("&amp;"); }
        else if c == '"' { out.append("&quot;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else { out.push(c); }
    }
    out.push('"');
}

fn extract_css_var_name(val: const u8[:]) -> const u8[:], bool {
    var s = val;
    if starts_with(s, "light-dark(") {
        s = trim_ws(s[11..]);
    }
    if !starts_with(s, "var(--") { return "", false; }
    s = s[6..];
    var e: i64 = 0;
    while e < s.len && (is_ascii_alnum(s[e]) || s[e] == '_' || s[e] == '-') { e += 1; }
    if e > 0 && e < s.len && s[e] == ')' {
        return s[..e], true;
    }
    return "", false;
}

struct DiagramBuildState {
    count:   i64  = 0,
    shape:   bool = false,
    invalid: bool = false,
}

fn append_svg_open_tag(tree: const DomTree&, idx: i64, depth: i64, out: u8[>..]&) {
    let t = node_tag(tree, idx);
    let tag_start = out.len;
    out.push('<');
    out.append(t);

    let classes = node_attr_or(tree, idx, "class");
    let has_stroke_attr = node_attr_or(tree, idx, "stroke").len > 0;
    let has_fill_attr = node_attr_or(tree, idx, "fill").len > 0;
    if t == "line" && (contains_word_icase(classes, "gridline") || contains_word_icase(classes, "grid-line")) && !has_stroke_attr {
        if node_attr_or(tree, idx, "stroke-opacity").len == 0 {
            out.append(" stroke-opacity=\"0.2\"");
        }
        out.append(" stroke=\"currentColor\"");
    }

    if t == "text" || t == "tspan" {
        var size_tok: u8[>..] = [];
        var weight_val: u8[>..] = [];
        let no_fsize = node_attr_or(tree, idx, "font-size").len == 0;
        var i: i64 = 0;
        while i < classes.len {
            while i < classes.len && is_ascii_ws(classes[i]) { i += 1; }
            let s = i;
            while i < classes.len && !is_ascii_ws(classes[i]) { i += 1; }
            let tok = classes[s..i];
            if no_fsize && size_tok.len == 0 && starts_with(tok, "text-[") && ends_with(tok, "px]") {
                let digits = tok[6..tok.len - 3];
                if (digits.len == 1 || digits.len == 2) && is_ascii_digit(digits[0]) && (digits.len == 1 || is_ascii_digit(digits[1])) {
                    size_tok.append(digits);
                }
            }
            if weight_val.len == 0 && starts_with(tok, "font-") && tok.len > 5 {
                let wv = lookup_font_weight(tok[5..]);
                if wv.len > 0 { weight_val.append(wv); }
            }
        }
        if weight_val.len > 0 {
            out.append(" style=\"");
            if size_tok.len > 0 {
                out.append("font-size:");
                out.append(size_tok[..]);
                out.append("px;");
            }
            out.append("font-weight:");
            out.append(weight_val[..]);
            out.push('"');
        } else if size_tok.len > 0 {
            out.append(" font-size=\"");
            out.append(size_tok[..]);
            out.push('"');
        }
    }

    // Utility `fill-*` / `stroke-*` classes
    var paint_buf: u8[>..] = [];
    var ci: i64 = 0;
    while ci < classes.len {
        while ci < classes.len && is_ascii_ws(classes[ci]) { ci += 1; }
        let s = ci;
        while ci < classes.len && !is_ascii_ws(classes[ci]) { ci += 1; }
        let tok = classes[s..ci];
        let is_fill = starts_with(tok, "fill-") && tok.len > 5;
        let is_stroke = !is_fill && starts_with(tok, "stroke-") && tok.len > 7;
        if !is_fill && !is_stroke { continue; }
        let rest = if is_fill { tok[5..] } else { tok[7..] };

        let key = if is_fill { "fill" } else { "stroke" };
        if is_fill && has_fill_attr { continue; }
        if !is_fill && has_stroke_attr { continue; }
        if contains_bytes(out[tag_start..], if is_fill { " fill=" } else { " stroke=" }) { continue; }
        if starts_with(rest, "opacity") || starts_with(rest, "width") || starts_with(rest, "linecap") ||
           starts_with(rest, "linejoin") || starts_with(rest, "dash") || starts_with(rest, "rule") {
            continue;
        }
        resolve_svg_paint(rest, "currentColor", paint_buf);
        out.push(' '); out.append(key); out.append("=\""); out.append(paint_buf[..]); out.push('"');
    }

    let is_area = t == "path" && (contains_word_icase(classes, "path-area") || contains_word_icase(classes, "area-path"));
    if t == "path" && !has_fill_attr && !contains_bytes(out[tag_start..], " fill=") &&
       (is_area || contains_word_icase(classes, "path-line") || contains_word_icase(classes, "line-path")) {
        if !is_area && !has_stroke_attr && !contains_bytes(out[tag_start..], " stroke=") {
            out.append(" stroke=\"currentColor\"");
        }
        out.append(" fill=\"none\"");
    }

    let nd = tree.nodes[idx];
    let has_aria_label = node_attr_or(tree, idx, "aria-label").len > 0;
    var val_buf: u8[>..] = [];
    for ai in nd.attr_start..nd.attr_start + nd.attr_len {
        let key = pool_get(tree.pool[..], tree.attrs[ai].name);
        let raw_v = trim_ws(pool_get(tree.pool[..], tree.attrs[ai].value));
        val_buf.clear();
        if key == "fill" || key == "stroke" {
            let vname, is_var = extract_css_var_name(raw_v);
            if is_var {
                let fb = if key == "fill" && t != "text" { "none" } else { "currentColor" };
                resolve_svg_paint(vname, fb, val_buf);
            } else {
                val_buf.append(raw_v);
            }
        } else {
            val_buf.append(raw_v);
        }
        let v = val_buf[..];
        let ok = is_valid_svg_attr(key, v) || (depth == 0 && key == "aria-hidden" && v == "true" && !has_aria_label);
        if ok {
            out.push(' ');
            if key == "viewbox" { out.append("viewBox"); }
            else if key == "preserveaspectratio" { out.append("preserveAspectRatio"); }
            else { out.append(key); }
            out.append("=\"");
            out.append(v);
            out.push('"');
        }
    }

    if !is_area && (t == "path" || t == "line") && !contains_bytes(out[tag_start..], " stroke=") &&
       (!contains_bytes(out[tag_start..], " fill=") || contains_bytes(out[tag_start..], " fill=\"none\"")) {
        out.append(" stroke=\"currentColor\"");
    }
    if depth == 0 && has_aria_label {
        append_accessible_name(node_attr_or(tree, idx, "aria-label"), out);
    }
    out.push('>');
}

fn append_svg_text_escaped(raw: const u8[:], out: u8[>..]&) {
    if is_blank(raw) { return; }
    var norm_s: u8[>..] = [];
    clean_ws_into(raw, norm_s);
    for i in norm_s.len {
        let c = norm_s[i];
        if c == '&' { out.append("&amp;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else { out.push(c); }
    }
}

recursive fn diagram_build_walk(tree: const DomTree&, idx: i64, depth: i64, st: DiagramBuildState&, out: u8[>..]&) {
    st.count += 1;
    if st.count > 160 || depth > 12 {
        st.invalid = true;
        return;
    }
    if tree.nodes[idx].is_text {
        append_svg_text_escaped(node_tag(tree, idx), out);
        return;
    }
    let t = node_tag(tree, idx);
    if !is_svg_allowed_tag(t) || (depth > 0 && t == "svg") {
        st.invalid = true;
        return;
    }
    let shape = is_svg_shape_tag(t);
    if shape { st.shape = true; }
    append_svg_open_tag(tree, idx, depth, out);
    if shape {
        out.append("</"); out.append(t); out.push('>');
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            diagram_build_walk(tree, ch, depth + 1, st, out);
            ch = tree.nodes[ch].next_sibling;
        }
    } else {
        var ch = tree.nodes[idx].first_child;
        while ch >= 0 {
            diagram_build_walk(tree, ch, depth + 1, st, out);
            ch = tree.nodes[ch].next_sibling;
        }
        out.append("</"); out.append(t); out.push('>');
    }
}

// Mirrors `staticDiagram(root)` in `document-diagram.js`.
fn build_static_diagram(tree: const DomTree&, root_idx: i64, source_out: u8[>..]&, diagram_out: u8[>..]&) -> bool {
    source_out.clear();
    diagram_out.clear();
    if node_attr_or(tree, root_idx, "viewbox").len == 0 { return false; }

    let par = tree.nodes[root_idx].parent;
    let par_role_img = par > 0 && node_attr_or(tree, par, "role") == "img";
    var root_txt: u8[>..] = [];
    dom_norm_text(tree, root_idx, root_txt);

    let aria_hidden = node_attr_or(tree, root_idx, "aria-hidden") == "true";
    if aria_hidden && !par_role_img &&
       !(node_attr_or(tree, root_idx, "width") == "100%" && node_attr_or(tree, root_idx, "height") == "100%" && root_txt.len > 0) {
        return false;
    }

    var st = DiagramBuildState { .. };
    var built: u8[>..] = [];
    diagram_build_walk(tree, root_idx, 0, st, built);
    if !st.shape || st.invalid || built.len >= 16000 { return false; }

    // Separate adjacent `</text>` labels except the last
    var last_end_text: i64 = -1;
    var p: i64 = 0;
    while p < built.len {
        let hit = find_bytes(built[..], "</text>", p);
        if hit < 0 { break; }
        last_end_text = hit;
        p = hit + 7;
    }
    if last_end_text < 0 {
        source_out.append(built[..]);
    } else {
        p = 0;
        while p < last_end_text {
            let hit = find_bytes(built[..last_end_text], "</text>", p);
            if hit < 0 {
                source_out.append(built[p..last_end_text]);
                break;
            }
            source_out.append(built[p..hit + 7]);
            source_out.push(' ');
            p = hit + 7;
        }
        source_out.append(built[last_end_text..]);
    }
    if source_out.len >= 16000 { return false; }

    let root_label = node_attr_or(tree, root_idx, "aria-label");
    let par_label = if par_role_img { node_attr_or(tree, par, "aria-label") } else { "" };
    if root_txt.len == 0 && root_label.len == 0 && par_label.len == 0 { return false; }

    var diag: u8[>..] = [];
    if root_label.len == 0 && aria_hidden {
        let ah = find_bytes(source_out[..], " aria-hidden=\"true\"", 0);
        if ah >= 0 {
            diag.append(source_out[..ah]);
            diag.append(source_out[ah + 19..]);
        } else {
            diag.append(source_out[..]);
        }
    } else {
        diag.append(source_out[..]);
    }

    if root_label.len == 0 && par_label.len > 0 && starts_with(diag[..], "<svg") {
        var with_lbl: u8[>..] = [];
        with_lbl.append("<svg");
        append_accessible_name(par_label, with_lbl);
        with_lbl.append(diag[4..]);
        diag.clear();
        diag.append(with_lbl[..]);
    }
    if diag.len >= 16000 { return false; }
    diagram_out.append(diag[..]);
    return true;
}
