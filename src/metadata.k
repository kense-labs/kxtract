// Structured page metadata extraction: <title>, site-name stripping, OG, Twitter cards,
// <meta> authors & dates, canonical/favicon links, and full JSON-LD (@graph + @id resolution).
// Mirrors `packages/dom-extractor/src/metadata.js`.
namespace kxtract;

import std;
import json;

const ENTITY_UNKNOWN: i32 = 0;
const ENTITY_PERSON: i32 = 1;
const ENTITY_ORG: i32 = 2;

struct JsonLdAuthor {
    name:        Span = Span { .. },
    entity_type: i32  = ENTITY_UNKNOWN,
    url:         Span = Span { .. },
}

struct JsonLdArticle {
    is_article_type: bool = false,
    in_head:         bool = false,
    headline:        Span = Span { .. },
    name:            Span = Span { .. },
    url:             Span = Span { .. },
    date_published:  Span = Span { .. },
    date_modified:   Span = Span { .. },
    date_created:    Span = Span { .. },
    image:           Span = Span { .. },
    authors_start:   i64  = 0,
    authors_len:     i64  = 0,
}

struct MetaAuthor {
    value:  Span = Span { .. },
    is_url: bool = false,
}

struct MetaDate {
    raw_value:        Span = Span { .. },
    is_modified_only: bool = false,
}

struct RawMetaTag {
    has_name:     bool = false,
    name:         Span = Span { .. },
    has_property: bool = false,
    property:     Span = Span { .. },
    content:      Span = Span { .. },
}

root struct PageMetadata {
    pool:                u8[>..]            = [],
    page_title:          Span               = Span { .. },
    page_title_stripped: Span               = Span { .. },
    og_title:            Span               = Span { .. },
    twitter_title:       Span               = Span { .. },
    og_site_name:        Span               = Span { .. },
    og_type:             Span               = Span { .. },
    og_url:              Span               = Span { .. },
    og_image:            Span               = Span { .. },
    og_description:      Span               = Span { .. },
    meta_description:    Span               = Span { .. },
    canonical_url:       Span               = Span { .. },
    favicon:             Span               = Span { .. },
    language:            Span               = Span { .. },
    website_name:        Span               = Span { .. },
    publisher_name:      Span               = Span { .. },
    schema_description:  Span               = Span { .. },
    schema_language:     Span               = Span { .. },
    schema_image:        Span               = Span { .. },
    schema_url:          Span               = Span { .. },
    schema_date_pub:     Span               = Span { .. },
    article_main_url:    Span               = Span { .. },
    meta_authors:        MetaAuthor[>..]    = [],
    meta_dates:          MetaDate[>..]      = [],
    jsonld_authors:      JsonLdAuthor[>..]  = [],
    jsonld_articles:     JsonLdArticle[>..] = [],
    schema_nodes_json:   Span[>..]          = [],
    meta_tags:           RawMetaTag[>..]    = [],
}

fn meta_str(m: const PageMetadata&, sp: Span) -> const u8[:] {
    return pool_get(m.pool[..], sp);
}

fn is_url_prefix(s: const u8[:]) -> bool {
    return starts_with_icase(s, "http://") || starts_with_icase(s, "https://") ||
           starts_with(s, "//") || starts_with(s, "/");
}

fn is_article_schema_type(t: const u8[:]) -> bool {
    return t == "Article" || t == "BlogPosting" || t == "NewsArticle" || t == "TechArticle" ||
           t == "SocialMediaPosting" || t == "ScholarlyArticle" || t == "Report" ||
           t == "OpinionNewsArticle" || t == "AnalysisNewsArticle" || t == "LiveBlogPosting" ||
           t == "DiscussionForumPosting" || t == "Posting";
}

fn is_webpage_schema_type(t: const u8[:]) -> bool {
    return t == "WebPage" || t == "ItemPage" || t == "CollectionPage";
}

fn is_org_schema_type(t: const u8[:]) -> bool {
    return t == "Organization" || t == "NewsMediaOrganization" || t == "Corporation" ||
           t == "EducationalOrganization" || t == "GovernmentOrganization" || t == "LocalBusiness" ||
           t == "Brand" || t == "NGO" || t == "PerformingGroup" || t == "Project";
}

fn is_meta_author_key(k: const u8[:]) -> bool {
    return k == "author" || k == "authors" || k == "article:author" || k == "dc.creator" ||
           k == "dcterms.creator" || k == "parsely-author" || k == "sailthru.author" ||
           k == "citation_author" || k == "creator";
}

