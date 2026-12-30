package loki

import "core:fmt"
import "core:mem/virtual"

// ---------------------------------------------------------------------------
// Query Pipeline Compiler (`from ... |> ...` and `[expr for x in xs if cond]`)
// ---------------------------------------------------------------------------

// Infers parameterized table return types (Table<T>, ColumnTable<T>, Batch<T>)
// when calling e.g. `db.table("orders", type_of(Order))`,
// `data.column_table("ticks", type_of(Tick))`, or `ticks.to_batch()`.
@(private)
infer_table_ret :: proc(c: ^Compiler, call: ^Node, ret: ^Type, recv_row: ^Type) -> ^Type {
	is_res := ret.kind == .Result
	base := ret.elem if is_res else ret
	if base.kind != .Struct do return ret
	if base.name != "data.Table" && base.name != "data.ColumnTable" && base.name != "data.Batch" {
		return ret
	}
	row: ^Type
	for arg in call.list {
		if arg.kind == .Call && arg.a.kind == .Ident && arg.a.name == "type_of" && len(arg.list) == 1 {
			if t := type_named(c, arg.list[0]); t != nil {
				row = t
				break
			}
		}
	}
	if row == nil && recv_row != nil do row = recv_row
	if row == nil do return ret
	tt := table_of(c.prog, base, row)
	return result_of(c.prog, tt) if is_res else tt
}

@(private="file")
QTable_Slot :: struct {
	alias:     string,
	type:      ^Type,
	row_slot:  int, // slot index in in-memory QRow
	table_idx: int, // 0 = primary, 1+ = join
}

@(private="file")
QCol_Slot :: struct {
	name:      string,
	full_name: string, // e.g. "c.name" after `group c.name`
	type:      ^Type,
	row_slot:  int,
	col_idx:   int,
}

@(private="file")
QSchema :: struct {
	tables:        [dynamic]QTable_Slot,
	cols:          [dynamic]QCol_Slot,
	next_row_slot: int,
	grouped:       bool,
	selected:      bool,
	selected_type: ^Type,
}

@(private="file")
qschema_free :: proc(s: ^QSchema) {
	delete(s.tables)
	delete(s.cols)
}

// Current parameter list (slot names and types) for in-memory closures.
@(private="file")
qschema_row_types :: proc(s: ^QSchema, allocator := context.temp_allocator) -> []^Type {
	if s.selected {
		ts := make([]^Type, 1, allocator)
		ts[0] = s.selected_type
		return ts
	}
	ts := make([]^Type, s.next_row_slot, allocator)
	if !s.grouped {
		for tb in s.tables do ts[tb.row_slot] = tb.type
	}
	for col in s.cols do ts[col.row_slot] = col.type
	return ts
}

// Resolves a table alias to its QTable_Slot (only when not grouped/selected).
@(private="file")
qschema_find_table :: proc(s: ^QSchema, alias: string) -> (QTable_Slot, bool) {
	if s.grouped || s.selected do return {}, false
	for tb in s.tables {
		if tb.alias == alias && alias != "" do return tb, true
	}
	return {}, false
}

// Resolves a column in the current schema by bare name or qualified `alias.field`.
// Returns: (found, table_idx [-1 for derived/grouped], col_idx, row_slot, is_field_of_table, alias, field_name, type)
@(private="file")
QCol_Ref :: struct {
	found:       bool,
	table_idx:   int,    // >= 0: field on tables[table_idx]; -1: derived/grouped slot
	col_idx:     int,    // struct field index, or slot index in derived/grouped
	row_slot:    int,    // in-memory QRow slot index
	whole_table: bool,   // true if referencing the table alias itself (e.g. `select e`)
	alias:       string,
	name:        string,
	type:        ^Type,
}

@(private="file")
qschema_lookup_member :: proc(s: ^QSchema, alias, field: string) -> QCol_Ref {
	full := fmt.tprintf("%s.%s", alias, field)
	// First check derived / grouped columns (so `c.name` works after `group c.name`)
	for i := len(s.cols) - 1; i >= 0; i -= 1 {
		col := s.cols[i]
		if col.full_name == full {
			return QCol_Ref{
				found = true, table_idx = -1, col_idx = col.col_idx,
				row_slot = col.row_slot, alias = "", name = col.name, type = col.type,
			}
		}
	}
	if tb, ok := qschema_find_table(s, alias); ok {
		if tb.type.kind == .Struct {
			if fi := field_index(tb.type, field); fi >= 0 {
				return QCol_Ref{
					found = true, table_idx = tb.table_idx, col_idx = fi,
					row_slot = tb.row_slot, alias = tb.alias, name = field, type = tb.type.fields[fi].type,
				}
			}
		}
	}
	return {}
}

@(private="file")
qschema_lookup_ident :: proc(s: ^QSchema, name: string) -> QCol_Ref {
	// 1. Derived / grouped columns (innermost wins)
	for i := len(s.cols) - 1; i >= 0; i -= 1 {
		col := s.cols[i]
		if col.name == name {
			return QCol_Ref{
				found = true, table_idx = -1, col_idx = col.col_idx,
				row_slot = col.row_slot, alias = "", name = col.name, type = col.type,
			}
		}
	}
	if s.grouped || s.selected do return {}
	// 2. Table alias itself (`e` in `from enemies as e`)
	for tb in s.tables {
		if tb.alias == name && name != "" {
			return QCol_Ref{
				found = true, table_idx = tb.table_idx, col_idx = -1,
				row_slot = tb.row_slot, whole_table = true, alias = tb.alias, name = tb.alias, type = tb.type,
			}
		}
	}
	// 3. Bare field name on an unaliased table (or the sole table if there is only one)
	for tb in s.tables {
		if tb.alias != "" && len(s.tables) > 1 do continue
		if tb.type.kind == .Struct {
			if fi := field_index(tb.type, name); fi >= 0 {
				return QCol_Ref{
					found = true, table_idx = tb.table_idx, col_idx = fi,
					row_slot = tb.row_slot, alias = tb.alias, name = name, type = tb.type.fields[fi].type,
				}
			}
		}
	}
	return {}
}

