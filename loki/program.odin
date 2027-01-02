package loki

import "core:mem"
import "core:mem/virtual"

// ---------------------------------------------------------------------------
// Bytecode
// ---------------------------------------------------------------------------
//
// Stack machine. Every instruction is a fixed 12 bytes (op + two i32 operands),
// which keeps decoding to a single load and a switch.
//
// There are no addresses: every value is either inline (int/float/bool) or a
// refcounted reference, so assignment is "evaluate container, evaluate value,
// store" (Store_Local, Store_Global, Set_Field, Set_Index).

Op :: enum u8 {
	Nop,
	Const,          // a: const index                       -> v
	Const_Val,      // a: const index (non-ref, no retain)  -> v
	Push_Nil,       //                                      -> null
	Pop,            // v ->
	Dup,            // a: how many values to duplicate (1 or 2)
	Load_Local,     // a: slot                              -> v
	Load_Local_Val, // a: slot (non-ref, no retain)         -> v
	Store_Local,    // a: slot                          v   ->
	Store_Local_Val,// a: slot (non-ref, no release)    v   ->
	Inc_Local_I,    // a: slot, b: delta (int local += b)
	Take_Local,     // a: slot (moves out, slot = null)     -> v
	Clear_Local,    // a: slot (release, slot = null)
	Load_Global,    // a: global                            -> v
	Store_Global,   // a: global                        v   ->
	Field,          // a: field index                   s   -> s.field
	Set_Field,      // a: field index                s  v   ->            (s.field = v)
	Set_Val_Field,  // a: field index                s  v   -> s'         (CoW value struct field write)
	Copy_Struct,    //                               s      -> s'         (shallow copy, null-checked)
	Index,          //                               s  i   -> s[i]
	Set_Index,      //                            s  i  v   ->            (s[i] = v)
	Set_Val_Index,  //                            s  i  v   -> s'         (CoW fixed array write)
	Index_Local,    // a: local slice slot, b: prim elem i  -> local[a][i]
	Set_Index_Local,// a: local slice slot, b: prim elem i v ->
	Str_Index,      //                               s  i   -> int byte
	Slice,        // a: bit0 has lo, bit1 has hi   s lo hi -> view
	Len,          //                                  s   -> int

	Add_I, Sub_I, Mul_I, Div_I, Mod_I, And_I, Or_I, Xor_I, Shl_I, Shr_I,
	Div_U, Mod_U, Shr_U,
	Add_F, Sub_F, Mul_F, Div_F, Mod_F,
	Neg_I, Neg_F, Not, BNot,
	Eq_I, Ne_I, Lt_I, Le_I, Gt_I, Ge_I,
	Lt_U, Le_U, Gt_U, Ge_U,
	Eq_F, Ne_F, Lt_F, Le_F, Gt_F, Ge_F,
	Eq_B, Ne_B,
	Eq_Ref, Ne_Ref, // identity (classes, interfaces, null)
	Eq_Val, Ne_Val, // structural equality (value structs)
	Cmp_S,        // a: 0 ==, 1 !=, 2 <, 3 <=, 4 >, 5 >=
	Concat,
	I2F,          // a: depth below top to convert (0 = top)
	U2F,          // a: depth below top to convert unsigned to float (0 = top)
	F2I, F2U, B2I,
	Narrow,       // a: Scalar_Kind — mask/sign-extend/round scalar and set Value_Kind

	Jmp,          // a: target
	Jmp_False,    // a: target                        b   ->
	Jmp_True,     // a: target                        b   ->

	Call,         // a: func index, b: argc
	Call_Method,  // a: func index, b: argc incl. receiver (receiver first)
	Call_Iface,   // a: name index, b: argc incl. receiver (receiver first)
	Ret,          // v ->   (return v)
	Ret_Void,
	Missing_Ret,

	// Results (T!).
	Jmp_Ok,       // a: target (if v isn't an error)     v   -> v
	To_Err,       //                          Error struct   -> error result
	From_Err,     //                          error result   -> Error struct
	Mark,         // a: slot (stores how deep the stack is)
	Drop_To,      // a: slot of a Mark, or -1: the function's own level. Releases what is
	              // above it: break out of the middle of an expression

	Make_Struct,      // a: type index (pops len(fields) values)
	Make_Union,       // a: union type index, b: variant index           payload -> union
	Union_Is,         // a: variant index                               union   -> bool
	Union_Payload,    // a: variant index                               union   -> payload
	Make_Array,       // a: slice type index, b: count
	Make_Fixed_Array, // a: fixed array type index, b: count (<= array_len; rest zeroed)
	Make_Slice,       // a: slice type index              n   -> zeroed slice
	Fixed_To_Slice,   // a: slice type index, b: bit0 lo | bit1 hi  a [lo] [hi] -> T[]
	Zero,         // a: type index                        -> zero value

	Init_Check,   // a: global, b: jump target if it already has a value (hot reload)

	Enum_Str,     // a: enum type index, b: 1 = its description  i -> member name
	Rune_Str,     //                                  r   -> the rune encoded as UTF-8
	Str_Next,     // a: cursor slot (byte offset)     s   -> byte_index rune true | false
	Str_Next_Char,// a: cursor slot (byte offset)     s   -> byte_index character true | false
	Glob_Match,   // a: pattern const, b: slot | count<<16 | ci<<30
	              //                                  s   -> bool (captures stored in slots)

	Print,        // a: argc
	Format,       // a: argc (fmt + args)             fmt args... -> string
	Assert,       // a: 1 = has message               cond [msg]  ->
	To_Str,       //                                  v   -> string (a binary must be UTF-8)
	To_Bin,       // string or int[]                  v   -> binary
	Type_Of,      //                                  v   -> its Type (null for null)
	Own_Slice,    // a: slice type index              s   -> s, never without an array, so as
	              // an Any it still knows its element type
	Box,          // a: enum type index, or rune      i   -> i that knows its type, for an Any
	Clone,        //                                  v   -> shallow copy
	Collect,      //                                      -> int (objects freed)

	Iface_Field,     // a: name index                 v   -> field
	Iface_Set_Field, // a: name index              v  x   ->
	Is,           // a: type index                    v   -> bool
	Cast,         // a: type index                    v   -> v (checked)

	// Slice updates: consume a header (and operand), push the new header,
	// which the compiler stores back where the slice came from.
	Slice_Push,   // a: slice type index           s  v   -> s'
	Slice_Pop,    //                                  s   -> s' v
	Slice_Clear,  //                                  s   -> s'
	Slice_Remove, // a: slice type index           s  i   -> s'
	Slice_Sort,   // a: 1 = has comparator      s [cmp]   ->

	// Maps are references: these mutate the map object directly.
	Make_Map,     // a: map type index, b: pairs  k v k v ... -> m
	Map_Get,      //                               m  k   -> v (zero value if missing)
	Map_Get_Or,   //                            m  k  d   -> v (d if missing)
	Map_Set,      //                            m  k  v   ->
	Map_Has,      //                               m  k   -> bool
	Map_Remove,   //                               m  k   -> bool
	Map_Clear,    //                                  m   ->
	Map_Keys,     // a: slice type index              m   -> K[]
	Map_Values,   // a: slice type index              m   -> V[]
	Map_Next,     // a: cursor slot                   m   -> k v true | false

	// Function values.
	Call_Value,   // b: argc                     f  args  -> result
	Call_Field,   // a: field, b: argc | self<<16  s args  -> result (calls s.field)
	Make_Bound,   // a: func index                    r   -> fn bound to r
	Make_Bound_Iface, // a: name index                r   -> fn bound to r's method
	Make_Closure, // a: func index, b: captures    c...   -> fn with captures
	Load_Capture, // a: capture index                     -> v

	// Concurrency.
	Spawn,        //                           f  state  -> MessageQueue
	Queue_Send,   //                               q  v   -> bool (false: other side gone)
	Queue_Recv,   // a: 1 = don't wait                q   -> Any (null: nothing / closed)
	Queue_Pending,//                                  q   -> int
	Queue_Close,  //                                  q   ->
	Queue_Closed, //                                  q   -> bool

	// Data queries.
	Run_Query,    // a: query index, b: n_sources | (n_params << 16)
}

