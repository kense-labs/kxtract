# kxtract

[English](README.md) | 简体中文 · [Releases](https://github.com/kense-labs/kxtract/releases/latest) · [CI](https://github.com/kense-labs/kxtract/actions/workflows/ci.yml) · [MIT 协议](LICENSE)

**100% 纯 K 语言原生机器学习网页正文、元数据、Markdown 与安全 HTML 提取引擎** —— 以 **81.4 MB/s** 的原生吞吐将原始 HTML 转换为干净正文、结构化 Markdown 或防 XSS HTML，**零运行时依赖、零浏览器/JS 执行，内置 26 条 SMT 形式化验证合约**。

---

## 为什么选择 kxtract？

从现代网页中高质量提取正文和富媒体内容，传统方案往往陷入两难：
- **无头浏览器方案**资源占用高、启动慢，且存在执行不可信页面 JavaScript 的安全风险。
- **正则 / Readability 规则方案**难以应对 React 流式 SSR（`$RC`/`$RS`）、复杂表格、数学公式、脚注、Callout 提示框与嵌套讨论串。
- **JS / Python 提取管线**依赖重型运行时与大量第三方包，高并发批处理下受限于 GC 停顿与解析开销。

`kxtract` 以**单一原生二进制 + 纯 K 包**（`klang >= 0.8.3`，零 `vendor/`，零 C/FFI）同时解决性能、准确度与可验证性：

| 维度 | kxtract（纯 K `-O3`） | 参考 JS 实现（[Webxtract](https://github.com/taehnkim/webxtract)） |
| :--- | :--- | :--- |
| **运行时与依赖** | 单一原生二进制、**0 外部依赖**、`assumed_ffi=0` | Node.js / V8 运行时 + JS Bundle |
| **纯文本吞吐（9 篇真实网页，721.5 KB）** | **8.86 ms**（**81.4 MB/s**） | 16.97 ms（42.5 MB/s） |
| **富文档 Markdown + HTML 吞吐** | **16.27 ms**（**44.3 MB/s**，**快 2.61×**） | 42.39 ms（17.0 MB/s） |
| **320 页流式批处理（`--jsonl`）** | **17.8 ms**（**快 4.46×**，含进程启动） | 79.2 ms（进程内） |
| **真实网页一致率（9 篇）** | **9/9** 元数据完全一致，**8/9** `bodyF1 = 100.00%` | 参考基线（v10.4） |
| **形式化验证** | **26/26** SMT 证明合约（`k verify --solver builtin`） | 无 |

---

## 30 秒快速开始

### 1. 下载预编译二进制（macOS arm64 / Linux x64 / Linux arm64）

从 [GitHub Releases](https://github.com/kense-labs/kxtract/releases/latest) 下载对应平台压缩包：

```sh
# 示例：macOS Apple Silicon（Linux 请替换为 linux-x64 或 linux-arm64）
curl -fsSLO https://github.com/kense-labs/kxtract/releases/download/v0.1.0/kxtract-v0.1.0-macos-arm64.tar.gz
tar xzf kxtract-v0.1.0-macos-arm64.tar.gz
./kxtract-v0.1.0-macos-arm64/kxtract --version
```

### 2. 或从源码编译（纯 K）

```sh
git clone https://github.com/kense-labs/kxtract.git
cd kxtract
k build src/cli.k -O3 -o build/kxtract
```

### 3. 提取你的第一篇网页

```sh
# 快速正文与元数据 JSON（默认模式）
./build/kxtract page.html --url https://example.org/post

# 直接输出干净的 Markdown 到标准输出
./build/kxtract page.html --url https://example.org/post --markdown

# 输出完整富文档 JSON（正文 + Markdown + 白名单 HTML + 图片/代码/公式/脚注）
./build/kxtract page.html --url https://example.org/post --formats text,markdown,html --json

# 高吞吐流式 JSONL 批处理（跨文档零重分配复用缓冲区）
cat pages.jsonl | ./build/kxtract --jsonl --formats text,markdown,html
```

### 4. 作为纯 K 库集成

在 `k.kcl` 中声明依赖：

```kcl
dependencies {
    kxtract = { git = "https://github.com/kense-labs/kxtract", tag = "v0.1.0" }
}
```

在纯 K 代码中调用：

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

## 输入 → 输出示例

输入原始 HTML：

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

执行 `kxtract - --url https://example.org/post --formats text,markdown,html --json`，自动剥离导航噪音、完成 8 组量化 GBDT 森林推理，并输出：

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

## 架构与核心能力

```text
原始 HTML
  ├─► 1. 预裁剪与 React SSR 静态还原（$RC / $RS 插槽拼接，零 JS 执行）
  ├─► 2. 流式 HTML5 DOM 解析（2,231 个命名实体、相邻文本合并、位掩码上下文）
  ├─► 3. 特征提取 + 8 组量化 GBDT 森林（内嵌 10,434 字节 v10.4 权重检查点）
  │        └─► page · title · author · date · root · semantic · structure · complete
  └─► 4. 双路径输出引擎
           ├─► 极速文本路径：isArticle、标题、作者、ISO 发布日期、正文与置信度
           └─► 富文档路径：统一 (plain, md) 渲染 → Markdown + 防 XSS 白名单 HTML
```

### 富文档与平台覆盖
- **技术博客与长文**：`spanRange` 裁剪、UI/标签页/轮播/纯锚点目录清理、Obsidian/GFM Callout（`data-callout` / `admonition` / `alert-*`）、信件/邮件块（`.letter-body` / `.email-meta` / `.letter-footer`）、Steam `data-partnereventstore` BBCode、4 列代码 Tab 预览。
- **表格、图表与矢量图**：语义 HTML/ARIA/CSS-Grid 表格（含 `1..1000` 跨度钳制与 10 万单元格预算保护）、GFM 管道表兜底编译、静态 SVG 白名单净化与 Tailwind/CSS 变量配色解析、SVG 显式图表数据与关联标签对比表恢复。
- **数学公式与引文脚注**：支持 MathML、MathJax、KaTeX、CodeCogs、Google Charts 与 `/formula/` 方程图像；支持 LaTeXML、双向互链、编号脚注与 `webpage-citation-pill` 引用脚注。
- **讨论串与邮件线程**：内置 **Hacker News**（缩进分层评论树与首页）、**Old Reddit**（递归嵌套评论）、**GitHub Issue 正文与 PR 时间线评论**、**Mastodon**（线程与卡片）、**Gmail**（邮件串与引用裁剪）、**Twitter/X** 与 **ChatGPT** 专用提取器。
- **安全 HTML 编译**：基于白名单的 XSS 安全编译器，支持真正递归嵌套 `<blockquote>` 与多层/混合 `<ul>`/`<ol>`（深度守卫 `< 32`）。

---

## 实测基准与一致率验证

### 1. 9 篇真实网页差分一致率与性能对比（`-O3` vs Webxtract JS）

| 样例网页 | HTML 大小 | 元数据对比 | `bodyF1` / `mdF1` / `htmlF1` | 纯文本（K vs JS） | 富文档（K vs JS） |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `article.html` | 0.8 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 0.019 vs 0.149 ms（**7.87×**） | 0.021 vs 0.133 ms（**6.36×**） |
| `blog.cloudflare.com`\* | 150.8 KB | 完全一致 | `99.43% / 99.46% / 99.44%` | 1.031 vs 2.127 ms（**2.06×**） | 1.685 vs 3.788 ms（**2.25×**） |
| `www.completelydelicious.com` | 90.2 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 1.502 vs 2.809 ms（**1.87×**） | 2.190 vs 4.047 ms（**1.85×**） |
| `sustainabilitynews.substack.com` | 41.6 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 0.526 vs 0.883 ms（**1.68×**） | 0.943 vs 2.021 ms（**2.14×**） |
| `stephenbayphotography.com` | 20.9 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 0.330 vs 0.544 ms（**1.65×**） | 0.502 vs 1.392 ms（**2.77×**） |
| `pmc.ncbi.nlm.nih.gov` | 95.8 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 1.065 vs 2.047 ms（**1.92×**） | 2.240 vs 6.288 ms（**2.81×**） |
| `paulgraham.com` | 7.7 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 0.086 vs 0.256 ms（**2.97×**） | 0.146 vs 0.534 ms（**3.65×**） |
| `www.anthropic.com` | 129.9 KB | 完全一致 | `100.00% / 100.00% / 100.00%` | 1.702 vs 3.552 ms（**2.09×**） | 2.797 vs 7.074 ms（**2.53×**） |
| `gwern.net` | 183.8 KB | 完全一致 | `100.00% / 99.99% / 99.74%` | 2.598 vs 4.605 ms（**1.77×**） | 5.749 vs 17.118 ms（**2.98×**） |
| **合计（9 页）** | **721.5 KB** | **9/9 完全一致** | **8/9 达到 100.00% `bodyF1`** | **8.86 vs 16.97 ms（1.92×）** | **16.27 vs 42.39 ms（2.61×）** |

_\* `blog.cloudflare.com` 主动剥离标题中的 `Copy link` 锚点噪音，输出更干净的 Markdown。_

### 2. 测试矩阵与纯 K 原生形式化验证
- **纯 K 原生测试套件（`k test`）**：9 个测试文件共 **37/37** 通过（0 警告）。
- **上游 Webxtract 评测套件**：**45/45** 富文档测试 + **32/32** 核心/发布/真实文章测试 + **13/13** 平台与富文档扩展字符级完全一致。
- **320 页对抗 Fuzz（`parity.mjs`, seed 103 经 `--jsonl`）**：`isArticle`、`confidence`、`title`、`publishedAt`、`bodyBlockIds` 全部 **320/320** 完全一致，`authors` **318/320**，端到端提速 **4.46×**。
- **纯 K 原生形式化验证（`k v0.9.3`，`k verify kxtract.k --solver builtin --stats`）**：**26/26** 生产合约全部通过内置 SMT 求解器验证（`counterexamples=0`、`vacuous=0`、`weak_spec=0`、`unknown=0`、`failed=0`、`assumed_ffi=0`），覆盖输入长度校验、HTML5 C1 Unicode 标量安全、GBDT 量化权重与前序遍历边界、格里高利历与区间重叠不变量、十六进制解码、表格跨度与单元格预算、代码围栏、标题级别与递归深度守卫。

---

## CLI 参数参考

```text
Usage: kxtract [file.html | -] [--url URL] [--formats text,markdown,html]
               [--json | --markdown | --text | --jsonl] [--bench N] [--version]
```

| 参数 | 说明 |
| :--- | :--- |
| `file.html` / `-` | 输入 HTML 文件路径；传 `-` 或省略则从 `stdin` 读取。 |
| `--url URL` | 页面基准 URL，用于解析相对链接、图片地址、域名及路径日期。 |
| `--formats LIST` | 逗号分隔的输出格式子集：`text`、`markdown`、`html`（默认 `text`）。 |
| `--json` | 输出结构化 JSON（默认）。 |
| `--markdown`, `-m` | 直接输出纯 Markdown 文本到 `stdout`。 |
| `--text`, `-t` | 直接输出纯正文文本到 `stdout`。 |
| `--jsonl` | 流式读取每行 JSON 对象 `{"html":"...","url":"...","formats":"..."}`，跨文档复用缓冲区并逐行输出 JSON 结果或单行错误。 |
| `--bench N` | 对输入重复执行 `N` 次提取并输出平均耗时统计。 |
| `--version`, `-V` | 打印版本号 `kxtract 0.1.0`。 |

---

## 本地开发与验证

依赖 [klang](https://github.com/kense-labs/klang) `>= 0.8.3`（已在 `v0.9.3` 上完整验证）：

```sh
# 1. 运行全部 37 项纯 K 测试
k test

# 2. 运行原生 SMT 形式化验证（26/26 合约）
k verify kxtract.k --solver builtin --stats

# 3. 编译 -O3 发布二进制
k build src/cli.k -O3 -o build/kxtract
```

---

## 开源协议与致谢

`kxtract` 采用 **[MIT 开源协议](LICENSE)** —— Copyright (c) 2026 Kense Labs。

内嵌 v10.4 量化 8 森林 GBDT 模型架构、权重检查点（`src/weights.k`）与提取规范源自 [Webxtract](https://github.com/taehnkim/webxtract)（Copyright (c) 2026 Tae Kim，MIT 协议），详见 [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt)。
