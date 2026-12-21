package main

import "core:math"
import rl "vendor:raylib"

// Use the course palette for the foreground and split-complementary inks
// for the scenery. Only the brightness, never the whole screen, pulses.
visual_ink :: proc(pace, shift, opacity: f32) -> rl.Color {
	ink := rl.ColorFromHSV(wrap_hue(pace_hue(pace) + shift), 0.72, 1)
	ink.a = u8(clamp(opacity, 0, 255))
	return ink
}

polar_ray :: proc(angle: f32) -> rl.Vector2 {
	return {f32(math.cos(f64(angle))), f32(math.sin(f64(angle)))}
}

// A sky-sized rose window. Mirrored facets surround the vanishing point;
// nothing is composited over the player, traffic or HUD.
draw_visual_sky :: proc(w, h: i32, pace: f32, fx: Visual_Score) {
	if fx.strength <= 0 do return
	center := rl.Vector2{f32(w) * 0.5, f32(h) * 0.46}
	scale := f32(min(w, h))
	light := fx.strength * (1 - fx.build * 0.65)
	clock := fx.time if !fx.reduced else f32(0)
	if fx.build > 0 do rl.DrawRectangle(0, 0, w, h, rl.Color{0, 0, 10, u8(185 * fx.build * fx.strength)})
	rl.BeginBlendMode(.ADDITIVE)
	defer rl.EndBlendMode()
	if fx.kaleidoscope {
		span := scale * (0.35 + fx.mid * 0.09 - fx.build * 0.13 + fx.release * 0.17)
		span *= 1 + fx.reality.drift * 0.105 * f32(math.sin(f64(clock * 1.7)))
		// Flatten only the outside facets, leaving a round aperture inside.
		// The moving rosette stays recognizable before and after the alignment.
		rosette := center
		iris: f32
		if fx.reality.kind == .Iris {
			iris = fx.reality.pull
			rosette +=
				scale * iris * rl.Vector2{fx.reality.side * 0.20, -0.19 + fx.reality.tilt * 0.14}
		}
		for layer in 0 ..< 3 {
			spin := clock * (0.047 if layer % 2 == 0 else -0.064)
			phase := fx.phase + spin + f32(layer) * 0.21 + fx.psycho * 0.34
			tint := visual_ink(
				pace,
				54 + f32(layer) * 76 + fx.psycho * 120,
				light * (76 + fx.high * 70 + fx.psycho * 65),
			)
			inner := span * (0.36 + f32(layer) * 0.14)
			outer := span * (1.0 + f32(layer) * 0.24 + fx.bass * 0.12)
			for petal in 0 ..< fx.petals {
				step := f32(2 * math.PI) / f32(fx.petals)
				a := phase + f32(petal) * step
				ray := polar_ray(a)
				root := rosette + ray * inner * (1 - iris * 0.48)
				axis := rl.Vector2{1, 1 - iris * 0.68}
				tip := rosette + ray * axis * outer
				for sign in ([?]f32{-1, 1}) {
					elbow := rosette + polar_ray(a + sign * step * 0.40) * axis * (outer * 0.70)
					rl.DrawLineEx(root, elbow, 1.2, tint)
					rl.DrawLineEx(elbow, tip, 1.6, tint)
					if layer == 0 do rl.DrawLineEx(elbow, rosette + polar_ray(a + sign * step) * inner * (1 - iris * 0.48), 1, tint)
				}
				rl.DrawCircleGradient(
					tip,
					scale * 0.032,
					tint,
					rl.Color{tint.r, tint.g, tint.b, 0},
				)
			}
		}
	}
	if fx.reduced do return
	// At the cue the same particles that converge shoot back out. The
	// release radius starts where the contraction finished, without a cut.
	for i in 0 ..< 96 {
		r := f32((i * 83 + 7) % 101) / 101
		a := fx.phase + f32(i) * 2.39996 + clock * 0.032
		ray := polar_ray(a)
		distance := scale * (0.18 + r * 0.85) * (1 - fx.build * 0.82 + fx.release * (1 + r))
		trail := scale * (0.003 + fx.high * 0.018 + fx.release * 0.11 + fx.accent * 0.012)
		tint := visual_ink(
			pace,
			110 + r * 145,
			fx.strength * (48 + fx.high * 190 + fx.build * 105 + fx.release * 115),
		)
		rl.DrawLineEx(center + ray * distance, center + ray * (distance + trail), 1.1 + r, tint)
	}
	if fx.shockwaves {
		if fx.kick > 0.02 {
			radius := scale * (0.10 + fx.kick_age * 0.9)
			rl.DrawRing(
				center,
				radius,
				radius + 2,
				0,
				360,
				96,
				visual_ink(pace, 90, fx.strength * fx.kick * 185),
			)
		}
		if fx.release > 0 {
			radius := scale * (0.06 + fx.wave * 1.2)
			rl.DrawRing(
				center,
				radius,
				radius + scale * 0.014,
				0,
				360,
				96,
				visual_ink(pace, 165, fx.strength * fx.release * 215),
			)
		}
	}
}

