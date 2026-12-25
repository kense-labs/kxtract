// Native pure-K port of Webxtract's `document-fidelity.test.js` (14 test cases).
import std;
import kxtract from "..";

fn read_story(ex: kxtract::Extractor&, html: const u8[:], res: kxtract::ExtractionResult&) {
    assert(kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/story"), res));
}

fn test_fidelity_charts_and_comparison_tables() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 1. Explicit chart labels across panels
    read_story(ex, "<main><div role=\"tabpanel\"><figure><svg role=\"img\" aria-label=\"April\"><text class=\"axisLabel\">Cost</text><g role=\"img\" aria-label=\"Alpha: $3.50\"><circle cx=\"4\" cy=\"9\" /></g><g role=\"graphics-symbol\" aria-label=\"Beta: 42\"></g><g aria-hidden=\"true\" role=\"img\" aria-label=\"Ghost: 88\"></g></svg><ul aria-label=\"Series\"><li>Alpha</li><li>Beta</li></ul></figure></div><div role=\"tabpanel\" hidden>Hidden copy<figure><svg role=\"img\" aria-label=\"May\"><text class=\"axisLabel\">Cost</text><g role=\"img\" aria-label=\"Alpha: $4.25\"><circle cx=\"4\" cy=\"9\" /></g></svg></figure></div><aside><figure><svg role=\"img\" aria-label=\"June\"><g role=\"img\" aria-label=\"Alpha: $5\"></g></svg></figure></aside></main>", res);
    assert(res.charts.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.charts[0].title) == "April");
    assert(kxtract::pool_get(res.pool[..], res.charts[1].title) == "May");
    assert(res.charts[0].points_len == 2);
    assert(kxtract::pool_get(res.pool[..], res.chart_spans[res.charts[0].points_start]) == "Alpha: $3.50");
    assert(kxtract::contains_bytes(res.html[..], "Alpha: $3.50"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Ghost"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Hidden copy"));

    // 2. Named offers behind connected tabs
    read_story(ex, "<main><div role=\"tablist\"><button role=\"tab\" aria-controls=\"other\">Other</button></div><div role=\"tabpanel\">Overview</div><div id=\"other\" role=\"tabpanel\" inert aria-hidden=\"true\">Irrelevant controls<table class=\"hidden md:table\" aria-label=\"Compute\"><tr><th scope=\"col\">Plan</th><th>Cost</th></tr><tr itemtype=\"https://schema.org/Offer\"><td>Rate</td><td>$5</td></tr></table><table class=\"hidden md:table\" aria-label=\"Compute\"><tr><th scope=\"col\">Plan</th><th>Cost</th></tr><tr itemtype=\"https://schema.org/Offer\"><td>Rate</td><td>$5</td></tr></table><table class=\"hidden md:table\" aria-label=\"Storage\"><tr><th scope=\"col\">Plan</th><th>Cost</th></tr><tr itemtype=\"https://schema.org/Offer\"><td>Rate</td><td>$3</td></tr></table><div hidden><table class=\"hidden md:table\" aria-label=\"Hidden\"><tr><th scope=\"col\">Plan</th><th>Cost</th></tr><tr itemtype=\"https://schema.org/Offer\"><td>Rate</td><td>$4</td></tr></table></div></div><div role=\"tabpanel\" hidden><table class=\"hidden md:table\" aria-label=\"Orphan\"><tr><th scope=\"col\">Plan</th><th>Cost</th></tr><tr itemtype=\"https://schema.org/Offer\"><td>Rate</td><td>$6</td></tr></table></div></main>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "Compute"));
    assert(kxtract::contains_bytes(res.markdown[..], "Storage"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Orphan"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Hidden"));
    assert(kxtract::contains_bytes(res.html[..], "<th scope=\"col\">"));
}

