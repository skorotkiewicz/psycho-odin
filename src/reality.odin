package main

import "core:math"
import rl "vendor:raylib"

// One step per processed audio slice, independent of frame rate. Drift is
// visual only: neither the steering model nor the drift score uses it.
Reality_State :: struct {
	previous, drift, recent: f32,
	next_chance:             int,
	encounter:               Encounter,
}

Formation :: enum {
	None,
	Constellation,
	Iris,
	Wings,
	Crown,
}

Encounter :: struct {
	kind:               Formation,
	start, duration:    int,
	side, tilt, extent: f32,
}

// One roll per two movements at most. A missed opportunity stays missed;
// a dense run of kicks must not turn it into a guaranteed encounter.
encounter_step :: proc(
	next: ^Reality_State,
	index: int,
	song_id: u64,
	config: Game_Config,
	section: i32,
) {
	random := (song_id ~ u64(index)) * 0x9e3779b97f4a7c15
	random = (random ~ (random >> 32)) * 0xd6e8feb86659fd93
	next.next_chance = index + 2 * TRACK_SECTION_LENGTH
	if (random >> 56) >= 96 do return

	// The tallest ridges are about 15 slices ahead at the peak. Only
	// select them if that part of this movement actually draws terrain.
	terrain :=
		!is_roll(section) && section != SPIRAL && (section != TUNNEL || !config.kaleidoscope)
	options: [4]Formation
	count := 0
	for kind in ([?]Formation{.Constellation, .Iris, .Wings, .Crown}) {
		if kind == next.encounter.kind do continue
		if kind == .Iris && !config.kaleidoscope do continue
		if kind == .Wings && !config.impossible_geometry do continue
		if kind == .Crown && (!terrain || index % TRACK_SECTION_LENGTH > 24) do continue
		options[count] = kind
		count += 1
	}
	if count == 0 do return
	next.encounter = {
		kind     = options[int((random >> 32) % u64(count))],
		start    = index,
		duration = 28 + int((random >> 24) % 21),
		side     = 1 if random & 1 == 0 else -1,
		tilt     = f32((random >> 8) & 255) / 255 - 0.5,
		// Occasionally stop short of the symmetry that completes the illusion.
		extent   = 0.52 if random & 6 == 0 else 1,
	}
	next.next_chance = index + 380 + int((random >> 40) % 301)
}

reality_step :: proc(
	state: Reality_State,
	node: Track_Node,
	index, streak: int,
	song_id: u64,
	config: Game_Config,
) -> Reality_State {
	next := state
	next.previous = state.drift
	intensity := node.energy * 0.48 + node.activity * 0.32 + node.pace * 0.20
	chain := clamp(f32(streak) / PSYCHO_STREAK, 0, 1)
	target := clamp((intensity - 0.16) * (1.55 + 0.60 * chain), 0, 1)
	// Ease in over a phrase. A break between kicks isn't a return to normal.
	rate := f32(0.065) if target > state.drift else f32(0.033)
	next.drift += (target - state.drift) * rate
	if next.drift < 0.001 do next.drift = 0
	// Compare the attack with the preceding music, not the synthetic pickup beat.
	weight := visual_weight(node)
	next.recent += (weight - state.recent) * 0.08
	if config.pareidolia &&
	   config.reality_drift &&
	   !config.reduced_motion &&
	   index >= state.next_chance &&
	   next.drift > 0.5 &&
	   node.onset >= 0.6 &&
	   weight - state.recent > 0.2 {
		encounter_step(&next, index, song_id, config, node.section)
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
	event := state.encounter
	if config.pareidolia && event.kind != .None {
		t := (f32(current - event.start) + fraction) / f32(event.duration)
		if t > 0 && t < 1 {
			fx.kind, fx.side, fx.tilt = event.kind, event.side, event.tilt
			fx.age = t * f32(event.duration) * STEP
			// No plateau or cut: approach, pass through, then separate again.
			fx.pull =
				event.extent *
				reality_fade(1 - abs(2 * t - 1), 0, 1) *
				reality_fade(drift, 0.15, 0.5)
		}
	}
	return fx
}

Reality_Visuals :: struct {
	drift, light, fold:    f32,
	kind:                  Formation,
	pull, side, tilt, age: f32,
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
			light := r.light * r.fold
			if r.kind == .Wings {
				// The two continuing stair loops almost meet, like folded wings.
				position.x +=
					(width * (0.5 + r.tilt * 0.31) + side * scale * 0.17 - position.x) * r.pull
				position.y += (height * (0.24 + side * r.tilt * 0.09) - position.y) * r.pull
				// Mirror the triangles without winding through accumulated rotations.
				// Pick the shortest path once at entry, not on each frame:
				// crossing ±π mid-turn would otherwise reverse the rotation.
				travel := side * r.age * 0.105
				angle += (wrapped_angle_delta(side * 0.59, angle - travel) - travel) * r.pull
			}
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
}
