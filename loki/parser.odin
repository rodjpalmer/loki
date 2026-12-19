package loki

import "core:fmt"
import "core:strings"

// ---------------------------------------------------------------------------
// AST
// ---------------------------------------------------------------------------

Node_Kind :: enum u8 {
	// expressions
	Int_Lit, Float_Lit, Str_Lit, Bool_Lit, Null_Lit, Char_Lit,
	Ident, This, Unary, Binary, Ternary,
	Call, Index, Slice, Member,
	Array_Lit, Struct_Lit, Make, Is,
	Enum_Sel,   // .Member (enum type from context)
	Like,       // a like "pattern"  (bval: case-insensitive)
	Range,      // a .. b in a case label
	Lambda,     // fn(params) -> ret { body }   (fdecl)
	Spawn,      // spawn(a, b)
	Try,        // try a
	Else,       // a else b  |  a else (name) { c }  |  a else return/break/continue (c)
	// statement-only expressions
	Assign, Inc_Dec,
	// statements
	Block, Var_Decl, Expr_Stmt, If, While, For, For_Each,
	Return, Break, Continue,
	Switch,     // a: subject, list: Case nodes
	Case,       // list: labels, names: captures, b: guard, c: body, bval: default
}

// One fat node type keeps the parser and compiler simple.
Node :: struct {
	kind:  Node_Kind,
	line:  int,
	op:    Tok,
	name:  string,
	ival:  i64,
	fval:  f64,
	sval:  string,
	bval:  bool,
	a, b, c, d: ^Node,
	list:  [dynamic]^Node,
	vals:  [dynamic]^Node,  // `key: value` entries of a brace literal (nil when absent)
	names: [dynamic]string, // struct literal designators ("" = positional)
	texpr: ^Type_Expr,
	fdecl: ^Func_Decl, // Lambda
	module: ^Module,   // global Var_Decl: the module it belongs to
}

Type_Expr :: struct {
	name: string,
	dims: int, // number of trailing [] (slice depth)
	line: int,
	key:  ^Type_Expr, // map[key]val
	val:  ^Type_Expr,
	is_fn:  bool,     // fn(params) -> ret
	params: [dynamic]^Type_Expr,
	ret:    ^Type_Expr, // nil = void
	result: bool,       // T!: the type itself or an error
}

Typedef_Decl :: struct {
	name:  string,
	line:  int,
	texpr: ^Type_Expr,
}

Param :: struct {
	name:  string,
	texpr: ^Type_Expr,
	line:  int,
}

Func_Decl :: struct {
	name:      string,
	line:      int,
	ret:       ^Type_Expr,
	params:    [dynamic]Param,
	body:      ^Node, // nil for extern / interface method
	is_extern: bool,
	native:    string, // extern: the plain name, for natives bound without a module prefix
	file:      string,
	module:    ^Module,
}

Struct_Decl :: struct {
	name:    string,
	line:    int,
	fields:  [dynamic]Param,
	methods: [dynamic]^Func_Decl,
}

Iface_Decl :: struct {
	name:    string,
	line:    int,
	fields:  [dynamic]Param,
	methods: [dynamic]^Func_Decl,
}

Enum_Member :: struct {
	name:      string,
	line:      int,
	has_value: bool,
	value:     i64,
}

Enum_Decl :: struct {
	name:    string,
	line:    int,
	members: [dynamic]Enum_Member,
}

File_AST :: struct {
	typedefs: [dynamic]Typedef_Decl,
	enums:   [dynamic]^Enum_Decl,
	structs: [dynamic]^Struct_Decl,
	ifaces:  [dynamic]^Iface_Decl,
	funcs:   [dynamic]^Func_Decl,
	globals: [dynamic]^Node, // top-level Var_Decl nodes
}

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

Parser :: struct {
	toks:          []Token,
	pos:           int,
	file:          string,
	err:           string,
	failed:        bool,
	mod:           ^Module,
	type_names:    ^map[string]bool, // every declared type, by full name ("vec2.Vec2")
	prelude_types: ^map[string]bool, // types from preludes: visible in every module
}

