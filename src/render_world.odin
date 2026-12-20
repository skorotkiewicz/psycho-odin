package main

import "core:math"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

street_bulb_radius :: proc(rhythm_pulse: f32) -> f32 {
	return 0.60 + clamp(rhythm_pulse, 0, 1) * 0.40
}

street_bulb_aura_alpha :: proc(rhythm_pulse: f32) -> u8 {
	return 128 + u8(clamp(rhythm_pulse, 0, 1) * 112)
}

Rhythm_Kick :: struct {
	impact, rebound: f32,
}

Rhythm_Push :: struct {
	impact, rebound, velocity: f32,
}

Rhythm_Motion :: struct {
	kick: Rhythm_Kick,
	push: Rhythm_Push,
}

SHIP_ECHO_BEAT_THRESHOLD :: f32(0.16)
SHIP_ECHO_LAYERS :: 3

Ship_Echo_Response :: struct {
	strength, spread, depth: f32,
}

Ship_Echo_Layer :: struct {
	lateral_offset, depth_offset, scale: f32,
}

ship_echo_response :: proc(beat_strength, pace: f32) -> Ship_Echo_Response {
	normalized := clamp(
		(beat_strength - SHIP_ECHO_BEAT_THRESHOLD) / (1 - SHIP_ECHO_BEAT_THRESHOLD),
		0,
		1,
	)
	strength := normalized * normalized * (3 - 2 * normalized)
	reach := f32(math.sqrt(f64(strength)))
	clamped_pace := clamp(pace, 0, 1)
	return {
		strength = strength,
		spread = reach * (0.75 + clamped_pace * 0.85),
		depth = reach * (0.55 + clamped_pace * 0.45),
	}
}

ship_echo_layer :: proc(echo: Ship_Echo_Response, layer: int) -> Ship_Echo_Layer {
	layer_f := f32(clamp(layer, 1, SHIP_ECHO_LAYERS))
	spread_scale := 0.65 + (layer_f - 1) * 0.35
	depth_scale := 0.65 + (layer_f - 1) * 0.40
	return {
		lateral_offset = echo.spread * spread_scale,
		depth_offset = -layer_f * 0.18 - echo.depth * depth_scale,
		scale = 0.92 - (layer_f - 1) * 0.10,
	}
}

ship_echo_rhythm_strength :: proc(rhythm: Rhythm_Motion) -> f32 {
	impact := max(rhythm.kick.impact, rhythm.push.impact)
	rebound := max(rhythm.kick.rebound * 1.5, max(0, rhythm.push.rebound) * 2.6)
	return clamp(max(impact, rebound), 0, 1)
}

rhythm_kick_response :: proc(accent, bass, fraction, visual_strength: f32) -> Rhythm_Kick {
	phase := clamp(fraction, 0, 1)
	strength := clamp(visual_strength, 0, 1)
	power := clamp(accent, 0, 1) * (0.72 + clamp(bass, 0, 1) * 0.42) * strength
	power = clamp(power, 0, 1)
	remaining := 1 - phase
	return {
		impact = power * remaining * remaining * remaining,
		rebound = power * f32(math.sin(f64(phase * f32(math.PI)))) * remaining,
	}
}

rhythm_impulse_strength :: proc(accent, bass, visual_strength: f32) -> f32 {
	strength := clamp(visual_strength, 0, 1)
	power := clamp(accent, 0, 1) * (0.72 + clamp(bass, 0, 1) * 0.42) * strength
	return clamp(power, 0, 1)
}

rhythm_push_visual :: proc(push: Rhythm_Push, visual_strength: f32) -> Rhythm_Push {
	strength := clamp(visual_strength, 0, 1)
	return {
		impact = push.impact * strength,
		rebound = push.rebound * strength,
		velocity = push.velocity * strength,
	}
}

