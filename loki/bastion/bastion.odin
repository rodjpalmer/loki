// Policies for vm.bastion (loki/bastion.odin): what the scripts of a VM may do to
// the system, as rules. What no rule allows is denied.
//
//     p := loki_bastion.make_profile()
//     if err := loki_bastion.read(p, `{ "root": "mods", "net": ["api.example.com:443"] }`); err != "" { ... }
//     if err := loki_bastion.apply(vm, p); err != "" { ... }
//
// loki_bastion.deny_all(vm) leaves only computing and printing. A host with rules
// of its own gives loki.vm_set_bastion a procedure instead.
package loki_bastion

import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:net"
import "core:os"
import "core:strconv"
import "core:strings"
import loki ".."

// Everything in here belongs to the arena.
Profile :: struct {
	arena:       virtual.Arena,
	root:        string,            // a real folder. "": the scripts get no files at all
	// Folders and files inside the root. Without both lists it may read and write
	// everything there, with only "read" it can't write, with only "write" it can
	// read everything.
	read, write: [dynamic]string,
	has_read, has_write: bool,
	net, listen: [dynamic]Net_Rule,
	env, exec:   [dynamic]string,   // names. In env * and ? are wildcards
	clipboard, desktop, asm_code, set_env, exit, spawn: bool,
	system:      bool,              // everything: no bastion at all
	log:         bool,              // tell on stderr what is denied
	takes_files: bool,              // the user can give it more: loki.vm_give
	root_in_state: bool,           // see loki.Bastion. For the host, no rule
}

Net_Rule :: struct {
	host: string,      // a name, maybe with * (then only for public addresses)
	ip:   net.Address, // or an address,
	bits: int,         //   and how many bits of it count
	port: int,         // 0: any
}

// The same for every script: nothing but spawn and exit.
make_profile :: proc() -> ^Profile {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil do return nil
	p := new(Profile, virtual.arena_allocator(&arena))
	p.arena = arena
	context.allocator = virtual.arena_allocator(&p.arena)
	p.read, p.write = make([dynamic]string), make([dynamic]string)
	p.env, p.exec = make([dynamic]string), make([dynamic]string)
	p.net, p.listen = make([dynamic]Net_Rule), make([dynamic]Net_Rule)
	p.spawn = true
	p.exit = true
	return p
}

destroy_profile :: proc(p: ^Profile) {
	if p == nil do return
	arena := p.arena // it holds p
	virtual.arena_destroy(&arena)
}

// Adds the rules in a JSON object. Paths to the root are left as they are.
read :: proc(p: ^Profile, text: string) -> (err: string) {
	context.allocator = virtual.arena_allocator(&p.arena)
	doc, jerr := json.parse_string(text, .JSON5, true)
	if jerr != nil do return fmt.tprintf("the policy is not valid JSON (%v)", jerr)
	rules, is_object := doc.(json.Object)
	if !is_object do return "the policy must be a JSON object"
	for name, v in rules {
		#partial switch x in v {
		case json.Boolean:
			if err = allow(p, name, x); err != "" do return
		case json.String:
			if name != "root" do return fmt.tprintf("policy: \"%s\" can't be a string", name)
			if x == "" do return "policy: \"root\" is empty"
			p.root = x
		case json.Array:
			switch name { // also when it is empty
			case "read", "write", "net", "listen", "env", "exec":
			case: return fmt.tprintf("policy: there is no list \"%s\"", name)
			}
			if name == "read" do p.has_read = true
			if name == "write" do p.has_write = true
			for item in x {
				s, is_string := item.(json.String)
				if !is_string do return fmt.tprintf("policy: \"%s\" must be a list of strings", name)
				if err = add(p, name, s); err != "" do return
			}
		case:
			return fmt.tprintf("policy: a wrong value for \"%s\"", name)
		}
	}
	return ""
}

// Turns one of the rules that are a yes or no on or off.
allow :: proc(p: ^Profile, name: string, on: bool) -> (err: string) {
	switch name {
	case "clipboard": p.clipboard = on
	case "desktop":   p.desktop = on
	case "asm":       p.asm_code = on
	case "set_env":   p.set_env = on
	case "exit":      p.exit = on
	case "spawn":     p.spawn = on
	case "log":       p.log = on
	case "system":    p.system = on
	case:             return fmt.tprintf("policy: there is no yes-or-no rule \"%s\"", name)
	}
	return ""
}

// Adds one item to a rule that is a list.
add :: proc(p: ^Profile, name, item: string) -> (err: string) {
	context.allocator = virtual.arena_allocator(&p.arena)
	if item == "" do return fmt.tprintf("policy: an empty item in \"%s\"", name)
	item := strings.clone(item)
	switch name {
	case "read", "write":
		if strings.contains_any(item, "\\:") || strings.contains(item, "/.") || item[0] == '.' {
			return fmt.tprintf("policy: \"%s\" must be a path from the root, like \"/saves\"", item)
		}
		path := strings.trim_right(item, "/")
		if path != "" && path[0] != '/' do path = strings.concatenate({"/", path})
		if name == "read" {
			p.has_read = true
			append(&p.read, path)
		} else {
			p.has_write = true
			append(&p.write, path)
		}
	case "net", "listen":
		rule, ok := parse_net_rule(item)
		if !ok do return fmt.tprintf("policy: \"%s\" is not a host, host:port or address/bits", item)
		append(&p.net if name == "net" else &p.listen, rule)
	case "env":  append(&p.env, item)
	case "exec": append(&p.exec, item)
	case:        return fmt.tprintf("policy: there is no list \"%s\"", name)
	}
	return ""
}

