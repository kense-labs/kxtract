// Standalone CLI for kxtract: extract article metadata, text, Markdown, or HTML from raw HTML files or stdin.
import std;
import os;
import json;
import time;
import kxtract from "..";

fn print_usage() {
    write_stdout("Usage: kxtract [file.html | -] [--url URL] [--formats text,markdown,html] [--json | --markdown | --text | --jsonl] [--bench N] [--version]\n");
}

fn cli_json_get_str(obj: json::Node?, key: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    guard obj else { return false; }
    var ch = obj.first;
    while true {
        guard ch else { break; }
        if ch.key == key {
            match ch.val {
                Str s => { out.append(s.s); return true; },
                _ => { return false; },
            }
        }
        ch .= ch.next;
    }
    return false;
}

fn cli_run_jsonl(input: const u8[:], base_opts: const kxtract::ExtractOptions&, ex: kxtract::Extractor&) {
    var pruned: u8[>..] = [];
    var tree = kxtract::DomTree { .. };
    var meta = kxtract::PageMetadata { .. };
    var feat = kxtract::PageFeatures { .. };
    var author_cands = kxtract::AuthorCandidates { .. };
    var res = kxtract::ExtractionResult { .. };
    var jnodes: json::Node[>..] = [];
    var jstrs: u8[>..] = [];
    var rec_html: u8[>..] = [];
    var rec_url: u8[>..] = [];
    var rec_fmts: u8[>..] = [];
    var jout: u8[>..] = [];

    var pos: i64 = 0;
    while pos < input.len {
        var nl = pos;
        while nl < input.len && input[nl] != '\n' { nl += 1; }
        var lend = nl;
        if lend > pos && input[lend - 1] == '\r' { lend -= 1; }
        let line = input[pos..lend];
        pos = if nl < input.len { nl + 1 } else { input.len };
        if kxtract::is_blank(line) { continue; }

        jnodes.clear();
        jstrs.clear();
        let root_j, _ = json::parse(line, jnodes, jstrs);
        var is_obj = false;
        if root_j != null {
            guard root_j else { continue; }
            match root_j.val {
                Obj => { is_obj = true; },
                _ => {},
            }
        }
        if !is_obj || !cli_json_get_str(root_j, "html", rec_html) {
            kxtract::result_reset(res);
            let _ = kxtract::set_error(res, kxtract::ERR_PARSE_ERROR, "Invalid JSONL record: expected object with string html");
            kxtract::result_to_json(res, jout);
            jout.push('\n');
            write_stdout(jout[..]);
            continue;
        }

        var line_opts = kxtract::ExtractOptions {
            want_text: base_opts.want_text,
            want_markdown: base_opts.want_markdown,
            want_html: base_opts.want_html,
            ..
        };
        if cli_json_get_str(root_j, "url", rec_url) {
            line_opts.url.append(rec_url[..]);
        } else {
            line_opts.url.append(base_opts.url[..]);
        }
        var bad_rec_fmt = false;
        if cli_json_get_str(root_j, "formats", rec_fmts) && rec_fmts.len > 0 {
            if !kxtract::parse_formats_csv(rec_fmts[..], line_opts) {
                bad_rec_fmt = true;
            }
        }
        if bad_rec_fmt {
            kxtract::result_reset(res);
            let _ = kxtract::set_error(res, kxtract::ERR_INVALID_OPTIONS, "Invalid formats: expected subset of text, markdown, html");
        } else {
            let _ = kxtract::extract_with_scratch(ex, rec_html[..], line_opts, pruned, tree, meta, feat, author_cands, res);
        }
        kxtract::result_to_json(res, jout);
        jout.push('\n');
        write_stdout(jout[..]);
    }
}

