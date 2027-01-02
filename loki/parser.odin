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
	Call, Index, Slice, Member, Opt_Member, Opt_Call,
	Array_Lit, Struct_Lit, With, Make, Is, Type_Ref,
	Enum_Sel,   // .Member (enum type from context)
	Like,       // a like "pattern"  (bval: case-insensitive)
	Range,      // a .. b in a case label
	Lambda,     // params => body, Ret(params) => body   (fdecl)
	Spawn,      // spawn(a, b)
	Try,        // try a
	Else,       // a catch b  |  a catch (name) { c }  |  a catch return/break/continue (c)
	Query,      // from a [as name] |> list (Query_Stage nodes)
	Query_Stage,// one |> stage inside a Query
	// statement-only expressions
	Assign, Inc_Dec,
	// statements
	Block, Var_Decl, Expr_Stmt, If, While, For, For_Each,
	Return, Break, Continue, Defer,
	Yield,      // yield a (generator.odin)
	Match,      // a: subject, list: Case nodes
	Case,       // list: labels, names: captures, b: guard, c: body, bval: default
}

// One fat node type keeps the parser and compiler simple.
Node :: struct {
	kind:   Node_Kind,
	line:   int,
	op:     Tok,
	name:   string,
	ival:   i64,
	uval:   u64,
	fval:   f64,
	sval:   string,
	bval:   bool,
	is_u64: bool,
	a, b, c, d: ^Node,
	list:  [dynamic]^Node,
	vals:  [dynamic]^Node,  // `key: value` entries of a brace literal (nil when absent)
	names: [dynamic]string, // struct literal designators ("" = positional); query field names
	flags: [dynamic]bool,   // query order desc flags
	stage: Query_Stage_Kind,// Query_Stage kind
	set_op: Query_Set_Kind, // Query_Stage Set_Op kind
	texpr: ^Type_Expr,
	type_args: [dynamic]^Type_Expr, // explicit generic call type args: f<int>(x)
	fdecl: ^Func_Decl, // Lambda
	module: ^Module,   // global Var_Decl: the module it belongs to
}

Type_Expr :: struct {
	name: string,
	dims: [dynamic]int, // trailing dimensions: -1 = dynamic slice `[]`, >= 0 = fixed array `[N]`
	line: int,
	key:  ^Type_Expr, // map[key]val
	val:  ^Type_Expr,
	type_args: [dynamic]^Type_Expr, // generic / table type args: Pool<int>, Pair<A, B>, Table<Row>
	member: string,   // Entity.update: the function type of that method of an interface
	is_fn:  bool,     // Ret(params)
	has_this: bool,   // the first of params is the receiver
	params: [dynamic]^Type_Expr,
	ret:    ^Type_Expr, // nil = void
	result: bool,       // T!: the type itself or an error
}

// alias Name = Type;   signature Ret Name(Params);
Typedef_Decl :: struct {
	name:        string,
	line:        int,
	type_params: [dynamic]string, // signature Ret Name<T>(Params);
	texpr:       ^Type_Expr,
	file:        string,
	module:      ^Module,
	state:       Alias_State,
}

Alias_State :: enum u8 { New, Busy, Done }

Param :: struct {
	name:    string,
	texpr:   ^Type_Expr,
	line:    int,
	def_val: ^Node,
	tags:    [dynamic]Field_Tag,
}

Test_Decl :: struct {
	name:  string,
	fdecl: ^Func_Decl,
}

Func_Decl :: struct {
	name:        string,
	line:        int,
	type_params: [dynamic]string,
	ret:         ^Type_Expr,
	params:      [dynamic]Param,
	body:        ^Node, // nil for extern / interface method
	is_extern:   bool,
	native:      string, // extern: the plain name, for natives bound without a module prefix
	file:        string,
	module:      ^Module,
	yields:      bool, // a generator
	untyped:     bool, // a lambda without types: they come from where it is used
	is_expr:     bool, // a lambda whose body is one expression
	src_hash:    u64,  // of a generator's tokens
}

Struct_Decl :: struct {
	name:        string,
	line:        int,
	type_params: [dynamic]string,
	is_value:    bool, // true for `struct` (value type), false for `class` (reference type)
	fields:      [dynamic]Param,
	methods:     [dynamic]^Func_Decl,
	file:        string,
	module:      ^Module,
}

Iface_Decl :: struct {
	name:        string,
	line:        int,
	type_params: [dynamic]string,
	fields:      [dynamic]Param,
	methods:     [dynamic]^Func_Decl,
	file:        string,
	module:      ^Module,
}

Enum_Member :: struct {
	name:      string,
	line:      int,
	has_value: bool,
	value:     i64,
	has_text:  bool, // a description is written after it
	text:      string,
}

Enum_Decl :: struct {
	name:    string,
	file:    string,
	line:    int,
	members: [dynamic]Enum_Member,
}

Union_Variant_Decl :: struct {
	name:    string,
	line:    int,
	fields:  [dynamic]Param,
}

Union_Decl :: struct {
	name:     string,
	file:     string,
	line:     int,
	module:   ^Module,
	variants: [dynamic]Union_Variant_Decl,
}

File_AST :: struct {
	typedefs: [dynamic]^Typedef_Decl,
	enums:   [dynamic]^Enum_Decl,
	unions:  [dynamic]^Union_Decl,
	structs: [dynamic]^Struct_Decl,
	ifaces:  [dynamic]^Iface_Decl,
	funcs:   [dynamic]^Func_Decl,
	globals: [dynamic]^Node, // top-level Var_Decl nodes
	tests:   [dynamic]Test_Decl,
}

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

Parser :: struct {
	toks:          []Token,
	pos:           int,
	gt_split:      bool, // true when first '>' of a '>>' (.Shr) token was consumed
	file:          string,
	err:           string,
	failed:        bool,
	mod:           ^Module,
	type_names:    ^map[string]bool, // every declared type, by full name ("vec2.Vec2")
	prelude_types: ^map[string]bool, // types from preludes: visible in every module
	type_params:   [dynamic]string,  // active generic type parameter names in current scope
	yields:        bool,             // a `yield` was in the body being parsed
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
	if p.gt_split && k == 0 {
		return Token{kind = .Gt, text = ">", line = p.toks[p.pos].line}
	}
	i := p.pos + k
	if i >= len(p.toks) do return p.toks[len(p.toks) - 1]
	return p.toks[i]
}

@(private="file")
advance :: proc(p: ^Parser) -> Token {
	if p.gt_split {
		t := Token{kind = .Gt, text = ">", line = p.toks[p.pos].line}
		p.gt_split = false
		if p.pos < len(p.toks) - 1 do p.pos += 1
		return t
	}
	t := peek(p)
	if p.pos < len(p.toks) - 1 do p.pos += 1
	return t
}