// ---------------------------------------------------------------------------
// Main query compilation entry point
// ---------------------------------------------------------------------------

@(private)
compile_query :: proc(c: ^Compiler, n: ^Node, want: ^Type) -> ^Type {
	prog := c.prog
	arena := virtual.arena_allocator(&prog.arena)

	// Step 1: Compile all source expressions onto the VM stack FIRST (sources[0..n_sources-1]).
	src_types := make([dynamic]^Type, context.temp_allocator)
	stage_src_idx := make([]int, len(n.list), context.temp_allocator)
	for &si in stage_src_idx do si = -1

	t0 := compile_query_source(c, n.a)
	if c.failed do return prog.t_void
	append(&src_types, t0)

	is_backend := false
	backend_name := ""
	row_type: ^Type

	#partial switch t0.kind {
	case .Slice:
		row_type = t0.elem
	case .Table:
		is_backend = true
		backend_name = t0.key.name
		row_type = t0.elem
	case:
		c_error(c, n.a.line, "cannot query '%s' (expected a slice T[], data.Table<T>, data.ColumnTable<T> or data.Batch<T>)", type_name(t0))
		return prog.t_void
	}

	if n.bval && row_type.kind == .Struct {
		for st in n.list do check_bare_names(c, st.a, n.name, row_type)
		if c.failed do return prog.t_void
	}

	// Emit any Join / Set_Op right-hand sources right after source 0.
	for st, i in n.list {
		if st.stage == .Join {
			jt := compile_query_source(c, st.a)
			if c.failed do return prog.t_void
			if is_backend {
				if jt.kind != .Table || jt.key.name != backend_name {
					c_error(c, st.a.line, "join source must be '%s<T>', got '%s'", backend_name, type_name(jt))
					return prog.t_void
				}
			} else {
				if jt.kind != .Slice {
					c_error(c, st.a.line, "join source must be a slice, got '%s'", type_name(jt))
					return prog.t_void
				}
			}
			stage_src_idx[i] = len(src_types)
			append(&src_types, jt)
		} else if st.stage == .Set_Op {
			rt := compile_query_source(c, st.a)
			if c.failed do return prog.t_void
			if rt.kind != .Slice && rt.kind != .Table {
				c_error(c, st.a.line, "set operation right-hand side must be a slice or table, got '%s'", type_name(rt))
				return prog.t_void
			}
			stage_src_idx[i] = len(src_types)
			append(&src_types, rt)
		}
	}

	// Set up the Query_Plan in the program arena.
	plan := new(Query_Plan, arena)
	plan.index = len(prog.queries)
	plan.is_backend = is_backend
	plan.backend_name = backend_name
	plan.source_alias = n.name
	plan.source_type = row_type
	plan.n_sources = len(src_types)
	if is_backend {
		be, ok := c.vm.query_backends[backend_name]
		if !ok {
			c_error(c, n.line, "no query backend registered for '%s'", backend_name)
			return prog.t_void
		}
		plan.backend = be.p
		plan.backend_safe = be.thread_safe
	}

	// Initialize schema with primary source.
	schema := QSchema{}
	defer qschema_free(&schema)
	append(&schema.tables, QTable_Slot{
		alias = n.name, type = row_type, row_slot = 0, table_idx = 0,
	})
	schema.next_row_slot = 1

	stages := make([dynamic]Query_Stage, 0, len(n.list), arena)
	n_params := 0
	out_elem := row_type

	// Step 2: Walk stages in order, emitting runtime params (closures or captured values).
	for st, si in n.list {
		if c.failed do return prog.t_void
		c.line = st.line
		qs := Query_Stage{kind = st.stage, fn_idx = -1, param_idx = -1, source_idx = stage_src_idx[si]}

		switch st.stage {
		case .Where:
			if is_backend {
				qe := compile_qexpr(c, &schema, st.a, prog.t_bool, &n_params, arena)
				if c.failed do return prog.t_void
				if qe.type.kind != .Bool {
					c_error(c, st.a.line, "'where' condition must be bool, got '%s'", type_name(qe.type))
					return prog.t_void
				}
				qs.expr = qe
			} else {
				idx := compile_q_closure(c, &schema, st.a, prog.t_bool, &n_params)
				qs.fn_idx = idx
			}

		case .Join:
			if schema.grouped || schema.selected {
				c_error(c, st.line, "'join' must appear before 'group' and 'select'")
				return prog.t_void
			}
			jt := src_types[stage_src_idx[si]]
			rtype := jt.elem
			qs.left_join = st.bval
			qs.alias = st.name
			qs.right_type = rtype

			// Add joined table to schema BEFORE compiling `on` condition.
			tidx := len(schema.tables)
			rslot := schema.next_row_slot
			schema.next_row_slot += 1
			append(&schema.tables, QTable_Slot{
				alias = st.name, type = rtype, row_slot = rslot, table_idx = tidx,
			})
			if is_backend {
				qe := compile_qexpr(c, &schema, st.b, prog.t_bool, &n_params, arena)
				if c.failed do return prog.t_void
				if qe.type.kind != .Bool {
					c_error(c, st.b.line, "join 'on' condition must be bool, got '%s'", type_name(qe.type))
					return prog.t_void
				}
				qs.expr = qe
			} else {
				idx := compile_q_closure(c, &schema, st.b, prog.t_bool, &n_params)
				qs.fn_idx = idx
			}

		case .Derive:
			derived := make([]Query_Named_Expr, len(st.list), arena)
			for de, di in st.list {
				dname := st.names[di]
				if is_backend {
					qe := compile_qexpr(c, &schema, de, nil, &n_params, arena)
					if c.failed do return prog.t_void
					cidx := len(schema.cols)
					rslot := schema.next_row_slot
					schema.next_row_slot += 1
					append(&schema.cols, QCol_Slot{
						name = dname, full_name = dname, type = qe.type,
						row_slot = rslot, col_idx = cidx,
					})
					derived[di] = Query_Named_Expr{name = dname, type = qe.type, expr = qe, fn_idx = -1}
				} else {
					idx, dt := compile_q_closure_inferred(c, &schema, de, &n_params)
					if c.failed do return prog.t_void
					cidx := len(schema.cols)
					rslot := schema.next_row_slot
					schema.next_row_slot += 1
					append(&schema.cols, QCol_Slot{
						name = dname, full_name = dname, type = dt,
						row_slot = rslot, col_idx = cidx,
					})
					derived[di] = Query_Named_Expr{name = dname, type = dt, fn_idx = idx}
				}
			}
			qs.derived = derived

		case .Group:
			gkeys := make([]Query_Group_Key, len(st.list), arena)
			aggs  := make([]Query_Agg_Spec, len(st.vals), arena)

			// Compile group keys against the pre-group schema.
			for gk, ki in st.list {
				bare, full := query_key_names(gk, ki)
				if is_backend {
					qe := compile_qexpr(c, &schema, gk, nil, &n_params, arena)
					if c.failed do return prog.t_void
					gkeys[ki] = Query_Group_Key{name = bare, full_name = full, type = qe.type, expr = qe, fn_idx = -1}
				} else {
					idx, kt := compile_q_closure_inferred(c, &schema, gk, &n_params)
					if c.failed do return prog.t_void
					gkeys[ki] = Query_Group_Key{name = bare, full_name = full, type = kt, fn_idx = idx}
				}
			}

			// Compile aggregates against the pre-group schema.
			for ae, ai in st.vals {
				aname := st.names[ai]
				op, ok := parse_agg_call(ae)
				if !ok {
					c_error(c, ae.line, "aggregate '%s' must be count(), sum(x), avg(x), min(x), max(x), count_distinct(x), stddev(x), variance(x), median(x), quantile(x, q) or corr(x, y)", aname)
					return prog.t_void
				}
				spec := Query_Agg_Spec{name = aname, op = op, type = prog.t_int, fn_idx = -1, fn2_idx = -1, param_idx = -1}
				// x, and the y of corr
				for i in 0 ..< (0 if op == .Count else 2 if op == .Corr else 1) {
					at: ^Type
					qe: ^QExpr
					idx := -1
					if is_backend {
						qe = compile_qexpr(c, &schema, ae.list[i], nil, &n_params, arena)
						at = qe.type
					} else {
						idx, at = compile_q_closure_inferred(c, &schema, ae.list[i], &n_params)
					}
					if c.failed || !check_agg_arg(c, ae, op, at) do return prog.t_void
					if i == 0 {
						spec.expr, spec.fn_idx = qe, idx
						spec.type = agg_result_type(prog, op, at)
					} else {
						spec.expr2, spec.fn2_idx = qe, idx
					}
				}
				if op == .Quantile { // one for the whole query, so it can't use columns
					expr_to(c, ae.list[1], prog.t_float)
					if c.failed do return prog.t_void
					spec.param_idx = n_params
					n_params += 1
				}
				aggs[ai] = spec
			}

			// Replace schema with grouped columns: [group_keys..., aggs...].
			clear(&schema.tables)
			clear(&schema.cols)
			schema.grouped = true
			schema.selected = false
			schema.next_row_slot = 0
			for gk, ki in gkeys {
				append(&schema.cols, QCol_Slot{
					name = gk.name, full_name = gk.full_name, type = gk.type,
					row_slot = ki, col_idx = ki,
				})
				schema.next_row_slot += 1
			}
			for ag, ai in aggs {
				slot := len(gkeys) + ai
				append(&schema.cols, QCol_Slot{
					name = ag.name, full_name = ag.name, type = ag.type,
					row_slot = slot, col_idx = slot,
				})
				schema.next_row_slot += 1
			}
			if len(schema.cols) == 1 do out_elem = schema.cols[0].type
			qs.group_keys = gkeys
			qs.aggs = aggs

		case .Distinct:
			if len(st.list) > 0 {
				if is_backend {
					ds := make([]^QExpr, len(st.list), arena)
					for de, i in st.list {
						ds[i] = compile_qexpr(c, &schema, de, nil, &n_params, arena)
						if c.failed do return prog.t_void
					}
					qs.dist_exprs = ds
				} else {
					fs := make([]int, len(st.list), arena)
					for de, i in st.list {
						idx, _ := compile_q_closure_inferred(c, &schema, de, &n_params)
						if c.failed do return prog.t_void
						fs[i] = idx
					}
					qs.dist_fns = fs
				}
			}

		case .Order:
			ords := make([]Query_Order_Term, len(st.list), arena)
			for oe, i in st.list {
				if is_backend {
					qe := compile_qexpr(c, &schema, oe, nil, &n_params, arena)
					if c.failed do return prog.t_void
					ords[i] = Query_Order_Term{expr = qe, fn_idx = -1, desc = st.flags[i]}
				} else {
					idx, _ := compile_q_closure_inferred(c, &schema, oe, &n_params)
					if c.failed do return prog.t_void
					ords[i] = Query_Order_Term{fn_idx = idx, desc = st.flags[i]}
				}
			}
			qs.orders = ords

		case .Skip, .Take:
			expr_to(c, st.a, prog.t_int)
			if c.failed do return prog.t_void
			qs.param_idx = n_params
			n_params += 1

		case .Select:
			if is_backend {
				qe := compile_qexpr(c, &schema, st.a, nil, &n_params, arena)
				if c.failed do return prog.t_void
				out_elem = qe.type
				qs.expr = qe
			} else {
				idx, stype := compile_q_closure_inferred(c, &schema, st.a, &n_params)
				if c.failed do return prog.t_void
				out_elem = stype
				qs.fn_idx = idx
			}
			schema.selected = true
			schema.selected_type = out_elem
			clear(&schema.tables)
			clear(&schema.cols)
			schema.next_row_slot = 1

		case .Set_Op:
			rt := src_types[stage_src_idx[si]]
			relem := rt.elem
			if !type_sig_equal(out_elem, relem) {
				c_error(c, st.line, "set operation requires matching element types ('%s' vs '%s')", type_name(out_elem), type_name(relem))
				return prog.t_void
			}
			qs.set_op = st.set_op
			qs.right_type = relem

		case .To_Batch:
			if !is_backend || (backend_name != "data.ColumnTable" && backend_name != "data.Batch") {
				c_error(c, st.line, "'to_batch' is only supported on data.ColumnTable<T> and data.Batch<T>")
				return prog.t_void
			}
			plan.to_batch = true
		}

		append(&stages, qs)
	}

	if schema.grouped && !schema.selected {
		c_error(c, n.line, "a 'group' or 'aggregate' query needs a 'select' stage to shape its output")
		return prog.t_void
	}

	plan.stages = stages[:]
	plan.out_elem = out_elem
	plan.n_params = n_params

	if plan.to_batch {
		batch_base, ok := prog.type_by_name["data.Batch"]
		if !ok {
			c_error(c, n.line, "'to_batch' requires import \"loki:data\"")
			return prog.t_void
		}
		plan.out_type = result_of(prog, table_of(prog, batch_base, out_elem))
	} else {
		st := slice_of(prog, out_elem)
		plan.out_type = result_of(prog, st) if is_backend else st
	}

	append(&prog.queries, plan)
	emit(c, .Run_Query, plan.index, plan.n_sources | (plan.n_params << 16))
	return plan.out_type
}

