// Tests for long-tail rich rules (TOC filter, Callouts, letters, citation pills, Steam BBCode,
// equation images), recursive Markdown->HTML nesting + GFM pipe-table fallback, and batch buffer reuse.
import std;
import kxtract from "..";

fn run_rich(ex: kxtract::Extractor&, html: const u8[:], url: const u8[:], res: kxtract::ExtractionResult&) {
    let opts = kxtract::options_all(url);
    assert(kxtract::extract_with(ex, html, opts, res));
}

fn test_nested_toc_filter_and_callouts_and_letters() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    var html: u8[>..] = [];
    html.append("<html><head><title>Design Notes</title></head><body><article><h1>Design Notes</h1>");
    html.append("<ul><li><a href=\"#intro\">Intro</a><ul><li><a href=\"#goals\">Goals</a></li><li><a href=\"#scope\">Scope</a></li></ul></li>");
    html.append("<li><a href=\"#results\">Results</a></li><li><a href=\"#refs\">Refs</a></li></ul>");
    html.append("<p>Pure K extraction removes navigation chrome reliably.<span data-testid=\"webpage-citation-pill\"><a href=\"https://ref.example.org/spec\">Spec</a></span></p>");
    html.append("<div class=\"callout\" data-callout=\"warning\" data-callout-fold=\"+\"><div class=\"callout-title\">Watch out</div><p>Check buffer lifetimes carefully.</p></div>");
    html.append("<div class=\"admonition note\"><p>Formal proofs cover every guard.</p></div>");
    html.append("<div class=\"email-meta\"><p>From: Engineering</p></div>");
    html.append("<div class=\"letter-body\"><p>We shipped the pure K release with zero external dependencies.</p></div>");
    html.append("<div class=\"letter-footer\"><p>Best regards, The Team</p></div>");
    html.append("</article></body></html>");

    run_rich(ex, html[..], "https://example.org/notes", res);
    assert(!kxtract::contains_bytes(res.markdown[..], "[Goals](#goals)"));
    assert(kxtract::contains_bytes(res.markdown[..], "[^1]"));
    assert(res.footnotes.len == 1);
    assert(kxtract::contains_bytes(res.markdown[..], "> [!warning]+"));
    assert(kxtract::contains_bytes(res.markdown[..], "Check buffer lifetimes carefully."));
    assert(kxtract::contains_bytes(res.markdown[..], "> [!note]"));
    assert(kxtract::contains_bytes(res.markdown[..], "Formal proofs cover every guard."));
    assert(kxtract::contains_bytes(res.markdown[..], "We shipped the pure K release"));
}

fn test_steam_bbcode_and_equation_images() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    var steam_html: u8[>..] = [];
    steam_html.append("<html><head><title>Patch 2.0</title></head><body><main>");
    steam_html.append("<div data-partnereventstore=\"[{&quot;announcement_body&quot;:{&quot;body&quot;:&quot;Welcome to Patch 2.0![/p]Read the [url=https://example.org/notes]full changelog[/url] and watch:[previewyoutube=dQw4w9WgXcQ;full][/previewyoutube]&quot;}}]\"></div>");
    steam_html.append("</main></body></html>");

    run_rich(ex, steam_html[..], "https://store.steampowered.com/news/app/123", res);
    assert(kxtract::contains_bytes(res.markdown[..], "Welcome to Patch 2.0!"));
    assert(kxtract::contains_bytes(res.markdown[..], "[full changelog](https://example.org/notes)"));
    assert(kxtract::contains_bytes(res.markdown[..], "https://www.youtube.com/watch?v=dQw4w9WgXcQ"));
    assert(res.embeds.len >= 1);

    var eq_html: u8[>..] = [];
    eq_html.append("<html><head><title>Formulas</title></head><body><article><h1>Formulas</h1>");
    eq_html.append("<p>Energy: <img src=\"https://latex.codecogs.com/svg.latex?E%3Dmc%5E2\" alt=\"\"></p>");
    eq_html.append("<p>Euler: <img src=\"https://chart.googleapis.com/chart?cht=tx&amp;chl=e%5E%7Bi%5Cpi%7D%2B1%3D0\" alt=\"\"></p>");
    eq_html.append("<p>Integral: <img src=\"https://example.org/formula/42.png\" alt=\"\\int_0^1 x^2 dx\"></p>");
    eq_html.append("</article></body></html>");

    run_rich(ex, eq_html[..], "https://example.org/math", res);
    assert(res.equations.len == 3);
    assert(kxtract::contains_bytes(res.markdown[..], "$E=mc^2$"));
    assert(kxtract::contains_bytes(res.markdown[..], "$e^{i\\pi}+1=0$"));
    assert(kxtract::contains_bytes(res.markdown[..], "$\\int_0^1 x^2 dx$"));
}

