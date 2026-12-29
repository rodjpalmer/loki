# API — `loki:mqtt`

MQTT 3.1.1 client (QoS 0 & 1, pub/sub, keepalive ping, TLS) built on [`loki:net`](net.md). Zero extra DLLs; thread-safe. Source of truth: [`loki/net/mqtt.odin`](../../../loki/net/mqtt.odin).

```c
import "loki:mqtt";

void! main() {
    mqtt.Client m = try mqtt.connect("127.0.0.1", 1883, "loki-node-1");
    defer m.disconnect();
    try m.subscribe("sensors/#", 1);
    try m.publish_text("sensors/temp", "23.4", 1);
    mqtt.Message msg = try m.next_message(2000);
    print(msg.topic, msg.text());
}
```

## Types
- `mqtt.Message`: `string topic`, `binary data`, `int qos`, `bool retain`, `string text()`

## Functions & Methods

| Signature | Notes |
|---|---|
| `Client! connect(string host = "127.0.0.1", int port = 1883, string client_id = "", string user = "", string pass = "", int keepalive = 60, bool clean_session = true, bool tls = false, bool insecure = false, int timeout_ms = 5000)` | sends `CONNECT` and verifies `CONNACK` (auto-generates client ID if empty) |
| `void! publish(string topic, binary payload, int qos = 0, bool retain = false)` | publishes binary payload (`qos = 1` waits for `PUBACK`) |
| `void! publish_text(string topic, string text, int qos = 0, bool retain = false)` | publishes UTF-8 text |
| `void! subscribe(string topic, int qos = 0)` | sends `SUBSCRIBE` and verifies `SUBACK` |
| `void! unsubscribe(string topic)` | sends `UNSUBSCRIBE` and waits for `UNSUBACK` |
| `Message! next_message(int timeout_ms = 0)` | receives next incoming `PUBLISH` (auto-sends `PUBACK` for QoS 1) |
| `void! ping()` | sends `PINGREQ` and waits for `PINGRESP` |
| `bool ready(int ms = 0)` | whether a buffered or socket packet is ready |
| `void disconnect()` | sends `DISCONNECT` and closes the socket |