// ---------------------------------------------------------------------------
// Helpers: group key naming, aggregates
// ---------------------------------------------------------------------------

@(private="file")
query_key_names :: proc(n: ^Node, idx: int) -> (bare: string, full: string) {
	if n.kind == .Ident {
		return n.name, n.name
	}
	if n.kind == .Member && n.a.kind == .Ident {
		return n.name, fmt.aprintf("%s.%s", n.a.name, n.name)
	}
	if n.kind == .Call && n.a.kind == .Ident && n.a.name == "bucket" && len(n.list) >= 1 {
		b, _ := query_key_names(n.list[0], idx)
		return b, b
	}
	name := fmt.aprintf("_g%d", idx)
	return name, name
}

@(private="file")
parse_agg_call :: proc(n: ^Node) -> (op: Query_Agg_Op, ok: bool) {
	if n.kind != .Call || n.a.kind != .Ident do return
	n_args := 1
	switch n.a.name {
	case "count":          op, n_args = .Count, 0
	case "sum":            op = .Sum
	case "avg":            op = .Avg
	case "min":            op = .Min
	case "max":            op = .Max
	case "count_distinct": op = .Count_Distinct
	case "stddev":         op = .Stddev
	case "variance":       op = .Variance
	case "median":         op = .Median
	case "quantile":       op, n_args = .Quantile, 2
	case "corr":           op, n_args = .Corr, 2
	case:                  return
	}
	return op, len(n.list) == n_args
}

