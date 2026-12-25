// Rich document extraction test suite — direct port of Webxtract's `document.test.js`.
import std;
import kxtract from "..";

fn test_short_page_best_effort() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html = "<main><p>A very small update.</p></main>";

    assert(kxtract::extract_with(ex, html, kxtract::options_text(), res));
    assert(!res.is_article);
    assert(!res.has_body_text);

    assert(kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/post/"), res));
    assert(!res.is_article);
    assert(res.has_body_text && res.body_text[..] == "A very small update.");
    assert(res.has_markdown && res.markdown[..] == "A very small update.");
}

fn test_images_embeds_and_safe_links() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html = "<head><meta property=\"og:image\" content=\"/lead.jpg\"></head><body><article><figure><picture><source srcset=\"small.webp 1x, large.webp 2x\"><img alt=\"A plot\" src=\"data:image/gif;base64,xxxx\"></picture><figcaption>Week 2</figcaption></figure><p><a href=\"../data\">Data</a> and <a href=\"javascript:alert(1)\">an invalid link</a></p><img data-src=\"javascript:x\" src=\"/safe.jpg\"><img src=\"data:text/html,broken\"><iframe src=\"https://www.youtube.com/embed/abc123\"></iframe><script>throw Error(\"never\")</script></article></body>";

    assert(kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/post/"), res));
    assert(res.has_image && res.image[..] == "https://example.org/lead.jpg");
    assert(res.images.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.images[0].src) == "https://example.org/post/large.webp");
    assert(kxtract::pool_get(res.pool[..], res.images[0].alt) == "A plot");
    assert(kxtract::pool_get(res.pool[..], res.images[1].src) == "https://example.org/safe.jpg");
    assert(res.embeds.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.embeds[0].src) == "https://www.youtube.com/watch?v=abc123");
    assert(kxtract::contains_bytes(res.markdown[..], "![A plot](https://example.org/post/large.webp)"));
    assert(kxtract::contains_bytes(res.markdown[..], "[Data](https://example.org/data)"));
    assert(kxtract::contains_bytes(res.body_text[..], "Week 2"));
    assert(!kxtract::contains_bytes(res.markdown[..], "javascript:"));
    assert(!kxtract::contains_bytes(res.markdown[..], "never"));
}

fn test_code_blocks_preserve_source_and_fences() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html = "<article><pre><code class=\"language-ts\"><span class=\"lineno\">8</span>if (x &lt; 3) {<br>    log(\"```\")<br>}</code></pre><pre>first\n\n\nlast</pre><p>Try <code>log(x)</code>.</p></article>";

    assert(kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/post/"), res));
    assert(res.code_blocks.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.code_blocks[0].language) == "ts");
    assert(kxtract::pool_get(res.pool[..], res.code_blocks[0].code) == "if (x < 3) {\n    log(\"```\")\n}");
    assert(kxtract::pool_get(res.pool[..], res.code_blocks[1].language) == "");
    assert(kxtract::pool_get(res.pool[..], res.code_blocks[1].code) == "first\n\n\nlast");
    assert(kxtract::starts_with(res.markdown[..], "````ts\n"));
    assert(kxtract::contains_bytes(res.markdown[..], "first\n\n\nlast"));
    assert(kxtract::contains_bytes(res.markdown[..], "`log(x)`"));
}

fn test_equations_tex_and_mathml_fallback() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html = "<article><p>At $x=2$ it costs $10.</p><math display=\"block\"><semantics><mi>z</mi><annotation encoding=\"application/x-tex\">z=x^2</annotation></semantics></math><p><math><mfrac><mi>a</mi><mi>b</mi></mfrac></math></p><script type=\"math/tex\">y_0</script><pre>$not_math</pre></article>";

    assert(kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/post/"), res));
    assert(res.equations.len == 4);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "x=2" && !res.equations[0].display);
    assert(kxtract::pool_get(res.pool[..], res.equations[1].latex) == "z=x^2" && res.equations[1].display);
    assert(kxtract::pool_get(res.pool[..], res.equations[2].latex) == "\\frac{a}{b}" && !res.equations[2].display);
    assert(kxtract::pool_get(res.pool[..], res.equations[3].latex) == "y_0" && !res.equations[3].display);
    assert(kxtract::contains_bytes(res.markdown[..], "$$\nz=x^2\n$$"));

    // Do not emit literal HTML tags inside math delimiters
    assert(kxtract::extract_with(ex, "<p><math alttext=\"&lt;div&gt;\"></math></p>", kxtract::options_all("https://example.org/post/"), res));
    assert(res.equations.len == 1 && kxtract::pool_get(res.pool[..], res.equations[0].latex) == "<div>");
    assert(kxtract::starts_with(res.markdown[..], "```"));
}

