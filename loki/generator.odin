package loki

import "core:fmt"

// ---------------------------------------------------------------------------
// Generators: functions with `yield`, which return Iter<T> or TryIter<T>.
// ---------------------------------------------------------------------------
//
//   Iter<int> count(int n) { for (int i : 0..n) yield i; }
//
// becomes a class, its frame, and three functions:
//
//   count(n)        makes a frame with the parameters in it, and nothing else
//   frame.next()    has the body. `yield` moves the variables into the frame and
//                   returns true; the next call moves them back and jumps behind it
//   frame.close()   ends it early: runs the `defer`s that are waiting
//
// All of it is ordinary bytecode, so the VM, loki-c and loki-tp know nothing
// about generators. A `yield` is a statement, so no unfinished expression is on
// the stack then, and the variables are all there is to keep.
//
// next() is laid out as: a jump to the dispatcher, the body, the dispatcher. That
// comes last because only then is it known where the body can be resumed.

// The frame's first fields. `value` is what the interface asks for.
@(private="file") VALUE   :: 0
@(private="file") STATE   :: 1
@(private="file") CLOSING :: 2 // next() was called by close()

// What STATE says. A yield is FIRST_YIELD plus its number.
@(private="file") DONE        :: 0 // or running, so that it can't call itself
@(private="file") START       :: 1
@(private="file") FIRST_YIELD :: 2

@(private)
Gen_Saved :: struct {
	slot, field: int,
	type:        ^Type,
}

@(private)
Gen_Resume :: struct {
	pc:     int,
	saved:  []Gen_Saved,
	marks:  []int, // slots with a Mark, for loops inside a `catch`
	defers: bool,
}

@(private)
Generator :: struct {
	func:     ^Func, // the function as the script calls it
	frame:    ^Type,
	next:     ^Func,
	elem:     ^Type,
	fields:   map[[2]int]int, // slot and type -> field
	captures: [dynamic]int,   // capture -> field
	start:    Gen_Resume,     // the parameters
	resumes:  [dynamic]Gen_Resume,
}

// The T of an Iter<T> or TryIter<T>.
@(private)
iter_elem :: proc(t: ^Type) -> (elem: ^Type, can_fail: bool, ok: bool) {
	if t == nil || t.kind != .Interface || t.origin_iface == nil || len(t.origin_args) != 1 do return
	id := t.origin_iface
	if id.module == nil || !id.module.is_prelude do return
	switch id.name {
	case "Iter":    return t.origin_args[0], false, true
	case "TryIter": return t.origin_args[0], true, true
	}
	return
}

// Call when the state of c for f is ready and nothing is compiled yet. What
// follows is the body of next(), until gen_end().
@(private)
gen_begin :: proc(c: ^Compiler, f: ^Func) {
	prog := c.prog
	elem, can_fail, ok := iter_elem(f.ret)
	if !ok {
		if f.ret.kind == .Result {
			if e, _, is_iter := iter_elem(f.ret.elem); is_iter {
				c_error(c, f.decl.line, "a function with `yield` can't return 'Iter<%s>!': its errors come up later, while it runs. Return 'TryIter<%s>'", type_name(e), type_name(e))
				return
			}
		}
		c_error(c, f.decl.line, "a function with `yield` returns 'Iter<T>', or 'TryIter<T>' if it can fail, not '%s'", type_name(f.ret))
		return
	}
	g := new(Generator)
	g.func = f
	g.elem = elem
	g.frame = program_add_type(prog, .Struct, fmt.aprintf("%s$iter", f.name))
	append(&g.frame.fields, Field{name = "value", type = elem})
	append(&g.frame.fields, Field{name = "state", type = prog.t_int})
	append(&g.frame.fields, Field{name = "closing", type = prog.t_bool})

	g.next = new(Func)
	g.next.name = f.name // for tracebacks
	g.next.file = f.file
	g.next.owner = g.frame
	g.next.ret = result_of(prog, prog.t_bool) if can_fail else prog.t_bool
	g.next.is_inst = true
	g.next.index = len(prog.funcs)
	append(&prog.funcs, g.next)
	append(&g.frame.methods, Method{name = "next", func = g.next, ret = g.next.ret})

	c.gen = g
	c.fn = g.next
	alloc_slot(c, false, g.frame)
	emit(c, .Jmp) // to the dispatcher
}

// Call once the receiver and the parameters have their slots.
@(private)
gen_params_done :: proc(c: ^Compiler) {
	if c.gen == nil || c.failed do return
	c.gen.start = Gen_Resume{pc = here(c), saved = gen_live(c)}
}