// Some only make sense for numbers.
@(private="file")
check_agg_arg :: proc(c: ^Compiler, call: ^Node, op: Query_Agg_Op, t: ^Type) -> bool {
	#partial switch op {
	case .Count, .Min, .Max, .Count_Distinct: return true
	}
	#partial switch t.kind {
	case .Int, .Float, .Bool: return true
	case .Interface:          if !agg_is_stat(op) do return true
	}
	c_error(c, call.line, "%s() needs numbers, got '%s'", call.a.name, type_name(t))
	return false
}

@(private="file")
agg_result_type :: proc(prog: ^Program, op: Query_Agg_Op, inner: ^Type) -> ^Type {
	switch op {
	case .Count, .Count_Distinct: return prog.t_int
	case .Sum:                    return prog.t_float if inner.kind == .Float else prog.t_int
	case .Min, .Max:              return inner
	case .Avg, .Stddev, .Variance, .Median, .Quantile, .Corr: return prog.t_float
	}
	return inner
}

// ---------------------------------------------------------------------------
// In-memory stage closure compilation
// ---------------------------------------------------------------------------

@(private="file")
compile_q_closure :: proc(c: ^Compiler, schema: ^QSchema, expr_node: ^Node, want: ^Type, n_params: ^int) -> int {
	idx, _ := compile_q_closure_core(c, schema, expr_node, want, n_params)
	return idx
}

