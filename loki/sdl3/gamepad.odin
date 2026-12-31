// sdl:gamepad - gamepads, numbered by slot 0..7 in the order they connect.
package loki_sdl3

import loki ".."
import SDL "vendor:sdl3"

GAMEPAD_MODULE :: `
// sdl:gamepad - Xbox, PlayStation, Switch and other controllers.
//
//     import "sdl:gamepad";
//     if (gamepad.connected(0)) {
//         float x = gamepad.axis(0, gamepad.Axis.LeftX);       // -1..1, dead zone applied
//         if (gamepad.down(0, gamepad.Button.South)) jump();   // A on Xbox, Cross on PlayStation
//     }
//
// Pads are numbered 0, 1, ... in the order they connect; a pad keeps its
// number until it's unplugged, and the next pad to connect takes the lowest
// free number. Events: GamepadAdded/Removed, GamepadDown/Up (Event.control
// is a Button), GamepadAxis (Event.control is an Axis, Event.value -1..1).
// Buttons are named by position, so South is the bottom face button.

enum Button {
    South, East, West, North, Back, Guide, Start, LeftStick, RightStick,
    LeftShoulder, RightShoulder, Up, Down, Left, Right, Misc1,
    RightPaddle1, LeftPaddle1, RightPaddle2, LeftPaddle2, Touchpad,
}

enum Axis { LeftX "Left Stick", LeftY "Left Stick", RightX "Right Stick", RightY "Right Stick", LeftTrigger, RightTrigger }

extern int    count();                         // connected pads
extern bool   connected(int pad);
extern string name(int pad);                   // "Xbox Series X Controller", ...
extern bool   down(int pad, Button b);
extern float  axis(int pad, Axis a);           // sticks -1..1 (down is +1), triggers 0..1
extern void   set_deadzone(float d);           // sticks read 0 below this (default 0.15)
extern bool   rumble(int pad, float low, float high, int ms);   // strengths 0..1
extern bool   set_led(int pad, int r, int g, int b);
`

@(private)
MAX_PADS :: 8

@(private)
pads: [MAX_PADS]^SDL.Gamepad

@(private)
deadzone: f32 = 0.15

@(private)
register_gamepad :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "sdl:gamepad", GAMEPAD_MODULE)

	bind_main(vm, "gamepad.count", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n := 0
		for p in pads {
			if p != nil do n += 1
		}
		return loki.int_value(i64(n))
	})
	bind_main(vm, "gamepad.connected", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(pad(a[0]) != nil)
	})
	bind_main(vm, "gamepad.name", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := pad(a[0])
		if p == nil do return loki.vm_string(vm, "")
		return loki.vm_string(vm, string(SDL.GetGamepadName(p)))
	})
	bind_main(vm, "gamepad.down", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := pad(a[0])
		b := a[1].i
		if p == nil || b < 0 || b > i64(SDL.GamepadButton.TOUCHPAD) do return loki.bool_value(false)
		return loki.bool_value(SDL.GetGamepadButton(p, SDL.GamepadButton(b)))
	})
	bind_main(vm, "gamepad.axis", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := pad(a[0])
		ax := a[1].i
		if p == nil || ax < 0 || ax > i64(SDL.GamepadAxis.RIGHT_TRIGGER) do return loki.float_value(0)
		axis := SDL.GamepadAxis(ax)
		return loki.float_value(f64(axis_value(axis, SDL.GetGamepadAxis(p, axis))))
	})
	bind_main(vm, "gamepad.set_deadzone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		deadzone = clamp(num(a[0]), 0, 0.95)
		return {}
	})
	bind_main(vm, "gamepad.rumble", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := pad(a[0])
		if p == nil do return loki.bool_value(false)
		lo := u16(clamp(num(a[1]), 0, 1) * 65535)
		hi := u16(clamp(num(a[2]), 0, 1) * 65535)
		return loki.bool_value(SDL.RumbleGamepad(p, lo, hi, u32(max(a[3].i, 0))))
	})
	bind_main(vm, "gamepad.set_led", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		p := pad(a[0])
		if p == nil do return loki.bool_value(false)
		return loki.bool_value(SDL.SetGamepadLED(p, byte_of(a[1]), byte_of(a[2]), byte_of(a[3])))
	})
}

@(private)
gamepad_shutdown :: proc() {
	for &p in pads {
		if p != nil do SDL.CloseGamepad(p)
		p = nil
	}
}

@(private)
pad :: proc(v: loki.Value) -> ^SDL.Gamepad {
	i := v.i
	if i < 0 || i >= MAX_PADS do return nil
	return pads[i]
}

// GAMEPAD_ADDED: opens the pad in the lowest free slot.
@(private)
gamepad_added :: proc(id: SDL.JoystickID) -> int {
	if gamepad_slot(id) >= 0 do return -1 // already open
	for &p, i in pads {
		if p != nil do continue
		p = SDL.OpenGamepad(id)
		return i if p != nil else -1
	}
	return -1 // all slots taken
}

@(private)
gamepad_removed :: proc(id: SDL.JoystickID) -> int {
	i := gamepad_slot(id)
	if i >= 0 {
		SDL.CloseGamepad(pads[i])
		pads[i] = nil
	}
	return i
}

@(private)
gamepad_slot :: proc(id: SDL.JoystickID) -> int {
	for p, i in pads {
		if p != nil && SDL.GetGamepadID(p) == id do return i
	}
	return -1
}

// Raw axis -> sticks -1..1 with the dead zone rescaled away, triggers 0..1.
@(private)
axis_value :: proc(axis: SDL.GamepadAxis, raw: i16) -> f32 {
	v := clamp(f32(raw) / 32767, -1, 1)
	if axis == .LEFT_TRIGGER || axis == .RIGHT_TRIGGER do return max(v, 0)
	m := abs(v)
	if m < deadzone do return 0
	sign: f32 = 1 if v > 0 else -1
	return (m - deadzone) / (1 - deadzone) * sign
}
