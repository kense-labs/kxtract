// Tests for all discussion & email platform extractors in kxtract:
// Hacker News, Old Reddit, GitHub Issues/PRs, Mastodon, Gmail, Twitter/X, and ChatGPT.
import std;
import kxtract from "..";

fn run_rich(ex: kxtract::Extractor&, html: const u8[:], url: const u8[:], res: kxtract::ExtractionResult&) {
    let opts = kxtract::options_all(url);
    assert(kxtract::extract_with(ex, html, opts, res));
}

fn test_hacker_news_thread_and_frontpage() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // HN comment thread with 3 indentation levels (width 0, 40, 80)
    var thread_html: u8[>..] = [];
    thread_html.append("<html><head><title>Show HN: Pure K Extractor | Hacker News</title></head><body>");
    thread_html.append("<table id=\"hnmain\"><tr><td><table class=\"fatitem\">");
    thread_html.append("<tr class=\"athing\"><td class=\"title\"><span class=\"titleline\"><a href=\"https://example.org/k\">Show HN: Pure K Extractor</a></span></td></tr>");
    thread_html.append("<tr><td class=\"subtext\"><a class=\"hnuser\">alice</a> <span class=\"age\" title=\"2025-02-10T12:00:00\">2 hours ago</span></td></tr>");
    thread_html.append("<tr><td><div class=\"toptext\">We built a zero-dependency HTML extractor in pure K.</div></td></tr>");
    thread_html.append("</table><table class=\"comment-tree\">");
    thread_html.append("<tr class=\"athing comtr\"><td><table><tr><td class=\"ind\" indent=\"0\"><img src=\"s.gif\" width=\"0\"></td>");
    thread_html.append("<td class=\"default\"><div class=\"comhead\"><a class=\"hnuser\" href=\"user?id=bob\">bob</a> <span class=\"age\" title=\"2025-02-10T12:15:00\">1 hour ago</span></div>");
    thread_html.append("<div class=\"comment\"><div class=\"commtext\">How fast is it on real pages?</div></div></td></tr></table></td></tr>");
    thread_html.append("<tr class=\"athing comtr\"><td><table><tr><td class=\"ind\" indent=\"1\"><img src=\"s.gif\" width=\"40\"></td>");
    thread_html.append("<td class=\"default\"><div class=\"comhead\"><a class=\"hnuser\" href=\"user?id=alice\">alice</a> <span class=\"age\" title=\"2025-02-10T12:20:00\">40 mins ago</span></div>");
    thread_html.append("<div class=\"comment\"><div class=\"commtext\">Nearly 3x faster than JS in rich mode!</div></div></td></tr></table></td></tr>");
    thread_html.append("<tr class=\"athing comtr\"><td><table><tr><td class=\"ind\" indent=\"2\"><img src=\"s.gif\" width=\"80\"></td>");
    thread_html.append("<td class=\"default\"><div class=\"comhead\"><a class=\"hnuser\" href=\"user?id=carol\">carol</a> <span class=\"age\" title=\"2025-02-10T12:25:00\">30 mins ago</span></div>");
    thread_html.append("<div class=\"comment\"><div class=\"commtext\">Impressive latency numbers.</div></div></td></tr></table></td></tr>");
    thread_html.append("</table></td></tr></table></body></html>");

    run_rich(ex, thread_html[..], "https://news.ycombinator.com/item?id=12345", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "https://example.org/k"));
    assert(kxtract::contains_bytes(res.markdown[..], "> **bob**"));
    assert(kxtract::contains_bytes(res.markdown[..], "> > **alice**"));
    assert(kxtract::contains_bytes(res.markdown[..], "> > > **carol**"));
    assert(kxtract::contains_bytes(res.html[..], "<blockquote><p><strong>bob</strong>"));
    assert(kxtract::contains_bytes(res.html[..], "<blockquote><p><strong>alice</strong>"));
    assert(kxtract::contains_bytes(res.html[..], "<blockquote><p><strong>carol</strong>"));

    // HN frontpage listing
    var front_html: u8[>..] = [];
    front_html.append("<html><head><title>Hacker News</title></head><body><table id=\"hnmain\">");
    front_html.append("<tr class=\"athing\" id=\"1\"><td class=\"title\"><span class=\"titleline\"><a href=\"https://example.org/a\">First Story Title</a></span></td></tr>");
    front_html.append("<tr><td class=\"subtext\"><span class=\"score\">142 points</span> by <a class=\"hnuser\" href=\"user?id=dave\">dave</a> <a href=\"item?id=1\">88 comments</a></td></tr>");
    front_html.append("<tr class=\"athing\" id=\"2\"><td class=\"title\"><span class=\"titleline\"><a href=\"https://example.org/b\">Second Story Title</a></span></td></tr>");
    front_html.append("<tr><td class=\"subtext\"><span class=\"score\">75 points</span> by <a class=\"hnuser\" href=\"user?id=erin\">erin</a> <a href=\"item?id=2\">19 comments</a></td></tr>");
    front_html.append("</table></body></html>");

    run_rich(ex, front_html[..], "https://news.ycombinator.com/", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "First Story Title"));
    assert(kxtract::contains_bytes(res.markdown[..], "Second Story Title"));
    assert(kxtract::contains_bytes(res.markdown[..], "dave"));
}