@(private="file")
gen_field :: proc(g: ^Generator, name: string, t: ^Type) -> int {
	append(&g.frame.fields, Field{name = name, type = t})
	return len(g.frame.fields) - 1
}

// The variables that have a value here. Temporaries of expressions have no type
// and are not needed after a statement.
@(private="file")
gen_live :: proc(c: ^Compiler) -> []Gen_Saved {
	g := c.gen
	all := make([dynamic]Gen_Saved)
	for slot in 1 ..< c.next_slot {
		t := c.slot_types[slot]
		if t == nil do continue
		field, ok := g.fields[{slot, t.index}]
		if !ok {
			field = gen_field(g, fmt.aprintf("v%d", len(g.frame.fields)), t)
			g.fields[{slot, t.index}] = field
		}
		append(&all, Gen_Saved{slot = slot, field = field, type = t})
	}
	return all[:]
}

@(private="file")
gen_set_int :: proc(c: ^Compiler, field, v: int) {
	emit(c, .Load_Local, 0)
	emit_int(c, i64(v))
	emit(c, .Set_Field, field)
}

@(private="file")
gen_return :: proc(c: ^Compiler, more: bool) {
	emit(c, .Const_Val, const_value(c, val_bool(more)))
	emit(c, .Ret)
}

// yield a;  or  yield;  which is `yield null;`
@(private)
compile_yield :: proc(c: ^Compiler, n: ^Node) {
	g := c.gen
	if g == nil {
		c_error(c, n.line, "`yield` is not possible here")
		return
	}
	if c.in_defer > 0 {
		c_error(c, n.line, "'yield' is not allowed inside a 'defer'")
		return
	}
	if c.deep_handlers > 0 {
		c_error(c, n.line, "'yield' is not possible in a `catch` in the middle of an expression: give what may fail a line of its own, like `T x = f() catch (e) {{ ... }};`")
		return
	}
	emit(c, .Load_Local, 0)
	if n.a == nil {
		if !is_ref_type(g.elem) {
			c_error(c, n.line, "`yield` needs a value here, a '%s'; `return;` ends a generator", type_name(g.elem))
			return
		}
		emit(c, .Push_Nil)
	} else {
		c.escape_depth += 1
		expr_to(c, n.a, g.elem)
		c.escape_depth -= 1
	}
	emit(c, .Set_Field, VALUE)
	if c.failed do return

	r := Gen_Resume{saved = gen_live(c), defers = has_any_defers(c)}
	for s in r.saved {
		emit(c, .Load_Local, 0)
		emit(c, Op.Load_Local_Val if is_prim_val(s.type) else Op.Take_Local, s.slot)
		emit(c, .Set_Field, s.field)
	}
	gen_set_int(c, STATE, FIRST_YIELD + len(g.resumes))
	gen_return(c, true)

	r.pc = here(c)
	marks := make([dynamic]int)
	for l in c.loops do if l.mark >= 0 do append(&marks, l.mark)
	r.marks = marks[:]
	append(&g.resumes, r)
	if r.defers {
		emit(c, .Load_Local, 0)
		emit(c, .Field, CLOSING)
		go_on := emit(c, .Jmp_False)
		emit_defers_from(c, 0)
		gen_return(c, false)
		patch(c, go_on, here(c))
	}
}

// At the end of the body, after its defers. STATE is DONE while it runs.
@(private)
gen_leave :: proc(c: ^Compiler) { gen_return(c, false) }

// `return;` ends it, and in a TryIter `return error(...);` does so with an error.
@(private)
gen_return_stmt :: proc(c: ^Compiler, n: ^Node) {
	if n.a == nil {
		if has_any_defers(c) do emit_defers_from(c, 0)
		gen_leave(c)
		return
	}
	if c.fn.ret.kind != .Result {
		c_error(c, n.line, "a function with `yield` gives its values with it: `return;` only ends it")
		return
	}
	c.whole = n.a
	t := expr(c, n.a, nil)
	if c.failed do return
	if t != c.prog.t_error {
		c_error(c, n.line, "a function with `yield` gives its values with it: it ends with `return;`, or with an error, not with '%s'", type_name(t))
		return
	}
	emit(c, .To_Err)
	if has_any_defers(c) {
		slot := alloc_slot(c)
		emit(c, .Store_Local, slot)
		emit_defers_from(c, 0)
		emit(c, .Take_Local, slot)
	}
	emit(c, .Ret)
}

