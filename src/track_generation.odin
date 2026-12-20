package main

import "core:math"

ROAD_STEP :: f32(5.5)
TRACK_SECTION_LENGTH :: 64
TRACK_SECTION_KIND_COUNT :: 8
TRACK_MIN_SPEED_PERCENT :: f32(52)
TRACK_SPEED_RANGE_PERCENT :: f32(275)
TRACK_MAX_SPEED_PERCENT :: TRACK_MIN_SPEED_PERCENT + TRACK_SPEED_RANGE_PERCENT
TRACK_HEADING_BLEND :: f32(0.20)

SPIRAL_MIN_MID :: f32(0.28)
SPIRAL_MIN_PACE :: f32(0.40)
SPIRAL_BASS_DOMINANCE :: f32(1.25)
SPIRAL_HIGH_DOMINANCE :: f32(2.0)
SPIRAL_TURN_RADIANS_PER_NODE :: f32(2 * math.PI / TRACK_SECTION_LENGTH)
SPIRAL_RECOVERY_MIN_NODES :: 16

track_speed_multiplier :: proc(pace: f32, speed_limit: int = -1) -> f32 {
	p := clamp(pace, 0, 1)
	pace_curve := p * p * (3 - 2 * p)
	multiplier := (TRACK_MIN_SPEED_PERCENT + pace_curve * TRACK_SPEED_RANGE_PERCENT) / 100
	if speed_limit >= 0 {
		normalized_limit := clamp(
			speed_limit,
			int(TRACK_MIN_SPEED_PERCENT),
			int(TRACK_MAX_SPEED_PERCENT),
		)
		multiplier = min(multiplier, f32(normalized_limit) / 100)
	}
	return multiplier
}

track_speed_percent :: proc(pace: f32, speed_limit: int = -1) -> f32 {
	return track_speed_multiplier(pace, speed_limit) * 100
}

PICKUP :: i32(1)
HAZARD :: i32(2)
SHIELD :: i32(3)
BOOST :: i32(4)

CLIMB :: i32(0)
DROP :: i32(1)
SLALOM :: i32(2)
TUNNEL :: i32(3)
SPIRAL :: i32(4)
CORKSCREW :: i32(5)
WAVE :: i32(6)
INVERSION :: i32(7)

is_roll :: proc(section: i32) -> bool {
	return section == CORKSCREW || section == INVERSION
}

ROLL_COOLDOWN :: 4 * TRACK_SECTION_LENGTH

GATE :: i32(1)
ARCH :: i32(2)
PORTAL :: i32(3)
RAMP :: i32(4)

Track_Node :: struct {
	bass, mid, high:  f32,
	energy, onset:    f32,
	tempo, activity:  f32,
	pace, width:      f32,
	curve_x, curve_y: f32,
	curve_z, heading: f32,
	pitch:            f32,
	distance:         f32,
	beat:             f32,
	lane:             i32,
	kind, tone:       i32,
	section, feature: i32,
}

track_section_for_music :: proc(bass, mid, high, pace: f32) -> i32 {
	if mid >= SPIRAL_MIN_MID &&
	   pace >= SPIRAL_MIN_PACE &&
	   mid >= bass * SPIRAL_BASS_DOMINANCE &&
	   mid >= high * SPIRAL_HIGH_DOMINANCE {
		return SPIRAL
	}
	if high > bass && high > mid * 0.28 do return TUNNEL
	if pace < 0.32 do return CLIMB
	if bass >= mid && bass >= high do return DROP
	return SLALOM
}

spiral_heading_target :: proc(heading, direction: f32) -> f32 {
	return heading + clamp(direction, -1, 1) * SPIRAL_TURN_RADIANS_PER_NODE / TRACK_HEADING_BLEND
}

spiral_pitch_base :: proc(phase: f32) -> f32 {
	p := clamp(phase, 0, 1)
	return 0.055 + p * 0.060
}