fn test_recursive_nested_html_and_gfm_pipe_table_fallback() {
    var store = kxtract::SemanticStore { .. };
    var notes: kxtract::FootnoteItem[>..] = [];
    var embeds: kxtract::EmbedItem[>..] = [];
    var pool: u8[>..] = [];
    var html_out: u8[>..] = [];

    var md: u8[>..] = [];
    md.append("> Level 1\n> > Level 2\n> > > Level 3\n\n");
    md.append("- Outer\n  - Middle\n    - Inner\n\n");
    md.append("1. First\n  - Sub bullet\n2. Second\n\n");
    md.append("| Lang | Speed |\n| --- | ---: |\n| **K** | `3x` |\n| JS | 1x |");

    kxtract::document_to_html(md[..], notes[..], embeds[..], pool[..], "https://example.org", store, html_out);
    let h = html_out[..];
    assert(kxtract::contains_bytes(h, "<blockquote><p>Level 1</p><blockquote><p>Level 2</p><blockquote><p>Level 3</p></blockquote></blockquote></blockquote>"));
    assert(kxtract::contains_bytes(h, "<ul><li>Outer<ul><li>Middle<ul><li>Inner</li></ul></li></ul></li></ul>"));
    assert(kxtract::contains_bytes(h, "<ol><li>First<ul><li>Sub bullet</li></ul></li><li>Second</li></ol>"));
    assert(kxtract::contains_bytes(h, "<table><thead><tr><th>Lang</th><th>Speed</th></tr></thead><tbody><tr><td><strong>K</strong></td><td><code>3x</code></td></tr><tr><td>JS</td><td>1x</td></tr></tbody></table>"));
}

fn test_batch_scratch_reuse_matches_single_extract() {
    var ex = kxtract::Extractor { .. };
    var doc1: u8[>..] = [];
    doc1.append("<html><head><title>First Article</title><meta name=\"author\" content=\"Alice\"></head>");
    doc1.append("<body><article><h1>First Article</h1><time datetime=\"2025-01-15\">Jan 15, 2025</time>");
    doc1.append("<p>First article body text has plenty of clear prose to verify batch buffer reuse across documents cleanly.</p>");
    doc1.append("<p>Second paragraph ensures the classifier predicts an article with high confidence and stable features.</p>");
    doc1.append("</article></body></html>");
    let doc2 = "<html><head><title>Second Story</title></head><body><main><p>Short note.</p></main></body></html>";
    let doc3 = "not html at all";

    var pool: u8[>..] = [];
    var spans: kxtract::Span[>..] = [];
    spans.push(kxtract::pool_push(pool, doc1[..]));
    spans.push(kxtract::pool_push(pool, doc2));
    spans.push(kxtract::pool_push(pool, doc3));

    let opts = kxtract::options_all("https://example.org/p");
    var batch = kxtract::BatchResult { .. };
    kxtract::extract_many(ex, spans[..], pool[..], opts, batch);
    assert(batch.items.len == 3);
    assert(batch.items[0].ok);
    assert(batch.items[1].ok);
    assert(!batch.items[2].ok);
    assert(batch.items[2].err_code == kxtract::ERR_PARSE_ERROR);

    var single1 = kxtract::ExtractionResult { .. };
    var single2 = kxtract::ExtractionResult { .. };
    assert(kxtract::extract_with(ex, doc1[..], opts, single1));
    assert(kxtract::extract_with(ex, doc2, opts, single2));
    assert(batch.items[0].is_article == single1.is_article);
    assert(kxtract::pool_get(batch.pool[..], batch.items[0].title) == single1.title[..]);
    assert(batch.items[1].is_article == single2.is_article);
    assert(kxtract::pool_get(batch.pool[..], batch.items[1].body_text) == single2.body_text[..]);
}