// Parses one module's tokens. Type names were collected beforehand for all
// modules (see module.odin), so `Vec2 v;` and `vec2.Vec2 v;` can be told
// apart from expressions before their declarations are reached.
parse_module :: proc(ast: ^File_AST, m: ^Module, type_names, prelude_types: ^map[string]bool) -> string {
	p := Parser{toks = m.toks[:], file = m.path, mod = m, type_names = type_names, prelude_types = prelude_types}
	for !p.failed && peek(&p).kind != .EOF {
		parse_top_level(&p, ast)
	}
	return p.err
}

// The name a declaration in this module is stored under.
@(private="file")
qual :: proc(p: ^Parser, name: string) -> string {
	if p.mod == nil || p.mod.key == "" do return name
	return fmt.aprintf("%s.%s", p.mod.key, name)
}

@(private="file")
peek :: #force_inline proc(p: ^Parser, k := 0) -> Token {
	i := p.pos + k
	if i >= len(p.toks) do return p.toks[len(p.toks) - 1]
	return p.toks[i]
}

@(private="file")
advance :: proc(p: ^Parser) -> Token {
	t := peek(p)
	if p.pos < len(p.toks) - 1 do p.pos += 1
	return t
}

@(private="file")
at :: #force_inline proc(p: ^Parser, k: Tok) -> bool { return peek(p).kind == k }

@(private="file")
accept :: proc(p: ^Parser, k: Tok) -> bool {
	if at(p, k) { advance(p); return true }
	return false
}

@(private="file")
error :: proc(p: ^Parser, line: int, format: string, args: ..any) {
	if p.failed do return
	p.failed = true
	msg := fmt.tprintf(format, ..args)
	p.err = fmt.aprintf("%s:%d: %s", p.file, line, msg)
}

@(private="file")
expect :: proc(p: ^Parser, k: Tok, what := "") -> Token {
	t := peek(p)
	if t.kind != k {
		if k == .Ident && t.kind >= .K_Struct {
			error(p, t.line, "'%s' is a reserved word and can't be used as a name", t.text)
			return t
		}
		if what != "" {
			error(p, t.line, "expected %s %s, got %s", tok_name(k), what, tok_name(t.kind))
		} else {
			error(p, t.line, "expected %s, got %s", tok_name(k), tok_name(t.kind))
		}
		return t
	}
	return advance(p)
}

// Full name of the type `name` refers to from this module, if it is one:
// a built-in, a type declared in this module, or one from a prelude.
@(private="file")
type_full :: proc(p: ^Parser, name: string) -> (string, bool) {
	switch name {
	case "int", "float", "bool", "string", "binary", "rune", "void", "MessageQueue", "Any", "Type": return name, true
	}
	if p.mod == nil || p.mod.key == "" {
		if p.type_names^[name] do return name, true
	} else {
		if full := fmt.tprintf("%s.%s", p.mod.key, name); p.type_names^[full] {
			return strings.clone(full), true
		}
		if p.prelude_types^[name] do return name, true
	}
	return "", false
}

@(private="file")
is_type_name :: proc(p: ^Parser, name: string) -> bool {
	_, ok := type_full(p, name)
	return ok
}

// `alias.Type` at token offset k: returns the type's full name.
@(private="file")
qualified_type_at :: proc(p: ^Parser, k: int) -> (string, bool) {
	t := peek(p, k)
	if t.kind != .Ident || p.mod == nil do return "", false
	key, is_alias := p.mod.aliases[t.text]
	if !is_alias || peek(p, k + 1).kind != .Dot || peek(p, k + 2).kind != .Ident do return "", false
	full := fmt.tprintf("%s.%s", key, peek(p, k + 2).text)
	if !p.type_names^[full] do return "", false
	return strings.clone(full), true
}

// Does a type start here? Returns how many tokens its name takes (1 or 3).
@(private="file")
type_name_len :: proc(p: ^Parser, k := 0) -> int {
	if _, ok := qualified_type_at(p, k); ok do return 3
	t := peek(p, k)
	if t.kind == .Ident && is_type_name(p, t.text) do return 1
	return 0
}