fn is_meta_pub_date_key(k: const u8[:]) -> bool {
    return k == "article:published_time" || k == "article:published" || k == "og:published_time" ||
           k == "datepublished" || k == "publishdate" || k == "publish_date" || k == "pubdate" ||
           k == "dc.date" || k == "dc.date.issued" || k == "dcterms.created" || k == "dcterms.issued" ||
           k == "datecreated" || k == "published_at" || k == "parsely-pub-date" || k == "sailthru.date" ||
           k == "citation_publication_date" || k == "citation_online_date";
}

fn is_meta_mod_date_key(k: const u8[:]) -> bool {
    return k == "article:modified_time" || k == "article:modified" || k == "datemodified" ||
           k == "og:updated_time" || k == "og:modified_time" || k == "last-modified" ||
           k == "dcterms.modified" || k == "revised";
}

fn node_is_in_head(tree: const DomTree&, idx: i64, body_node_id: i64) -> bool {
    var cur = tree.nodes[idx].parent;
    while cur > 0 {
        let t = node_tag(tree, cur);
        if t == "head" { return true; }
        if t == "body" { return false; }
        cur = tree.nodes[cur].parent;
    }
    return body_node_id > 0 && tree.nodes[idx].node_id < body_node_id;
}

// Find title separator span starting at `pos` (" | ", " :: ", " - ", " — ", " – ", " • ", " · ", " » ").
// Returns (sep_start, sep_end, is_strong).
fn find_title_sep(s: const u8[:], from: i64, strong_only: bool) -> i64, i64, bool {
    var i = from;
    while i < s.len {
        if s[i] == ' ' {
            var p = i;
            while p < s.len && s[p] == ' ' { p += 1; }
            var sym_end: i64 = -1;
            var strong = false;
            if p < s.len && s[p] == '|' { sym_end = p + 1; strong = true; }
            else if p + 1 < s.len && s[p] == ':' && s[p + 1] == ':' { sym_end = p + 2; strong = true; }
            else if p + 1 < s.len && s[p] == 0xC2 && (s[p + 1] == 0xBB || s[p + 1] == 0xB7) { sym_end = p + 2; strong = true; }
            else if p + 2 < s.len && s[p] == 0xE2 && s[p + 1] == 0x80 && s[p + 2] == 0xA2 { sym_end = p + 3; strong = true; }
            else if !strong_only {
                if p < s.len && s[p] == '-' { sym_end = p + 1; }
                else if p + 2 < s.len && s[p] == 0xE2 && s[p + 1] == 0x80 && (s[p + 2] == 0x93 || s[p + 2] == 0x94) { sym_end = p + 3; }
            }
            if sym_end > p && sym_end < s.len && s[sym_end] == ' ' {
                var q = sym_end;
                while q < s.len && s[q] == ' ' { q += 1; }
                return i, q, strong;
            }
        }
        i += 1;
    }
    return -1, -1, false;
}

fn matches_site_name(seg: const u8[:], site_name: const u8[:]) -> bool {
    var sn: u8[>..] = [];
    var sit: u8[>..] = [];
    key_normalize_into(seg, sn);
    key_normalize_into(site_name, sit);
    if sn.len == 0 || sit.len == 0 { return false; }
    if sn[..] == sit[..] { return true; }
    if word_count(sn[..]) <= 5 {
        if contains_word_icase(sn[..], sit[..]) || contains_word_icase(sit[..], sn[..]) { return true; }
    }
    return false;
}

fn looks_like_brand_token(seg_in: const u8[:]) -> bool {
    let seg = trim_ws(seg_in);
    if seg.len == 0 || seg.len > 35 { return false; }
    if contains_word_icase(seg, "blog") || contains_word_icase(seg, "engineering") ||
       contains_word_icase(seg, "news") || contains_word_icase(seg, "docs") ||
       contains_word_icase(seg, "labs") || contains_word_icase(seg, "magazine") ||
       contains_icase(seg, ".com") || contains_icase(seg, ".dev") ||
       contains_icase(seg, ".io") || contains_icase(seg, ".org") {
        return true;
    }
    let wc = word_count(seg);
    if wc >= 1 && wc <= 2 {
        // Every word starts with uppercase or digit and doesn't end with '?' or '.'
        var ok = true;
        var i: i64 = 0;
        while i < seg.len {
            while i < seg.len && is_ascii_ws(seg[i]) { i += 1; }
            if i >= seg.len { break; }
            let ws = i;
            while i < seg.len && !is_ascii_ws(seg[i]) { i += 1; }
            if !(is_ascii_upper(seg[ws]) || is_ascii_digit(seg[ws])) || seg[i - 1] == '?' || seg[i - 1] == '.' {
                ok = false;
                break;
            }
        }
        return ok;
    }
    return false;
}

