// Native pure-K port of Webxtract's `runtime.test.mjs` and `release.test.js` contracts.
import std;
import kxtract from "..";

fn test_runtime_dates_and_standalone_month_year() {
    // All numeric, named, Spanish, French `le DD/MM/YY`, and CJK dates
    assert(kxtract::parse_date_string("2023-07-12").iso[..] == "2023-07-12");
    assert(kxtract::parse_date_string("12.07.2023").iso[..] == "2023-07-12");
    assert(kxtract::parse_date_string("July 12, 2023").iso[..] == "2023-07-12");
    assert(kxtract::parse_date_string("12 de julio de 2023").iso[..] == "2023-07-12");
    let fr = kxtract::parse_date_string("le 12/07/23");
    assert(fr.ok && fr.iso[..] == "2023-07-12" && !fr.is_ambiguous);
    assert(kxtract::parse_date_string("2023\xE5\xB9\xB47\xE6\x9C\x8812\xE6\x97\xA5").iso[..] == "2023-07-12");

    // Standalone Month YYYY within supported range
    for i in 0..3 {
        let s = if i == 0 { "January 2012" } else if i == 1 { "Jan. 2012" } else { "janvier 2012" };
        let d = kxtract::parse_date_string(s);
        assert(d.ok && d.iso[..] == "2012-01-01" && d.raw_len == s.len);
    }
    // Invalid / non-standalone dates rejected
    assert(!kxtract::parse_date_string("2012").ok);
    assert(!kxtract::parse_date_string("January 1989").ok);
    assert(!kxtract::parse_date_string("31 February 2020").ok);
    assert(!kxtract::parse_date_string("In January 2012").ok);
}

fn test_runtime_preorder_and_feature_invariance() {
    var ent = kxtract::EntityTable { .. };
    assert(kxtract::load_entity_table(ent));

    // Preorder stop ranges match explicit subtree bounds after implied closes
    var tree = kxtract::DomTree { .. };
    kxtract::parse_html("<main><p>A<p>B<ul><li>X<li>Y<table><tr><td>1<td>2</table></ul></main><footer>z", ent, tree);
    for ni in tree.order {
        let nd = tree.nodes[ni];
        assert(nd.node_id >= 1 && nd.stop >= nd.node_id && nd.stop <= tree.order.len);
        if nd.parent > 0 {
            assert(tree.nodes[nd.parent].node_id < nd.node_id);
            assert(tree.nodes[nd.parent].stop >= nd.stop);
        }
    }

    // Host names and unknown data-* annotations never change model feature vectors
    let html1 = "<title>Hill walk</title><main><div class=\"entry\"><h1>Hill walk</h1><p>Walking by the lake in the afternoon.</p></div><section><p>Another note with more text.</p></section></main>";
    let html2 = "<title>Hill walk</title><main><div class=\"entry\" data-label=\"1\"><h1>Hill walk</h1><p>Walking by the lake in the afternoon.</p></div><section><p>Another note with more text.</p></section></main>";

    var t1 = kxtract::DomTree { .. }; kxtract::parse_html(html1, ent, t1); kxtract::extract_blocks(t1);
    var t2 = kxtract::DomTree { .. }; kxtract::parse_html(html2, ent, t2); kxtract::extract_blocks(t2);
    var m1 = kxtract::PageMetadata { .. }; kxtract::extract_metadata(t1, ent, true, m1);
    var m2 = kxtract::PageMetadata { .. }; kxtract::extract_metadata(t2, ent, true, m2);
    var f1 = kxtract::PageFeatures { .. }; kxtract::extract_page_features(t1, m1, "https://one.example/2025/02/12/hill-walk", true, f1);
    var f2 = kxtract::PageFeatures { .. }; kxtract::extract_page_features(t2, m2, "https://two.example/2025/02/12/hill-walk", true, f2);
    assert(f1.root_rows.len >= 2 && f1.root_rows.len == f2.root_rows.len);
    for di in 0..13 { assert(f1.doc[di] == f2.doc[di]); }

    // Article mode skips root candidates while keeping body features identical
    var f_art = kxtract::PageFeatures { .. };
    kxtract::extract_page_features(t1, m1, "https://one.example/2025/02/12/hill-walk", false, f_art);
    assert(f_art.root_rows.len == 0);
    assert(f_art.body_rows.len == f1.body_rows.len);
}

fn test_release_format_subsets_and_strict_validation() {
    var opts = kxtract::ExtractOptions { .. };
    assert(kxtract::parse_formats_csv("text,markdown,html", opts));
    assert(opts.want_text && opts.want_markdown && opts.want_html);
    assert(kxtract::parse_formats_csv("markdown", opts));
    assert(!opts.want_text && opts.want_markdown && !opts.want_html);
    assert(!kxtract::parse_formats_csv("", opts));
    assert(!kxtract::parse_formats_csv("text,pdf", opts));
    assert(!kxtract::parse_formats_csv("rich", opts));

    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    var jout: u8[>..] = [];
    let input = "<article><h1>Summer</h1><p>The trail reached the <em>lake</em>.</p><img src=\"/photo.jpg\"></article>";

    // Text-only omits rich keys
    assert(kxtract::extract_with(ex, input, kxtract::options_text("https://example.org/post"), res));
    kxtract::result_to_json(res, jout);
    assert(kxtract::contains_bytes(jout[..], "\"bodyText\""));
    assert(!kxtract::contains_bytes(jout[..], "\"markdown\""));
    assert(!kxtract::contains_bytes(jout[..], "\"html\""));
    assert(!kxtract::contains_bytes(jout[..], "\"wordCount\""));

    // Markdown-only omits bodyText and html
    assert(kxtract::extract_with(ex, input, kxtract::options_markdown("https://example.org/post"), res));
    kxtract::result_to_json(res, jout);
    assert(kxtract::contains_bytes(jout[..], "\"markdown\""));
    assert(!kxtract::contains_bytes(jout[..], "\"bodyText\""));
    assert(!kxtract::contains_bytes(jout[..], "\"html\""));
    assert(res.images.len == 1);
}
