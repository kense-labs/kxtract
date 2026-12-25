// Core data types, arena string spans, options, results, and error codes for kxtract.
namespace kxtract;

import std;

let MODEL_VERSION = "kxtract-0.1.0-v10.4";
const MAX_INPUT_BYTES: i64 = 10 * 1024 * 1024;

const ERR_NONE: i32 = 0;
const ERR_INVALID_INPUT: i32 = 1;
const ERR_EMPTY_INPUT: i32 = 2;
const ERR_INPUT_TOO_LARGE: i32 = 3;
const ERR_PARSE_ERROR: i32 = 4;
const ERR_INVALID_OPTIONS: i32 = 5;

const EXTRACTOR_DOCUMENT: i32 = 0;
const EXTRACTOR_ARTICLE: i32 = 1;
const EXTRACTOR_DISCUSSION: i32 = 2;
const EXTRACTOR_EMAIL: i32 = 3;

struct Span {
    start: i64 = 0,
    len:   i64 = 0,
}

fn pool_push(pool: u8[>..]&, s: const u8[:]) -> Span {
    let start = pool.len;
    pool.append(s);
    return Span { start: start, len: s.len };
}

fn pool_get(pool: const u8[:], sp: Span) -> const u8[:] {
    if sp.len <= 0 || sp.start < 0 || sp.start + sp.len > pool.len {
        return "";
    }
    return pool[sp.start..sp.start + sp.len];
}

struct ExtractOptions {
    want_text:     bool = true,
    want_markdown: bool = false,
    want_html:     bool = false,
    url:           u8[..1023] = "",
}

fn options_text(url: const u8[:] = "") -> ExtractOptions {
    var o = ExtractOptions { want_text: true, want_markdown: false, want_html: false, .. };
    if url.len > 0 {
        let lim = if url.len > 1023 { 1023 } else { url.len };
        o.url = url[..lim];
    }
    return o;
}

fn options_markdown(url: const u8[:] = "") -> ExtractOptions {
    var o = ExtractOptions { want_text: false, want_markdown: true, want_html: false, .. };
    if url.len > 0 {
        let lim = if url.len > 1023 { 1023 } else { url.len };
        o.url = url[..lim];
    }
    return o;
}

fn options_all(url: const u8[:] = "") -> ExtractOptions {
    var o = ExtractOptions { want_text: true, want_markdown: true, want_html: true, .. };
    if url.len > 0 {
        let lim = if url.len > 1023 { 1023 } else { url.len };
        o.url = url[..lim];
    }
    return o;
}

fn options_rich(o: const ExtractOptions&) -> bool {
    return o.want_markdown || o.want_html;
}

// Strict comma-separated format parser ("text", "markdown", "html"). Rejects unknown/empty tokens.
fn parse_formats_csv(spec: const u8[:], opts: ExtractOptions&) -> bool {
    opts.want_text = false;
    opts.want_markdown = false;
    opts.want_html = false;
    if spec.len == 0 { return false; }
    var pos: i64 = 0;
    var count: i64 = 0;
    while pos <= spec.len {
        var end = pos;
        while end < spec.len && spec[end] != ',' { end += 1; }
        let tok = trim_ws(spec[pos..end]);
        if tok == "text" { opts.want_text = true; count += 1; }
        else if tok == "markdown" { opts.want_markdown = true; count += 1; }
        else if tok == "html" { opts.want_html = true; count += 1; }
        else { return false; }
        if end >= spec.len { break; }
        pos = end + 1;
    }
    return count > 0;
}

struct ImageItem {
    src: Span = Span { .. },
    alt: Span = Span { .. },
}

struct EmbedItem {
    src: Span = Span { .. },
}

struct CodeBlockItem {
    language: Span = Span { .. },
    code:     Span = Span { .. },
}

struct EquationItem {
    latex:   Span = Span { .. },
    display: bool = false,
}

struct FootnoteItem {
    number:   i64  = 0,
    text:     Span = Span { .. },
    markdown: Span = Span { .. },
}

struct ChartItem {
    title:        Span = Span { .. },
    axes_start:   i64  = 0,
    axes_len:     i64  = 0,
    series_start: i64  = 0,
    series_len:   i64  = 0,
    points_start: i64  = 0,
    points_len:   i64  = 0,
}

struct MetaTagItem {
    has_name:     bool = false,
    name:         Span = Span { .. },
    has_property: bool = false,
    property:     Span = Span { .. },
    content:      Span = Span { .. },
}

