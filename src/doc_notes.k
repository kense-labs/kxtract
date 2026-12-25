// Comprehensive footnote, citation, and bibliography collector.
// Mirrors `packages/dom-extractor/src/notes.js`.
namespace kxtract;

import std;

struct TargetEntry {
    id:   Span = Span { .. },
    node: i64  = -1,
}

struct NoteDefEntry {
    node:        i64 = -1,
    number:      i64 = 0,
    cont_start:  i64 = 0,
    cont_len:    i64 = 0,
}

struct NumberedNoteEntry {
    num:    Span = Span { .. },
    node:   i64  = -1,
    marker: i64  = -1,
}

root struct NoteIndex {
    pool:          u8[>..]             = [],
    targets:       TargetEntry[>..]    = [],
    ref_num:       i64[>..]            = [], // per-node footnote number (0 if not a ref)
    def_num:       i64[>..]            = [], // per-node footnote number (0 if not a def)
    skip:          u8[>..]             = [], // per-node skip flag (1 if skipped)
    defs:          NoteDefEntry[>..]   = [], // definitions in numbered order
    cont_nodes:    i64[>..]            = [], // flattened continuation node indices
    inline_target: i64[>..]            = [], // per-node inline footnote body target (-1 if none)
    numbered:      NumberedNoteEntry[>..] = [],
}

fn note_set_target(ni: NoteIndex&, id: const u8[:], node: i64) {
    if id.len == 0 || node < 0 { return; }
    for i in ni.targets.len {
        if pool_get(ni.pool[..], ni.targets[i].id) == id {
            ni.targets[i].node = node;
            return;
        }
    }
    ni.targets.push(TargetEntry { id: pool_push(ni.pool, id), node: node });
}

fn note_get_target(ni: const NoteIndex&, id: const u8[:]) -> i64 {
    if id.len == 0 { return -1; }
    for t in ni.targets {
        if pool_get(ni.pool[..], t.id) == id { return t.node; }
    }
    return -1;
}

fn note_connect(ni: NoteIndex&, tree: const DomTree&, ref_idx: i64, def_idx: i64) {
    if def_idx < 0 || ref_idx < 0 || ref_idx == def_idx || dom_is_ancestor_of(tree, def_idx, ref_idx) {
        return;
    }
    var num = ni.def_num[def_idx];
    if num == 0 {
        num = ni.defs.len + 1;
        ni.def_num[def_idx] = num;
        ni.defs.push(NoteDefEntry { node: def_idx, number: num, .. });
    }
    ni.ref_num[ref_idx] = num;
}

fn is_backlink_frag(frag: const u8[:]) -> bool {
    return contains_icase(frag, "fnref") || contains_icase(frag, "fnanchor") ||
           contains_icase(frag, "ftnt_ref") || contains_icase(frag, "footnote-ref") ||
           contains_icase(frag, "cite_ref");
}

fn is_backlink_class(c: const u8[:]) -> bool {
    return contains_bytes(c, "backref") || contains_bytes(c, "backlink") ||
           contains_bytes(c, "footnote-back") || contains_bytes(c, "footnote-to-top");
}

fn starts_with_back_arrow(s: const u8[:]) -> bool {
    // ↩ (E2 86 A9) or ↵ (E2 86 B5)
    return s.len >= 3 && s[0] == 0xE2 && s[1] == 0x86 && (s[2] == 0xA9 || s[2] == 0xB5);
}

fn is_footnote_id_pattern(id: const u8[:]) -> bool {
    return starts_with_icase(id, "easy-footnote-bottom") ||
           starts_with_icase(id, "label-") ||
           starts_with_icase(id, "aside-") ||
           starts_with_icase(id, "fn") || starts_with_icase(id, "_fn") ||
           starts_with_icase(id, "footnote") || starts_with_icase(id, "_footnote") ||
           starts_with_icase(id, "ftn") || starts_with_icase(id, "_ftn") ||
           starts_with_icase(id, "cite_note") || starts_with_icase(id, "endnote") ||
           (starts_with_icase(id, "note") && id.len > 4 && (is_ascii_digit(id[4]) || id[4] == '-' || id[4] == '_' || id[4] == ':')) ||
           (starts_with_icase(id, "ref") && id.len > 3 && (is_ascii_digit(id[3]) || id[3] == '-' || id[3] == '_')) ||
           (id.len >= 2 && (id[0] == 'r' || id[0] == 'R') && (is_ascii_digit(id[1]) || id[1] == '-' || id[1] == '_'));
}