@(private="file")
expect_gt :: proc(p: ^Parser, what := "") -> Token {
	if p.gt_split do return advance(p)
	t := peek(p)
	if t.kind == .Gt do return advance(p)
	if t.kind == .Shr {
		p.gt_split = true
		return Token{kind = .Gt, text = ">", line = t.line}
	}
	return expect(p, .Gt, what)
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
		if k == .Ident && t.kind >= .K_Class {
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
	case "int", "float", "bool", "string", "binary", "rune", "void", "MessageQueue", "Any", "Type",
	     "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64": return name, true
	}
	for tp in p.type_params {
		if tp == name do return name, true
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

@(private)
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

// A type, or the type of a function that returns it: Type '(' Type [name], ... ')'
@(private="file")
parse_plain_type :: proc(p: ^Parser) -> ^Type_Expr {
	return parse_fn_types(p, parse_base_type(p))
}

// Ret(int, string name): what follows the return type of a function type.
@(private="file")
parse_fn_types :: proc(p: ^Parser, ret: ^Type_Expr) -> ^Type_Expr {
	te := ret
	for !p.failed {
		if at(p, .Bang) && peek(p, 1).kind == .LParen {
			advance(p)
			te.result = true
		}
		if !at(p, .LParen) do return te
		ft := new(Type_Expr)
		ft.name = "fn"
		ft.is_fn = true
		ft.line = te.line
		ft.ret = te
		parse_fn_type_params(p, ft)
		te = ft
		if at(p, .LBracket) {
			error(p, peek(p).line, "an array of functions needs a name for their type: signature int Step(int x);   Step[] steps;")
		}
	}
	return te
}

@(private="file")
parse_fn_type_params :: proc(p: ^Parser, te: ^Type_Expr) {
	expect(p, .LParen)
	if at(p, .Ident) && peek(p).text == "void" && peek(p, 1).kind == .RParen do advance(p) // `(void)` like C
	for !p.failed && !at(p, .RParen) {
		append(&te.params, parse_type(p))
		if at(p, .K_This) {
			if len(te.params) > 1 do error(p, peek(p).line, "only the first parameter can be 'this'")
			advance(p)
			te.has_this = true
		} else if at(p, .Ident) {
			advance(p) // parameter names are allowed and ignored
		}
		if !accept(p, .Comma) do break
	}
	expect(p, .RParen)
}

// Type: Name ('[' ']')*  |  Interface '.' method  |  map '[' Type ']' Type
// In an expression (member = false), a '.' after it is not a part of the type.
@(private="file")
parse_base_type :: proc(p: ^Parser, member := true) -> ^Type_Expr {
	if at(p, .K_Fn) {
		old_fn(p)
		return new(Type_Expr)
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
	if at(p, .Lt) {
		advance(p)
		for !p.failed {
			append(&te.type_args, parse_plain_type(p))
			if !accept(p, .Comma) do break
		}
		expect_gt(p, "after type argument")
	}
	if member && at(p, .Dot) && peek(p, 1).kind == .Ident {
		advance(p)
		te.member = advance(p).text
		return te
	}
	parse_array_dims(p, &te.dims)
	return te
}

@(private="file")
parse_type_params :: proc(p: ^Parser) -> [dynamic]string {
	params: [dynamic]string
	if !accept(p, .Lt) do return params
	for !p.failed {
		nt := expect(p, .Ident, "type parameter name")
		for existing in params {
			if existing == nt.text {
				error(p, nt.line, "duplicate type parameter '%s'", nt.text)
			}
		}
		append(&params, nt.text)
		if !accept(p, .Comma) do break
	}
	expect_gt(p, "after type parameter list")
	return params
}

@(private="file")
peek_generic_func_params :: proc(p: ^Parser) -> [dynamic]string {
	k := 0
	paren := 0
	bracket := 0
	for {
		t := peek(p, k)
		#partial switch t.kind {
		case .EOF, .Semi, .LBrace, .RBrace:
			return nil
		case .Eq:
			if paren == 0 && bracket == 0 do return nil
		case .LParen:   paren += 1
		case .RParen:   if paren > 0 do paren -= 1
		case .LBracket: bracket += 1
		case .RBracket: if bracket > 0 do bracket -= 1
		case .Ident:
			if paren == 0 && bracket == 0 && peek(p, k + 1).kind == .Lt {
				j := k + 2
				params: [dynamic]string
				ok := true
				for {
					if peek(p, j).kind != .Ident { ok = false; break }
					append(&params, peek(p, j).text)
					j += 1
					if peek(p, j).kind == .Comma { j += 1; continue }
					break
				}
				if ok && len(params) > 0 && peek(p, j).kind == .Gt && peek(p, j + 1).kind == .LParen {
					// Pair<A, B>(A) make: the type of a function, not `make<A, B>(...) {`
					after := peek(p, skip_parens(p, j + 1)).kind
					if after != .Ident && after != .LParen do return params
				}
				delete(params)
			}
		}
		k += 1
	}
	return nil
}

// Past the ')' for the '(' at k (or at the end of the file).
@(private="file")
skip_parens :: proc(p: ^Parser, k: int) -> int {
	depth := 0
	for k := k; ; k += 1 {
		#partial switch peek(p, k).kind {
		case .LParen: depth += 1
		case .RParen:
			depth -= 1
			if depth == 0 do return k + 1
		case .EOF: return k
		}
	}
}

// Past the parameters of a function type, if the '(' at k starts any.
@(private="file")
skip_fn_type_params :: proc(p: ^Parser, k: int) -> (int, bool) {
	if peek(p, k).kind != .LParen do return k, false
	k := k + 1
	if peek(p, k).kind == .RParen do return k + 1, true
	for {
		gt_rem := 0
		ok: bool
		k, ok = skip_type_expr(p, k, &gt_rem)
		if !ok || gt_rem != 0 do return k, false
		if peek(p, k).kind == .Bang do k += 1
		if peek(p, k).kind == .Ident || peek(p, k).kind == .K_This do k += 1
		if peek(p, k).kind != .Comma do break
		k += 1
	}
	return k + 1, peek(p, k).kind == .RParen
}

@(private="file")
skip_type_expr :: proc(p: ^Parser, k: int, gt_rem: ^int) -> (int, bool) {
	k, ok := skip_base_type(p, k, gt_rem)
	for ok && gt_rem^ == 0 {
		at_paren := k + 1 if peek(p, k).kind == .Bang else k
		k2, is_fn := skip_fn_type_params(p, at_paren)
		if !is_fn do break
		k = k2
	}
	return k, ok
}

@(private="file")
skip_base_type :: proc(p: ^Parser, k: int, gt_rem: ^int) -> (int, bool) {
	k := k
	if gt_rem^ > 0 do return k, false
	t := peek(p, k)
	if t.kind == .K_Map {
		k += 1
		if peek(p, k).kind != .LBracket do return k, false
		k += 1
		ok: bool
		k, ok = skip_type_expr(p, k, gt_rem)
		if !ok || gt_rem^ > 0 || peek(p, k).kind != .RBracket do return k, false
		k += 1
		return skip_type_expr(p, k, gt_rem)
	}
	tlen := type_name_len(p, k)
	if tlen == 0 do return k, false
	k += tlen
	if peek(p, k).kind == .Lt {
		ok: bool
		k, ok = skip_type_args_inner(p, k, gt_rem)
		if !ok do return k, false
	}
	if gt_rem^ == 0 {
		if peek(p, k).kind == .Dot && peek(p, k + 1).kind == .Ident do return k + 2, true
		k = skip_array_dims(p, k)
	}
	return k, true
}

@(private="file")
skip_type_args_inner :: proc(p: ^Parser, k: int, gt_rem: ^int) -> (int, bool) {
	k := k
	if gt_rem^ > 0 || peek(p, k).kind != .Lt do return k, false
	k += 1
	for {
		ok: bool
		k, ok = skip_type_expr(p, k, gt_rem)
		if !ok do return k, false
		if gt_rem^ == 0 && peek(p, k).kind == .Comma {
			k += 1
			continue
		}
		break
	}
	if gt_rem^ > 0 {
		gt_rem^ -= 1
		if gt_rem^ == 0 do k += 1
		return k, true
	}
	tk := peek(p, k).kind
	if tk == .Gt {
		return k + 1, true
	}
	if tk == .Shr {
		gt_rem^ = 1
		return k, true
	}
	return k, false
}

@(private="file")
skip_type_args :: proc(p: ^Parser, k: int) -> (int, bool) {
	gt_rem := 0
	k2, ok := skip_type_args_inner(p, k, &gt_rem)
	if !ok || gt_rem != 0 do return k, false
	return k2, true
}

@(private="file")
parse_array_dims :: proc(p: ^Parser, dims: ^[dynamic]int) {
	for !p.failed && at(p, .LBracket) {
		if peek(p, 1).kind == .RBracket {
			advance(p); advance(p)
			append(dims, -1)
		} else if peek(p, 1).kind == .Int && peek(p, 2).kind == .RBracket {
			advance(p)
			nt := advance(p)
			advance(p)
			if nt.is_u64 || nt.ival < 0 || nt.ival > 1 << 20 {
				error(p, nt.line, "fixed array length must be between 0 and %d", 1 << 20)
				return
			}
			append(dims, int(nt.ival))
		} else {
			break
		}
	}
}

@(private="file")
skip_array_dims :: proc(p: ^Parser, k: int) -> int {
	k := k
	for {
		if peek(p, k).kind == .LBracket && peek(p, k + 1).kind == .RBracket {
			k += 2
		} else if peek(p, k).kind == .LBracket && peek(p, k + 1).kind == .Int && peek(p, k + 2).kind == .RBracket {
			k += 3
		} else {
			break
		}
	}
	return k
}

// True when the argument inside `type_of(...)` / `sizeof(...)` is unambiguously a type
// expression (e.g. `Vertex[]`, `f32[4]`, `Pair<int, string>`, `map[K]V`, `int(int)`).
@(private="file")
looks_like_type_arg :: proc(p: ^Parser) -> bool {
	t := peek(p)
	if t.kind == .K_Map do return true
	k := type_name_len(p)
	if k == 0 do return false
	k_ta, has_ta := skip_type_args(p, k)
	k2 := skip_array_dims(p, k_ta)
	if (has_ta || k2 > k) && peek(p, k2).kind == .RParen do return true
	k3, is_fn := skip_fn_type_params(p, k2 + 1 if peek(p, k2).kind == .Bang else k2)
	return is_fn && peek(p, k3).kind == .RParen
}

// Is the upcoming token sequence a type followed by an identifier?
@(private="file")
looks_like_decl :: proc(p: ^Parser) -> bool {
	t := peek(p)
	if t.kind == .K_Auto || t.kind == .K_Const || t.kind == .K_Map || t.kind == .K_Fn do return true
	gt_rem := 0
	k, ok := skip_type_expr(p, 0, &gt_rem)
	if !ok || gt_rem != 0 do return false
	if k > 0 && peek(p, k - 1).kind == .RParen && peek(p, k).kind == .LBracket && peek(p, k + 1).kind == .RBracket {
		return true // int(int)[] fs: parse_type explains
	}
	if peek(p, k).kind == .Bang do k += 1 // not allowed here, which the compiler explains
	if peek(p, k).kind == .Ident do return true
	// `int catch = 1;`: a reserved word where the name goes. Say so, instead of
	// parsing an expression. Not `x is T`: a declaration has = ; , or : next.
	if peek(p, k).kind >= .K_Class {
		#partial switch peek(p, k + 1).kind {
		case .Eq, .Semi, .Comma, .Colon: return true
		}
	}
	return false
}

