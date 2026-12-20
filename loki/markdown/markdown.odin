// loki/markdown: CommonMark Markdown parsing and multi-format rendering
// backed by Odin's statically-linked vendor:commonmark (zero extra DLLs).
package loki_markdown

import "core:c"
import "core:fmt"
import "core:strings"
import cmark "vendor:commonmark"
import loki ".."

MODULE :: `
// loki:markdown - CommonMark parsing, AST traversal, and multi-format rendering
// (HTML, XML, LaTeX, man/groff, normalized CommonMark, plain text, and ANSI).
//
//     import "loki:markdown";
//     string html = markdown.to_html("# Hello **Loki**");
//     print(markdown.to_ansi("# Hello\n- fast\n- typed"));
//     markdown.Node doc = markdown.parse("# Title\nSee [Loki](https://example.com)");

enum NodeKind {
    None,
    Document,
    BlockQuote,
    List,
    Item,
    CodeBlock,
    HtmlBlock,
    CustomBlock,
    Paragraph,
    Heading,
    ThematicBreak,
    Text,
    SoftBreak,
    LineBreak,
    Code,
    HtmlInline,
    CustomInline,
    Emph,
    Strong,
    Link,
    Image,
}

enum ListKind {
    None,
    Bullet,
    Ordered,
}

class Node {
    NodeKind kind;
    string   text;        // Text, Code, CodeBlock, HtmlBlock, HtmlInline
    string   url;         // Link, Image
    string   title;       // Link, Image
    string   info;        // CodeBlock fence info/language (e.g. "loki", "c")
    int      level;       // Heading level (1..6)
    ListKind list_kind;   // List: .Bullet or .Ordered
    int      list_start;  // Ordered list starting number
    bool     tight;       // Tight vs loose list
    int      start_line;
    int      end_line;
    Node[]   children;

    string plain_text() {
        return __node_plain(this);
    }

    Node[] headings() {
        Node[] out;
        return __collect_kind(this, NodeKind.Heading, out);
    }

    Node[] links() {
        Node[] out;
        return __collect_kind(this, NodeKind.Link, out);
    }
}

string __node_plain(Node n) {
    if (n == null) return "";
    switch (n.kind) {
        case .Text, .Code, .CodeBlock:
            return n.text;
        case .SoftBreak:
            return " ";
        case .LineBreak:
            return "\n";
    }
    string[] parts;
    for (Node ch : n.children) {
        string s = __node_plain(ch);
        if (s.len > 0) parts.push(s);
    }
    string sep = "";
    if (n.kind == .Document || n.kind == .BlockQuote || n.kind == .List || n.kind == .Item) {
        sep = "\n";
    }
    string out = "";
    for (int i, string p : parts) {
        if (i > 0 && sep.len > 0) out = out + sep;
        out = out + p;
    }
    return out;
}

Node[] __collect_kind(Node n, NodeKind want, Node[] out) {
    if (n == null) return out;
    if (n.kind == want) out.push(n);
    for (Node ch : n.children) out = __collect_kind(ch, want, out);
    return out;
}

extern string to_html(string md, bool unsafe = false, bool smart = false);
extern string to_xml(string md);
extern string to_latex(string md, int width = 0);
extern string to_man(string md, int width = 0);
extern string format(string md, int width = 80);
extern string to_plain(string md);
extern string to_ansi(string md, int width = 80, bool color = true);
extern Node   parse(string md, bool smart = false);
`

