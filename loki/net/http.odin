// loki:http — HTTP/1.1 + HTTPS client and RFC 6455 WebSocket (ws:// / wss://)
// client built directly on loki:net (TCP + TLS 1.3), loki:encode, and loki:json.
// Zero extra DLLs; thread-safe.
package loki_net

import loki ".."

HTTP_MODULE :: `
// loki:http — HTTP/1.1 + HTTPS and WebSocket (ws:// / wss://) client.
//
//     import "loki:http";
//     http.Response res = try http.get("https://example.com");
//     print(res.status, res.text());
//
//     http.WebSocket ws = try http.ws_connect("ws://127.0.0.1:8080/stream");
//     defer ws.close();
//     try ws.send_text("hello");
//     http.WsMessage msg = try ws.recv();

import "net";
import "encode";
import "json";

class Url {
    string scheme;    // "http", "https", "ws", "wss"
    string host;
    int port;
    string path;      // always starts with "/", includes "?query" if present
    bool tls;
}

class Response {
    int status;
    string reason;
    map[string]string headers;   // keys stored lowercased
    binary body;

    string text() { return decode_utf8(body); }
    string header(string name, string fallback = "") {
        return headers.get(lower(name), fallback);
    }
    bool ok() { return status >= 200 && status < 300; }
}

class WsMessage {
    bool is_binary;
    string text;
    binary data;
}

class __BufReader {
    net.Connection conn;
    binary buf;

    void! fill() {
        binary chunk = try conn.read(16384);
        if (chunk.len == 0) return error(.End, "unexpected end of stream");
        buf = buf + chunk;
    }

    binary! read_exact(int n) {
        while (buf.len < n) {
            try fill();
        }
        binary out = buf[0:n];
        buf = buf[n:];
        return out;
    }

    string! read_line_crlf() {
        while (true) {
            for (int i : 0..buf.len) {
                if (buf[i] == 10) {
                    int end = i;
                    if (end > 0 && buf[end - 1] == 13) end--;
                    binary line = buf[0:end];
                    buf = buf[i + 1:];
                    return decode_utf8(line);
                }
            }
            try fill();
        }
    }

    binary! read_all_remaining() {
        binary out = buf;
        buf = binary("");
        while (true) {
            binary chunk = try conn.read(16384);
            if (chunk.len == 0) break;
            out = out + chunk;
        }
        return out;
    }
}

Url! parse_url(string raw) {
    int sep = str_find(raw, "://");
    if (sep <= 0) return error(.Invalid, format("invalid URL (missing scheme): '{}'", raw));
    string scheme = lower(raw[0:sep]);
    int def_port = 0;
    bool use_tls = false;
    switch (scheme) {
        case "http":  def_port = 80;  use_tls = false;
        case "https": def_port = 443; use_tls = true;
        case "ws":    def_port = 80;  use_tls = false;
        case "wss":   def_port = 443; use_tls = true;
        default: return error(.Invalid, format("unsupported URL scheme '{}'", scheme));
    }

    string rest = raw[sep + 3:];
    int slash = str_find(rest, "/");
    int qmark = str_find(rest, "?");
    int path_at = -1;
    if (slash >= 0 && (qmark < 0 || slash < qmark)) path_at = slash;
    else if (qmark >= 0) path_at = qmark;

    string authority = path_at >= 0 ? rest[0:path_at] : rest;
    string path = "/";
    if (path_at >= 0) {
        path = rest[path_at:];
        if (path.len == 0 || path[0:1] != "/") path = "/" + path;
    }
    if (authority.len == 0) return error(.Invalid, format("invalid URL (empty host): '{}'", raw));

    string host = authority;
    int port = def_port;
    // Handle IPv6 [::1]:8080 or host:port
    if (authority[0:1] == "[") {
        int rb = str_find(authority, "]");
        if (rb < 0) return error(.Invalid, format("invalid IPv6 host in '{}'", raw));
        host = authority[1:rb];
        if (rb + 1 < authority.len && authority[rb + 1:rb + 2] == ":") {
            port = try parse_int(authority[rb + 2:]);
        }
    } else {
        int colon = str_find(authority, ":");
        if (colon >= 0) {
            host = authority[0:colon];
            port = try parse_int(authority[colon + 1:]);
        }
    }
    if (port < 1 || port > 65535) return error(.Invalid, format("invalid port {} in '{}'", port, raw));
    return Url{ .scheme = scheme, .host = host, .port = port, .path = path, .tls = use_tls };
}

string __trim(string s) {
    int a = 0;
    int b = s.len;
    while (a < b && (s[a] == 32 || s[a] == 9 || s[a] == 13 || s[a] == 10)) a++;
    while (b > a && (s[b - 1] == 32 || s[b - 1] == 9 || s[b - 1] == 13 || s[b - 1] == 10)) b--;
    return s[a:b];
}

int! __parse_hex(string s) {
    string t = __trim(s);
    int semi = str_find(t, ";");
    if (semi >= 0) t = __trim(t[0:semi]);
    if (t.len == 0) return error(.Invalid, "empty hex chunk size");
    int val = 0;
    for (int i : 0..t.len) {
        int ch = t[i];
        int d = -1;
        if (ch >= 48 && ch <= 57) d = ch - 48;
        else if (ch >= 65 && ch <= 70) d = 10 + (ch - 65);
        else if (ch >= 97 && ch <= 102) d = 10 + (ch - 97);
        if (d < 0) return error(.Invalid, format("invalid hex chunk size '{}'", t));
        val = val * 16 + d;
    }
    return val;
}

string __host_header(Url u) {
    bool is_def = (!u.tls && u.port == 80) || (u.tls && u.port == 443);
    if (is_def) return u.host;
    return format("{}:{}", u.host, u.port);
}

Response! request(
    string method,
    string url,
    binary body = binary(""),
    map[string]string headers = {},
    int timeout_ms = 15000,
    bool insecure = false,
    int max_redirects = 5
) {
    string cur_url = url;
    string cur_method = upper(method);
    binary cur_body = body;

    for (int redir : 0..(max_redirects + 1)) {
        Url u = try parse_url(cur_url);
        net.Connection conn = u.tls
            ? try net.connect_tls(u.host, u.port, insecure)
            : try net.connect(u.host, u.port);
        defer conn.close();
        conn.timeout = timeout_ms;

        bool has_host = false;
        bool has_ua = false;
        bool has_conn = false;
        bool has_cl = false;
        string hdr_block = "";
        for (string k, string v : headers) {
            string lk = lower(k);
            if (lk == "host") has_host = true;
            if (lk == "user-agent") has_ua = true;
            if (lk == "connection") has_conn = true;
            if (lk == "content-length") has_cl = true;
            hdr_block += format("{}: {}\r\n", k, v);
        }

        string req = format("{} {} HTTP/1.1\r\n", cur_method, u.path);
        if (!has_host) req += format("Host: {}\r\n", __host_header(u));
        if (!has_ua) req += "User-Agent: loki-http/1.0\r\n";
        if (!has_conn) req += "Connection: close\r\n";
        if (!has_cl && (cur_body.len > 0 || cur_method == "POST" || cur_method == "PUT" || cur_method == "PATCH")) {
            req += format("Content-Length: {}\r\n", cur_body.len);
        }
        req += hdr_block + "\r\n";

        try conn.write(binary(req));
        if (cur_body.len > 0) try conn.write(cur_body);

        __BufReader br = __BufReader{ .conn = conn, .buf = binary("") };
        string status_line = try br.read_line_crlf();
        int sp1 = str_find(status_line, " ");
        if (sp1 < 0) return error(.Invalid, format("malformed HTTP status line '{}'", status_line));
        string after1 = __trim(status_line[sp1 + 1:]);
        int sp2 = str_find(after1, " ");
        string code_s = sp2 >= 0 ? after1[0:sp2] : after1;
        string reason = sp2 >= 0 ? __trim(after1[sp2 + 1:]) : "";
        int status = try parse_int(code_s);

        map[string]string resp_headers;
        while (true) {
            string line = try br.read_line_crlf();
            if (line.len == 0) break;
            int col = str_find(line, ":");
            if (col > 0) {
                string hk = lower(__trim(line[0:col]));
                string hv = __trim(line[col + 1:]);
                resp_headers[hk] = hv;
            }
        }

        binary resp_body = binary("");
        if (cur_method != "HEAD" && status != 204 && status != 304) {
            string te = lower(resp_headers.get("transfer-encoding", ""));
            if (str_find(te, "chunked") >= 0) {
                while (true) {
                    string size_line = try br.read_line_crlf();
                    int csz = try __parse_hex(size_line);
                    if (csz == 0) {
                        // Drain optional trailer headers until blank line
                        while (true) {
                            string tr = br.read_line_crlf() catch "";
                            if (tr.len == 0) break;
                        }
                        break;
                    }
                    binary part = try br.read_exact(csz);
                    resp_body = resp_body + part;
                    try br.read_exact(2); // trailing CRLF
                }
            } else if (resp_headers.has("content-length")) {
                int cl = try parse_int(resp_headers["content-length"]);
                if (cl > 0) resp_body = try br.read_exact(cl);
            } else {
                resp_body = try br.read_all_remaining();
            }
        }

        // Follow redirects if Location header is present
        if ((status == 301 || status == 302 || status == 303 || status == 307 || status == 308) && resp_headers.has("location") && redir < max_redirects) {
            string loc = resp_headers["location"];
            if (str_find(loc, "://") >= 0) {
                cur_url = loc;
            } else if (loc.len > 0 && loc[0:1] == "/") {
                cur_url = format("{}://{}{}", u.scheme, __host_header(u), loc);
            } else {
                cur_url = format("{}://{}/{}", u.scheme, __host_header(u), loc);
            }
            if (status == 303 || ((status == 301 || status == 302) && cur_method == "POST")) {
                cur_method = "GET";
                cur_body = binary("");
            }
            continue;
        }

        return Response{
            .status = status, .reason = reason,
            .headers = resp_headers, .body = resp_body
        };
    }
    return error(.Failed, "too many redirects");
}

Response! get(string url, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false) {
    return request("GET", url, binary(""), headers, timeout_ms, insecure);
}

Response! post(string url, binary body, string content_type = "application/octet-stream", map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false) {
    map[string]string h;
    for (string k, string v : headers) h[k] = v;
    if (!h.has("Content-Type") && !h.has("content-type")) h["Content-Type"] = content_type;
    return request("POST", url, body, h, timeout_ms, insecure);
}

Response! post_json(string url, Any payload, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false) {
    return post(url, binary(json.encode(payload)), "application/json", headers, timeout_ms, insecure);
}

Response! put(string url, binary body, string content_type = "application/octet-stream", map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false) {
    map[string]string h;
    for (string k, string v : headers) h[k] = v;
    if (!h.has("Content-Type") && !h.has("content-type")) h["Content-Type"] = content_type;
    return request("PUT", url, body, h, timeout_ms, insecure);
}

Response! del(string url, map[string]string headers = {}, int timeout_ms = 15000, bool insecure = false) {
    return request("DELETE", url, binary(""), headers, timeout_ms, insecure);
}

// --- RFC 6455 WebSocket client (ws:// and wss://) ----------------------------

const string __WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

binary __ws_encode_frame(int opcode, binary payload) {
    int n = payload.len;
    int[] hdr;
    hdr.push(0x80 | (opcode & 0x0F)); // FIN = 1
    if (n < 126) {
        hdr.push(0x80 | n);           // MASK = 1 (required for clients)
    } else if (n < 65536) {
        hdr.push(0x80 | 126);
        hdr.push((n >> 8) & 0xFF);
        hdr.push(n & 0xFF);
    } else {
        hdr.push(0x80 | 127);
        hdr.push(0); hdr.push(0); hdr.push(0); hdr.push(0);
        hdr.push((n >> 24) & 0xFF);
        hdr.push((n >> 16) & 0xFF);
        hdr.push((n >> 8) & 0xFF);
        hdr.push(n & 0xFF);
    }
    int m0 = rand_int(0, 255);
    int m1 = rand_int(0, 255);
    int m2 = rand_int(0, 255);
    int m3 = rand_int(0, 255);
    hdr.push(m0); hdr.push(m1); hdr.push(m2); hdr.push(m3);
    int[] mask = [m0, m1, m2, m3];
    for (int i : 0..n) {
        hdr.push(payload[i] ^ mask[i & 3]);
    }
    return binary(hdr);
}

class WebSocket {
    net.Connection conn;
    __BufReader br;
    bool closed;

    bool ready(int ms = 0) {
        if (br.buf.len > 0) return true;
        return conn.ready(ms);
    }

    void! send_text(string text) {
        if (closed) return error(.Closed, "websocket is closed");
        try conn.write(__ws_encode_frame(1, binary(text)));
    }

    void! send_binary(binary data) {
        if (closed) return error(.Closed, "websocket is closed");
        try conn.write(__ws_encode_frame(2, data));
    }

    void! ping(binary payload = binary("")) {
        if (closed) return error(.Closed, "websocket is closed");
        try conn.write(__ws_encode_frame(9, payload));
    }

    WsMessage! recv(int timeout_ms = 0) {
        if (closed) return error(.Closed, "websocket is closed");
        conn.timeout = timeout_ms;
        binary acc = binary("");
        int msg_opcode = 0;

        while (true) {
            binary h2 = try br.read_exact(2);
            int b0 = h2[0];
            int b1 = h2[1];
            bool fin = (b0 & 0x80) != 0;
            int opcode = b0 & 0x0F;
            bool masked = (b1 & 0x80) != 0;
            int plen = b1 & 0x7F;
            if (plen == 126) {
                binary ext = try br.read_exact(2);
                plen = (ext[0] << 8) | ext[1];
            } else if (plen == 127) {
                binary ext = try br.read_exact(8);
                plen = (ext[4] << 24) | (ext[5] << 16) | (ext[6] << 8) | ext[7];
            }
            binary mask_key = masked ? try br.read_exact(4) : binary("");
            binary payload = plen > 0 ? try br.read_exact(plen) : binary("");
            if (masked && plen > 0) {
                int[] unmasked;
                for (int i : 0..plen) {
                    unmasked.push(payload[i] ^ mask_key[i & 3]);
                }
                payload = binary(unmasked);
            }

            if (opcode == 8) { // Close
                closed = true;
                conn.write(__ws_encode_frame(8, binary(""))) catch (e) {};
                conn.close();
                return error(.Closed, "websocket closed by peer");
            }
            if (opcode == 9) { // Ping -> auto Pong
                try conn.write(__ws_encode_frame(10, payload));
                continue;
            }
            if (opcode == 10) { // Pong -> ignore
                continue;
            }
            if (opcode == 1 || opcode == 2) {
                msg_opcode = opcode;
                acc = payload;
            } else if (opcode == 0) {
                acc = acc + payload;
            }
            if (fin && (msg_opcode == 1 || msg_opcode == 2)) {
                bool is_bin = msg_opcode == 2;
                return WsMessage{
                    .is_binary = is_bin,
                    .text = is_bin ? "" : decode_utf8(acc),
                    .data = acc
                };
            }
        }
    }

    void close() {
        if (closed) return;
        closed = true;
        conn.write(__ws_encode_frame(8, binary(""))) catch (e) {};
        conn.close();
    }
}

WebSocket! ws_connect(string url, map[string]string headers = {}, int timeout_ms = 10000, bool insecure = false) {
    Url u = try parse_url(url);
    net.Connection conn = u.tls
        ? try net.connect_tls(u.host, u.port, insecure)
        : try net.connect(u.host, u.port);
    conn.timeout = timeout_ms;

    int[] kbytes;
    for (int i : 0..16) kbytes.push(rand_int(0, 255));
    string ws_key = encode.base64_encode(binary(kbytes));
    string expected_accept = encode.base64_encode(encode.sha1(binary(ws_key + __WS_GUID)));

    string req = format("GET {} HTTP/1.1\r\n", u.path)
               + format("Host: {}\r\n", __host_header(u))
               + "Upgrade: websocket\r\n"
               + "Connection: Upgrade\r\n"
               + format("Sec-WebSocket-Key: {}\r\n", ws_key)
               + "Sec-WebSocket-Version: 13\r\n";
    for (string k, string v : headers) {
        req += format("{}: {}\r\n", k, v);
    }
    req += "\r\n";

    conn.write(binary(req)) catch (e) {
        conn.close();
        return error(e.kind, e.message);
    };

    __BufReader br = __BufReader{ .conn = conn, .buf = binary("") };
    string status_line = br.read_line_crlf() catch (e) {
        conn.close();
        return error(e.kind, e.message);
    };
    if (str_find(status_line, "101") < 0) {
        conn.close();
        return error(.Failed, format("websocket handshake failed: '{}'", status_line));
    }

    string got_accept = "";
    while (true) {
        string line = br.read_line_crlf() catch (e) {
            conn.close();
            return error(e.kind, e.message);
        };
        if (line.len == 0) break;
        int col = str_find(line, ":");
        if (col > 0 && lower(__trim(line[0:col])) == "sec-websocket-accept") {
            got_accept = __trim(line[col + 1:]);
        }
    }
    if (got_accept != expected_accept) {
        conn.close();
        return error(.Invalid, "websocket handshake: invalid Sec-WebSocket-Accept");
    }

    return WebSocket{ .conn = conn, .br = br, .closed = false };
}
`

@(private)
register_http :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:http", HTTP_MODULE)
}
