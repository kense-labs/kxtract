// Structured discussion thread extractors (Twitter/X, ChatGPT, GitHub Issues/PRs,
// Gmail, Mastodon, Old Reddit, Hacker News).
// Mirrors `packages/dom-extractor/src/discussions.js`.
namespace kxtract;

import std;

fn is_x_host_url(u: const u8[:]) -> bool {
    return contains_icase(u, "//x.com/") || contains_icase(u, "//www.x.com/") ||
           contains_icase(u, "//twitter.com/") || contains_icase(u, "//www.twitter.com/");
}

fn is_handle_char(c: u8) -> bool {
    return is_ascii_alnum(c) || c == '_';
}

// Mirrors `readableHandles(markdown)` in `discussions.js`.
fn compact_readable_handles(md: const u8[:], out: u8[>..]&) {
    out.clear();
    if !contains_bytes(md, "[@") || contains_bytes(md, "`") {
        out.append(md);
        return;
    }
    var i: i64 = 0;
    while i < md.len {
        if md[i] == '[' && i + 2 < md.len && md[i + 1] == '@' &&
           (i == 0 || (md[i - 1] != '!' && md[i - 1] != '\\')) {
            var p = i + 2;
            var h_unesc: u8[>..] = [];
            var ok_h = true;
            var h_cnt: i64 = 0;
            while p < md.len && md[p] != ']' {
                if md[p] == '\\' && p + 1 < md.len && md[p + 1] == '_' {
                    h_unesc.push('_');
                    h_cnt += 1;
                    p += 2;
                } else if is_ascii_alnum(md[p]) || md[p] == '_' {
                    h_unesc.push(md[p]);
                    h_cnt += 1;
                    p += 1;
                } else {
                    ok_h = false;
                    break;
                }
            }
            if ok_h && h_cnt >= 1 && h_cnt <= 15 && p + 2 < md.len && md[p] == ']' && md[p + 1] == '(' {
                let raw_handle = md[i + 2..p];
                let rp = find_bytes(md, ")", p + 2);
                if rp > p + 2 {
                    let href = md[p + 2..rp];
                    var u_start: i64 = -1;
                    if starts_with_icase(href, "https://x.com/") { u_start = 14; }
                    else if starts_with_icase(href, "http://x.com/") { u_start = 13; }
                    else if starts_with_icase(href, "https://www.x.com/") { u_start = 18; }
                    else if starts_with_icase(href, "http://www.x.com/") { u_start = 17; }
                    else if starts_with_icase(href, "https://twitter.com/") { u_start = 20; }
                    else if starts_with_icase(href, "http://twitter.com/") { u_start = 19; }
                    else if starts_with_icase(href, "https://www.twitter.com/") { u_start = 24; }
                    else if starts_with_icase(href, "http://www.twitter.com/") { u_start = 23; }
                    if u_start > 0 && u_start < href.len {
                        var u_end = href.len;
                        if u_end > u_start && href[u_end - 1] == '/' { u_end -= 1; }
                        let user = href[u_start..u_end];
                        var ok_u = user.len >= 1 && user.len <= 15;
                        for ui in user.len { if !is_handle_char(user[ui]) { ok_u = false; break; } }
                        if ok_u && ascii_eq_icase(h_unesc[..], user) {
                            out.push('@');
                            out.append(raw_handle);
                            i = rp + 1;
                            continue;
                        }
                    }
                }
            }
        }
        out.push(md[i]);
        i += 1;
    }
}

fn format_discussion_entry(author: const u8[:], date_s: const u8[:], body_plain: const u8[:],
                           body_md: const u8[:], score: const u8[:], href: const u8[:],
                           quote: bool, plain_out: u8[>..]&, md_out: u8[>..]&) {
    var label: u8[>..] = [];
    if author.len > 0 { label.append(author); }
    if date_s.len > 0 {
        if label.len > 0 { label.append(" \xC2\xB7 "); }
        label.append(date_s);
    }
    if score.len > 0 {
        if label.len > 0 { label.append(" \xC2\xB7 "); }
        label.append(score);
    }

    var title: u8[>..] = [];
    var esc_buf: u8[>..] = [];
    if author.len > 0 {
        title.append("**");
        md_escape_into(author, title);
        title.append("**");
    }
    if date_s.len > 0 {
        if title.len > 0 { title.append(" \xC2\xB7 "); }
        if href.len > 0 {
            title.push('[');
            md_escape_into(date_s, title);
            title.append("](");
            title.append(href);
            title.push(')');
        } else {
            md_escape_into(date_s, title);
        }
    }
    if score.len > 0 {
        if title.len > 0 { title.append(" \xC2\xB7 "); }
        md_escape_into(score, title);
    }

    var clean_md: u8[>..] = [];
    normalize_markdown(body_md, clean_md);

    // Replace `  \n` -> `\n` and escape leading `^\d+\. ` -> `\d+\. `
    var b_md: u8[>..] = [];
    var pos: i64 = 0;
    while pos < clean_md.len {
        let nl = find_bytes(clean_md[..], "\n", pos);
        let lend = if nl < 0 { clean_md.len } else { nl };
        var line = clean_md[pos..lend];
        if ends_with(line, "  ") && nl >= 0 { line = line[..line.len - 2]; }
        if pos > 0 { b_md.push('\n'); }
        // Escape leading `N. `
        var d: i64 = 0;
        while d < line.len && is_ascii_digit(line[d]) { d += 1; }
        if d > 0 && d + 1 < line.len && line[d] == '.' && line[d + 1] == ' ' {
            b_md.append(line[..d]);
            b_md.append("\\. ");
            b_md.append(line[d + 2..]);
        } else {
            b_md.append(line);
        }
        pos = if nl < 0 { clean_md.len } else { nl + 1 };
    }

    var full_md: u8[>..] = [];
    full_md.append(title[..]);
    full_md.append("\n\n");
    full_md.append(b_md[..]);

    var p_full: u8[>..] = [];
    p_full.append(label[..]);
    p_full.push('\n');
    p_full.append(trim_ws(body_plain));
    append_block_wrap(p_full[..], plain_out);

    if quote {
        var q_md: u8[>..] = [];
        var qp: i64 = 0;
        while qp <= full_md.len {
            let nl = find_bytes(full_md[..], "\n", qp);
            let lend = if nl < 0 { full_md.len } else { nl };
            if qp > 0 { q_md.push('\n'); }
            q_md.append("> ");
            q_md.append(full_md[qp..lend]);
            if nl < 0 { break; }
            qp = nl + 1;
        }
        append_block_wrap(q_md[..], md_out);
    } else {
        append_block_wrap(full_md[..], md_out);
    }
    let _ = esc_buf.len;
}