register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:markdown", MODULE)

	loki.vm_bind(vm, "markdown.to_html", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		opts := cmark.Options{.Validate_UTF8}
		if loki.as_bool(a[1]) do opts += {.Unsafe}
		if loki.as_bool(a[2]) do opts += {.Smart}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		res := cmark.render_html(doc, opts)
		if res == nil do return loki.vm_string(vm, "")
		defer cmark.free(res)
		return loki.vm_string(vm, string(res))
	})

	loki.vm_bind(vm, "markdown.to_xml", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		res := cmark.render_xml(doc, opts)
		if res == nil do return loki.vm_string(vm, "")
		defer cmark.free(res)
		return loki.vm_string(vm, string(res))
	})

	loki.vm_bind(vm, "markdown.to_latex", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		width := c.int(max(loki.as_int(a[1]), 0))
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		res := cmark.render_latex(doc, opts, width)
		if res == nil do return loki.vm_string(vm, "")
		defer cmark.free(res)
		return loki.vm_string(vm, string(res))
	})

	loki.vm_bind(vm, "markdown.to_man", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		width := c.int(max(loki.as_int(a[1]), 0))
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		res := cmark.render_man(doc, opts, width)
		if res == nil do return loki.vm_string(vm, "")
		defer cmark.free(res)
		return loki.vm_string(vm, string(res))
	})

	loki.vm_bind(vm, "markdown.format", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		width := c.int(max(loki.as_int(a[1]), 0))
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		res := cmark.render_commonmark(doc, opts, width)
		if res == nil do return loki.vm_string(vm, "")
		defer cmark.free(res)
		return loki.vm_string(vm, string(res))
	})

	loki.vm_bind(vm, "markdown.to_plain", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		b := strings.builder_make(context.temp_allocator)
		render_plain_node(&b, doc)
		return loki.vm_string(vm, strings.trim_right(strings.to_string(b), "\n"))
	})

	loki.vm_bind(vm, "markdown.to_ansi", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		width := int(loki.as_int(a[1]))
		if width <= 0 do width = 80
		color := loki.as_bool(a[2])
		opts := cmark.Options{.Validate_UTF8}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_string(vm, "")
		defer cmark.node_free(doc)
		r := Ansi_Renderer{
			b     = strings.builder_make(context.temp_allocator),
			width = max(width, 20),
			color = color,
		}
		render_ansi_block(&r, doc, "", "", 0)
		return loki.vm_string(vm, strings.trim_right(strings.to_string(r.b), "\n"))
	})

	loki.vm_bind(vm, "markdown.parse", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		md := loki.as_string(a[0])
		opts := cmark.Options{.Validate_UTF8}
		if loki.as_bool(a[1]) do opts += {.Smart}
		doc := cmark.parse_document_from_string(md, opts)
		if doc == nil do return loki.vm_new_struct(vm, "markdown.Node")
		defer cmark.node_free(doc)
		return build_loki_node(vm, doc)
	})
}

// --- AST conversion -------------------------------------------------------------------------

@(private="file")
cstr_or_empty :: #force_inline proc(s: cstring) -> string {
	return string(s) if s != nil else ""
}

@(private="file")
build_loki_node :: proc(vm: ^loki.VM, n: ^cmark.Node) -> loki.Value {
	v := loki.vm_new_struct(vm, "markdown.Node")
	kind := cmark.node_get_type(n)
	loki.struct_set(v, "kind", loki.int_value(i64(kind)))
	loki.struct_set(v, "start_line", loki.int_value(i64(cmark.node_get_start_line(n))))
	loki.struct_set(v, "end_line", loki.int_value(i64(cmark.node_get_end_line(n))))

	#partial switch kind {
	case .Text, .Code, .HTML_Block, .HTML_Inline:
		loki.struct_set(v, "text", loki.vm_string(vm, cstr_or_empty(cmark.node_get_literal(n))))
	case .Code_Block:
		loki.struct_set(v, "text", loki.vm_string(vm, cstr_or_empty(cmark.node_get_literal(n))))
		loki.struct_set(v, "info", loki.vm_string(vm, cstr_or_empty(cmark.node_get_fence_info(n))))
	case .Heading:
		loki.struct_set(v, "level", loki.int_value(i64(cmark.node_get_heading_level(n))))
	case .List:
		loki.struct_set(v, "list_kind", loki.int_value(i64(cmark.node_get_list_type(n))))
		loki.struct_set(v, "list_start", loki.int_value(i64(cmark.node_get_list_start(n))))
		loki.struct_set(v, "tight", loki.bool_value(bool(cmark.node_get_list_tight(n))))
	case .Link, .Image:
		loki.struct_set(v, "url", loki.vm_string(vm, cstr_or_empty(cmark.node_get_url(n))))
		loki.struct_set(v, "title", loki.vm_string(vm, cstr_or_empty(cmark.node_get_title(n))))
	}

	children := make([dynamic]loki.Value, context.temp_allocator)
	for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
		append(&children, build_loki_node(vm, ch))
	}
	loki.struct_set(v, "children", loki.vm_new_slice(vm, "markdown.Node", children[:]))
	return v
}

