// Native pure-K port of Webxtract's `document-cleanup.test.js` (14 test cases).
import std;
import kxtract from "..";

fn count_occ(hay: const u8[:], needle: const u8[:]) -> i64 {
    var cnt: i64 = 0;
    var p: i64 = 0;
    while p < hay.len {
        let hit = kxtract::find_bytes(hay, needle, p);
        if hit < 0 { break; }
        cnt += 1;
        p = hit + needle.len;
    }
    return cnt;
}

fn read_art(ex: kxtract::Extractor&, body: const u8[:], res: kxtract::ExtractionResult&) {
    var html: u8[>..] = [];
    html.append("<article>");
    html.append(body);
    html.append("</article>");
    assert(kxtract::extract_with(ex, html[..], kxtract::options_all("https://example.org/news"), res));
}

fn test_cleanup_tables_and_aria_grids() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 1. Redundant presentation labels
    read_art(ex, "<table><thead><tr><th>Part</th><th>Cost</th></tr></thead><tbody><tr aria-hidden=\"true\"><th>Sensor</th><td></td></tr><tr><th scope=\"row\">Sensor</th><td>37</td></tr><tr><th scope=\"row\">Sensor</th><td>37</td></tr><tr><th>Sensor</th><td></td></tr><tr><td></td><td></td></tr><tr aria-hidden=\"true\"><th>Separate</th><td>55</td></tr><tr hidden><td>Ghost</td></tr></tbody></table>", res);
    assert(count_occ(res.body_text[..], "Sensor") == 3);
    assert(count_occ(res.markdown[..], "Sensor") == 3);
    assert(count_occ(res.html[..], "Sensor") == 3);
    assert(kxtract::contains_bytes(res.html[..], "Separate"));
    assert(!kxtract::contains_bytes(res.html[..], "Ghost"));

    // 2. Semantic table headers/caption/spans/footnotes/br
    read_art(ex, "<table><caption>Annual <em>costs</em></caption><thead><tr><th scope=\"col\">Type</th><th colspan=\"2\" scope=\"colgroup\">Price</th></tr></thead><tbody><tr><th scope=\"rowgroup\" rowspan=\"2\">Fruit</th><td>Tea | milk<br>per m<sup>2</sup></td><td>A<sup><a href=\"#fn1\">1</a></sup></td></tr><tr><td>3</td><td>5</td></tr></tbody><tfoot><tr><td colspan=\"3\">Total</td></tr></tfoot></table><aside hidden><ol><li id=\"fn1\">Before tax</li></ol></aside>", res);
    assert(kxtract::contains_bytes(res.html[..], "<caption>Annual <em>costs</em></caption>"));
    assert(kxtract::contains_bytes(res.html[..], "scope=\"colgroup\" colspan=\"2\""));
    assert(kxtract::contains_bytes(res.html[..], "scope=\"rowgroup\" rowspan=\"2\""));
    assert(kxtract::contains_bytes(res.html[..], "<tfoot><tr><td colspan=\"3\">Total</td></tr></tfoot>"));
    assert(kxtract::contains_bytes(res.html[..], "<sup><a href=\"#fn-1\">1</a></sup>"));
    assert(kxtract::contains_bytes(res.html[..], "<li id=\"fn-1\">"));
    assert(kxtract::contains_bytes(res.markdown[..], "| Fruit | Tea \\| milk<br>per m<sup>2</sup> | A[^1] |"));
    assert(kxtract::contains_bytes(res.markdown[..], "|  | 3 | 5 |"));

    // 3. ARIA role=table & CSS pricing-grid without reclassifying cards
    read_art(ex, "<div role=\"table\"><div role=\"row\"><div role=\"columnheader\">Tier</div><div role=\"columnheader\">Cost</div></div><div role=\"rowgroup\"><div role=\"row\"><div role=\"rowheader\"><p>Pro</p></div><div role=\"cell\"><strong>$7</strong></div></div></div></div><div class=\"pricing-grid\"><div class=\"header-row\"><div class=\"cell\">Plan</div><div class=\"cell\">Price</div></div><div class=\"row\"><div class=\"cell\">Basic</div><div class=\"cell\">$3</div></div></div><div class=\"grid\"><div>Keep</div><div>Cards</div></div>", res);
    assert(count_occ(res.html[..], "<table>") == 2);
    assert(kxtract::contains_bytes(res.html[..], "<th scope=\"row\">Pro</th><td><strong>$7"));
    assert(kxtract::contains_bytes(res.markdown[..], "| Basic | $3 |"));
    assert(kxtract::contains_bytes(res.html[..], "Cards"));
    assert(!kxtract::contains_bytes(res.html[..], "wx-block"));
}

