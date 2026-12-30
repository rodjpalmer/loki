// loki -init critter: the folder of a new program, that runs as it is.
package main

import "core:fmt"
import "core:os"
import "core:strings"
import loki "../../loki"

@(private="file")
PROGRAM :: `// {name}: say here what it does.
//
//   {run}
//
// import "loki:app"; gives it app.assets, the files that come with it in assets/, and
// app.state, a folder to save in.

void main() {
    print("Hello from {name}!");
}
`

@(private="file")
GAME :: `// {name}: say here what it does.
//
//   {run}
//
//   arrow keys   move
//   Escape       quit
//
// Save this file while the game runs: the new code goes on with the old values.
// import "loki:app"; gives it app.assets, the files that come with it in assets/, and
// app.state, a folder to save in.

const float W = 800;
const float H = 600;
const float SIZE = 40;
const float SPEED = 300;        // pixels a second

Event ev = {};
float x = (W - SIZE) / 2;
float y = (H - SIZE) / 2;

bool! init() {
    try window_open("{name}", 800, 600);
    return true;
}

bool frame(float dt) {
    while (poll_event(ev)) {
        if (ev.type == .Quit) return false;
        if (ev.type == .KeyDown && ev.key == .Escape) return false;
    }

    if (key_down(.Left)) x -= SPEED * dt;
    if (key_down(.Right)) x += SPEED * dt;
    if (key_down(.Up)) y -= SPEED * dt;
    if (key_down(.Down)) y += SPEED * dt;
    x = clamp(x, 0, W - SIZE);
    y = clamp(y, 0, H - SIZE);

    set_color(20, 24, 48, 255);
    clear();
    set_color(255, 200, 60, 255);
    fill_rect(x, y, SIZE, SIZE);
    present();
    return true;
}
`

@(private="file")
META :: `name = "{name}"
version = "0.1"
author = "{author}"

# The folder on a player's computer where a bundle (loki -bundle) keeps what it saves.
# Never change it once somebody has the program, or they lose that.
id = "{id}"

# main = "other.loki"           # the script, if it isn't {name}.loki

# What a bundle may do besides its own files. The user is asked first.
# [bastion]
# net = ["example.com:443"]     # connect to these
# listen = ["localhost:8080"]   # wait for connections here
# clipboard = true
# why = "To show the high scores of everybody."
`

init_program :: proc(given: string, game: bool) -> int {
	fail :: proc(args: ..any) -> int {
		fmt.eprint("loki: ")
		fmt.eprintln(..args)
		return 1
	}
	write :: proc(dir, file, text: string) -> bool {
		path := fmt.tprintf("%s/%s", dir, file)
		if err := os.write_entire_file(path, text); err != nil {
			fail("can't write", path)
			return false
		}
		return true
	}
	context.allocator = context.temp_allocator

	dir, _ := strings.replace_all(given, "\\", "/")
	if len(dir) > 1 do dir = strings.trim_right(dir, "/")
	full, perr := os.get_absolute_path(dir if dir != "" else "/", context.allocator)
	if perr != nil do return fail("can't find the folder of", given)
	full, _ = strings.replace_all(full, "\\", "/")
	// As it was typed, because Windows drops a dot or a space at the end
	name := dir[strings.last_index_byte(dir, '/') + 1:]
	if name == "." || name == ".." do name = full[strings.last_index_byte(full, '/') + 1:]
	if why := bad_name(name); why != "" do return fail(fmt.tprintf("'%s' can't be the name of a program: %s", name, why))

	// Files like .git may be there: a new repository has them
	if os.exists(dir) {
		if !os.is_directory(dir) do return fail(fmt.tprintf("'%s' is a file", dir))
		files, err := os.read_all_directory_by_path(dir, context.allocator)
		if err != nil do return fail(fmt.tprintf("can't read the folder '%s'", dir))
		for f in files do if !strings.has_prefix(f.name, ".") {
			return fail(fmt.tprintf("the folder '%s' isn't empty: it has %s", dir, f.name))
		}
	}
	if err := os.make_directory_all(fmt.tprintf("%s/assets", dir)); err != nil && !os.is_directory(fmt.tprintf("%s/assets", dir)) {
		return fail(fmt.tprintf("can't make the folder '%s'", dir))
	}

	author := user_name()
	id := fmt.tprintf("%s.%s", id_part(author, "me"), id_part(name, "program"))
	run := fmt.tprintf("loki \"%s\"" if strings.index_byte(dir, ' ') >= 0 else "loki %s", dir)
	fill :: proc(text, name, author, id, run: string) -> string {
		s, _ := strings.replace_all(text, "{author}", author)
		s, _ = strings.replace_all(s, "{id}", id)
		s, _ = strings.replace_all(s, "{run}", run)
		s, _ = strings.replace_all(s, "{name}", name)
		return s
	}
	// The script says how to run it from the folder above, wherever that is
	from_above := fmt.tprintf("loki \"%s\"" if strings.index_byte(name, ' ') >= 0 else "loki %s", name)
	if !write(dir, fmt.tprintf("%s.loki", name), fill(GAME if game else PROGRAM, name, author, id, from_above)) do return 1
	if !write(dir, loki.META_FILE, fill(META, name, author, id, run)) do return 1
	ignored, ok := ignore_state(dir, full)
	if !ok do return fail(fmt.tprintf("can't write %s/.gitignore", dir))

	fmt.printfln("made %s:", dir)
	fmt.printfln("  %s.loki", name)
	fmt.printfln("  %s   check the author and the id: \"%s\"", loki.META_FILE, id)
	fmt.println("  assets/")
	if ignored do fmt.println("  .gitignore")
	fmt.println("run it:", run)
	return 0
}