@(private="file")
parse_params :: proc(p: ^Parser, allow_this := false) -> [dynamic]Param {
	params: [dynamic]Param
	expect(p, .LParen)
	// allow `(void)` like C
	if at(p, .Ident) && peek(p).text == "void" && peek(p, 1).kind == .RParen {
		advance(p)
	}
	for !p.failed && !at(p, .RParen) {
		line := peek(p).line
		te := parse_type(p)
		name: Token
		if at(p, .K_This) {
			name = advance(p)
			if !allow_this {
				error(p, line, "only a function that is not in a class or interface can have a 'this' parameter")
			} else if len(params) > 0 {
				error(p, line, "only the first parameter can be 'this'")
			}
			if at(p, .Eq) do error(p, line, "'this' can't have a default value")
		} else {
			name = expect(p, .Ident, "parameter name")
		}
		def_val: ^Node
		if accept(p, .Eq) {
			def_val = parse_expr(p)
		}
		append(&params, Param{name = name.text, texpr = te, line = line, def_val = def_val})
		if !accept(p, .Comma) do break
	}
	expect(p, .RParen)
	return params
}

@(private="file")
parse_top_level :: proc(p: ^Parser, ast: ^File_AST) {
	t := peek(p)
	#partial switch t.kind {
	case .K_Class, .K_Struct:
		advance(p)
		sd := new(Struct_Decl)
		sd.is_value = t.kind == .K_Struct
		sd.name = qual(p, expect(p, .Ident, "struct name" if sd.is_value else "class name").text)
		sd.line = t.line
		sd.file = p.file
		sd.module = p.mod
		sd.type_params = parse_type_params(p)
		tp_mark := len(p.type_params)
		append(&p.type_params, ..sd.type_params[:])
		defer resize(&p.type_params, tp_mark)
		expect(p, .LBrace)
		for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
			tags: [dynamic]Field_Tag
			for !p.failed && accept(p, .At) {
				tname := expect(p, .Ident, "tag name").text
				tval := ""
				if accept(p, .LParen) {
					tb := strings.builder_make()
					first := true
					for !p.failed && !at(p, .RParen) && !at(p, .EOF) {
						if !first do strings.write_string(&tb, ", ")
						first = false
						tk := advance(p)
						#partial switch tk.kind {
						case .String: strings.write_string(&tb, tk.text)
						case .Minus:
							nt := advance(p)
							strings.write_byte(&tb, '-')
							strings.write_string(&tb, nt.text)
						case:
							strings.write_string(&tb, tk.text)
						}
						if !accept(p, .Comma) do break
					}
					expect(p, .RParen)
					tval = strings.to_string(tb)
				}
				append(&tags, Field_Tag{name = tname, value = tval})
			}
			line := peek(p).line
			m_tp_mark := len(p.type_params)
			m_tp := peek_generic_func_params(p)
			if len(m_tp) > 0 do append(&p.type_params, ..m_tp[:])
			te := parse_type(p)
			name := expect(p, .Ident, "member name")
			if at(p, .LParen) || (len(m_tp) > 0 && at(p, .Lt)) {
				if len(tags) > 0 do error(p, line, "field tags (@...) can only be placed on struct fields, not methods")
				fd := new(Func_Decl)
				fd.name = name.text
				fd.line = line
				fd.ret = te
				fd.file = p.file
				fd.module = p.mod
				if at(p, .Lt) do fd.type_params = parse_type_params(p)
				fd.params = parse_params(p)
				parse_body(p, fd)
				append(&sd.methods, fd)
			} else {
				append(&sd.fields, Param{name = name.text, texpr = te, line = line, tags = tags})
				// `float x, y;` shorthand
				for accept(p, .Comma) {
					n2 := expect(p, .Ident, "field name")
					append(&sd.fields, Param{name = n2.text, texpr = te, line = line, tags = tags})
				}
				expect(p, .Semi)
			}
			resize(&p.type_params, m_tp_mark)
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.structs, sd)

	case .K_Enum:
		advance(p)
		ed := new(Enum_Decl)
		ed.name = qual(p, expect(p, .Ident, "enum name").text)
		ed.file = p.file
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
			if at(p, .String) {
				m.has_text = true
				m.text = advance(p).text
			}
			append(&ed.members, m)
			if !accept(p, .Comma) do break
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.enums, ed)

	case .K_Union:
		advance(p)
		ud := new(Union_Decl)
		ud.name = qual(p, expect(p, .Ident, "union name").text)
		ud.file = p.file
		ud.line = t.line
		ud.module = p.mod
		expect(p, .LBrace)
		for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
			vt := expect(p, .Ident, "union variant")
			v := Union_Variant_Decl{name = vt.text, line = vt.line}
			if accept(p, .LParen) {
				for !p.failed && !at(p, .RParen) {
					line := peek(p).line
					te := parse_type(p)
					name := expect(p, .Ident, "payload field name")
					append(&v.fields, Param{name = name.text, texpr = te, line = line})
					if !accept(p, .Comma) do break
				}
				expect(p, .RParen)
			}
			append(&ud.variants, v)
			if !accept(p, .Comma) do break
		}
		expect(p, .RBrace)
		accept(p, .Semi)
		append(&ast.unions, ud)

	case .K_Interface:
		advance(p)
		id := new(Iface_Decl)
		id.name = qual(p, expect(p, .Ident, "interface name").text)
		id.line = t.line
		id.file = p.file
		id.module = p.mod
		id.type_params = parse_type_params(p)
		tp_mark := len(p.type_params)
		append(&p.type_params, ..id.type_params[:])
		defer resize(&p.type_params, tp_mark)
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

	case .K_Auto, .K_Const:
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
		old_typedef(p)

	case .Ident, .K_Map, .K_Fn:
		// Contextual top-level test block: `test "description" { ... }`
		if t.kind == .Ident && t.text == "test" && peek(p, 1).kind == .String {
			advance(p)
			tname := advance(p).text
			fd := new(Func_Decl)
			fd.name = qual(p, fmt.aprintf("__test_%d", len(ast.tests)))
			fd.line = t.line
			fd.ret = new(Type_Expr)
			fd.ret.name = "void"
			fd.ret.result = true // void! so `try` works inside test blocks
			fd.ret.line = t.line
			fd.file = p.file
			fd.module = p.mod
			parse_body(p, fd)
			append(&ast.funcs, fd)
			append(&ast.tests, Test_Decl{name = tname, fdecl = fd})
			return
		}
		// alias Name = Type;
		if t.kind == .Ident && t.text == "alias" && peek(p, 1).kind == .Ident && peek(p, 2).kind == .Eq {
			advance(p)
			name := advance(p)
			advance(p)
			te := parse_type(p)
			expect(p, .Semi)
			add_type_alias(p, ast, name.text, t.line, te)
			return
		}
		// signature Ret Name(Params);
		if t.kind == .Ident && t.text == "signature" && signature_name_at(p.toks, p.pos) > 0 {
			parse_signature(p, ast)
			return
		}
		tp_mark := len(p.type_params)
		fn_tp := peek_generic_func_params(p)
		if len(fn_tp) > 0 do append(&p.type_params, ..fn_tp[:])
		defer resize(&p.type_params, tp_mark)
		if t.kind == .Ident && type_name_len(p) == 0 {
			error(p, t.line, "expected a declaration, got '%s'", t.text)
			return
		}
		te := parse_type(p)
		name := expect(p, .Ident, "function or variable name")
		if !at(p, .LParen) && !(len(fn_tp) > 0 && at(p, .Lt)) {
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
		if at(p, .Lt) do fd.type_params = parse_type_params(p)
		fd.params = parse_params(p, true)
		parse_body(p, fd)
		append(&ast.funcs, fd)

	case:
		error(p, t.line, "expected a declaration, got %s", tok_name(t.kind))
	}
}