Instr :: struct {
	op: Op,
	a:  i32,
	b:  i32,
}

Native_Proc :: #type proc(vm: ^VM, args: []Value) -> Value

Func :: struct {
	name:     string,
	index:    int,
	params:   [dynamic]^Type,
	defaults: [dynamic]^Node, // nil for required params; AST expr for default value
	ret:      ^Type,
	owner:    ^Type, // receiver type for methods
	has_this: bool,  // a function that isn't a method, but whose first parameter is `this`
	code:     [dynamic]Instr,
	lines:    [dynamic]i32,
	type_hints: [dynamic]Type_Hint, // for tools/loki-tp; the VM doesn't need them
	n_locals: int,
	native:   Native_Proc,
	decl:     ^Func_Decl,
	file:     string,
	ref:      ^Func_Obj, // immortal plain reference, created on first use
	native_guard: Guard, // see bastion.odin
	native_safe: bool,   // native may run on a spawned worker thread
	n_captures:     int,  // lambdas
	is_lambda:      bool,
	is_inst:        bool, // monomorphized generic function or method of a generic struct
	has_ref_locals: bool, // false when all locals/params are non-ref primitives (fast Ret)
	jit:        ^Jit_Func, // native code, or nil: interpreted (jit.odin)
	jit_why:    string,    // why it has none, and the instruction that rules it out (or -1)
	jit_why_pc: int,
}

