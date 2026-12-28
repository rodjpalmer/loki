// spawn and MessageQueue.
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:sync"
import "core:thread"
import "core:time"

//---
// As in the VM (loki/spawn.odin): a spawned function runs on a thread with its
// own heap and its own copy of the globals. Messages are copied through a buffer
// that belongs to neither side.

Loki_Channel :: struct {
	mutex:  sync.Mutex,
	cond:   sync.Cond,
	inbox:  [2][dynamic][]u8, // [s]: waiting to be received by side s
	head:   [2]int,
	refs:   [2]int, // queue values of each end, on any thread or in a message
	closed: [2]bool,
}

Loki_Queue :: struct {
	ch:   ^Loki_Channel,
	side: int,
}

@(thread_local) _loki_is_worker: bool
@(thread_local) _loki_my_queues: [dynamic]^Loki_Queue // hidden from the collector
@(thread_local) _loki_my_start: ^Loki_Start
@(thread_local) _loki_workers: [dynamic]^Loki_Start // started by this thread

_loki_queue_new :: proc(ch: ^Loki_Channel, side: int) -> ^Loki_Queue {
	q := new(Loki_Queue)
	q^ = {ch, side}
	if _loki_my_queues == nil do _loki_my_queues = make([dynamic]^Loki_Queue, runtime.heap_allocator())
	append(&_loki_my_queues, q)
	return q
}

_loki_channel_unref :: proc(ch: ^Loki_Channel, side: int) {
	sync.lock(&ch.mutex)
	ch.refs[side] -= 1
	gone := ch.refs[0] <= 0 && ch.refs[1] <= 0
	sync.cond_broadcast(&ch.cond)
	sync.unlock(&ch.mutex)
	if !gone do return
	context.allocator = runtime.heap_allocator()
	for s in 0 ..< 2 {
		for m in ch.inbox[s][ch.head[s]:] do _loki_message_drop(m)
		delete(ch.inbox[s])
	}
	free(ch)
}

// During a collection: queue values that nothing refers to are let go, so the
// other side learns that nobody is there.
_loki_drop_queues :: proc(h: ^Loki_Heap) {
	for i := 0; i < len(_loki_my_queues); {
		q := _loki_my_queues[i]
		if _loki_is_marked(h, q) {
			i += 1
			continue
		}
		unordered_remove(&_loki_my_queues, i)
		_loki_channel_unref(q.ch, q.side)
	}
}

_loki_queue_send :: proc(at: int, q: ^Loki_Queue, v: Loki_Any) -> bool {
	if q == nil do _loki_panic(at, "send() on a null MessageQueue")
	v := v
	w := _loki_encode_start()
	_loki_encode(&w, &_loki_types[LOKI_T_ANY], &v)
	delete(w.ids)
	ch := q.ch
	sync.lock(&ch.mutex)
	if ch.closed[q.side] || ch.refs[1 - q.side] <= 0 {
		sync.unlock(&ch.mutex)
		_loki_message_drop(w.buf[:])
		return false
	}
	append(&ch.inbox[1 - q.side], w.buf[:])
	sync.cond_broadcast(&ch.cond)
	sync.unlock(&ch.mutex)
	return true
}

_loki_queue_recv :: proc(at: int, q: ^Loki_Queue, block: bool) -> (v: Loki_Any) {
	if q == nil do _loki_panic(at, "recv() on a null MessageQueue")
	ch, side := q.ch, q.side
	msg: []u8
	looked := false
	sync.lock(&ch.mutex)
	for {
		in_ := &ch.inbox[side]
		if ch.head[side] < len(in_) {
			msg = in_[ch.head[side]]
			in_[ch.head[side]] = nil
			ch.head[side] += 1
			if ch.head[side] == len(in_) {
				clear(in_)
				ch.head[side] = 0
			}
			break
		}
		if !block || ch.closed[1 - side] || ch.refs[1 - side] <= 0 do break
		// The other side may itself be waiting for an end this thread lost.
		if !looked && !sync.cond_wait_with_timeout(&ch.cond, &ch.mutex, 50 * time.Millisecond) {
			looked = true
			sync.unlock(&ch.mutex)
			_loki_collect((^Loki_Heap)(context.allocator.data))
			sync.lock(&ch.mutex)
		} else if looked {
			sync.cond_wait(&ch.cond, &ch.mutex)
		}
	}
	sync.unlock(&ch.mutex)
	if msg == nil do return {}
	r := _loki_decode_start(msg)
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &v)
	_loki_decode_end(&r)
	return v
}

