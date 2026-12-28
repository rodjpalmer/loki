package loki_data

import "base:runtime"
import "core:fmt"
import "core:strings"
import loki ".."

// ---------------------------------------------------------------------------
// `from <data.Table> |> ...` as one parameterized SELECT
// ---------------------------------------------------------------------------

@(private)
SQL_Build :: struct {
	dialect:     ^Dialect,
	params:      []loki.Value,
	binds:       [dynamic]Sql_Value, // parameter n of the SQL is binds[n - 1]
	bind_of:     map[int]int,        // index in params -> n, so that one value has one number
	derived_sql: map[string]string,  // derived column name -> SQL expr
	group_sql:   map[int]string,     // post-group col_idx -> SQL expr
	grouped:     bool,
	err:         string,
}

// Puts the operands in a template of the dialect.
@(private)
expand :: proc(template, a: string, b := "") -> string {
	out := strings.builder_make(context.temp_allocator)
	rest := template
	for {
		i := strings.index_byte(rest, '{')
		if i < 0 do break
		strings.write_string(&out, rest[:i])
		strings.write_string(&out, a if rest[i + 1] == 'a' else b)
		rest = rest[i + 3:]
	}
	strings.write_string(&out, rest)
	return strings.to_string(out)
}

// A float stays one: "2" would make an integer division of x / 2.
@(private)
sql_float :: proc(f: f64) -> string {
	s := fmt.tprintf("%.17g", f)
	return s if strings.index_any(s, ".eEn") >= 0 else strings.concatenate({s, ".0"}, context.temp_allocator)
}

@(private)
sql_expr :: proc(sb: ^SQL_Build, e: ^loki.QExpr) -> string {
	if e == nil || sb.err != "" do return ""
	d := sb.dialect
	switch e.kind {
	case .Col:
		if e.table_idx >= 0 do return fmt.tprintf("t%d.%s", e.table_idx, quote_ident(e.name))
		if sb.grouped {
			if s, ok := sb.group_sql[e.col_idx]; ok do return s
		} else if s, ok := sb.derived_sql[e.name]; ok {
			return s
		}
		return quote_ident(e.name)

	case .Param:
		n, known := sb.bind_of[e.param_idx]
		if !known {
			append(&sb.binds, sql_value(sb.params[e.param_idx]))
			n = len(sb.binds)
			sb.bind_of[e.param_idx] = n
		}
		return fmt.tprintf("%c%d", rune(d.param), n)

	case .Int_Lit:   return fmt.tprintf("%d", e.ival)
	case .Float_Lit: return sql_float(e.fval)
	case .Bool_Lit:  return d.yes if e.bval else d.no
	case .Str_Lit:   return sql_string(e.sval)
	case .Null_Lit:  return "NULL"

	case .Unary:
		op := "-"
		#partial switch e.op {
		case .Bang:  op = "NOT "
		case .Tilde: op = "~"
		}
		return fmt.tprintf("(%s%s)", op, sql_expr(sb, e.a))

	case .Like:
		return d.like(sql_expr(sb, e.a), e.sval, e.bval)

	case .Binary:
		is_null :: proc(sb: ^SQL_Build, e: ^loki.QExpr) -> bool {
			return e.kind == .Null_Lit || e.kind == .Param && sb.params[e.param_idx].kind == .Nil
		}
		if (e.op == .EqEq || e.op == .NotEq) && is_null(sb, e.b) {
			return fmt.tprintf("(%s IS %sNULL)", sql_expr(sb, e.a), "" if e.op == .EqEq else "NOT ")
		}
		a, b := sql_expr(sb, e.a), sql_expr(sb, e.b)
		op: string
		#partial switch e.op {
		case .Plus:    op = "||" if e.type.kind == .String else "+"
		case .Minus:   op = "-"
		case .Star:    op = "*"
		case .Slash:   op = "/"
		case .Percent:
			if e.type.kind == .Float do return expand(d.mod, a, b)
			op = "%"
		case .EqEq:    op = "="
		case .NotEq:   op = "<>"
		case .Lt:      op = "<"
		case .LtEq:    op = "<="
		case .Gt:      op = ">"
		case .GtEq:    op = ">="
		case .AndAnd:  op = "AND"
		case .OrOr:    op = "OR"
		case .Amp:     op = "&"
		case .Pipe:    op = "|"
		case .Caret:   return fmt.tprintf("((%s | %s) - (%s & %s))", a, b, a, b)
		case .Shl, .Shr:
			return fmt.tprintf("(%s %s CAST(%s AS INTEGER))", a, "<<" if e.op == .Shl else ">>", b)
		case:
			sb.err = fmt.tprintf("unsupported SQL operator '%v'", e.op)
			return ""
		}
		#partial switch e.op {
		case .Lt, .LtEq, .Gt, .GtEq:
			if d.by_bytes != "" && e.a.type.kind == .String do a = expand(d.by_bytes, a)
		}
		return fmt.tprintf("(%s %s %s)", a, op, b)

	case .Bucket:
		ints := e.type.kind != .Float && d.int_bucket != ""
		return expand(d.int_bucket if ints else d.bucket, sql_expr(sb, e.a), sql_expr(sb, e.b))

	case .Agg: // only as a Query_Agg_Spec: see sql_aggregate
	case .Call:
		args: [3]string
		for x, i in e.args do if i < len(args) do args[i] = sql_expr(sb, x)
		need := 1
		s: string
		switch e.name {
		case "lower":       s = expand("LOWER({a})", args[0])
		case "upper":       s = expand("UPPER({a})", args[0])
		case "len":         s = expand(d.length, args[0])
		case "abs", "iabs": s = expand("ABS({a})", args[0])
		case "round":       s = expand(d.round, args[0])
		case "floor":       s = expand(d.floor, args[0])
		case "ceil":        s = expand(d.ceil, args[0])
		case "min", "imin": s, need = expand(d.least, args[0], args[1]), 2
		case "max", "imax": s, need = expand(d.greatest, args[0], args[1]), 2
		case "clamp":       s, need = expand(d.least, expand(d.greatest, args[0], args[1]), args[2]), 3
		}
		if s == "" do sb.err = fmt.tprintf("unsupported SQL scalar function '%s'", e.name)
		else if len(e.args) != need do sb.err = fmt.tprintf("%s() needs %d values, got %d", e.name, need, len(e.args))
		return s

	case .Struct_Lit:
		sb.err = "nested struct literals are not supported in SQL expressions"
	}
	return ""
}