// Join adjacent road frames in world space. Near the lanes keep the wire
// terrain low, then raise spectrum peaks beyond the shoulder on both sides.
draw_spectrum :: proc(
	a, b: Road_Frame,
	left, right: Track_Node,
	index: int,
	fx: Visual_Score,
	light: f32,
) {
	for sign in ([?]f32{-1, 1}) {
		prev: rl.Vector3
		for row in 0 ..= 5 {
			r := f32(row)
			points: [2]rl.Vector3
			for frame, k in ([?]Road_Frame{a, b}) {
				n := left if k == 0 else right
				band := ([?]f32{n.bass, n.mid, n.high})[row % 3]
				phase := f32(index + k) * 0.43 + fx.phase + r * 0.94
				ridge := f32(math.sin(f64(phase))) * 0.5 + 0.5
				x := sign * (frame.width + 4 + r * (3 + r))
				y := -4 + r * (1.4 + ridge * 2.3 + band * 5 + fx.mid * 1.8)
				// Shape two outer ridges into uneven horns on one side of
				// the highway. Both ends use the same world slice at each join.
				if fx.reality.kind == .Crown && sign == fx.reality.side && row >= 3 {
					z := f32(index + k) - fx.time / STEP - 15
					peaks := max(0, 1 - abs(abs(z) - 4) * 0.34)
					y += fx.reality.pull * (r - 2) * peaks * (4 + fx.reality.tilt * z * 0.35)
				}
				points[k] = frame.center + frame.side * x + frame.up * y
			}
			color := visual_ink(a.pace, 28 + r * 24, light * (120 + r * 14))
			rl.DrawLine3D(points[0], points[1], color)
			if row != 0 do rl.DrawLine3D(prev, points[0], color)
			prev = points[0]
			// At high drift, an inverted ridge closes over the sky. Reflect
			// only the far terrain, never the driveable surface or traffic.
			if row >= 2 && fx.reality.fold > 0 && light > 0.01 {
				ceiling := 58 - 14 * fx.reality.fold
				for frame, k in ([?]Road_Frame{a, b}) {
					altitude := rl.Vector3DotProduct(points[k] - frame.center, frame.up)
					points[k] += frame.up * (ceiling - 2 * altitude)
				}
				rl.DrawLine3D(
					points[0],
					points[1],
					visual_ink(a.pace, 180 + r * 14, light * fx.reality.fold * 95),
				)
			}
		}
	}
}

// Radial facets form an open jewel tunnel. The minimum radius clears all
// three lanes even at the peak of the pre-drop contraction.
draw_crystal_gate :: proc(frame: Road_Frame, index: int, fx: Visual_Score, light: f32) {
	angle := fx.phase + f32(index) * 0.083
	if !fx.reduced do angle += fx.time * 0.27
	radius := frame.width * (2.65 + fx.mid * 0.35 - fx.build * 0.5 + fx.release * 0.8)
	for petal in 0 ..< fx.petals {
		step := f32(2 * math.PI) / f32(fx.petals)
		a := angle + f32(petal) * step
		ray := polar_ray(a)
		axis := frame.side * ray.x + frame.up * ray.y
		inner := frame.center + axis * radius
		tip := frame.center + axis * (radius * 1.55)
		ink := visual_ink(frame.pace, 65 + f32((petal + index / 2) % 3) * 50, light * 224)
		for sign in ([?]f32{-1, 1}) {
			edge := polar_ray(a + sign * step * 0.5)
			corner := frame.center + (frame.side * edge.x + frame.up * edge.y) * (radius * 1.16)
			rl.DrawLine3D(inner, corner, ink)
			rl.DrawLine3D(corner, tip, ink)
		}
		rl.DrawCylinderEx(inner, tip, 0.025, 0.10, 4, ink)
	}
}