root struct ExtractionResult {
    ok:                      bool = false,
    err_code:                i32  = ERR_NONE,
    err_message:             u8[>..] = [],

    // Core article fields
    is_article:              bool = false,
    is_article_confidence:   f64  = 0.0,
    has_title:               bool = false,
    title:                   u8[>..] = [],
    title_confidence:        f64  = 0.0,
    authors:                 Span[>..] = [],
    author_confidences:      f64[>..] = [],
    byline_confidence:       f64  = 0.0,
    has_author_presence:     bool = false,
    author_presence:         f64  = 0.0,
    has_published_at:        bool = false,
    published_at:            u8[>..] = [],
    has_published_at_raw:    bool = false,
    published_at_raw:        u8[>..] = [],
    published_at_confidence: f64  = 0.0,
    has_body_text:           bool = false,
    want_text:               bool = true,
    body_text:               u8[>..] = [],
    body_confidence:         f64  = 0.0,
    body_block_ids:          i64[>..] = [],

    // Rich document fields (populated when want_markdown || want_html)
    is_rich:                 bool = false,
    has_markdown:            bool = false,
    markdown:                u8[>..] = [],
    has_html:                bool = false,
    html:                    u8[>..] = [],
    author_str:              u8[>..] = [],
    published_str:           u8[>..] = [],
    site:                    u8[>..] = [],
    domain:                  u8[>..] = [],
    description:             u8[>..] = [],
    language:                u8[>..] = [],
    favicon:                 u8[>..] = [],
    word_count:              i64  = 0,
    parse_time_ms:           f64  = 0.0,
    extractor_type:          i32  = EXTRACTOR_DOCUMENT,
    has_image:               bool = false,
    image:                   u8[>..] = [],

    // Rich structured arrays (spans point into `pool`)
    pool:                    u8[>..] = [],
    images:                  ImageItem[>..] = [],
    embeds:                  EmbedItem[>..] = [],
    code_blocks:             CodeBlockItem[>..] = [],
    equations:               EquationItem[>..] = [],
    footnotes:               FootnoteItem[>..] = [],
    charts:                  ChartItem[>..] = [],
    chart_spans:             Span[>..] = [],
    meta_tags:               MetaTagItem[>..] = [],
    schema_org_json:         Span[>..] = [],
}

fn result_reset(r: ExtractionResult&) {
    r.ok = false;
    r.err_code = ERR_NONE;
    r.err_message.clear();
    r.is_article = false;
    r.is_article_confidence = 0.0;
    r.has_title = false;
    r.title.clear();
    r.title_confidence = 0.0;
    r.authors.clear();
    r.author_confidences.clear();
    r.byline_confidence = 0.0;
    r.has_author_presence = false;
    r.author_presence = 0.0;
    r.has_published_at = false;
    r.published_at.clear();
    r.has_published_at_raw = false;
    r.published_at_raw.clear();
    r.published_at_confidence = 0.0;
    r.has_body_text = false;
    r.want_text = true;
    r.body_text.clear();
    r.body_confidence = 0.0;
    r.body_block_ids.clear();

    r.is_rich = false;
    r.has_markdown = false;
    r.markdown.clear();
    r.has_html = false;
    r.html.clear();
    r.author_str.clear();
    r.published_str.clear();
    r.site.clear();
    r.domain.clear();
    r.description.clear();
    r.language.clear();
    r.favicon.clear();
    r.word_count = 0;
    r.parse_time_ms = 0.0;
    r.extractor_type = EXTRACTOR_DOCUMENT;
    r.has_image = false;
    r.image.clear();

    r.pool.clear();
    r.images.clear();
    r.embeds.clear();
    r.code_blocks.clear();
    r.equations.clear();
    r.footnotes.clear();
    r.charts.clear();
    r.chart_spans.clear();
    r.meta_tags.clear();
    r.schema_org_json.clear();
}

fn extractor_type_name(kind: i32) -> const u8[:] {
    if kind == EXTRACTOR_ARTICLE { return "article"; }
    if kind == EXTRACTOR_DISCUSSION { return "discussion"; }
    if kind == EXTRACTOR_EMAIL { return "email"; }
    return "document";
}

fn error_code_name(code: i32) -> const u8[:] {
    if code == ERR_INVALID_INPUT { return "invalidInput"; }
    if code == ERR_EMPTY_INPUT { return "emptyInput"; }
    if code == ERR_INPUT_TOO_LARGE { return "inputTooLarge"; }
    if code == ERR_PARSE_ERROR { return "parseError"; }
    if code == ERR_INVALID_OPTIONS { return "invalidOptions"; }
    return "ok";
}

// Flat batch item summary (references pool in BatchResult).
struct BatchSummary {
    ok:                      bool = false,
    err_code:                i32  = ERR_NONE,
    err_message:             Span = Span { .. },
    is_article:              bool = false,
    is_article_confidence:   f64  = 0.0,
    has_title:               bool = false,
    title:                   Span = Span { .. },
    title_confidence:        f64  = 0.0,
    authors_start:           i64  = 0,
    authors_len:             i64  = 0,
    has_published_at:        bool = false,
    published_at:            Span = Span { .. },
    has_body_text:           bool = false,
    body_text:               Span = Span { .. },
    has_markdown:            bool = false,
    markdown:                Span = Span { .. },
    has_html:                bool = false,
    html:                    Span = Span { .. },
}

root struct BatchResult {
    pool:    u8[>..] = [],
    authors: Span[>..] = [],
    items:   BatchSummary[>..] = [],
}
