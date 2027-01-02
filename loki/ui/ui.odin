// loki/ui: Pure-Loki pluggable widget library registered as virtual modules:
//
//   import "loki:themes";     palettes for loki:ui_themes, std:ui/tui and anything else, without drawing
//   import "loki:ui";         core immediate-mode engine, layouts, widgets, Theme, Renderer & Painter interfaces
//   import "loki:ui_themes";  pluggable draw plugins (ModernPainter, ClassicPainter, MinimalPainter) + themes + JSON
//   import "loki:ui_sdl";     pluggable SDL3 backends (Renderer2D, CanvasRenderer for 3D quads, GpuRenderer for sdl:gpu)
package loki_ui

import loki ".."

@(private) UI_SOURCE        :: #load("ui.loki", string)
@(private) THEMES_SOURCE    :: #load("themes.loki", string)
@(private) UI_THEMES_SOURCE :: #load("ui_themes.loki", string)
@(private) UI_SDL_SOURCE    :: #load("ui_sdl.loki", string)
@(private) COLOR_SOURCE     :: #load("../../std/art/color.loki", string)

// Registers backend-agnostic UI modules (which work without SDL3).
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "std:art/color", COLOR_SOURCE)
	loki.vm_add_module(vm, "loki:themes", THEMES_SOURCE)
	loki.vm_add_module(vm, "loki:ui", UI_SOURCE)
	loki.vm_add_module(vm, "loki:ui_themes", UI_THEMES_SOURCE)
}

// Registers the SDL3 renderer backends and event bridge (call after loki_sdl3.register).
register_sdl :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:ui_sdl", UI_SDL_SOURCE)
}
