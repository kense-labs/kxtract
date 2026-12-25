// Top-level extraction engine, validation, batch API, and JSON serializer for kxtract.
// Mirrors `packages/dom-extractor/research/v10/index.js` + `src/batch.js`.
namespace kxtract;

import std;
import json;
import time;

root struct Extractor {
    ready:    bool        = false,
    models:   ModelBundle = ModelBundle { .. },
    entities: EntityTable = EntityTable { .. },
}

fn extractor_init(ex: Extractor&) -> bool {
    if ex.ready { return true; }
    if !load_default_models(ex.models) { return false; }
    if !load_entity_table(ex.entities) { return false; }
    ex.ready = true;
    return true;
}

// Check that input contains at least one `<[a-zA-Z][^>]*>` HTML tag.
fn has_html_tag(s: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos + 2 < s.len {
        let lt = find_bytes(s, "<", pos);
        if lt < 0 || lt + 1 >= s.len { return false; }
        if is_ascii_alpha(s[lt + 1]) {
            let gt = find_bytes(s, ">", lt + 2);
            if gt > lt + 1 { return true; }
            return false;
        }
        pos = lt + 1;
    }
    return false;
}

fn set_error(res: ExtractionResult&, code: i32, msg: const u8[:]) -> bool {
    res.ok = false;
    res.err_code = code;
    res.err_message.clear();
    res.err_message.append(msg);
    return false;
}

fn format_body_block_text(tree: const DomTree&, blk_idx: i64, out: u8[>..]&) {
    let b = tree.blocks[blk_idx];
    let raw = pool_get(tree.pool[..], b.text);
    if pool_get(tree.pool[..], b.tag) == "table" && starts_with(raw, "- ") && contains_bytes(raw, "\n  - ") {
        let tbl = b.elem_idx;
        var rows: i64[>..] = [];
        collect_direct_rows(tree, tbl, rows, 0);
        var cells: i64[>..] = [];
        var ctxt: u8[>..] = [];
        var wrote: i64 = 0;
        for r in rows {
            collect_direct_cells(tree, r, cells);
            if cells.len == 0 { continue; }
            if wrote > 0 { out.push('\n'); }
            for ci in cells.len {
                if ci > 0 { out.append(" | "); }
                dom_readable_text(tree, cells[ci], ctxt);
                out.append(ctxt[..]);
            }
            wrote += 1;
        }
        if wrote > 0 { return; }
    }
    out.append(raw);
}

// Formally verified input size & blank validation guard (0 < len <= MAX_INPUT_BYTES).
fn validate_html_len(len: i64, is_blank_in: bool) -> i32
    requires len >= 0
    ensures empty_err: !(is_blank_in || len == 0) || result == ERR_EMPTY_INPUT
    ensures large_err: !(!is_blank_in && len > MAX_INPUT_BYTES) || result == ERR_INPUT_TOO_LARGE
    ensures valid_ok:  !(!is_blank_in && len > 0 && len <= MAX_INPUT_BYTES) || result == ERR_NONE
{
    if is_blank_in || len == 0 { return ERR_EMPTY_INPUT; }
    if len > MAX_INPUT_BYTES { return ERR_INPUT_TOO_LARGE; }
    return ERR_NONE;
}

