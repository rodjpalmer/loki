package main

import "core:os"
import "core:strings"
import "core:sys/windows"

// Is there a screen where a window would be seen? Not for a service or over SSH.
has_desktop :: proc() -> bool {
	if hidden_video() do return false
	flags: windows.USEROBJECTFLAGS
	WSF_VISIBLE :: 1
	station := windows.GetProcessWindowStation()
	if station == nil do return false
	if !windows.GetUserObjectInformationW(windows.HANDLE(station), .UOI_FLAGS, &flags, size_of(flags), nil) do return false
	return flags.dwFlags & WSF_VISIBLE != 0
}

@(private="file")
hidden_video :: proc() -> bool {
	name := os.get_env("SDL_VIDEO_DRIVER", context.temp_allocator)
	return strings.equal_fold(name, "dummy") || strings.equal_fold(name, "offscreen")
}