fn extract_iso_prefix_10(s: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if s.len < 10 { return false; }
    if is_ascii_digit(s[0]) && is_ascii_digit(s[1]) && is_ascii_digit(s[2]) && is_ascii_digit(s[3]) &&
       s[4] == '-' && is_ascii_digit(s[5]) && is_ascii_digit(s[6]) && s[7] == '-' &&
       is_ascii_digit(s[8]) && is_ascii_digit(s[9]) {
        out.append(s[..10]);
        return true;
    }
    return false;
}

fn extract_status_handle_and_id(href: const u8[:], handle_out: u8[>..]&, id_out: u8[>..]&) -> bool {
    handle_out.clear();
    id_out.clear();
    let st = find_bytes(href, "/status/", 0);
    if st < 0 { return false; }
    var p = st + 8;
    let id_s = p;
    while p < href.len && is_ascii_digit(href[p]) { p += 1; }
    if p == id_s { return false; }
    if p < href.len && href[p] != '/' && href[p] != '?' && href[p] != '#' { return false; }
    id_out.append(href[id_s..p]);
    // Find handle segment right before `/status/`
    var hs = st - 1;
    while hs >= 0 && href[hs] != '/' { hs -= 1; }
    if hs + 1 < st { handle_out.append(href[hs + 1..st]); }
    return true;
}

fn is_status_permalink(tree: const DomTree&, idx: i64) -> bool {
    if node_tag(tree, idx) != "a" { return false; }
    var h: u8[>..] = [];
    var id: u8[>..] = [];
    return extract_status_handle_and_id(node_attr_or(tree, idx, "href"), h, id);
}

// Collect elements inside `tweet_idx` stopping at any nested `<article>` (quote tweet).
fn collect_tweet_own_nodes(tree: const DomTree&, tweet_idx: i64, out: i64[>..]&) {
    out.clear();
    let s_id = tree.nodes[tweet_idx].node_id;
    let e_id = tree.nodes[tweet_idx].stop;
    if s_id <= 0 { return; }
    var k = s_id; // start after `tweet_idx`
    while k < e_id && k < tree.order.len {
        let ni = tree.order[k];
        if node_tag(tree, ni) == "article" {
            // Skip entire nested `<article>` subtree using its `stop` preorder id!
            k = tree.nodes[ni].stop;
            continue;
        }
        out.push(ni);
        k += 1;
    }
}

fn idx_in_list(val: i64, list: const i64[:]) -> bool {
    for x in list { if x == val { return true; } }
    return false;
}

// Formally verified discussion quote nesting depth clamp (0..16).
fn clamp_quote_depth(level: i64) -> i64
    ensures bounded_depth: 0 <= result && result <= 16
{
    if level <= 0 { return 0; }
    if level > 16 { return 16; }
    return level;
}

// Formally verified Hacker News pixel-indent to nesting level conversion (`floor(width / 40)` clamped to 0..16).
fn hn_indent_level(width_px: i64) -> i64
    ensures bounded_hn_level: 0 <= result && result <= 16
{
    if width_px <= 0 { return 0; }
    let lvl = width_px / 40;
    if lvl > 16 { return 16; }
    return lvl;
}

fn find_first_with_class(tree: const DomTree&, root_idx: i64, cls_name: const u8[:]) -> i64 {
    if root_idx == 0 {
        for ni in tree.order {
            if dom_has_class(tree, ni, cls_name) { return ni; }
        }
        return -1;
    }
    let s_id = tree.nodes[root_idx].node_id;
    let e_id = tree.nodes[root_idx].stop;
    if s_id <= 0 { return -1; }
    var k = s_id - 1;
    while k < e_id && k < tree.order.len {
        let ni = tree.order[k];
        if dom_has_class(tree, ni, cls_name) { return ni; }
        k += 1;
    }
    return -1;
}

fn get_norm_by_class(tree: const DomTree&, root_idx: i64, cls_name: const u8[:], out: u8[>..]&) {
    out.clear();
    let hit = find_first_with_class(tree, root_idx, cls_name);
    if hit >= 0 { dom_norm_text(tree, hit, out); }
}

fn trim_gmail_quote_body(s: const u8[:], out: u8[>..]&) {
    out.clear();
    // Split before `\n\s*(?:(?:&gt;|>)\s*)?On [^\n]{1,220}wrote:` or `\n\s*--\s*\n`
    var cut = s.len;
    var pos: i64 = 0;
    while pos < s.len {
        let nl = find_bytes(s, "\n", pos);
        if nl < 0 { break; }
        var p = nl + 1;
        while p < s.len && (s[p] == ' ' || s[p] == '\t') { p += 1; }
        let line_nl = find_bytes(s, "\n", p);
        let lend = if line_nl < 0 { s.len } else { line_nl };
        let line = s[p..lend];
        // Check `--` signature delimiter line
        if trim_ws(line) == "--" && line_nl >= 0 {
            cut = nl;
            break;
        }
        var q: i64 = 0;
        if starts_with(line, "&gt;") { q = 4; }
        else if starts_with(line, ">") { q = 1; }
        while q < line.len && (line[q] == ' ' || line[q] == '\t') { q += 1; }
        let rest = line[q..];
        if starts_with(rest, "On ") && rest.len <= 230 && contains_bytes(rest, "wrote:") {
            cut = nl;
            break;
        }
        pos = nl + 1;
    }
    out.append(trim_ws(s[..cut]));
}

struct NestComment {
    level: i64  = 0,
    plain: Span = Span { .. },
    md:    Span = Span { .. },
}