fn strip_site_name(title: const u8[:], site_name: const u8[:], out: u8[>..]&) {
    out.clear();
    var cleaned: u8[>..] = [];
    clean_ws_into(title, cleaned);
    let cl = cleaned[..];
    if cl.len == 0 { return; }

    if site_name.len > 0 {
        var sc: u8[>..] = [];
        clean_ws_into(site_name, sc);
        if sc.len > 0 {
            // Find first and last separator
            var f_s: i64 = -1;
            var f_e: i64 = -1;
            var l_s: i64 = -1;
            var l_e: i64 = -1;
            var p: i64 = 0;
            while p < cl.len {
                let s0, e0, _ = find_title_sep(cl, p, false);
                if s0 < 0 { break; }
                if f_s < 0 { f_s = s0; f_e = e0; }
                l_s = s0;
                l_e = e0;
                p = e0;
            }
            if l_s >= 0 {
                let left = trim_ws(cl[..l_s]);
                let right = trim_ws(cl[l_e..]);
                if left.len >= 2 && right.len > 0 && matches_site_name(right, sc[..]) {
                    out.append(left);
                    return;
                }
                let prefix = trim_ws(cl[..f_s]);
                let rest = trim_ws(cl[f_e..]);
                if prefix.len > 0 && rest.len >= prefix.len && word_count(rest) >= 2 && matches_site_name(prefix, sc[..]) {
                    out.append(rest);
                    return;
                }
            }
        }
    }

    // Strong separators
    var sf_s: i64 = -1;
    var sf_e: i64 = -1;
    var sl_s: i64 = -1;
    var sl_e: i64 = -1;
    var p: i64 = 0;
    while p < cl.len {
        let s0, e0, _ = find_title_sep(cl, p, true);
        if s0 < 0 { break; }
        if sf_s < 0 { sf_s = s0; sf_e = e0; }
        sl_s = s0;
        sl_e = e0;
        p = e0;
    }
    if sl_s >= 0 {
        let left = trim_ws(cl[..sl_s]);
        let right = trim_ws(cl[sl_e..]);
        if left.len > 0 && right.len > 0 && right.len <= 45 && word_count(right) <= 5 &&
           (word_count(left) >= 2 || left.len >= 12) {
            out.append(left);
            return;
        }
        let prefix = trim_ws(cl[..sf_s]);
        let rest = trim_ws(cl[sf_e..]);
        if prefix.len > 0 && rest.len > 0 && prefix.len <= 25 && word_count(prefix) <= 3 &&
           word_count(rest) >= 4 && prefix.len * 2 <= rest.len {
            out.append(rest);
            return;
        }
    }

    // Dash separators
    var dl_s: i64 = -1;
    var dl_e: i64 = -1;
    p = 0;
    while p < cl.len {
        let s0, e0, strong = find_title_sep(cl, p, false);
        if s0 < 0 { break; }
        if !strong { dl_s = s0; dl_e = e0; }
        p = e0;
    }
    if dl_s >= 0 {
        let left = trim_ws(cl[..dl_s]);
        let right = trim_ws(cl[dl_e..]);
        if left.len > 0 && right.len > 0 && word_count(left) >= 3 && looks_like_brand_token(right) {
            out.append(left);
            return;
        }
    }
    out.append(cl);
}

// --- JSON-LD relaxed cleaner & extractor (uses stdlib json::parse) ----------

fn clean_json_relaxed(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    var s = trim_ws(raw);
    if starts_with(s, "<!--") && ends_with(s, "-->") && s.len >= 7 {
        s = trim_ws(s[4..s.len - 3]);
    } else if starts_with(s, "<![CDATA[") && ends_with(s, "]]>") && s.len >= 12 {
        s = trim_ws(s[9..s.len - 3]);
    }
    var in_str = false;
    var esc = false;
    for i in s.len {
        let c = s[i];
        if in_str {
            if esc { out.push(c); esc = false; }
            else if c == '\\' { out.push(c); esc = true; }
            else if c == '"' { out.push(c); in_str = false; }
            else if c == '\n' { out.append("\\n"); }
            else if c == '\r' { out.append("\\r"); }
            else if c == '\t' { out.append("\\t"); }
            else if c < 0x20 { out.push(' '); }
            else { out.push(c); }
        } else {
            if c == '"' { in_str = true; out.push(c); }
            else if c == ',' {
                // Skip trailing comma before '}' or ']'
                var k = i + 1;
                while k < s.len && is_ascii_ws(s[k]) { k += 1; }
                if k < s.len && (s[k] == '}' || s[k] == ']') { continue; }
                out.push(c);
            } else if c < 0x20 && !is_ascii_ws(c) {
                out.push(' ');
            } else {
                out.push(c);
            }
        }
    }
}