rhythm_push_step :: proc(
	push: Rhythm_Push,
	impulse, delta_time: f32,
	active: bool,
) -> Rhythm_Push {
	if !active || delta_time <= 0 {
		return push
	}

	dt := clamp(delta_time, 0, 0.05)
	next := push
	next.impact = max(0, next.impact - dt * 5.4)
	force := clamp(impulse, 0, 1)
	if force > 0 {
		next.impact = max(next.impact, force)
		// Velocity accumulation lets consecutive strong beats genuinely shove the
		// craft instead of restarting the same canned animation every track slice.
		next.velocity = clamp(next.velocity + force * 4.2, -4.5, 6.2)
	}

	acceleration := -next.rebound * 52 - next.velocity * 8.5
	next.velocity = clamp(next.velocity + acceleration * dt, -4.5, 6.2)
	next.rebound = clamp(next.rebound + next.velocity * dt, -0.12, 0.42)
	if next.impact < 0.0005 do next.impact = 0
	if abs(next.rebound) < 0.0005 && abs(next.velocity) < 0.0005 {
		next.rebound, next.velocity = 0, 0
	}
	return next
}

draw_ship_echo_edge :: proc(start, end: rl.Vector3, scale: f32, color: rl.Color) {
	thickness := 0.020 * scale
	rl.DrawCylinderEx(start, end, thickness, thickness, 4, color)
}

draw_ship_echo_ghost :: proc(
	ship_x, ship_y, ship_z, base_bank, wing_tilt, scale: f32,
	fill_color, wire_color: rl.Color,
) {
	wing_width := 1.48 * scale
	nose := rl.Vector3{ship_x, ship_y, ship_z + 1.22 * scale}
	center := rl.Vector3{ship_x, ship_y, ship_z + 0.02 * scale}
	tail := rl.Vector3{ship_x, ship_y, ship_z - 0.46 * scale}
	left := rl.Vector3 {
		ship_x - wing_width,
		ship_y - 0.20 * scale + base_bank * wing_width + wing_tilt * scale,
		ship_z - 0.34 * scale,
	}
	right := rl.Vector3 {
		ship_x + wing_width,
		ship_y - 0.20 * scale - base_bank * wing_width - wing_tilt * scale,
		ship_z - 0.34 * scale,
	}

	rl.DrawTriangle3D(nose, left, center, fill_color)
	rl.DrawTriangle3D(nose, center, right, fill_color)
	draw_ship_echo_edge(nose, left, scale, wire_color)
	draw_ship_echo_edge(left, tail, scale, wire_color)
	draw_ship_echo_edge(tail, right, scale, wire_color)
	draw_ship_echo_edge(right, nose, scale, wire_color)
	draw_ship_echo_edge(tail, nose, scale, wire_color)
	cockpit := rl.Vector3{ship_x, ship_y + 0.24 * scale, ship_z + 0.30 * scale}
	rl.DrawSphere(cockpit, 0.30 * scale, fill_color)
	rl.DrawSphereWires(cockpit, 0.34 * scale, 6, 6, wire_color)
}

draw_ship_echoes :: proc(ship_x, ship_y, ship_z, base_bank, wing_tilt, pace, beat_strength: f32) {
	echo := ship_echo_response(beat_strength, pace)
	if echo.strength <= 0 do return

	rl.BeginBlendMode(.ADDITIVE)
	defer rl.EndBlendMode()
	visibility := f32(math.sqrt(f64(echo.strength)))
	// Draw the oldest ghosts first so their transparent silhouettes layer cleanly.
	for echo_index in 0 ..< SHIP_ECHO_LAYERS {
		layer := SHIP_ECHO_LAYERS - echo_index
		layer_f := f32(layer)
		geometry := ship_echo_layer(echo, layer)
		ghost_z := ship_z + geometry.depth_offset
		wire_alpha := u8(clamp(visibility * (190 - (layer_f - 1) * 24), 0, 255))
		fill_alpha := u8(clamp(echo.strength * (70 - (layer_f - 1) * 10), 0, 255))

		for side in -1 ..= 1 {
			if side == 0 do continue
			ghost_x := ship_x + f32(side) * geometry.lateral_offset
			fill_color := pace_color(pace, 1, fill_alpha)
			wire_color := pace_color(pace, 1, wire_alpha)
			if side > 0 {
				fill_color = pace_opposite_color(pace, 1, fill_alpha)
				wire_color = pace_opposite_color(pace, 1, wire_alpha)
			}
			draw_ship_echo_ghost(
				ghost_x,
				ship_y,
				ghost_z,
				base_bank,
				wing_tilt,
				geometry.scale,
				fill_color,
				wire_color,
			)
		}
	}
}