// Puts the VM under the profile, which then belongs to it (also after an error).
// Add the collections first (loki.vm_set_root). The scripts must be loaded after.
apply :: proc(vm: ^loki.VM, p: ^Profile) -> (err: string) {
	defer if err != "" do destroy_profile(p)
	if p.system {
		if p.root != "" do return "policy: \"system\" is the whole computer, so it can't be combined with a \"root\""
		destroy_profile(p)
		return "" // what is around this VM still counts
	}
	if p.root != "" {
		if len(p.exec) > 0 || p.asm_code || p.set_env {
			return "policy: \"exec\", \"asm\" and \"set_env\" could get out of the root, so they can't be combined with one"
		}
		if !loki.vm_set_root(vm, p.root) do return fmt.tprintf("policy: no folder %s for the root", p.root)
	} else if (p.has_read || p.has_write) && vm.root == "" {
		return "policy: \"read\" and \"write\" need a \"root\""
	}
	loki.vm_set_bastion(vm, {check = check, destroy = destroy, data = p, takes_files = p.takes_files, root_in_state = p.root_in_state && p.root != ""})
	return ""
}

deny_all :: proc(vm: ^loki.VM) {
	loki.vm_set_bastion(vm, {check = proc(b: ^loki.Bastion, r: loki.Request) -> bool { return false }})
}

@(private)
destroy :: proc(b: ^loki.Bastion) {
	destroy_profile((^Profile)(b.data))
}

@(private)
check :: proc(b: ^loki.Bastion, r: loki.Request) -> bool {
	p := (^Profile)(b.data)
	ok := decide(p, b.root != "", r)
	// save_dir: std:game/saves asks for it, and takes the state of the program if it can't have it
	if !ok && p.log && !(r.op == .Fs_Mutate && r.what == "save_dir") {
		if r.port != 0 do fmt.eprintfln("[bastion] denied %v %s:%d %s", r.op, r.what, r.port, r.address)
		else do fmt.eprintfln("[bastion] denied %v %s", r.op, r.what)
	}
	return ok
}

@(private)
decide :: proc(p: ^Profile, rooted: bool, r: loki.Request) -> bool {
	switch r.op {
	case .Fs_Stat, .Fs_Open, .Import:
		if !rooted do return false
		// What may be written may be read
		return !p.has_read || within(p.read[:], r.what) || within(p.write[:], r.what)
	case .Fs_Mutate:
		if !rooted do return false
		return within(p.write[:], r.what) if p.has_write else !p.has_read
	case .Net_Connect: return may_connect(p, r)
	case .Net_Listen:
		for rule in p.listen {
			if rule.port != 0 && rule.port != r.port do continue
			if rule.ip != nil ? same_network(rule, net.parse_address(r.address)) : loki.glob_match(rule.host, r.what, nil, true) do return true
		}
		return false
	case .Proc_Exec:
		for name in p.exec do if name == r.what do return true
		return false
	case .Env_Read:
		for name in p.env do if loki.glob_match(name, r.what, nil, ODIN_OS == .Windows) do return true
		return false
	case .Env_Write: return p.set_env
	case .Sys_Chdir: return false // the process's own: it would move every relative path
	case .Sys_Exit:  return p.exit
	case .Jit_Asm:   return p.asm_code
	case .Clipboard: return p.clipboard
	case .Desktop:
		// Other addresses than web pages start programs
		if r.what != "" && !has_prefix_fold(r.what, "https://") && !has_prefix_fold(r.what, "http://") do return false
		return p.desktop
	case .Pick:  return p.desktop
	case .Spawn: return p.spawn
	}
	return false
}

@(private)
has_prefix_fold :: proc(s, prefix: string) -> bool {
	return len(s) >= len(prefix) && strings.equal_fold(s[:len(prefix)], prefix)
}

@(private)
within :: proc(folders: []string, path: string) -> bool {
	for f in folders {
		if len(path) < len(f) || (len(path) > len(f) && path[len(f)] != '/') do continue
		if path[:len(f)] == f || (ODIN_OS == .Windows && strings.equal_fold(path[:len(f)], f)) do return true
	}
	return false
}

// --- network ------------------------------------------------------------------