// --- Plain text rendering -------------------------------------------------------------------

@(private="file")
render_plain_node :: proc(b: ^strings.Builder, n: ^cmark.Node) {
	kind := cmark.node_get_type(n)
	#partial switch kind {
	case .Document, .Block_Quote, .List, .Item:
		for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
			render_plain_node(b, ch)
		}
	case .Heading, .Paragraph:
		for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
			render_plain_node(b, ch)
		}
		strings.write_string(b, "\n\n")
	case .Code_Block:
		lit := cstr_or_empty(cmark.node_get_literal(n))
		strings.write_string(b, strings.trim_right(lit, "\n"))
		strings.write_string(b, "\n\n")
	case .Thematic_Break:
		strings.write_string(b, "---\n\n")
	case .Text, .Code:
		strings.write_string(b, cstr_or_empty(cmark.node_get_literal(n)))
	case .Soft_Break:
		strings.write_byte(b, ' ')
	case .Line_Break:
		strings.write_byte(b, '\n')
	case .Emph, .Strong, .Link, .Image:
		for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
			render_plain_node(b, ch)
		}
	}
}

// --- ANSI terminal rendering ----------------------------------------------------------------

@(private="file")
Ansi_Renderer :: struct {
	b:     strings.Builder,
	width: int,
	color: bool,
}

@(private="file")
ansi_code :: #force_inline proc(r: ^Ansi_Renderer, seq: string) {
	if r.color do strings.write_string(&r.b, seq)
}

@(private="file")
Inline_Span :: struct {
	text:  string,
	style: u8, // bit0 bold, bit1 italic, bit2 code, bit3 underline, bit4 dim
}

@(private="file")
collect_inlines :: proc(n: ^cmark.Node, style: u8, out: ^[dynamic]Inline_Span) {
	for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
		kind := cmark.node_get_type(ch)
		#partial switch kind {
		case .Text:
			append(out, Inline_Span{cstr_or_empty(cmark.node_get_literal(ch)), style})
		case .Code:
			append(out, Inline_Span{cstr_or_empty(cmark.node_get_literal(ch)), style | 4})
		case .Soft_Break:
			append(out, Inline_Span{" ", style})
		case .Line_Break:
			append(out, Inline_Span{"\n", style})
		case .Strong:
			collect_inlines(ch, style | 1, out)
		case .Emph:
			collect_inlines(ch, style | 2, out)
		case .Link:
			before := len(out)
			collect_inlines(ch, style | 8, out)
			url := cstr_or_empty(cmark.node_get_url(ch))
			if url != "" {
				// Don't repeat URL if the link text already equals the URL
				same := len(out) == before + 1 && out[before].text == url
				if !same {
					append(out, Inline_Span{fmt.tprintf(" (%s)", url), style | 16})
				}
			}
		case .Image:
			append(out, Inline_Span{"[", style | 16})
			collect_inlines(ch, style | 2, out)
			url := cstr_or_empty(cmark.node_get_url(ch))
			if url != "" {
				append(out, Inline_Span{fmt.tprintf(": %s]", url), style | 16})
			} else {
				append(out, Inline_Span{"]", style | 16})
			}
		}
	}
}

@(private="file")
write_styled_text :: proc(r: ^Ansi_Renderer, text: string, style: u8) {
	if len(text) == 0 do return
	if !r.color || style == 0 {
		strings.write_string(&r.b, text)
		return
	}
	if (style & 1) != 0 do strings.write_string(&r.b, "\x1b[1m")
	if (style & 2) != 0 do strings.write_string(&r.b, "\x1b[3m")
	if (style & 4) != 0 do strings.write_string(&r.b, "\x1b[33m")
	if (style & 8) != 0 do strings.write_string(&r.b, "\x1b[4;36m")
	if (style & 16) != 0 do strings.write_string(&r.b, "\x1b[2m")
	strings.write_string(&r.b, text)
	strings.write_string(&r.b, "\x1b[0m")
}

@(private="file")
visible_len :: proc(s: string) -> int {
	n := 0
	in_esc := false
	for r in s {
		if in_esc {
			if r == 'm' do in_esc = false
			continue
		}
		if r == '\x1b' {
			in_esc = true
			continue
		}
		n += 1
	}
	return n
}

