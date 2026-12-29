# API — `loki:uuid`

RFC 9562 UUID generation, parsing, and formatting (v4 random and v7 time-ordered). Built into every VM; zero extra DLLs; thread-safe. Source of truth: [`loki/uuid.odin`](../../../loki/uuid.odin).

```c
import "loki:uuid";
```

## Functions

| Signature | Notes |
|---|---|
| `UUID v4()` | Random UUID v4 |
| `UUID v7()` | Time-ordered, sortable UUID v7 |
| `UUID nil_uuid()` | All-zero UUID (`00000000-0000-0000-0000-000000000000`) |
| `UUID! parse(string s)` | Parses canonical UUID text; returns `.Invalid` on bad syntax |
| `UUID! from_bytes(binary b)` | Builds a UUID from 16 raw bytes; returns `.Invalid` if `b.len != 16` |

## `uuid.UUID`

| Member | Notes |
|---|---|
| `binary bytes` | Raw 16-byte representation |
| `string to_string()` | Lowercase hyphenated string (`8-4-4-4-12`) |
| `int version()` | UUID version nibble (`4`, `7`, etc.) |
| `int time_ms()` | Unix timestamp in milliseconds for v7 UUIDs (`0` otherwise) |
| `bool equals(UUID other)` | Value equality on the 16 bytes |