// Pushes what a lambda has captured. A generator's body isn't the lambda itself:
// it finds a copy in the frame.
@(private)
emit_capture :: proc(c: ^Compiler, i: int) {
	g := c.gen
	if g == nil {
		emit(c, .Load_Capture, i)
		return
	}
	for len(g.captures) <= i {
		k := len(g.captures)
		append(&g.captures, gen_field(g, fmt.aprintf("c%d", k), c.captures[k].type))
	}
	emit(c, .Load_Local, 0)
	emit(c, .Field, g.captures[i])
}

// Frees what a field refers to, unless there is nothing to gain.
@(private="file")
gen_drop :: proc(c: ^Compiler, field: int) {
	t := c.gen.frame.fields[field].type
	if is_prim_val(t) || t.kind == .String || t.kind == .Binary do return
	emit(c, .Load_Local, 0)
	emit(c, .Zero, t.index)
	emit(c, .Set_Field, field)
}

// Call after the body, its end included. Leaves c.fn at the function itself.
@(private)
gen_end :: proc(c: ^Compiler) {
	g := c.gen
	if g == nil || c.failed do return
	prog := c.prog

	// --- the dispatcher ---
	patch(c, 0, here(c))
	c.line = g.func.decl.line
	c.next_slot = c.fn.n_locals // no slot that the body uses
	state := alloc_slot(c, true, prog.t_int)
	emit(c, .Load_Local, 0)
	emit(c, .Field, STATE)
	emit(c, .Store_Local_Val, state)
	gen_set_int(c, STATE, DONE)
	for i in -1 ..< len(g.resumes) {
		r := g.start if i < 0 else g.resumes[i]
		emit(c, .Load_Local_Val, state)
		emit_int(c, i64(START if i < 0 else FIRST_YIELD + i))
		emit(c, .Eq_I)
		other := emit(c, .Jmp_False)
		for s in r.saved {
			emit(c, .Load_Local, 0)
			emit(c, .Field, s.field)
			emit(c, Op.Store_Local_Val if is_prim_val(s.type) else Op.Store_Local, s.slot)
			gen_drop(c, s.field) // or a push would copy the array each time
		}
		for m in r.marks do emit(c, .Mark, m)
		emit(c, .Jmp, r.pc)
		patch(c, other, here(c))
	}
	gen_return(c, false)

	// --- close() ---
	cl := new(Func)
	cl.name = fmt.aprintf("%s$close", g.func.name)
	cl.file = g.func.file
	cl.owner = g.frame
	cl.ret = prog.t_void
	cl.is_inst = true
	cl.index = len(prog.funcs)
	cl.has_ref_locals = true
	append(&prog.funcs, cl)
	append(&g.frame.methods, Method{name = "close", func = cl, ret = cl.ret})
	c.fn = cl
	cl.n_locals = 1
	run := make([dynamic]int, context.temp_allocator)
	for r, i in g.resumes {
		if !r.defers do continue
		emit(c, .Load_Local, 0)
		emit(c, .Field, STATE)
		emit_int(c, i64(FIRST_YIELD + i))
		emit(c, .Eq_I)
		append(&run, emit(c, .Jmp_True))
	}
	if len(run) > 0 {
		skip := emit(c, .Jmp)
		for j in run do patch(c, j, here(c))
		emit(c, .Load_Local, 0)
		emit(c, .Const_Val, const_value(c, val_bool(true)))
		emit(c, .Set_Field, CLOSING)
		emit(c, .Load_Local, 0)
		emit(c, .Call_Method, g.next.index, 1)
		emit(c, .Pop)
		patch(c, skip, here(c))
	}
	gen_set_int(c, STATE, DONE)
	for i in CLOSING + 1 ..< len(g.frame.fields) do gen_drop(c, i)
	emit(c, .Ret_Void)

	// --- the function itself: a new frame ---
	c.fn = g.func
	n_in := len(g.func.params) + (1 if g.func.owner != nil else 0)
	c.fn.n_locals = n_in
	for f, i in g.frame.fields {
		if i == STATE {
			emit_int(c, START)
			continue
		}
		from := -1
		for s in g.start.saved do if s.field == i do from = s.slot - 1
		if from >= 0 {
			emit(c, Op.Load_Local_Val if is_prim_val(f.type) else Op.Load_Local, from)
			if !is_prim_val(f.type) do c.fn.has_ref_locals = true
			continue
		}
		cap := -1
		for cf, k in g.captures do if cf == i do cap = k
		if cap >= 0 {
			emit(c, .Load_Capture, cap)
		} else {
			emit(c, .Zero, f.type.index)
		}
	}
	// Objects outlive a hot reload if their type stays as it is. This name makes
	// it another type when the function has changed, as STATE would be wrong then.
	h := g.func.decl.src_hash
	for f in g.frame.fields do for b in transmute([]u8)type_name(f.type) do h = (h ~ u64(b)) * 1099511628211
	g.frame.fields[STATE].name = fmt.aprintf("state_%x", h)
	laid_out := make(map[^Type]bool, context.temp_allocator)
	compute_type_layout(g.frame, &laid_out)

	emit(c, .Make_Struct, g.frame.index)
	hint_type(c, g.func.ret)
	emit(c, .Ret)
	c.gen = nil
}

