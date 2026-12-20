package main

import "core:math"
import rl "vendor:raylib"

// One step per processed audio slice, independent of frame rate. Drift is
// visual only: neither the steering model nor the drift score uses it.
Reality_State :: struct {
	previous, drift: f32,
	alignment_start: int,
}

reality_step :: proc(state: Reality_State, node: Track_Node, index, streak: int) -> Reality_State {
	next := state
	next.previous = state.drift
	intensity := node.energy * 0.48 + node.activity * 0.32 + node.pace * 0.20
	chain := clamp(f32(streak) / PSYCHO_STREAK, 0, 1)
	target := clamp((intensity - 0.16) * (1.55 + 0.60 * chain), 0, 1)
	// Ease in over a phrase. A break between kicks isn't a return to normal.
	rate := f32(0.065) if target > state.drift else f32(0.033)
	next.drift += (target - state.drift) * rate
	if next.drift < 0.001 do next.drift = 0
	// Only a real musical accent can start an alignment. Never use synthetic
	// pickup beats, and leave at least fourteen seconds between appearances.
	if next.drift > 0.54 &&
	   node.onset >= 0.6 &&
	   (state.alignment_start == 0 || index - state.alignment_start >= 140) {
		next.alignment_start = index
	}
	return next
}

reality_fade :: proc(value, low, high: f32) -> f32 {
	t := clamp((value - low) / (high - low), 0, 1)
	return t * t * (3 - 2 * t)
}

// Keep the older visual layers independent: disabling one illusion doesn't
// dim the others. The new layers decay smoothly even when a note cuts out.
reality_visuals :: proc(
	state: Reality_State,
	current: int,
	fraction, strength: f32,
	config: Game_Config,
) -> Reality_Visuals {
	if !config.reality_drift || config.reduced_motion || strength <= 0 do return {}
	drift := state.previous + (state.drift - state.previous) * fraction
	fx := Reality_Visuals {
		drift = drift,
		light = strength * reality_fade(drift, 0.08, 0.63),
	}
	if config.impossible_geometry do fx.fold = reality_fade(drift, 0.27, 0.69)
	if config.pareidolia && state.alignment_start != 0 {
		age := (f32(current - state.alignment_start) + fraction) * STEP
		fx.align = reality_fade(age, 0, 1.65) * (1 - reality_fade(age, 1.95, 3.6))
	}
	return fx
}

Reality_Visuals :: struct {
	drift, light, fold, align: f32,
}

// The three projected axes sum to zero. Each flight gains height in its
// own local frame but arrives back at the first landing in screen space.
// Draw all three starts before the ends: A covers B, B covers C, C covers A.
draw_endless_stair :: proc(center: rl.Vector2, size, angle, pace, light, time: f32) {
	axes: [3]rl.Vector2
	for &axis, i in axes do axis = polar_ray(angle + f32(i) * f32(2 * math.PI / 3)) * size
	for half in 0 ..< 2 {
		for axis, i in axes {
			across := axes[(i + 1) % 3]
			depth := axes[(i + 2) % 3]
			start := center + (depth - axis) / 3
			for j in 0 ..< 8 {
				t := f32(half * 8 + j) / 16
				a := start + axis * t
				b := a + axis / 16
				// A moving highlight climbs all three sides without teleporting.
				phase := (f32(i) + t) * f32(2 * math.PI / 3) - time * 1.7
				glint := max(0, f32(math.cos(f64(phase))) * 6 - 5)
				for face in 0 ..< 2 {
					edge := (across if face == 0 else depth) * 0.15
					tint := visual_ink(
						pace,
						65 + f32(face) * 94 + f32(i) * 19,
						light * (110 + 85 * glint),
					)
					// Opaque dark underpainting makes each impossible crossing
					// read as an occlusion instead of two transparent outlines.
					fill := rl.Color{14, 10, 32, u8(light * 240)}
					// The two faces have opposite winding.
					if face == 0 {
						rl.DrawTriangle(a, a + edge, b, fill)
						rl.DrawTriangle(b, a + edge, b + edge, fill)
					} else {
						rl.DrawTriangle(a, b, a + edge, fill)
						rl.DrawTriangle(b, b + edge, a + edge, fill)
					}
					rl.DrawLineEx(a + edge, b + edge, 1.6, tint)
					rl.DrawLineEx(a, a + edge, 1.1, tint)
				}
				rl.DrawLineEx(a, b, 1.8, visual_ink(pace, 140, light * (190 + 65 * glint)))
			}
		}
	}
}

