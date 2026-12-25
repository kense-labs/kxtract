// React Streaming SSR static section restoration ($RC / $RS placeholder splicing).
// Mirrors `packages/dom-extractor/src/stream.js` without executing any page code.
namespace kxtract;

import std;

struct StreamPair {
    src_id: Span = Span { .. },
    dst_id: Span = Span { .. },
}

struct StreamRecord {
    id:        Span = Span { .. },
    is_slot:   bool = false,
    open_pos:  i64  = 0,
    start_pos: i64  = 0,
    close_pos: i64  = 0,
    end_pos:   i64  = 0,
    used:      bool = false,
}

struct SpliceOp {
    open_pos: i64 = 0,
    end_pos:  i64 = 0,
    src_idx:  i64 = -1, // >= 0 means replace [open_pos..end_pos] with rendered segment[src_idx]; -1 means remove segment
}

fn is_valid_slot_id(s: const u8[:]) -> bool {
    if s.len < 3 { return false; }
    if (s[0] != 'B' && s[0] != 'P') || s[1] != ':' { return false; }
    for i in 2..s.len {
        let c = s[i];
        if !is_ascii_alnum(c) && c != '_' { return false; }
    }
    return true;
}

// Parse attributes of an opening tag slice `tag_inner` (after tag name), returning id and whether hidden attr exists.
fn parse_stream_tag_attrs(tag_inner: const u8[:], id_out: u8[>..]&, has_hidden: bool&) {
    id_out.clear();
    has_hidden = false;
    var i: i64 = 0;
    let n = tag_inner.len;
    while i < n {
        while i < n && (is_ascii_ws(tag_inner[i]) || tag_inner[i] == '/') { i += 1; }
        if i >= n { break; }
        let kstart = i;
        while i < n && !is_ascii_ws(tag_inner[i]) && tag_inner[i] != '=' && tag_inner[i] != '/' && tag_inner[i] != '>' {
            i += 1;
        }
        let kname = tag_inner[kstart..i];
        while i < n && is_ascii_ws(tag_inner[i]) { i += 1; }
        var has_val = false;
        var vstart: i64 = i;
        var vend: i64 = i;
        if i < n && tag_inner[i] == '=' {
            has_val = true;
            i += 1;
            while i < n && is_ascii_ws(tag_inner[i]) { i += 1; }
            if i < n && (tag_inner[i] == '"' || tag_inner[i] == '\'') {
                let q = tag_inner[i];
                i += 1;
                vstart = i;
                while i < n && tag_inner[i] != q { i += 1; }
                vend = i;
                if i < n { i += 1; }
            } else {
                vstart = i;
                while i < n && !is_ascii_ws(tag_inner[i]) && tag_inner[i] != '>' { i += 1; }
                vend = i;
            }
        }
        if ascii_eq_icase(kname, "id") && has_val {
            id_out.clear();
            id_out.append(tag_inner[vstart..vend]);
        } else if ascii_eq_icase(kname, "hidden") {
            if !has_val || vend == vstart { has_hidden = true; }
        }
    }
}

fn find_pair_src(pair_pool: const u8[:], pairs: const StreamPair[:], id: const u8[:]) -> bool {
    for p in pairs {
        if pool_get(pair_pool, p.src_id) == id { return true; }
    }
    return false;
}

recursive fn render_splices(html: const u8[:], ops: const SpliceOp[:], segs: StreamRecord[>..]&,
                            start: i64, end: i64, out: u8[>..]&, depth: i64) {
    if depth > 64 {
        out.append(html[start..end]);
        return;
    }
    var cur = start;
    for op in ops {
        if op.open_pos < cur || op.end_pos > end { continue; }
        if op.open_pos > cur { out.append(html[cur..op.open_pos]); }
        if op.src_idx >= 0 && op.src_idx < segs.len && !segs[op.src_idx].used {
            segs[op.src_idx].used = true;
            let s0 = segs[op.src_idx].start_pos;
            let s1 = segs[op.src_idx].close_pos;
            if s0 >= 0 && s1 >= s0 && s1 <= html.len {
                render_splices(html, ops, segs, s0, s1, out, depth + 1);
            }
        }
        cur = op.end_pos;
    }
    if cur < end { out.append(html[cur..end]); }
}