// `fn(int) -> int`, `fn(int x) -> int { ... }` and `typedef` are how older scripts
// write what is now `int(int)`, `x => ...`, `signature` and `alias`. The words are
// still reserved, to say how to write it instead.

// The tokens from k up to end, as text; "..." if there is something old in them.
@(private="file")
source_text :: proc(p: ^Parser, k, end: int) -> string {
	b := strings.builder_make(context.temp_allocator)
	word := false
	key_end := -1 // the ']' of map[K]: no space before the value type
	for i in k ..< end {
		t := peek(p, i)
		if t.kind == .K_Fn || t.kind == .String do return "..."
		is_word := t.kind == .Ident || t.kind >= .K_Class
		if is_word && word do strings.write_byte(&b, ' ')
		#partial switch t.kind { // only names and words keep their text
		case .Comma:    strings.write_string(&b, ", ")
		case .Dot:      strings.write_string(&b, ".")
		case .Lt:       strings.write_string(&b, "<")
		case .Gt:       strings.write_string(&b, ">")
		case .Shr:      strings.write_string(&b, ">>")
		case .LParen:   strings.write_string(&b, "(")
		case .RParen:   strings.write_string(&b, ")")
		case .LBracket: strings.write_string(&b, "[")
		case .RBracket: strings.write_string(&b, "]")
		case .Bang:     strings.write_string(&b, "!")
		case .Int:      strings.write_i64(&b, t.ival)
		case .K_Map:
			strings.write_string(&b, "map")
			depth := 0
			for j in i + 1 ..< end {
				if peek(p, j).kind == .LBracket do depth += 1
				if peek(p, j).kind == .RBracket do depth -= 1
				if depth == 0 {
					key_end = j
					break
				}
			}
		case:
			if t.text == "" do return "..."
			strings.write_string(&b, t.text)
		}
		word = is_word || t.kind == .RBracket && i != key_end || t.kind == .Gt || t.kind == .Shr || t.kind == .RParen || t.kind == .Bang
	}
	return strings.to_string(b)
}

