// Rich document metadata resolution (site, domain, favicon, image, description, language, author, published).
// Mirrors `packages/dom-extractor/src/document-metadata.js`.
namespace kxtract;

import std;
import url;

fn meta_val_valid(s: const u8[:]) -> bool {
    let tr = trim_ws(s);
    if tr.len == 0 { return false; }
    for i in tr.len {
        if tr[i] == '{' || tr[i] == '}' { return false; }
    }
    return has_letter_or_digit(tr);
}

fn find_meta_value(tree: const DomTree&, key_lo: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    for ni in tree.order {
        if node_tag(tree, ni) != "meta" { continue; }
        let content = trim_ws(node_attr_or(tree, ni, "content"));
        if content.len == 0 { continue; }
        let n1 = node_attr_or(tree, ni, "name");
        let n2 = node_attr_or(tree, ni, "property");
        let n3 = node_attr_or(tree, ni, "http-equiv");
        if ascii_eq_icase(n1, key_lo) || ascii_eq_icase(n2, key_lo) || ascii_eq_icase(n3, key_lo) {
            out.append(content);
            return true;
        }
    }
    return false;
}

fn find_link_icon(tree: const DomTree&, rel_lo: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    for ni in tree.order {
        if node_tag(tree, ni) != "link" { continue; }
        let rel = trim_ws(node_attr_or(tree, ni, "rel"));
        let href = trim_ws(node_attr_or(tree, ni, "href"));
        if href.len > 0 && ascii_eq_icase(rel, rel_lo) {
            out.append(href);
            return true;
        }
    }
    return false;
}

fn extract_title_suffix(page_title: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    // Match `\s(?:\||-|–|—|·)\s([^|]{1,65})$`
    var last_sep_end: i64 = -1;
    var i: i64 = 0;
    while i < page_title.len {
        if is_ascii_ws(page_title[i]) && i + 2 < page_title.len {
            let p = i + 1;
            var sym_end: i64 = -1;
            if page_title[p] == '|' || page_title[p] == '-' {
                sym_end = p + 1;
            } else if p + 1 < page_title.len && page_title[p] == 0xC2 && page_title[p + 1] == 0xB7 {
                sym_end = p + 2;
            } else if p + 2 < page_title.len && page_title[p] == 0xE2 && page_title[p + 1] == 0x80 &&
                      (page_title[p + 2] == 0x93 || page_title[p + 2] == 0x94) {
                sym_end = p + 3;
            }
            if sym_end > p && sym_end < page_title.len && is_ascii_ws(page_title[sym_end]) {
                last_sep_end = sym_end + 1;
            }
        }
        i += 1;
    }
    if last_sep_end < 0 || last_sep_end >= page_title.len { return false; }
    let suf = page_title[last_sep_end..];
    if suf.len == 0 || suf.len > 65 || contains_bytes(suf, "|") { return false; }
    out.append(trim_ws(suf));
    return out.len > 0;
}

