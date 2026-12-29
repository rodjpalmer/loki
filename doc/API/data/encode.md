# API — `loki:encode`

Text/binary encodings (Base64, Base64url, hex, CSV, INI) and checksums/cryptographic hashes (CRC32, FNV-1a 64, SHA-256, BLAKE2b). Built into every VM; zero extra DLLs; thread-safe. Source of truth: [`loki/encode.odin`](../../../loki/encode.odin).

```c
import "loki:encode";
```

## Binary Encodings

| Signature | Notes |
|---|---|
| `string base64_encode(binary data)` | Standard Base64 |
| `binary! base64_decode(string text)` | Returns `.Invalid` on bad input |
| `string base64_url_encode(binary data)` | URL-safe Base64 |
| `binary! base64_url_decode(string text)` | Returns `.Invalid` on bad input |
| `string hex_encode(binary data)` | Lowercase hexadecimal |
| `binary! hex_decode(string text)` | Returns `.Invalid` on odd length or non-hex digits |

## Structured Text

| Signature | Notes |
|---|---|
| `string[][]! csv_parse(string text)` | RFC 4180 CSV reader |
| `string csv_encode(string[][] rows)` | RFC 4180 CSV writer (auto-quotes commas, quotes, newlines) |
| `map[string]map[string]string ini_parse(string text)` | Parses INI sections (`""` holds top-level keys) |

## Checksums & Hashes

| Signature | Notes |
|---|---|
| `int crc32(binary data)` | IEEE CRC-32 |
| `int fnv64(binary data)` | 64-bit FNV-1a hash |
| `binary sha1(binary data)`, `string sha1_hex(binary data)` | 20-byte SHA-1 digest / lowercase hex (for legacy protocols such as RFC 6455 WebSocket handshakes) |
| `binary sha256(binary data)`, `string sha256_hex(binary data)` | 32-byte SHA-256 digest / lowercase hex |
| `binary blake2b(binary data)`, `string blake2b_hex(binary data)` | 64-byte BLAKE2b-512 digest / lowercase hex |