@(private)
sql_aggregate :: proc(sb: ^SQL_Build, spec: loki.Query_Agg_Spec) -> string {
	d := sb.dialect
	if spec.op == .Count do return "COUNT(*)"
	a := sql_expr(sb, spec.expr)
	#partial switch spec.op {
	case .Count_Distinct: return expand("COUNT(DISTINCT {a})", a)
	case .Min, .Max:
		if d.by_bytes != "" && spec.type.kind == .String do a = expand(d.by_bytes, a)
		return expand("MIN({a})" if spec.op == .Min else "MAX({a})", a)
	}
	if d.number != "" && spec.expr.type.kind == .Bool do a = expand(d.number, a)
	b: string
	template: string
	#partial switch spec.op {
	case .Sum:      template = "SUM({a})"
	case .Avg:      template = "AVG({a})"
	case .Stddev:   template = d.stddev
	case .Variance: template = d.variance
	case .Median:   template = d.median
	case .Quantile:
		template = d.quantile
		q := clamp(loki.as_float(sb.params[spec.param_idx]), 0, 1)
		b = sql_float(q if q == q else 0)
	case .Corr:
		template = d.corr
		b = sql_expr(sb, spec.expr2)
		if d.number != "" && spec.expr2.type.kind == .Bool do b = expand(d.number, b)
	}
	if template == "" {
		if sb.err == "" do sb.err = fmt.tprintf("this database has no %v", spec.op)
		return ""
	}
	return fmt.tprintf("COALESCE(%s, %s)", expand(template, a, b), "0" if spec.type.kind == .Int else "0.0")
}