fn test_fidelity_footnotes_figures_sr_status_and_diagrams() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 3. Reciprocal footnote links vs external links
    read_story(ex, "<p>Fact<a class=\"footnote-anchor\" id=\"ref1\" href=\"https://example.org/story#footnote-1\">1</a>. <a href=\"https://elsewhere.example/#footnote-1\">Source</a></p><div class=\"footnote\"><a id=\"footnote-1\" href=\"https://example.org/story#ref1\">1</a><div class=\"footnote-content\"><p>Evidence</p></div></div>", res);
    assert(res.footnotes.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.footnotes[0].text) == "Evidence");
    assert(kxtract::contains_bytes(res.markdown[..], "Fact[^1]"));
    assert(kxtract::contains_bytes(res.markdown[..], "[Source](https://elsewhere.example"));

    // 4. Numbered note continuations
    read_story(ex, "<p>Statement<span class=\"fn\"><a href=\"#testnote01\">1</a></span>.</p><div class=\"notes\"><p id=\"testnote01\">1. A citation</p><p>Second paragraph</p></div><p>Normal text</p>", res);
    assert(res.footnotes.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.footnotes[0].text) == "A citation\n\nSecond paragraph");

    // 5. Duplicate hero figures & noscript fallbacks
    read_story(ex, "<article><figure><noscript><img src=\"/p.jpg\" alt=\"View\"></noscript><figcaption>View, by Alex</figcaption></figure><figure><noscript><img src=\"/p.jpg\" alt=\"View\"></noscript><figcaption>View, by Alex</figcaption></figure><figure><noscript><img src=\"/p.jpg\" alt=\"View\"></noscript><figcaption>Alternate credit</figcaption></figure></article>", res);
    assert(res.images.len == 2);
    assert(kxtract::contains_bytes(res.markdown[..], "Alternate credit"));
    assert(!kxtract::contains_bytes(res.markdown[..], "\nView\n"));

    // 8. Accessible table status replaces paired decorative symbol
    read_story(ex, "<table><tr><th>Feature</th><th>Plan</th></tr><tr><td>Storage</td><td><span><span class=\"sr-only\">Not included</span><span aria-hidden=\"true\">&#8212;</span></span></td></tr><tr><td>Export</td><td><span class=\"visually-hidden\">Included</span><span aria-hidden=\"true\">&#10003;</span></td></tr><tr><td>Seats</td><td><span class=\"sr-only\">Maximum</span>42</td></tr><tr><td>Logs</td><td><span class=\"sr-only\">Hidden</span>-</td></tr></table>", res);
    assert(kxtract::contains_bytes(res.html[..], "<td>Not included</td>"));
    assert(kxtract::contains_bytes(res.html[..], "<td>Included</td>"));
    assert(kxtract::contains_bytes(res.html[..], "<td>42</td>"));
    assert(kxtract::contains_bytes(res.html[..], "<td>-</td>"));
    assert(!kxtract::contains_bytes(res.body_text[..], "Maximum"));

    // 9. Static diagrams utility colors & typography
    read_story(ex, "<div role=\"img\" aria-label=\"Two traces\"><svg aria-hidden=\"true\" viewBox=\"0 0 50 40\"><circle fill=\"var(--background-color-panel)\" stroke=\"var(--color-blue-500)\" r=\"3\" /><line class=\"stroke-indigo-600\" x2=\"32\"/><path d=\"M0 0 L5 5\" stroke=\"light-dark(var(--color-red-400), var(--color-red-600))\"/><text class=\"fill-cyan-500 font-bold text-[12px]\" style=\"color: red\">Data</text><text fill=\"var(--unknown)\" class=\"fill-green-500\">More</text><circle class=\"fill-none stroke-none\" r=\"3\"/></svg></div>", res);
    assert(kxtract::contains_bytes(res.html[..], "fill=\"Canvas\" stroke=\"#3b82f6\""));
    assert(kxtract::contains_bytes(res.html[..], "stroke=\"#4f46e5\""));
    assert(kxtract::contains_bytes(res.html[..], "stroke=\"#f87171\""));
    assert(kxtract::contains_bytes(res.html[..], "font-size:12px;font-weight:700"));
    assert(kxtract::contains_bytes(res.html[..], "role=\"img\" aria-label=\"Two traces\""));
    assert(!kxtract::contains_bytes(res.html[..], "aria-hidden"));
}