@(private="file")
write_wrapped_inlines :: proc(r: ^Ansi_Renderer, spans: []Inline_Span, first_prefix, cont_prefix: string) {
	first_w := visible_len(first_prefix)
	cont_w := visible_len(cont_prefix)
	limit := max(r.width - cont_w, 16)
	col := 0
	started := false

	start_line :: proc(r: ^Ansi_Renderer, first_prefix, cont_prefix: string, started: ^bool, col: ^int) {
		if !started^ {
			strings.write_string(&r.b, first_prefix)
			started^ = true
		} else {
			strings.write_byte(&r.b, '\n')
			strings.write_string(&r.b, cont_prefix)
		}
		col^ = 0
	}

	_ = first_w
	start_line(r, first_prefix, cont_prefix, &started, &col)

	for sp in spans {
		if sp.text == "\n" {
			start_line(r, first_prefix, cont_prefix, &started, &col)
			continue
		}
		// Split into whitespace & non-whitespace tokens for clean word wrap
		s := sp.text
		i := 0
		for i < len(s) {
			if s[i] == ' ' || s[i] == '\t' {
				j := i
				for j < len(s) && (s[j] == ' ' || s[j] == '\t') do j += 1
				if col > 0 && col < limit {
					write_styled_text(r, " ", sp.style)
					col += 1
				}
				i = j
			} else {
				j := i
				for j < len(s) && s[j] != ' ' && s[j] != '\t' && s[j] != '\n' do j += 1
				word := s[i:j]
				wlen := visible_len(word)
				if col > 0 && col + wlen > limit {
					start_line(r, first_prefix, cont_prefix, &started, &col)
				}
				write_styled_text(r, word, sp.style)
				col += wlen
				i = j
			}
		}
	}
	strings.write_byte(&r.b, '\n')
}