fn test_old_reddit_nested_comments() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    var html: u8[>..] = [];
    html.append("<html><head><title>Benchmarks : programming</title></head><body>");
    html.append("<div class=\"sitetable linklisting\"><div class=\"thing link\" data-author=\"op_user\">");
    html.append("<div class=\"entry\"><p class=\"title\"><a class=\"title\" href=\"/r/programming/comments/abc/benchmarks/\">Benchmarks</a></p>");
    html.append("<div class=\"expando\"><div class=\"usertext-body\"><div class=\"md\"><p>Initial post comparing runtimes.</p></div></div></div>");
    html.append("</div></div></div>");
    html.append("<div class=\"commentarea\"><div class=\"sitetable nestedlisting\">");
    html.append("<div class=\"thing comment\" data-author=\"topuser\"><div class=\"entry\">");
    html.append("<p class=\"tagline\"><a class=\"author\">topuser</a> <time datetime=\"2025-01-05T10:00:00Z\">5h</time></p>");
    html.append("<div class=\"usertext-body\"><div class=\"md\"><p>See <a href=\"/r/programming/wiki\">the wiki</a> for details.</p></div></div>");
    html.append("<ul class=\"flat-list buttons\"><li><a href=\"#\">permalink</a></li><li><a href=\"#\">embed</a></li></ul>");
    html.append("</div><div class=\"child\"><div class=\"sitetable listing\">");
    html.append("<div class=\"thing comment\" data-author=\"replyone\"><div class=\"entry\">");
    html.append("<p class=\"tagline\"><a class=\"author\">replyone</a> <time datetime=\"2025-01-05T10:30:00Z\">4h</time></p>");
    html.append("<div class=\"usertext-body\"><div class=\"md\"><p>Thanks, that confirms the profile.</p></div></div>");
    html.append("</div><div class=\"child\"><div class=\"sitetable listing\">");
    html.append("<div class=\"thing comment\" data-author=\"replytwo\"><div class=\"entry\">");
    html.append("<p class=\"tagline\"><a class=\"author\">replytwo</a> <time datetime=\"2025-01-05T11:00:00Z\">3h</time></p>");
    html.append("<div class=\"usertext-body\"><div class=\"md\"><p>Deep nested reply verified.</p></div></div>");
    html.append("</div></div></div></div></div></div></div></div></div></div></body></html>");

    run_rich(ex, html[..], "https://old.reddit.com/r/programming/comments/abc/benchmarks/", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "Initial post comparing runtimes."));
    assert(kxtract::contains_bytes(res.markdown[..], "> **topuser**"));
    assert(kxtract::contains_bytes(res.markdown[..], "> > **replyone**"));
    assert(kxtract::contains_bytes(res.markdown[..], "> > > **replytwo**"));
    assert(!kxtract::contains_bytes(res.markdown[..], "permalink"));
}

fn test_github_issue_and_timeline_comments() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    // GitHub PR / Issue timeline comments (.timeline-comment-group + .js-comment-body)
    var html: u8[>..] = [];
    html.append("<html><head><title>Fix parser edge case · Issue #42 · kense/kxtract</title></head><body><main>");
    html.append("<h1>Fix parser edge case</h1>");
    html.append("<div class=\"timeline-comment-group\">");
    html.append("<div class=\"timeline-comment-header\"><a class=\"author\">octocat</a> commented <relative-time datetime=\"2025-03-01T08:00:00Z\">Mar 1, 2025</relative-time></div>");
    html.append("<div class=\"js-comment-body markdown-body\"><p>Textarea raw text needs RCDATA mode.</p></div>");
    html.append("</div>");
    html.append("<div class=\"timeline-comment-group\">");
    html.append("<div class=\"timeline-comment-header\"><a class=\"author\">maintainer</a> commented <relative-time datetime=\"2025-03-01T09:15:00Z\">Mar 1, 2025</relative-time></div>");
    html.append("<div class=\"js-comment-body markdown-body\"><p>Fixed and verified with formal contracts.</p></div>");
    html.append("</div>");
    html.append("</main></body></html>");

    run_rich(ex, html[..], "https://github.com/kense/kxtract/issues/42", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "Textarea raw text needs RCDATA mode."));
    assert(kxtract::contains_bytes(res.markdown[..], "## Comments"));
    assert(kxtract::contains_bytes(res.markdown[..], "> **maintainer**"));
    assert(kxtract::contains_bytes(res.markdown[..], "Fixed and verified with formal contracts."));

    // GitHub Issue Viewer (data-testid="issue-body" + #issue-body-viewer + authorLoginLink + Contributor badge)
    var issue_html: u8[>..] = [];
    issue_html.append("<html><head><title>Native verifier check · Issue #99</title></head><body><main>");
    issue_html.append("<div data-testid=\"issue-body\"><h2>Description</h2><a class=\"authorLoginLink\" href=\"/alice\">alice</a><span>Contributor</span>");
    issue_html.append("<div id=\"issue-body-viewer\"><p>Ensure all 26 SMT obligations verify with zero FFI assumptions.</p></div></div>");
    issue_html.append("</main></body></html>");

    run_rich(ex, issue_html[..], "https://github.com/kense/kxtract/issues/99", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "## Description"));
    assert(kxtract::contains_bytes(res.markdown[..], "alice"));
    assert(kxtract::contains_bytes(res.markdown[..], "Contributor"));
    assert(kxtract::contains_bytes(res.markdown[..], "Ensure all 26 SMT obligations verify"));
}