fn json_obj_get(obj: json::Node?, key: const u8[:]) -> json::Node? {
    guard obj else { return null; }
    match obj.val {
        Obj => {},
        _ => { return null; },
    }
    var ch = obj.first;
    while ch {
        if ch.key == key { return ch; }
        ch .= ch.next;
    }
    return null;
}

recursive fn json_first_str(n: json::Node?, ent: const EntityTable&, out: u8[>..]&, depth: i64) -> bool {
    guard n else { return false; }
    if depth > 8 { return false; }
    match n.val {
        Str t => {
            var dec: u8[>..] = [];
            decode_html_entities(ent, t.s, dec, false);
            clean_ws_into(dec[..], out);
            return out.len > 0;
        },
        Arr => {
            var ch = n.first;
            while ch {
                if json_first_str(ch, ent, out, depth + 1) { return true; }
                ch .= ch.next;
            }
            return false;
        },
        Obj => {
            let v1 = json_obj_get(n, "@value");
            if v1 && json_first_str(v1, ent, out, depth + 1) { return true; }
            let v2 = json_obj_get(n, "name");
            if v2 && json_first_str(v2, ent, out, depth + 1) { return true; }
            let v3 = json_obj_get(n, "text");
            if v3 && json_first_str(v3, ent, out, depth + 1) { return true; }
            return false;
        },
        _ => { return false; },
    }
}

recursive fn json_url_str(n: json::Node?, out: u8[>..]&, depth: i64) -> bool {
    guard n else { return false; }
    if depth > 6 { return false; }
    match n.val {
        Str t => {
            let tr = trim_ws(t.s);
            if tr.len > 0 { out.clear(); out.append(tr); return true; }
            return false;
        },
        Arr => {
            var ch = n.first;
            while ch {
                if json_url_str(ch, out, depth + 1) { return true; }
                ch .= ch.next;
            }
            return false;
        },
        Obj => {
            let v1 = json_obj_get(n, "url");
            if v1 && json_url_str(v1, out, depth + 1) { return true; }
            let v2 = json_obj_get(n, "@id");
            if v2 && json_url_str(v2, out, depth + 1) { return true; }
            return false;
        },
        _ => { return false; },
    }
}

fn check_schema_type_one(raw: const u8[:], is_art: bool&, is_wp: bool&, etype: i32&) {
    var t = trim_ws(raw);
    var sl: i64 = -1;
    for i in t.len { if t[i] == '/' { sl = i; } }
    if sl >= 0 && sl + 1 < t.len { t = t[sl + 1..]; }
    if is_article_schema_type(t) { is_art = true; }
    if is_webpage_schema_type(t) { is_wp = true; }
    if t == "Person" { etype = ENTITY_PERSON; }
    else if is_org_schema_type(t) && etype != ENTITY_PERSON { etype = ENTITY_ORG; }
}

fn json_type_flags(n: json::Node?) -> bool, bool, i32 {
    var is_art = false;
    var is_wp = false;
    var etype = ENTITY_UNKNOWN;
    let tn = json_obj_get(n, "@type");
    guard tn else { return false, false, ENTITY_UNKNOWN; }
    match tn.val {
        Str t => { check_schema_type_one(t.s, is_art, is_wp, etype); },
        Arr => {
            var ch = tn.first;
            while ch {
                match ch.val {
                    Str t => { check_schema_type_one(t.s, is_art, is_wp, etype); },
                    _ => {},
                }
                ch .= ch.next;
            }
        },
        _ => {},
    }
    return is_art, is_wp, etype;
}

fn json_push_str_author(raw: const u8[:], ent: const EntityTable&, meta: PageMetadata&) {
    var dec: u8[>..] = [];
    var nm: u8[>..] = [];
    decode_html_entities(ent, raw, dec, false);
    clean_ws_into(dec[..], nm);
    if nm.len > 0 {
        meta.jsonld_authors.push(JsonLdAuthor {
            name: pool_push(meta.pool, nm[..]),
            entity_type: ENTITY_UNKNOWN,
            url: Span { .. },
        });
    }
}