// Takes `fn(params) -> ret` at k apart. Not ok if it isn't one.
@(private="file")
old_fn_parts :: proc(p: ^Parser, k: int) -> (params, names, ret: string, end: int, ok: bool) {
	if peek(p, k + 1).kind != .LParen do return
	end = skip_parens(p, k + 1)
	params = source_text(p, k + 2, end - 1)
	b := strings.builder_make(context.temp_allocator)
	depth := 0
	for i in k + 1 ..< end {
		#partial switch peek(p, i).kind {
		case .LParen, .LBracket, .Lt: depth += 1
		case .RParen, .RBracket, .Gt: depth -= 1
		}
		if peek(p, i).kind == .Ident && (depth == 1 && peek(p, i + 1).kind == .Comma || i + 2 == end) {
			if strings.builder_len(b) > 0 do strings.write_string(&b, ", ")
			strings.write_string(&b, peek(p, i).text)
		}
	}
	names = strings.to_string(b)
	ret = "void"
	if peek(p, end).kind == .Arrow {
		gt_rem := 0
		from := end + 1
		if peek(p, from).kind == .K_Fn {
			_, _, _, e := old_fn_parts(p, from) or_return
			ret, end = "...", e
		} else {
			e := skip_type_expr(p, from, &gt_rem) or_return
			if peek(p, e).kind == .Bang do e += 1
			ret, end = source_text(p, from, e), e
		}
	}
	return params, names, ret, end, true
}

@(private="file")
old_fn :: proc(p: ^Parser) {
	line := peek(p).line
	params, names, ret, end, ok := old_fn_parts(p, 0)
	if !ok {
		error(p, line, "a function is written without a keyword, its result first: int add(int a, int b) {{ return a + b; }}")
	} else if peek(p, end).kind == .LBrace {
		error(p, line, "lambdas are no longer written with 'fn': (%s) => {{ ... }}, or %s(%s) => {{ ... }} where nothing else says the types",
			names, ret, params)
	} else {
		error(p, line, "function types are no longer written with 'fn': this is %s(%s)", ret, params)
	}
}

@(private="file")
old_typedef :: proc(p: ^Parser) {
	line := peek(p).line
	if params, _, ret, end, ok := old_fn_parts(p, 1); ok && peek(p, 1).kind == .K_Fn && peek(p, end).kind == .Ident {
		error(p, line, "'typedef' is gone: signature %s %s(%s);", ret, peek(p, end).text, params)
		return
	}
	end := 1
	for peek(p, end).kind != .Semi && peek(p, end).kind != .EOF do end += 1
	if end > 2 && peek(p, end - 1).kind == .Ident {
		error(p, line, "'typedef' is gone: alias %s = %s;", peek(p, end - 1).text, source_text(p, 1, end - 1))
	} else {
		error(p, line, "'typedef' is gone: alias Name = Type;")
	}
}

@(private="file")
add_type_alias :: proc(p: ^Parser, ast: ^File_AST, name: string, line: int, te: ^Type_Expr) -> ^Typedef_Decl {
	td := new(Typedef_Decl)
	td.name = qual(p, name)
	td.line = line
	td.texpr = te
	td.file = p.file
	td.module = p.mod
	append(&ast.typedefs, td)
	return td
}

