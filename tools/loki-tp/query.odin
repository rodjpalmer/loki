// Queries (`from ... |> ...`) and comprehensions over slices, as Odin loops.
//
// The compiler hands over a plan: stages whose expressions are closures among
// the parameters. The rows of each stage become an array of a struct with a
// field per column (_0, _1, ...). What each stage does with them is defined by
// execute_query_inmem in loki/query.odin.
package main

import "core:fmt"
import "core:strings"
import loki "../../loki"

emit_query :: proc(e: ^TP_Emit, plan: ^loki.Query_Plan, cur: []^loki.Type, nl, first, n_src, n_prm: int, indent: string) {
	sb := &e.sb
	prog := e.prog
	dst := stack_name(e, first, plan.out_type)

	if plan.is_backend { // a table of loki:data
		fmt.sbprintf(sb, "%s{{\n", indent)
		emit_boxed_args(e, cur, nl, first, n_src + n_prm, indent)
		fmt.sbprintf(sb, "%s\t_r: %s\n%s\t_loki_host_query(\x01, %d, {{", indent, odin_type(e, plan.out_type), indent, plan.index)
		for i in 0 ..< n_src + n_prm {
			if i == n_src do strings.write_string(sb, "}, {")
			fmt.sbprintf(sb, "{{%d, &_a%d}}, ", odin_type_id(e, cur[nl + first + i]), i)
		}
		if n_prm == 0 do strings.write_string(sb, "}, {")
		fmt.sbprintf(sb, "}}, {{%d, &_r}})\n%s\t%s = _r\n%s}}\n", odin_type_id(e, plan.out_type), indent, dst, indent)
		return
	}

	Ctx :: struct {
		e:     ^TP_Emit,
		cur:   []^loki.Type,
		base:  int, // first parameter in cur
		first: int, // and on the stack
		row:   [dynamic]^loki.Type,
		n:     int, // the rows are in _rows<n>
	}
	c := Ctx{e = e, cur = cur, base = nl + first + n_src, first = first + n_src}
	c.row = make([dynamic]^loki.Type, context.temp_allocator)

	number :: proc(v: string, t: ^loki.Type) -> string {
		return fmt.tprintf("f64(i64(%s))" if t.kind == .Bool else "f64(%s)", v)
	}
	source :: proc(c: ^Ctx, i, n_src: int) -> (expr: string, elem: ^loki.Type) {
		t := c.cur[c.base - n_src + i]
		return fmt.tprintf("_loki_items(%s)", stack_name(c.e, c.first - n_src + i, t)), t.elem
	}
	fn_ret :: proc(c: ^Ctx, fn: int) -> ^loki.Type {
		return tp_compute_type(c.e.prog, c.cur[c.base + fn].ret)
	}
	// Calls the closure in parameter `fn` with the columns of row `r` (and one more value).
	call :: proc(c: ^Ctx, fn: int, r: string, extra := "", extra_t: ^loki.Type = nil) -> string {
		ft := c.cur[c.base + fn]
		name := stack_name(c.e, c.first + fn, ft)
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "%s.call(%s.env", name, name)
		for p, i in ft.params {
			if i < len(c.row) do fmt.sbprintf(&b, ", %s", coerce_expr(c.e, fmt.tprintf("%s._%d", r, i), c.row[i], p))
			else do fmt.sbprintf(&b, ", %s", coerce_expr(c.e, extra, extra_t, p))
		}
		strings.write_string(&b, ")")
		return strings.to_string(b)
	}
	row_type :: proc(c: ^Ctx, cols: []^loki.Type) -> string {
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "struct{")
		for t, i in cols do fmt.sbprintf(&b, "_%d: %s, ", i, odin_type(c.e, t))
		strings.write_string(&b, "}")
		return strings.to_string(b)
	}
	// Declares the next rows, with the columns that are now in c.row.
	next_rows :: proc(c: ^Ctx, in2: string) {
		c.n += 1
		fmt.sbprintf(&c.e.sb, "%s_Row%d :: %s\n%s_rows%d: [dynamic]_Row%d\n", in2, c.n, row_type(c, c.row[:]), in2, c.n, c.n)
	}
	// A struct type of `cols` and its description, for hashing and comparing.
	key_type :: proc(c: ^Ctx, name: string, cols: []^loki.Type, in2: string) {
		fmt.sbprintf(&c.e.sb, "%s%s :: %s\n%s%s_t := Loki_Type{{kind = .Struct, is_value = true, size = size_of(%s), fields = {{", in2, name, row_type(c, cols), in2, name, name)
		for t, i in cols do fmt.sbprintf(&c.e.sb, "{{\"\", %d, offset_of(%s, _%d)}}, ", odin_type_id(c.e, t), name, i)
		strings.write_string(&c.e.sb, "}}\n")
	}
	copy_cols :: proc(c: ^Ctx, n: int) -> string {
		b := strings.builder_make(context.temp_allocator)
		for i in 0 ..< n do fmt.sbprintf(&b, "_r._%d, ", i)
		return strings.to_string(b)
	}

	in2 := strings.concatenate({indent, "\t"}, context.temp_allocator)
	fmt.sbprintf(sb, "%s{{ // query\n", indent)
	src, elem := source(&c, 0, n_src)
	append(&c.row, tp_compute_type(prog, elem))
	next_rows(&c, in2)
	fmt.sbprintf(sb, "%sfor _x in %s do append(&_rows1, _Row1{{%s}})\n", in2, src, widen_from_storage(e, "_x", elem))

	for st, si in plan.stages {
		old := c.n
		switch st.kind {
		case .Where:
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r in _rows%d do if %s do append(&_rows%d, _Row%d(_r))\n", in2, old, call(&c, st.fn_idx, "_r"), c.n, c.n)

		case .Join:
			right, rt := source(&c, st.source_idx, n_src)
			ct := tp_compute_type(prog, rt)
			cols := copy_cols(&c, len(c.row))
			hit := call(&c, st.fn_idx, "_r", "_y", ct)
			append(&c.row, ct)
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r in _rows%d {{\n%s\t_matched := false\n%s\tfor _x in %s {{\n%s\t\t_y := %s\n", in2, old, in2, in2, right, in2, widen_from_storage(e, "_x", rt))
			fmt.sbprintf(sb, "%s\t\tif %s {{\n%s\t\t\t_matched = true\n%s\t\t\tappend(&_rows%d, _Row%d{{%s_y}})\n%s\t\t}}\n%s\t}}\n", in2, hit, in2, in2, c.n, c.n, cols, in2, in2)
			if st.left_join {
				fmt.sbprintf(sb, "%s\tif !_matched do append(&_rows%d, _Row%d{{%s%s}})\n", in2, c.n, c.n, cols, zero_expr(e, ct))
			}
			fmt.sbprintf(sb, "%s}}\n", in2)

		case .Derive:
			n := len(c.row)
			for d in st.derived do append(&c.row, fn_ret(&c, d.fn_idx))
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r in _rows%d {{\n%s\t_n: _Row%d\n", in2, old, in2, c.n)
			for i in 0 ..< n do fmt.sbprintf(sb, "%s\t_n._%d = _r._%d\n", in2, i, i)
			for d, i in st.derived do fmt.sbprintf(sb, "%s\t_n._%d = %s\n", in2, n + i, call(&c, d.fn_idx, "_n"))
			fmt.sbprintf(sb, "%s\tappend(&_rows%d, _n)\n%s}}\n", in2, c.n, in2)

		case .Group:
			cols := make([dynamic]^loki.Type, context.temp_allocator)
			for g in st.group_keys do append(&cols, fn_ret(&c, g.fn_idx))
			key := fmt.tprintf("_Key%d", si)
			key_type(&c, key, cols[:], in2)
			fmt.sbprintf(sb, "%s_Acc%d :: struct{{", in2, si)
			for a, i in st.aggs {
				fmt.sbprintf(sb, "n%d, i%d: i64, f%d: f64, ", i, i, i)
				if loki.agg_is_stat(a.op) do fmt.sbprintf(sb, "s%d: Stat_Acc, ", i)
				if a.op == .Count_Distinct do fmt.sbprintf(sb, "d%d: Loki_Key_Set(%s), ", i, odin_type(e, fn_ret(&c, a.fn_idx)))
				if a.op == .Min || a.op == .Max do fmt.sbprintf(sb, "v%d: %s, ", i, odin_type(e, fn_ret(&c, a.fn_idx)))
			}
			fmt.sbprintf(sb, "}}\n%s_set%d: Loki_Key_Set(%s)\n%s_accs%d: [dynamic]_Acc%d\n", in2, si, key, in2, si, si)
			if len(st.group_keys) == 0 { // one row, even for no rows
				fmt.sbprintf(sb, "%s_loki_key_add(&_set%d, &%s_t, %s{{}})\n%sappend(&_accs%d, _Acc%d{{}})\n", in2, si, key, key, in2, si, si)
			}
			fmt.sbprintf(sb, "%sfor _r in _rows%d {{\n%s\t_at, _new := _loki_key_add(&_set%d, &%s_t, %s{{", in2, old, in2, si, key, key)
			for g in st.group_keys do fmt.sbprintf(sb, "%s, ", call(&c, g.fn_idx, "_r"))
			fmt.sbprintf(sb, "}})\n%s\tif _new do append(&_accs%d, _Acc%d{{}})\n%s\t_acc := _accs%d[_at]\n", in2, si, si, in2, si)
			for a, i in st.aggs {
				if a.op == .Count {
					fmt.sbprintf(sb, "%s\t_acc.n%d += 1\n", in2, i)
					continue
				}
				at := fn_ret(&c, a.fn_idx)
				v := call(&c, a.fn_idx, "_r")
				fmt.sbprintf(sb, "%s\tif _v := %s; %s {{\n", in2, v, "_v.ptr != nil" if at.kind == .Interface else "true")
				#partial switch a.op {
				case .Sum, .Avg:
					if at.kind == .Float do fmt.sbprintf(sb, "%s\t\t_acc.f%d += _v\n", in2, i)
					else do fmt.sbprintf(sb, "%s\t\t_acc.i%d += i64(_v)\n%s\t\t_acc.f%d += f64(i64(_v))\n", in2, i, in2, i)
				case .Count_Distinct:
					fmt.sbprintf(sb, "%s\t\t_loki_key_add(&_acc.d%d, &_loki_types[%d], _v)\n", in2, i, odin_type_id(e, at))
				case .Stddev, .Variance, .Median, .Quantile, .Corr:
					y := "0"
					if a.op == .Quantile do y = stack_name(e, c.first + a.param_idx, cur[c.base + a.param_idx])
					yt := fn_ret(&c, a.fn2_idx) if a.op == .Corr else nil
					if yt != nil do y = number(call(&c, a.fn2_idx, "_r"), yt)
					fmt.sbprintf(sb, "%s\t\tstat_add(&_acc.s%d, .%v, %s, %s)\n", in2, i, a.op, number("_v", at), y)
				case .Min, .Max:
					fmt.sbprintf(sb, "%s\t\tif _acc.n%d == 0 || _loki_cmp(&_loki_types[%d], &_v, &_acc.v%d) %s 0 do _acc.v%d = _v\n",
						in2, i, odin_type_id(e, at), i, "<" if a.op == .Min else ">", i)
				}
				fmt.sbprintf(sb, "%s\t\t_acc.n%d += 1\n%s\t}}\n", in2, i, in2)
			}
			fmt.sbprintf(sb, "%s\t_accs%d[_at] = _acc\n%s}}\n", in2, si, in2)
			ats := make([]^loki.Type, len(st.aggs), context.temp_allocator)
			for a, i in st.aggs {
				ats[i] = fn_ret(&c, a.fn_idx) if a.op != .Count else prog.t_int
			}
			clear(&c.row)
			append(&c.row, ..cols[:])
			for a in st.aggs do append(&c.row, tp_compute_type(prog, a.type))
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _acc, _i in _accs%d {{\n%s\t_n: _Row%d\n", in2, si, in2, c.n)
			for _, i in cols do fmt.sbprintf(sb, "%s\t_n._%d = _set%d.keys[_i]._%d\n", in2, i, si, i)
			for a, i in st.aggs {
				col := len(cols) + i
				t := c.row[col]
				fmt.sbprintf(sb, "%s\t", in2)
				switch a.op {
				case .Stddev, .Variance, .Median, .Quantile, .Corr:
					fmt.sbprintf(sb, "_n._%d = stat_result(&_accs%d[_i].s%d, .%v)\n", col, si, i, a.op)
				case .Count_Distinct: fmt.sbprintf(sb, "_n._%d = %s\n", col, coerce_expr(e, fmt.tprintf("i64(len(_acc.d%d.keys))", i), prog.t_int, t))
				case .Count: fmt.sbprintf(sb, "_n._%d = %s\n", col, coerce_expr(e, fmt.tprintf("_acc.n%d", i), prog.t_int, t))
				case .Sum:
					if t.kind == .Float do fmt.sbprintf(sb, "_n._%d = _acc.f%d\n", col, i)
					else do fmt.sbprintf(sb, "_n._%d = %s(_acc.i%d)\n", col, odin_type(e, t), i)
				case .Avg: fmt.sbprintf(sb, "_n._%d = _acc.f%d / f64(_acc.n%d) if _acc.n%d > 0 else 0\n", col, i, i, i)
				case .Min, .Max:
					fmt.sbprintf(sb, "if _acc.n%d > 0 do _n._%d = %s\n", i, col, coerce_expr(e, fmt.tprintf("_acc.v%d", i), ats[i], t))
					if tp_has_map(t) do fmt.sbprintf(sb, "%s\telse do _n._%d = %s\n", in2, col, zero_expr(e, t))
				}
			}
			fmt.sbprintf(sb, "%s\tappend(&_rows%d, _n)\n%s}}\n", in2, c.n, in2)

		case .Distinct:
			cols := make([dynamic]^loki.Type, context.temp_allocator)
			for f in st.dist_fns do append(&cols, fn_ret(&c, f))
			if len(cols) == 0 do append(&cols, ..c.row[:])
			key := fmt.tprintf("_Key%d", si)
			key_type(&c, key, cols[:], in2)
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%s_set%d: Loki_Key_Set(%s)\n%sfor _r in _rows%d {{\n%s\tif _, _new := _loki_key_add(&_set%d, &%s_t, %s{{",
				in2, si, key, in2, old, in2, si, key, key)
			for f in st.dist_fns do fmt.sbprintf(sb, "%s, ", call(&c, f, "_r"))
			if len(st.dist_fns) == 0 do strings.write_string(sb, copy_cols(&c, len(c.row)))
			fmt.sbprintf(sb, "}}); _new do append(&_rows%d, _Row%d(_r))\n%s}}\n", c.n, c.n, in2)

		case .Order:
			cols := make([dynamic]^loki.Type, context.temp_allocator)
			for o in st.orders do append(&cols, fn_ret(&c, o.fn_idx))
			fmt.sbprintf(sb, "%s_Ord%d :: %s\n%s_ords%d: [dynamic]_Ord%d\n%sfor _r in _rows%d do append(&_ords%d, _Ord%d{{",
				in2, si, row_type(&c, cols[:]), in2, si, si, in2, old, si, si)
			for o in st.orders do fmt.sbprintf(sb, "%s, ", call(&c, o.fn_idx, "_r"))
			fmt.sbprintf(sb, "}})\n")
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%s_order%d := _loki_order(len(_rows%d), &_ords%d, proc(data: rawptr, a, b: int) -> int {{\n%s\t_k := (^[dynamic]_Ord%d)(data)^\n",
				in2, si, old, si, in2, si)
			for o, i in st.orders {
				fmt.sbprintf(sb, "%s\tif _c := _loki_cmp(&_loki_types[%d], &_k[a]._%d, &_k[b]._%d); _c != 0 do return %s_c\n",
					in2, odin_type_id(e, cols[i]), i, i, "-" if o.desc else "")
			}
			fmt.sbprintf(sb, "%s\treturn 0\n%s}})\n%sfor _i in _order%d do append(&_rows%d, _Row%d(_rows%d[_i]))\n", in2, in2, in2, si, c.n, c.n, old)

		case .Skip:
			n := stack_name(e, c.first + st.param_idx, cur[c.base + st.param_idx])
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r, _i in _rows%d do if i64(_i) >= i64(%s) do append(&_rows%d, _Row%d(_r))\n", in2, old, n, c.n, c.n)
		case .Take:
			n := stack_name(e, c.first + st.param_idx, cur[c.base + st.param_idx])
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r, _i in _rows%d do if i64(_i) < i64(%s) do append(&_rows%d, _Row%d(_r))\n", in2, old, n, c.n, c.n)

		case .Select:
			v := call(&c, st.fn_idx, "_r")
			t := fn_ret(&c, st.fn_idx)
			clear(&c.row)
			append(&c.row, t)
			next_rows(&c, in2)
			fmt.sbprintf(sb, "%sfor _r in _rows%d do append(&_rows%d, _Row%d{{%s}})\n", in2, old, c.n, c.n, v)

		case .Set_Op:
			right, rt := source(&c, st.source_idx, n_src)
			t := c.row[0]
			tid := odin_type_id(e, t)
			x := coerce_expr(e, widen_from_storage(e, "_x", rt), tp_compute_type(prog, rt), t)
			next_rows(&c, in2)
			if st.set_op == .Union_All {
				fmt.sbprintf(sb, "%sfor _r in _rows%d do append(&_rows%d, _Row%d{{_r._0}})\n", in2, old, c.n, c.n)
				fmt.sbprintf(sb, "%sfor _x in %s do append(&_rows%d, _Row%d{{%s}})\n", in2, right, c.n, c.n, x)
				continue
			}
			fmt.sbprintf(sb, "%s_seen%d: Loki_Key_Set(%s)\n", in2, si, odin_type(e, t))
			add :: proc(c: ^Ctx, si, tid: int, v: string) {
				fmt.sbprintf(&c.e.sb, "if _, _new := _loki_key_add(&_seen%d, &_loki_types[%d], %s); _new do append(&_rows%d, _Row%d{{%s}})", si, tid, v, c.n, c.n, v)
			}
			if st.set_op == .Union {
				fmt.sbprintf(sb, "%sfor _r in _rows%d {{ ", in2, old)
				add(&c, si, tid, "_r._0")
				fmt.sbprintf(sb, " }}\n%sfor _x in %s {{ ", in2, right)
				add(&c, si, tid, x)
				strings.write_string(sb, " }\n")
			} else {
				fmt.sbprintf(sb, "%s_rhs%d: Loki_Key_Set(%s)\n%sfor _x in %s do _loki_key_add(&_rhs%d, &_loki_types[%d], %s)\n", in2, si, odin_type(e, t), in2, right, si, tid, x)
				fmt.sbprintf(sb, "%sfor _r in _rows%d {{\n%s\tif _at, _ := _loki_key_find(&_rhs%d, &_loki_types[%d], _r._0); _at %s 0 do continue\n%s\t",
					in2, old, in2, si, tid, "<" if st.set_op == .Intersect else ">=", in2)
				add(&c, si, tid, "_r._0")
				fmt.sbprintf(sb, "\n%s}}\n", in2)
			}

		case .To_Batch: // only on tables
		}
	}

	oe := plan.out_type.elem
	fmt.sbprintf(sb, "%s_out := _loki_slice_make(\x01, %s, i64(len(_rows%d)))\n", in2, odin_storage_type(e, oe), c.n)
	fmt.sbprintf(sb, "%sfor &_x, _i in _loki_items(_out) do _x = %s\n", in2,
		narrow_to_storage(e, coerce_expr(e, fmt.tprintf("_rows%d[_i]._0", c.n), c.row[0], tp_compute_type(prog, oe)), tp_compute_type(prog, oe), oe))
	fmt.sbprintf(sb, "%s%s = _out\n%s}}\n", in2, dst, indent)
}