// Just before the instruction at `pc` runs, the value on top of the stack was
// converted to the class or interface `type`. That does nothing at runtime, so
// the bytecode alone doesn't show it.
Type_Hint :: struct {
	pc:   int,
	type: ^Type,
}

Global_Info :: struct {
	name:     string,
	type:     ^Type,
	is_const: bool,
	file:     string,
	line:     int,
}

Module_Info :: struct {
	key:     string,
	path:    string,
	virtual: bool,
}

Test_Info :: struct {
	name: string,
	func: ^Func,
}

Program :: struct {
	arena:        virtual.Arena,
	refs:         int,           // the VM that loaded it, plus workers and in-flight messages
	allocator:    mem.Allocator, // where the Program struct itself lives
	types:        [dynamic]^Type,
	type_by_name: map[string]^Type,
	slice_types:  map[^Type]^Type,
	fixed_types:  map[Fixed_Key]^Type,
	map_types:    map[[2]^Type]^Type,
	table_types:  map[[2]^Type]^Type,
	func_types:   map[string]^Type,
	result_types: map[^Type]^Type,
	funcs:        [dynamic]^Func,
	func_by_name: map[string]^Func,
	queries:      [dynamic]^Query_Plan,
	consts:       [dynamic]Value,
	str_consts:   map[string]int,
	names:        [dynamic]string, // member names for dynamic lookups
	files:        [dynamic]string, // source files: the main script and its imports
	modules:      [dynamic]Module_Info,
	root_aliases: map[string]string,
	warnings:     [dynamic]string, // non-fatal compile warnings (e.g. slice parameter push)
	library_keys: map[string]bool, // in-memory modules a host or the core registered ("fs", "io")
	prelude_names: map[string]bool, // functions, globals and types visible from every module
	name_index:   map[string]int,
	globals:      [dynamic]Global_Info,
	global_by_name: map[string]int,
	tests:        [dynamic]Test_Info,
	init:         ^Func,
	jit:          Jit_Program,

	t_void, t_null, t_int, t_float, t_bool, t_string: ^Type,
	t_i8, t_i16, t_i32, t_u8, t_u16, t_u32, t_u64, t_f32: ^Type,
	t_queue, t_any, t_rune, t_binary, t_type: ^Type,
	t_error: ^Type, // class Error, declared in the prelude
}

// All of these allocate from context.allocator, which is the program arena
// while compiling.

Fixed_Key :: struct {
	elem: ^Type,
	len:  int,
}

program_add_type :: proc(prog: ^Program, kind: Type_Kind, name: string) -> ^Type {
	t := new(Type)
	t.kind = kind
	t.name = name
	t.index = len(prog.types)
	append(&prog.types, t)
	if kind != .Slice && kind != .Fixed_Array && kind != .Map && kind != .Func && kind != .Result && kind != .Table do prog.type_by_name[name] = t
	return t
}

slice_of :: proc(prog: ^Program, elem: ^Type) -> ^Type {
	if t, ok := prog.slice_types[elem]; ok do return t
	t := program_add_type(prog, .Slice, "")
	t.elem = elem
	prog.slice_types[elem] = t
	return t
}

fixed_array_of :: proc(prog: ^Program, elem: ^Type, n: int) -> ^Type {
	k := Fixed_Key{elem, n}
	if t, ok := prog.fixed_types[k]; ok do return t
	t := program_add_type(prog, .Fixed_Array, "")
	t.is_value = true
	t.elem = elem
	t.array_len = n
	if is_pod_type(elem) {
		t.byte_align = max(elem.byte_align, 1)
		t.byte_size  = elem.byte_size * n
		t.has_float  = elem.kind == .Float || elem.has_float
		t.layout     = .Inline if t.byte_size <= 8 else .Pod
	} else {
		t.layout = .Heap
	}
	prog.fixed_types[k] = t
	return t
}