// signature Ret Name(Params);   signature Ret Name<T, U>(Params);
@(private="file")
parse_signature :: proc(p: ^Parser, ast: ^File_AST) {
	name_at := signature_name_at(p.toks, p.pos)
	line := advance(p).line
	tp_mark := len(p.type_params)
	defer resize(&p.type_params, tp_mark)
	for k := name_at + 1; p.toks[k].kind != .LParen; k += 1 { // the return type can use them too
		if p.toks[k].kind == .Ident do append(&p.type_params, p.toks[k].text)
	}
	te := new(Type_Expr)
	te.name = "fn"
	te.is_fn = true
	te.line = line
	te.ret = parse_type(p)
	name := expect(p, .Ident, "for the signature")
	type_params := parse_type_params(p)
	parse_fn_type_params(p, te)
	expect(p, .Semi)
	add_type_alias(p, ast, name.text, line, te).type_params = type_params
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

@(private="file")
parse_body :: proc(p: ^Parser, fd: ^Func_Decl) {
	outer := p.yields
	p.yields = false
	start := p.pos
	fd.body = parse_block(p)
	fd.yields = p.yields
	p.yields = outer
	if !fd.yields do return
	fd.src_hash = 14695981039346656037
	for t in p.toks[start:p.pos] {
		mix :: proc(h: ^u64, v: u64) { h^ = (h^ ~ v) * 1099511628211 }
		mix(&fd.src_hash, u64(t.kind))
		mix(&fd.src_hash, u64(t.ival))
		mix(&fd.src_hash, transmute(u64)t.fval)
		for b in transmute([]u8)t.text do mix(&fd.src_hash, u64(b))
	}
}

// [const] (auto | Type) name [= expr]
@(private="file")
parse_var_decl :: proc(p: ^Parser) -> ^Node {
	line := peek(p).line
	n := new_node(.Var_Decl, line)
	n.bval = accept(p, .K_Const)
	if !accept(p, .K_Auto) {
		n.texpr = parse_type(p)
	}
	n.name = expect(p, .Ident, "variable name").text
	if accept(p, .Eq) {
		n.a = parse_expr(p)
	}
	if n.bval && n.a == nil {
		error(p, line, "'const' declaration of '%s' needs an initializer", n.name)
	} else if n.texpr == nil && n.a == nil {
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
			save_gt := p.gt_split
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
				if accept(p, .DotDot) {
					r := new_node(.Range, t.line)
					r.a = n.a
					r.b = parse_expr(p)
					n.a = r
				}
				expect(p, .RParen)
				n.b = parse_stmt(p)
				return n
			}
			if second != nil {
				error(p, t.line, "expected ':' in a for-each loop")
				return new_node(.Block, t.line)
			}
			p.pos = save
			p.gt_split = save_gt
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
	case .K_Match:
		return parse_match(p)
	case .K_Break:
		advance(p)
		expect(p, .Semi)
		return new_node(.Break, t.line)
	case .K_Continue:
		advance(p)
		expect(p, .Semi)
		return new_node(.Continue, t.line)
	case .K_Yield:
		advance(p)
		n := new_node(.Yield, t.line)
		if !at(p, .Semi) do n.a = parse_expr(p)
		expect(p, .Semi)
		p.yields = true
		return n
	case .K_Defer:
		advance(p)
		n := new_node(.Defer, t.line)
		n.a = parse_stmt(p)
		return n
	}

	if looks_like_decl(p) {
		n := parse_var_decl(p)
		expect(p, .Semi)
		return n
	}
	if t.kind == .Ident && (t.text == "signature" || t.text == "alias") && peek(p, 1).kind == .Ident {
		error(p, t.line, "'%s' goes outside of functions and classes", t.text)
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

// ternary [catch value | catch (e) { block } | catch return/break/continue]
parse_expr :: proc(p: ^Parser) -> ^Node {
	e := parse_ternary(p)
	if at(p, .K_Else) {
		// An if's else always comes after a ';' or '}', never straight after an expression.
		error(p, peek(p).line, "an error is handled with `catch`, not `else`: f() catch value, or f() catch (e) {{ ... }}")
		return e
	}
	if !at(p, .K_Catch) do return e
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
	cond := parse_pipe(p)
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
at_ident :: #force_inline proc(p: ^Parser, word: string, k := 0) -> bool {
	t := peek(p, k)
	return t.kind == .Ident && t.text == word
}

@(private="file")
accept_ident :: proc(p: ^Parser, word: string) -> bool {
	if at_ident(p, word) { advance(p); return true }
	return false
}

// Left-to-right pipe:
//   x |> f          -> f(x)
//   x |> f(a, b)    -> f(x, a, b)
//   q |> union r    -> set operation stage
@(private="file")
parse_pipe :: proc(p: ^Parser) -> ^Node {
	left := parse_binary(p, 1)
	for !p.failed && at(p, .PipeGt) {
		t := advance(p)
		if at_ident(p, "union") || at_ident(p, "intersect") || at_ident(p, "except") {
			st := parse_query_stage(p, t.line)
			if left.kind == .Query {
				append(&left.list, st)
			} else {
				q := new_node(.Query, t.line)
				q.a = left
				append(&q.list, st)
				left = q
			}
			continue
		}
		rhs := parse_binary(p, 1)
		if rhs.kind == .Call {
			new_args := make([dynamic]^Node, 0, len(rhs.list) + 1)
			append(&new_args, left)
			append(&new_args, ..rhs.list[:])
			rhs.list = new_args
			left = rhs
		} else {
			call := new_node(.Call, t.line)
			call.a = rhs
			append(&call.list, left)
			left = call
		}
	}
	return left
}

@(private="file")
binary_prec :: proc(k: Tok) -> int {
	#partial switch k {
	case .QuestionQuestion: return 1
	case .OrOr:   return 2
	case .AndAnd: return 3
	case .Pipe:   return 4
	case .Caret:  return 5
	case .Amp:    return 6
	case .EqEq, .NotEq: return 7
	case .Lt, .LtEq, .Gt, .GtEq, .K_Is: return 8
	case .Shl, .Shr: return 9
	case .Plus, .Minus: return 10
	case .Star, .Slash, .Percent: return 11
	}
	return 0
}

@(private="file")
parse_binary :: proc(p: ^Parser, min_prec: int) -> ^Node {
	left := parse_unary(p)
	for !p.failed {
		t := peek(p)
		// `s like "pattern"` / `s ilike "pattern"` (contextual keywords)
		if min_prec <= 8 && at_like(p) {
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
			// Smart binding: `if (e is Orc orc)`
			if at(p, .Ident) && !at_like(p) {
				n.name = advance(p).text
			}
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
		case .Lt:
			// Explicit generic call: `first<int>(xs)`, `mod.first<int>(xs)`, `box.map<string>(f)`
			if (e.kind == .Ident || e.kind == .Member) {
				if k_end, ok := skip_type_args(p, 0); ok && peek(p, k_end).kind == .LParen {
					advance(p) // '<'
					targs: [dynamic]^Type_Expr
					for !p.failed {
						append(&targs, parse_plain_type(p))
						if !accept(p, .Comma) do break
					}
					expect_gt(p, "after type arguments")
					expect(p, .LParen)
					n := new_node(.Call, t.line)
					n.a = e
					n.type_args = targs
					for !p.failed && !at(p, .RParen) {
						append(&n.list, parse_expr(p))
						if !accept(p, .Comma) do break
					}
					expect(p, .RParen)
					e = n
					continue
				}
			}
			return e
		case .LParen:
			advance(p)
			n := new_node(.Call, t.line)
			n.a = e
			// Allow type expressions (including slices/maps like `Vertex[]`, `u16[]`) in `type_of(...)` and `sizeof(...)`.
			if e.kind == .Ident && (e.name == "type_of" || e.name == "sizeof") && looks_like_type_arg(p) {
				tn := new_node(.Type_Ref, peek(p).line)
				tn.texpr = parse_plain_type(p)
				append(&n.list, tn)
				expect(p, .RParen)
				e = n
				continue
			}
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
		case .QuestionDot:
			advance(p)
			mname := expect(p, .Ident, "member name").text
			if accept(p, .LParen) {
				n := new_node(.Opt_Call, t.line)
				n.a = e
				n.name = mname
				for !p.failed && !at(p, .RParen) {
					append(&n.list, parse_expr(p))
					if !accept(p, .Comma) do break
				}
				expect(p, .RParen)
				e = n
			} else {
				n := new_node(.Opt_Member, t.line)
				n.a = e
				n.name = mname
				e = n
			}
		case:
			// Contextual postfix copy-update: `expr with { x = 10, .y = 20 }`
			if at_ident(p, "with") && peek(p, 1).kind == .LBrace {
				wt := advance(p)
				n := new_node(.With, wt.line)
				n.a = e
				expect(p, .LBrace)
				for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
					accept(p, .Dot) // allow both `x = 10` and `.x = 10`
					fname := expect(p, .Ident, "field name").text
					expect(p, .Eq)
					append(&n.names, fname)
					append(&n.list, parse_expr(p))
					if !accept(p, .Comma) do break
				}
				expect(p, .RBrace)
				e = n
				continue
			}
			return e
		}
	}
	return e
}