PSYCHO_SHADER :: `#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
uniform float time;
uniform float energy;
uniform float pulse;
uniform float amount;

void main() {
    vec2 p = fragTexCoord - 0.5;
    float radius = length(p);
    float wave = sin(fragTexCoord.y*19.0 + time*1.3) * 0.0035 * amount * (0.25 + energy);
    vec2 uv = fragTexCoord + vec2(wave + p.y*p.x*0.018*amount, sin(radius*28.0-time)*0.0015*amount);
    float split = (0.0015 + pulse*0.0045) * amount * smoothstep(0.12, 0.48, radius);
    vec3 color;
    color.r = texture(texture0, uv + vec2(split, 0.0)).r;
    color.g = texture(texture0, uv).g;
    color.b = texture(texture0, uv - vec2(split, 0.0)).b;
    float vignette = 1.0 - smoothstep(0.18, 0.82, radius);
    float scan = 0.96 + 0.04*sin(fragTexCoord.y*900.0);
    finalColor = vec4(color * (0.72 + 0.28*vignette) * scan, 1.0) * colDiffuse * fragColor;
}`

draw_street_bulb :: proc(position: rl.Vector3, pace, rhythm_pulse: f32) {
	pulse := clamp(rhythm_pulse, 0, 1)
	radius := street_bulb_radius(pulse)
	glow_color := pace_opposite_color(pace, 1, 255)
	aura_color := pace_opposite_color(pace, 1, street_bulb_aura_alpha(pulse))
	wire_color := pace_opposite_color(pace, 0.88, 235)
	rl.DrawSphere(position, radius + 0.34 + pulse * 0.16, aura_color)
	rl.DrawSphere(position, radius, glow_color)
	rl.DrawSphereWires(position, radius + 0.07, 7, 7, wire_color)
}

ride_camera :: proc(
	nodes: []Track_Node,
	current: int,
	fraction, player_lane, steer_lean, shake_x, shake_y: f32,
	rhythm: Rhythm_Motion,
) -> rl.Camera3D {
	playhead := f32(current) + fraction
	base := road_sample(nodes, playhead)
	pace := base.pace
	pace_curve := pace * pace * (3 - 2 * pace)
	near_look := local_road(base, road_sample(nodes, playhead + 8)).center
	far_look := local_road(base, road_sample(nodes, playhead + 18 + pace * 8)).center
	preview := local_vector(base, road_sample(nodes, playhead + 10).forward)
	turn_preview := clamp(preview.x, -0.7, 0.7)
	pitch_preview := clamp(preview.y, -0.45, 0.45)
	// A distant point can be on the other side of a bend. Keep the next
	// few beats in front instead of aiming across the inside of the turn.
	tight_turn := clamp((abs(turn_preview) - 0.35) / 0.35, 0, 1)
	far_look.x += (near_look.x - far_look.x) * tight_turn
	camera_bank := clamp(base.bank * 0.65 + steer_lean * 0.035, -0.38, 0.38)
	player_x := lane_position(base.width, player_lane)
	// A chase camera should lag the route. Fully aiming at the far centerline mathematically
	// cancels the yaw/pitch that the player needs to see in order to feel the rollercoaster.
	target_x := clamp(near_look.x * 0.10 + far_look.x * 0.18, -6, 6) + player_x * 0.06
	target_y := clamp(near_look.y * 0.08 + far_look.y * 0.14, -24, 4)
	// Using the full far Z here would dilute X/Y as fast nodes spread farther apart.
	target_z := max(24, near_look.z * 0.10 + far_look.z * 0.18)
	turn_fov := min(11, abs(turn_preview) * 24)
	pitch_fov := min(8, abs(pitch_preview) * 24)
	camera_ground_y := -(player_x * 0.72) * base.bank
	base_camera_y := max(
		CHASE_CAMERA_MIN_Y,
		camera_ground_y +
		2.55 +
		clamp(-base.forward.y * 3, 0, 1.1) +
		abs(turn_preview) * 0.8 +
		abs(pitch_preview) * 1.2 +
		shake_y,
	)
	camera_y := max(
		CHASE_CAMERA_MIN_Y,
		base_camera_y + rhythm.kick.rebound * 0.14 + max(0, rhythm.push.rebound) * 0.32,
	)
	camera_z := CHASE_CAMERA_Z + rhythm.kick.impact * 0.30 + rhythm.push.impact * 0.62
	return {
		position = {player_x * 0.72 + shake_x, camera_y, camera_z},
		target = {target_x, target_y + 0.05, target_z},
		up = {camera_bank, 1, 0},
		fovy = 66 +
		pace_curve * 18 +
		turn_fov +
		pitch_fov +
		rhythm.kick.impact * 2.8 +
		rhythm.push.impact * 4.8,
		projection = .PERSPECTIVE,
	}
}