fn json_push_obj_author(n: json::Node?, ent: const EntityTable&, meta: PageMetadata&) {
    let _, _, etype = json_type_flags(n);
    var u_buf: u8[>..] = [];
    let _ = json_url_str(json_obj_get(n, "url"), u_buf, 0);
    let nm_node = json_obj_get(n, "name");
    if nm_node {
        match nm_node.val {
            Arr => {
                var ch = nm_node.first;
                while ch {
                    var nm: u8[>..] = [];
                    if json_first_str(ch, ent, nm, 0) {
                        meta.jsonld_authors.push(JsonLdAuthor {
                            name: pool_push(meta.pool, nm[..]),
                            entity_type: etype,
                            url: if u_buf.len > 0 { pool_push(meta.pool, u_buf[..]) } else { Span { .. } },
                        });
                    }
                    ch .= ch.next;
                }
                return;
            },
            _ => {},
        }
    }
    var nm: u8[>..] = [];
    var got = json_first_str(nm_node, ent, nm, 0);
    if !got {
        var gn: u8[>..] = [];
        var fnm: u8[>..] = [];
        let g1 = json_first_str(json_obj_get(n, "givenName"), ent, gn, 0);
        let g2 = json_first_str(json_obj_get(n, "familyName"), ent, fnm, 0);
        if g1 || g2 {
            if g1 { nm.append(gn[..]); }
            if g1 && g2 { nm.push(' '); }
            if g2 { nm.append(fnm[..]); }
            got = true;
        }
    }
    if !got { got = json_first_str(json_obj_get(n, "alternateName"), ent, nm, 0); }
    if got && nm.len > 0 {
        meta.jsonld_authors.push(JsonLdAuthor {
            name: pool_push(meta.pool, nm[..]),
            entity_type: etype,
            url: if u_buf.len > 0 { pool_push(meta.pool, u_buf[..]) } else { Span { .. } },
        });
    }
}

recursive fn json_extract_authors(n: json::Node?, ent: const EntityTable&, meta: PageMetadata&, depth: i64) {
    guard n else { return; }
    if depth > 8 { return; }
    match n.val {
        Str t => { json_push_str_author(t.s, ent, meta); },
        Arr => {
            var ch = n.first;
            while ch {
                json_extract_authors(ch, ent, meta, depth + 1);
                ch .= ch.next;
            }
        },
        Obj => { json_push_obj_author(n, ent, meta); },
        _ => {},
    }
}

fn is_website_schema_type(n: json::Node?) -> bool {
    let tn = json_obj_get(n, "@type");
    guard tn else { return false; }
    match tn.val {
        Str t => { return t.s == "WebSite"; },
        Arr => {
            var ch = tn.first;
            while ch {
                match ch.val {
                    Str t => { if t.s == "WebSite" { return true; } },
                    _ => {},
                }
                ch .= ch.next;
            }
            return false;
        },
        _ => { return false; },
    }
}

recursive fn json_serialize_node(n: json::Node?, out: u8[>..]&, depth: i64) {
    guard n else { out.append("null"); return; }
    if depth > 16 { out.append("null"); return; }
    match n.val {
        Null => { out.append("null"); },
        Bool b => { json::format_bool(out, b.v); },
        Int iv => { json::format_int(out, iv.v); },
        Num num => { json::format_number(out, num.v); },
        Str s => { json::format_string(out, s.s); },
        Arr => {
            out.push('[');
            var ch = n.first;
            var first = true;
            while ch {
                if !first { out.push(','); }
                first = false;
                json_serialize_node(ch, out, depth + 1);
                ch .= ch.next;
            }
            out.push(']');
        },
        Obj => {
            out.push('{');
            var ch = n.first;
            var first = true;
            while ch {
                if !first { out.push(','); }
                first = false;
                json::format_key(out, ch.key);
                json_serialize_node(ch, out, depth + 1);
                ch .= ch.next;
            }
            out.push('}');
        },
    }
}

