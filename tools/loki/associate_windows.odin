// loki -associate: a double click on critter.fenrir runs it. For this user only, so it needs no
// administrator. And what a program that is started like that does with its console.
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/windows"
import SDL "vendor:sdl3"
import loki "../../loki"

@(private="file") PROGRAM :: "Loki.Fenrir"

foreign import advapi "system:Advapi32.lib"
@(default_calling_convention = "system", private="file")
foreign advapi {
	RegDeleteTreeW  :: proc(key: windows.HKEY, name: windows.LPCWSTR) -> windows.LSTATUS ---
	RegDeleteKeyW   :: proc(key: windows.HKEY, name: windows.LPCWSTR) -> windows.LSTATUS ---
	RegDeleteValueW :: proc(key: windows.HKEY, name: windows.LPCWSTR) -> windows.LSTATUS ---
}
foreign import kernel "system:Kernel32.lib"
@(default_calling_convention = "system", private="file")
foreign kernel {
	GetConsoleProcessList :: proc(list: [^]u32, n: u32) -> u32 ---
}

associate :: proc(on: bool) -> int {
	// The tests have a place of their own
	classes := os.get_env("LOKI_CLASSES", context.temp_allocator)
	if classes == "" do classes = `Software\Classes`
	kind := fmt.tprintf(`%s\%s`, classes, loki.BUNDLE_SUFFIX)
	program := fmt.tprintf(`%s\%s`, classes, PROGRAM)
	defer windows.SHChangeNotify(0x08000000, 0, nil, nil) // SHCNE_ASSOCCHANGED: the Explorer looks again

	if !on {
		RegDeleteTreeW(windows.HKEY_CURRENT_USER, windows.utf8_to_wstring(program))
		if read_default(kind) == PROGRAM { // not if it is another program's by now
			key: windows.HKEY
			if windows.RegOpenKeyExW(windows.HKEY_CURRENT_USER, windows.utf8_to_wstring(kind), 0, windows.KEY_SET_VALUE, &key) == 0 {
				RegDeleteValueW(key, nil)
				windows.RegCloseKey(key)
			}
			RegDeleteKeyW(windows.HKEY_CURRENT_USER, windows.utf8_to_wstring(kind)) // only if it is empty
		}
		fmt.printfln("%s files don't open with loki any more", loki.BUNDLE_SUFFIX)
		return 0
	}

	exe, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		fmt.eprintln("loki: can't find out where loki is")
		return 1
	}
	exe, _ = strings.replace_all(exe, "/", `\`, context.temp_allocator)
	ok := write_default(program, "Loki program")
	ok = ok && write_default(fmt.tprintf(`%s\DefaultIcon`, program), fmt.tprintf(`"%s",0`, exe))
	ok = ok && write_default(fmt.tprintf(`%s\shell\open\command`, program), fmt.tprintf(`"%s" "%%1" %%*`, exe))
	ok = ok && write_default(kind, PROGRAM)
	if !ok {
		fmt.eprintln("loki: can't write to the registry")
		return 1
	}
	fmt.printfln("A double click on a %s file now runs it with %s", loki.BUNDLE_SUFFIX, exe)
	fmt.println("Do this again if you move loki. -associate:off undoes it")
	return 0
}

@(private="file")
write_default :: proc(path, value: string) -> bool {
	key: windows.HKEY
	if windows.RegCreateKeyExW(windows.HKEY_CURRENT_USER, windows.utf8_to_wstring(path), 0, nil, 0, windows.KEY_WRITE, nil, &key, nil) != 0 do return false
	defer windows.RegCloseKey(key)
	text := windows.utf8_to_utf16(value)
	data := make([]u16, len(text) + 1, context.temp_allocator)
	copy(data, text)
	return windows.RegSetValueExW(key, nil, 0, windows.REG_SZ, cast(^windows.BYTE)raw_data(data), u32(len(data) * 2)) == 0
}

@(private="file")
read_default :: proc(path: string) -> string {
	buf: [260]u16
	size := u32(size_of(buf))
	if windows.RegGetValueW(windows.HKEY_CURRENT_USER, windows.utf8_to_wstring(path), nil, windows.RRF_RT_REG_SZ, nil, &buf[0], &size) != 0 do return ""
	s, _ := windows.utf16_to_utf8(buf[:max(int(size) / 2 - 1, 0)], context.temp_allocator)
	return s
}

// Was the console made for us, by a double click? One that was there before has a shell in it.
own_console :: proc() -> bool {
	list: [2]u32
	return GetConsoleProcessList(&list[0], 2) == 1 && os.is_tty(os.stderr) && os.is_tty(os.stdin)
}

// A window needs none. Errors are shown in a message box from then on.
drop_console :: proc() {
	windows.FreeConsole()
	show_errors = true
}

show_errors: bool

show_error :: proc(msg: string) {
	if show_errors do _ = SDL.ShowSimpleMessageBox({.ERROR}, "The program stopped", strings.clone_to_cstring(msg, context.temp_allocator), nil)
}