@(private)
run_sql_query :: proc(vm: ^loki.VM, plan: ^loki.Query_Plan, sources, params: []loki.Value) -> loki.Value {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	db_id, t0_name, _ := table_info(sources[0])
	db := lock_db(vm, db_id)
	if db == nil do return closed_db(vm)
	defer unlock_db(db)
	d := &db.engine.dialect
	T := context.temp_allocator

	sb := SQL_Build{
		dialect     = d,
		params      = params,
		binds       = make([dynamic]Sql_Value, T),
		bind_of     = make(map[int]int, 8, T),
		derived_sql = make(map[string]string, 8, T),
		group_sql   = make(map[int]string, 8, T),
	}
	bad :: proc(vm: ^loki.VM, text: string) -> loki.Value { return loki.vm_fail(vm, .Invalid, "%s", text) }

	joins := strings.builder_make(T)
	wheres := make([dynamic]string, T)
	havings := make([dynamic]string, T)
	keys := make([dynamic]string, T)
	distinct_by := make([dynamic]string, T)
	orders: []loki.Query_Order_Term
	unique, limited := false, false
	limit, offset: i64
	select_expr: ^loki.QExpr
	set_ops := make([dynamic]loki.Query_Stage, T)

	n_joins := 0
	for st in plan.stages {
		// SQL has one place for each of these, before LIMIT
		#partial switch st.kind {
		case .Where, .Join, .Group, .Distinct, .Order:
			if limited || offset > 0 do return bad(vm, "a query on a SQL table can't filter, join, group or order after skip or take: collect into a slice first")
		}
		switch st.kind {
		case .Where:
			if len(distinct_by) > 0 do return bad(vm, "a query on a SQL table can't filter after 'distinct by': collect into a slice first")
			append(&havings if sb.grouped else &wheres, sql_expr(&sb, st.expr))
		case .Join:
			jdb, name, _ := table_info(sources[st.source_idx])
			if jdb != db_id do return bad(vm, "a SQL join requires both tables to belong to the same database")
			n_joins += 1
			fmt.sbprintf(&joins, " %s JOIN %s AS t%d ON %s", "LEFT" if st.left_join else "INNER", quote_table(db.engine, name), n_joins, sql_expr(&sb, st.expr))
		case .Derive:
			for x in st.derived {
				s := sql_expr(&sb, x.expr)
				if sb.grouped do sb.group_sql[len(sb.group_sql)] = s
				else do sb.derived_sql[x.name] = s
			}
		case .Group:
			if sb.grouped do return bad(vm, "a query on a SQL table can only group once: collect into a slice first")
			all := make([dynamic]string, T)
			for k in st.group_keys {
				append(&keys, sql_expr(&sb, k.expr))
				append(&all, keys[len(keys) - 1])
			}
			for a in st.aggs do append(&all, sql_aggregate(&sb, a))
			sb.grouped = true
			for s, i in all do sb.group_sql[i] = s
		case .Distinct:
			unique = unique || len(st.dist_exprs) == 0
			for x in st.dist_exprs do append(&distinct_by, sql_expr(&sb, x))
		case .Order:
			orders = st.orders
		case .Skip:
			n := max(loki.as_int(params[st.param_idx]), 0)
			offset += n
			if limited do limit = max(limit - n, 0)
		case .Take:
			n := max(loki.as_int(params[st.param_idx]), 0)
			limit = min(limit, n) if limited else n
			limited = true
		case .Select:
			select_expr = st.expr
		case .Set_Op:
			append(&set_ops, st)
		case .To_Batch:
		}
		if sb.err != "" do return bad(vm, sb.err)
	}
	if len(distinct_by) > 0 && (sb.grouped || len(orders) > 0) {
		return bad(vm, "a query on a SQL table can't use 'distinct by' with group or order: collect into a slice first")
	}

	sql := strings.builder_make(T)
	strings.write_string(&sql, "SELECT ")
	if unique do strings.write_string(&sql, "DISTINCT ")
	if len(distinct_by) > 0 {
		if d.distinct_on do fmt.sbprintf(&sql, "DISTINCT ON (%s) ", strings.join(distinct_by[:], ", ", T))
		else do append(&keys, ..distinct_by[:])
	}
	cols := make([dynamic]string, T)
	if select_expr == nil {
		for f in plan.source_type.fields do append(&cols, fmt.tprintf("t0.%s", quote_ident(f.name)))
	} else if select_expr.kind == .Struct_Lit {
		for x in select_expr.args do append(&cols, sql_expr(&sb, x))
	} else if select_expr.kind == .Col && select_expr.col_idx == -1 && select_expr.type.kind == .Struct {
		for f in select_expr.type.fields do append(&cols, fmt.tprintf("t%d.%s", select_expr.table_idx, quote_ident(f.name)))
	} else {
		append(&cols, sql_expr(&sb, select_expr))
	}
	out_t := plan.out_elem
	is_struct := out_t.kind == .Struct
	if unique && d.by_bytes != "" { // must be the same as in ORDER BY
		for &s, i in cols {
			t := out_t.fields[i].type if is_struct else out_t
			if t.kind == .String do s = expand(d.by_bytes, s)
		}
	}
	fmt.sbprintf(&sql, "%s FROM %s AS t0%s", strings.join(cols[:], ", ", T), quote_table(db.engine, t0_name), strings.to_string(joins))
	if len(wheres) > 0 do fmt.sbprintf(&sql, " WHERE %s", strings.join(wheres[:], " AND ", T))
	if len(keys) > 0 do fmt.sbprintf(&sql, " GROUP BY %s", strings.join(keys[:], ", ", T))
	if len(havings) > 0 do fmt.sbprintf(&sql, " HAVING %s", strings.join(havings[:], " AND ", T))
	for o, i in orders {
		x := sql_expr(&sb, o.expr)
		if d.by_bytes != "" && o.expr.type.kind == .String do x = expand(d.by_bytes, x)
		fmt.sbprintf(&sql, "%s%s %s", ", " if i > 0 else " ORDER BY ", x, "DESC" if o.desc else "ASC")
		if d.nulls_first do strings.write_string(&sql, " NULLS LAST" if o.desc else " NULLS FIRST")
	}
	if sb.err != "" do return bad(vm, sb.err)
	if limited do fmt.sbprintf(&sql, " LIMIT %d", limit)
	else if offset > 0 && d.no_limit != "" do fmt.sbprintf(&sql, " LIMIT %s", d.no_limit)
	if offset > 0 do fmt.sbprintf(&sql, " OFFSET %d", offset)

	text := strings.to_string(sql)
	if strings.index_byte(text, 0) >= 0 do return bad(vm, "a text in the query has a zero byte in it: put it in a variable")
	what := fmt.tprintf("%s query", db.engine.name)
	stmt, err := db.engine.prepare(db.conn, text, sb.binds[:])
	if err != "" do return sql_fail(vm, db, what, fmt.tprintf("%s (SQL: %s)", err, text))
	defer db.engine.finalize(db.conn, stmt)

	items := make([dynamic]loki.Value) // may outgrow what the temp allocator is good for
	defer delete(items)
	read :: proc(vm: ^loki.VM, e: ^Engine, stmt: rawptr, i: int, t: ^loki.Type) -> loki.Value {
		kind, _ := sql_kind(t)
		return loki_value(vm, e.column(stmt, i, kind), t)
	}
	fvals := make([]loki.Value, len(out_t.fields) if is_struct else 0, T)
	for {
		row, serr := db.engine.step(db.conn, stmt)
		if serr != "" {
			for it in items do loki.vm_release(vm, it)
			return sql_fail(vm, db, what, fmt.tprintf("%s (SQL: %s)", serr, text))
		}
		if !row do break
		if !is_struct {
			append(&items, read(vm, db.engine, stmt, 0, out_t))
			continue
		}
		for f, i in out_t.fields do fvals[i] = read(vm, db.engine, stmt, i, f.type)
		append(&items, loki.vm_make_struct_values(vm, out_t, fvals))
	}

	for sop in set_ops {
		src := sources[sop.source_idx]
		rhs := make([]loki.Value, loki.slice_len(src), T)
		for &v, i in rhs do v = loki.slice_get(src, i)
		out := make([dynamic]loki.Value, T)
		append(&out, ..items[:])
		apply_set_op_values(vm, &out, rhs, sop.set_op)
		clear(&items)
		append(&items, ..out[:])
		for v in rhs do loki.vm_release(vm, v)
	}
	return loki.vm_new_slice_type(vm, out_t, items[:])
}

