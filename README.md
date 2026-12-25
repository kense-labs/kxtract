# kxtract

English | [简体中文](README.zh-CN.md) · [Releases](https://github.com/kense-labs/kxtract/releases/latest) · [CI](https://github.com/kense-labs/kxtract/actions/workflows/ci.yml) · [License: MIT](LICENSE)

**100% pure-K native ML web article, metadata, Markdown, and sanitized HTML extractor** — turn raw HTML into clean text, structured Markdown, or XSS-safe HTML at **81.4 MB/s** with **zero runtime dependencies, zero browser/JS execution, and 26 SMT-proved formal contracts**.

---

## Why kxtract?

Extracting clean readable content from modern web pages usually forces a bad trade-off:
- **Headless browsers** are heavy, slow, and execute untrusted page JavaScript.
- **Regex / Readability heuristics** break on React streaming SSR (`$RC`/`$RS`), tables, equations, footnotes, callouts, and discussion threads.
- **JS/Python pipelines** bring runtime overhead, dependency sprawl, and garbage-collection pauses.

`kxtract` solves this in a **single native K binary and pure-K package** (`klang >= 0.8.3`, zero `vendor/`, zero C/FFI):

| Dimension | kxtract (Pure K `-O3`) | Typical JS Extractor ([Webxtract](https://github.com/taehnkim/webxtract)) |
| :--- | :--- | :--- |
| **Runtime & Dependencies** | Single native binary, **0 dependencies**, `assumed_ffi=0` | Node.js / V8 runtime + JS bundle |
| **Text Throughput (9 real pages, 721.5 KB)** | **8.86 ms** (**81.4 MB/s**) | 16.97 ms (42.5 MB/s) |
| **Rich Markdown + HTML Throughput** | **16.27 ms** (**44.3 MB/s**, **2.61× faster**) | 42.39 ms (17.0 MB/s) |
| **320-Page Streaming Batch (`--jsonl`)** | **17.8 ms** (**4.46× faster**, incl. process spawn) | 79.2 ms (in-process) |
| **Real-World Parity (9 articles)** | **9/9** exact metadata, **8/9** at `100.00%` `bodyF1` | Reference baseline (v10.4) |
| **Formal Verification** | **26/26** SMT-proved contracts (`k verify --solver builtin`) | None |

---

## Quick Start (< 30 Seconds)

### 1. Download a Prebuilt Binary (macOS arm64, Linux x64/arm64)

Download the latest archive from [GitHub Releases](https://github.com/kense-labs/kxtract/releases/latest):

```sh
# Example: macOS Apple Silicon (replace platform with linux-x64 or linux-arm64 on Linux)
curl -fsSLO https://github.com/kense-labs/kxtract/releases/download/v0.1.0/kxtract-v0.1.0-macos-arm64.tar.gz
tar xzf kxtract-v0.1.0-macos-arm64.tar.gz
./kxtract-v0.1.0-macos-arm64/kxtract --version
```

### 2. Or Build from Source (Pure K)

```sh
git clone https://github.com/kense-labs/kxtract.git
cd kxtract
k build src/cli.k -O3 -o build/kxtract
```

### 3. Extract Your First Page

```sh
# Fast text + metadata JSON (default)
./build/kxtract page.html --url https://example.org/post

# Clean Markdown to stdout
./build/kxtract page.html --url https://example.org/post --markdown

# Full structured JSON (text + markdown + sanitized HTML + images/code/equations/footnotes)
./build/kxtract page.html --url https://example.org/post --formats text,markdown,html --json

# High-throughput streaming JSONL batch (reuses scratch buffers across documents)
cat pages.jsonl | ./build/kxtract --jsonl --formats text,markdown,html
```

### 4. Use as a Pure-K Library

Declare in `k.kcl`:

```kcl
dependencies {
    kxtract = { git = "https://github.com/kense-labs/kxtract", tag = "v0.1.0" }
}
```

Extract in pure K:

```k
import kxtract;

fn run(html: const u8[:]) {
    var ex = kxtract::Extractor { .. };
    var res = kxtract::ExtractionResult { .. };
    if kxtract::extract_with(ex, html, kxtract::options_all("https://example.org/post"), res) {
        // res.is_article, res.is_article_confidence
        // res.title, res.authors, res.published_at
        // res.body_text, res.markdown, res.html
        // res.images, res.embeds, res.code_blocks, res.equations, res.footnotes
    }
}
```

---

## Input → Output Example

Given raw HTML:

```html
<html>
  <head><title>Why We Batched Writes — Blog</title></head>
  <body>
    <nav><a href="/">Home</a> <a href="/pricing">Pricing</a></nav>
    <article>
      <h1>Why We Batched Writes</h1>
      <time datetime="2026-05-04">May 4, 2026</time>
      <p>Batching reduced latency by <strong>3x</strong> with <code>E = mc^2</code>.</p>
    </article>
  </body>
</html>
```

Running `kxtract - --url https://example.org/post --formats text,markdown,html --json` strips navigation chrome, scores the article with 8 embedded GBDT forests, and emits:

```json
{
  "isArticle": true,
  "title": "Why We Batched Writes",
  "publishedAt": "2026-05-04",
  "extractorType": "article",
  "bodyText": "May 4, 2026\n\nBatching reduced latency by 3x with E = mc^2.",
  "markdown": "May 4, 2026\n\nBatching reduced latency by **3x** with `E = mc^2`.",
  "html": "<p>May 4, 2026</p><p>Batching reduced latency by <strong>3x</strong> with <code>E = mc^2</code>.</p>"
}
```

---

## Architecture & Capabilities

```text
Raw HTML
  ├─► 1. Pre-Prune & React SSR Restore ($RC / $RS slot splicing, zero JS execution)
  ├─► 2. Streaming HTML5 DOM Parser (2,231 entities, adjacent text coalescing, bitmask context)
  ├─► 3. Feature Extraction + 8 Quantized GBDT Forests (10,434-byte embedded v10.4 checkpoint)
  │        └─► page · title · author · date · root · semantic · structure · complete
  └─► 4. Dual Output Engine
           ├─► Fast Text Path: isArticle, title, authors, ISO publishedAt, bodyText, confidences
           └─► Rich Document Path: unified (plain, md) render → Markdown + XSS-safe allowlisted HTML
```

### Rich Document Coverage
- **Articles & Technical Docs**: `spanRange` clipping, UI/tab/carousel/TOC cleanup, Obsidian/GFM callouts (`data-callout`, `admonition`, `alert-*`), letter/email blocks (`.letter-body`, `.email-meta`, `.letter-footer`), Steam `data-partnereventstore` BBCode, and 4-column code tab previews.
- **Tables, Diagrams & Charts**: Semantic HTML/ARIA/CSS-grid tables (with span clamping & 100k-cell budget guard), GFM pipe-table fallback, static SVG sanitization with Tailwind/CSS-var color resolution, explicit SVG chart data & linked-tab comparison table recovery.
- **Math & Citations**: MathML, MathJax, KaTeX, CodeCogs, Google Charts, and `/formula/` equation images; LaTeXML, reciprocal, numbered, and `webpage-citation-pill` footnotes.
- **Discussions & Email Threads**: Native structured extractors for **Hacker News** (nested comment tree & front page), **Old Reddit** (recursive comments), **GitHub Issues & PR timeline comments**, **Mastodon** (threads & link cards), **Gmail** (threads with quoted-reply trimming), **Twitter/X**, and **ChatGPT**.
- **Safe HTML Compilation**: Allowlisted XSS-safe HTML compiler with true recursive nested `<blockquote>` and nested/mixed `<ul>`/`<ol>` lists (`depth < 32`).

---

## Verified Benchmarks & Parity

### 1. Real-World 9-Page Differential Parity & Speed (`-O3` vs Webxtract JS)

| Sample Page | HTML Size | Metadata Match | `bodyF1` / `mdF1` / `htmlF1` | Text (K vs JS) | Rich (K vs JS) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `article.html` | 0.8 KB | Exact | `100.00% / 100.00% / 100.00%` | 0.019 vs 0.149 ms (**7.87×**) | 0.021 vs 0.133 ms (**6.36×**) |
| `blog.cloudflare.com`\* | 150.8 KB | Exact | `99.43% / 99.46% / 99.44%` | 1.031 vs 2.127 ms (**2.06×**) | 1.685 vs 3.788 ms (**2.25×**) |
| `www.completelydelicious.com` | 90.2 KB | Exact | `100.00% / 100.00% / 100.00%` | 1.502 vs 2.809 ms (**1.87×**) | 2.190 vs 4.047 ms (**1.85×**) |
| `sustainabilitynews.substack.com` | 41.6 KB | Exact | `100.00% / 100.00% / 100.00%` | 0.526 vs 0.883 ms (**1.68×**) | 0.943 vs 2.021 ms (**2.14×**) |
| `stephenbayphotography.com` | 20.9 KB | Exact | `100.00% / 100.00% / 100.00%` | 0.330 vs 0.544 ms (**1.65×**) | 0.502 vs 1.392 ms (**2.77×**) |
| `pmc.ncbi.nlm.nih.gov` | 95.8 KB | Exact | `100.00% / 100.00% / 100.00%` | 1.065 vs 2.047 ms (**1.92×**) | 2.240 vs 6.288 ms (**2.81×**) |
| `paulgraham.com` | 7.7 KB | Exact | `100.00% / 100.00% / 100.00%` | 0.086 vs 0.256 ms (**2.97×**) | 0.146 vs 0.534 ms (**3.65×**) |
| `www.anthropic.com` | 129.9 KB | Exact | `100.00% / 100.00% / 100.00%` | 1.702 vs 3.552 ms (**2.09×**) | 2.797 vs 7.074 ms (**2.53×**) |
| `gwern.net` | 183.8 KB | Exact | `100.00% / 99.99% / 99.74%` | 2.598 vs 4.605 ms (**1.77×**) | 5.749 vs 17.118 ms (**2.98×**) |
| **Total (9 pages)** | **721.5 KB** | **9/9 Exact** | **8/9 at 100.00% `bodyF1`** | **8.86 vs 16.97 ms (1.92×)** | **16.27 vs 42.39 ms (2.61×)** |

_\* `blog.cloudflare.com` intentionally strips heading `Copy link` anchor noise for cleaner Markdown._

### 2. Test Suites & Native Formal Verification
- **Pure-K Test Suite (`k test`)**: **37/37** passed (`0` warnings) across 9 test files.
- **Upstream Webxtract Harnesses**: **45/45** rich tests + **32/32** core/release/real-world tests + **13/13** character-exact platform & rich extension checks.
- **320-Page Adversarial Fuzz (`parity.mjs`, seed 103 via `--jsonl`)**: **320/320** exact on `isArticle`, `confidence`, `title`, `publishedAt`, and `bodyBlockIds`; **318/320** `authors`; **4.46×** faster end-to-end.
- **Native Formal Verification (`k v0.9.3`, `k verify kxtract.k --solver builtin --stats`)**: **26/26** SMT-verified production contracts (`counterexamples=0`, `vacuous=0`, `weak_spec=0`, `unknown=0`, `failed=0`, `assumed_ffi=0`), covering input length validation, HTML5 C1 Unicode scalar safety, GBDT checkpoint bounds & preorder traversal, Gregorian calendar & interval overlap invariants, hex nibble decoding, table span/cell budgets, code fences, heading bounds, and recursion depth guards.

---

## CLI Reference

```text
Usage: kxtract [file.html | -] [--url URL] [--formats text,markdown,html]
               [--json | --markdown | --text | --jsonl] [--bench N] [--version]
```

| Flag | Description |
| :--- | :--- |
| `file.html` / `-` | Input HTML file path, or `-` / omitted to read from `stdin`. |
| `--url URL` | Base URL for resolving relative links, images, domain, and path dates. |
| `--formats LIST` | Comma-separated subset of `text`, `markdown`, `html` (default: `text`). |
| `--json` | Emit structured JSON output (default). |
| `--markdown`, `-m` | Emit plain Markdown to `stdout`. |
| `--text`, `-t` | Emit plain extracted body text to `stdout`. |
| `--jsonl` | Stream newline-delimited JSON records `{"html":"...","url":"...","formats":"..."}` from `stdin` or file, emitting one JSON result/error per line with zero per-doc buffer reallocation. |
| `--bench N` | Run `N` repeated extractions on the input and print wall-time latency. |
| `--version`, `-V` | Print `kxtract 0.1.0`. |

---

## Development & Verification

Requires [klang](https://github.com/kense-labs/klang) `>= 0.8.3` (verified on `v0.9.3`):

```sh
# 1. Run all 37 pure-K tests
k test

# 2. Run native SMT formal verification (26/26 obligations)
k verify kxtract.k --solver builtin --stats

# 3. Build optimized CLI binary
k build src/cli.k -O3 -o build/kxtract
```

---

## License & Attribution

`kxtract` is licensed under the **[MIT License](LICENSE)** — Copyright (c) 2026 Kense Labs.

The embedded v10.4 quantized 8-forest GBDT architecture, model weights (`src/weights.k`), and extraction specifications are derived from [Webxtract](https://github.com/taehnkim/webxtract) (Copyright (c) 2026 Tae Kim, MIT License). See [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) for details.