fn test_fidelity_mathml_and_threads() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 6. Matrix vmatrix + ellipses + surrounding prose
    read_story(ex, "<p><math><mrow><mo>|</mo><mtable><mtr><mtd><mi>x</mi></mtd><mtd><mo>\xE2\x80\xA6</mo></mtd></mtr></mtable><mo>|</mo></mrow></math>is a determinant.</p>", res);
    assert(res.equations.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "\\begin{vmatrix} x & \\ldots \\end{vmatrix}");
    assert(kxtract::contains_bytes(res.markdown[..], "$ is a determinant"));

    // 7. twitterArticleReadView long-form post
    read_story(ex, "<main>Conversation<div data-testid=\"twitterArticleReadView\"><div data-testid=\"tweetPhoto\"><img alt=\"Header\" src=\"/hero.jpg\"></div><div data-testid=\"twitterArticleRichTextView\"><p>First paragraph.</p><div data-testid=\"markdown-code-block\">js<pre><code class=\"language-js\">let a = 1;</code></pre></div></div></div></main>", res);
    assert(!kxtract::contains_bytes(res.markdown[..], "Conversation"));
    assert(res.images.len == 1 && kxtract::pool_get(res.pool[..], res.images[0].alt) == "Header");
    assert(res.code_blocks.len == 1 && kxtract::pool_get(res.pool[..], res.code_blocks[0].code) == "let a = 1;");

    // 10. Empty MathML positional operands
    read_story(ex, "<p><math><msubsup><mi>x</mi> <mrow></mrow>\n<mn>2</mn></msubsup></math></p><p><math><msubsup><mi>t</mi><mi>i</mi><mrow/></msubsup></math></p><p><math><mfrac><mrow></mrow><mi>b</mi></mfrac></math></p><p><math><mtable><mtr><mtd></mtd><mtd><mi>z</mi></mtd></mtr>\n<mtr><mtd><mi>b</mi></mtd><mtd></mtd></mtr></mtable></math></p>", res);
    assert(res.equations.len == 4);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "x^{2}");
    assert(kxtract::pool_get(res.pool[..], res.equations[1].latex) == "t_{i}");
    assert(kxtract::pool_get(res.pool[..], res.equations[2].latex) == "\\frac{}{b}");
    assert(kxtract::pool_get(res.pool[..], res.equations[3].latex) == "\\begin{aligned} & z \\\\ b & \\end{aligned}");

    // 11. MathML fences
    read_story(ex, "<p><math><mfenced><mi>a</mi> <mi>b</mi></mfenced></math></p><p><math><mfenced open=\"[\" close=\")\" separators=\"; ,\"><mi>x</mi> <mi>y</mi><mi>z</mi><mn>4</mn></mfenced></math></p><p><math><mfenced open=\"{\" close=\"\" separators=\"\"><mi>x</mi><mo>+</mo><mi>y</mi></mfenced></math></p><p><math><mfenced open=\"|\" close=\"|\"><mi>t</mi></mfenced></math></p>", res);
    assert(res.equations.len == 4);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "\\left(a, b\\right)");
    assert(kxtract::pool_get(res.pool[..], res.equations[1].latex) == "\\left[x; y, z, 4\\right)");
    assert(kxtract::pool_get(res.pool[..], res.equations[2].latex) == "\\left\\{x + y\\right.");
    assert(kxtract::pool_get(res.pool[..], res.equations[3].latex) == "\\left|t\\right|");

    // 12. Adjacent ltx_equationgroup display equations
    read_story(ex, "<table class=\"ltx_equationgroup\"><tr><td><math><mi>a</mi></math></td><td><math><mi>b</mi></math></td></tr></table>", res);
    assert(res.equations.len == 2);
    assert(res.markdown[..] == "$$\na\n$$\n \n$$\nb\n$$");

    // 13 & 14. Thread identity, quote dedup, and timestamp distinction
    read_story(ex, "<article><div data-testid=\"User-Name\"><a href=\"/m\">Mina</a></div><time datetime=\"2026-06-22T12:01:00Z\"></time><div data-testid=\"tweetText\">Thanks</div></article><article><div data-testid=\"User-Name\"><a href=\"/m\">Mina</a></div><time datetime=\"2026-06-22T12:01:00Z\"></time><div data-testid=\"tweetText\">Thanks</div></article><article><div data-testid=\"User-Name\"><a href=\"/m\">Mina</a></div><time datetime=\"2026-06-22T13:02:00Z\"></time><div data-testid=\"tweetText\">Thanks</div></article>", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    let p1 = kxtract::find_bytes(res.markdown[..], "Thanks", 0);
    let p2 = kxtract::find_bytes(res.markdown[..], "Thanks", p1 + 1);
    let p3 = kxtract::find_bytes(res.markdown[..], "Thanks", p2 + 1);
    assert(p1 >= 0 && p2 > p1 && p3 < 0);
}
