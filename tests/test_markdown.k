// Native pure-K port of Webxtract's `document-markdown.test.js` (17 test cases).
import std;
import kxtract from "..";

fn read_md(ex: kxtract::Extractor&, html: const u8[:], res: kxtract::ExtractionResult&, url: const u8[:] = "https://example.org/article") {
    assert(kxtract::extract_with(ex, html, kxtract::options_all(url), res));
}

fn test_markdown_attachments_credit_and_handles() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 1 & 16. Note attachments scoped to selected note, hidden variants ignored
    read_md(ex, "<meta property=\"og:image\" content=\"/social.png\"><section><div class=\"feedCommentBody-sample\"><p>Another much longer recommendation from a different writer.</p></div><div class=\"imageGrid-sample\"><img src=\"/other.png\"></div></section><section class=\"feedPermalinkUnit-sample\"><div class=\"feedCommentBody-sample\"><p>My note</p></div><div class=\"imageGrid-sample\"><div hidden><img src=\"/hidden.jpg\"></div><img alt=\"A\" src=\"/a.png\"><img alt=\"B\" src=\"/b.png\"></div></section>", res);
    assert(res.images.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.images[0].alt) == "A");
    assert(kxtract::pool_get(res.pool[..], res.images[1].alt) == "B");
    assert(!kxtract::contains_bytes(res.html[..], "other.png"));
    assert(!kxtract::contains_bytes(res.html[..], "hidden.jpg"));

    // 2. Redundant credit immediately after h1 omitted
    let header = "<title>Stage lighting</title><meta name=\"author\" content=\"Elena Diaz\"><meta property=\"article:published_time\" content=\"2024-04-29\">";
    let intro = "<p><small>Article by Elena Diaz, Last updated: 29 Apr 2024</small></p>";
    let body = "<p>We added two rows of lights to make the set visible to the audience.</p>";
    var h1: u8[>..] = [];
    h1.append(header); h1.append("<main><h1>Stage lighting</h1>"); h1.append(intro); h1.append(body); h1.append("</main>");
    read_md(ex, h1[..], res);
    assert(!kxtract::contains_bytes(res.markdown[..], "Article by"));

    var h2: u8[>..] = [];
    h2.append(header); h2.append("<main><h1>Stage lighting</h1>"); h2.append(body); h2.append(intro); h2.append("</main>");
    read_md(ex, h2[..], res);
    assert(kxtract::contains_bytes(res.markdown[..], "Article by"));

    // 4 & 17. Quoted cards, readable handles, and code/unrelated profile preservation
    read_md(ex, "<article><div data-testid=\"tweetText\">See <a href=\"/sam\">@sam</a> and <a href=\"https://outside.example/sam\">@sam</a>.</div><div role=\"link\"><article><div data-testid=\"tweetText\">Statement</div><a href=\"/lee/status/12\">Apr 20, 2025</a></article></div></article><article><div data-testid=\"tweetText\">Reply</div><a href=\"/jo/status/51\">Apr 21, 2025</a></article>", res, "https://x.com/kim/status/20");
    assert(kxtract::contains_bytes(res.markdown[..], "See @sam and [@sam](https://outside.example/sam)"));
    assert(kxtract::contains_bytes(res.markdown[..], "\xC2\xB7 2025-04-20\n"));
    assert(kxtract::contains_bytes(res.markdown[..], "[2025-04-21](https://x.com/jo/status/51)"));
    assert(kxtract::contains_bytes(res.html[..], "href=\"https://x.com/lee/status/12\""));

    read_md(ex, "<article><div data-testid=\"tweetText\"><code>[@lee](https://x.com/lee)</code></div></article><article><div data-testid=\"tweetText\"><a href=\"/someone\">@lee</a> is a label.</div></article>", res, "https://x.com/doc/status/400");
    assert(kxtract::contains_bytes(res.markdown[..], "[@lee](https://x.com/lee)"));
    assert(kxtract::contains_bytes(res.markdown[..], "[@lee](https://x.com/someone)"));
}