@(private="file")
compile_q_closure_inferred :: proc(c: ^Compiler, schema: ^QSchema, expr_node: ^Node, n_params: ^int) -> (int, ^Type) {
	return compile_q_closure_core(c, schema, expr_node, nil, n_params)
}

@(private="file")
compile_q_closure_core :: proc(c: ^Compiler, schema: ^QSchema, expr_node: ^Node, want: ^Type, n_params: ^int) -> (int, ^Type) {
	prog := c.prog
	c.lambda_count += 1
	row_types := qschema_row_types(schema)

	f := new(Func)
	f.name = fmt.aprintf("%s$q%d", c.fn.name, c.lambda_count)
	f.is_lambda = true
	f.file = c.file
	for rt in row_types do append(&f.params, rt)
	f.ret = want if want != nil else prog.t_void
	f.index = len(prog.funcs)
	append(&prog.funcs, f)

	append(&c.outer, Fn_State{
		fn = c.fn, scopes = c.scopes, next_slot = c.next_slot, loops = c.loops,
		this_type = c.this_type, this_slot = c.this_slot,
		captures = c.captures, is_lambda = c.is_lambda, line = c.line,
		handlers = c.handlers,
		slot_prim = c.slot_prim, slot_types = c.slot_types, gen = c.gen, deep_handlers = c.deep_handlers,
	})
	c.slot_prim = {}
	c.slot_types = {}
	c.gen = nil
	c.deep_handlers = 0
	c.handlers = 0
	c.fn = f
	c.scopes = {}
	c.loops = {}
	c.captures = {}
	c.next_slot = 0
	c.is_lambda = true
	c.this_slot = -1
	append(&c.scopes, Scope{})

	// Bind each row slot as `__q0`, `__q1`, ...
	for rt, i in row_types {
		declare_local(c, fmt.tprintf("__q%d", i), rt, expr_node.line)
	}

	rewritten := rewrite_qnode(expr_node, schema)
	res_t: ^Type
	if want != nil {
		expr_to(c, rewritten, want)
		res_t = want
	} else {
		res_t = expr(c, rewritten, nil)
		f.ret = res_t
	}
	emit(c, .Ret)
	f.n_locals = c.next_slot
	f.n_captures = len(c.captures)
	caps := c.captures

	saved := pop(&c.outer)
	c.fn = saved.fn
	c.scopes = saved.scopes
	c.next_slot = saved.next_slot
	c.loops = saved.loops
	c.this_type = saved.this_type
	c.this_slot = saved.this_slot
	c.captures = saved.captures
	c.is_lambda = saved.is_lambda
	c.handlers = saved.handlers
	c.slot_prim = saved.slot_prim
	c.slot_types = saved.slot_types
	c.gen = saved.gen
	c.deep_handlers = saved.deep_handlers
	c.line = saved.line

	if len(caps) == 0 {
		emit(c, .Const, const_value(c, func_ref(f)))
	} else {
		for cap in caps {
			if cap.from_local do emit(c, .Load_Local, cap.slot)
			else do emit_capture(c, cap.slot)
		}
		emit(c, .Make_Closure, f.index, len(caps))
	}
	idx := n_params^
	n_params^ += 1
	return idx, res_t
}

// In a query a bare name is a column first. A comprehension looks like an
// ordinary loop, where the reader expects the variable: a name that could be
// either is an error there. Goes to the same places as rewrite_qnode.
@(private="file")
check_bare_names :: proc(c: ^Compiler, n: ^Node, alias: string, row: ^Type) {
	if n == nil || c.failed do return
	#partial switch n.kind {
	case .Ident:
		if n.name == alias || field_index(row, n.name) < 0 do return
		if owner, found := outer_variable(c, n.name); found {
			if owner != nil {
				c_error(c, n.line, "'%s' is a field of '%s' and of '%s': write %s.%s or this.%s", n.name, type_name(row), type_name(owner), alias, n.name, n.name)
			} else {
				c_error(c, n.line, "'%s' is a field of '%s' and also a variable: write %s.%s for the field, or give the variable another name", n.name, type_name(row), alias, n.name)
			}
		}
		return
	case .Call:
		if n.a.kind == .Ident && n.a.name != alias && field_index(row, n.a.name) >= 0 {
			if _, found := find_func(c, n.a.name); found {
				c_error(c, n.line, "'%s' is a field of '%s' and also a function: write %s.%s for the field, or give the function another name", n.a.name, type_name(row), alias, n.a.name)
				return
			}
		}
		check_bare_names(c, n.a, alias, row)
	case .Member, .Unary, .Like, .Is, .Try, .Opt_Member:
		check_bare_names(c, n.a, alias, row)
	case .Binary, .Index, .Else:
		check_bare_names(c, n.a, alias, row)
		check_bare_names(c, n.b, alias, row)
	case .Ternary, .Slice:
		check_bare_names(c, n.a, alias, row)
		check_bare_names(c, n.b, alias, row)
		check_bare_names(c, n.c, alias, row)
	case .Struct_Lit, .Array_Lit, .Opt_Call, .With:
		check_bare_names(c, n.a, alias, row)
		for v in n.vals do check_bare_names(c, v, alias, row)
	case:
		return
	}
	for item in n.list do check_bare_names(c, item, alias, row)
}