fn test_mastodon_thread_and_gmail_email() {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };

    var masto_html: u8[>..] = [];
    masto_html.append("<html><head><title>Ada (@ada@mastodon.social)</title></head><body><main>");
    masto_html.append("<article class=\"detailed-status\"><div class=\"display-name\">");
    masto_html.append("<span class=\"display-name__html\">Ada Lovelace</span> <span class=\"display-name__account\">@ada@mastodon.social</span>");
    masto_html.append("<a href=\"/@ada/11223344\"><time datetime=\"2025-04-02T14:00:00Z\">Apr 2, 2025</time></a></div>");
    masto_html.append("<div class=\"status__content__text\"><p>Testing Mastodon thread extraction in pure K.</p></div>");
    masto_html.append("<a class=\"status-card\" href=\"https://example.org/paper\"><strong class=\"status-card__title\">Formal Verification Note</strong></a>");
    masto_html.append("</article>");
    masto_html.append("<article class=\"status__wrapper\"><div class=\"display-name\">");
    masto_html.append("<span class=\"display-name__html\">Grace Hopper</span> <span class=\"display-name__account\">@grace@mastodon.social</span>");
    masto_html.append("<a href=\"/@grace/11223399\"><time datetime=\"2025-04-02T14:12:00Z\">Apr 2, 2025</time></a></div>");
    masto_html.append("<div class=\"status__content__text\"><p>Zero FFI assumptions is a great milestone.</p></div>");
    masto_html.append("</article></main></body></html>");

    run_rich(ex, masto_html[..], "https://mastodon.social/@ada/11223344", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "Testing Mastodon thread extraction in pure K."));
    assert(kxtract::contains_bytes(res.markdown[..], "[Formal Verification Note](https://example.org/paper)"));
    assert(kxtract::contains_bytes(res.markdown[..], "Grace Hopper"));
    assert(kxtract::contains_bytes(res.markdown[..], "Zero FFI assumptions is a great milestone."));

    var gmail_html: u8[>..] = [];
    gmail_html.append("<html><head><title>Release Checklist - Gmail</title></head><body>");
    gmail_html.append("<div role=\"main\"><h2 class=\"hP\">Release Checklist</h2>");
    gmail_html.append("<div class=\"adn\"><div class=\"gE\">");
    gmail_html.append("<span class=\"gD\" name=\"Alice\" email=\"alice@example.org\">Alice</span>");
    gmail_html.append("<span class=\"g3\" title=\"May 10, 2025, 9:00 AM\">May 10, 2025</span></div>");
    gmail_html.append("<div class=\"a3s\"><div>All 22 SMT obligations verified cleanly.</div></div></div>");
    gmail_html.append("<div class=\"adn\"><div class=\"gE\">");
    gmail_html.append("<span class=\"gD\" name=\"Bob\" email=\"bob@example.org\">Bob</span>");
    gmail_html.append("<span class=\"g3\" title=\"May 10, 2025, 9:15 AM\">May 10, 2025</span></div>");
    gmail_html.append("<div class=\"a3s\"><div>Ship it!</div><p>On May 10, 2025 Alice wrote: All 22 SMT obligations verified cleanly.</p></div></div>");
    gmail_html.append("</div></body></html>");

    run_rich(ex, gmail_html[..], "https://mail.google.com/mail/u/0/#inbox/FMfcgzG", res);
    assert(res.extractor_type == kxtract::EXTRACTOR_DISCUSSION);
    assert(kxtract::contains_bytes(res.markdown[..], "**Alice**"));
    assert(kxtract::contains_bytes(res.markdown[..], "All 22 SMT obligations verified cleanly."));
    assert(kxtract::contains_bytes(res.markdown[..], "**Bob**"));
    assert(kxtract::contains_bytes(res.markdown[..], "Ship it!"));
    assert(!kxtract::contains_bytes(res.markdown[..], "On May 10, 2025 Alice wrote"));
}