fn test_markdown_tabs_emphasis_images_embeds_math_and_pdf() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // 5 & 6. Code tab preview (4-col stops in MD, literal tabs in HTML/codeBlocks & tab-sensitive langs)
    read_md(ex, "<ol><li>Try this function.</li></ol><pre><code class=\"language-js\">function first() {\n\treturn 'a\tb';\n}</code></pre>", res);
    assert(kxtract::contains_bytes(res.html[..], "\n\treturn"));
    assert(kxtract::contains_bytes(res.markdown[..], "1. Try this function.\n```js\n"));
    assert(kxtract::contains_bytes(res.markdown[..], "\n    return 'a\tb';"));

    read_md(ex, "<pre><code class=\"language-makefile\">build:\n\techo ready</code></pre>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "build:\n\techo ready"));

    // 7. Nested emphasis boundary after footnote
    read_md(ex, "<p>It <i>can</i><span role=\"doc-noteref\" id=\"fnref1\" class=\"footnote-reference\"><sup><span><a href=\"#fn1\"><span>[1]</span></a></span></sup></span><i><span> still</span></i> work for some<i>one</i>.</p><ol><li id=\"fn1\">Details.</li></ol>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "*can*[^1] *still* work for some*one*."));

    // 8. Empty-alt author portrait excluded from article images
    read_md(ex, "<title>A design notebook</title><meta name=\"author\" content=\"Elena Diaz\"><article><header><div><img src=\"/portrait.jpg\" alt=\"\"><span>Elena Diaz</span><span>Reporter</span></div></header><p>We worked with a local designer to illustrate the tools used in our studio.</p><figure><img src=\"/keep.jpg\" alt=\"\"></figure><div><img src=\"/portrait.jpg\" alt=\"\"><p>Elena writes about tools and design.</p></div></article>", res);
    assert(res.images.len == 1);
    assert(kxtract::pool_get(res.pool[..], res.images[0].src) == "https://example.org/keep.jpg");

    // 9. Skip placeholder images without losing fallback or caption
    read_md(ex, "<figure><img data-src=\"/cleardot.gif\" src=\"/original.png\" alt=\"Depth profile\"><figcaption>Depth by season</figcaption></figure><picture><source srcset=\"/max/40/small.png?q=15 1x\"><img src=\"/curve.png\" alt=\"Curve\"></picture><img src=\"data:image/png;base64,AA\" srcset=\"/larger.png 2x, /smaller.png 1x\" alt=\"Map\">", res);
    assert(res.images.len == 3);
    assert(kxtract::pool_get(res.pool[..], res.images[0].src) == "https://example.org/original.png");
    assert(kxtract::pool_get(res.pool[..], res.images[1].src) == "https://example.org/curve.png");
    assert(kxtract::pool_get(res.pool[..], res.images[2].src) == "https://example.org/larger.png");

    // 10. Vimeo embed keeps query string without iframe/onload
    let vimeo = "https://player.vimeo.com/video/12345?h=abc&title=0";
    read_md(ex, "<p>Watch the interview.</p><iframe src=\"https://player.vimeo.com/video/12345?h=abc&amp;title=0\" allow=\"autoplay\" onload=\"bad()\"></iframe>", res);
    assert(res.embeds.len == 1 && kxtract::pool_get(res.pool[..], res.embeds[0].src) == vimeo);
    assert(kxtract::contains_bytes(res.markdown[..], vimeo));
    assert(!kxtract::contains_bytes(res.html[..], "iframe"));

    // 12 & 13. Single-variable inline math & mtext NBSP vs KaTeX annotation
    read_md(ex, "<p>Length <math><mi>L</mi></math> controls the delay.</p><svg aria-hidden=\"true\" width=\"8\" height=\"8\"></svg>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "Length $L$ controls"));
    read_md(ex, "<p><mjx-container><math><mtext>\n   for&nbsp;\n</mtext><mi>q</mi></math></mjx-container></p><div class=\"katex\"><math><semantics><mi>X</mi><annotation encoding=\"application/x-tex\">\\text{if  true }x</annotation></semantics></math></div>", res);
    assert(res.equations.len == 2);
    assert(kxtract::pool_get(res.pool[..], res.equations[0].latex) == "\\text{for } q");
    assert(kxtract::pool_get(res.pool[..], res.equations[1].latex) == "\\text{if  true }x");

    // 15. Paper PDF link + math without status widget
    read_md(ex, "<main><div role=\"status\" aria-hidden=\"true\">Page loaded in 28ms</div><a href=\"/original.pdf\">Paper</a><p>The result holds for <span class=\"katex\"><math><semantics><annotation encoding=\"application/x-tex\">x&gt;3</annotation></semantics></math></span>.</p></main>", res);
    assert(kxtract::contains_bytes(res.markdown[..], "[Paper](https://example.org/original.pdf)"));
    assert(kxtract::contains_bytes(res.markdown[..], "$x>3$"));
    assert(!kxtract::contains_bytes(res.markdown[..], "Page loaded"));
}