@(private="file")
new_node :: proc(kind: Node_Kind, line: int) -> ^Node {
	n := new(Node)
	n.kind = kind
	n.line = line
	return n
}

// Type ['!']: what a function returns may be followed by '!' ("or an error").
@(private="file")
parse_type :: proc(p: ^Parser) -> ^Type_Expr {
	te := parse_plain_type(p)
	if accept(p, .Bang) do te.result = true
	return te
}

// Type: Name ('[' ']')*  |  map '[' Type ']' Type  |  fn '(' Type [name], ... ')' ['->' Type]
@(private="file")
parse_plain_type :: proc(p: ^Parser) -> ^Type_Expr {
	if at(p, .K_Fn) {
		ft := advance(p)
		te := new(Type_Expr)
		te.name = "fn"
		te.is_fn = true
		te.line = ft.line
		expect(p, .LParen)
		for !p.failed && !at(p, .RParen) {
			append(&te.params, parse_type(p))
			if at(p, .Ident) do advance(p) // parameter names are allowed and ignored
			if !accept(p, .Comma) do break
		}
		expect(p, .RParen)
		if accept(p, .Arrow) {
			te.ret = parse_type(p)
		} else {
			// without '->' (void), trailing [] makes a slice of functions: fn(int)[]
			for at(p, .LBracket) && peek(p, 1).kind == .RBracket {
				advance(p); advance(p)
				te.dims += 1
			}
		}
		return te
	}
	if at(p, .K_Map) {
		mt := advance(p)
		te := new(Type_Expr)
		te.name = "map"
		te.line = mt.line
		expect(p, .LBracket)
		te.key = parse_type(p)
		expect(p, .RBracket)
		te.val = parse_plain_type(p) // map[string]int[] is a map of int slices
		return te
	}
	te := new(Type_Expr)
	if full, ok := qualified_type_at(p, 0); ok {
		te.line = advance(p).line // alias
		advance(p)               // .
		advance(p)               // Type
		te.name = full
	} else {
		t := expect(p, .Ident, "type name")
		te.line = t.line
		full, found := type_full(p, t.text)
		if !p.failed && !found {
			if p.mod != nil && t.text in p.mod.aliases && at(p, .Dot) {
				error(p, t.line, "module '%s' has no type '%s'", t.text, peek(p, 1).text)
			} else {
				error(p, t.line, "unknown type '%s'", t.text)
			}
		}
		te.name = full
	}
	for at(p, .LBracket) && peek(p, 1).kind == .RBracket {
		advance(p); advance(p)
		te.dims += 1
	}
	return te
}

// Is the upcoming token sequence a type followed by an identifier?
@(private="file")
looks_like_decl :: proc(p: ^Parser) -> bool {
	t := peek(p)
	if t.kind == .K_Auto || t.kind == .K_Map || t.kind == .K_Fn do return true
	k := type_name_len(p)
	if k == 0 do return false
	for peek(p, k).kind == .LBracket && peek(p, k + 1).kind == .RBracket do k += 2
	if peek(p, k).kind == .Bang do k += 1 // not allowed here, which the compiler explains
	return peek(p, k).kind == .Ident
}

@(private="file")
parse_params :: proc(p: ^Parser) -> [dynamic]Param {
	params: [dynamic]Param
	expect(p, .LParen)
	// allow `(void)` like C
	if at(p, .Ident) && peek(p).text == "void" && peek(p, 1).kind == .RParen {
		advance(p)
	}
	for !p.failed && !at(p, .RParen) {
		line := peek(p).line
		te := parse_type(p)
		name := expect(p, .Ident, "parameter name")
		append(&params, Param{name = name.text, texpr = te, line = line})
		if !accept(p, .Comma) do break
	}
	expect(p, .RParen)
	return params
}