fn main() {
    let argc = arg_count();
    var file_path: u8[>..] = [];
    var url_str: u8[>..] = [];
    var fmt_str: u8[>..] = [];
    var json_out = true;
    var jsonl_mode = false;
    var bench_iters: i64 = 0;

    var cur: u8[>..] = [];
    var nxt: u8[>..] = [];
    var i: i64 = 1;
    while i < argc {
        cur.clear();
        arg(i, cur);
        let a = cur[..];
        if a == "-h" || a == "--help" {
            print_usage();
            return;
        } else if a == "-V" || a == "--version" {
            write_stdout("kxtract 0.1.0\n");
            return;
        } else if a == "--url" && i + 1 < argc {
            url_str.clear();
            arg(i + 1, url_str);
            i += 2;
        } else if a == "--formats" && i + 1 < argc {
            fmt_str.clear();
            arg(i + 1, fmt_str);
            i += 2;
        } else if a == "--json" {
            json_out = true;
            jsonl_mode = false;
            i += 1;
        } else if a == "--jsonl" {
            json_out = true;
            jsonl_mode = true;
            i += 1;
        } else if a == "--markdown" || a == "-m" {
            fmt_str.clear(); fmt_str.append("markdown");
            json_out = false;
            i += 1;
        } else if a == "--text" || a == "-t" {
            fmt_str.clear(); fmt_str.append("text");
            json_out = false;
            i += 1;
        } else if a == "--bench" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            var nval: i64 = 0;
            for k in nxt.len {
                if nxt[k] >= '0' && nxt[k] <= '9' { nval = nval * 10 + (nxt[k] - '0'); }
            }
            bench_iters = nval;
            i += 2;
        } else {
            file_path.clear(); file_path.append(a);
            i += 1;
        }
    }

    var html: u8[>..] = [];
    if file_path.len == 0 || file_path[..] == "-" {
        read_stdin(html);
    } else {
        if !read_file(file_path[..], html) {
            write_stderr("kxtract: failed to read file\n");
            exit(1);
        }
    }

    var opts = kxtract::options_text(url_str[..]);
    var bad_fmt = false;
    if fmt_str.len > 0 {
        if !kxtract::parse_formats_csv(fmt_str[..], opts) {
            bad_fmt = true;
            opts.want_text = false;
            opts.want_markdown = false;
            opts.want_html = false;
        }
    }

    var ex = kxtract::Extractor { .. };
    let _ = kxtract::extractor_init(ex);
    var res = kxtract::ExtractionResult { .. };
    if bad_fmt {
        let _ = kxtract::set_error(res, kxtract::ERR_INVALID_OPTIONS, "Invalid formats: expected subset of text, markdown, html");
        if json_out {
            var jout: u8[>..] = [];
            kxtract::result_to_json(res, jout);
            jout.push('\n');
            write_stdout(jout[..]);
        } else {
            write_stderr("Invalid formats: expected subset of text, markdown, html\n");
        }
        exit(1);
    }

    if jsonl_mode {
        cli_run_jsonl(html[..], opts, ex);
        return;
    }

    if bench_iters > 0 {
        var pruned: u8[>..] = [];
        var tree = kxtract::DomTree { .. };
        var meta = kxtract::PageMetadata { .. };
        var feat = kxtract::PageFeatures { .. };
        var author_cands = kxtract::AuthorCandidates { .. };
        let t0 = time::monotonic_ns();
        for _ in 0..bench_iters {
            let _ = kxtract::extract_with_scratch(ex, html[..], opts, pruned, tree, meta, feat, author_cands, res);
        }
        let elapsed_ms = (time::monotonic_ns() - t0) / 1000000.0;
        let per_ms = elapsed_ms / bench_iters;
        var msg: u8[>..] = [];
        format(msg, "bench: ", bench_iters, " iters in ", elapsed_ms, " ms (", per_ms, " ms/doc)\n");
        write_stdout(msg[..]);
        return;
    }

    let ok = kxtract::extract_with(ex, html[..], opts, res);
    if json_out {
        var jout: u8[>..] = [];
        kxtract::result_to_json(res, jout);
        jout.push('\n');
        write_stdout(jout[..]);
    } else if !ok {
        write_stderr(res.err_message[..]);
        write_stderr("\n");
        exit(1);
    } else if opts.want_markdown && res.has_markdown {
        write_stdout(res.markdown[..]);
        write_stdout("\n");
    } else if res.has_body_text {
        write_stdout(res.body_text[..]);
        write_stdout("\n");
    }
    if !ok { exit(1); }
}
