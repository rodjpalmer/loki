// loki:mqtt — MQTT 3.1.1 client (CONNECT, PUBLISH QoS 0/1, SUBSCRIBE,
// UNSUBSCRIBE, PING, DISCONNECT) over loki:net (TCP/TLS). Zero extra DLLs.
package loki_net

import loki ".."

MQTT_MODULE :: `
// loki:mqtt — MQTT 3.1.1 client (QoS 0 & 1, pub/sub, keepalive, TLS).
//
//     import "loki:mqtt";
//     mqtt.Client m = try mqtt.connect("127.0.0.1", 1883, "loki-sensor-1");
//     defer m.disconnect();
//     try m.subscribe("sensors/#", 1);
//     try m.publish_text("sensors/temp", "22.5", 1);
//     mqtt.Message msg = try m.next_message(2000);
//     print(msg.topic, msg.text());

import "net";
import "uuid";

struct Message {
    string topic;
    binary data;
    int qos;
    bool retain;

    string text() { return decode_utf8(data); }
}

struct __MqttPacket {
    int ptype;
    int flags;
    binary body;
}

struct __MqttBuf {
    net.Connection conn;
    binary buf;

    void! fill() {
        binary chunk = try conn.read(16384);
        if (chunk.len == 0) return error(.Closed, "MQTT connection closed");
        buf = buf + chunk;
    }

    int! read_byte() {
        if (buf.len == 0) try fill();
        int b = buf[0];
        buf = buf[1:];
        return b;
    }

    binary! read_exact(int n) {
        while (buf.len < n) try fill();
        binary out = buf[0:n];
        buf = buf[n:];
        return out;
    }

    __MqttPacket! read_packet() {
        int b0 = try read_byte();
        int ptype = (b0 >> 4) & 0x0F;
        int flags = b0 & 0x0F;

        int mult = 1;
        int rem = 0;
        for (int i : 0..4) {
            int enc = try read_byte();
            rem += (enc & 0x7F) * mult;
            if ((enc & 0x80) == 0) break;
            mult *= 128;
            if (i == 3) return error(.Invalid, "malformed MQTT remaining length");
        }
        binary body = rem > 0 ? try read_exact(rem) : binary("");
        return __MqttPacket{ .ptype = ptype, .flags = flags, .body = body };
    }
}

binary __u16(int v) {
    return binary([(v >> 8) & 0xFF, v & 0xFF]);
}

binary __mqtt_str(string s) {
    return __u16(s.len) + binary(s);
}

binary __mqtt_frame(int header_byte, binary body) {
    int[] hdr = [header_byte];
    int x = body.len;
    while (true) {
        int digit = x % 128;
        x = x / 128;
        if (x > 0) digit = digit | 0x80;
        hdr.push(digit);
        if (x == 0) break;
    }
    return binary(hdr) + body;
}

struct Client {
    net.Connection conn;
    __MqttBuf br;
    int next_pid;
    bool closed;
    Message[] pending;

    bool ready(int ms = 0) {
        if (pending.len > 0 || br.buf.len > 0) return true;
        return conn.ready(ms);
    }

    int __alloc_pid() {
        int id = next_pid;
        next_pid++;
        if (next_pid > 65535) next_pid = 1;
        return id;
    }

    Message! __decode_publish(__MqttPacket pkt) {
        binary b = pkt.body;
        if (b.len < 2) return error(.Invalid, "truncated MQTT PUBLISH");
        int tlen = (b[0] << 8) | b[1];
        if (2 + tlen > b.len) return error(.Invalid, "truncated MQTT PUBLISH topic");
        string topic = decode_utf8(b[2:2 + tlen]);
        int pos = 2 + tlen;
        int qos = (pkt.flags >> 1) & 0x03;
        bool retain = (pkt.flags & 0x01) != 0;
        if (qos > 0) {
            if (pos + 2 > b.len) return error(.Invalid, "truncated MQTT PUBLISH packet id");
            int pid = (b[pos] << 8) | b[pos + 1];
            pos += 2;
            if (qos == 1) {
                try conn.write(__mqtt_frame(0x40, __u16(pid))); // PUBACK
            }
        }
        binary payload = pos < b.len ? b[pos:] : binary("");
        return Message{ .topic = topic, .data = payload, .qos = qos, .retain = retain };
    }

    void! publish(string topic, binary payload, int qos = 0, bool retain = false) {
        if (closed) return error(.Closed, "MQTT client is closed");
        if (qos < 0 || qos > 1) return error(.Invalid, "MQTT publish supports qos 0 or 1");
        int h = 0x30 | ((qos & 0x03) << 1) | (retain ? 1 : 0);
        binary body = __mqtt_str(topic);
        int pid = 0;
        if (qos == 1) {
            pid = __alloc_pid();
            body = body + __u16(pid);
        }
        body = body + payload;
        try conn.write(__mqtt_frame(h, body));
        if (qos == 1) {
            while (true) {
                __MqttPacket pkt = try br.read_packet();
                if (pkt.ptype == 4) { // PUBACK
                    if (pkt.body.len >= 2 && ((pkt.body[0] << 8) | pkt.body[1]) == pid) return;
                } else if (pkt.ptype == 3) {
                    pending.push(try __decode_publish(pkt));
                }
            }
        }
    }

    void! publish_text(string topic, string text, int qos = 0, bool retain = false) {
        try publish(topic, binary(text), qos, retain);
    }

    void! subscribe(string topic, int qos = 0) {
        if (closed) return error(.Closed, "MQTT client is closed");
        int pid = __alloc_pid();
        binary body = __u16(pid) + __mqtt_str(topic) + binary([qos & 0x03]);
        try conn.write(__mqtt_frame(0x82, body));
        while (true) {
            __MqttPacket pkt = try br.read_packet();
            if (pkt.ptype == 9) { // SUBACK
                if (pkt.body.len >= 3 && ((pkt.body[0] << 8) | pkt.body[1]) == pid) {
                    if (pkt.body[2] == 0x80) return error(.Denied, format("MQTT subscribe rejected for '{}'", topic));
                    return;
                }
            } else if (pkt.ptype == 3) {
                pending.push(try __decode_publish(pkt));
            }
        }
    }

    void! unsubscribe(string topic) {
        if (closed) return error(.Closed, "MQTT client is closed");
        int pid = __alloc_pid();
        binary body = __u16(pid) + __mqtt_str(topic);
        try conn.write(__mqtt_frame(0xA2, body));
        while (true) {
            __MqttPacket pkt = try br.read_packet();
            if (pkt.ptype == 11) { // UNSUBACK
                if (pkt.body.len >= 2 && ((pkt.body[0] << 8) | pkt.body[1]) == pid) return;
            } else if (pkt.ptype == 3) {
                pending.push(try __decode_publish(pkt));
            }
        }
    }

    void! ping() {
        if (closed) return error(.Closed, "MQTT client is closed");
        try conn.write(binary([0xC0, 0x00])); // PINGREQ
        while (true) {
            __MqttPacket pkt = try br.read_packet();
            if (pkt.ptype == 13) return; // PINGRESP
            if (pkt.ptype == 3) pending.push(try __decode_publish(pkt));
        }
    }

    Message! next_message(int timeout_ms = 0) {
        if (pending.len > 0) {
            Message m = pending[0];
            pending.remove(0);
            return m;
        }
        if (closed) return error(.Closed, "MQTT client is closed");
        conn.timeout = timeout_ms;
        while (true) {
            __MqttPacket pkt = try br.read_packet();
            if (pkt.ptype == 3) return try __decode_publish(pkt);
            if (pkt.ptype == 13) continue; // PINGRESP
        }
    }

    void disconnect() {
        if (closed) return;
        closed = true;
        conn.write(binary([0xE0, 0x00])) else (e) {};
        conn.close();
    }
}

Client! connect(
    string host = "127.0.0.1",
    int port = 1883,
    string client_id = "",
    string user = "",
    string pass = "",
    int keepalive = 60,
    bool clean_session = true,
    bool tls = false,
    bool insecure = false,
    int timeout_ms = 5000
) {
    net.Connection conn = tls
        ? try net.connect_tls(host, port, insecure)
        : try net.connect(host, port);
    conn.timeout = timeout_ms;

    string cid = client_id.len > 0 ? client_id : "loki-" + uuid.v4().to_string()[0:8];
    int flags = clean_session ? 0x02 : 0x00;
    if (user.len > 0) flags = flags | 0x80;
    if (pass.len > 0) flags = flags | 0x40;

    // Variable header: Protocol Name "MQTT", Level 4 (3.1.1), Flags, KeepAlive
    binary vhdr = __mqtt_str("MQTT") + binary([4, flags]) + __u16(keepalive);
    binary payload = __mqtt_str(cid);
    if (user.len > 0) payload = payload + __mqtt_str(user);
    if (pass.len > 0) payload = payload + __mqtt_str(pass);

    conn.write(__mqtt_frame(0x10, vhdr + payload)) else (e) {
        conn.close();
        return error(e.kind, e.message);
    };

    __MqttBuf br = __MqttBuf{ .conn = conn, .buf = binary("") };
    __MqttPacket ack = br.read_packet() else (e) {
        conn.close();
        return error(e.kind, e.message);
    };
    if (ack.ptype != 2 || ack.body.len < 2) {
        conn.close();
        return error(.Invalid, "expected MQTT CONNACK");
    }
    int rc = ack.body[1];
    if (rc != 0) {
        conn.close();
        return error(.Denied, format("MQTT connection refused (code {})", rc));
    }

    return Client{ .conn = conn, .br = br, .next_pid = 1, .closed = false };
}
`

@(private)
register_mqtt :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:mqtt", MQTT_MODULE)
}