@(private="file")
parse_top_level :: proc(p: ^Parser, ast: ^File_AST) {
	t := peek(p)
	#partial switch t.kind {
	case .K_Struct:
		advance(p)
		sd := new(Struct_Decl)
		sd.name = qual(p, expect(p, .Ident, "struct name").text)
		sd.line = t.line
		expect(p, .LBrace)
		for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
			line := peek(p).line
			te := parse_type(p)
			name := expect(p, .Ident, "member name")
			if at(p, .LParen) {
				fd := new(Func_Decl)
				fd.name = name.text
				fd.line = line
				fd.ret = te
				fd.file = p.file
				fd.module = p.mod
				fd.params = parse_params(p)
				fd.body = parse_block(p)
				append(&sd.methods, fd)
			} else {
				append(&sd.fields, Param{name = name.text, texpr = te, line = line})
				// `float x, y;` shorthand
				for accept(p, .Comma) {
					n2 := expect(p, .Ident, "field name")
					append(&sd.fields, Param{name = n2.text, texpr = te, line = line})
				}
				expect(p, .Semi)
			}
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.structs, sd)

	case .K_Enum:
		advance(p)
		ed := new(Enum_Decl)
		ed.name = qual(p, expect(p, .Ident, "enum name").text)
		ed.line = t.line
		expect(p, .LBrace)
		for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
			mt := expect(p, .Ident, "enum member")
			m := Enum_Member{name = mt.text, line = mt.line}
			if accept(p, .Eq) {
				neg := accept(p, .Minus)
				vt := expect(p, .Int, "enum value")
				m.has_value = true
				m.value = -vt.ival if neg else vt.ival
			}
			append(&ed.members, m)
			if !accept(p, .Comma) do break
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.enums, ed)

	case .K_Interface:
		advance(p)
		id := new(Iface_Decl)
		id.name = qual(p, expect(p, .Ident, "interface name").text)
		id.line = t.line
		expect(p, .LBrace)
		for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
			line := peek(p).line
			te := parse_type(p)
			name := expect(p, .Ident, "member name")
			if at(p, .LParen) {
				fd := new(Func_Decl)
				fd.name = name.text
				fd.line = line
				fd.ret = te
				fd.file = p.file
				fd.params = parse_params(p)
				append(&id.methods, fd)
			} else {
				append(&id.fields, Param{name = name.text, texpr = te, line = line})
			}
			expect(p, .Semi)
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.ifaces, id)

	case .K_Extern:
		advance(p)
		fd := new(Func_Decl)
		fd.line = t.line
		fd.ret = parse_type(p)
		fd.native = expect(p, .Ident, "function name").text
		fd.name = qual(p, fd.native) // namespaced like any function: module.name
		fd.params = parse_params(p)
		fd.is_extern = true
		fd.file = p.file
		fd.module = p.mod
		expect(p, .Semi)
		append(&ast.funcs, fd)

	case .K_Auto:
		n := parse_var_decl(p)
		n.name = qual(p, n.name)
		n.module = p.mod
		expect(p, .Semi)
		append(&ast.globals, n)

	case .K_Import:
		// imports were resolved by the module loader; skip: import [name] "path";
		advance(p)
		accept(p, .Ident)
		expect(p, .String, "with the module path")
		expect(p, .Semi)

	case .K_Typedef:
		advance(p)
		te := parse_type(p)
		name := expect(p, .Ident, "type name")
		expect(p, .Semi)
		append(&ast.typedefs, Typedef_Decl{name = qual(p, name.text), line = t.line, texpr = te})

	case .Ident, .K_Map, .K_Fn:
		if t.kind == .Ident && type_name_len(p) == 0 {
			error(p, t.line, "expected a declaration, got '%s'", t.text)
			return
		}
		te := parse_type(p)
		name := expect(p, .Ident, "function or variable name")
		if !at(p, .LParen) {
			// global variable: Type name [= expr];
			n := new_node(.Var_Decl, t.line)
			n.texpr = te
			n.name = qual(p, name.text)
			n.module = p.mod
			if accept(p, .Eq) do n.a = parse_expr(p)
			expect(p, .Semi)
			append(&ast.globals, n)
			return
		}
		fd := new(Func_Decl)
		fd.name = qual(p, name.text)
		fd.line = t.line
		fd.ret = te
		fd.file = p.file
		fd.module = p.mod
		fd.params = parse_params(p)
		fd.body = parse_block(p)
		append(&ast.funcs, fd)

	case:
		error(p, t.line, "expected a declaration, got %s", tok_name(t.kind))
	}
}

