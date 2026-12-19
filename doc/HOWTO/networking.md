# HOWTO — Networking

Connect programs over TCP with `loki:net`. Every call is listed in [API — `loki:net`](../API/net.md), and `examples/chat/chat.loki` is a complete server with clients.

Each example below is a whole script. Run it with `loki name.loki`.

## A client

A connection carries bytes. Wrap it in `io.text` for text.

```c
import "loki:net";
import "loki:io";

int main() {
    net.Connection c = net.connect("localhost", 4000);
    if (c.error != "") {
        print("can't connect:", c.error);
        return 1;
    }
    io.StringIO t = io.text(c);
    t.write_line("hello");
    print(t.read_line());
    c.close();
    return 0;
}
```

## A server

Give each client its own spawned function. It can then wait for that client without holding up the others.

```c
import "loki:net";
import "loki:io";

void serve(MessageQueue q, Any state) {
    net.Connection c = net.Connection(state);
    io.StringIO t = io.text(c);
    while (!t.at_end()) t.write_line("you said: " + t.read_line());
    c.close();
}

int main() {
    net.Listener server = net.listen("localhost", 4000);
    if (server.error != "") {
        print("can't listen:", server.error);
        return 1;
    }
    net.Connection c = server.accept();
    while (c != null) {
        spawn(serve, c);
        c = server.accept();
    }
    print(server.error);
    return 1;
}
```

`"localhost"` only lets in programs on the same computer. Use `""` to accept others; your firewall may ask you to allow it.

Name the queue something other than `io`, or it hides the `io` module inside that function.

## Sending structs

`loki:pack` puts the length in front of each value, so values arrive whole and one at a time, however the network splits them up.

```c
import "loki:net";
import "loki:pack";

struct Move { string who; float x, y; }

void receive(MessageQueue q, Any state) {
    net.Connection c = net.Listener(state).accept();
    pack.Result r = pack.read(c, type_of(Move));
    while (!r.at_end && r.error == "") {
        Move m = Move(r.value);
        print(m.who, "is at", m.x, m.y);
        r = pack.read(c, type_of(Move));
    }
    if (r.error != "") print("lost the client:", r.error);
    c.close();
    q.send("done");
}

void main() {
    net.Listener server = net.listen("localhost", 0);       // 0: any free port
    MessageQueue q = spawn(receive, server);

    net.Connection c = net.connect("localhost", server.port);
    pack.write(c, Move{"ann", 1, 2});
    pack.write(c, Move{"ann", 1.5, 2});
    c.close();
    q.recv();                                               // until it has read them
}
```

To talk to programs that expect JSON, send one value per line: `t.write_line(json.encode(v))` on one side, `json.decode(t.read_line(), type_of(Move))` on the other.

## In a game

A game can't wait, or the picture freezes. There are two ways round it.

**Let a spawned function wait.** It passes what arrives to the game through its queue, and the game picks it up each frame with `try_recv`. Connecting also happens there, since that can take seconds.

```c
import "loki:net";
import "loki:pack";

struct Move { string who; float x, y; }

MessageQueue network;
net.Connection server;      // null until connected
map[string]Move players;

void listen_to_server(MessageQueue q, Any state) {
    net.Connection c = net.connect("localhost", 4000);
    if (c.error == "") {
        q.send(c);                                          // the game writes to it
        pack.Result r = pack.read(c, type_of(Move));        // waits
        while (!r.at_end && r.error == "") {
            q.send(r.value);
            r = pack.read(c, type_of(Move));
        }
        q.send("disconnected " + r.error);
    } else {
        q.send(c.error);
    }
    c.close();
}

bool init() {
    network = spawn(listen_to_server, null);
    return window_open("Online", 640, 480);
}

bool frame(float dt) {
    Event e = {};
    while (poll_event(e)) {
        if (e.type == .Quit) return false;
        if (e.type == .MouseDown && server != null) pack.write(server, Move{"me", e.x, e.y});
    }

    Any news = network.try_recv();                          // never waits
    while (news != null) {
        if (news is net.Connection) server = net.Connection(news);
        else if (news is Move) players[Move(news).who] = Move(news);
        else { print(news); server = null; }
        news = network.try_recv();
    }

    set_color(20, 20, 30, 255);
    clear();
    set_color(255, 255, 255, 255);
    for (string who, Move m : players) draw_text(who, m.x, m.y);
    present();
    return true;
}
```

**Or ask first.** `ready(0)` says whether something has arrived, without waiting. This suits a server that looks after many players in one loop:

```c
import "loki:net";
import "loki:pack";

struct Move { string who; float x, y; }

net.Listener server;
net.Connection[] clients;

// Call once a frame.
void network_turn() {
    if (server.ready(0)) {
        net.Connection c = server.accept();
        if (c != null) {
            c.timeout = 1000;
            clients.push(c);
        }
    }
    net.Connection[] still_here;
    for (net.Connection c : clients) if (serve(c)) still_here.push(c);
    clients = still_here;
}

// False once this client is gone.
bool serve(net.Connection c) {
    while (c.ready(0)) {
        pack.Result r = pack.read(c, type_of(Move));
        if (r.at_end || r.error != "") {
            c.close();
            return false;
        }
        for (net.Connection other : clients) if (other != c) pack.write(other, r.value);
    }
    return true;
}

void main() {
    pack.max_size = 65536;
    server = net.listen("localhost", 4000);
    while (server.error == "") {
        network_turn();
        sleep(16);
    }
    print(server.error);
}
```

`ready` only promises that some bytes are there. If a client sent half a message, `pack.read` waits for the rest, so set a `timeout`.

Use `ready` with `loki:pack`, not with `io.text`. `io.text` reads ahead: it may already hold the next line while `ready` says nothing has arrived.

## Be careful with strangers

If other people's computers can connect to your server:

- **Set `timeout`** on every connection, so a client that goes silent can't hold a thread or your loop.
- **Lower `pack.max_size`** (it starts at 256 MB) to a little more than your largest message. Set it before you spawn: each spawned function starts with a copy.
- **Check what you receive.** The types are right when `pack.read` succeeds, but the values can be anything.
- **Don't send secrets.** Nothing is encrypted.
