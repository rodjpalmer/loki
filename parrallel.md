# Parallel vector/matrix optimization in Loki

**Best approach: a hybrid.** Use automatic compile-time optimization for known vector/matrix types, but provide an explicit way to request GPU or NPU execution when that is useful.

A single keyword is not sufficient because some decisions can be made during compilation, while others must be made at runtime.

## What the compiler can optimize automatically

For known types such as `Vec2`, `Vec3`, and `Mat4`, the compiler knows:

- The exact size and layout
- Which fields or elements are involved
- Which operation is being performed
- Whether the operation is small enough to inline

It can therefore automatically lower operations such as `Mat4.mul` into:

- SIMD instructions
- Unrolled native code
- A specialized JIT kernel
- A native library call

For these cases, requiring users to write a keyword every time would be unnecessary. The compiler can recognize the type and operation and select an appropriate CPU implementation automatically.

In the current code, `Mat4.mul` is a scalar nested-loop implementation, so this would be new compiler/JIT work rather than an existing optimization.

## What needs runtime or explicit selection

Hardware selection cannot always be made during compilation:

- Does the machine have a usable GPU or NPU?
- Is the matrix large enough to justify accelerator overhead?
- Is the data already in GPU memory?
- Does the operation have a supported GPU/NPU implementation?
- Does the NPU require a compiled model or quantized representation?

GPUs and NPUs also need more than a type check. They generally require buffers, kernels or compiled graphs, submission, and synchronization. A small `Mat4` operation sent to a GPU may be slower than executing it directly on the CPU.

Therefore, I would not use only automatic type detection. I would also provide an explicit escape hatch, conceptually something like:

```loki
c = a.mul(b);             // automatic CPU/SIMD optimization where possible
gpu_c = gpu.mul(a, b);    // explicitly request GPU execution
```

The second form is a proposed API, not current Loki syntax. An attribute such as `@gpu` or `@npu` could serve a similar purpose.

## Recommended design

1. **Automatic CPU/SIMD lowering** for recognized fixed-size vector and matrix operations.
2. **A runtime backend dispatcher** that considers hardware capabilities, dimensions, precision, and data location.
3. **Explicit GPU/NPU APIs or attributes** when the user wants a particular accelerator.
4. **A correct CPU fallback** whenever acceleration is unavailable or unsuitable.
5. **Keep `spawn` separate**: it represents OS-thread workers and message passing, not SIMD or GPU matrix execution.

## Why not rely only on automatic detection?

A type does not tell the compiler everything needed to choose a backend:

- It does not describe the runtime hardware available.
- It does not describe dynamic matrix dimensions or data location.
- A small matrix operation may be slower on a GPU than on the CPU.
- An NPU may require a compiled model or supported operator graph rather than an arbitrary matrix function.

## Bottom line

Let the compiler handle known vector/matrix cases under the hood, but use an explicit keyword, attribute, or API when selecting GPU or NPU execution. A keyword alone cannot replace runtime hardware and workload decisions.

For the numerical hardware investigation, the practical division is:

- **CPU/SIMD:** general numerical kernels and small matrices
- **APU iGPU:** large GPGPU matrix and data-parallel workloads
- **NPU:** supported AI inference and tensor workloads through an AI runtime