fn extract_with_scratch(ex: Extractor&, html: const u8[:], opts: const ExtractOptions&,
                        pruned: u8[>..]&, tree: DomTree&, meta: PageMetadata&,
                        feat: PageFeatures&, author_cands: AuthorCandidates&,
                        res: ExtractionResult&) -> bool {
    result_reset(res);
    if !opts.want_text && !opts.want_markdown && !opts.want_html {
        return set_error(res, ERR_INVALID_OPTIONS, "Expected at least one output format (text, markdown, or html)");
    }
    let len_err = validate_html_len(html.len, is_blank(html));
    if len_err == ERR_EMPTY_INPUT {
        return set_error(res, ERR_EMPTY_INPUT, "html is empty");
    }
    if len_err == ERR_INPUT_TOO_LARGE {
        return set_error(res, ERR_INPUT_TOO_LARGE, "HTML exceeds 10 MB");
    }
    if !has_html_tag(html) {
        return set_error(res, ERR_PARSE_ERROR, "HTML has no usable DOM elements");
    }
    if !ex.ready {
        if !extractor_init(ex) {
            return set_error(res, ERR_PARSE_ERROR, "Failed to load embedded v10.4 model weights");
        }
    }

    let t0 = time::monotonic_ns();
    let rich = options_rich(opts);
    res.want_text = opts.want_text;

    trim_page(html, true, pruned);
    parse_html(pruned[..], ex.entities, tree);
    extract_blocks(tree);
    extract_metadata(tree, ex.entities, rich, meta);
    extract_page_features(tree, meta, opts.url[..], rich, feat);
    extract_author_candidates(meta, tree, author_cands);

    let p_article = eval_forest(ex.models, MODEL_PAGE, feat.doc[..]);
    let is_article = p_article >= 0.5;
    let enabled = is_article || rich;

    res.is_article = is_article;
    res.is_article_confidence = if is_article { p_article } else { 1.0 - p_article };

    // Title
    if enabled && feat.titles.len > 0 {
        var best_i: i64 = -1;
        var best_p: f64 = -1.0;
        for i in feat.titles.len {
            let sc = eval_forest(ex.models, MODEL_TITLE, feat.titles[i].x[..]);
            if sc > best_p { best_p = sc; best_i = i; }
        }
        if best_i >= 0 {
            let tv = pool_get(feat.pool[..], feat.titles[best_i].value);
            if tv.len > 0 {
                res.has_title = true;
                res.title.append(tv);
                res.title_confidence = best_p;
            }
        }
    }

    // Date
    if enabled && feat.dates.len > 0 {
        var best_i: i64 = -1;
        var best_p: f64 = -1.0;
        for i in feat.dates.len {
            let sc = eval_forest(ex.models, MODEL_DATE, feat.dates[i].x[..]);
            if sc > best_p { best_p = sc; best_i = i; }
        }
        if best_i >= 0 && best_p >= 0.5 {
            res.has_published_at = true;
            res.published_at.append(pool_get(feat.pool[..], feat.dates[best_i].value));
            res.has_published_at_raw = true;
            res.published_at_raw.append(pool_get(feat.pool[..], feat.dates[best_i].raw));
            res.published_at_confidence = best_p;
        } else if best_i >= 0 {
            res.published_at_confidence = 1.0 - best_p;
        }
    } else if enabled {
        res.published_at_confidence = 1.0;
    }

    // Authors
    if enabled {
        var presence: f64 = 0.0;
        for i in author_cands.items.len {
            let sc = eval_forest(ex.models, MODEL_AUTHOR, author_cands.items[i].x[..]);
            if sc > presence { presence = sc; }
            if sc >= 0.5 {
                let nm = pool_get(author_cands.pool[..], author_cands.items[i].value);
                res.authors.push(pool_push(res.pool, nm));
                res.author_confidences.push(sc);
            }
        }
        res.has_author_presence = true;
        res.author_presence = presence;
        res.byline_confidence = if res.authors.len > 0 { presence } else { 1.0 - presence };
    }

    // Body blocks
    var selected: i64[>..] = [];
    var sum_scores: f64 = 0.0;
    if enabled {
        for i in feat.body_rows.len {
            let sc = eval_body(ex.models, feat.body_rows[i].x[..]);
            if sc >= 0.5 {
                selected.push(i);
                res.body_block_ids.push(i);
                sum_scores += sc;
            }
        }
    }
    if selected.len > 0 {
        res.body_confidence = sum_scores / selected.len;
        var joined: u8[>..] = [];
        for si in selected.len {
            if si > 0 { joined.append("\n\n"); }
            format_body_block_text(tree, selected[si], joined);
        }
        if joined.len > 0 {
            res.has_body_text = true;
            res.body_text.append(joined[..]);
        }
    }

    if rich {
        render_rich_document(tree, meta, feat, ex.models, opts, selected[..], res);
    }

    let elapsed_ns = time::monotonic_ns() - t0;
    res.parse_time_ms = elapsed_ns / 1000000.0;
    res.ok = true;
    return true;
}

fn extract_with(ex: Extractor&, html: const u8[:], opts: const ExtractOptions&, res: ExtractionResult&) -> bool {
    var pruned: u8[>..] = [];
    var tree = DomTree { .. };
    var meta = PageMetadata { .. };
    var feat = PageFeatures { .. };
    var author_cands = AuthorCandidates { .. };
    return extract_with_scratch(ex, html, opts, pruned, tree, meta, feat, author_cands, res);
}

// Convenience one-shot extract (initializes its own Extractor; for batch workloads reuse Extractor).
fn extract(html: const u8[:], opts: const ExtractOptions&, res: ExtractionResult&) -> bool {
    var ex = Extractor { .. };
    return extract_with(ex, html, opts, res);
}