// Is there a variable of that name here? `owner`: whose field it is, if it is one of `this`.
@(private="file")
outer_variable :: proc(c: ^Compiler, name: string) -> (owner: ^Type, found: bool) {
	if _, ok := lookup(c, name); ok do return nil, true
	if hides_outer(c.this_type, c.this_slot, name) do return c.this_type, true
	inside := c.is_lambda
	for i := len(c.outer) - 1; inside && i >= 0; i -= 1 {
		o := &c.outer[i]
		if _, ok := lookup_in(o.scopes[:], name); ok do return nil, true
		if hides_outer(o.this_type, o.this_slot, name) do return o.this_type, true
		inside = o.is_lambda
	}
	_, found = find_global(c, name)
	return nil, found
}

// Rewrites query column / alias / bucket references into `__qN` locals so
// Loki's standard expression compiler handles everything inside in-memory closures.
@(private="file")
rewrite_qnode :: proc(n: ^Node, schema: ^QSchema) -> ^Node {
	if n == nil do return nil
	#partial switch n.kind {
	case .Ident:
		if ref := qschema_lookup_ident(schema, n.name); ref.found {
			slot := new_node_copy(Node{kind = .Ident, line = n.line, name = fmt.aprintf("__q%d", ref.row_slot)})
			if ref.whole_table || ref.table_idx < 0 {
				return slot
			}
			// Bare field on an unaliased struct table -> __q0.field
			return new_node_copy(Node{kind = .Member, line = n.line, a = slot, name = ref.name})
		}
		return n

	case .Member:
		if n.a.kind == .Ident {
			if ref := qschema_lookup_member(schema, n.a.name, n.name); ref.found {
				slot := new_node_copy(Node{kind = .Ident, line = n.line, name = fmt.aprintf("__q%d", ref.row_slot)})
				if ref.table_idx < 0 {
					return slot // grouped column (e.g. `c.name` after `group c.name`)
				}
				return new_node_copy(Node{kind = .Member, line = n.line, a = slot, name = ref.name})
			}
		}
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		return out

	case .Call:
		// compile_call() hands it to compile_bucket(), which can see the types
		if n.a.kind == .Ident && n.a.name == "bucket" && len(n.list) == 2 {
			out := new_node_copy(n^)
			out.a = new_node_copy(Node{kind = .Ident, line = n.line, name = BUCKET})
			out.list = make([dynamic]^Node, 2)
			for arg, i in n.list do out.list[i] = rewrite_qnode(arg, schema)
			return out
		}
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		out.list = make([dynamic]^Node, len(n.list))
		for arg, i in n.list do out.list[i] = rewrite_qnode(arg, schema)
		return out

	case .Unary, .Like, .Is, .Try, .Opt_Member:
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		return out

	case .Binary, .Index, .Else: // of `a catch (e) { ... }` only a
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		out.b = rewrite_qnode(n.b, schema)
		return out

	case .Ternary, .Slice:
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		out.b = rewrite_qnode(n.b, schema)
		out.c = rewrite_qnode(n.c, schema)
		return out

	case .Struct_Lit, .Array_Lit, .Opt_Call, .With:
		out := new_node_copy(n^)
		out.a = rewrite_qnode(n.a, schema)
		out.list = make([dynamic]^Node, len(n.list))
		for item, i in n.list do out.list[i] = rewrite_qnode(item, schema)
		if len(n.vals) > 0 {
			out.vals = make([dynamic]^Node, len(n.vals))
			for v, i in n.vals do out.vals[i] = rewrite_qnode(v, schema)
		}
		return out
	}
	return n
}

@(private)
BUCKET :: "bucket(...)" // not a name a script can write

// bucket(x, step): x rounded down to a multiple of step. Two ints give an int.
@(private)
compile_bucket :: proc(c: ^Compiler, n: ^Node) -> ^Type {
	node :: proc(line: int, kind: Node_Kind, op: Tok, a, b: ^Node) -> ^Node {
		return new_node_copy(Node{kind = kind, line = line, op = op, a = a, b = b})
	}
	v: [2]^Node
	ints := true
	for arg, i in n.list {
		t := expr(c, arg, nil)
		if c.failed do return c.prog.t_int
		if t.kind != .Int && t.kind != .Float {
			c_error(c, n.line, "bucket() needs numbers, got '%s'", type_name(t))
			return c.prog.t_int
		}
		ints &&= t.kind == .Int
		name := fmt.aprintf("__b%d", c.next_slot)
		emit(c, .Store_Local_Val, declare_local(c, name, t, n.line))
		v[i] = new_node_copy(Node{kind = .Ident, line = n.line, name = name})
	}
	if ints { // x - ((x % step + step) % step)
		m := node(n.line, .Binary, .Percent, node(n.line, .Binary, .Plus, node(n.line, .Binary, .Percent, v[0], v[1]), v[1]), v[1])
		return expr(c, node(n.line, .Binary, .Minus, v[0], m), nil)
	}
	one := new_node_copy(Node{kind = .Float_Lit, line = n.line, fval = 1})
	down := new_node_copy(Node{kind = .Call, line = n.line, a = new_node_copy(Node{kind = .Ident, line = n.line, name = "floor"})})
	append(&down.list, node(n.line, .Binary, .Slash, node(n.line, .Binary, .Star, v[0], one), v[1]))
	return expr(c, node(n.line, .Binary, .Star, down, v[1]), nil)
}

