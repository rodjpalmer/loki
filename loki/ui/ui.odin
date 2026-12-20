// loki/ui: Pure-Loki pluggable widget library registered as virtual modules:
//
//   import "loki:ui";         core immediate-mode engine, layouts, widgets, Theme, Renderer & Painter interfaces
//   import "loki:ui_themes";  pluggable draw plugins (ModernPainter, ClassicPainter, MinimalPainter) + themes + JSON
//   import "loki:ui_sdl";     pluggable SDL3 backends (Renderer2D, CanvasRenderer for 3D quads, GpuRenderer for sdl:gpu)
package loki_ui

import loki ".."

@(private) UI_SOURCE        :: #load("ui.loki", string)
@(private) UI_THEMES_SOURCE :: #load("ui_themes.loki", string)
@(private) UI_SDL_SOURCE    :: #load("ui_sdl.loki", string)

// Registers backend-agnostic UI modules (safe for headless / loki-cli hosts).
register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:ui", UI_SOURCE)
	loki.vm_add_module(vm, "loki:ui_themes", UI_THEMES_SOURCE)
}

// Registers the SDL3 renderer backends and event bridge (call after loki_sdl3.register).
register_sdl :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:ui_sdl", UI_SDL_SOURCE)
}