fn json_record_article_obj(n: json::Node?, in_head: bool, ent: const EntityTable&, meta: PageMetadata&) {
    let is_art, is_wp, _ = json_type_flags(n);
    var tmp: u8[>..] = [];
    if is_website_schema_type(n) && meta.website_name.len == 0 {
        if json_first_str(json_obj_get(n, "name"), ent, tmp, 0) {
            meta.website_name = pool_push(meta.pool, tmp[..]);
        }
    }
    if meta.schema_description.len == 0 && json_first_str(json_obj_get(n, "description"), ent, tmp, 0) {
        meta.schema_description = pool_push(meta.pool, tmp[..]);
    }
    if meta.schema_language.len == 0 && json_first_str(json_obj_get(n, "inLanguage"), ent, tmp, 0) {
        meta.schema_language = pool_push(meta.pool, tmp[..]);
    }
    if meta.schema_image.len == 0 && json_url_str(json_obj_get(n, "image"), tmp, 0) {
        meta.schema_image = pool_push(meta.pool, tmp[..]);
    }
    if meta.schema_url.len == 0 && json_url_str(json_obj_get(n, "url"), tmp, 0) {
        meta.schema_url = pool_push(meta.pool, tmp[..]);
    }
    if meta.schema_date_pub.len == 0 && json_first_str(json_obj_get(n, "datePublished"), ent, tmp, 0) {
        meta.schema_date_pub = pool_push(meta.pool, tmp[..]);
    }
    if is_art {
        let pub_n = json_obj_get(n, "publisher");
        if pub_n && meta.publisher_name.len == 0 && json_first_str(json_obj_get(pub_n, "name"), ent, tmp, 0) {
            meta.publisher_name = pool_push(meta.pool, tmp[..]);
        }
        if meta.article_main_url.len == 0 {
            let mep = json_obj_get(n, "mainEntityOfPage");
            if mep && json_url_str(json_obj_get(mep, "url"), tmp, 0) {
                meta.article_main_url = pool_push(meta.pool, tmp[..]);
            }
        }
        if json_first_str(json_obj_get(n, "description"), ent, tmp, 0) {
            meta.schema_description = pool_push(meta.pool, tmp[..]);
        }
        if json_first_str(json_obj_get(n, "inLanguage"), ent, tmp, 0) {
            meta.schema_language = pool_push(meta.pool, tmp[..]);
        }
        if json_url_str(json_obj_get(n, "image"), tmp, 0) {
            meta.schema_image = pool_push(meta.pool, tmp[..]);
        }
        if json_first_str(json_obj_get(n, "datePublished"), ent, tmp, 0) {
            meta.schema_date_pub = pool_push(meta.pool, tmp[..]);
        }
    }
    if !is_art && !is_wp { return; }
    var hl: u8[>..] = [];
    var nm: u8[>..] = [];
    var dp: u8[>..] = [];
    var dm: u8[>..] = [];
    var dc: u8[>..] = [];
    var u_buf: u8[>..] = [];
    var img_buf: u8[>..] = [];
    let has_hl = json_first_str(json_obj_get(n, "headline"), ent, hl, 0);
    let has_nm = json_first_str(json_obj_get(n, "name"), ent, nm, 0);
    let has_dp = json_first_str(json_obj_get(n, "datePublished"), ent, dp, 0);
    let has_dm = json_first_str(json_obj_get(n, "dateModified"), ent, dm, 0);
    let has_dc = json_first_str(json_obj_get(n, "dateCreated"), ent, dc, 0);
    let has_u = json_url_str(json_obj_get(n, "url"), u_buf, 0) ||
                json_url_str(json_obj_get(n, "mainEntityOfPage"), u_buf, 0);
    let has_img = json_url_str(json_obj_get(n, "image"), img_buf, 0);

    let a_start = meta.jsonld_authors.len;
    let a_node = json_obj_get(n, "author");
    if a_node { json_extract_authors(a_node, ent, meta, 0); }
    if meta.jsonld_authors.len == a_start {
        let c_node = json_obj_get(n, "creator");
        if c_node { json_extract_authors(c_node, ent, meta, 0); }
    }
    let a_len = meta.jsonld_authors.len - a_start;
    if is_art || has_hl || has_dp || has_dm || has_dc || a_len > 0 {
        meta.jsonld_articles.push(JsonLdArticle {
            is_article_type: is_art,
            in_head: in_head,
            headline: if has_hl { pool_push(meta.pool, hl[..]) } else { Span { .. } },
            name: if has_nm { pool_push(meta.pool, nm[..]) } else { Span { .. } },
            url: if has_u { pool_push(meta.pool, u_buf[..]) } else { Span { .. } },
            date_published: if has_dp { pool_push(meta.pool, dp[..]) } else { Span { .. } },
            date_modified: if has_dm { pool_push(meta.pool, dm[..]) } else { Span { .. } },
            date_created: if has_dc { pool_push(meta.pool, dc[..]) } else { Span { .. } },
            image: if has_img { pool_push(meta.pool, img_buf[..]) } else { Span { .. } },
            authors_start: a_start,
            authors_len: a_len,
        });
    }
}

recursive fn json_walk_articles(n: json::Node?, in_head: bool, ent: const EntityTable&, meta: PageMetadata&, depth: i64) {
    guard n else { return; }
    if depth > 20 { return; }
    match n.val {
        Arr => {
            var ch = n.first;
            while ch {
                json_walk_articles(ch, in_head, ent, meta, depth + 1);
                ch .= ch.next;
            }
        },
        Obj => {
            json_record_article_obj(n, in_head, ent, meta);
            var ch = n.first;
            while ch {
                if ch.key != "author" && ch.key != "creator" && ch.key != "publisher" && ch.key != "image" && ch.key != "logo" {
                    json_walk_articles(ch, in_head, ent, meta, depth + 1);
                }
                ch .= ch.next;
            }
        },
        _ => {},
    }
}