@(private="file")
parse_block :: proc(p: ^Parser) -> ^Node {
	t := expect(p, .LBrace)
	blk := new_node(.Block, t.line)
	for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
		append(&blk.list, parse_stmt(p))
	}
	expect(p, .RBrace)
	return blk
}

// (auto | Type) name [= expr]
@(private="file")
parse_var_decl :: proc(p: ^Parser) -> ^Node {
	line := peek(p).line
	n := new_node(.Var_Decl, line)
	if !accept(p, .K_Auto) {
		n.texpr = parse_type(p)
	}
	n.name = expect(p, .Ident, "variable name").text
	if accept(p, .Eq) {
		n.a = parse_expr(p)
	}
	if n.texpr == nil && n.a == nil {
		error(p, line, "'auto' declaration of '%s' needs an initializer", n.name)
	}
	return n
}

@(private="file")
parse_stmt :: proc(p: ^Parser) -> ^Node {
	t := peek(p)
	#partial switch t.kind {
	case .LBrace:
		return parse_block(p)
	case .Semi:
		advance(p)
		return new_node(.Block, t.line)
	case .K_If:
		advance(p)
		n := new_node(.If, t.line)
		expect(p, .LParen)
		n.a = parse_expr(p)
		expect(p, .RParen)
		n.b = parse_stmt(p)
		if accept(p, .K_Else) do n.c = parse_stmt(p)
		return n
	case .K_While:
		advance(p)
		n := new_node(.While, t.line)
		expect(p, .LParen)
		n.a = parse_expr(p)
		expect(p, .RParen)
		n.b = parse_stmt(p)
		return n
	case .K_For:
		advance(p)
		expect(p, .LParen)
		// for (Type x : seq)   for (K k, V v : map)   for (int i, T x : slice)
		if looks_like_decl(p) {
			save := p.pos
			te: ^Type_Expr
			if !accept(p, .K_Auto) do te = parse_type(p)
			name := expect(p, .Ident)
			second: ^Node
			if at(p, .Comma) {
				advance(p)
				second = new_node(.Var_Decl, peek(p).line)
				if !accept(p, .K_Auto) do second.texpr = parse_type(p)
				second.name = expect(p, .Ident, "loop variable").text
			}
			if accept(p, .Colon) {
				n := new_node(.For_Each, t.line)
				n.texpr = te
				n.name = name.text
				n.c = second
				n.a = parse_expr(p)
				expect(p, .RParen)
				n.b = parse_stmt(p)
				return n
			}
			if second != nil {
				error(p, t.line, "expected ':' in a for-each loop")
				return new_node(.Block, t.line)
			}
			p.pos = save
		}
		n := new_node(.For, t.line)
		if !at(p, .Semi) {
			if looks_like_decl(p) {
				n.a = parse_var_decl(p)
			} else {
				n.a = parse_simple_stmt(p)
			}
		}
		expect(p, .Semi)
		if !at(p, .Semi) do n.b = parse_expr(p)
		expect(p, .Semi)
		if !at(p, .RParen) do n.c = parse_simple_stmt(p)
		expect(p, .RParen)
		n.d = parse_stmt(p)
		return n
	case .K_Return:
		advance(p)
		n := new_node(.Return, t.line)
		if !at(p, .Semi) do n.a = parse_expr(p)
		expect(p, .Semi)
		return n
	case .K_Switch:
		return parse_switch(p)
	case .K_Break:
		advance(p)
		expect(p, .Semi)
		return new_node(.Break, t.line)
	case .K_Continue:
		advance(p)
		expect(p, .Semi)
		return new_node(.Continue, t.line)
	}

	if looks_like_decl(p) {
		n := parse_var_decl(p)
		expect(p, .Semi)
		return n
	}
	n := parse_simple_stmt(p)
	expect(p, .Semi)
	return n
}