_loki_queue_pending :: proc(at: int, q: ^Loki_Queue) -> i64 {
	if q == nil do _loki_panic(at, "pending() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	return i64(len(q.ch.inbox[q.side]) - q.ch.head[q.side])
}

_loki_queue_close :: proc(at: int, q: ^Loki_Queue) {
	if q == nil do _loki_panic(at, "close() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	q.ch.closed[q.side] = true
	sync.cond_broadcast(&q.ch.cond)
}

_loki_queue_closed :: proc(at: int, q: ^Loki_Queue) -> bool {
	if q == nil do _loki_panic(at, "closed() on a null MessageQueue")
	sync.guard(&q.ch.mutex)
	s := q.side
	return (q.ch.closed[1 - s] || q.ch.refs[1 - s] <= 0) && q.ch.head[s] >= len(q.ch.inbox[s])
}

// --- Threads ---

Loki_Start :: struct {
	thread: ^thread.Thread,
	msg:    []u8, // globals, function, state
	ch:     ^Loki_Channel,
	fn_type: int,
	failed: bool, // stopped by a runtime error: its thread never ends
	done:   sync.Sema,
}

_loki_spawn :: proc(at: int, fn_type: int, f: $F, state: Loki_Any) -> ^Loki_Queue {
	f, state := f, state
	if f.call == nil do _loki_panic(at, "spawn of a null function")
	w := _loki_encode_start()
	for i in 0 ..< _loki_global_count {
		tid, p := _loki_global(i)
		_loki_encode(&w, &_loki_types[tid], p)
	}
	_loki_encode(&w, &_loki_types[fn_type], &f)
	_loki_encode(&w, &_loki_types[LOKI_T_ANY], &state)
	delete(w.ids)

	heap := runtime.heap_allocator()
	ch := new(Loki_Channel, heap)
	ch.inbox[0] = make([dynamic][]u8, heap)
	ch.inbox[1] = make([dynamic][]u8, heap)
	ch.refs = {1, 1}
	ws := new(Loki_Start, heap)
	ws.msg, ws.ch, ws.fn_type = w.buf[:], ch, fn_type
	{
		context.allocator = heap
		ws.thread = thread.create(_loki_worker)
	}
	if ws.thread == nil do _loki_panic(at, "spawn: could not create a thread")
	ws.thread.data = ws
	if _loki_workers == nil do _loki_workers = make([dynamic]^Loki_Start, heap)
	append(&_loki_workers, ws)
	thread.start(ws.thread)
	return _loki_queue_new(ch, 0)
}

_loki_worker :: proc(t: ^thread.Thread) {
	ws := (^Loki_Start)(t.data)
	heap := new(Loki_Heap)
	defer free(heap)
	_loki_heap_init(heap, 16 << 30, &ws)
	defer _loki_heap_destroy(heap)
	_loki_is_worker = true
	_loki_my_start = ws
	context.allocator = {_loki_heap_proc, heap}
	_loki_worker_run(ws)
	_loki_worker_end()
}

_loki_worker_run :: #force_no_inline proc(ws: ^Loki_Start) {
	r := _loki_decode_start(ws.msg)
	for i in 0 ..< _loki_global_count {
		tid, p := _loki_global(i)
		_loki_decode(&r, &_loki_types[tid], p)
	}
	f: Loki_Raw_Fn
	state: Loki_Any
	_loki_decode(&r, &_loki_types[ws.fn_type], &f)
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &state)
	_loki_decode_end(&r)
	q := _loki_queue_new(ws.ch, 1)
	(transmute(proc(env: rawptr, q: ^Loki_Queue, state: Loki_Any))f.call)(f.env, q, state)
}

_loki_worker_end :: proc() {
	_loki_join_workers()
	_loki_host_thread_stop()
	sync.post(&_loki_my_start.done)
}

// A runtime error ends only this thread's work. The thread itself stays asleep:
// its stack can't be unwound from here.
_loki_worker_stop :: proc() -> ! {
	_loki_my_start.failed = true
	_loki_worker_end()
	forever: sync.Sema
	for do sync.wait(&forever)
}

// Lets go of this thread's queues, so its workers finish, and waits for them.
_loki_join_workers :: proc() {
	for q in _loki_my_queues do _loki_channel_unref(q.ch, q.side)
	clear(&_loki_my_queues)
	for ws in _loki_workers {
		sync.wait(&ws.done)
		if !ws.failed do thread.join(ws.thread)
	}
	clear(&_loki_workers)
}

// --- Messages: a value and all it refers to, as bytes ---

Loki_Encoder :: struct {
	buf: [dynamic]u8,
	ids: map[rawptr]int, // objects written before: shared and cyclic references
	queues: int,
}

