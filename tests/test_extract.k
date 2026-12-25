// End-to-end article extraction test suite — direct port of Webxtract's `extract.test.js`.
import std;
import kxtract from "..";

fn make_body_paragraphs(out: u8[>..]&) {
    out.clear();
    for i in 0..10 {
        out.append("<p>In experiment ");
        format(out, i);
        out.append(" each worker takes a message off the queue and processes it. We can control the number of jobs in flight by adjusting the number of available workers.</p>");
    }
}

fn make_plain_body(out: u8[>..]&) {
    out.clear();
    for i in 0..10 {
        if i > 0 { out.append("\n\n"); }
        out.append("In experiment ");
        format(out, i);
        out.append(" each worker takes a message off the queue and processes it. We can control the number of jobs in flight by adjusting the number of available workers.");
    }
}

fn test_rejects_invalid_or_empty_inputs() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let opts = kxtract::options_text();

    assert(!kxtract::extract_with(ex, "", opts, res));
    assert(res.err_code == kxtract::ERR_EMPTY_INPUT);

    assert(!kxtract::extract_with(ex, "   \n\t ", opts, res));
    assert(res.err_code == kxtract::ERR_EMPTY_INPUT);

    assert(!kxtract::extract_with(ex, "https://example.com", opts, res));
    assert(res.err_code == kxtract::ERR_PARSE_ERROR);
}

fn test_article_with_and_without_credit() {
    let title = "Using a queue to distribute work across many machines";
    var body: u8[>..] = [];
    make_body_paragraphs(body);

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let opts = kxtract::options_text("https://example.com/blog/distributing-work");

    // 1. With author credit
    var html1: u8[>..] = [];
    html1.append("<html><head><title>"); html1.append(title);
    html1.append("</title><meta name=\"author\" content=\"Tae Kim\"></head><body><article><h1>");
    html1.append(title);
    html1.append("</h1><p class=\"byline\">By <a rel=\"author\">Tae Kim</a></p><time datetime=\"2025-04-10\">April 10, 2025</time>");
    html1.append(body[..]);
    html1.append("</article><footer>Post on LinkedIn</footer></body></html>");

    assert(kxtract::extract_with(ex, html1[..], opts, res));
    assert(res.is_article);
    assert(res.has_title && res.title[..] == title);
    assert(res.has_published_at && res.published_at[..] == "2025-04-10");
    assert(res.authors.len == 1 && kxtract::pool_get(res.pool[..], res.authors[0]) == "Tae Kim");
    assert(res.has_author_presence && res.author_presence >= 0.0 && res.author_presence <= 1.0);
    assert(res.has_body_text && kxtract::contains_bytes(res.body_text[..], "experiment 9"));
    assert(!kxtract::contains_bytes(res.body_text[..], "LinkedIn"));

    // 2. Without author credit
    var html2: u8[>..] = [];
    html2.append("<html><head><title>"); html2.append(title);
    html2.append("</title></head><body><article><h1>"); html2.append(title);
    html2.append("</h1><time datetime=\"2025-04-10\">April 10, 2025</time>");
    html2.append(body[..]);
    html2.append("</article><footer>Post on LinkedIn</footer></body></html>");

    assert(kxtract::extract_with(ex, html2[..], opts, res));
    assert(res.is_article);
    assert(res.has_title && res.title[..] == title);
    assert(res.has_published_at && res.published_at[..] == "2025-04-10");
    assert(res.authors.len == 0);
    assert(kxtract::contains_bytes(res.body_text[..], "experiment 9"));
    assert(!kxtract::contains_bytes(res.body_text[..], "LinkedIn"));
}

fn test_layout_table_paragraphs_and_breaks() {
    let title = "Using a queue to distribute work across many machines";
    var body: u8[>..] = [];
    make_body_paragraphs(body);
    var expected_plain: u8[>..] = [];
    make_plain_body(expected_plain);

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    let opts = kxtract::options_text("https://example.org/essay.html");

    // Paragraphs in one-row layout table
    var html1: u8[>..] = [];
    html1.append("<html><head><title>"); html1.append(title);
    html1.append("</title></head><body><table><tr><td><a href=\"/\">Home</a></td><td><img alt=\"");
    html1.append(title); html1.append("\">"); html1.append(body[..]);
    html1.append("</td></tr></table></body></html>");

    assert(kxtract::extract_with(ex, html1[..], opts, res));
    assert(res.is_article);
    assert(res.has_title && res.title[..] == title);
    assert(res.body_block_ids.len == 10);
    assert(res.body_text[..] == expected_plain[..]);

    // Double-<br> breaks inside <font>
    var br_body: u8[>..] = [];
    br_body.append("<font>September 2026<br><br>");
    for i in 0..10 {
        if i > 0 { br_body.append("<br> \n <br>"); }
        br_body.append("In experiment ");
        format(br_body, i);
        br_body.append(" each worker takes a message off the queue and processes it. We can control the number of jobs in flight by adjusting the number of available workers.");
    }
    br_body.append("</font>");

    var html2: u8[>..] = [];
    html2.append("<html><head><title>"); html2.append(title);
    html2.append("</title></head><body><table><tr><td><a href=\"/\">Home</a></td><td><img alt=\"");
    html2.append(title); html2.append("\">"); html2.append(br_body[..]);
    html2.append("</td></tr></table></body></html>");

    assert(kxtract::extract_with(ex, html2[..], opts, res));
    assert(res.is_article);
    assert(res.has_title && res.title[..] == title);
    assert(res.body_block_ids.len == 10);
    assert(res.body_text[..] == expected_plain[..]);
}

