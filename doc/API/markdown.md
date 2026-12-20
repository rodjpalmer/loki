# API — `loki:markdown`

CommonMark Markdown parsing, AST traversal, and multi-format rendering (HTML, XML, LaTeX, man/groff, normalized CommonMark, plain text, and styled ANSI terminal output). Backed by Odin's statically-linked `vendor:commonmark` (`cmark_static.lib`); zero extra DLLs; thread-safe for `spawn` workers; registered in both `loki` and `loki-cli`. Source of truth: [`loki/markdown/markdown.odin`](../../loki/markdown/markdown.odin).

```c
import "loki:markdown";
```

## Direct Conversions

| Signature | Notes |
|---|---|
| `string to_html(string md, bool unsafe = false, bool smart = false)` | Renders CommonMark to an HTML fragment (`unsafe = false` strips raw HTML and `javascript:` links; `smart = true` enables curly quotes and em/en dashes) |
| `string to_xml(string md)` | Renders CommonMark XML AST |
| `string to_latex(string md, int width = 0)` | Renders LaTeX (`width = 0` disables soft-wrapping) |
| `string to_man(string md, int width = 0)` | Renders a groff man page fragment |
| `string format(string md, int width = 80)` | Normalizes and word-wraps CommonMark |
| `string to_plain(string md)` | Strips Markdown syntax to plain text |
| `string to_ansi(string md, int width = 80, bool color = true)` | Renders word-wrapped terminal output with colored headings, bold/italic/code spans, indented blockquotes, lists, rules, and boxed code blocks (`color = false` emits clean monochrome text with no escape codes) |

## AST Parsing (`parse`)

| Signature | Notes |
|---|---|
| `Node parse(string md, bool smart = false)` | Parses `md` into a `Node` tree rooted at `NodeKind.Document` |

### `class Node`

| Field / Method | Notes |
|---|---|
| `NodeKind kind` | `Document`, `BlockQuote`, `List`, `Item`, `CodeBlock`, `HtmlBlock`, `CustomBlock`, `Paragraph`, `Heading`, `ThematicBreak`, `Text`, `SoftBreak`, `LineBreak`, `Code`, `HtmlInline`, `CustomInline`, `Emph`, `Strong`, `Link`, `Image` |
| `string text` | Literal content for `Text`, `Code`, `CodeBlock`, `HtmlBlock`, `HtmlInline` |
| `string url`, `string title` | Destination and optional title for `Link` and `Image` |
| `string info` | Fence info / language tag for `CodeBlock` (e.g. `"loki"`, `"c"`) |
| `int level` | Heading level (`1..6`) for `Heading` |
| `ListKind list_kind`, `int list_start`, `bool tight` | List metadata (`.Bullet` / `.Ordered`) for `List` |
| `int start_line`, `int end_line` | 1-based source line span |
| `Node[] children` | Child nodes in document order |
| `string plain_text()` | Concatenates visible text in this subtree |
| `Node[] headings()` | All `Heading` nodes in this subtree (in document order) |
| `Node[] links()` | All `Link` nodes in this subtree (in document order) |

### Example

```c
import "loki:markdown";

void main() {
    string md = "# Guide\n\nUse **Loki** for *fast* scripting.\n\n- [Docs](https://example.com)\n";
    print(markdown.to_ansi(md, 72));

    markdown.Node doc = markdown.parse(md);
    for (markdown.Node h : doc.headings()) {
        print("H" + string(h.level), h.plain_text());
    }
    for (markdown.Node l : doc.links()) {
        print(l.plain_text(), "->", l.url);
    }
}
```