// Shared set-op helper for backend result slices.
@(private)
apply_set_op_values :: proc(vm: ^loki.VM, items: ^[dynamic]loki.Value, rhs: []loki.Value, op: loki.Query_Set_Kind) {
	switch op {
	case .Union_All:
		for v in rhs {
			loki.vm_retain(vm, v)
			append(items, v)
		}
	case .Union:
		next := make([dynamic]loki.Value, context.temp_allocator)
		hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		add_u :: proc(vm: ^loki.VM, next: ^[dynamic]loki.Value, hm: ^map[u64][dynamic]int, v: loki.Value, retain_v: bool) {
			h := loki.q_hash_value(v)
			if cands, ok := hm^[h]; ok {
				for ci in cands {
					if loki.q_equal_value(next^[ci], v) {
						if !retain_v do loki.vm_release(vm, v)
						return
					}
				}
			}
			idx := len(next^)
			if retain_v do loki.vm_retain(vm, v)
			append(next, v)
			lst := hm^[h]
			append(&lst, idx)
			hm^[h] = lst
		}
		for v in items^ do add_u(vm, &next, &hm, v, false)
		for v in rhs do add_u(vm, &next, &hm, v, true)
		items^ = next
	case .Intersect, .Except:
		rhs_hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		for v, i in rhs {
			h := loki.q_hash_value(v)
			lst := rhs_hm[h]
			append(&lst, i)
			rhs_hm[h] = lst
		}
		next := make([dynamic]loki.Value, context.temp_allocator)
		seen_hm := make(map[u64][dynamic]int, 16, context.temp_allocator)
		for v in items^ {
			h := loki.q_hash_value(v)
			in_rhs := false
			if cands, ok := rhs_hm[h]; ok {
				for ci in cands {
					if loki.q_equal_value(rhs[ci], v) { in_rhs = true; break }
				}
			}
			keep := in_rhs if op == .Intersect else !in_rhs
			if !keep { loki.vm_release(vm, v); continue }
			dup := false
			if cands, ok := seen_hm[h]; ok {
				for ci in cands {
					if loki.q_equal_value(next[ci], v) { dup = true; break }
				}
			}
			if dup { loki.vm_release(vm, v); continue }
			idx := len(next)
			append(&next, v)
			lst := seen_hm[h]
			append(&lst, idx)
			seen_hm[h] = lst
		}
		items^ = next
	}
}