@(private="file")
render_ansi_block :: proc(r: ^Ansi_Renderer, n: ^cmark.Node, first_prefix, cont_prefix: string, list_depth: int) {
	kind := cmark.node_get_type(n)
	#partial switch kind {
	case .Document:
		for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
			render_ansi_block(r, ch, first_prefix, cont_prefix, list_depth)
		}

	case .Heading:
		level := int(cmark.node_get_heading_level(n))
		spans := make([dynamic]Inline_Span, context.temp_allocator)
		collect_inlines(n, 0, &spans)
		plain_b := strings.builder_make(context.temp_allocator)
		for sp in spans do strings.write_string(&plain_b, sp.text)
		title := strings.to_string(plain_b)

		strings.write_string(&r.b, first_prefix)
		if r.color {
			switch level {
			case 1: strings.write_string(&r.b, "\x1b[1;96m")
			case 2: strings.write_string(&r.b, "\x1b[1;36m")
			case 3: strings.write_string(&r.b, "\x1b[1;33m")
			case:   strings.write_string(&r.b, "\x1b[1;35m")
			}
			strings.write_string(&r.b, title)
			strings.write_string(&r.b, "\x1b[0m\n")
		} else {
			for _ in 0 ..< level do strings.write_byte(&r.b, '#')
			strings.write_byte(&r.b, ' ')
			strings.write_string(&r.b, title)
			strings.write_byte(&r.b, '\n')
		}
		if level == 1 || level == 2 {
			strings.write_string(&r.b, cont_prefix)
			ansi_code(r, "\x1b[2;36m")
			rule_len := clamp(visible_len(title), 4, max(r.width - visible_len(cont_prefix), 4))
			ch_str := "═" if level == 1 else "─"
			for _ in 0 ..< rule_len do strings.write_string(&r.b, ch_str)
			ansi_code(r, "\x1b[0m")
			strings.write_byte(&r.b, '\n')
		}
		strings.write_byte(&r.b, '\n')

	case .Paragraph:
		spans := make([dynamic]Inline_Span, context.temp_allocator)
		collect_inlines(n, 0, &spans)
		write_wrapped_inlines(r, spans[:], first_prefix, cont_prefix)
		parent := cmark.node_parent(n)
		in_tight := parent != nil && cmark.node_get_type(parent) == .Item &&
			cmark.node_parent(parent) != nil && bool(cmark.node_get_list_tight(cmark.node_parent(parent)))
		if !in_tight do strings.write_byte(&r.b, '\n')

	case .Block_Quote:
		bar := "\x1b[2;36m│ \x1b[0m" if r.color else "| "
		qp_first := fmt.tprintf("%s%s", first_prefix, bar)
		qp_cont  := fmt.tprintf("%s%s", cont_prefix, bar)
		first := true
		for ch := cmark.node_first_child(n); ch != nil; ch = cmark.node_next(ch) {
			render_ansi_block(r, ch, qp_first if first else qp_cont, qp_cont, list_depth)
			first = false
		}

	case .List:
		lkind := cmark.node_get_list_type(n)
		idx := int(cmark.node_get_list_start(n))
		if idx <= 0 do idx = 1
		tight := bool(cmark.node_get_list_tight(n))
		bullets := [3]string{"•", "◦", "▪"}
		bul := bullets[list_depth % len(bullets)]
		for item := cmark.node_first_child(n); item != nil; item = cmark.node_next(item) {
			marker: string
			indent: string
			if lkind == .Ordered {
				num_str := fmt.tprintf("%d. ", idx)
				marker = fmt.tprintf("\x1b[36m%s\x1b[0m", num_str) if r.color else num_str
				indent = strings.repeat(" ", len(num_str), context.temp_allocator)
				idx += 1
			} else {
				marker = fmt.tprintf("\x1b[36m%s \x1b[0m", bul) if r.color else "* "
				indent = "  "
			}
			ip_first := fmt.tprintf("%s%s", cont_prefix, marker)
			ip_cont  := fmt.tprintf("%s%s", cont_prefix, indent)
			first := true
			for ch := cmark.node_first_child(item); ch != nil; ch = cmark.node_next(ch) {
				render_ansi_block(r, ch, ip_first if first else ip_cont, ip_cont, list_depth + 1)
				first = false
			}
		}
		if tight && list_depth == 0 do strings.write_byte(&r.b, '\n')

	case .Code_Block:
		info := strings.trim_space(cstr_or_empty(cmark.node_get_fence_info(n)))
		code := strings.trim_right(cstr_or_empty(cmark.node_get_literal(n)), "\n")
		bar_w := max(min(r.width - visible_len(cont_prefix) - 4, 60), 12)

		strings.write_string(&r.b, first_prefix)
		ansi_code(r, "\x1b[2m")
		if info != "" {
			strings.write_string(&r.b, "┌─ ")
			ansi_code(r, "\x1b[0;33m")
			strings.write_string(&r.b, info)
			ansi_code(r, "\x1b[0;2m")
			strings.write_byte(&r.b, ' ')
			rem := max(bar_w - visible_len(info) - 3, 2)
			for _ in 0 ..< rem do strings.write_string(&r.b, "─")
		} else {
			strings.write_string(&r.b, "┌")
			for _ in 0 ..< bar_w do strings.write_string(&r.b, "─")
		}
		ansi_code(r, "\x1b[0m")
		strings.write_byte(&r.b, '\n')

		rest := code
		for line in strings.split_lines_iterator(&rest) {
			strings.write_string(&r.b, cont_prefix)
			ansi_code(r, "\x1b[2m")
			strings.write_string(&r.b, "│ ")
			ansi_code(r, "\x1b[0;93m")
			strings.write_string(&r.b, line)
			ansi_code(r, "\x1b[0m")
			strings.write_byte(&r.b, '\n')
		}

		strings.write_string(&r.b, cont_prefix)
		ansi_code(r, "\x1b[2m")
		strings.write_string(&r.b, "└")
		for _ in 0 ..< bar_w do strings.write_string(&r.b, "─")
		ansi_code(r, "\x1b[0m")
		strings.write_string(&r.b, "\n\n")

	case .Thematic_Break:
		strings.write_string(&r.b, first_prefix)
		ansi_code(r, "\x1b[2m")
		rule_w := max(r.width - visible_len(cont_prefix), 10)
		for _ in 0 ..< rule_w do strings.write_string(&r.b, "─")
		ansi_code(r, "\x1b[0m")
		strings.write_string(&r.b, "\n\n")
	}
}