_loki_encode_start :: proc() -> (w: Loki_Encoder) {
	w.buf = make([dynamic]u8, runtime.heap_allocator())
	w.ids = make(map[rawptr]int, runtime.heap_allocator())
	return
}
_loki_put :: proc(w: ^Loki_Encoder, x: $T) {
	x := x
	append(&w.buf, ..mem.ptr_to_bytes(&x))
}
// Writes an object's number; true if its content has to follow.
_loki_put_obj :: proc(w: ^Loki_Encoder, p: rawptr) -> bool {
	id, seen := w.ids[p]
	if !seen {
		id = len(w.ids)
		w.ids[p] = id
	}
	_loki_put(w, id)
	return !seen
}

_loki_encode :: proc(w: ^Loki_Encoder, t: ^Loki_Type, p: rawptr) {
	switch t.kind {
	case .Void, .Null, .Result:
	case .Int, .Float, .Bool, .Enum, .Rune:
		append(&w.buf, ..([^]u8)(p)[:t.size])
	case .Type:
		x := (^^Loki_Type)(p)^
		_loki_put(w, x.index if x != nil else -1)
	case .String, .Binary:
		s := (^string)(p)^
		_loki_put(w, len(s))
		append(&w.buf, s)
	case .Slice:
		s := (^Loki_Raw_Slice)(p)
		if s.buf == nil {
			_loki_put(w, -1)
			return
		}
		if _loki_put_obj(w, s.buf) {
			e := _loki_type(t.elem)
			_loki_put(w, s.buf.len)
			for i in 0 ..< s.buf.len do _loki_encode(w, e, _loki_at(s.buf.data, i * e.size))
		}
		_loki_put(w, s.lo)
		_loki_put(w, s.hi)
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do _loki_encode(w, e, _loki_at(p, i * e.size))
	case .Struct, .Table:
		p := p
		if !t.is_value {
			p = (^rawptr)(p)^
			if p == nil {
				_loki_put(w, -1)
				return
			}
			if !_loki_put_obj(w, p) do return
		}
		for f in t.fields do _loki_encode(w, _loki_type(f.type), _loki_at(p, int(f.off)))
	case .Interface:
		a := (^Loki_Any)(p)
		et, ep := _loki_unbox(a)
		_loki_put(w, et.index if et != nil else -1)
		if et != nil do _loki_encode(w, et, ep)
	case .Map:
		m := (^rawptr)(p)^
		if m == nil {
			_loki_put(w, -1)
			return
		}
		if !_loki_put_obj(w, m) do return
		cur := 0
		for {
			k, v := t.ops.next(m, &cur)
			_loki_put(w, k != nil)
			if k == nil do break
			_loki_encode(w, _loki_type(t.key), k)
			_loki_encode(w, _loki_type(t.elem), v)
		}
	case .Func:
		f := (^Loki_Raw_Fn)(p)
		info := _loki_fn_info(f.call)
		_loki_put(w, info)
		if info == nil do return
		#partial switch info.env {
		case .Captures:
			if _loki_put_obj(w, f.env) {
				for c in info.caps do _loki_encode(w, _loki_type(c.type), _loki_at(f.env, int(c.off)))
			}
		case .Receiver:
			_loki_encode(w, _loki_type(info.type), &f.env)
		case .Receiver_Value:
			_loki_encode(w, _loki_type(info.type), f.env)
		}
	case .Queue:
		q := (^^Loki_Queue)(p)^
		if q == nil {
			_loki_put(w, uintptr(0))
			return
		}
		sync.lock(&q.ch.mutex)
		q.ch.refs[q.side] += 1 // the message holds this end
		sync.unlock(&q.ch.mutex)
		_loki_put(w, uintptr(q.ch))
		_loki_put(w, q.side)
	}
}

Loki_Decoder :: struct {
	buf:  []u8,
	at:   int,
	objs: [dynamic]rawptr,
	drop: bool, // only lets go of the queue ends in it
}

_loki_decode_start :: proc(msg: []u8) -> (r: Loki_Decoder) {
	r.buf = msg
	r.objs = make([dynamic]rawptr) // in this thread's heap: the collector sees them
	return
}
_loki_decode_end :: proc(r: ^Loki_Decoder) {
	delete(r.buf, runtime.heap_allocator())
	delete(r.objs)
}
_loki_get :: proc(r: ^Loki_Decoder, $T: typeid) -> (x: T) {
	mem.copy(&x, &r.buf[r.at], size_of(T))
	r.at += size_of(T)
	return
}

