package loki

import "core:compress/deflate"
import "core:compress/lz4"

// ---------------------------------------------------------------------------
// loki:compress - LZ4, zlib, and gzip compression/decompression
// ---------------------------------------------------------------------------

COMPRESS_MODULE :: `
// loki:compress - fast binary compression and decompression (LZ4, zlib, gzip).
//
//     import "loki:compress";
//     binary packed = try compress.lz4_compress(binary("hello world hello world"));
//     binary raw    = try compress.lz4_decompress(packed);
//     binary gz     = try compress.gzip_compress(binary("save game data"));
//     binary back   = try compress.gzip_decompress(gz);

extern binary! lz4_compress(binary data);
extern binary! lz4_decompress(binary data);
extern binary! zlib_compress(binary data);
extern binary! zlib_decompress(binary data);
extern binary! gzip_compress(binary data);
extern binary! gzip_decompress(binary data);
`

@(private)
register_compress :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:compress", COMPRESS_MODULE)

	vm_bind(vm, "compress.lz4_compress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		lz := new(lz4.LZ4, context.temp_allocator)
		bound := lz4.compress_frame_bound(len(src))
		dst := make([]u8, bound, context.temp_allocator)
		written, err := lz4.compress_frame_to_slice(lz, dst, src)
		if err != nil do return vm_fail(vm, .Failed, "lz4_compress failed: %v", err)
		return vm_binary(vm, dst[:written])
	})
	vm_bind(vm, "compress.lz4_decompress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		out := make([dynamic]u8, context.temp_allocator)
		if err := lz4.decompress_frame(&out, src); err != nil {
			return vm_fail(vm, .Invalid, "lz4_decompress failed: %v", err)
		}
		return vm_binary(vm, out[:])
	})

	vm_bind(vm, "compress.zlib_compress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		out := make([dynamic]u8, context.temp_allocator)
		if err := deflate.compress_zlib(&out, src, allocator = context.temp_allocator); err != nil {
			return vm_fail(vm, .Failed, "zlib_compress failed: %v", err)
		}
		return vm_binary(vm, out[:])
	})
	vm_bind(vm, "compress.zlib_decompress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		out := make([dynamic]u8, context.temp_allocator)
		if err := deflate.decompress_zlib(&out, src, allocator = context.temp_allocator); err != nil {
			return vm_fail(vm, .Invalid, "zlib_decompress failed: %v", err)
		}
		return vm_binary(vm, out[:])
	})

	vm_bind(vm, "compress.gzip_compress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		out := make([dynamic]u8, context.temp_allocator)
		if err := deflate.compress_gzip(&out, src, allocator = context.temp_allocator); err != nil {
			return vm_fail(vm, .Failed, "gzip_compress failed: %v", err)
		}
		return vm_binary(vm, out[:])
	})
	vm_bind(vm, "compress.gzip_decompress", proc(vm: ^VM, a: []Value) -> Value {
		src := as_bytes(a[0])
		out := make([dynamic]u8, context.temp_allocator)
		if err := deflate.decompress_gzip(&out, src, allocator = context.temp_allocator); err != nil {
			return vm_fail(vm, .Invalid, "gzip_decompress failed: %v", err)
		}
		return vm_binary(vm, out[:])
	})
}