// --- using them ----------------------------------------------------------------------

@(private="file")
name_node :: proc(name: string, line: int) -> ^Node {
	n := new_node(.Ident, line)
	n.name = name
	return n
}

@(private="file")
member_node :: proc(of: string, member: string, line: int) -> ^Node {
	n := new_node(.Member, line)
	n.a = name_node(of, line)
	n.name = member
	return n
}

@(private="file")
call_node :: proc(of: string, member: string, line: int) -> ^Node {
	n := new_node(.Call, line)
	n.a = member_node(of, member, line)
	return n
}

// for (T x : it): the iterator is on the stack, in a scope of its own. Written as
//
//   Iter<T> $it = ...;  defer $it.close();
//   while ($it.next()) { T x = $it.value; ... }
@(private)
compile_for_each_iter :: proc(c: ^Compiler, n: ^Node, it_t: ^Type, can_fail: bool) {
	c.lambda_count += 1
	it := fmt.aprintf("$it%d", c.lambda_count)
	at := fmt.aprintf("$at%d", c.lambda_count)
	line := n.line
	emit(c, .Store_Local, declare_local(c, it, it_t, line))

	ending := new_node(.Expr_Stmt, line)
	ending.a = call_node(it, "close", line)
	append(&c.scopes[len(c.scopes) - 1].defers, ending)

	body := new_node(.Block, line)
	loop := new_node(.For, line)
	loop.d = body
	loop.b = call_node(it, "next", line)
	if can_fail {
		loop.b = new_node(.Try, line)
		loop.b.a = call_node(it, "next", line)
	}
	item := new_node(.Var_Decl, line)
	item.a = member_node(it, "value", line)
	item.texpr = n.texpr
	item.name = n.name
	if n.c != nil { // for (int i, T x : it)
		if n.texpr != nil && resolve_type(c, n.texpr).kind != .Int {
			c_error(c, line, "the index variable of a two-variable loop over '%s' is an int", type_name(it_t))
			return
		}
		emit_int(c, 0)
		emit(c, .Store_Local, declare_local(c, at, c.prog.t_int, line))
		index := new_node(.Var_Decl, line)
		index.name = n.name
		index.a = name_node(at, line)
		append(&body.list, index)
		loop.c = new_node(.Inc_Dec, line)
		loop.c.op = .PlusPlus
		loop.c.a = name_node(at, line)
		item.texpr = n.c.texpr
		item.name = n.c.name
	}
	append(&body.list, item)
	append(&body.list, n.b)
	stmt(c, loop)
	pop_scope(c) // closes it
}

// What a loop or a query goes through. `try gen()` with a TryIter isn't a T!, it
// means that every step may fail: then can_fail is true and nothing is unwrapped.
@(private)
compile_source :: proc(c: ^Compiler, n: ^Node) -> (t: ^Type, can_fail: bool) {
	if n.kind == .Try {
		t = expr_raw(c, n.a, nil)
		if c.failed do return c.prog.t_void, false
		if _, fails, ok := iter_elem(t); ok && fails do return t, true
		return finish_try(c, t, n.line), false
	}
	t = expr(c, n, nil)
	if c.failed do return c.prog.t_void, false
	if e, fails, ok := iter_elem(t); ok && fails {
		c_error(c, n.line, "each step of this may fail (it is a '%s'): pass errors on with `try` before it, or call next() yourself", type_name(t))
	}
	return
}

// Queries work on slices, so an iterator is read to its end first.
@(private)
compile_query_source :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	t, can_fail := compile_source(c, n)
	if c.failed do return c.prog.t_void
	elem, _, ok := iter_elem(t)
	if !ok do return t
	fd := c.generic_funcs["__try_all" if can_fail else "__all"]
	f := instantiate_func(c, fd, {elem}, nil, nil, n.line)
	if f == nil do return c.prog.t_void
	emit(c, .Call, f.index, 1)
	return finish_try(c, f.ret, n.line) if can_fail else f.ret
}