fn is_digits_1_to_4(s: const u8[:]) -> bool {
    if s.len < 1 || s.len > 4 { return false; }
    for i in s.len { if !is_ascii_digit(s[i]) { return false; } }
    return true;
}

fn strip_url_query_hash(u: const u8[:]) -> const u8[:] {
    var e = u.len;
    for i in u.len {
        if u[i] == '?' || u[i] == '#' { e = i; break; }
    }
    return u[..e];
}

fn is_notes_container_class(cls: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < cls.len {
        while i < cls.len && is_ascii_ws(cls[i]) { i += 1; }
        let s = i;
        while i < cls.len && !is_ascii_ws(cls[i]) { i += 1; }
        let tok = cls[s..i];
        if ascii_eq_icase(tok, "note") || ascii_eq_icase(tok, "notes") ||
           ascii_eq_icase(tok, "footnote") || ascii_eq_icase(tok, "footnotes") ||
           ascii_eq_icase(tok, "endnote") || ascii_eq_icase(tok, "endnotes") {
            return true;
        }
    }
    return false;
}

fn starts_with_num_dot_space(s: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < s.len && is_ascii_digit(s[i]) { i += 1; }
    return i > 0 && i + 1 < s.len && s[i] == '.' && s[i + 1] == ' ';
}