@(private="file")
new_node_copy :: proc(v: Node) -> ^Node {
	p := new(Node)
	p^ = v
	return p
}

// ---------------------------------------------------------------------------
// Backend QExpr compiler (SQLite + Columnar vectorized execution)
// ---------------------------------------------------------------------------

// Does `n` reference any column/table from the current query schema?
// If not, it can be evaluated once in the enclosing Loki function and passed
// as a runtime bind parameter (`QExpr_Kind.Param`).
@(private="file")
node_uses_schema :: proc(n: ^Node, schema: ^QSchema) -> bool {
	if n == nil do return false
	#partial switch n.kind {
	case .Ident:
		return qschema_lookup_ident(schema, n.name).found
	case .Member:
		if n.a.kind == .Ident && qschema_lookup_member(schema, n.a.name, n.name).found do return true
		return node_uses_schema(n.a, schema)
	case .Unary, .Like, .Is, .Try, .Opt_Member:
		return node_uses_schema(n.a, schema)
	case .Binary, .Index, .Else:
		return node_uses_schema(n.a, schema) || node_uses_schema(n.b, schema)
	case .Ternary, .Slice:
		return node_uses_schema(n.a, schema) || node_uses_schema(n.b, schema) || node_uses_schema(n.c, schema)
	case .Call:
		if n.a.kind == .Ident && n.a.name == "bucket" do return true
		if node_uses_schema(n.a, schema) do return true
		for arg in n.list {
			if node_uses_schema(arg, schema) do return true
		}
	case .Struct_Lit, .Array_Lit, .Opt_Call, .With:
		if node_uses_schema(n.a, schema) do return true
		for item in n.list {
			if node_uses_schema(item, schema) do return true
		}
		for v in n.vals {
			if node_uses_schema(v, schema) do return true
		}
	}
	return false
}