result_of :: proc(prog: ^Program, elem: ^Type) -> ^Type {
	if t, ok := prog.result_types[elem]; ok do return t
	t := program_add_type(prog, .Result, "")
	t.elem = elem
	prog.result_types[elem] = t
	return t
}

map_of :: proc(prog: ^Program, key, val: ^Type) -> ^Type {
	k := [2]^Type{key, val}
	if t, ok := prog.map_types[k]; ok do return t
	t := program_add_type(prog, .Map, "")
	t.key = key
	t.elem = val
	prog.map_types[k] = t
	return t
}

table_of :: proc(prog: ^Program, base, row: ^Type) -> ^Type {
	k := [2]^Type{base, row}
	if t, ok := prog.table_types[k]; ok do return t
	t := program_add_type(prog, .Table, "")
	t.key = base
	t.elem = row
	prog.table_types[k] = t
	return t
}

func_type_of :: proc(prog: ^Program, params: []^Type, ret: ^Type, has_this := false) -> ^Type {
	key := func_type_name(params, ret, has_this)
	if t, ok := prog.func_types[key]; ok do return t
	t := program_add_type(prog, .Func, key)
	t.params = make([]^Type, len(params))
	copy(t.params, params)
	t.ret = ret
	t.has_this = has_this
	prog.func_types[key] = t
	return t
}

// The immortal function value for a plain reference to f (no receiver,
// no captures). Allocated in the program arena (context.allocator).
func_ref :: proc(f: ^Func) -> Value {
	if f.ref == nil {
		fo := new(Func_Obj)
		fo.rc = -1
		fo.kind = .Func
		fo.func = f
		f.ref = fo
	}
	return val_obj(.Func, &f.ref.hdr)
}

program_init_builtins :: proc(prog: ^Program) {
	add_scalar :: proc(prog: ^Program, kind: Type_Kind, name: string, s: Scalar_Kind, size: int) -> ^Type {
		t := program_add_type(prog, kind, name)
		t.scalar = s
		t.byte_size = size
		t.byte_align = size
		return t
	}
	prog.t_void   = program_add_type(prog, .Void, "void")
	prog.t_null   = program_add_type(prog, .Null, "null")
	prog.t_int    = add_scalar(prog, .Int,   "int",   .I64, 8)
	prog.type_by_name["i64"] = prog.t_int
	prog.t_i8     = add_scalar(prog, .Int,   "i8",    .I8,  1)
	prog.t_i16    = add_scalar(prog, .Int,   "i16",   .I16, 2)
	prog.t_i32    = add_scalar(prog, .Int,   "i32",   .I32, 4)
	prog.t_u8     = add_scalar(prog, .Int,   "u8",    .U8,  1)
	prog.t_u16    = add_scalar(prog, .Int,   "u16",   .U16, 2)
	prog.t_u32    = add_scalar(prog, .Int,   "u32",   .U32, 4)
	prog.t_u64    = add_scalar(prog, .Int,   "u64",   .U64, 8)
	prog.t_float  = add_scalar(prog, .Float, "float", .F64, 8)
	prog.type_by_name["f64"] = prog.t_float
	prog.t_f32    = add_scalar(prog, .Float, "f32",   .F32, 4)
	prog.t_bool   = add_scalar(prog, .Bool,  "bool",  .Bool, 1)
	prog.t_string = program_add_type(prog, .String, "string")
	prog.t_rune   = program_add_type(prog, .Rune, "rune")
	prog.t_rune.byte_size = 4
	prog.t_rune.byte_align = 4
	prog.t_binary = program_add_type(prog, .Binary, "binary")
	prog.t_type   = program_add_type(prog, .Type, "Type")
	prog.t_queue  = program_add_type(prog, .Queue, "MessageQueue")
	prog.t_any    = program_add_type(prog, .Interface, "Any") // satisfied by every value
}

program_name_index :: proc(prog: ^Program, name: string) -> int {
	if i, ok := prog.name_index[name]; ok do return i
	i := len(prog.names)
	append(&prog.names, name)
	prog.name_index[name] = i
	return i
}

program_destroy :: proc(prog: ^Program) {
	jit_destroy(prog)
	virtual.arena_destroy(&prog.arena)
}