// expression statement, assignment, or ++/--
@(private="file")
parse_simple_stmt :: proc(p: ^Parser) -> ^Node {
	line := peek(p).line
	e := parse_expr(p)
	t := peek(p)
	#partial switch t.kind {
	case .Eq, .PlusEq, .MinusEq, .StarEq, .SlashEq, .PercentEq:
		advance(p)
		n := new_node(.Assign, line)
		n.op = t.kind
		n.a = e
		n.b = parse_expr(p)
		return n
	case .PlusPlus, .MinusMinus:
		advance(p)
		n := new_node(.Inc_Dec, line)
		n.op = t.kind
		n.a = e
		return n
	}
	n := new_node(.Expr_Stmt, line)
	n.a = e
	return n
}

// ternary [else value | else (e) { block } | else return/break/continue]
parse_expr :: proc(p: ^Parser) -> ^Node {
	e := parse_ternary(p)
	if !at(p, .K_Else) do return e
	t := advance(p)
	n := new_node(.Else, t.line)
	n.a = e
	#partial switch peek(p).kind {
	case .K_Return:
		n.c = new_node(.Return, advance(p).line)
		#partial switch peek(p).kind {
		case .Semi, .Comma, .RParen, .RBracket, .RBrace, .Colon:
		case: n.c.a = parse_expr(p)
		}
	case .K_Break:
		n.c = new_node(.Break, advance(p).line)
	case .K_Continue:
		n.c = new_node(.Continue, advance(p).line)
	case:
		if at(p, .LParen) && peek(p, 1).kind == .Ident && peek(p, 2).kind == .RParen && peek(p, 3).kind == .LBrace {
			advance(p)
			n.name = advance(p).text
			advance(p)
			n.c = parse_block(p)
		} else {
			n.b = parse_expr(p)
		}
	}
	return n
}

@(private="file")
parse_ternary :: proc(p: ^Parser) -> ^Node {
	cond := parse_binary(p, 1)
	if at(p, .Question) {
		t := advance(p)
		n := new_node(.Ternary, t.line)
		n.a = cond
		n.b = parse_expr(p)
		expect(p, .Colon)
		n.c = parse_ternary(p)
		return n
	}
	return cond
}

@(private="file")
binary_prec :: proc(k: Tok) -> int {
	#partial switch k {
	case .OrOr:   return 1
	case .AndAnd: return 2
	case .Pipe:   return 3
	case .Caret:  return 4
	case .Amp:    return 5
	case .EqEq, .NotEq: return 6
	case .Lt, .LtEq, .Gt, .GtEq, .K_Is: return 7
	case .Shl, .Shr: return 8
	case .Plus, .Minus: return 9
	case .Star, .Slash, .Percent: return 10
	}
	return 0
}

@(private="file")
parse_binary :: proc(p: ^Parser, min_prec: int) -> ^Node {
	left := parse_unary(p)
	for !p.failed {
		t := peek(p)
		// `s like "pattern"` / `s ilike "pattern"` (contextual keywords)
		if min_prec <= 7 && at_like(p) {
			advance(p)
			n := new_node(.Like, t.line)
			n.bval = t.text == "ilike"
			n.a = left
			n.sval = advance(p).text
			left = n
			continue
		}
		prec := binary_prec(t.kind)
		if prec == 0 || prec < min_prec do break
		advance(p)
		if t.kind == .K_Is {
			n := new_node(.Is, t.line)
			n.a = left
			n.texpr = parse_type(p)
			left = n
			continue
		}
		right := parse_binary(p, prec + 1)
		n := new_node(.Binary, t.line)
		n.op = t.kind
		n.a = left
		n.b = right
		left = n
	}
	return left
}

@(private="file")
parse_unary :: proc(p: ^Parser) -> ^Node {
	t := peek(p)
	#partial switch t.kind {
	case .Minus, .Bang, .Tilde:
		advance(p)
		n := new_node(.Unary, t.line)
		n.op = t.kind
		n.a = parse_unary(p)
		return n
	case .Plus:
		advance(p)
		return parse_unary(p)
	case .K_Try:
		advance(p)
		n := new_node(.Try, t.line)
		n.a = parse_unary(p)
		return n
	}
	return parse_postfix(p)
}