fn append_nested_comments(comments: const NestComment[:], pool: const u8[:],
                          plain_out: u8[>..]&, md_out: u8[>..]&) {
    if comments.len == 0 { return; }
    var out_pool: u8[>..] = [];
    var out_p: Span[>..] = [];
    var out_m: Span[>..] = [];

    var pref: u8[>..] = [];
    var tmp_p: u8[>..] = [];
    var tmp_m: u8[>..] = [];

    for c in comments {
        let lvl = clamp_quote_depth(c.level);
        let cp = pool_get(pool, c.plain);
        let cm = pool_get(pool, c.md);
        if lvl == 0 || out_m.len == 0 {
            out_p.push(pool_push(out_pool, cp));
            out_m.push(pool_push(out_pool, cm));
            continue;
        }
        let last_i = out_m.len - 1;
        tmp_p.clear();
        tmp_p.append(pool_get(out_pool[..], out_p[last_i]));
        tmp_p.append(cp);
        out_p[last_i] = pool_push(out_pool, tmp_p[..]);

        pref.clear();
        for _ in 0..lvl { pref.append("> "); }
        let prev_m = pool_get(out_pool[..], out_m[last_i]);
        var prev_end = prev_m.len;
        while prev_end > 0 && is_ascii_ws(prev_m[prev_end - 1]) { prev_end -= 1; }

        tmp_m.clear();
        tmp_m.append(prev_m[..prev_end]);
        tmp_m.push('\n');
        tmp_m.append(pref[..]);
        tmp_m.push('\n');
        let tr_cm = trim_ws(cm);
        var pos: i64 = 0;
        while pos <= tr_cm.len {
            let nl = find_bytes(tr_cm, "\n", pos);
            let lend = if nl < 0 { tr_cm.len } else { nl };
            if pos > 0 { tmp_m.push('\n'); }
            tmp_m.append(pref[..]);
            tmp_m.append(tr_cm[pos..lend]);
            if nl < 0 { break; }
            pos = nl + 1;
        }
        tmp_m.append("\n\n");
        out_m[last_i] = pool_push(out_pool, tmp_m[..]);
    }

    for i in out_m.len {
        plain_out.append(pool_get(out_pool[..], out_p[i]));
        md_out.append(pool_get(out_pool[..], out_m[i]));
    }
}

fn append_discussion_with_comments(lead_p: const u8[:], lead_m: const u8[:],
                                   comments: const NestComment[:], c_pool: const u8[:],
                                   plain_out: u8[>..]&, md_out: u8[>..]&) {
    plain_out.append(lead_p);
    md_out.append(lead_m);
    if comments.len > 0 {
        append_block_wrap("Comments", plain_out);
        append_block_wrap("---\n\n## Comments", md_out);
        append_nested_comments(comments, c_pool, plain_out, md_out);
    }
}

fn parse_nonneg_int(s: const u8[:]) -> i64 {
    let tr = trim_ws(s);
    if tr.len == 0 { return 0; }
    var v: i64 = 0;
    for i in tr.len {
        if !is_ascii_digit(tr[i]) { break; }
        if v < 1000000 { v = v * 10 + (tr[i] - '0'); }
    }
    return v;
}