// host, host:port, 10.0.0.0/8, 10.0.0.0/8:5432, [::1]:80, ::1
@(private)
parse_net_rule :: proc(item: string) -> (rule: Net_Rule, ok: bool) {
	host := item
	port := ""
	if strings.has_prefix(item, "[") {
		end := strings.index_byte(item, ']')
		if end < 0 do return
		host, port = item[1:end], item[end + 1:]
		if port != "" && port[0] != ':' do return
		if strings.has_prefix(port, ":") do port = port[1:]
		if port == "" && end + 1 != len(item) do return
	} else if strings.count(item, ":") == 1 {
		at := strings.index_byte(item, ':')
		host, port = item[:at], item[at + 1:]
		if port == "" do return
	}
	if host == "" do return
	if port != "" {
		rule.port = strconv.parse_int(port, 10) or_return
		if rule.port < 1 || rule.port > 65535 do return
	}
	base := host
	bits := -1
	if slash := strings.index_byte(host, '/'); slash >= 0 {
		base = host[:slash]
		bits = strconv.parse_int(host[slash + 1:], 10) or_return
	}
	rule.ip = net.parse_address(base)
	if rule.ip == nil {
		if bits >= 0 || strings.contains(host, ":") do return
		rule.host = host
		return rule, true
	}
	_, is_v4 := rule.ip.(net.IP4_Address)
	most := 32 if is_v4 else 128
	rule.bits = most if bits < 0 else bits
	return rule, rule.bits <= most
}

@(private)
may_connect :: proc(p: ^Profile, r: loki.Request) -> bool {
	literal := net.parse_address(r.what)
	addr := net.parse_address(r.address) if r.address != "" else literal
	for rule in p.net {
		if rule.port != 0 && rule.port != r.port do continue
		if rule.ip != nil {
			// Only for a script that gives the address: a name could stand for
			// anything, and looking it up already sends it out
			if literal != nil && same_network(rule, addr) do return true
			continue
		}
		if !loki.glob_match(rule.host, r.what, nil, true) do continue
		if addr == nil do return true // may be looked up
		wild := strings.contains_any(rule.host, "*?[")
		// A name given in full may be in the local network. Where clouds keep
		// the keys of a machine is never meant.
		if is_public(addr) || (!wild && !is_link_local(addr)) do return true
	}
	return false
}

@(private)
bytes_of :: proc(a: net.Address) -> (b: [16]u8, n: int) {
	switch x in a {
	case net.IP4_Address:
		for part, i in x do b[i] = part
		return b, 4
	case net.IP6_Address:
		for part, i in x {
			b[i * 2] = u8(u16(part) >> 8)
			b[i * 2 + 1] = u8(u16(part) & 0xff)
		}
		return b, 16
	}
	return
}

@(private)
same_network :: proc(rule: Net_Rule, addr: net.Address) -> bool {
	a, na := bytes_of(rule.ip)
	b, nb := bytes_of(addr)
	if na != nb || na == 0 do return false
	for i in 0 ..< rule.bits {
		bit := u8(0x80) >> uint(i % 8)
		if a[i / 8] & bit != b[i / 8] & bit do return false
	}
	return true
}

// An IPv4 address in an IPv6 one (::ffff:1.2.3.4, 64:ff9b::1.2.3.4, 2002:102:304::)
@(private)
inner_ip4 :: proc(b: [16]u8) -> (ip: net.IP4_Address, found: bool) {
	b := b
	starts :: proc(b: []u8, with: []u8) -> bool { return string(b[:len(with)]) == string(with) }
	if starts(b[:], {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff}) || starts(b[:], {0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0}) {
		return {b[12], b[13], b[14], b[15]}, true
	}
	if starts(b[:], {0x20, 0x02}) do return {b[2], b[3], b[4], b[5]}, true
	return
}

@(private)
is_link_local :: proc(a: net.Address) -> bool {
	b, n := bytes_of(a)
	if n == 4 do return b[0] == 169 && b[1] == 254
	if ip, found := inner_ip4(b); found do return is_link_local(ip)
	return b[0] == 0xfe && b[1] & 0xc0 == 0x80
}

// On the internet: not this computer, the local network, or anything reserved.
@(private)
is_public :: proc(a: net.Address) -> bool {
	b, n := bytes_of(a)
	if n == 0 do return false
	if n == 4 {
		switch b[0] {
		case 0, 10, 127, 224 ..= 255: return false
		case 100: return b[1] & 0xc0 != 64
		case 169: return b[1] != 254
		case 172: return b[1] & 0xf0 != 16
		case 192: return !(b[1] == 168 || (b[1] == 0 && b[2] == 0))
		case 198: return b[1] & 0xfe != 18
		}
		return true
	}
	if ip, found := inner_ip4(b); found do return is_public(ip)
	return b[0] & 0xe0 == 0x20 // 2000::/3 is all that is given out
}

// The folder of a profile, relative to the file it is in.
read_file :: proc(p: ^Profile, path: string) -> (err: string) {
	text, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr != nil do return fmt.tprintf("can't read the policy %s", path)
	before := p.root
	p.root = ""
	if err = read(p, string(text)); err != "" do return fmt.tprintf("%s: %s", path, err)
	if p.root == "" {
		p.root = before
	} else if !os.is_absolute_path(p.root) {
		dir := os.dir(path)
		p.root = strings.concatenate({dir if dir != "" else ".", "/", p.root}, virtual.arena_allocator(&p.arena))
	}
	return ""
}