draw_environment :: proc(nodes: []Track_Node, playhead: f32, base: Road_Frame, fx: Visual_Score) {
	if fx.strength < 0.01 do return
	// Scenery is drawn first without depth writes. The physical road and
	// obstacles will occlude it even on tight spirals and inverted bends.
	rl.BeginBlendMode(.ADDITIVE)
	defer rl.EndBlendMode()
	start := int(playhead)
	a := local_road(base, road_frame(nodes, start))
	for i in start ..< min(start + 36, len(nodes) - 1) {
		b := local_road(base, road_frame(nodes, i + 1))
		light := fx.strength * (1 - fx.build * 0.55) * clamp((36 - (f32(i) - playhead)) / 16, 0, 1)
		if fx.kaleidoscope && fx.psycho > 0 && nodes[i].section != TUNNEL && i % 4 == 0 {
			draw_crystal_gate(a, i, fx, light * fx.psycho)
		}
		if fx.kaleidoscope && nodes[i].section == TUNNEL && i % 2 == 0 {
			draw_crystal_gate(a, i, fx, light)
		} else if nodes[i].section == SPIRAL || is_roll(nodes[i].section) {
			// Twin luminous strands braid around, never through, the lane envelope.
			phase := fx.phase + f32(i) * 0.29
			if !fx.reduced do phase += fx.time * 0.54
			p, q := polar_ray(phase), polar_ray(phase + 0.29)
			radius := 13 + fx.mid * 3 - fx.build * 3 + fx.release * 6
			for sign in ([?]f32{-1, 1}) {
				from := a.center + (a.side * p.x + a.up * p.y) * (sign * radius)
				to := b.center + (b.side * q.x + b.up * q.y) * (sign * radius)
				tint := visual_ink(a.pace, 110 + sign * 65, light * 200)
				rl.DrawCylinderEx(from, to, 0.09, 0.09, 5, tint)
				rl.DrawLine3D(from + a.up * 0.65, to + b.up * 0.65, tint)
			}
		} else if nodes[i].section != TUNNEL || !fx.kaleidoscope {
			draw_spectrum(a, b, nodes[i], nodes[i + 1], i, fx, light)
		}
		a = b
	}
}

// The bulb is the flower's centre. Wrap six faceted petals around it in
// the same plane as the street lamp, even on sharply banked roads.
draw_lamp_petals :: proc(
	frame: Road_Frame,
	center: rl.Vector3,
	side, distance: f32,
	fx: Visual_Score,
) {
	if fx.bloom <= 0 || distance >= 36 do return
	fade := clamp((36 - distance) / 16, 0, 1)
	light := fx.strength * fx.bloom * fade
	if light < 0.015 do return
	// Grow outwards, not across the playable lanes. The inner tip can
	// reach the shoulder (1.25 units from the pole) but never beyond it.
	for i in 0 ..< 6 {
		ray := polar_ray(f32(i) * (math.PI / 3) + math.PI / 6)
		axis := frame.side * ray.x + frame.up * ray.y
		across := frame.up * ray.x - frame.side * ray.y
		length := 0.72 + fx.bloom * (1.28 + fx.psycho * 0.32)
		if ray.x * side < 0 do length = min(length, 1.25)
		tip := center + axis * length
		base := center + axis * 0.53
		fold := center + axis * (length * 0.74) + frame.forward * (0.36 * (1 - fx.bloom))
		wing := across * (length * 0.25 * fx.bloom)
		shift := 125 + f32(i % 2) * 94 + fx.high * 38 + fx.psycho * 80
		petal := visual_ink(frame.pace, shift, light * 200)
		edge := visual_ink(frame.pace, shift + 27, light * 320)
		rl.DrawTriangle3D(base, fold + wing, tip, petal)
		rl.DrawTriangle3D(base, tip, fold - wing, edge)
		for sign in ([?]f32{-1, 1}) {
			rl.DrawLine3D(base, fold + wing * sign, edge)
			rl.DrawLine3D(fold + wing * sign, tip, edge)
		}
		rl.DrawLine3D(base, tip, rl.Color{255, 244, 255, u8(light * 220)})
	}
}