// Why this can't be the name of a folder and of a script on every system, or "".
@(private="file")
bad_name :: proc(name: string) -> string {
	if name == "" do return "it is empty"
	if len(name) > 100 do return "it is too long"
	for c in transmute([]u8)name {
		if c < 32 || c == 127 do return "it has a control character"
		if strings.index_byte(`<>:"/\|?*`, c) >= 0 do return fmt.tprintf("it has a %c, which Windows doesn't allow", c)
	}
	switch name[0] {
	case '.', ' ', '-': return "it starts with a dot, a space or a -"
	}
	switch name[len(name) - 1] {
	case '.', ' ': return "it ends with a dot or a space"
	}
	lower := strings.to_lower(name)
	for ending in ([]string{".loki", loki.BUNDLE_SUFFIX}) do if strings.has_suffix(lower, ending) {
		return fmt.tprintf("leave out the %s", ending)
	}
	base := lower
	if dot := strings.index_byte(base, '.'); dot >= 0 do base = base[:dot]
	base = strings.trim_right(base, " ")
	device := false
	switch base {
	case "con", "prn", "aux", "nul": device = true
	}
	if len(base) == 4 && (base[:3] == "com" || base[:3] == "lpt") && base[3] >= '0' && base[3] <= '9' do device = true
	return "Windows keeps it for a device" if device else ""
}

// The name that the user has on this computer, without what a string can't have.
@(private="file")
user_name :: proc() -> string {
	name := os.get_env("USERNAME", context.allocator)
	if name == "" do name = os.get_env("USER", context.allocator)
	b := strings.builder_make()
	for c in transmute([]u8)name do if c >= 32 && c != 127 && c != '"' && c != '\\' do strings.write_byte(&b, c)
	return strings.trim_space(strings.to_string(b))
}

// What is left of a name in an id: lower case letters, digits, '-' and '_'.
@(private="file")
id_part :: proc(name, otherwise: string) -> string {
	b := strings.builder_make()
	for c in transmute([]u8)strings.to_lower(name) do switch c {
	case 'a' ..= 'z', '0' ..= '9', '_':
		strings.write_byte(&b, c)
	case:
		if n := strings.builder_len(b); n > 0 && b.buf[n - 1] != '-' do strings.write_byte(&b, '-')
	}
	part := strings.trim_right(strings.to_string(b), "-")
	return part if part != "" else otherwise
}

// In a git repository, what the program saves shouldn't be committed.
@(private="file")
ignore_state :: proc(dir, full: string) -> (wrote, ok: bool) {
	inside := false
	at := full
	for {
		if os.exists(fmt.tprintf("%s/.git", at)) {
			inside = true
			break
		}
		cut := strings.last_index_byte(at, '/')
		if cut < 0 do break
		at = at[:cut]
	}
	if !inside do return false, true
	// The repository may say it already. Without git, say it again
	state, _, _, err := os.process_exec({working_dir = full, command = {"git", "check-ignore", "-q", "state/x"}}, context.allocator)
	if err == nil && state.exit_code == 0 do return false, true

	path := fmt.tprintf("%s/.gitignore", dir)
	old := ""
	if os.exists(path) {
		data, rerr := os.read_entire_file(path, context.allocator)
		if rerr != nil do return false, false
		old = string(data)
		if old != "" && !strings.has_suffix(old, "\n") do old = fmt.tprintf("%s\n", old)
	}
	return true, os.write_entire_file(path, fmt.tprintf("%s# What the program saves\n/state/\n", old)) == nil
}