@(private="file")
compile_qexpr :: proc(c: ^Compiler, schema: ^QSchema, n: ^Node, want: ^Type, n_params: ^int, arena := context.allocator) -> ^QExpr {
	prog := c.prog
	qe := new(QExpr, arena)

	// Struct literal projection: `select TopBuyer{ .name = c.name, ... }`
	if n.kind == .Struct_Lit {
		st: ^Type
		if n.texpr != nil {
			st = resolve_type(c, n.texpr)
		} else if want != nil && want.kind == .Struct {
			st = want
		}
		if st == nil || st.kind != .Struct {
			c_error(c, n.line, "query struct projection requires a named struct type")
			return qe
		}
		args := make([]^QExpr, len(st.fields), arena)
		filled := make([]bool, len(st.fields), context.temp_allocator)
		for item, i in n.list {
			fi := i
			if i < len(n.names) && n.names[i] != "" {
				fi = field_index(st, n.names[i])
				if fi < 0 {
					c_error(c, item.line, "struct '%s' has no field '%s'", st.name, n.names[i])
					return qe
				}
			} else if fi >= len(st.fields) {
				c_error(c, item.line, "too many fields in '%s' literal", st.name)
				return qe
			}
			args[fi] = compile_qexpr(c, schema, item, st.fields[fi].type, n_params, arena)
			if c.failed do return qe
			filled[fi] = true
		}
		for f, i in st.fields {
			if !filled[i] {
				z := new(QExpr, arena)
				z.type = f.type
				#partial switch f.type.kind {
				case .Int, .Enum, .Rune: z.kind = .Int_Lit
				case .Float:             z.kind = .Float_Lit
				case .Bool:              z.kind = .Bool_Lit
				case .String:            z.kind = .Str_Lit
				case:                    z.kind = .Null_Lit
				}
				args[i] = z
			}
		}
		qe.kind = .Struct_Lit
		qe.type = st
		qe.args = args
		return qe
	}

	// Literals directly in query IR (enables SQL constants and columnar zone-map pruning).
	#partial switch n.kind {
	case .Int_Lit:
		if want != nil && want.kind == .Float {
			qe.kind = .Float_Lit
			qe.fval = f64(n.ival)
			qe.type = prog.t_float
		} else {
			qe.kind = .Int_Lit
			qe.ival = n.ival
			qe.type = prog.t_int
		}
		return qe
	case .Float_Lit:
		qe.kind = .Float_Lit
		qe.fval = n.fval
		qe.type = prog.t_float
		return qe
	case .Bool_Lit:
		qe.kind = .Bool_Lit
		qe.bval = n.bval
		qe.type = prog.t_bool
		return qe
	case .Str_Lit:
		qe.kind = .Str_Lit
		qe.sval = n.sval
		qe.type = prog.t_string
		return qe
	case .Null_Lit:
		qe.kind = .Null_Lit
		qe.type = prog.t_null
		return qe
	case .Enum_Sel:
		if want == nil || want.kind != .Enum {
			c_error(c, n.line, "cannot tell which enum '.%s' belongs to; write Type.%s", n.name, n.name)
			return qe
		}
		v, ok := enum_value(want, n.name)
		if !ok {
			c_error(c, n.line, "enum '%s' has no member '%s'", want.name, n.name)
			return qe
		}
		qe.kind = .Int_Lit
		qe.ival = v
		qe.type = want
		return qe
	}

	// If it does not reference any query column/table, evaluate it once in Loki and bind as Param!
	if !node_uses_schema(n, schema) {
		pt: ^Type
		if want != nil {
			expr_to(c, n, want)
			pt = want
		} else {
			pt = expr(c, n, nil)
		}
		if c.failed do return qe
		qe.kind = .Param
		qe.param_idx = n_params^
		qe.type = pt
		n_params^ += 1
		return qe
	}

	#partial switch n.kind {
	case .Ident:
		ref := qschema_lookup_ident(schema, n.name)
		if !ref.found {
			c_error(c, n.line, "unknown column '%s'", n.name)
			return qe
		}
		if ref.whole_table {
			// e.g. `select c` -> select whole table row
			qe.kind = .Col
			qe.table_idx = ref.table_idx
			qe.col_idx = -1
			qe.alias = ref.alias
			qe.name = ref.name
			qe.type = ref.type
			return qe
		}
		qe.kind = .Col
		qe.table_idx = ref.table_idx
		qe.col_idx = ref.col_idx
		qe.alias = ref.alias
		qe.name = ref.name
		qe.type = ref.type
		return qe

	case .Member:
		if n.a.kind == .Ident {
			if ref := qschema_lookup_member(schema, n.a.name, n.name); ref.found {
				qe.kind = .Col
				qe.table_idx = ref.table_idx
				qe.col_idx = ref.col_idx
				qe.alias = ref.alias
				qe.name = ref.name
				qe.type = ref.type
				return qe
			}
		}
		c_error(c, n.line, "unknown column '%s.%s' in query", n.a.name, n.name)
		return qe

	case .Unary:
		sub := compile_qexpr(c, schema, n.a, nil, n_params, arena)
		if c.failed do return qe
		qe.kind = .Unary
		qe.op = n.op
		qe.a = sub
		if n.op == .Bang {
			if sub.type.kind != .Bool {
				c_error(c, n.line, "'!' requires bool, got '%s'", type_name(sub.type))
			}
			qe.type = prog.t_bool
		} else {
			qe.type = sub.type
		}
		return qe

	case .Like:
		sub := compile_qexpr(c, schema, n.a, prog.t_string, n_params, arena)
		if c.failed do return qe
		if sub.type.kind != .String {
			c_error(c, n.line, "'like'/'ilike' requires string, got '%s'", type_name(sub.type))
			return qe
		}
		qe.kind = .Like
		qe.a = sub
		qe.bval = n.bval
		qe.sval = n.sval
		qe.type = prog.t_bool
		return qe

	case .Binary:
		// Compile left first so enums on the right (`.Paid`) get contextual type from left!
		lwant: ^Type
		if n.op == .AndAnd || n.op == .OrOr do lwant = prog.t_bool
		lhs := compile_qexpr(c, schema, n.a, lwant, n_params, arena)
		if c.failed do return qe
		rwant: ^Type
		if n.op == .AndAnd || n.op == .OrOr {
			rwant = prog.t_bool
		} else if lhs.type.kind == .Enum {
			rwant = lhs.type
		}
		rhs := compile_qexpr(c, schema, n.b, rwant, n_params, arena)
		if c.failed do return qe
		qe.kind = .Binary
		qe.op = n.op
		qe.a = lhs
		qe.b = rhs
		#partial switch n.op {
		case .AndAnd, .OrOr, .EqEq, .NotEq, .Lt, .LtEq, .Gt, .GtEq:
			qe.type = prog.t_bool
		case .Plus, .Minus, .Star, .Slash, .Percent:
			if lhs.type.kind == .Float || rhs.type.kind == .Float {
				qe.type = prog.t_float
			} else if lhs.type.kind == .String && n.op == .Plus {
				qe.type = prog.t_string
			} else {
				qe.type = prog.t_int
			}
		case .Amp, .Pipe, .Caret, .Shl, .Shr:
			qe.type = prog.t_int
		case:
			c_error(c, n.line, "unsupported operator in backend query")
		}
		return qe

	case .Call:
		if n.a.kind == .Ident {
			cname := n.a.name
			if cname == "bucket" && len(n.list) == 2 {
				val := compile_qexpr(c, schema, n.list[0], nil, n_params, arena)
				step := compile_qexpr(c, schema, n.list[1], val.type, n_params, arena)
				if c.failed do return qe
				qe.kind = .Bucket
				qe.a = val
				qe.b = step
				qe.type = prog.t_float if (val.type.kind == .Float || step.type.kind == .Float) else prog.t_int
				return qe
			}
			// Supported scalar SQL/columnar builtins
			switch cname {
			case "lower", "upper", "len", "abs", "iabs", "floor", "ceil", "round", "min", "max", "imin", "imax", "clamp":
				args := make([]^QExpr, len(n.list), arena)
				for a, i in n.list {
					args[i] = compile_qexpr(c, schema, a, nil, n_params, arena)
					if c.failed do return qe
				}
				qe.kind = .Call
				qe.name = cname
				qe.args = args
				switch cname {
				case "lower", "upper":             qe.type = prog.t_string
				case "len", "iabs", "imin", "imax": qe.type = prog.t_int
				case:                              qe.type = prog.t_float
				}
				return qe
			}
		}
		c_error(c, n.line, "custom function calls cannot run inside a SQLite or columnar backend query; collect into a slice first")
		return qe
	}

	c_error(c, n.line, "expression is not supported in a backend query")
	return qe
}