// The open arch stays upright relative to the landscape. Its two bright
// tips give the player a reference as the lanes roll around the tangent.
draw_roll_arch :: proc(frame: Road_Frame, index: int, section: i32, pulse: f32) {
	angle := f64(roll_angle(index, section))
	side := frame.side * f32(math.cos(angle)) + frame.up * f32(math.sin(angle))
	up := rl.Vector3CrossProduct(frame.forward, side)
	radius := frame.width * 2.1
	color := pace_opposite_color(frame.pace, 0.85 + 0.15 * pulse, 215)
	previous: rl.Vector3
	for step in 0 ..= 24 {
		theta := (f64(step) / 24 * 1.5 - 0.25) * math.PI
		point := frame.center + radius * (side * f32(math.cos(theta)) + up * f32(math.sin(theta)))
		if step > 0 do rl.DrawCylinderEx(previous, point, 0.065, 0.065, 4, color)
		if step == 0 || step == 24 do rl.DrawSphere(point, 0.22 + 0.14 * pulse, rl.WHITE)
		previous = point
	}
}

draw_road_strip :: proc(near, far: Road_Frame, node: Track_Node, marked: bool, rail_light: f32) {
	near_width, far_width := near.width, far.width
	left := road_point(near, -near_width)
	right := road_point(near, near_width)
	next_left := road_point(far, -far_width)
	next_right := road_point(far, far_width)
	surface_value := clamp(0.12 + node.pace * 0.10 + node.energy * 0.09 + node.mid * 0.06, 0, 0.82)
	// Shade each lane independently: this makes steering and traffic readable at speed.
	for lane_i in 0 ..< 3 {
		near_left_offset := -near_width + f32(lane_i) * near_width * 2 / 3
		near_right_offset := -near_width + f32(lane_i + 1) * near_width * 2 / 3
		far_left_offset := -far_width + f32(lane_i) * far_width * 2 / 3
		far_right_offset := -far_width + f32(lane_i + 1) * far_width * 2 / 3
		lane_left := road_point(near, near_left_offset)
		lane_right := road_point(near, near_right_offset)
		lane_next_left := road_point(far, far_left_offset)
		lane_next_right := road_point(far, far_right_offset)
		lane_lift: f32
		if lane_i == 1 do lane_lift = 0.045
		lane_color := pace_color(node.pace, surface_value + lane_lift, 225)
		rl.DrawTriangle3D(lane_left, lane_next_left, lane_right, lane_color)
		rl.DrawTriangle3D(lane_right, lane_next_left, lane_next_right, lane_color)
	}

	rail_color := pace_color(node.pace, 0.78 + node.pace * 0.2, 245)
	if rail_light > 0 {
		rail_color = rl.ColorLerp(rail_color, rl.WHITE, rail_light)
	}
	thickness := 0.045 + 0.06 * rail_light
	rl.DrawCylinderEx(left, next_left, thickness + node.pace * 0.025, thickness, 5, rail_color)
	rl.DrawCylinderEx(right, next_right, thickness + node.pace * 0.025, thickness, 5, rail_color)
	if marked {
		for lane_mark in -1 ..= 1 {
			if lane_mark == 0 do continue
			mark := f32(lane_mark) * near_width / 3
			next_mark := f32(lane_mark) * far_width / 3
			rl.DrawLine3D(
				road_point(near, mark, 0.055),
				road_point(far, next_mark, 0.055),
				rl.Color{205, 225, 255, 225},
			)
		}
	}
}

