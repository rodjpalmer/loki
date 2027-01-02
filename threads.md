# Go-style threads and concurrency in Loki

Yes—given that Loki is implemented in Odin, this is practical. The existing implementation already uses Odin's low-level facilities:

- `core:thread` for `thread.create` and `thread.start`
- `core:sync` for `sync.Mutex` and `sync.Cond`
- `loki/spawn.odin` already implements a mutex/condition-variable-protected message queue

I would keep the three concurrency models separate rather than trying to make one mechanism do everything.

## The three options

| Option | Implementation | Best use |
|---|---|---|
| **Native threads** | Existing `spawn`: OS thread + separate VM + `MessageQueue` | CPU-heavy work, true parallelism, isolated worker state |
| **Coroutines** | Existing `std:coro`: generator-based scripts advanced by `Group.step(dt)` | Cutscenes, dialogue, timers, guards, other frame-driven logic |
| **Go-style goroutines** | New Odin scheduler + resumable tasks + Go-like channels | Blocking I/O, many concurrent tasks, Go-style concurrency |

The third option is the one that needs new runtime infrastructure.

## Implementing Go-style goroutines

### 1. Add a scheduler in Odin

A scheduler would contain something like:

- A ready queue of tasks
- A mutex and condition variable
- A configurable number of worker threads, probably based on processor count
- Task states such as `ready`, `running`, `blocked`, and `done`

Each task needs a resumable execution context. Conceptually, a worker thread would do this:

```text
task = scheduler_take_ready_task()

resume(task)
    until:
        task finishes
        task blocks on a channel
        task exhausts its instruction budget

if task is blocked:
    register it with the channel and release the worker thread
else if task is ready again:
    put it back on the scheduler's ready queue
```

The important behavior is that **a goroutine blocked on a channel must not occupy an OS thread while it waits**. When a message arrives, the channel wakes the task and the scheduler can run it again.

For CPU-bound goroutines, the scheduler also needs preemption at safe points—for example, after a bytecode instruction budget—so one long-running goroutine does not monopolize a worker thread.

### 2. Add Go-like channels

The existing `Channel` in `loki/spawn.odin` is a useful starting point, but its semantics are currently those of Loki's `MessageQueue`:

- Two duplex inboxes
- Nonblocking `send`
- Blocking `recv`
- Deep-copied messages
- `close`, `closed`, and `pending`

A Go-like channel should instead support:

- Optional buffer capacity
- Blocking `send` when the buffer is full
- Blocking `recv` when the buffer is empty
- `close`, waking all blocked receivers and senders
- Receive results that distinguish a closed channel from an ordinary value
- `select` across multiple channels

Internally, it could use two condition variables:

```text
not_empty: signaled when a value becomes available
not_full:  signaled when space becomes available
```

A send would conceptually do:

```text
lock channel

while channel is full and not closed:
    wait on not_full

append value
signal not_empty

unlock channel
```

A receive would symmetrically wait on `not_empty`.

I would implement this as a separate channel type rather than changing `MessageQueue`, because changing `MessageQueue.send` to block would alter existing Loki behavior.

For `select`, each task waiting on several channels would register a wait entry with all of them. When one channel becomes ready, it wakes the task once, and the scheduler resumes it with the selected case.

## The difficult part: VM and memory safety

The existing `spawn` implementation gives each worker its own VM and heap. Its comments deliberately rely on that isolation: reference counting remains single-threaded because objects are not reachable from two threads simultaneously.

A goroutine scheduler therefore has two design choices:

### Per-goroutine VM contexts

Each goroutine gets its own VM/heap, similar to `spawn`.

Advantages:

- Less disruption to the existing VM and GC
- No shared-heap data races
- Values crossing channels can still be deep-copied

Disadvantages:

- More memory and initialization cost
- Not exactly Go's shared-heap memory model

### Shared VM/heap with scheduler-local stacks

Each goroutine gets its own instruction pointer, stack, and frames, but all goroutines share the heap.

This is closer to Go, but requires:

- Thread-safe garbage collection or reference counting
- Careful saving and restoring of VM thread-local state
- Safe points in bytecode and JIT execution
- Synchronization for objects shared between goroutines

So the hard part is not creating native threads—it is making the VM safe to switch between many scheduled tasks.

## A practical implementation path

1. **Generalize the existing channel implementation** to support buffering, blocking send/receive, and close semantics.
2. **Add a scheduler with per-goroutine VM contexts** first. This is the safest incremental implementation.
3. Add channel waits and `select`, ensuring blocked tasks release their worker thread.
4. Add instruction-budget preemption for CPU-bound tasks.
5. Consider a shared-heap VM later if Go-style shared memory is required.

That would give Loki all three models explicitly:

- **`spawn`** for native threads and isolated parallel workers
- **`go` + channels** for Go-style scheduled concurrency
- **`std:coro`** for cooperative, frame-driven scripts

The quickest version could simply use a thread per goroutine, but a real scheduler is what would make it behave and scale like Go rather than merely resemble it.