fn restore_sections(html: const u8[:], pair_pool: const u8[:], pairs: const StreamPair[:], out: u8[>..]&) {
    out.clear();
    if pairs.len == 0 {
        out.append(html);
        return;
    }
    var rec_pool: u8[>..] = [];
    var slots: StreamRecord[>..] = [];
    var segs: StreamRecord[>..] = [];
    // Stack of open tags: store index into a tracked record (-1 if untracked), plus tag kind (1=template, 2=div, 0=other)
    var st_kind: i32[>..] = [];
    var st_rec: i64[>..] = [];
    var st_is_slot: bool[>..] = [];

    var id_buf: u8[>..] = [];
    var i: i64 = 0;
    let n = html.len;
    while i < n {
        let lt = find_bytes(html, "<", i);
        if lt < 0 { break; }
        if lt + 1 >= n { break; }
        let next = html[lt + 1];
        if next == '!' {
            if lt + 3 < n && html[lt + 2] == '-' && html[lt + 3] == '-' {
                let end_c = find_bytes(html, "-->", lt + 4);
                if end_c < 0 { break; }
                i = end_c + 3;
            } else {
                let gt = find_bytes(html, ">", lt + 2);
                if gt < 0 { break; }
                i = gt + 1;
            }
            continue;
        }
        if next == '?' {
            let gt = find_bytes(html, ">", lt + 2);
            if gt < 0 { break; }
            i = gt + 1;
            continue;
        }

        let is_close = next == '/';
        var p = if is_close { lt + 2 } else { lt + 1 };
        let tstart = p;
        while p < n && (is_ascii_alnum(html[p]) || html[p] == '-' || html[p] == ':') { p += 1; }
        let tname = html[tstart..p];
        if tname.len == 0 {
            i = lt + 1;
            continue;
        }
        // Scan to closing '>' respecting quotes
        var q: u8 = 0;
        var gt = p;
        while gt < n {
            let c = html[gt];
            if q != 0 {
                if c == q { q = 0; }
            } else if c == '"' || c == '\'' {
                q = c;
            } else if c == '>' {
                break;
            }
            gt += 1;
        }
        if gt >= n { break; }
        let tag_end = gt + 1;

        let is_tmpl = ascii_eq_icase(tname, "template");
        let is_div = ascii_eq_icase(tname, "div");

        if is_close {
            if is_tmpl || is_div {
                let want_kind: i32 = if is_tmpl { 1 } else { 2 };
                // Pop matching element
                var found: i64 = -1;
                var k = st_kind.len - 1;
                while k >= 0 {
                    if st_kind[k] == want_kind { found = k; break; }
                    k -= 1;
                }
                if found >= 0 {
                    let rec_idx = st_rec[found];
                    let rec_slot = st_is_slot[found];
                    st_kind.resize(found);
                    st_rec.resize(found);
                    st_is_slot.resize(found);
                    if rec_idx >= 0 {
                        if rec_slot {
                            slots[rec_idx].close_pos = lt;
                            slots[rec_idx].end_pos = tag_end;
                        } else {
                            segs[rec_idx].close_pos = lt;
                            segs[rec_idx].end_pos = tag_end;
                        }
                    }
                }
            }
            i = tag_end;
            continue;
        }

        // Skip raw text content of <script> and <style>
        if ascii_eq_icase(tname, "script") {
            let close_s = find_bytes_icase(html, "</script>", tag_end);
            i = if close_s >= 0 { close_s + 9 } else { n };
            continue;
        }
        if ascii_eq_icase(tname, "style") {
            let close_s = find_bytes_icase(html, "</style>", tag_end);
            i = if close_s >= 0 { close_s + 8 } else { n };
            continue;
        }

        let self_closing = gt > p && html[gt - 1] == '/';
        if !self_closing && (is_tmpl || is_div) {
            var has_hidden = false;
            parse_stream_tag_attrs(html[p..gt], id_buf, has_hidden);
            var rec_idx: i64 = -1;
            var rec_slot = false;
            if is_tmpl && is_valid_slot_id(id_buf[..]) {
                rec_idx = slots.len;
                rec_slot = true;
                slots.push(StreamRecord {
                    id: pool_push(rec_pool, id_buf[..]),
                    is_slot: true,
                    open_pos: lt,
                    start_pos: lt,
                    close_pos: -1,
                    end_pos: -1,
                    used: false,
                });
            } else if is_div && has_hidden && id_buf.len > 0 && find_pair_src(pair_pool, pairs, id_buf[..]) {
                rec_idx = segs.len;
                rec_slot = false;
                segs.push(StreamRecord {
                    id: pool_push(rec_pool, id_buf[..]),
                    is_slot: false,
                    open_pos: lt,
                    start_pos: tag_end,
                    close_pos: -1,
                    end_pos: -1,
                    used: false,
                });
            }
            st_kind.push(if is_tmpl { 1 } else { 2 });
            st_rec.push(rec_idx);
            st_is_slot.push(rec_slot);
        }
        i = tag_end;
    }

    // Build sorted SpliceOp list (forward references only, once per slot)
    var ops: SpliceOp[>..] = [];
    for pair in pairs {
        let sid = pool_get(pair_pool, pair.src_id);
        let did = pool_get(pair_pool, pair.dst_id);
        var s_idx: i64 = -1;
        for si in segs.len {
            if pool_get(rec_pool[..], segs[si].id) == sid && segs[si].end_pos >= 0 {
                s_idx = si;
                break;
            }
        }
        var d_idx: i64 = -1;
        for di in slots.len {
            if pool_get(rec_pool[..], slots[di].id) == did && slots[di].end_pos >= 0 {
                d_idx = di;
                break;
            }
        }
        if s_idx < 0 || d_idx < 0 { continue; }
        if slots[d_idx].used || slots[d_idx].end_pos > segs[s_idx].open_pos { continue; }
        slots[d_idx].used = true;
        ops.push(SpliceOp { open_pos: slots[d_idx].open_pos, end_pos: slots[d_idx].end_pos, src_idx: s_idx });
        ops.push(SpliceOp { open_pos: segs[s_idx].open_pos, end_pos: segs[s_idx].end_pos, src_idx: -1 });
    }
    if ops.len == 0 {
        out.append(html);
        return;
    }
    // Insertion sort ops by open_pos (at most 128 ops)
    for k in 1..ops.len {
        let cur_op = ops[k];
        var j = k - 1;
        while j >= 0 && ops[j].open_pos > cur_op.open_pos {
            ops[j + 1] = ops[j];
            j -= 1;
        }
        ops[j + 1] = cur_op;
    }
    render_splices(html, ops[..], segs, 0, html.len, out, 0);
}