fn test_hidden_footnote_dedup_and_tables_lists() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html1 = "<article><p>One<sup><a href=\"#fn:alpha\">1</a></sup> and two<sup><a href=\"#fn:alpha\">1</a></sup>.</p></article><aside hidden><ol><li id=\"fn:alpha\">Read <a href=\"/ref\">this</a>.</li><li>Do not show.</li></ol></aside>";
    assert(kxtract::extract_with(ex, html1, kxtract::options_all("https://example.org/post/"), res));
    assert(res.footnotes.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.footnotes[0].text) == "Read this.");
    assert(!kxtract::contains_bytes(res.markdown[..], "Do not show"));

    let html2 = "<article><table><tr><th>Item</th><th>Cost</th></tr><tr><td>Tea</td><td>5</td></tr></table><ul><li>Mint</li><li>Jasmine</li></ul></article>";
    assert(kxtract::extract_with(ex, html2, kxtract::options_all("https://example.org/post/"), res));
    assert(kxtract::contains_bytes(res.markdown[..], "| Tea | 5 |"));
    assert(kxtract::contains_bytes(res.markdown[..], "- Mint"));
    assert(kxtract::contains_bytes(res.markdown[..], "- Jasmine"));
}

fn test_document_metadata_and_sanitized_html() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let html1 = "<html lang=\"en_GB\"><head><link rel=\"icon\" href=\"icon.png\"><meta name=\"description\" content=\"Article &amp; notes\"><meta property=\"og:site_name\" content=\"The Lab\"><script type=\"application/ld+json\">{\"@graph\":[{\"@type\":\"WebSite\",\"name\":\"Publisher\"},{\"@type\":\"Article\",\"datePublished\":\"2025-08-04\",\"author\":{\"name\":\"Kit Hill\"},\"image\":{\"url\":\"/cover.png\"}}]}</script></head><body><article><p>We measured three samples.</p></article></body></html>";
    assert(kxtract::extract_with(ex, html1, kxtract::options_all("https://example.org/post/"), res));
    assert(res.author_str[..] == "Kit Hill");
    assert(res.published_str[..] == "2025-08-04");
    assert(res.description[..] == "Article & notes");
    assert(res.domain[..] == "example.org");
    assert(res.favicon[..] == "https://example.org/post/icon.png");
    assert(res.image[..] == "https://example.org/cover.png");
    assert(res.site[..] == "The Lab");
    assert(res.language[..] == "en-GB");
    assert(res.word_count == 4);
    assert(res.schema_org_json.len == 2);
    assert(res.meta_tags.len == 2);
    assert(res.extractor_type == kxtract::EXTRACTOR_DOCUMENT);

    // XSS safety in cleaned HTML
    let html2 = "<article><p onclick=\"oops()\">Test <a href=\"javascript:alert(1)\">text</a> &lt;script&gt;</p><img alt='&quot; onerror=&quot;bad' src=\"/ok\" onerror=\"oops()\"><img src=\"data:text/html,bad\"><iframe src=\"https://www.youtube.com/embed/demo\"></iframe><script>oops()</script></article>";
    assert(kxtract::extract_with(ex, html2, kxtract::options_all("https://example.org/post/"), res));
    assert(!kxtract::contains_icase(res.html[..], "<script"));
    assert(!kxtract::contains_icase(res.html[..], "<iframe"));
    assert(!kxtract::contains_icase(res.html[..], "javascript:"));
    assert(!kxtract::contains_icase(res.html[..], "oops()"));
    assert(kxtract::contains_bytes(res.html[..], "alt=\"&quot; onerror=&quot;bad\""));
    assert(kxtract::contains_bytes(res.html[..], "https://www.youtube.com/watch?v=demo"));
    assert(kxtract::contains_bytes(res.html[..], "&lt;script&gt;"));

    // Modified-only homepage does not claim publication date
    let mod_only = "<head><meta property=\"article:modified_time\" content=\"2025-07-14T12:00:00Z\"></head><body><main><h1>Notebook</h1><p>Index of recent work and archived essays.</p></main></body>";
    assert(kxtract::extract_with(ex, mod_only, kxtract::options_all("https://example.org/post/"), res));
    assert(!res.has_published_at);
    assert(res.published_str.len == 0);
}