@(private="file")
parse_compound_body :: proc(p: ^Parser, n: ^Node) {
	expect(p, .LBrace)
	for !p.failed && !at(p, .RBrace) {
		if accept(p, .DotDot) {
			if n.a != nil {
				error(p, peek(p).line, "only one '..base' spread is allowed in a struct/class literal")
			}
			n.a = parse_expr(p)
			if !accept(p, .Comma) do break
			continue
		}
		if at(p, .Dot) && peek(p, 1).kind == .Ident && peek(p, 2).kind == .Eq {
			advance(p)
			name := expect(p, .Ident, "field name").text
			expect(p, .Eq)
			append(&n.names, name)
		} else if at(p, .Ident) && peek(p, 1).kind == .Eq {
			name := advance(p).text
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

// (a, b) =>   (this, a) =>   () =>
@(private="file")
at_untyped_lambda :: proc(p: ^Parser) -> bool {
	k := 1
	if peek(p, k).kind != .RParen {
		for {
			if peek(p, k).kind != .Ident && peek(p, k).kind != .K_This do return false
			k += 1
			if peek(p, k).kind != .Comma do break
			k += 1
		}
		if peek(p, k).kind != .RParen do return false
	}
	return peek(p, k + 1).kind == .FatArrow
}

@(private="file")
parse_untyped_lambda :: proc(p: ^Parser) -> ^Node {
	fd := new(Func_Decl)
	fd.line = peek(p).line
	fd.untyped = true
	one := !accept(p, .LParen)
	for !p.failed && !at(p, .RParen) {
		t := advance(p) // a name or `this`: the caller has looked
		if t.kind == .K_This && len(fd.params) > 0 do error(p, t.line, "only the first parameter can be 'this'")
		append(&fd.params, Param{name = t.text, line = t.line})
		if one || !accept(p, .Comma) do break
	}
	if !one do expect(p, .RParen)
	return parse_lambda_body(p, fd)
}

// Ret(params) =>
@(private="file")
at_typed_lambda :: proc(p: ^Parser) -> bool {
	k := type_name_len(p)
	if k == 0 do return false
	k, _ = skip_type_args(p, k)
	if peek(p, k).kind == .Dot && peek(p, k + 1).kind == .Ident do k += 2
	k = skip_array_dims(p, k)
	for {
		if peek(p, k).kind == .Bang do k += 1
		if peek(p, k).kind != .LParen do return false
		k = skip_parens(p, k)
		if peek(p, k).kind == .FatArrow do return true
	}
}

@(private="file")
parse_typed_lambda :: proc(p: ^Parser) -> ^Node {
	fd := new(Func_Decl)
	fd.line = peek(p).line
	fd.ret = parse_base_type(p)
	for !p.failed {
		if accept(p, .Bang) do fd.ret.result = true
		if peek(p, skip_parens(p, 0)).kind == .FatArrow do break
		ft := new(Type_Expr) // a function that gives a function: int(int)(int a) => ...
		ft.name = "fn"
		ft.is_fn = true
		ft.line = fd.line
		ft.ret = fd.ret
		parse_fn_type_params(p, ft)
		fd.ret = ft
	}
	fd.params = parse_params(p, true)
	return parse_lambda_body(p, fd)
}

@(private="file")
parse_lambda_body :: proc(p: ^Parser, fd: ^Func_Decl) -> ^Node {
	fd.file = p.file
	fd.module = p.mod
	n := new_node(.Lambda, fd.line)
	n.fdecl = fd
	expect(p, .FatArrow)
	if at(p, .LBrace) {
		parse_body(p, fd)
		return n
	}
	fd.is_expr = true
	fd.body = new_node(.Block, peek(p).line)
	append(&fd.body.list, parse_simple_stmt(p))
	return n
}

@(private="file")
parse_primary :: proc(p: ^Parser) -> ^Node {
	t := peek(p)
	#partial switch t.kind {
	case .Int:
		advance(p)
		n := new_node(.Int_Lit, t.line)
		n.ival = t.ival
		n.uval = t.uval
		n.is_u64 = t.is_u64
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
		if peek(p, 1).kind == .FatArrow do return parse_untyped_lambda(p)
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
		old_fn(p)
		return new_node(.Null_Lit, t.line)
	case .Dot:
		advance(p)
		n := new_node(.Enum_Sel, t.line)
		n.name = expect(p, .Ident, "enum member").text
		return n
	case .LParen:
		if at_untyped_lambda(p) do return parse_untyped_lambda(p)
		gt_rem := 0
		if k, ok := skip_type_expr(p, 1, &gt_rem); ok && gt_rem == 0 && (peek(p, k).kind == .Ident || peek(p, k).kind == .K_This) &&
		   peek(p, skip_parens(p, 0)).kind == .FatArrow {
			error(p, t.line, "a lambda with types starts with the type of its result: int(int a, int b) => a + b. Where the types are known, leave them all out: (a, b) => a + b")
			return new_node(.Int_Lit, t.line)
		}
		advance(p)
		e := parse_expr(p)
		expect(p, .RParen)
		return e
	case .LBracket:
		advance(p)
		if at(p, .RBracket) {
			advance(p)
			return new_node(.Array_Lit, t.line)
		}
		first := parse_expr(p)
		// List comprehension shorthand: [expr for x in xs] / [expr for x in xs if cond]
		if accept(p, .K_For) {
			alias := expect(p, .Ident, "loop variable").text
			if !accept_ident(p, "in") {
				error(p, peek(p).line, "expected 'in' in list comprehension")
			}
			src := parse_expr(p)
			cond: ^Node
			if accept(p, .K_If) do cond = parse_expr(p)
			expect(p, .RBracket)
			q := new_node(.Query, t.line)
			q.a = src
			q.name = alias
			q.bval = true // a comprehension: see check_bare_names
			if cond != nil {
				ws := new_node(.Query_Stage, cond.line)
				ws.stage = .Where
				ws.a = cond
				append(&q.list, ws)
			}
			ss := new_node(.Query_Stage, first.line)
			ss.stage = .Select
			ss.a = first
			append(&q.list, ss)
			return q
		}
		n := new_node(.Array_Lit, t.line)
		append(&n.list, first)
		for !p.failed && accept(p, .Comma) {
			if at(p, .RBracket) do break
			append(&n.list, parse_expr(p))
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
		if peek(p, 1).kind == .FatArrow do return parse_untyped_lambda(p)
		if at_typed_lambda(p) do return parse_typed_lambda(p)
		// Contextual `from <source> [as <alias>] |> ...` query pipeline
		if t.text == "from" && looks_like_query_from(p) {
			return parse_query(p)
		}
		// Generic / slice / fixed-array type cast (`Pair<int, string>(x)`, `Vertex[](x)`, `f32[4](x)`),
		// unbound generic method (`Pair<int, string>.swap`), or typed literal (`Pair<int, string>{...}`, `f32[4]{...}`)
		if tlen := type_name_len(p); tlen > 0 {
			full, is_qualified := qualified_type_at(p, 0)
			if !is_qualified {
				full, _ = type_full(p, t.text)
			}
			if peek(p, tlen).kind == .Dot && peek(p, tlen + 1).kind == .Ident && peek(p, tlen + 2).kind == .LBrace {
				variant := peek(p, tlen + 1)
				for _ in 0 ..< tlen + 2 do advance(p)
				n := new_node(.Struct_Lit, t.line)
				n.texpr = &Type_Expr{name = fmt.tprintf("%s.%s", full, variant.text), line = t.line}
				parse_compound_body(p, n)
				return n
			}
			k_ta, has_ta := skip_type_args(p, tlen)
			k := skip_array_dims(p, k_ta)
			if has_ta || k > tlen {
				after := peek(p, k).kind
				if after == .LParen || (has_ta && k == k_ta && after == .Dot) {
					tn := new_node(.Type_Ref, t.line)
					tn.texpr = parse_base_type(p, member = false)
					return tn
				}
				if after == .LBrace {
					n := new_node(.Struct_Lit, t.line)
					n.texpr = parse_base_type(p, member = false)
					parse_compound_body(p, n)
					return n
				}
			}
		}
		// Typed compound literal: Vec2{1, 2}, Vec2{.x = 1}, vec2.Vec2{1, 2}
		if full, ok := qualified_type_at(p, 0); ok && peek(p, 3).kind == .Dot && peek(p, 4).kind == .Ident && peek(p, 5).kind == .LBrace {
			variant := peek(p, 4)
			for _ in 0 ..< 5 do advance(p)
			n := new_node(.Struct_Lit, t.line)
			n.texpr = &Type_Expr{name = fmt.tprintf("%s.%s", full, variant.text), line = t.line}
			parse_compound_body(p, n)
			return n
		}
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

// Is a match case label a type case (`case Orc:`, `case Orc o:`, `case Pair<int, string> p:`)?
@(private="file")
looks_like_type_case :: proc(p: ^Parser) -> bool {
	k := type_name_len(p)
	if k == 0 do return false
	k, _ = skip_type_args(p, k)
	k = skip_array_dims(p, k)
	after := peek(p, k).kind
	if after == .Colon || after == .Comma || after == .K_If do return true
	if after == .Ident {
		next := peek(p, k + 1).kind
		return next == .Colon || next == .K_If
	}
	return false
}

// match (subject) {
//     case 1, 2, 5..9:                 values and inclusive ranges
//     case like "go *" (dir):          glob pattern with captures
//     case "hp" if hp > 0:             any case can have a guard
//     default:
// }
// No fallthrough; `break` leaves the match.
@(private="file")
parse_match :: proc(p: ^Parser) -> ^Node {
	t := advance(p)
	n := new_node(.Match, t.line)
	n.bval = accept(p, .Bang) // match! (x): exhaustive enum check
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
				} else if looks_like_type_case(p) {
					lab := new_node(.Is, lt.line)
					lab.texpr = parse_plain_type(p)
					if at(p, .Ident) && !at_like(p) {
						lab.name = advance(p).text
					}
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
			if len(cl.list) == 1 && cl.list[0].kind == .Enum_Sel && at(p, .Ident) {
				cl.name = advance(p).text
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

// ---------------------------------------------------------------------------
// Query pipelines: from <src> [as <alias>] |> <stage> |> ...
// ---------------------------------------------------------------------------

// Disambiguates `from <expr> [as <alias>] |> ...` from a variable or function
// named `from` (e.g. `int from = 0;`, `from.read_line()`, `from(x)`).
@(private="file")
looks_like_query_from :: proc(p: ^Parser) -> bool {
	k := 1
	t := peek(p, k)
	#partial switch t.kind {
	case .Ident, .K_This:
		k += 1
	case .LParen, .LBracket:
		open := t.kind
		close: Tok = .RParen if open == .LParen else .RBracket
		depth := 1
		k += 1
		for depth > 0 {
			tk := peek(p, k).kind
			if tk == .EOF do return false
			if tk == open do depth += 1
			else if tk == close do depth -= 1
			k += 1
		}
	case:
		return false
	}
	// Skip postfix chains: `.field`, `(...)`, `[...]`
	for {
		tk := peek(p, k).kind
		if tk == .Dot && peek(p, k + 1).kind == .Ident {
			k += 2
		} else if tk == .LParen || tk == .LBracket {
			open := tk
			close: Tok = .RParen if open == .LParen else .RBracket
			depth := 1
			k += 1
			for depth > 0 {
				nt := peek(p, k).kind
				if nt == .EOF do return false
				if nt == open do depth += 1
				else if nt == close do depth -= 1
				k += 1
			}
		} else {
			break
		}
	}
	after := peek(p, k)
	if after.kind == .PipeGt do return true
	if after.kind == .Ident && after.text == "as" && peek(p, k + 1).kind == .Ident do return true
	return false
}

// Expression inside a query stage: allows binary & ternary, stops before `|>`.
@(private="file")
parse_stage_expr :: proc(p: ^Parser) -> ^Node {
	cond := parse_binary(p, 1)
	if at(p, .Question) {
		t := advance(p)
		n := new_node(.Ternary, t.line)
		n.a = cond
		n.b = parse_stage_expr(p)
		expect(p, .Colon)
		n.c = parse_stage_expr(p)
		return n
	}
	return cond
}

@(private="file")
parse_query :: proc(p: ^Parser) -> ^Node {
	t := advance(p) // 'from'
	q := new_node(.Query, t.line)
	q.a = parse_postfix(p)
	if accept_ident(p, "as") {
		q.name = expect(p, .Ident, "table alias").text
	}
	for !p.failed && at(p, .PipeGt) {
		pt := advance(p)
		st := parse_query_stage(p, pt.line)
		append(&q.list, st)
	}
	return q
}

@(private="file")
parse_query_named_block :: proc(p: ^Parser, names: ^[dynamic]string, exprs: ^[dynamic]^Node) {
	expect(p, .LBrace)
	for !p.failed && !at(p, .RBrace) && !at(p, .EOF) {
		nm := expect(p, .Ident, "field name").text
		expect(p, .Eq)
		ex := parse_stage_expr(p)
		append(names, nm)
		append(exprs, ex)
		if !accept(p, .Comma) do break
	}
	expect(p, .RBrace)
}

@(private="file")
parse_query_stage :: proc(p: ^Parser, line: int) -> ^Node {
	st := new_node(.Query_Stage, line)
	t := peek(p)
	if t.kind != .Ident {
		error(p, t.line, "expected a query stage after '|>', got %s", tok_name(t.kind))
		return st
	}
	switch t.text {
	case "where":
		advance(p)
		st.stage = .Where
		st.a = parse_stage_expr(p)
	case "left":
		advance(p)
		if !accept_ident(p, "join") {
			error(p, peek(p).line, "expected 'join' after 'left'")
			return st
		}
		st.stage = .Join
		st.bval = true
		st.a = parse_postfix(p)
		if accept_ident(p, "as") do st.name = expect(p, .Ident, "join alias").text
		if !accept_ident(p, "on") do error(p, peek(p).line, "expected 'on' in join")
		st.b = parse_stage_expr(p)
	case "join":
		advance(p)
		st.stage = .Join
		st.a = parse_postfix(p)
		if accept_ident(p, "as") do st.name = expect(p, .Ident, "join alias").text
		if !accept_ident(p, "on") do error(p, peek(p).line, "expected 'on' in join")
		st.b = parse_stage_expr(p)
	case "derive":
		advance(p)
		st.stage = .Derive
		parse_query_named_block(p, &st.names, &st.list)
	case "group":
		advance(p)
		st.stage = .Group
		for !p.failed {
			append(&st.list, parse_stage_expr(p))
			if !accept(p, .Comma) do break
		}
		if accept_ident(p, "aggregate") {
			parse_query_named_block(p, &st.names, &st.vals)
		}
	case "aggregate":
		advance(p)
		st.stage = .Group
		parse_query_named_block(p, &st.names, &st.vals)
	case "distinct":
		advance(p)
		st.stage = .Distinct
		if accept_ident(p, "by") {
			for !p.failed {
				append(&st.list, parse_stage_expr(p))
				if !accept(p, .Comma) do break
			}
		}
	case "order":
		advance(p)
		st.stage = .Order
		for !p.failed {
			append(&st.list, parse_stage_expr(p))
			desc := false
			if accept_ident(p, "desc") {
				desc = true
			} else {
				accept_ident(p, "asc")
			}
			append(&st.flags, desc)
			if !accept(p, .Comma) do break
		}
	case "skip":
		advance(p)
		st.stage = .Skip
		st.a = parse_stage_expr(p)
	case "take":
		advance(p)
		st.stage = .Take
		st.a = parse_stage_expr(p)
	case "select":
		advance(p)
		st.stage = .Select
		st.a = parse_stage_expr(p)
	case "union":
		advance(p)
		st.stage = .Set_Op
		if accept_ident(p, "all") {
			st.set_op = .Union_All
		} else {
			st.set_op = .Union
		}
		st.a = parse_stage_expr(p)
	case "intersect":
		advance(p)
		st.stage = .Set_Op
		st.set_op = .Intersect
		st.a = parse_stage_expr(p)
	case "except":
		advance(p)
		st.stage = .Set_Op
		st.set_op = .Except
		st.a = parse_stage_expr(p)
	case "to_batch":
		advance(p)
		st.stage = .To_Batch
	case:
		error(p, t.line, "unknown query stage '%s' (expected where, join, derive, group, aggregate, distinct, order, skip, take, select, union, intersect, except, or to_batch)", t.text)
		advance(p)
	}
	return st
}