fn extract_many(ex: Extractor&, htmls: const Span[:], html_pool: const u8[:],
                opts: const ExtractOptions&, batch: BatchResult&) {
    batch.pool.clear();
    batch.authors.clear();
    batch.items.clear();
    if !ex.ready { let _ = extractor_init(ex); }

    var pruned: u8[>..] = [];
    var tree = DomTree { .. };
    var meta = PageMetadata { .. };
    var feat = PageFeatures { .. };
    var author_cands = AuthorCandidates { .. };
    var r = ExtractionResult { .. };
    for sp in htmls {
        let html = pool_get(html_pool, sp);
        let ok = extract_with_scratch(ex, html, opts, pruned, tree, meta, feat, author_cands, r);
        if !ok {
            batch.items.push(BatchSummary {
                ok: false,
                err_code: r.err_code,
                err_message: pool_push(batch.pool, r.err_message[..]),
                ..
            });
            continue;
        }
        let a_start = batch.authors.len;
        for ai in r.authors.len {
            batch.authors.push(pool_push(batch.pool, pool_get(r.pool[..], r.authors[ai])));
        }
        batch.items.push(BatchSummary {
            ok: true,
            err_code: ERR_NONE,
            is_article: r.is_article,
            is_article_confidence: r.is_article_confidence,
            has_title: r.has_title,
            title: if r.has_title { pool_push(batch.pool, r.title[..]) } else { Span { .. } },
            title_confidence: r.title_confidence,
            authors_start: a_start,
            authors_len: batch.authors.len - a_start,
            has_published_at: r.has_published_at,
            published_at: if r.has_published_at { pool_push(batch.pool, r.published_at[..]) } else { Span { .. } },
            has_body_text: r.has_body_text,
            body_text: if r.has_body_text { pool_push(batch.pool, r.body_text[..]) } else { Span { .. } },
            has_markdown: r.has_markdown,
            markdown: if r.has_markdown { pool_push(batch.pool, r.markdown[..]) } else { Span { .. } },
            has_html: r.has_html,
            html: if r.has_html { pool_push(batch.pool, r.html[..]) } else { Span { .. } },
            ..
        });
    }
}

