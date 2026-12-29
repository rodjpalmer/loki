# API — `loki:http`

HTTP/1.1 + HTTPS client and RFC 6455 WebSocket (`ws://` / `wss://`) client built directly on [`loki:net`](net.md) (TCP + TLS 1.3). Zero extra DLLs; thread-safe. Source of truth: [`loki/net/http.odin`](../../../loki/net/http.odin).

```c
import "loki:http";

void! main() {
    http.Response res = try http.get("https://example.com");
    print(res.status, res.text());

    http.WebSocket ws = try http.ws_connect("wss://echo.example.com/ws");
    defer ws.close();
    try ws.send_text("hello");
    http.WsMessage msg = try ws.recv(5000);
    print(msg.text);
}
```

## HTTP Client

Supports `http://` and `https://`, custom headers, `Content-Length` and `Transfer-Encoding: chunked`, and automatic `301`/`302`/`303`/`307`/`308` redirects.

### Types
- `http.Url`: `string scheme`, `string host`, `int port`, `string path`, `bool tls`
- `http.Response`: `int status`, `string reason`, `map[string]string headers` (lowercased keys), `binary body`; methods `text()`, `header(string name, string fallback = "")`, `ok()` (`200..299`).

### Functions

| Signature | Notes |
|---|---|
| `Url! parse_url(string raw)` | parses `http://`, `https://`, `ws://`, `wss://` URLs |
| `Response! request(string method, string url, binary body = binary(""), map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false, int max_redirects = 5)` | full HTTP/HTTPS request |
| `Response! get(string url, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false)` | HTTP GET |
| `Response! post(string url, binary body, string content_type = "application/octet-stream", map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false)` | HTTP POST |
| `Response! post_json(string url, Any payload, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false)` | encodes `payload` with `loki:json` and sets `Content-Type: application/json` |
| `Response! put(string url, binary body, string content_type = "application/octet-stream", map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false)` | HTTP PUT |
| `Response! del(string url, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false)` | HTTP DELETE |

## WebSocket Client (`ws://` / `wss://`)

Full RFC 6455 client handshake (`Sec-WebSocket-Key` / SHA-1 `Sec-WebSocket-Accept` verification), masked client frames, fragmented message reassembly, automatic `Pong` replies to server `Ping` frames, and clean `Close` frames.

### Types
- `http.WsMessage`: `bool is_binary`, `string text`, `binary data`
- `http.WebSocket`: methods `send_text(string)`, `send_binary(binary)`, `ping(binary payload = binary(""))`, `WsMessage! recv(int timeout_ms = 0)`, `bool ready(int ms = 0)`, `void close()`.

### Functions

| Signature | Notes |
|---|---|
| `WebSocket! ws_connect(string url, map[string]string headers = {}, int timeout_ms = 10000, bool insecure = false)` | connects to `ws://` or `wss://` endpoint |
