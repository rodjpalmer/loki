# API — `loki:compress`

Fast binary compression and decompression using LZ4, zlib, and gzip (`core:compress/lz4`, `core:compress/deflate`). Built into every VM; zero extra DLLs; thread-safe. Source of truth: [`loki/compress.odin`](../../../loki/compress.odin).

```c
import "loki:compress";
```

## Functions

| Signature | Notes |
|---|---|
| `binary! lz4_compress(binary data)` | Compresses into an LZ4 frame |
| `binary! lz4_decompress(binary data)` | Decompresses an LZ4 frame; `.Invalid` on corrupt input |
| `binary! zlib_compress(binary data)` | Compresses into zlib format |
| `binary! zlib_decompress(binary data)` | Decompresses zlib data; `.Invalid` on corrupt input |
| `binary! gzip_compress(binary data)` | Compresses into gzip format |
| `binary! gzip_decompress(binary data)` | Decompresses gzip data; `.Invalid` on corrupt input |