compose_track :: proc(nodes: []Track_Node, song_seed: u32, speed_limit: int = -1) {
	count := len(nodes)
	// Third pass composes six-second musical movements into a true 3D centerline.
	center_x, center_y, center_z, heading, pitch, distance: f32
	section, previous_section := CLIMB, CLIMB
	section_direction: f32 = 1
	next_roll := TRACK_SECTION_LENGTH
	hold_roll := false
	for node_i in 0 ..< count {
		node := &nodes[node_i]
		section_start := (node_i / TRACK_SECTION_LENGTH) * TRACK_SECTION_LENGTH
		if node_i % TRACK_SECTION_LENGTH == 0 {
			previous_section = section
			if previous_section == SPIRAL {
				// A full revolution is orientation-equivalent to zero; wrapping here keeps
				// the following section from numerically unwinding the completed coil.
				heading = wrapped_angle_delta(heading, 0)
			}
			end := min(count, node_i + TRACK_SECTION_LENGTH)
			bass, mid, high, pace, activity: f32
			for look in node_i ..< end {
				bass += nodes[look].bass
				mid += nodes[look].mid
				high += nodes[look].high
				pace += nodes[look].pace
				activity += nodes[look].activity
			}
			n := f32(max(1, end - node_i))
			bass, mid, high, pace = bass / n, mid / n, high / n, pace / n
			section = track_section_for_music(bass, mid, high, pace)
			if previous_section == SPIRAL {
				// Every rising coil gets a recovery slalom so closed-loop elevation
				// correction can happen outside the coil, regardless of the next section's
				// otherwise-classified movement.
				section = SLALOM
			} else if section == SPIRAL && count - end < SPIRAL_RECOVERY_MIN_NODES {
				// A coil without enough recovery road would have to descend abruptly into
				// the closed-loop seam.
				section = SLALOM
			} else if (section == DROP || section == SLALOM) &&
			   node_i >= next_roll &&
			   count - end >= 8 &&
			   pace >= 0.55 &&
			   activity / n >= 0.20 {
				// Keep the opening, finish and post-spiral recovery upright.
				section = INVERSION if hold_roll else CORKSCREW
				hold_roll = !hold_roll
				next_roll = node_i + ROLL_COOLDOWN
			} else if section == CLIMB &&
			   node_i > 0 &&
			   count - end >= 8 &&
			   activity / n >= 0.10 &&
			   previous_section != WAVE {
				section = WAVE
			}
			if node_i == 0 {
				section_direction = 1
				if (song_seed & 1) == 0 do section_direction = -1
			} else {
				// Alternating broad turns guarantees a varied ride; slaloms and tunnels still
				// oscillate inside their movement for smaller musical bends.
				section_direction *= -1
			}
		}
		node.section = section
		phase := f32(node_i - section_start) / f32(TRACK_SECTION_LENGTH)
		seed := song_seed ~ (u32(node_i) * 1664525 + 1013904223)

		node.lane = i32(seed % 3) - 1
		if section == SLALOM do node.lane = i32((node_i / 3) % 3) - 1
		if section == TUNNEL do node.lane = i32((node_i / 3) % 2) * 2 - 1
		if node.bass >= node.mid && node.bass >= node.high do node.tone = 0
		else if node.mid >= node.high do node.tone = 1
		else do node.tone = 2
		roll := int((seed >> 8) % 100)
		if node.kind == 0 && node_i > 0 && node_i % 200 == 100 {
			node.kind = SHIELD
		} else if node.kind == 0 && node_i % TRACK_SECTION_LENGTH == 3 {
			node.kind = BOOST
		} else if node.kind == 0 && node.pace > 0.48 && node_i % 5 == 2 && roll < 78 {
			node.kind = HAZARD
		} else if node.kind == 0 &&
		   node_i > 0 &&
		   node_i % 3 == 0 &&
		   roll < 78 &&
		   node.mid + node.high > 0.20 {
			node.kind = PICKUP
			node.beat = 0.20 + min(0.38, node.high * 0.45)
		}

		// Pace owns both world speed and road pitch: calm music climbs; intense music dives.
		// Integrating an angle over world distance keeps fast drops steep instead of flattening
		// them merely because consecutive samples are farther apart.
		pace_curve := node.pace * node.pace * (3 - 2 * node.pace)
		heading_target: f32
		pitch_wave: f32
		pitch_base := 0.22 - pace_curve * 0.56
		switch section {
		case CLIMB:
			heading_target =
				f32(math.sin(f64(phase * math.PI))) * (0.42 + node.pace * 0.18) * section_direction
			pitch_wave = f32(math.sin(f64(phase * math.PI))) * 0.07
			node.width = 3.9
		case WAVE:
			// One long swell with level approach and departure. Keep pace in
			// charge of forward travel, including when speed is capped.
			heading_target = f32(math.sin(f64(phase * math.PI))) * 0.24 * section_direction
			pitch_base *= 0.22
			pitch_wave = f32(math.sin(f64(phase * 2 * math.PI))) * 0.24
			node.width = 4.15
		case CORKSCREW, INVERSION:
			// The twist is around the tangent, not another full circle in yaw.
			pitch_base *= 0.45
			node.width = 4.8
		case DROP:
			heading_target =
				f32(math.sin(f64(phase * math.PI))) * (0.54 + node.pace * 0.20) * section_direction
			pitch_wave = -f32(math.sin(f64(phase * math.PI))) * 0.10
			node.width = 4.8
		case SLALOM:
			heading_target =
				f32(math.sin(f64(phase * 4 * math.PI))) *
				(0.58 + node.mid * 0.22) *
				section_direction
			pitch_wave = f32(math.sin(f64(phase * 2 * math.PI))) * 0.11
			node.width = 4.25
		case TUNNEL:
			heading_target =
				f32(math.sin(f64(phase * 6 * math.PI))) *
				(0.50 + node.high * 0.20) *
				section_direction
			pitch_wave = f32(math.sin(f64(phase * 4 * math.PI))) * 0.13
			node.width = 4.35
		case SPIRAL:
			heading_target = spiral_heading_target(heading, section_direction)
			pitch_base = spiral_pitch_base(phase)
			node.width = 4.55
		}
		pitch_target := clamp(
			pitch_base - node.onset * 0.05 + pitch_wave - center_y * 0.000015,
			-0.38,
			0.30,
		)
		heading = heading * (1 - TRACK_HEADING_BLEND) + heading_target * TRACK_HEADING_BLEND
		pitch = pitch * 0.78 + pitch_target * 0.22
		step_distance := ROAD_STEP * track_speed_multiplier(node.pace, speed_limit)
		horizontal_step := f32(math.cos(f64(pitch))) * step_distance
		// The coil is fitted after closing the lap. Keep its ramps tangent
		// to the lap even if a beat changes speed halfway round the turn.
		if section != SPIRAL do center_x += f32(math.sin(f64(heading))) * horizontal_step
		center_y += f32(math.sin(f64(pitch))) * step_distance
		center_z += f32(math.cos(f64(heading))) * horizontal_step
		distance += step_distance

		if node_i % TRACK_SECTION_LENGTH == 0 do node.feature = PORTAL
		if section == TUNNEL && node_i % 4 == 0 do node.feature = ARCH
		if node.beat > 0.65 do node.feature = GATE
		if node_i % TRACK_SECTION_LENGTH == 0 && previous_section == CLIMB && section == DROP do node.feature = RAMP
		if node_i > 0 && node.pace - nodes[node_i - 1].pace > 0.16 do node.feature = RAMP
		node.curve_x, node.curve_y, node.curve_z = center_x, center_y, center_z
		node.heading, node.pitch, node.distance = heading, pitch, distance
	}
	close_track_loop(nodes)
}