// Serialize ExtractionResult to JSON matching Webxtract's camelCase wire schema.
fn result_to_json(r: const ExtractionResult&, out: u8[>..]&) {
    out.clear();
    if !r.ok {
        out.append("{\"status\":\"error\",\"error\":{\"code\":");
        json::format_string(out, error_code_name(r.err_code));
        out.append(",\"message\":");
        json::format_string(out, r.err_message[..]);
        out.append("}}");
        return;
    }
    out.push('{');
    json::format_key(out, "modelVersion"); json::format_string(out, MODEL_VERSION);
    out.push(','); json::format_key(out, "isArticle"); json::format_bool(out, r.is_article);
    out.push(','); json::format_key(out, "isArticleConfidence"); json::format_number(out, r.is_article_confidence);
    out.push(','); json::format_key(out, "title");
    if r.has_title { json::format_string(out, r.title[..]); } else { out.append("null"); }
    out.push(','); json::format_key(out, "titleConfidence"); json::format_number(out, r.title_confidence);
    out.push(','); json::format_key(out, "authors"); out.push('[');
    for i in r.authors.len {
        if i > 0 { out.push(','); }
        json::format_string(out, pool_get(r.pool[..], r.authors[i]));
    }
    out.push(']');
    out.push(','); json::format_key(out, "authorConfidences"); out.push('[');
    for i in r.author_confidences.len {
        if i > 0 { out.push(','); }
        json::format_number(out, r.author_confidences[i]);
    }
    out.push(']');
    out.push(','); json::format_key(out, "bylineConfidence"); json::format_number(out, r.byline_confidence);
    out.push(','); json::format_key(out, "authorPresence");
    if r.has_author_presence { json::format_number(out, r.author_presence); } else { out.append("null"); }
    out.push(','); json::format_key(out, "publishedAt");
    if r.has_published_at { json::format_string(out, r.published_at[..]); } else { out.append("null"); }
    out.push(','); json::format_key(out, "publishedAtRaw");
    if r.has_published_at_raw { json::format_string(out, r.published_at_raw[..]); } else { out.append("null"); }
    out.push(','); json::format_key(out, "publishedAtConfidence"); json::format_number(out, r.published_at_confidence);
    if r.want_text {
        out.push(','); json::format_key(out, "bodyText");
        if r.has_body_text { json::format_string(out, r.body_text[..]); } else { out.append("null"); }
    }
    out.push(','); json::format_key(out, "bodyConfidence"); json::format_number(out, r.body_confidence);
    out.push(','); json::format_key(out, "bodyBlockIds"); out.push('[');
    for i in r.body_block_ids.len {
        if i > 0 { out.push(','); }
        json::format_int(out, r.body_block_ids[i]);
    }
    out.push(']');
    if r.is_rich {
        if r.has_markdown { out.push(','); json::format_key(out, "markdown"); json::format_string(out, r.markdown[..]); }
        if r.has_html { out.push(','); json::format_key(out, "html"); json::format_string(out, r.html[..]); }
        out.push(','); json::format_key(out, "author"); json::format_string(out, r.author_str[..]);
        out.push(','); json::format_key(out, "published"); json::format_string(out, r.published_str[..]);
        out.push(','); json::format_key(out, "site"); json::format_string(out, r.site[..]);
        out.push(','); json::format_key(out, "domain"); json::format_string(out, r.domain[..]);
        out.push(','); json::format_key(out, "description"); json::format_string(out, r.description[..]);
        out.push(','); json::format_key(out, "language"); json::format_string(out, r.language[..]);
        out.push(','); json::format_key(out, "favicon"); json::format_string(out, r.favicon[..]);
        out.push(','); json::format_key(out, "wordCount"); json::format_int(out, r.word_count);
        out.push(','); json::format_key(out, "parseTime"); json::format_number(out, r.parse_time_ms);
        out.push(','); json::format_key(out, "extractorType"); json::format_string(out, extractor_type_name(r.extractor_type));
        out.push(','); json::format_key(out, "image");
        if r.has_image { json::format_string(out, r.image[..]); } else { out.append("null"); }
        out.push(','); json::format_key(out, "images"); out.push('[');
        for i in r.images.len {
            if i > 0 { out.push(','); }
            out.append("{\"src\":"); json::format_string(out, pool_get(r.pool[..], r.images[i].src));
            out.append(",\"alt\":"); json::format_string(out, pool_get(r.pool[..], r.images[i].alt));
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "embeds"); out.push('[');
        for i in r.embeds.len {
            if i > 0 { out.push(','); }
            out.append("{\"src\":"); json::format_string(out, pool_get(r.pool[..], r.embeds[i].src));
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "codeBlocks"); out.push('[');
        for i in r.code_blocks.len {
            if i > 0 { out.push(','); }
            out.append("{\"language\":"); json::format_string(out, pool_get(r.pool[..], r.code_blocks[i].language));
            out.append(",\"code\":"); json::format_string(out, pool_get(r.pool[..], r.code_blocks[i].code));
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "equations"); out.push('[');
        for i in r.equations.len {
            if i > 0 { out.push(','); }
            out.append("{\"latex\":"); json::format_string(out, pool_get(r.pool[..], r.equations[i].latex));
            out.append(",\"display\":"); json::format_bool(out, r.equations[i].display);
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "footnotes"); out.push('[');
        for i in r.footnotes.len {
            if i > 0 { out.push(','); }
            out.append("{\"number\":"); json::format_int(out, r.footnotes[i].number);
            out.append(",\"text\":"); json::format_string(out, pool_get(r.pool[..], r.footnotes[i].text));
            out.append(",\"markdown\":"); json::format_string(out, pool_get(r.pool[..], r.footnotes[i].markdown));
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "charts"); out.push('[');
        for i in r.charts.len {
            if i > 0 { out.push(','); }
            let c = r.charts[i];
            out.append("{\"title\":"); json::format_string(out, pool_get(r.pool[..], c.title));
            out.append(",\"axes\":[");
            for ai in 0..c.axes_len {
                if ai > 0 { out.push(','); }
                json::format_string(out, pool_get(r.pool[..], r.chart_spans[c.axes_start + ai]));
            }
            out.append("],\"series\":[");
            for si in 0..c.series_len {
                if si > 0 { out.push(','); }
                json::format_string(out, pool_get(r.pool[..], r.chart_spans[c.series_start + si]));
            }
            out.append("],\"points\":[");
            for pi in 0..c.points_len {
                if pi > 0 { out.push(','); }
                json::format_string(out, pool_get(r.pool[..], r.chart_spans[c.points_start + pi]));
            }
            out.append("]}");
        }
        out.push(']');
        out.push(','); json::format_key(out, "metaTags"); out.push('[');
        for i in r.meta_tags.len {
            if i > 0 { out.push(','); }
            let mt = r.meta_tags[i];
            out.append("{\"name\":");
            if mt.has_name { json::format_string(out, pool_get(r.pool[..], mt.name)); } else { out.append("null"); }
            out.append(",\"property\":");
            if mt.has_property { json::format_string(out, pool_get(r.pool[..], mt.property)); } else { out.append("null"); }
            out.append(",\"content\":");
            json::format_string(out, pool_get(r.pool[..], mt.content));
            out.push('}');
        }
        out.push(']');
        out.push(','); json::format_key(out, "schemaOrgData"); out.push('[');
        for i in r.schema_org_json.len {
            if i > 0 { out.push(','); }
            out.append(pool_get(r.pool[..], r.schema_org_json[i]));
        }
        out.push(']');
    }
    out.push('}');
}