@(private="file")
parse_postfix :: proc(p: ^Parser) -> ^Node {
	e := parse_primary(p)
	for !p.failed {
		t := peek(p)
		#partial switch t.kind {
		case .LParen:
			advance(p)
			n := new_node(.Call, t.line)
			n.a = e
			for !p.failed && !at(p, .RParen) {
				append(&n.list, parse_expr(p))
				if !accept(p, .Comma) do break
			}
			expect(p, .RParen)
			e = n
		case .LBracket:
			advance(p)
			// a[i], a[lo:hi], a[:hi], a[lo:], a[:]
			lo: ^Node
			if !at(p, .Colon) do lo = parse_expr(p)
			if accept(p, .Colon) {
				n := new_node(.Slice, t.line)
				n.a = e
				n.b = lo
				if !at(p, .RBracket) do n.c = parse_expr(p)
				expect(p, .RBracket)
				e = n
			} else {
				n := new_node(.Index, t.line)
				n.a = e
				n.b = lo
				expect(p, .RBracket)
				e = n
			}
		case .Dot:
			advance(p)
			n := new_node(.Member, t.line)
			n.a = e
			n.name = expect(p, .Ident, "member name").text
			e = n
		case:
			return e
		}
	}
	return e
}

@(private="file")
parse_compound_body :: proc(p: ^Parser, n: ^Node) {
	expect(p, .LBrace)
	for !p.failed && !at(p, .RBrace) {
		if at(p, .Dot) && peek(p, 1).kind == .Ident && peek(p, 2).kind == .Eq {
			advance(p)
			name := expect(p, .Ident, "field name").text
			expect(p, .Eq)
			append(&n.names, name)
		} else {
			append(&n.names, "")
		}
		append(&n.list, parse_expr(p))
		// map entries: {"key": value}
		if accept(p, .Colon) {
			append(&n.vals, parse_expr(p))
		} else {
			append(&n.vals, nil)
		}
		if !accept(p, .Comma) do break
	}
	expect(p, .RBrace)
}

@(private="file")
parse_primary :: proc(p: ^Parser) -> ^Node {
	t := peek(p)
	#partial switch t.kind {
	case .Int:
		advance(p)
		n := new_node(.Int_Lit, t.line)
		n.ival = t.ival
		return n
	case .Char:
		advance(p)
		n := new_node(.Char_Lit, t.line)
		n.ival = t.ival
		return n
	case .Float:
		advance(p)
		n := new_node(.Float_Lit, t.line)
		n.fval = t.fval
		return n
	case .String:
		advance(p)
		n := new_node(.Str_Lit, t.line)
		n.sval = t.text
		return n
	case .K_True, .K_False:
		advance(p)
		n := new_node(.Bool_Lit, t.line)
		n.bval = t.kind == .K_True
		return n
	case .K_This:
		advance(p)
		return new_node(.This, t.line)
	case .K_Null:
		advance(p)
		return new_node(.Null_Lit, t.line)
	case .K_Spawn:
		// spawn(worker, state): runs worker(MessageQueue io, Any state) on a new thread
		advance(p)
		n := new_node(.Spawn, t.line)
		expect(p, .LParen)
		n.a = parse_expr(p)
		if accept(p, .Comma) do n.b = parse_expr(p)
		expect(p, .RParen)
		return n
	case .K_Fn:
		// lambda: fn(float dt) -> bool { ... }   (no '->' means void)
		advance(p)
		n := new_node(.Lambda, t.line)
		fd := new(Func_Decl)
		fd.line = t.line
		fd.file = p.file
		fd.module = p.mod
		fd.params = parse_params(p)
		if accept(p, .Arrow) {
			fd.ret = parse_type(p)
		} else {
			fd.ret = new(Type_Expr)
			fd.ret.name = "void"
			fd.ret.line = t.line
		}
		fd.body = parse_block(p)
		n.fdecl = fd
		return n
	case .Dot:
		advance(p)
		n := new_node(.Enum_Sel, t.line)
		n.name = expect(p, .Ident, "enum member").text
		return n
	case .LParen:
		advance(p)
		e := parse_expr(p)
		expect(p, .RParen)
		return e
	case .LBracket:
		advance(p)
		n := new_node(.Array_Lit, t.line)
		for !p.failed && !at(p, .RBracket) {
			append(&n.list, parse_expr(p))
			if !accept(p, .Comma) do break
		}
		expect(p, .RBracket)
		return n
	case .LBrace:
		// untyped compound literal, type comes from context: Vec2 v = {1, 2};
		n := new_node(.Struct_Lit, t.line)
		parse_compound_body(p, n)
		return n
	case .K_Make:
		advance(p)
		n := new_node(.Make, t.line)
		expect(p, .LParen)
		n.texpr = parse_type(p)
		expect(p, .Comma)
		n.a = parse_expr(p)
		expect(p, .RParen)
		return n
	case .Ident:
		// Typed compound literal: Vec2{1, 2}, Vec2{.x = 1}, vec2.Vec2{1, 2}
		if full, ok := qualified_type_at(p, 0); ok && peek(p, 3).kind == .LBrace {
			advance(p); advance(p); advance(p)
			n := new_node(.Struct_Lit, t.line)
			te := new(Type_Expr)
			te.name = full
			te.line = t.line
			n.texpr = te
			parse_compound_body(p, n)
			return n
		}
		advance(p)
		if full, ok := type_full(p, t.text); ok && at(p, .LBrace) {
			n := new_node(.Struct_Lit, t.line)
			te := new(Type_Expr)
			te.name = full
			te.line = t.line
			n.texpr = te
			parse_compound_body(p, n)
			return n
		}
		n := new_node(.Ident, t.line)
		n.name = t.text
		return n
	}
	error(p, t.line, "expected an expression, got %s", tok_name(t.kind))
	advance(p)
	return new_node(.Int_Lit, t.line)
}