// Mirrors `collectNotes(all, base)` in `notes.js`.
fn collect_notes(tree: const DomTree&, base_url: const u8[:], ni: NoteIndex&) {
    ni.pool.clear();
    ni.targets.clear();
    ni.defs.clear();
    ni.cont_nodes.clear();
    ni.numbered.clear();
    let n_nodes = tree.nodes.len;
    ni.ref_num.clear(); ni.ref_num.resize(n_nodes, 0);
    ni.def_num.clear(); ni.def_num.resize(n_nodes, 0);
    ni.skip.clear(); ni.skip.resize(n_nodes, 0);
    ni.inline_target.clear(); ni.inline_target.resize(n_nodes, -1);

    var links: i64[>..] = [];
    var tmp: u8[>..] = [];
    var tmp2: u8[>..] = [];

    // Pass 1: index targets, backlinks, inline notes, and numbered paragraphs
    for n in tree.order {
        let t = node_tag(tree, n);
        let c = node_attr_or(tree, n, "class");
        let id = node_attr_or(tree, n, "id");
        let name = node_attr_or(tree, n, "name");
        let href = node_attr_or(tree, n, "href");

        if t == "sup" || contains_bytes(href, "#") || node_attr_or(tree, n, "data-definition").len > 0 ||
           contains_bytes(c, "foot") || contains_bytes(c, "aside-link") {
            links.push(n);
        }
        if id.len > 0 { note_set_target(ni, id, n); }
        else if name.len > 0 { note_set_target(ni, name, n); }

        if c == "footnote-footer" {
            let fc = dom_first_elem_child(tree, n);
            if fc >= 0 && node_tag(tree, fc) == "a" { ni.skip[fc] = 1; }
        }
        if c == "footnote-body-heading" {
            let marker = dom_first_elem_child(tree, n);
            let body = dom_next_elem_sibling(tree, n);
            if marker >= 0 && node_attr_or(tree, marker, "id").len > 0 && body >= 0 && node_tag(tree, body) == "p" {
                ni.inline_target[marker] = body;
                ni.skip[n] = 1;
                ni.skip[marker] = 1;
            }
        }
        if node_attr_or(tree, n, "data-type") == "footnote" {
            let fc = dom_first_elem_child(tree, n);
            if fc >= 0 && node_tag(tree, fc) == "sup" { ni.skip[fc] = 1; }
        }
        if c == "footdef" {
            let ns = tree.nodes[n].node_id;
            let ne = tree.nodes[n].stop;
            if ns > 0 {
                var k = ns - 1;
                while k < ne && k < tree.order.len {
                    let q = tree.order[k];
                    let qid = node_attr_or(tree, q, "id");
                    if qid.len > 0 {
                        tmp.clear(); tmp.append("label-"); tmp.append(qid);
                        note_set_target(ni, tmp[..], n);
                        break;
                    }
                    k += 1;
                }
            }
        }
        if t == "ol" && tree.nodes[n].parent > 0 && node_tag(tree, tree.nodes[n].parent) == "aside" {
            let st_attr = node_attr_or(tree, n, "start");
            if is_all_digits(st_attr) {
                var sv: i64 = 0;
                for si in st_attr.len { sv = sv * 10 + (st_attr[si] - '0'); }
                var ch = tree.nodes[n].first_child;
                var idx_i: i64 = 0;
                while ch >= 0 {
                    if !tree.nodes[ch].is_text {
                        tmp.clear(); tmp.append("aside-"); format(tmp, sv + idx_i);
                        note_set_target(ni, tmp[..], ch);
                        idx_i += 1;
                    }
                    ch = tree.nodes[ch].next_sibling;
                }
            }
        }
        if t == "a" {
            let hash_pos = find_bytes(href, "#", 0);
            let frag = if hash_pos >= 0 { href[hash_pos + 1..] } else { "" };
            if starts_with(frag, "_ftnref") && is_all_digits(frag[7..]) {
                var p = tree.nodes[n].parent;
                while p > 0 && node_tag(tree, p) != "p" { p = tree.nodes[p].parent; }
                if p > 0 {
                    tmp.clear(); tmp.append("_ftn"); tmp.append(frag[7..]);
                    note_set_target(ni, tmp[..], p);
                }
                ni.skip[n] = 1;
            }
            dom_raw_text(tree, n, tmp);
            if is_backlink_frag(frag) || is_backlink_class(c) ||
               node_attr_or(tree, n, "role") == "doc-backlink" ||
               (starts_with(href, "#") && starts_with_back_arrow(tmp[..])) {
                ni.skip[n] = 1;
            }
        }
        if str_has_ws_token(c, "inline-footnote", false) ||
           str_has_ws_token(c, "footnote-container", false) ||
           str_has_ws_token(c, "ltx_role_footnote", false) {
            let ns = tree.nodes[n].node_id;
            let ne = tree.nodes[n].stop;
            if ns > 0 {
                var k = ns - 1;
                while k < ne && k < tree.order.len {
                    let v = tree.order[k];
                    let vc = node_attr_or(tree, v, "class");
                    if vc == "footnoteContent" || vc == "footnote" || vc == "ltx_note_content" {
                        var ch = tree.nodes[v].first_child;
                        while ch >= 0 {
                            if !tree.nodes[ch].is_text {
                                let chc = node_attr_or(tree, ch, "class");
                                if contains_bytes(chc, "ltx_note_mark") || contains_bytes(chc, "ltx_tag_note") {
                                    ni.skip[ch] = 1;
                                }
                            }
                            ch = tree.nodes[ch].next_sibling;
                        }
                        ni.inline_target[n] = v;
                        break;
                    }
                    k += 1;
                }
            }
        }
        if t == "p" {
            var first_nb: i64 = -1;
            var ch = tree.nodes[n].first_child;
            while ch >= 0 {
                if !tree.nodes[ch].is_text || !is_blank(node_tag(tree, ch)) {
                    first_nb = ch;
                    break;
                }
                ch = tree.nodes[ch].next_sibling;
            }
            if first_nb >= 0 && !tree.nodes[first_nb].is_text {
                let marker = if node_tag(tree, first_nb) == "b" { dom_first_elem_child(tree, first_nb) } else { first_nb };
                if marker >= 0 && (node_tag(tree, marker) == "strong" || node_tag(tree, marker) == "sup") {
                    dom_norm_text(tree, marker, tmp);
                    if is_digits_1_to_4(tmp[..]) {
                        ni.numbered.push(NumberedNoteEntry { num: pool_push(ni.pool, tmp[..]), node: n, marker: marker });
                    }
                }
            }
        }
    }

    // Pass 2: LaTeXML bibliography in bibliography document order
    var bib_refs: i64[>..] = [];
    var bib_defs: i64[>..] = [];
    var is_bib_def: u8[>..] = [];
    is_bib_def.resize(n_nodes, 0);
    for n in links {
        if node_tag(tree, n) != "a" || !dom_has_class(tree, n, "ltx_ref") { continue; }
        let href = node_attr_or(tree, n, "href");
        let hp = find_bytes(href, "#", 0);
        if hp < 0 { continue; }
        let def = note_get_target(ni, href[hp + 1..]);
        if def >= 0 && dom_has_class(tree, def, "ltx_bibitem") && dom_has_ancestor_tag(tree, n, "cite") {
            bib_refs.push(n);
            bib_defs.push(def);
            is_bib_def[def] = 1;
        }
    }
    if bib_refs.len > 0 {
        for def in tree.order {
            if is_bib_def[def] != 0 {
                let num = ni.defs.len + 1;
                ni.def_num[def] = num;
                ni.defs.push(NoteDefEntry { node: def, number: num, .. });
                var ch = tree.nodes[def].first_child;
                while ch >= 0 {
                    if !tree.nodes[ch].is_text && dom_has_class(tree, ch, "ltx_tag_bibitem") {
                        ni.skip[ch] = 1;
                    }
                    ch = tree.nodes[ch].next_sibling;
                }
            }
        }
        for bi in bib_refs.len {
            note_connect(ni, tree, bib_refs[bi], bib_defs[bi]);
        }
    }

    // Register skipped inline marker targets
    for n in tree.order {
        if ni.inline_target[n] >= 0 && ni.skip[n] != 0 {
            let id = node_attr_or(tree, n, "id");
            if id.len > 0 { note_set_target(ni, id, ni.inline_target[n]); }
        }
    }

    let base_page = strip_url_query_hash(base_url);

    // Pass 3: resolve link candidates
    for n in links {
        if ni.skip[n] != 0 { continue; }
        let t = node_tag(tree, n);
        let c = node_attr_or(tree, n, "class");
        let href = node_attr_or(tree, n, "href");
        let nid = node_attr_or(tree, n, "id");
        let p = tree.nodes[n].parent;

        // 3a: Reciprocal `footnote-anchor` links matching current page
        if t == "a" && contains_bytes(href, "#") && dom_has_class(tree, n, "footnote-anchor") {
            let hp = find_bytes(href, "#", 0);
            let page = href[..hp];
            let fid = href[hp + 1..];
            let link_node = note_get_target(ni, fid);
            if nid.len > 0 && link_node >= 0 && tree.nodes[link_node].parent > 0 &&
               dom_has_class(tree, tree.nodes[link_node].parent, "footnote") {
                let lhref = node_attr_or(tree, link_node, "href");
                tmp.clear(); tmp.push('#'); tmp.append(nid);
                let lhp = find_bytes(lhref, "#", 0);
                let lpage = if lhp >= 0 { lhref[..lhp] } else { "" };
                if ends_with(lhref, tmp[..]) && (page.len == 0 || page == base_page || page == lpage) {
                    ni.skip[link_node] = 1;
                    note_connect(ni, tree, n, tree.nodes[link_node].parent);
                    continue;
                }
            }
        }

        // 3b: `<span class="fn"><a href="#note">1</a></span>` + numbered `<p>` continuations
        if t == "a" && p > 0 && dom_has_class(tree, p, "fn") && starts_with(href, "#") {
            dom_raw_text(tree, n, tmp);
            if is_all_digits(tmp[..]) {
                let def = note_get_target(ni, href[1..]);
                if def >= 0 && node_tag(tree, def) == "p" {
                    dom_norm_text(tree, def, tmp2);
                    var pref: u8[>..] = [];
                    pref.append(tmp[..]); pref.append(". ");
                    if starts_with(tmp2[..], pref[..]) {
                        let already = ni.def_num[def] > 0;
                        note_connect(ni, tree, n, def);
                        if !already && tree.nodes[def].parent > 0 &&
                           is_notes_container_class(node_attr_or(tree, tree.nodes[def].parent, "class")) {
                            let cstart = ni.cont_nodes.len;
                            var sib = tree.nodes[def].next_sibling;
                            while sib >= 0 {
                                if tree.nodes[sib].is_text {
                                    if !is_blank(node_tag(tree, sib)) { break; }
                                    sib = tree.nodes[sib].next_sibling;
                                    continue;
                                }
                                if node_tag(tree, sib) != "p" || node_attr_or(tree, sib, "id").len > 0 { break; }
                                dom_norm_text(tree, sib, tmp2);
                                if starts_with_num_dot_space(tmp2[..]) { break; }
                                ni.cont_nodes.push(sib);
                                ni.skip[sib] = 1;
                                sib = tree.nodes[sib].next_sibling;
                            }
                            let dnum = ni.def_num[def];
                            if dnum > 0 && dnum <= ni.defs.len {
                                ni.defs[dnum - 1].cont_start = cstart;
                                ni.defs[dnum - 1].cont_len = ni.cont_nodes.len - cstart;
                            }
                        }
                        continue;
                    }
                }
            }
        }

        // 3c: `footnoteref-*`, `sup.footnote-ref`, `data-type="noteref"`
        if c == "footnoteref" && starts_with(nid, "footnoteref-") {
            tmp.clear(); tmp.append("footnote-"); tmp.append(nid[12..]);
            note_connect(ni, tree, n, note_get_target(ni, tmp[..]));
            continue;
        }
        if t == "sup" && c == "footnote-ref" && p > 0 {
            let pid = node_attr_or(tree, p, "id");
            if starts_with(pid, "ft-") && is_all_digits(pid[3..]) {
                dom_norm_text(tree, n, tmp2);
                tmp.clear(); tmp.append("fn"); tmp.append(tmp2[..]);
                note_connect(ni, tree, p, note_get_target(ni, tmp[..]));
                continue;
            }
        }
        if t == "a" && node_attr_or(tree, n, "data-type") == "noteref" && contains_bytes(href, "#") {
            let hp = find_bytes(href, "#", 0);
            note_connect(ni, tree, n, note_get_target(ni, href[hp + 1..]));
            continue;
        }
        if t == "a" && dom_has_class(tree, n, "footnote-reference") && starts_with(href, "#") && note_get_target(ni, href[1..]) < 0 {
            ni.skip[n] = 1;
        }
        if ni.inline_target[n] >= 0 {
            note_connect(ni, tree, n, ni.inline_target[n]);
            continue;
        }
        if t == "sup" && dom_elem_child_count(tree, n) == 0 {
            dom_norm_text(tree, n, tmp);
            var found_num: i64 = -1;
            var found_mk: i64 = -1;
            for item in ni.numbered {
                if pool_get(ni.pool[..], item.num) == tmp[..] {
                    found_num = item.node;
                    found_mk = item.marker;
                }
            }
            if found_num >= 0 && tree.nodes[found_num].node_id > tree.nodes[n].node_id && found_mk != n {
                note_connect(ni, tree, n, found_num);
                if found_mk >= 0 { ni.skip[found_mk] = 1; }
                continue;
            }
        }

        // 3d: Generic `#id` / `data-definition` / `footref` / `aside-link`
        var target_id: u8[>..] = [];
        let data_def = node_attr_or(tree, n, "data-definition");
        if t == "sup" && contains_word_icase(c, "caption") {
            dom_norm_text(tree, n, tmp2);
            target_id.append("footnote-"); target_id.append(tmp2[..]);
        } else if c == "footref" {
            let f_attr = node_attr_or(tree, n, "for");
            if f_attr.len > 0 { target_id.append("label-"); target_id.append(f_attr); }
        } else if data_def.len > 0 {
            target_id.append(data_def);
        } else if contains_bytes(c, "aside-link") {
            dom_norm_text(tree, n, tmp2);
            target_id.append("aside-"); target_id.append(tmp2[..]);
        } else if starts_with(href, "#") && href.len > 1 {
            target_id.append(href[1..]);
        }
        if target_id.len == 0 { continue; }
        var def = note_get_target(ni, target_id[..]);
        if def < 0 { continue; }

        if starts_with(target_id[..], "ref") && is_all_digits(target_id[3..]) && starts_with(node_attr_or(tree, def, "href"), "#") {
            ni.skip[n] = 1;
            continue;
        }
        let role = node_attr_or(tree, n, "role");
        let looks_ref = data_def.len > 0 || is_footnote_id_pattern(target_id[..]) ||
                        (p > 0 && node_tag(tree, p) == "sup") ||
                        contains_icase(c, "footnote") || contains_icase(c, "noteref") ||
                        contains_icase(role, "footnote") || contains_icase(role, "noteref") ||
                        dom_has_elem_child_tag(tree, n, "sup");
        if !looks_ref { continue; }
        if def == n || ni.skip[n] != 0 { continue; }

        if node_tag(tree, def) == "sup" && tree.nodes[def].parent > 0 &&
           contains_bytes(node_attr_or(tree, tree.nodes[def].parent, "class"), "footnote-definition") {
            def = tree.nodes[def].parent;
        }
        var def_blank_span = false;
        if node_tag(tree, def) == "span" {
            dom_raw_text(tree, def, tmp);
            def_blank_span = is_blank(tmp[..]);
        }
        if node_tag(tree, def) == "a" || def_blank_span {
            var cur = tree.nodes[def].parent;
            while cur > 0 {
                let ct = node_tag(tree, cur);
                if ct == "li" || ct == "p" || ct == "aside" || ct == "dd" || node_attr_or(tree, cur, "class") == "reference" {
                    ni.skip[def] = 1;
                    def = cur;
                    break;
                }
                cur = tree.nodes[cur].parent;
            }
        }
        note_connect(ni, tree, n, def);
    }

    // Pass 4: numbered note continuations
    for item in ni.numbered {
        let n = item.node;
        let dnum = ni.def_num[n];
        if dnum == 0 || node_attr_or(tree, n, "class") == "footnote" { continue; }
        let par = tree.nodes[n].parent;
        if par <= 0 { continue; }
        var after_rule = false;
        var ch = tree.nodes[par].first_child;
        while ch >= 0 && ch != n {
            if !tree.nodes[ch].is_text && node_tag(tree, ch) == "hr" { after_rule = true; break; }
            ch = tree.nodes[ch].next_sibling;
        }
        let cstart = ni.cont_nodes.len;
        var sib = dom_next_elem_sibling(tree, n);
        while sib >= 0 {
            let st = node_tag(tree, sib);
            if st == "p" {
                dom_norm_text(tree, sib, tmp);
                if tmp.len == 0 { sib = dom_next_elem_sibling(tree, sib); continue; }
            }
            if ni.def_num[sib] > 0 || (st != "ul" && st != "ol" && st != "p") || (st == "p" && !after_rule) {
                break;
            }
            ni.cont_nodes.push(sib);
            ni.skip[sib] = 1;
            sib = dom_next_elem_sibling(tree, sib);
        }
        if ni.cont_nodes.len > cstart && dnum <= ni.defs.len {
            ni.defs[dnum - 1].cont_start = cstart;
            ni.defs[dnum - 1].cont_len = ni.cont_nodes.len - cstart;
        }
    }
}
