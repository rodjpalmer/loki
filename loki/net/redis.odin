// loki:redis — Redis / Valkey / Dragonfly RESP2 client over loki:net (TCP/TLS).
// Supports KV, lists, pub/sub, and Redis Streams (XADD/XREAD). Zero extra DLLs.
package loki_net

import loki ".."

REDIS_MODULE :: `
// loki:redis — Redis / Valkey RESP2 client (KV, lists, pub/sub, streams, TLS).
//
//     import "loki:redis";
//     redis.Client r = try redis.connect("127.0.0.1", 6379);
//     defer r.close();
//     try r.set("player:1:hp", "100");
//     print(try r.get("player:1:hp"));

import "net";

enum ReplyKind { Simple, Bulk, Int, Array, Null }

struct Reply {
    ReplyKind kind;
    string str;
    binary data;
    int num;
    Reply[] items;

    bool is_null() { return kind == .Null; }
}

struct PubSubMessage {
    string channel;
    string payload;
}

struct StreamEntry {
    string id;
    map[string]string fields;
}

struct __RespBuf {
    net.Connection conn;
    binary buf;

    void! fill() {
        binary chunk = try conn.read(16384);
        if (chunk.len == 0) return error(.Closed, "Redis connection closed");
        buf = buf + chunk;
    }

    binary! read_exact(int n) {
        while (buf.len < n) try fill();
        binary out = buf[0:n];
        buf = buf[n:];
        return out;
    }

    string! read_line() {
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

    Reply! read_reply() {
        string line = try read_line();
        if (line.len == 0) return error(.Invalid, "empty RESP reply");
        int prefix = line[0];
        string body = line[1:];
        switch (prefix) {
            case 43: // '+' Simple String
                return Reply{ .kind = .Simple, .str = body, .data = binary(body) };
            case 45: // '-' Error
                return error(.Failed, format("Redis error: {}", body));
            case 58: // ':' Integer
                int n = try parse_int(body);
                return Reply{ .kind = .Int, .num = n, .str = body };
            case 36: // '$' Bulk String
                int blen = try parse_int(body);
                if (blen < 0) return Reply{ .kind = .Null };
                binary raw = blen > 0 ? try read_exact(blen) : binary("");
                try read_exact(2); // CRLF
                return Reply{ .kind = .Bulk, .str = decode_utf8(raw), .data = raw };
            case 42: // '*' Array
                int count = try parse_int(body);
                if (count < 0) return Reply{ .kind = .Null };
                Reply[] arr;
                for (int i : 0..count) {
                    arr.push(try read_reply());
                }
                return Reply{ .kind = .Array, .items = arr };
            default:
                return error(.Invalid, format("unexpected RESP prefix in '{}'", line));
        }
    }
}

binary __encode_cmd(string[] args) {
    string out = format("*{}\r\n", args.len);
    for (string a : args) {
        out += format("${}\r\n{}\r\n", a.len, a);
    }
    return binary(out);
}

struct Client {
    net.Connection conn;
    __RespBuf br;
    bool closed;

    Reply! cmd(string[] args) {
        if (closed) return error(.Closed, "Redis client is closed");
        try conn.write(__encode_cmd(args));
        return try br.read_reply();
    }

    string! ping(string msg = "") {
        Reply r = msg.len > 0 ? try cmd(["PING", msg]) : try cmd(["PING"]);
        return r.str;
    }

    string! get(string key) {
        Reply r = try cmd(["GET", key]);
        if (r.is_null()) return error(.NotFound, format("Redis key '{}' not found", key));
        return r.str;
    }

    string! get_or(string key, string fallback = "") {
        Reply r = try cmd(["GET", key]);
        return r.is_null() ? fallback : r.str;
    }

    void! set(string key, string val, int ex_sec = 0) {
        if (ex_sec > 0) {
            try cmd(["SET", key, val, "EX", string(ex_sec)]);
        } else {
            try cmd(["SET", key, val]);
        }
    }

    int! del(string key) {
        Reply r = try cmd(["DEL", key]);
        return r.num;
    }

    int! incr(string key) {
        Reply r = try cmd(["INCR", key]);
        return r.num;
    }

    int! incr_by(string key, int delta) {
        Reply r = try cmd(["INCRBY", key, string(delta)]);
        return r.num;
    }

    bool! expire(string key, int seconds) {
        Reply r = try cmd(["EXPIRE", key, string(seconds)]);
        return r.num != 0;
    }

    // Lists (job queues)
    int! lpush(string key, string val) { return (try cmd(["LPUSH", key, val])).num; }
    int! rpush(string key, string val) { return (try cmd(["RPUSH", key, val])).num; }
    int! llen(string key)              { return (try cmd(["LLEN", key])).num; }

    string! lpop(string key) {
        Reply r = try cmd(["LPOP", key]);
        if (r.is_null()) return error(.NotFound, "list is empty");
        return r.str;
    }

    string! rpop(string key) {
        Reply r = try cmd(["RPOP", key]);
        if (r.is_null()) return error(.NotFound, "list is empty");
        return r.str;
    }

    // Pub/Sub
    int! publish(string channel, string message) {
        return (try cmd(["PUBLISH", channel, message])).num;
    }

    void! subscribe(string channel) {
        try cmd(["SUBSCRIBE", channel]);
    }

    void! unsubscribe(string channel) {
        try cmd(["UNSUBSCRIBE", channel]);
    }

    PubSubMessage! next_pubsub(int timeout_ms = 0) {
        if (closed) return error(.Closed, "Redis client is closed");
        conn.timeout = timeout_ms;
        while (true) {
            Reply r = try br.read_reply();
            if (r.kind == .Array && r.items.len >= 3 && r.items[0].str == "message") {
                return PubSubMessage{ .channel = r.items[1].str, .payload = r.items[2].str };
            }
        }
    }

    // Redis Streams
    string! xadd(string stream, map[string]string fields, string id = "*") {
        string[] args = ["XADD", stream, id];
        for (string k, string v : fields) {
            args.push(k);
            args.push(v);
        }
        return (try cmd(args)).str;
    }

    StreamEntry[]! xread(string stream, string last_id = "0", int count = 10, int block_ms = 0) {
        string[] args = ["XREAD"];
        if (count > 0) { args.push("COUNT"); args.push(string(count)); }
        if (block_ms > 0) { args.push("BLOCK"); args.push(string(block_ms)); }
        args.push("STREAMS");
        args.push(stream);
        args.push(last_id);

        Reply r = try cmd(args);
        StreamEntry[] out;
        if (r.is_null() || r.kind != .Array) return out;
        for (Reply sr : r.items) {
            if (sr.kind != .Array || sr.items.len < 2) continue;
            Reply entries = sr.items[1];
            if (entries.kind != .Array) continue;
            for (Reply ent : entries.items) {
                if (ent.kind != .Array || ent.items.len < 2) continue;
                map[string]string flds;
                Reply kv = ent.items[1];
                if (kv.kind == .Array) {
                    int k = 0;
                    while (k + 1 < kv.items.len) {
                        flds[kv.items[k].str] = kv.items[k + 1].str;
                        k += 2;
                    }
                }
                out.push(StreamEntry{ .id = ent.items[0].str, .fields = flds });
            }
        }
        return out;
    }

    void close() {
        if (closed) return;
        closed = true;
        conn.close();
    }
}

Client! connect(
    string host = "127.0.0.1",
    int port = 6379,
    string password = "",
    int db = 0,
    bool tls = false,
    bool insecure = false,
    int timeout_ms = 5000
) {
    net.Connection conn = tls
        ? try net.connect_tls(host, port, insecure)
        : try net.connect(host, port);
    conn.timeout = timeout_ms;
    Client c = Client{
        .conn = conn,
        .br = __RespBuf{ .conn = conn, .buf = binary("") },
        .closed = false
    };
    if (password.len > 0) {
        c.cmd(["AUTH", password]) else (e) {
            conn.close();
            return error(e.kind, e.message);
        };
    }
    if (db > 0) {
        c.cmd(["SELECT", string(db)]) else (e) {
            conn.close();
            return error(e.kind, e.message);
        };
    }
    return c;
}
`

@(private)
register_redis :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:redis", REDIS_MODULE)
}