fn compute_document_metadata(tree: const DomTree&, meta: const PageMetadata&,
                             url_in: const u8[:], res: ExtractionResult&, base_out: u8[>..]&) {
    base_out.clear();

    var html_lang: u8[>..] = [];
    var base_href: u8[>..] = [];
    for ni in tree.order {
        let t = node_tag(tree, ni);
        if t == "html" && html_lang.len == 0 {
            let l = trim_ws(node_attr_or(tree, ni, "lang"));
            if l.len > 0 { html_lang.append(l); }
        } else if t == "base" && base_href.len == 0 {
            let bh = trim_ws(node_attr_or(tree, ni, "href"));
            if bh.len > 0 { base_href.append(bh); }
        }
    }

    // Pick first valid http(s) page URL
    var tw_url: u8[>..] = [];
    let _ = find_meta_value(tree, "twitter:url", tw_url);
    var page_url: u8[>..] = [];
    var cand_urls: u8[>..] = [];
    let _ = cand_urls.len;
    var u_parsed = url::Url { .. };
    var has_page = false;

    for ci in 0..7 {
        let cand = if ci == 0 { trim_ws(url_in) }
                   else if ci == 1 { trim_ws(meta_str(meta, meta.og_url)) }
                   else if ci == 2 { trim_ws(tw_url[..]) }
                   else if ci == 3 { trim_ws(meta_str(meta, meta.schema_url)) }
                   else if ci == 4 { trim_ws(meta_str(meta, meta.article_main_url)) }
                   else if ci == 5 { trim_ws(meta_str(meta, meta.canonical_url)) }
                   else { trim_ws(base_href[..]) };
        if (starts_with_icase(cand, "http://") || starts_with_icase(cand, "https://")) && url::parse(cand, u_parsed) && u_parsed.host.len > 0 {
            page_url.append(cand);
            has_page = true;
            break;
        }
    }

    // Domain (strip leading `www.`)
    res.domain.clear();
    if has_page {
        let h = u_parsed.host[..];
        if starts_with_icase(h, "www.") { res.domain.append(h[4..]); }
        else { res.domain.append(h); }
    }

    // Effective base URL
    if base_href.len > 0 && url_of_doc(base_href[..], page_url[..], false, base_out) {
        // base_out populated
    } else if has_page {
        base_out.append(page_url[..]);
    }
    let base = base_out[..];

    // Favicon
    res.favicon.clear();
    var tmp: u8[>..] = [];
    var resolved: u8[>..] = [];
    if find_meta_value(tree, "og:image:favicon", tmp) && url_of_doc(tmp[..], base, false, resolved) {
        res.favicon.append(resolved[..]);
    } else if find_link_icon(tree, "icon", tmp) && url_of_doc(tmp[..], base, false, resolved) {
        res.favicon.append(resolved[..]);
    } else if find_link_icon(tree, "shortcut icon", tmp) && url_of_doc(tmp[..], base, false, resolved) {
        res.favicon.append(resolved[..]);
    } else if find_link_icon(tree, "apple-touch-icon", tmp) && url_of_doc(tmp[..], base, false, resolved) {
        res.favicon.append(resolved[..]);
    } else if has_page && url_of_doc("/favicon.ico", page_url[..], false, resolved) {
        res.favicon.append(resolved[..]);
    }

    // Lead image (metadata only; body images fallback happens after rendering)
    res.has_image = false;
    res.image.clear();
    for ii in 0..6 {
        var got = false;
        tmp.clear();
        if ii == 0 { got = find_meta_value(tree, "og:image", tmp); }
        else if ii == 1 { got = find_meta_value(tree, "og:image:url", tmp); }
        else if ii == 2 { got = find_meta_value(tree, "twitter:image", tmp); }
        else if ii == 3 { got = find_meta_value(tree, "twitter:image:src", tmp); }
        else if ii == 4 && meta.schema_image.len > 0 { tmp.append(meta_str(meta, meta.schema_image)); got = true; }
        else if ii == 5 { got = find_meta_value(tree, "sailthru.image.full", tmp); }
        if got && url_of_doc(tmp[..], base, false, resolved) {
            res.has_image = true;
            res.image.append(resolved[..]);
            break;
        }
    }

    // Description
    res.description.clear();
    for di in 0..5 {
        tmp.clear();
        var got = false;
        if di == 0 { got = find_meta_value(tree, "description", tmp); }
        else if di == 1 { got = find_meta_value(tree, "og:description", tmp); }
        else if di == 2 && meta.schema_description.len > 0 { tmp.append(meta_str(meta, meta.schema_description)); got = true; }
        else if di == 3 { got = find_meta_value(tree, "twitter:description", tmp); }
        else if di == 4 { got = find_meta_value(tree, "sailthru.description", tmp); }
        if got && meta_val_valid(tmp[..]) {
            clean_ws_into(tmp[..], res.description);
            break;
        }
    }

    // Language (replace `_` with `-`)
    res.language.clear();
    for li in 0..4 {
        tmp.clear();
        var got = false;
        if li == 0 && html_lang.len > 0 { tmp.append(html_lang[..]); got = true; }
        else if li == 1 { got = find_meta_value(tree, "content-language", tmp); }
        else if li == 2 { got = find_meta_value(tree, "og:locale", tmp); }
        else if li == 3 && meta.schema_language.len > 0 { tmp.append(meta_str(meta, meta.schema_language)); got = true; }
        if got && meta_val_valid(tmp[..]) {
            let tr = trim_ws(tmp[..]);
            for k in tr.len { res.language.push(if tr[k] == '_' { '-' } else { tr[k] }); }
            break;
        }
    }

    // Author string: `model.authors.join(", ")`
    res.author_str.clear();
    for ai in res.authors.len {
        if ai > 0 { res.author_str.append(", "); }
        res.author_str.append(pool_get(res.pool[..], res.authors[ai]));
    }

    // Site name (7-level fallback chain matching `document-metadata.js`)
    res.site.clear();
    var app_name: u8[>..] = [];
    let _ = find_meta_value(tree, "application-name", app_name);
    var title_suf: u8[>..] = [];
    let _ = extract_title_suffix(meta_str(meta, meta.page_title), title_suf);
    for si in 0..7 {
        let cand = if si == 0 { meta_str(meta, meta.og_site_name) }
                   else if si == 1 { meta_str(meta, meta.website_name) }
                   else if si == 2 { meta_str(meta, meta.publisher_name) }
                   else if si == 3 { app_name[..] }
                   else if si == 4 { title_suf[..] }
                   else if si == 5 { if res.authors.len == 1 { res.author_str[..] } else { "" } }
                   else { res.domain[..] };
        if meta_val_valid(cand) {
            res.site.append(trim_ws(cand));
            break;
        }
    }

    // Published string
    res.published_str.clear();
    for pi in 0..5 {
        tmp.clear();
        var got = false;
        if pi == 0 && meta.schema_date_pub.len > 0 { tmp.append(meta_str(meta, meta.schema_date_pub)); got = true; }
        else if pi == 1 { got = find_meta_value(tree, "publishdate", tmp); }
        else if pi == 2 { got = find_meta_value(tree, "article:published_time", tmp); }
        else if pi == 3 && res.has_published_at_raw { tmp.append(res.published_at_raw[..]); got = true; }
        else if pi == 4 && res.has_published_at { tmp.append(res.published_at[..]); got = true; }
        if got && meta_val_valid(tmp[..]) {
            res.published_str.append(trim_ws(tmp[..]));
            break;
        }
    }

    // Copy metaTags and schemaOrgData from PageMetadata
    res.meta_tags.clear();
    for mt in meta.meta_tags {
        res.meta_tags.push(MetaTagItem {
            has_name: mt.has_name,
            name: if mt.has_name { pool_push(res.pool, meta_str(meta, mt.name)) } else { Span { .. } },
            has_property: mt.has_property,
            property: if mt.has_property { pool_push(res.pool, meta_str(meta, mt.property)) } else { Span { .. } },
            content: pool_push(res.pool, meta_str(meta, mt.content)),
        });
    }
    res.schema_org_json.clear();
    for sc in meta.schema_nodes_json {
        res.schema_org_json.push(pool_push(res.pool, meta_str(meta, sc)));
    }
}