@(private="file")
at_like :: proc(p: ^Parser) -> bool {
	t := peek(p)
	return t.kind == .Ident && (t.text == "like" || t.text == "ilike") && peek(p, 1).kind == .String
}

// switch (subject) {
//     case 1, 2, 5..9:                 values and inclusive ranges
//     case like "go *" (dir):          glob pattern with captures
//     case "hp" if hp > 0:             any case can have a guard
//     default:
// }
// No fallthrough; `break` leaves the switch.
@(private="file")
parse_switch :: proc(p: ^Parser) -> ^Node {
	t := advance(p)
	n := new_node(.Switch, t.line)
	expect(p, .LParen)
	n.a = parse_expr(p)
	expect(p, .RParen)
	expect(p, .LBrace)
	for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
		line := peek(p).line
		cl := new_node(.Case, line)
		if accept(p, .K_Default) {
			cl.bval = true
		} else {
			expect(p, .K_Case, "or 'default'")
			for !p.failed {
				lt := peek(p)
				if at_like(p) {
					advance(p)
					lab := new_node(.Like, lt.line)
					lab.bval = lt.text == "ilike"
					lab.sval = advance(p).text
					append(&cl.list, lab)
				} else {
					e := parse_expr(p)
					if accept(p, .DotDot) {
						r := new_node(.Range, lt.line)
						r.a = e
						r.b = parse_expr(p)
						e = r
					}
					append(&cl.list, e)
				}
				if !accept(p, .Comma) do break
			}
			// captures for a like pattern: case like "go *" (dir):
			if at(p, .LParen) {
				advance(p)
				for !p.failed && !at(p, .RParen) {
					append(&cl.names, expect(p, .Ident, "capture name").text)
					if !accept(p, .Comma) do break
				}
				expect(p, .RParen)
			}
			if accept(p, .K_If) do cl.b = parse_expr(p)
		}
		expect(p, .Colon)
		body := new_node(.Block, line)
		for !p.failed && !at(p, .K_Case) && !at(p, .K_Default) && !at(p, .RBrace) && !at(p, .EOF) {
			append(&body.list, parse_stmt(p))
		}
		cl.c = body
		append(&n.list, cl)
	}
	expect(p, .RBrace)
	return n
}
