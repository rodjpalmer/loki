// loki:nats — NATS Core pub/sub and request-reply client over loki:net (TCP/TLS).
// Zero extra DLLs; thread-safe.
package loki_net

import loki ".."

NATS_MODULE :: `
// loki:nats — NATS messaging client (pub/sub, queue groups, request-reply, TLS).
//
//     import "loki:nats";
//     nats.Client c = try nats.connect("127.0.0.1", 4222);
//     defer c.close();
//     int sid = try c.subscribe("events.>");
//     try c.publish_text("events.login", "player42");
//     nats.Message m = try c.next_message(2000);
//     print(m.subject, m.text());

import "net";
import "json";
import "uuid";

struct Message {
    string subject;
    int sid;
    string reply;
    binary data;

    string text() { return decode_utf8(data); }
}

struct __NatsBuf {
    net.Connection conn;
    binary buf;

    void! fill() {
        binary chunk = try conn.read(16384);
        if (chunk.len == 0) return error(.Closed, "NATS connection closed");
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
}

string[] __split_spaces(string s) {
    string[] out;
    int i = 0;
    while (i < s.len) {
        while (i < s.len && (s[i] == 32 || s[i] == 9)) i++;
        if (i >= s.len) break;
        int start = i;
        while (i < s.len && s[i] != 32 && s[i] != 9) i++;
        out.push(s[start:i]);
    }
    return out;
}

struct Client {
    net.Connection conn;
    __NatsBuf br;
    string server_info;
    int next_sid;
    bool closed;
    Message[] pending;

    bool ready(int ms = 0) {
        if (pending.len > 0 || br.buf.len > 0) return true;
        return conn.ready(ms);
    }

    void! publish(string subject, binary payload, string reply = "") {
        if (closed) return error(.Closed, "NATS client is closed");
        string hdr = reply.len > 0
            ? format("PUB {} {} {}\r\n", subject, reply, payload.len)
            : format("PUB {} {}\r\n", subject, payload.len);
        try conn.write(binary(hdr) + payload + binary("\r\n"));
    }

    void! publish_text(string subject, string text, string reply = "") {
        try publish(subject, binary(text), reply);
    }

    int! subscribe(string subject, string queue_group = "") {
        if (closed) return error(.Closed, "NATS client is closed");
        int sid = next_sid;
        next_sid++;
        string cmd = queue_group.len > 0
            ? format("SUB {} {} {}\r\n", subject, queue_group, sid)
            : format("SUB {} {}\r\n", subject, sid);
        try conn.write(binary(cmd));
        return sid;
    }

    void! unsubscribe(int sid, int max_msgs = 0) {
        if (closed) return error(.Closed, "NATS client is closed");
        string cmd = max_msgs > 0
            ? format("UNSUB {} {}\r\n", sid, max_msgs)
            : format("UNSUB {}\r\n", sid);
        try conn.write(binary(cmd));
    }

    Message! __read_msg(string line, bool has_headers) {
        string[] parts = __split_spaces(line);
        // MSG <subject> <sid> [reply-to] <#bytes>
        // HMSG <subject> <sid> [reply-to] <#header-bytes> <#total-bytes>
        if (has_headers) {
            if (parts.len < 5) return error(.Invalid, format("malformed NATS HMSG '{}'", line));
            string subj = parts[1];
            int sid = try parse_int(parts[2]);
            string reply = parts.len >= 6 ? parts[3] : "";
            int hdr_len = try parse_int(parts[parts.len - 2]);
            int tot_len = try parse_int(parts[parts.len - 1]);
            binary raw = try br.read_exact(tot_len);
            try br.read_exact(2); // CRLF
            binary payload = hdr_len <= raw.len ? raw[hdr_len:] : binary("");
            return Message{ .subject = subj, .sid = sid, .reply = reply, .data = payload };
        }
        if (parts.len < 4) return error(.Invalid, format("malformed NATS MSG '{}'", line));
        string subj = parts[1];
        int sid = try parse_int(parts[2]);
        string reply = parts.len >= 5 ? parts[3] : "";
        int nbytes = try parse_int(parts[parts.len - 1]);
        binary payload = nbytes > 0 ? try br.read_exact(nbytes) : binary("");
        try br.read_exact(2); // CRLF
        return Message{ .subject = subj, .sid = sid, .reply = reply, .data = payload };
    }

    void! flush(int timeout_ms = 5000) {
        if (closed) return error(.Closed, "NATS client is closed");
        conn.timeout = timeout_ms;
        try conn.write(binary("PING\r\n"));
        while (true) {
            string line = try br.read_line();
            string up = upper(line);
            if (up == "PONG") return;
            if (up == "PING") {
                try conn.write(binary("PONG\r\n"));
            } else if (up == "+OK" || (up.len >= 4 && up[0:4] == "INFO")) {
                continue;
            } else if (up.len >= 4 && up[0:4] == "-ERR") {
                return error(.Failed, format("NATS server error: {}", line));
            } else if (up.len >= 4 && up[0:4] == "MSG ") {
                pending.push(try __read_msg(line, false));
            } else if (up.len >= 5 && up[0:5] == "HMSG ") {
                pending.push(try __read_msg(line, true));
            }
        }
    }

    Message! next_message(int timeout_ms = 0) {
        if (pending.len > 0) {
            Message m = pending[0];
            pending.remove(0);
            return m;
        }
        if (closed) return error(.Closed, "NATS client is closed");
        conn.timeout = timeout_ms;
        while (true) {
            string line = try br.read_line();
            string up = upper(line);
            if (up == "PING") {
                try conn.write(binary("PONG\r\n"));
            } else if (up == "PONG" || up == "+OK" || (up.len >= 4 && up[0:4] == "INFO")) {
                continue;
            } else if (up.len >= 4 && up[0:4] == "-ERR") {
                return error(.Failed, format("NATS server error: {}", line));
            } else if (up.len >= 4 && up[0:4] == "MSG ") {
                return try __read_msg(line, false);
            } else if (up.len >= 5 && up[0:5] == "HMSG ") {
                return try __read_msg(line, true);
            }
        }
    }

    Message! request(string subject, binary payload, int timeout_ms = 5000) {
        string inbox = "_INBOX." + uuid.v4().to_string();
        int sid = try subscribe(inbox);
        try unsubscribe(sid, 1);
        try publish(subject, payload, inbox);
        while (true) {
            Message m = try next_message(timeout_ms);
            if (m.sid == sid) return m;
            pending.push(m);
        }
    }

    void close() {
        if (closed) return;
        closed = true;
        conn.close();
    }
}

Client! connect(
    string host = "127.0.0.1",
    int port = 4222,
    string token = "",
    string user = "",
    string pass = "",
    bool tls = false,
    bool insecure = false,
    int timeout_ms = 5000
) {
    net.Connection conn = tls
        ? try net.connect_tls(host, port, insecure)
        : try net.connect(host, port);
    conn.timeout = timeout_ms;
    __NatsBuf br = __NatsBuf{ .conn = conn, .buf = binary("") };

    // NATS servers send INFO {...}\r\n immediately upon connect.
    string info_line = br.read_line() else (e) {
        conn.close();
        return error(e.kind, e.message);
    };
    string info_json = info_line.len >= 5 && upper(info_line[0:5]) == "INFO " ? info_line[5:] : info_line;

    map[string]Any cfg;
    cfg["verbose"] = false;
    cfg["pedantic"] = false;
    cfg["lang"] = "loki";
    cfg["version"] = "1.0";
    cfg["protocol"] = 1;
    if (token.len > 0) cfg["auth_token"] = token;
    if (user.len > 0) cfg["user"] = user;
    if (pass.len > 0) cfg["pass"] = pass;

    string connect_cmd = "CONNECT " + json.encode(cfg) + "\r\n";
    conn.write(binary(connect_cmd)) else (e) {
        conn.close();
        return error(e.kind, e.message);
    };

    Client c = Client{
        .conn = conn, .br = br, .server_info = info_json,
        .next_sid = 1, .closed = false
    };
    c.flush(timeout_ms) else (e) {
        conn.close();
        return error(e.kind, e.message);
    };
    return c;
}
`

@(private)
register_nats :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:nats", NATS_MODULE)
}