// Mirrors all branches of `discussionContent(all, base, render)`. Returns `(matched, is_email)`.
fn try_render_discussion(tree: const DomTree&, notes: const NoteIndex&, sem: SemanticStore&,
                         st: DocRenderState&, res: ExtractionResult&,
                         plain_out: u8[>..]&, md_out: u8[>..]&, linked_md_out: u8[>..]&) -> bool, bool {
    plain_out.clear();
    md_out.clear();
    linked_md_out.clear();

    // 1. ChatGPT conversation turns (`data-message-author-role="user|assistant"`)
    var turns: i64[>..] = [];
    for ni in tree.order {
        let r = node_attr_or(tree, ni, "data-message-author-role");
        if r == "user" || r == "assistant" { turns.push(ni); }
    }
    if turns.len > 0 {
        var last_role: u8[>..] = [];
        for turn in turns {
            let role = node_attr_or(tree, turn, "data-message-author-role");
            if role != last_role[..] {
                if last_role.len > 0 { append_block_wrap("---", md_out); }
                let speaker = if role == "user" { "You said" } else { "ChatGPT said" };
                append_block_wrap(speaker, plain_out);
                var sp_md: u8[>..] = [];
                sp_md.append("**"); sp_md.append(speaker); sp_md.append("**");
                append_block_wrap(sp_md[..], md_out);
                last_role.clear();
                last_role.append(role);
            }
            doc_render_node(tree, turn, false, notes, sem, st, res, plain_out, md_out, 0);
        }
        return true, false;
    }

    // 2. GitHub Issue body (`data-testid="issue-body"` + `#issue-body-viewer`)
    var gh_issue: i64 = -1;
    for ni in tree.order {
        if node_attr_or(tree, ni, "data-testid") == "issue-body" { gh_issue = ni; break; }
    }
    if gh_issue >= 0 {
        let is_id = tree.nodes[gh_issue].node_id;
        let ie_id = tree.nodes[gh_issue].stop;
        var viewer: i64 = -1;
        var login: i64 = -1;
        var badge: i64 = -1;
        var heading: i64 = -1;
        var tmp_s: u8[>..] = [];
        if is_id > 0 {
            var k = is_id - 1;
            while k < ie_id && k < tree.order.len {
                let n = tree.order[k];
                let nt = node_tag(tree, n);
                if viewer < 0 && node_attr_or(tree, n, "id") == "issue-body-viewer" { viewer = n; }
                if login < 0 && nt == "a" && contains_bytes(node_attr_or(tree, n, "class"), "authorLoginLink") { login = n; }
                if badge < 0 && nt == "span" {
                    dom_raw_text(tree, n, tmp_s);
                    let tr = trim_ws(tmp_s[..]);
                    if tr == "Contributor" || tr == "Member" || tr == "Owner" || tr == "Collaborator" { badge = n; }
                }
                if heading < 0 && nt == "h2" { heading = n; }
                k += 1;
            }
        }
        if viewer >= 0 {
            if heading >= 0 {
                dom_norm_text(tree, heading, tmp_s);
                append_block_wrap(tmp_s[..], plain_out);
                var hm: u8[>..] = [];
                hm.append("## "); md_escape_into(tmp_s[..], hm);
                append_block_wrap(hm[..], md_out);
            }
            if login >= 0 { doc_render_node(tree, login, false, notes, sem, st, res, plain_out, md_out, 0); }
            if badge >= 0 {
                dom_norm_text(tree, badge, tmp_s);
                append_block_wrap(tmp_s[..], plain_out);
                var bm: u8[>..] = [];
                md_escape_into(tmp_s[..], bm);
                append_block_wrap(bm[..], md_out);
            }
            doc_render_node(tree, viewer, false, notes, sem, st, res, plain_out, md_out, 0);
            return true, false;
        }
    }

    // 3. GitHub PR / Issue timeline comments (`.js-comment-body` + `.timeline-comment-group`)
    if find_first_with_class(tree, 0, "js-comment-body") >= 0 && find_first_with_class(tree, 0, "timeline-comment-group") >= 0 {
        var bodies: i64[>..] = [];
        for ni in tree.order {
            if dom_has_class(tree, ni, "js-comment-body") { bodies.push(ni); }
        }
        var lead_p: u8[>..] = [];
        var lead_m: u8[>..] = [];
        doc_render_node(tree, bodies[0], false, notes, sem, st, res, lead_p, lead_m, 0);
        var c_pool: u8[>..] = [];
        var comments: NestComment[>..] = [];
        var auth_b: u8[>..] = [];
        var dt_b: u8[>..] = [];
        var bp: u8[>..] = [];
        var bm: u8[>..] = [];
        var ep: u8[>..] = [];
        var em: u8[>..] = [];
        for bi in 1..bodies.len {
            let b = bodies[bi];
            var par = tree.nodes[b].parent;
            var grp = par;
            while par > 0 {
                if dom_has_class(tree, par, "timeline-comment-group") { grp = par; break; }
                par = tree.nodes[par].parent;
            }
            get_norm_by_class(tree, grp, "author", auth_b);
            let rt = dom_find_first(tree, grp, "relative-time");
            dt_b.clear();
            if rt >= 0 { let _ = extract_iso_prefix_10(node_attr_or(tree, rt, "datetime"), dt_b); }
            bp.clear(); bm.clear();
            doc_render_node(tree, b, false, notes, sem, st, res, bp, bm, 0);
            ep.clear(); em.clear();
            format_discussion_entry(auth_b[..], dt_b[..], bp[..], bm[..], "", "", true, ep, em);
            comments.push(NestComment { level: 0, plain: pool_push(c_pool, ep[..]), md: pool_push(c_pool, em[..]) });
        }
        append_discussion_with_comments(lead_p[..], lead_m[..], comments[..], c_pool[..], plain_out, md_out);
        return true, false;
    }

    // 4. Gmail email thread (`.adn` + `.a3s`)
    if find_first_with_class(tree, 0, "adn") >= 0 && find_first_with_class(tree, 0, "a3s") >= 0 {
        var mail_cnt: i64 = 0;
        var sender_b: u8[>..] = [];
        var date_b: u8[>..] = [];
        var bp: u8[>..] = [];
        var bm: u8[>..] = [];
        var cp: u8[>..] = [];
        var cm: u8[>..] = [];
        var tp: u8[>..] = [];
        var tm: u8[>..] = [];
        for ni in tree.order {
            if !dom_has_class(tree, ni, "adn") { continue; }
            let body = find_first_with_class(tree, ni, "a3s");
            if body < 0 { continue; }
            get_norm_by_class(tree, ni, "gD", sender_b);
            get_norm_by_class(tree, ni, "g3", date_b);
            bp.clear(); bm.clear();
            doc_render_node(tree, body, false, notes, sem, st, res, bp, bm, 0);
            clean_plain_into(bp[..], cp);
            normalize_markdown(bm[..], cm);
            trim_gmail_quote_body(cp[..], tp);
            trim_gmail_quote_body(cm[..], tm);
            format_discussion_entry(sender_b[..], date_b[..], tp[..], tm[..], "", "", true, plain_out, md_out);
            mail_cnt += 1;
        }
        if mail_cnt > 0 { return true, true; }
    }

    // 5. Mastodon thread (`.status__content__text` + `.display-name`)
    if find_first_with_class(tree, 0, "status__content__text") >= 0 && find_first_with_class(tree, 0, "display-name") >= 0 {
        var main_pool: u8[>..] = [];
        var main_p: Span[>..] = [];
        var main_m: Span[>..] = [];
        var rep_pool: u8[>..] = [];
        var replies: NestComment[>..] = [];
        var lead_author: u8[>..] = [];
        var has_lead_author = false;

        var handle_b: u8[>..] = [];
        var name_b: u8[>..] = [];
        var dt_b: u8[>..] = [];
        var href_b: u8[>..] = [];
        var bp: u8[>..] = [];
        var bm: u8[>..] = [];
        var ep: u8[>..] = [];
        var em: u8[>..] = [];
        var ct_b: u8[>..] = [];
        var cd_b: u8[>..] = [];

        for part in tree.order {
            if !dom_has_class(tree, part, "status__content__text") { continue; }
            var box = tree.nodes[part].parent;
            var cur = box;
            while cur > 0 {
                if dom_has_class(tree, cur, "status__wrapper") || dom_has_class(tree, cur, "detailed-status") {
                    box = cur; break;
                }
                cur = tree.nodes[cur].parent;
            }
            get_norm_by_class(tree, box, "display-name__account", handle_b);
            get_norm_by_class(tree, box, "display-name__html", name_b);
            let tm_node = dom_find_first(tree, box, "time");
            dt_b.clear();
            href_b.clear();
            if tm_node >= 0 {
                let _ = extract_iso_prefix_10(node_attr_or(tree, tm_node, "datetime"), dt_b);
                let tp = tree.nodes[tm_node].parent;
                if tp > 0 { let _ = url_of_doc(node_attr_or(tree, tp, "href"), st.base_url[..], false, href_b); }
            }

            bp.clear(); bm.clear();
            doc_render_node(tree, part, false, notes, sem, st, res, bp, bm, 0);
            // Media gallery images inside box
            let bs = tree.nodes[box].node_id;
            let be = tree.nodes[box].stop;
            if bs > 0 {
                var k = bs - 1;
                while k < be && k < tree.order.len {
                    let q = tree.order[k];
                    if node_tag(tree, q) == "img" {
                        let p1 = tree.nodes[q].parent;
                        let p2 = if p1 > 0 { tree.nodes[p1].parent } else { -1 };
                        let c1 = if p1 > 0 { node_attr_or(tree, p1, "class") } else { "" };
                        let c2 = if p2 > 0 { node_attr_or(tree, p2, "class") } else { "" };
                        if contains_bytes(c1, "media-gallery") || contains_bytes(c2, "media-gallery") {
                            doc_render_node(tree, q, false, notes, sem, st, res, bp, bm, 0);
                        }
                    }
                    k += 1;
                }
            }
            // Status card
            let card = find_first_with_class(tree, box, "status-card");
            if card >= 0 {
                get_norm_by_class(tree, card, "status-card__title", ct_b);
                get_norm_by_class(tree, card, "status-card__description", cd_b);
                var chref: u8[>..] = [];
                let has_chref = url_of_doc(node_attr_or(tree, card, "href"), st.base_url[..], false, chref);
                if ct_b.len > 0 {
                    var c_esc: u8[>..] = [];
                    md_escape_into(ct_b[..], c_esc);
                    if has_chref {
                        var lnk: u8[>..] = [];
                        lnk.push('['); lnk.append(c_esc[..]); lnk.append("]("); lnk.append(chref[..]); lnk.push(')');
                        append_block_wrap(lnk[..], bm);
                    } else {
                        append_block_wrap(c_esc[..], bm);
                    }
                    append_block_wrap(ct_b[..], bp);
                }
                if cd_b.len > 0 {
                    var d_esc: u8[>..] = [];
                    md_escape_into(cd_b[..], d_esc);
                    append_block_wrap(d_esc[..], bm);
                    append_block_wrap(cd_b[..], bp);
                }
            }

            if !has_lead_author {
                has_lead_author = true;
                lead_author.append(name_b[..]);
            }
            if replies.len == 0 && name_b[..] == lead_author[..] {
                main_p.push(pool_push(main_pool, bp[..]));
                main_m.push(pool_push(main_pool, bm[..]));
            } else {
                let in_thr = find_first_with_class(tree, box, "status--in-thread") >= 0 &&
                             find_first_with_class(tree, box, "status--first-in-thread") < 0;
                var full_a: u8[>..] = [];
                full_a.append(name_b[..]);
                if handle_b.len > 0 { full_a.push(' '); full_a.append(handle_b[..]); }
                ep.clear(); em.clear();
                format_discussion_entry(full_a[..], dt_b[..], bp[..], bm[..], "", href_b[..], true, ep, em);
                replies.push(NestComment {
                    level: if in_thr { 1 } else { 0 },
                    plain: pool_push(rep_pool, ep[..]),
                    md: pool_push(rep_pool, em[..]),
                });
            }
        }
        var lead_p: u8[>..] = [];
        var lead_m: u8[>..] = [];
        for mi in main_m.len {
            if mi > 0 { lead_p.append("\n\n"); lead_m.append("\n\n---\n\n"); }
            lead_p.append(pool_get(main_pool[..], main_p[mi]));
            lead_m.append(trim_ws(pool_get(main_pool[..], main_m[mi])));
        }
        append_discussion_with_comments(lead_p[..], lead_m[..], replies[..], rep_pool[..], plain_out, md_out);
        return true, false;
    }

    // 6. Old Reddit comment tree (`.commentarea` + `.md`)
    if find_first_with_class(tree, 0, "commentarea") >= 0 && find_first_with_class(tree, 0, "md") >= 0 {
        var md_nodes: i64[>..] = [];
        for ni in tree.order {
            if dom_has_class(tree, ni, "md") { md_nodes.push(ni); }
        }
        var lead_p: u8[>..] = [];
        var lead_m: u8[>..] = [];
        var c_pool: u8[>..] = [];
        var replies: NestComment[>..] = [];

        var auth_b: u8[>..] = [];
        var dt_b: u8[>..] = [];
        var sc_b: u8[>..] = [];
        var href_b: u8[>..] = [];
        var bp: u8[>..] = [];
        var bm: u8[>..] = [];
        var ep: u8[>..] = [];
        var em: u8[>..] = [];

        for mi in md_nodes.len {
            let part = md_nodes[mi];
            var box: i64 = -1;
            var cur = tree.nodes[part].parent;
            while cur > 0 {
                if dom_has_class(tree, cur, "thing") && dom_has_class(tree, cur, "comment") {
                    box = cur; break;
                }
                cur = tree.nodes[cur].parent;
            }
            bp.clear(); bm.clear();
            doc_render_node(tree, part, false, notes, sem, st, res, bp, bm, 0);

            if box < 0 {
                if mi == 0 {
                    lead_p.append(bp[..]);
                    lead_m.append(bm[..]);
                } else {
                    replies.push(NestComment { level: 0, plain: pool_push(c_pool, bp[..]), md: pool_push(c_pool, bm[..]) });
                }
                continue;
            }

            var lvl: i64 = 0;
            cur = tree.nodes[box].parent;
            while cur > 0 {
                if dom_has_class(tree, cur, "comment") { lvl += 1; }
                cur = tree.nodes[cur].parent;
            }
            get_norm_by_class(tree, box, "author", auth_b);
            get_norm_by_class(tree, box, "score", sc_b);
            let tm_n = dom_find_first(tree, box, "time");
            dt_b.clear();
            if tm_n >= 0 { let _ = extract_iso_prefix_10(node_attr_or(tree, tm_n, "datetime"), dt_b); }
            href_b.clear();
            let perm = node_attr_or(tree, box, "data-permalink");
            if perm.len > 0 && url_of_doc(perm, st.base_url[..], false, href_b) {
                if starts_with(href_b[..], "https://old.reddit.com/") {
                    var norm_h: u8[>..] = [];
                    norm_h.append("https://reddit.com/");
                    norm_h.append(href_b[23..]);
                    href_b.clear(); href_b.append(norm_h[..]);
                }
            } else {
                let bl = find_first_with_class(tree, box, "bylink");
                if bl >= 0 { let _ = url_of_doc(node_attr_or(tree, bl, "href"), st.base_url[..], false, href_b); }
            }
            ep.clear(); em.clear();
            format_discussion_entry(auth_b[..], dt_b[..], bp[..], bm[..], sc_b[..], href_b[..], true, ep, em);
            if mi == 0 {
                lead_p.append(ep[..]);
                lead_m.append(em[..]);
            } else {
                replies.push(NestComment { level: lvl, plain: pool_push(c_pool, ep[..]), md: pool_push(c_pool, em[..]) });
            }
        }
        append_discussion_with_comments(lead_p[..], lead_m[..], replies[..], c_pool[..], plain_out, md_out);
        return true, false;
    }

    // 7. Hacker News (`#hnmain`)
    var has_hn = false;
    for ni in tree.order {
        if node_attr_or(tree, ni, "id") == "hnmain" { has_hn = true; break; }
    }
    if has_hn {
        let fat = find_first_with_class(tree, 0, "fatitem");
        let has_titleline = find_first_with_class(tree, 0, "titleline") >= 0;
        let single_c = !has_titleline;
        var c_pool: u8[>..] = [];
        var comments: NestComment[>..] = [];
        var user_b: u8[>..] = [];
        var dt_b: u8[>..] = [];
        var sc_b: u8[>..] = [];
        var href_b: u8[>..] = [];
        var bp: u8[>..] = [];
        var bm: u8[>..] = [];
        var ep: u8[>..] = [];
        var em: u8[>..] = [];

        for part in tree.order {
            if !dom_has_class(tree, part, "commtext") { continue; }
            var box = tree.nodes[part].parent;
            var cur = box;
            while cur > 0 {
                if node_tag(tree, cur) == "tr" { box = cur; break; }
                cur = tree.nodes[cur].parent;
            }
            let age = find_first_with_class(tree, box, "age");
            user_b.clear();
            let bs = tree.nodes[box].node_id;
            let be = tree.nodes[box].stop;
            if bs > 0 {
                var k = bs - 1;
                while k < be && k < tree.order.len {
                    let q = tree.order[k];
                    if starts_with(node_attr_or(tree, q, "href"), "user?id=") {
                        dom_norm_text(tree, q, user_b);
                        break;
                    }
                    k += 1;
                }
            }
            var w_px: i64 = 0;
            let ind = find_first_with_class(tree, box, "ind");
            if ind >= 0 {
                let im = dom_find_first(tree, ind, "img");
                if im >= 0 { w_px = parse_nonneg_int(node_attr_or(tree, im, "width")); }
            }
            dt_b.clear();
            href_b.clear();
            if age >= 0 {
                let atitle = node_attr_or(tree, age, "title");
                if atitle.len >= 10 { dt_b.append(atitle[..10]); } else { dt_b.append(atitle); }
                if !single_c {
                    let aa = dom_find_first(tree, age, "a");
                    if aa >= 0 { let _ = url_of_doc(node_attr_or(tree, aa, "href"), st.base_url[..], false, href_b); }
                }
            }
            get_norm_by_class(tree, box, "score", sc_b);
            bp.clear(); bm.clear();
            doc_render_node(tree, part, false, notes, sem, st, res, bp, bm, 0);
            ep.clear(); em.clear();
            format_discussion_entry(user_b[..], dt_b[..], bp[..], bm[..], sc_b[..], href_b[..], !single_c, ep, em);
            comments.push(NestComment {
                level: hn_indent_level(w_px),
                plain: pool_push(c_pool, ep[..]),
                md: pool_push(c_pool, em[..]),
            });
        }
        if fat >= 0 && comments.len > 0 {
            let line = find_first_with_class(tree, fat, "titleline");
            if line < 0 {
                for c in comments {
                    plain_out.append(pool_get(c_pool[..], c.plain));
                    md_out.append(pool_get(c_pool[..], c.md));
                }
                return true, false;
            }
            let la = dom_find_first(tree, line, "a");
            href_b.clear();
            if la >= 0 { let _ = url_of_doc(node_attr_or(tree, la, "href"), st.base_url[..], false, href_b); }
            var lead_m: u8[>..] = [];
            lead_m.push('['); md_escape_into(href_b[..], lead_m); lead_m.append("]("); lead_m.append(href_b[..]); lead_m.push(')');
            append_discussion_with_comments(href_b[..], lead_m[..], comments[..], c_pool[..], plain_out, md_out);
            return true, false;
        }
        if fat < 0 && has_titleline {
            var idx_r: i64 = 0;
            var site_b: u8[>..] = [];
            var tp: u8[>..] = [];
            var tm: u8[>..] = [];
            var cp: u8[>..] = [];
            var cm: u8[>..] = [];
            for line in tree.order {
                if !dom_has_class(tree, line, "titleline") { continue; }
                if idx_r > 0 { plain_out.push('\n'); md_out.push('\n'); }
                var tr = tree.nodes[line].parent;
                while tr > 0 && node_tag(tree, tr) != "tr" { tr = tree.nodes[tr].parent; }
                let meta_tr = if tr > 0 { dom_next_elem_sibling(tree, tr) } else { -1 };
                let anchor = dom_find_first(tree, line, "a");
                if anchor < 0 || meta_tr < 0 {
                    doc_render_node(tree, line, false, notes, sem, st, res, plain_out, md_out, 0);
                    idx_r += 1;
                    continue;
                }
                get_norm_by_class(tree, line, "sitestr", site_b);
                get_norm_by_class(tree, meta_tr, "score", sc_b);
                user_b.clear();
                var comm_a: i64 = -1;
                let ms = tree.nodes[meta_tr].node_id;
                let me = tree.nodes[meta_tr].stop;
                if ms > 0 {
                    var k = ms - 1;
                    while k < me && k < tree.order.len {
                        let q = tree.order[k];
                        if user_b.len == 0 && starts_with(node_attr_or(tree, q, "href"), "user?id=") {
                            dom_norm_text(tree, q, user_b);
                        }
                        if comm_a < 0 && node_tag(tree, q) == "a" {
                            dom_norm_text(tree, q, bp);
                            if contains_icase(bp[..], "comment") || contains_icase(bp[..], "discuss") { comm_a = q; }
                        }
                        k += 1;
                    }
                }
                tp.clear(); tm.clear();
                doc_render_node(tree, anchor, false, notes, sem, st, res, tp, tm, 0);
                plain_out.append(tp[..]);
                if site_b.len > 0 { plain_out.push(' '); plain_out.append(site_b[..]); }
                if sc_b.len > 0 { plain_out.push(' '); plain_out.append(sc_b[..]); }
                if user_b.len > 0 { plain_out.push(' '); plain_out.append(user_b[..]); }
                format(md_out, idx_r + 1, ". ");
                md_out.append(tm[..]);
                if site_b.len > 0 { md_out.append(" ("); md_escape_into(site_b[..], md_out); md_out.push(')'); }
                var info: u8[>..] = [];
                if sc_b.len > 0 { info.append(sc_b[..]); }
                if user_b.len > 0 {
                    if info.len > 0 { info.append(" \xC2\xB7 "); }
                    info.append("by "); md_escape_into(user_b[..], info);
                }
                if comm_a >= 0 {
                    cp.clear(); cm.clear();
                    doc_render_node(tree, comm_a, false, notes, sem, st, res, cp, cm, 0);
                    clean_ws_into(cm[..], bm);
                    if bm.len > 0 {
                        if info.len > 0 { info.append(" \xC2\xB7 "); }
                        info.append(bm[..]);
                    }
                    if cp.len > 0 { plain_out.push(' '); plain_out.append(trim_ws(cp[..])); }
                }
                if info.len > 0 { md_out.append("  \n\t"); md_out.append(info[..]); }
                idx_r += 1;
            }
            let more = find_first_with_class(tree, 0, "morelink");
            if more >= 0 {
                plain_out.push('\n'); md_out.push('\n');
                doc_render_node(tree, more, false, notes, sem, st, res, plain_out, md_out, 0);
            }
            return true, false;
        }
    }

    // 8. Twitter / X thread (`article` list + x.com/twitter.com or `data-testid="tweetText"`)
    var tweets: i64[>..] = [];
    var has_tweet_text = false;
    for ni in tree.order {
        if node_tag(tree, ni) == "article" { tweets.push(ni); }
        if node_attr_or(tree, ni, "data-testid") == "tweetText" { has_tweet_text = true; }
    }
    if tweets.len > 1 && (is_x_host_url(st.base_url[..]) || has_tweet_text) {
        var seen_pool: u8[>..] = [];
        var seen_keys: Span[>..] = [];
        var post_pool: u8[>..] = [];
        var post_plain: Span[>..] = [];
        var post_md: Span[>..] = [];
        var linked_md_spans: Span[>..] = [];
        var own: i64[>..] = [];
        var tmp: u8[>..] = [];
        var name_buf: u8[>..] = [];
        var href_buf: u8[>..] = [];
        var handle_buf: u8[>..] = [];
        var id_buf: u8[>..] = [];
        var key_buf: u8[>..] = [];
        var when_buf: u8[>..] = [];
        var author_buf: u8[>..] = [];

        // Optional fallback year from status link ending in `· ... 20XX`
        var fallback_year: u8[>..] = [];
        for ni in tree.order {
            if node_tag(tree, ni) == "a" && contains_bytes(node_attr_or(tree, ni, "href"), "/status/") {
                dom_norm_text(tree, ni, tmp);
                if contains_bytes(tmp[..], "\xC2\xB7") && tmp.len >= 4 {
                    let y4 = tmp[tmp.len - 4..];
                    if y4[0] == '2' && y4[1] == '0' && is_ascii_digit(y4[2]) && is_ascii_digit(y4[3]) {
                        fallback_year.append(y4);
                        break;
                    }
                }
            }
        }

        for tweet in tweets {
            collect_tweet_own_nodes(tree, tweet, own);
            var body_idx: i64 = -1;
            var profile_idx: i64 = -1;
            var time_idx: i64 = -1;
            for n in own {
                let tid = node_attr_or(tree, n, "data-testid");
                if body_idx < 0 && tid == "tweetText" { body_idx = n; }
                if profile_idx < 0 && tid == "User-Name" { profile_idx = n; }
                if time_idx < 0 && node_tag(tree, n) == "time" { time_idx = n; }
            }
            if body_idx < 0 {
                for n in own {
                    if node_attr_or(tree, n, "dir") == "auto" && dom_has_class(tree, n, "font-normal") {
                        dom_norm_text(tree, n, tmp);
                        if !starts_with(tmp[..], "@") { body_idx = n; break; }
                    }
                }
            }
            if body_idx < 0 { continue; }

            name_buf.clear();
            if profile_idx >= 0 {
                let ps = tree.nodes[profile_idx].node_id;
                let pe = tree.nodes[profile_idx].stop;
                if ps > 0 {
                    var k = ps - 1;
                    while k < pe && k < tree.order.len {
                        let pn = tree.order[k];
                        if node_tag(tree, pn) == "a" && dom_find_first(tree, pn, "time") < 0 {
                            dom_norm_text(tree, pn, tmp);
                            if tmp.len > 0 {
                                if name_buf.len > 0 { name_buf.push(' '); }
                                name_buf.append(tmp[..]);
                            }
                        }
                        k += 1;
                    }
                }
            } else {
                for n in own {
                    if node_attr_or(tree, n, "dir") == "auto" && dom_has_class(tree, n, "font-bold") {
                        dom_norm_text(tree, n, name_buf);
                        break;
                    }
                }
            }

            // Find permalink anchor
            var anchor_idx: i64 = -1;
            if time_idx >= 0 {
                var p = tree.nodes[time_idx].parent;
                while p > 0 {
                    if is_status_permalink(tree, p) && idx_in_list(p, own[..]) {
                        anchor_idx = p;
                        break;
                    }
                    p = tree.nodes[p].parent;
                }
            }
            if anchor_idx < 0 {
                for n in own {
                    if is_status_permalink(tree, n) && !dom_is_ancestor_of(tree, body_idx, n) && n != body_idx {
                        dom_norm_text(tree, n, tmp);
                        if tmp.len > 0 && !contains_bytes(tmp[..], "Views") {
                            anchor_idx = n;
                            break;
                        }
                    }
                }
            }

            href_buf.clear();
            handle_buf.clear();
            id_buf.clear();
            if anchor_idx >= 0 {
                let _ = url_of_doc(node_attr_or(tree, anchor_idx, "href"), st.base_url[..], false, href_buf);
                let _ = extract_status_handle_and_id(href_buf[..], handle_buf, id_buf);
            }

            // Dedup key: status ID if present, else `name \0 datetime \0 who(body)`
            key_buf.clear();
            if id_buf.len > 0 {
                key_buf.append("id:");
                key_buf.append(id_buf[..]);
            } else {
                dom_norm_text(tree, body_idx, tmp);
                key_buf.append("k:");
                key_buf.append(name_buf[..]);
                key_buf.push(0);
                if time_idx >= 0 { key_buf.append(node_attr_or(tree, time_idx, "datetime")); }
                key_buf.push(0);
                key_buf.append(tmp[..]);
            }
            if str_in_spans(key_buf[..], seen_pool[..], seen_keys[..]) { continue; }
            seen_keys.push(pool_push(seen_pool, key_buf[..]));

            // Date
            when_buf.clear();
            if time_idx >= 0 {
                let _ = extract_iso_prefix_10(node_attr_or(tree, time_idx, "datetime"), when_buf);
            }
            if when_buf.len == 0 && anchor_idx >= 0 {
                dom_norm_text(tree, anchor_idx, tmp);
                var lbl: const u8[:] = tmp[..];
                var dot_pos: i64 = -1;
                var dp: i64 = 0;
                while dp < lbl.len {
                    let h = find_bytes(lbl, "\xC2\xB7", dp);
                    if h < 0 { break; }
                    dot_pos = h;
                    dp = h + 2;
                }
                if dot_pos >= 0 { lbl = trim_ws(lbl[dot_pos + 2..]); }
                var d_in: u8[>..] = [];
                d_in.append(lbl);
                var has_yr = false;
                for ci in 0..lbl.len {
                    if ci + 3 < lbl.len && is_ascii_digit(lbl[ci]) && is_ascii_digit(lbl[ci + 1]) &&
                       is_ascii_digit(lbl[ci + 2]) && is_ascii_digit(lbl[ci + 3]) {
                        has_yr = true; break;
                    }
                }
                if !has_yr && fallback_year.len == 4 {
                    d_in.append(", ");
                    d_in.append(fallback_year[..]);
                }
                let pd = parse_date_string(d_in[..], false);
                if pd.ok { when_buf.append(pd.iso[..]); }
            }

            // Render body + own `/media/` images
            var c_plain: u8[>..] = [];
            var c_md: u8[>..] = [];
            doc_render_node(tree, body_idx, false, notes, sem, st, res, c_plain, c_md, 0);
            for n in own {
                if node_tag(tree, n) == "img" && contains_bytes(node_attr_or(tree, n, "src"), "/media/") {
                    doc_render_node(tree, n, false, notes, sem, st, res, c_plain, c_md, 0);
                }
            }

            author_buf.clear();
            if handle_buf.len > 0 && !contains_bytes(name_buf[..], "@") {
                if name_buf.len > 0 {
                    author_buf.append(name_buf[..]);
                    author_buf.push(' ');
                }
                author_buf.push('@');
                author_buf.append(handle_buf[..]);
            } else {
                author_buf.append(name_buf[..]);
            }

            // Check if quoted (nested inside another `<article>`) and whether inside a `role="link"` card
            var quoted = false;
            var is_card = false;
            var cur = tree.nodes[tweet].parent;
            while cur > 0 {
                if node_tag(tree, cur) == "article" { quoted = true; break; }
                if node_attr_or(tree, cur, "role") == "link" { is_card = true; }
                cur = tree.nodes[cur].parent;
            }
            if !quoted { is_card = false; }

            var compact_md: u8[>..] = [];
            compact_readable_handles(c_md[..], compact_md);

            var ep_plain: u8[>..] = [];
            var ep_md: u8[>..] = [];
            var el_plain: u8[>..] = [];
            var el_md: u8[>..] = [];
            if post_md.len > 0 {
                format_discussion_entry(author_buf[..], when_buf[..], c_plain[..], compact_md[..], "",
                                        if is_card { "" } else { href_buf[..] }, true, ep_plain, ep_md);
                format_discussion_entry(author_buf[..], when_buf[..], c_plain[..], c_md[..], "",
                                        href_buf[..], true, el_plain, el_md);
            } else {
                ep_plain.append(c_plain[..]);
                ep_md.append(compact_md[..]);
                el_md.append(c_md[..]);
            }

            if quoted && post_md.len > 0 {
                let last_i = post_md.len - 1;
                var mp: u8[>..] = [];
                mp.append(pool_get(post_pool[..], post_plain[last_i]));
                mp.append(ep_plain[..]);
                post_plain[last_i] = pool_push(post_pool, mp[..]);

                var mm: u8[>..] = [];
                mm.append(pool_get(post_pool[..], post_md[last_i]));
                mm.append(ep_md[..]);
                post_md[last_i] = pool_push(post_pool, mm[..]);

                var ml: u8[>..] = [];
                ml.append(pool_get(post_pool[..], linked_md_spans[last_i]));
                ml.append(el_md[..]);
                linked_md_spans[last_i] = pool_push(post_pool, ml[..]);
            } else {
                post_plain.push(pool_push(post_pool, ep_plain[..]));
                post_md.push(pool_push(post_pool, ep_md[..]));
                linked_md_spans.push(pool_push(post_pool, el_md[..]));
            }
        }

        if post_md.len > 0 {
            plain_out.append(pool_get(post_pool[..], post_plain[0]));
            md_out.append(pool_get(post_pool[..], post_md[0]));
            linked_md_out.append(pool_get(post_pool[..], linked_md_spans[0]));
            if post_md.len > 1 {
                append_block_wrap("Comments", plain_out);
                append_block_wrap("---\n\n## Comments", md_out);
                append_block_wrap("---\n\n## Comments", linked_md_out);
                for pi in 1..post_md.len {
                    plain_out.append(pool_get(post_pool[..], post_plain[pi]));
                    md_out.append(pool_get(post_pool[..], post_md[pi]));
                    linked_md_out.append(pool_get(post_pool[..], linked_md_spans[pi]));
                }
            }
            return true, false;
        }
    }

    return false, false;
}