fn extract_metadata(tree: const DomTree&, ent: const EntityTable&, collect_schema: bool, meta: PageMetadata&) {
    meta.pool.clear();
    meta.page_title = Span { .. };
    meta.page_title_stripped = Span { .. };
    meta.og_title = Span { .. };
    meta.twitter_title = Span { .. };
    meta.og_site_name = Span { .. };
    meta.og_type = Span { .. };
    meta.og_url = Span { .. };
    meta.og_image = Span { .. };
    meta.og_description = Span { .. };
    meta.meta_description = Span { .. };
    meta.canonical_url = Span { .. };
    meta.favicon = Span { .. };
    meta.language = Span { .. };
    meta.website_name = Span { .. };
    meta.publisher_name = Span { .. };
    meta.schema_description = Span { .. };
    meta.schema_language = Span { .. };
    meta.schema_image = Span { .. };
    meta.schema_url = Span { .. };
    meta.schema_date_pub = Span { .. };
    meta.article_main_url = Span { .. };
    meta.meta_authors.clear();
    meta.meta_dates.clear();
    meta.jsonld_authors.clear();
    meta.jsonld_articles.clear();
    meta.schema_nodes_json.clear();
    meta.meta_tags.clear();

    let body_idx = dom_find_first(tree, 0, "body");
    let body_nid = if body_idx >= 0 { tree.nodes[body_idx].node_id } else { -1 };

    // Language from <html lang="...">
    let html_idx = dom_find_first(tree, 0, "html");
    if html_idx >= 0 {
        let lang = trim_ws(node_attr_or(tree, html_idx, "lang"));
        if lang.len > 0 {
            var lb: u8[>..] = [];
            for i in lang.len { lb.push(if lang[i] == '_' { '-' } else { lang[i] }); }
            meta.language = pool_push(meta.pool, lb[..]);
        }
    }

    var head_title = Span { .. };
    var fb_title = Span { .. };
    var canon_head = Span { .. };
    var canon_body = Span { .. };
    var tmp: u8[>..] = [];
    var dec: u8[>..] = [];
    var key_lo: u8[>..] = [];

    for ni in tree.order {
        let tag = node_tag(tree, ni);
        if tag == "title" {
            if dom_has_ancestor_tag(tree, ni, "svg") || dom_has_ancestor_tag(tree, ni, "math") { continue; }
            dom_raw_text(tree, ni, dec);
            clean_ws_into(dec[..], tmp);
            if tmp.len > 0 {
                if node_is_in_head(tree, ni, body_nid) {
                    if head_title.len == 0 { head_title = pool_push(meta.pool, tmp[..]); }
                } else if fb_title.len == 0 {
                    fb_title = pool_push(meta.pool, tmp[..]);
                }
            }
        } else if tag == "link" {
            let rel = trim_ws(node_attr_or(tree, ni, "rel"));
            let href = trim_ws(node_attr_or(tree, ni, "href"));
            if href.len > 0 {
                if contains_word_icase(rel, "canonical") {
                    if node_is_in_head(tree, ni, body_nid) {
                        if canon_head.len == 0 { canon_head = pool_push(meta.pool, href); }
                    } else if canon_body.len == 0 {
                        canon_body = pool_push(meta.pool, href);
                    }
                } else if meta.favicon.len == 0 && contains_word_icase(rel, "icon") {
                    meta.favicon = pool_push(meta.pool, href);
                }
            }
        } else if tag == "meta" {
            let raw_c = node_attr_or(tree, ni, "content");
            clean_ws_into(raw_c, tmp);
            if tmp.len == 0 { continue; }
            let c_sp = pool_push(meta.pool, tmp[..]);
            let mname, has_name = node_attr(tree, ni, "name");
            let mprop, has_prop = node_attr(tree, ni, "property");
            if has_name || has_prop {
                meta.meta_tags.push(RawMetaTag {
                    has_name: has_name,
                    name: if has_name { pool_push(meta.pool, mname) } else { Span { .. } },
                    has_property: has_prop,
                    property: if has_prop { pool_push(meta.pool, mprop) } else { Span { .. } },
                    content: c_sp,
                });
            }
            // Check name, property, itemprop, http-equiv
            var keys: Span[4] = [Span { .. }; 4];
            var nk: i64 = 0;
            let k1 = trim_ws(mname);
            let k2 = trim_ws(mprop);
            let k3 = trim_ws(node_attr_or(tree, ni, "itemprop"));
            let k4 = trim_ws(node_attr_or(tree, ni, "http-equiv"));
            if k1.len > 0 { lower_into(k1, key_lo); keys[nk] = pool_push(meta.pool, key_lo[..]); nk += 1; }
            if k2.len > 0 { lower_into(k2, key_lo); keys[nk] = pool_push(meta.pool, key_lo[..]); nk += 1; }
            if k3.len > 0 { lower_into(k3, key_lo); keys[nk] = pool_push(meta.pool, key_lo[..]); nk += 1; }
            if k4.len > 0 { lower_into(k4, key_lo); keys[nk] = pool_push(meta.pool, key_lo[..]); nk += 1; }
            for ki in 0..nk {
                let k = meta_str(meta, keys[ki]);
                if k == "og:title" && meta.og_title.len == 0 { meta.og_title = c_sp; }
                else if k == "twitter:title" && meta.twitter_title.len == 0 { meta.twitter_title = c_sp; }
                else if k == "og:site_name" && meta.og_site_name.len == 0 { meta.og_site_name = c_sp; }
                else if k == "og:type" && meta.og_type.len == 0 {
                    lower_into(meta_str(meta, c_sp), key_lo);
                    meta.og_type = pool_push(meta.pool, key_lo[..]);
                }
                else if k == "og:url" && meta.og_url.len == 0 { meta.og_url = c_sp; }
                else if (k == "og:image" || k == "twitter:image") && meta.og_image.len == 0 { meta.og_image = c_sp; }
                else if k == "og:description" && meta.og_description.len == 0 { meta.og_description = c_sp; }
                else if k == "description" && meta.meta_description.len == 0 { meta.meta_description = c_sp; }
                else if is_meta_author_key(k) {
                    meta.meta_authors.push(MetaAuthor { value: c_sp, is_url: is_url_prefix(meta_str(meta, c_sp)) });
                } else if is_meta_pub_date_key(k) {
                    meta.meta_dates.push(MetaDate { raw_value: c_sp, is_modified_only: false });
                } else if is_meta_mod_date_key(k) {
                    meta.meta_dates.push(MetaDate { raw_value: c_sp, is_modified_only: true });
                }
            }
        } else if tag == "script" {
            let stype = trim_ws(node_attr_or(tree, ni, "type"));
            let semi = find_bytes(stype, ";", 0);
            let base_t = trim_ws(if semi >= 0 { stype[..semi] } else { stype });
            if ascii_eq_icase(base_t, "application/ld+json") {
                dom_raw_text(tree, ni, dec);
                if !is_blank(dec[..]) {
                    clean_json_relaxed(dec[..], tmp);
                    var doc_nodes: json::Node[>..] = [];
                    var decoded_strs: u8[>..] = [];
                    let root_j, _ = json::parse(tmp[..], doc_nodes, decoded_strs);
                    if root_j {
                        let in_h = node_is_in_head(tree, ni, body_nid);
                        json_walk_articles(root_j, in_h, ent, meta, 0);
                        if collect_schema {
                            var sbuf: u8[>..] = [];
                            match root_j.val {
                                Obj => {
                                    let g = json_obj_get(root_j, "@graph");
                                    if g {
                                        match g.val {
                                            Arr => {
                                                var ch = g.first;
                                                while ch {
                                                    sbuf.clear();
                                                    json_serialize_node(ch, sbuf, 0);
                                                    meta.schema_nodes_json.push(pool_push(meta.pool, sbuf[..]));
                                                    ch .= ch.next;
                                                }
                                            },
                                            _ => {
                                                sbuf.clear();
                                                json_serialize_node(root_j, sbuf, 0);
                                                meta.schema_nodes_json.push(pool_push(meta.pool, sbuf[..]));
                                            },
                                        }
                                    } else {
                                        sbuf.clear();
                                        json_serialize_node(root_j, sbuf, 0);
                                        meta.schema_nodes_json.push(pool_push(meta.pool, sbuf[..]));
                                    }
                                },
                                Arr => {
                                    var ch = root_j.first;
                                    while ch {
                                        sbuf.clear();
                                        json_serialize_node(ch, sbuf, 0);
                                        meta.schema_nodes_json.push(pool_push(meta.pool, sbuf[..]));
                                        ch .= ch.next;
                                    }
                                },
                                _ => {},
                            }
                        }
                    }
                }
            }
        }
    }

    meta.page_title = if head_title.len > 0 { head_title } else { fb_title };
    meta.canonical_url = if canon_head.len > 0 { canon_head } else { canon_body };
    if meta.page_title.len > 0 {
        strip_site_name(meta_str(meta, meta.page_title), meta_str(meta, meta.og_site_name), tmp);
        meta.page_title_stripped = pool_push(meta.pool, tmp[..]);
    }
}