fn test_streamed_ssr_and_named_entities() {
    let title = "Using a queue to distribute work across many machines";
    var body: u8[>..] = [];
    for i in 0..10 {
        body.append("<p>In experiment ");
        format(body, i);
        if i == 2 { body.append(" &copy; &euro;"); }
        body.append(" each worker takes a message off the queue and processes it. We can control the number of jobs in flight by adjusting the number of available workers.</p>");
    }
    var html: u8[>..] = [];
    html.append("<article><h1>"); html.append(title);
    html.append("</h1><template id=\"P:1\"></template></article><div hidden id=\"S:1\">");
    html.append(body[..]);
    html.append("</div><script>$RS(\"S:1\",\"P:1\")</script>");

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    assert(kxtract::extract_with(ex, html[..], kxtract::options_text(), res));
    assert(res.is_article);
    assert(kxtract::contains_bytes(res.body_text[..], "experiment 2 © €"));
    assert(kxtract::contains_bytes(res.body_text[..], "experiment 9"));
}

fn test_japanese_no_spaces_article() {
    let heading = "地域の公園で住民が植樹";
    let para = "東京の公園では今朝から地域の住民が集まり、新しい遊歩道に沿って木を植えました。子どもたちは苗木の育て方を学び、来年の春にも観察を続ける予定です。";
    var html: u8[>..] = [];
    html.append("<html lang=\"ja\"><head><title>"); html.append(heading);
    html.append("</title></head><body><article><h1>"); html.append(heading); html.append("</h1>");
    for i in 1..7 {
        html.append("<p>第"); format(html, i); html.append("回の活動です。"); html.append(para); html.append("</p>");
    }
    html.append("</article></body></html>");

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    assert(kxtract::extract_with(ex, html[..], kxtract::options_text(), res));
    assert(res.is_article);
    assert(kxtract::contains_bytes(res.body_text[..], "第1回の活動です。"));
    assert(kxtract::contains_bytes(res.body_text[..], "第6回の活動です。"));
}

fn test_month_dateline_and_explicit_day_preference() {
    let title = "Using a queue to distribute work across many machines";
    var body: u8[>..] = [];
    make_body_paragraphs(body);

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // Explicit day preferred over month-only
    var html1: u8[>..] = [];
    html1.append("<article><h1>"); html1.append(title);
    html1.append("</h1><time>March 2022</time><p>19 March 2022</p>");
    html1.append(body[..]); html1.append("</article>");
    assert(kxtract::extract_with(ex, html1[..], kxtract::options_text(), res));
    assert(res.has_published_at && res.published_at[..] == "2022-03-19");
    assert(res.has_published_at_raw && res.published_at_raw[..] == "19 March 2022");

    // Archive link & prose month ignored
    var html2: u8[>..] = [];
    html2.append("<article><h1>"); html2.append(title);
    html2.append("</h1><p>We started in March 2022.</p><p><a href=\"/archive\">May 2022</a></p>");
    html2.append(body[..]); html2.append("</article>");
    assert(kxtract::extract_with(ex, html2[..], kxtract::options_text(), res));
    assert(!res.has_published_at);
}

fn test_extract_many_batch() {
    var html_pool: u8[>..] = [];
    var items: kxtract::Span[>..] = [];
    let good = "<article><h1>Why we batched our writes</h1><a rel=\"author\">Tae Kim</a><time datetime=\"2026-05-04\">May 4, 2026</time><p>Our crawler used to write one row per request. Most of its time went into waiting for the database to reply. Every single network round trip cost several milliseconds of idle latency across the fleet.</p><p>We grouped the rows into batches of <strong>100</strong>. Each worker could now save a hundred articles in a single round trip without saturating connection pools or stalling the queue.</p></article>";
    items.push(kxtract::pool_push(html_pool, good));
    items.push(kxtract::pool_push(html_pool, "not html"));

    var ex = kxtract::Extractor { .. };
    var batch = kxtract::BatchResult { .. };
    kxtract::extract_many(ex, items[..], html_pool[..], kxtract::options_text("https://example.org/blog/batched-writes"), batch);
    assert(batch.items.len == 2);
    assert(batch.items[0].ok);
    assert(kxtract::pool_get(batch.pool[..], batch.items[0].title) == "Why we batched our writes");
    assert(batch.items[0].authors_len == 1);
    assert(kxtract::pool_get(batch.pool[..], batch.authors[batch.items[0].authors_start]) == "Tae Kim");
    assert(!batch.items[1].ok);
    assert(batch.items[1].err_code == kxtract::ERR_PARSE_ERROR);
}
