import std;
import kxtract from "..";

fn test_forest_load_and_eval() {
    var bundle = kxtract::ModelBundle { .. };
    assert(kxtract::load_default_models(bundle));
    assert(bundle.loaded);
    assert(bundle.descs[kxtract::MODEL_PAGE].tree_count == 20);
    assert(bundle.descs[kxtract::MODEL_TITLE].tree_count == 37);
    assert(bundle.descs[kxtract::MODEL_AUTHOR].tree_count == 54);
    assert(bundle.descs[kxtract::MODEL_DATE].tree_count == 32);
    assert(bundle.descs[kxtract::MODEL_ROOT].tree_count == 35);
    assert(bundle.descs[kxtract::MODEL_SEMANTIC].tree_count == 51);
    assert(bundle.descs[kxtract::MODEL_STRUCTURE].tree_count == 48);
    assert(bundle.descs[kxtract::MODEL_COMPLETE].tree_count == 16);

    var zeros: f64[13] = [0.0; 13];
    let p = kxtract::eval_forest(bundle, kxtract::MODEL_PAGE, zeros[..]);
    assert(p >= 0.0 && p <= 1.0);
}

fn test_entities_decode() {
    var tbl = kxtract::EntityTable { .. };
    assert(kxtract::load_entity_table(tbl));
    assert(tbl.count == 2231);

    var out: u8[>..] = [];
    kxtract::decode_html_entities(tbl, "experiment 2 &copy; &euro; &amp; &#x2014; &#65;", out);
    assert(out[..] == "experiment 2 © € & — A");

    out.clear();
    kxtract::decode_html_entities(tbl, "Article &amp; notes &lt;script&gt;", out);
    assert(out[..] == "Article & notes <script>");
}

fn test_prune_and_stream_ssr() {
    var out: u8[>..] = [];
    let inp = "<script>const a=\"<nav>\"</script><script type=\"application/ld+json\">{}</script><nav><nav>submenu</nav>bar</nav><form><article>story</article></form><footer class=\"byline\">Writer</footer>";
    kxtract::trim_page(inp, false, out);
    assert(!kxtract::contains_bytes(out[..], "submenu"));
    assert(!kxtract::contains_bytes(out[..], "const a"));
    assert(kxtract::contains_bytes(out[..], "ld+json"));
    assert(kxtract::contains_bytes(out[..], "story"));
    assert(kxtract::contains_bytes(out[..], "Writer"));

    kxtract::trim_page("<aside>no closing tag", false, out);
    assert(out[..] == "<aside>no closing tag");

    // Nested React streaming SSR splicing
    let ssr = "<main><template id=\"B:1\"></template></main><div hidden id=\"S:1\"><h1>Title</h1><template id=\"P:4\"></template></div><script>throw Error();$RC(\"B:1\",\"S:1\")</script><div hidden=\"\" id=\"S:2\"><div><p>Body</p></div></div><script>$RS(\"S:2\",\"P:4\")</script><div hidden>Unrelated</div>";
    kxtract::trim_page(ssr, false, out);
    assert(out[..] == "<main><h1>Title</h1><div><p>Body</p></div></main><div hidden>Unrelated</div>");
}

fn test_dates_parser() {
    let d1 = kxtract::parse_date_string("2025-04-10T14:30:00Z");
    assert(d1.ok && d1.iso[..] == "2025-04-10");

    let d2 = kxtract::parse_date_string("April 10, 2025");
    assert(d2.ok && d2.iso[..] == "2025-04-10");

    let d3 = kxtract::parse_date_string("19 March 2022");
    assert(d3.ok && d3.iso[..] == "2022-03-19");

    let d4 = kxtract::parse_date_string("January 2012");
    assert(d4.ok && d4.iso[..] == "2012-01-01" && d4.format_kind == kxtract::DATE_FMT_MONTH_YEAR);

    let d5 = kxtract::parse_date_string("2025年8月4日");
    assert(d5.ok && d5.iso[..] == "2025-08-04");

    let bad = kxtract::parse_date_string("2025-02-30");
    assert(!bad.ok);
}

fn test_html_tree_and_blocks() {
    var ent = kxtract::EntityTable { .. };
    assert(kxtract::load_entity_table(ent));
    var tree = kxtract::DomTree { .. };
    let html = "<html><head><title>Hello</title></head><body><article><h1>Hello</h1><p>First paragraph with <a href=\"/x\">link</a>.</p><table><tr><th>Run</th><th>Notes</th></tr><tr><td>42</td><td>Value</td></tr></table></article></body></html>";
    kxtract::parse_html(html, ent, tree);
    kxtract::extract_blocks(tree);
    assert(tree.blocks.len == 3);
    assert(kxtract::pool_get(tree.pool[..], tree.blocks[0].tag) == "h1");
    assert(kxtract::pool_get(tree.pool[..], tree.blocks[1].tag) == "p");
    assert(kxtract::pool_get(tree.pool[..], tree.blocks[2].tag) == "table");
    assert(tree.blocks[1].link_count == 1);
    assert(tree.blocks[1].link_word_count == 1);
    assert(kxtract::ctx_has(tree.blocks[1].ctx, kxtract::CTX_IN_ARTICLE));
}