fn test_cleanup_tabs_qualifiers_charts_and_recommendations() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 4. Active quote and credit survive tabs without logos or carousel furniture
    read_art(ex, "<section class=\"carousel\"><div><div role=\"tablist\"><span role=\"tab\">Tab A</span><span role=\"tab\">Tab B</span></div><p aria-hidden=\"true\">01/05</p><div aria-hidden=\"true\"><span>Tab A</span><span>Tab B</span></div></div><div class=\"carousel-controls\">Next</div><div role=\"tabpanel\" aria-label=\"Studio\"><div><img src=\"/brand.svg\" alt=\"Studio logo\"><blockquote><p>We read every sentence.</p></blockquote><figcaption><p>Jo Park</p><p>Engineer</p></figcaption></div><figure><img src=\"/diagram.svg\" width=\"22\" height=\"20\" alt=\"System diagram\"><figcaption>Flow chart</figcaption></figure></div><div role=\"tabpanel\" aria-hidden=\"true\"><p>Inactive</p></div><div role=\"tabpanel\" hidden><p>Hidden tab</p></div></section><figure><img src=\"/logo.svg\" alt=\"Historical logo\"><figcaption>Design history</figcaption></figure>", res);
    assert(!kxtract::contains_bytes(res.markdown[..], "Tab A"));
    assert(!kxtract::contains_bytes(res.markdown[..], "01/05"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Inactive"));
    assert(kxtract::contains_bytes(res.markdown[..], "Engineer, Studio"));
    assert(res.images.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.images[0].alt) == "System diagram");
    assert(kxtract::pool_get(res.pool[..], res.images[1].alt) == "Historical logo");

    // 5. Qualifiers, categories, and italic superscript spacing
    read_art(ex, "<p><em>x</em><sup><em>y</em></sup>, re<strong>build</strong>ing, x<sup>2</sup> and <code>i++</code>.</p><table><tr><th>Test</th><th>Result</th></tr><tr><th><span class=\"category\">Search</span><span class=\"benchmark\"><em>Find</em></span></th><td><span>77%</span><span class=\"qualifier\">with tools</span></td></tr></table>", res);
    assert(kxtract::contains_bytes(res.html[..], "<sup><em>y</em></sup>"));
    assert(kxtract::contains_bytes(res.body_text[..], "Search \xE2\x80\x94 Find"));
    assert(kxtract::contains_bytes(res.body_text[..], "77% with tools"));
    assert(kxtract::contains_bytes(res.html[..], "<sup>2</sup>"));
    assert(!kxtract::contains_bytes(res.html[..], "*"));

    // 6. Chart axis labels without tick streams
    read_art(ex, "<figure><figcaption><span class=\"title\">Power</span><span class=\"subtitle\">Daily</span></figcaption><svg role=\"img\" aria-label=\"Power\"><desc>Consumption fell.</desc><text class=\"tick\">0</text><text class=\"tick\">50</text><text class=\"tick\">100</text><text class=\"axis-label\">Days</text><text class=\"axisLabel\">Watts</text></svg></figure>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "Power \xE2\x80\x94 Daily"));
    assert(kxtract::contains_bytes(res.markdown[..], "Consumption fell"));
    assert(kxtract::contains_bytes(res.markdown[..], "Days / Watts"));
    assert(!kxtract::contains_bytes(res.markdown[..], "0 50 100"));

    // 7. Recommendations removed & linked figure keeps link + caption
    read_art(ex, "<p>Opening.</p><aside><span>You may like</span><a href=\"/other\">Another story</a></aside><aside>Authored aside.</aside><a href=\"/large\"><figure><img src=\"/small.jpg\" alt=\"Photo\"><figcaption>Credit: TJ</figcaption></figure></a><p>Ending.</p>", res);
    assert(!kxtract::contains_bytes(res.html[..], "Another story"));
    assert(kxtract::contains_bytes(res.html[..], "Authored aside"));
    assert(kxtract::contains_bytes(res.html[..], "Credit: TJ"));
    assert(kxtract::contains_bytes(res.html[..], "<a href=\"https://example.org/large\"><img "));
}

fn test_cleanup_ssr_sanitization_diagrams_citations_mathjax_icons() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 8. Streamed SSR + hidden tabpanel coexist
    read_art(ex, "<p>Start</p><template id=\"B:1\"></template><p>Last</p><div hidden id=\"S:1\"><p>Middle</p></div><script>$RC(\"B:1\",\"S:1\")</script><div role=\"tabpanel\" hidden><h1>Ignore</h1><p>Unused content</p></div>", res);
    assert(kxtract::contains_bytes(res.body_text[..], "Start"));
    assert(kxtract::contains_bytes(res.body_text[..], "Middle"));
    assert(kxtract::contains_bytes(res.body_text[..], "Last"));
    assert(!kxtract::contains_bytes(res.html[..], "Unused"));

    // 9. Malicious table spans and marker text sanitized
    read_art(ex, "<table><tr><th scope='evil' colspan='999999999'>Header</th><th>X</th></tr><tr><td onclick=\"alert(1)\"><a href=\"javascript:bad\">Safe</a></td><td>&lt;!--wx-block-0--&gt;</td></tr></table>", res);
    assert(!kxtract::contains_bytes(res.html[..], "javascript:"));
    assert(!kxtract::contains_bytes(res.html[..], "onclick"));
    assert(!kxtract::contains_bytes(res.html[..], "scope="));
    assert(!kxtract::contains_bytes(res.html[..], "colspan="));
    assert(kxtract::contains_bytes(res.html[..], "Safe"));

    // 10. Hidden desktop table retains disclosure buttons and symbol labels
    read_art(ex, "<div class=\"hidden md:block\"><table><thead><tr><th>Plan</th><th>Access</th></tr></thead><tbody><tr><th><button aria-expanded=\"false\">Editor</button><div hidden>Extra</div></th><td><svg aria-label=\"Included\" role=\"graphics-symbol\"><path d=\"M0 0\"/></svg></td></tr></tbody></table></div>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "| Editor | Included |"));
    assert(!kxtract::contains_bytes(res.html[..], "Extra"));

    // 11. Standalone SVG diagrams keep geometry without active content or foreignObject
    read_art(ex, "<figure><svg viewBox=\"0 0 80 100\" onclick=\"bad()\"><circle cx=\"40\" cy=\"50\" r=\"30\" fill=\"url(#external)\"/><text x=\"20\" y=\"50\">Node</text></svg><figcaption>A vertex</figcaption></figure>", res);
    assert(kxtract::contains_bytes(res.html[..], "<svg viewBox=\"0 0 80 100\">"));
    assert(kxtract::contains_bytes(res.html[..], "</circle><text"));
    assert(!kxtract::contains_bytes(res.html[..], "bad()"));
    assert(!kxtract::contains_bytes(res.html[..], "url("));
    read_art(ex, "<svg viewBox=\"0 0 50 40\"><foreignObject><p>Unrelated</p></foreignObject><text>Only text</text></svg>", res);
    assert(!kxtract::contains_bytes(res.html[..], "<svg"));
    assert(!kxtract::contains_bytes(res.html[..], "foreignObject"));

    // 12. Multi-citations resolve in bibliography order
    read_art(ex, "<p>Study <cite class=\"ltx_cite\">[<a class=\"ltx_ref\" href=\"#b\">2</a>, <a class=\"ltx_ref\" href=\"#a\">1</a>]</cite>.</p><section class=\"ltx_bibliography\"><h2>References</h2><ul><li class=\"ltx_bibitem\" id=\"a\">First paper</li><li class=\"ltx_bibitem\" id=\"b\">Next paper</li></ul></section>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "Study [^2] [^1]"));
    assert(res.footnotes.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.footnotes[0].text) == "First paper");
    assert(kxtract::pool_get(res.pool[..], res.footnotes[1].text) == "Next paper");

    // 13. MathJax layout wrappers preserve fraction operands
    read_art(ex, "<p>A <mjx-container><mjx-math><mjx-mfrac><mjx-frac><mjx-num>1</mjx-num><mjx-dbox><mjx-row><mjx-den>n</mjx-den></mjx-row></mjx-dbox></mjx-frac></mjx-mfrac></mjx-math></mjx-container>.</p>", res);
    assert(res.equations.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "\\frac{1}{n}");

    // 14. Reading suggestions & list icons separated from real graphic
    read_art(ex, "<p>Start</p><div class=\"features__item\"><svg width=\"20\" height=\"20\"><desc>Show details</desc></svg><span>Item description</span></div><aside><h4>What to read next</h4><a href=\"/guide\">Promoted guide</a></aside><ul><li><svg width=\"18px\" height=\"18px\"><desc>Open the vendor list</desc></svg><span>Local suppliers</span></li></ul><figure><svg width=\"18\" height=\"18\" role=\"img\"><desc>North arrow</desc></svg></figure>", res);
    assert(!kxtract::contains_bytes(res.markdown[..], "Promoted"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Show details"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Open the vendor list"));
    assert(kxtract::contains_bytes(res.markdown[..], "Local suppliers"));
    assert(kxtract::contains_bytes(res.markdown[..], "North arrow"));
}