// Two drifting astrolabes and a separate ribbon happen to line up for a
// moment. No facial texture, fixed pupils, or HUD overlay.
draw_alignment :: proc(center: rl.Vector2, scale, pace: f32, fx: Visual_Score) {
	r := fx.reality
	if r.align <= 0 do return
	light := r.light * reality_fade(r.align, 0, 0.45)
	split := 1 - r.align
	for side in ([?]f32{-1, 1}) {
		pivot := center + rl.Vector2{side * (0.155 + split * 0.28), side * split * 0.15} * scale
		for orbit in 0 ..< 3 {
			// A bounded offset keeps the convergence speed independent of song length.
			wobble := f32(math.sin(f64(fx.phase + fx.time * 0.37)))
			angle := side * (wobble + f32(orbit) * math.PI / 3) * split + (f32(orbit) - 1) * 0.42
			x := polar_ray(angle)
			y := rl.Vector2{-x.y, x.x}
			radius := scale * (0.08 - f32(orbit) * 0.021)
			tint := visual_ink(pace, 65 + f32(orbit) * 63, light * 205)
			previous: rl.Vector2
			for k in 0 ..= 32 {
				u := polar_ray(
					f32(k) * f32(math.PI / 16) + fx.phase + fx.time * 0.32 + f32(orbit) * 2.1,
				)
				point := pivot + radius * (x * u.x + y * u.y * (0.42 + 0.24 * f32(orbit)))
				if k > 0 && k % 8 != 1 do rl.DrawLineEx(previous, point, 1.8, tint)
				previous = point
			}
		}
		star := pivot + polar_ray(fx.time + side * 1.8) * scale * 0.085 * split
		rl.DrawCircleGradient(star, scale * 0.048, visual_ink(pace, 128, light * 215), rl.BLANK)
	}
	for layer in 0 ..< 3 {
		previous: rl.Vector2
		for i in 0 ..= 48 {
			x := f32(i) / 24 - 1
			y :=
				0.13 +
				f32(math.cos(f64(x * 6.2 + f32(layer) * 0.18))) * 0.048 +
				f32(layer) * 0.011 +
				split * 0.095 * f32(math.sin(f64(fx.time + 4 * x)))
			point := center + scale * rl.Vector2{x * (0.41 + split * 0.24), y}
			if i > 0 do rl.DrawLineEx(previous, point, 1.6, visual_ink(pace, 90 + f32(layer) * 30, light * (1 - x * x) * 118))
			previous = point
		}
	}
}

draw_reality :: proc(w, h: i32, pace: f32, fx: Visual_Score) {
	r := fx.reality
	if r.light < 0.01 do return
	width, height := f32(w), f32(h)
	scale := min(width, height)
	if r.fold > 0 {
		for side in ([?]f32{-1, 1}) {
			angle := fx.phase + side * fx.time * 0.105
			position := rl.Vector2 {
				width * (0.5 + side * 0.335),
				height * (0.36 + 0.105 * f32(math.sin(f64(angle)))),
			}
			light := r.light * r.fold * (1 - r.align * 0.75)
			size := scale * (0.22 + 0.13 * r.drift)
			draw_endless_stair(position, size, angle, pace, light, fx.time)
			if r.drift > 0.66 {
				draw_endless_stair(
					position,
					size * 0.38,
					-angle,
					pace,
					light * reality_fade(r.drift, 0.66, 0.92),
					fx.time,
				)
			}
		}
	}
	draw_alignment({width * 0.5, height * 0.19}, scale, pace, fx)
}