_loki_message_drop :: proc(msg: []u8) {
	// Rebuilt in the normal way, just to find the queue ends in it.
	heap := runtime.heap_allocator()
	arena: runtime.Arena
	context.allocator = runtime.arena_allocator(&arena)
	r := Loki_Decoder{buf = msg, objs = make([dynamic]rawptr), drop = true}
	v: Loki_Any
	_loki_decode(&r, &_loki_types[LOKI_T_ANY], &v)
	delete(msg, heap)
	runtime.arena_destroy(&arena)
}

_loki_decode :: proc(r: ^Loki_Decoder, t: ^Loki_Type, p: rawptr) {
	switch t.kind {
	case .Void, .Null, .Result:
	case .Int, .Float, .Bool, .Enum, .Rune:
		mem.copy(p, &r.buf[r.at], t.size)
		r.at += t.size
	case .Type:
		i := _loki_get(r, int)
		if i >= 0 do (^^Loki_Type)(p)^ = _loki_type(i)
	case .String, .Binary:
		n := _loki_get(r, int)
		b := make([]u8, n)
		copy(b, r.buf[r.at:])
		r.at += n
		(^string)(p)^ = string(b)
	case .Slice:
		id := _loki_get(r, int)
		s := (^Loki_Raw_Slice)(p)
		if id < 0 {
			s^ = {}
			return
		}
		if id == len(r.objs) {
			s.buf = new(runtime.Raw_Dynamic_Array)
			append(&r.objs, s.buf)
			e := _loki_type(t.elem)
			n := _loki_get(r, int)
			s.buf^ = {_loki_new(n * e.size), n, n, context.allocator}
			for i in 0 ..< n do _loki_decode(r, e, _loki_at(s.buf.data, i * e.size))
		}
		s.buf = (^runtime.Raw_Dynamic_Array)(r.objs[id])
		s.lo = _loki_get(r, int)
		s.hi = _loki_get(r, int)
	case .Fixed_Array:
		e := _loki_type(t.elem)
		for i in 0 ..< t.n do _loki_decode(r, e, _loki_at(p, i * e.size))
	case .Struct, .Table:
		p := p
		if !t.is_value {
			id := _loki_get(r, int)
			if id < 0 {
				(^rawptr)(p)^ = nil
				return
			}
			if id < len(r.objs) {
				(^rawptr)(p)^ = r.objs[id]
				return
			}
			obj := _loki_new(t.obj_size)
			append(&r.objs, obj)
			(^rawptr)(p)^ = obj
			p = obj
		}
		for f in t.fields do _loki_decode(r, _loki_type(f.type), _loki_at(p, int(f.off)))
	case .Interface:
		a := (^Loki_Any)(p)
		a^ = {}
		tid := _loki_get(r, int)
		if tid < 0 do return
		et := _loki_type(tid)
		if _loki_is_direct(et) {
			_loki_decode(r, et, &a.ptr)
		} else {
			a.ptr = _loki_new(et.size)
			_loki_decode(r, et, a.ptr)
		}
		a.tid = tid
	case .Map:
		id := _loki_get(r, int)
		if id < 0 {
			(^rawptr)(p)^ = nil
			return
		}
		if id < len(r.objs) {
			(^rawptr)(p)^ = r.objs[id]
			return
		}
		m := t.ops.make()
		append(&r.objs, m)
		(^rawptr)(p)^ = m
		kt, vt := _loki_type(t.key), _loki_type(t.elem)
		for _loki_get(r, bool) {
			k, v := _loki_new(kt.size), _loki_new(vt.size)
			_loki_decode(r, kt, k)
			_loki_decode(r, vt, v)
			t.ops.put(m, k, v)
		}
	case .Func:
		info := _loki_get(r, ^Loki_Fn)
		f := (^Loki_Raw_Fn)(p)
		f^ = {}
		if info == nil do return
		f.call = info.call
		#partial switch info.env {
		case .Captures:
			id := _loki_get(r, int)
			if id == len(r.objs) {
				append(&r.objs, _loki_new(info.size))
				for c in info.caps do _loki_decode(r, _loki_type(c.type), _loki_at(r.objs[id], int(c.off)))
			}
			f.env = r.objs[id]
		case .Receiver:
			_loki_decode(r, _loki_type(info.type), &f.env)
		case .Receiver_Value:
			f.env = _loki_new(_loki_type(info.type).size)
			_loki_decode(r, _loki_type(info.type), f.env)
		}
	case .Queue:
		(^rawptr)(p)^ = nil
		ch := (^Loki_Channel)(_loki_get(r, uintptr))
		if ch == nil do return
		side := _loki_get(r, int)
		if r.drop do _loki_channel_unref(ch, side)
		else do (^^Loki_Queue)(p)^ = _loki_queue_new(ch, side) // takes over the message's end
	}
}