draw_ride :: proc(
	nodes: []Track_Node,
	current: int,
	fraction, player_lane, steer_lean, pulse, shake: f32,
	rhythm: Rhythm_Motion,
	overdrive: f32,
	fx: Visual_Score,
) {
	playhead := f32(current) + fraction
	base := road_sample(nodes, playhead)
	base_bank := base.bank
	shake_x := f32(math.sin(rl.GetTime() * 61)) * shake * 0.24
	shake_y := f32(math.sin(rl.GetTime() * 47)) * shake * 0.18
	pace := base.pace
	pace_curve := pace * pace * (3 - 2 * pace)
	player_x := lane_position(base.width, player_lane)
	camera := ride_camera(
		nodes,
		current,
		fraction,
		player_lane,
		steer_lean,
		shake_x,
		shake_y,
		rhythm,
	)
	rl.BeginMode3D(camera)
	if fx.strength > 0 {
		rlgl.DisableDepthTest()
		draw_environment(nodes, playhead, base, fx)
		rlgl.EnableDepthTest()
	}

	closed_track := track_is_closed(nodes)
	unique_nodes := len(nodes)
	if closed_track do unique_nodes -= 1
	visible_segments := min(100, max(0, len(nodes) - 1 - current))
	if closed_track do visible_segments = min(100, unique_nodes)
	render_segments := visible_segments
	if render_segments > 0 do render_segments += 1
	rear_near_position := road_near_sample_position(nodes, playhead, base)
	near := local_road(base, road_sample(nodes, rear_near_position))
	for render_segment in 0 ..< render_segments {
		course_segment := max(0, render_segment - 1)
		is_rear_skirt := render_segment == 0
		i := current + course_segment
		if closed_track do i %= unique_nodes
		node := nodes[i]
		far_position := f32(current + course_segment + 1)
		if is_rear_skirt do far_position = playhead
		far := local_road(base, road_sample(nodes, far_position))
		kick_wave := max(0, 1 - abs(far_position - playhead - fx.kick_age * 27) / 3)
		rail_light := fx.strength * min(1, fx.build + fx.release + kick_wave * fx.kick * 2)
		// Keep subdivision points fixed to the song, not the moving playhead.
		// Only the surface is subdivided; traffic and scenery stay on their slice.
		steps := 1
		if course_segment < 16 do steps = 6
		else if course_segment < 36 do steps = 3
		for part in 1 ..< steps {
			t := f32(part) / f32(steps)
			position := far_position - 1 + t
			if is_rear_skirt {
				position = rear_near_position + (playhead - rear_near_position) * t
			} else if position <= playhead {
				continue
			}
			middle := local_road(base, road_sample(nodes, position))
			draw_road_strip(near, middle, node, i % 2 == 0, rail_light)
			near = middle
		}
		draw_road_strip(near, far, node, i % 2 == 0, rail_light)
		far_width := far.width
		// Keep scenery anchored to a fixed slice, not the moving front of the skirt.
		if is_rear_skirt {
			near = far
			continue
		}
		// The road wraps at the seam, but traffic belongs to this playthrough only.
		// Draw on the far edge until the exact slice where collision is scored.
		object_i := current + course_segment + 1
		if object_i < len(nodes) && nodes[object_i].kind != 0 {
			traffic := nodes[object_i]
			object := road_point(far, lane_position(traffic.width, f32(traffic.lane)), 0.75)
			if traffic.kind == PICKUP {
				pickup_colors := [3]rl.Color {
					{255, 75, 90, 255},
					{60, 235, 255, 255},
					{205, 85, 255, 255},
				}
				orb_color := pickup_colors[clamp(traffic.tone, 0, 2)]
				rl.DrawSphere(object, 0.24 + traffic.beat * 0.3, orb_color)
				rl.DrawSphereWires(object, 0.55 + traffic.beat * 0.35, 7, 7, rl.WHITE)
			} else if traffic.kind == HAZARD {
				rl.DrawCube(object, 1.25, 1.35, 1.25, rl.Color{245, 40, 72, 235})
				rl.DrawCubeWires(object, 1.55, 1.65, 1.55, rl.Color{255, 190, 60, 255})
			} else if traffic.kind == SHIELD {
				rl.DrawSphere(object, 0.62, rl.Color{70, 255, 145, 255})
				rl.DrawSphereWires(object, 0.9, 8, 8, rl.WHITE)
			} else {
				rl.DrawCube(object, 0.85, 0.85, 0.85, rl.Color{255, 215, 45, 255})
				rl.DrawCubeWires(object, 1.25, 1.25, 1.25, rl.WHITE)
			}
		}

		i = (i + 1) % unique_nodes
		node = nodes[i]
		if node.section == DROP && i % 7 == 0 {
			tower_color := pace_color(node.pace, 0.38 + node.energy * 0.36, 180)
			for side in ([?]f32{-1, 1}) {
				top := road_point(far, side * far_width) + far.side * (side * 2.5)
				rl.DrawCylinderEx(top - far.up * 7, top, 0.85, 0.85, 4, tower_color)
			}
		}
		if is_roll(node.section) && i % 4 == 0 {
			draw_roll_arch(far, i, node.section, max(rhythm.kick.impact, rhythm.push.impact))
		}
		if i % 6 == 0 && !is_roll(node.section) {
			panel_height := 1.5 + node.energy * 3.5 + node.pace * 1.8
			panel_color := pace_color(node.pace, 0.34 + node.pace * 0.35, 135)
			lamp_pulse := max(rhythm.kick.impact, rhythm.push.impact)
			for side in ([?]f32{-1, 1}) {
				foot := road_point(far, side * far_width) + far.side * (side * 1.25)
				top := foot + far.up * (panel_height * 0.88)
				rl.DrawCylinderEx(foot, top, 0.22, 0.22, 4, panel_color)
				bulb := top + far.up * 0.12
				draw_lamp_petals(far, bulb, side, far_position - playhead, fx)
				draw_street_bulb(bulb, node.pace, lamp_pulse)
			}
		}
		if i % 5 == 0 {
			star_x := f32(((i * 73) % 31) - 15) * 1.6
			star_y := f32(((i * 47) % 17) - 3) * 1.2
			star_color := pace_color(node.pace, 0.62 + node.high * 0.35, 180)
			star := far.center + far.side * star_x + far.up * star_y
			rl.DrawSphere(star, 0.035 + node.high * 0.08, star_color)
			if node.pace > 0.32 {
				rl.DrawLine3D(star, star - far.forward * (2 + node.pace * 8), star_color)
			}
		}
		near = far
	}

	ship_x := player_x
	ship_y :=
		0.38 -
		ship_x * base_bank -
		rhythm.kick.impact * 0.10 +
		rhythm.kick.rebound * 0.28 +
		rhythm.push.rebound * 0.82
	ship_z := rhythm.push.impact * 0.18 + rhythm.push.rebound * 0.78
	ship_color := pace_color(
		max(0.48, pace + pulse * 0.18 + rhythm.kick.impact * 0.10 + rhythm.push.impact * 0.07),
		1,
	)
	wing_tilt := steer_lean * 0.24
	trail_count := 9 + int(pace_curve * 14)
	trail_spacing := 0.52 + pace * 0.28 + rhythm.kick.impact * 0.22 + rhythm.push.impact * 0.42
	for trail in 1 ..= trail_count {
		alpha := u8(max(7, 125 / trail))
		trail_color := pace_color(pace, 1, alpha)
		trail_point := rl.Vector3 {
			ship_x + steer_lean * f32(trail) * 0.018,
			ship_y,
			ship_z - f32(trail) * trail_spacing,
		}
		rl.DrawSphere(trail_point, 0.29 / f32(trail) + 0.05, trail_color)
	}
	if overdrive > 0 do draw_ship_echoes(ship_x, ship_y, ship_z, base_bank, wing_tilt, pace, ship_echo_rhythm_strength(rhythm))
	body_back := rl.Vector3{ship_x, ship_y, ship_z - 0.45}
	body_front := rl.Vector3{ship_x, ship_y, ship_z + 2.0}
	rl.DrawCylinderEx(body_back, body_front, 0.56, 0.08, 8, pace_color(pace, 0.46))
	rl.DrawCylinderWiresEx(body_back, body_front, 0.56, 0.08, 8, rl.Color{235, 245, 255, 230})
	ship_nose := rl.Vector3{ship_x, ship_y, ship_z + 1.22}
	ship_center := rl.Vector3{ship_x, ship_y, ship_z + 0.02}
	ship_left := rl.Vector3 {
		ship_x - 1.48,
		ship_y - 0.20 + base_bank * 1.48 + wing_tilt,
		ship_z - 0.34,
	}
	ship_right := rl.Vector3 {
		ship_x + 1.48,
		ship_y - 0.20 - base_bank * 1.48 - wing_tilt,
		ship_z - 0.34,
	}
	rl.DrawTriangle3D(ship_nose, ship_left, ship_center, ship_color)
	rl.DrawTriangle3D(ship_nose, ship_center, ship_right, ship_color)
	for side in -1 ..= 1 {
		if side == 0 do continue
		pod_x := ship_x + f32(side) * 0.55
		pod_y := ship_y - f32(side) * (base_bank * 0.55 + wing_tilt * 0.35)
		pod_back := rl.Vector3{pod_x, pod_y, ship_z - 0.46}
		pod_front := rl.Vector3{pod_x, pod_y, ship_z + 0.72}
		if fx.psycho > 0 {
			tail := pod_back
			for j in 1 ..= 12 {
				t := f32(j) / 12
				next :=
					pod_back +
					rl.Vector3{t * steer_lean * 0.6 + f32(side) * t * 0.3, -t * 0.25, -t * 4.5}
				ink := visual_ink(
					pace,
					fx.time * 77 + f32(side) * 90 + t * 160,
					fx.psycho * (1 - t) * 240,
				)
				rl.DrawCylinderEx(tail, next, 0.15 * (1 - t) + 0.015, 0.15 * (1 - t), 5, ink)
				tail = next
			}
		}
		rl.DrawCylinderEx(pod_back, pod_front, 0.24, 0.13, 7, pace_color(pace, 0.72))
		rl.DrawSphere(
			pod_back,
			0.22 + pace * 0.07 + rhythm.kick.impact * 0.06 + rhythm.push.impact * 0.08,
			rl.WHITE,
		)
	}
	cockpit := rl.Vector3{ship_x, ship_y + 0.24, ship_z + 0.30}
	cockpit_kick := rhythm.kick.impact * 0.05 + rhythm.push.impact * 0.07
	rl.DrawSphere(cockpit, 0.34 + pulse * 0.10 + cockpit_kick, ship_color)
	rl.DrawSphereWires(cockpit, 0.37 + pulse * 0.10 + cockpit_kick, 7, 7, rl.WHITE)
	rl.EndMode3D()
}
