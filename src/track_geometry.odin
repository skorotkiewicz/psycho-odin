package main

import "core:math"
import rl "vendor:raylib"

CHASE_CAMERA_Z :: f32(-6.35)
CHASE_CAMERA_MIN_Y :: f32(2.25)
ROAD_CAMERA_CLEARANCE :: f32(1.5)
SPIRAL_RAMP :: 4
SPIRAL_MIN_CACHED_RISE :: f32(12)

// Round the transition into a height/radius limit. A hard clamp can
// turn a steep climb into a flat road within a single 100 ms slice.
road_limit :: proc(value, limit, transition: f32) -> f32 {
	band := min(14, limit * transition)
	magnitude := abs(value)
	if magnitude <= limit - band do return value
	if magnitude >= limit + band do return clamp(value, -limit, limit)
	remaining := limit + band - magnitude
	rounded := limit - remaining * remaining / (4 * band)
	return -rounded if value < 0 else rounded
}

closure_correction :: proc(value_delta, derivative_delta, u: f32) -> f32 {
	u2 := u * u
	u3 := u2 * u
	// Cubic Hermite correction closes both value and first derivative at the seam.
	return (-2 * u3 + 3 * u2) * value_delta + (u3 - u2) * derivative_delta
}

// Fit the coil in a fixed horizontal frame. Advancing the lap under it
// would add a second velocity that can cancel or reverse the tangent.
place_spiral :: proc(nodes: []Track_Node, points: []rl.Vector3, start: int) {
	first := start + SPIRAL_RAMP
	last := start + TRACK_SECTION_LENGTH - 1 - SPIRAL_RAMP
	origin := points[first]
	approach := origin - points[first - 1]
	departure := points[last + 1] - points[last]
	approach.y, departure.y = 0, 0
	forward := rl.Vector3Normalize(rl.Vector3Normalize(approach) + rl.Vector3Normalize(departure))
	direction := f32(1) if nodes[last].heading > nodes[first].heading else f32(-1)
	side := rl.Vector3{forward.z, 0, -forward.x} * direction
	travel := nodes[last].distance - nodes[first].distance
	radius := travel / f32(2 * math.PI)
	for i in first ..= last {
		// Share the turn between time and distance to soften sudden pace changes.
		elapsed := f32(i - first) / f32(last - first)
		distance := (nodes[i].distance - nodes[first].distance) / travel
		angle := f64(elapsed + distance) * math.PI
		point :=
			origin + radius * (forward * f32(math.sin(angle)) + side * f32(1 - math.cos(angle)))
		points[i].x, points[i].z = point.x, point.z
	}
}

close_track_loop :: proc(nodes: []Track_Node) {
	count := len(nodes)
	if count < 4 do return
	last_i := count - 1
	first_distance := nodes[0].distance
	raw_length := nodes[last_i].distance - first_distance
	if raw_length <= 0.001 do return

	// Height follows song time even where horizontal lap travel pauses.
	lap := make([]f32, count)
	defer delete(lap)
	for i in 1 ..< count {
		local := i % TRACK_SECTION_LENGTH
		lap[i] = lap[i - 1]
		if nodes[i].section != SPIRAL ||
		   local <= SPIRAL_RAMP ||
		   local >= TRACK_SECTION_LENGTH - SPIRAL_RAMP {
			lap[i] += nodes[i].distance - nodes[i - 1].distance
		}
	}
	first_u := clamp((nodes[1].distance - first_distance) / raw_length, 0.000001, 1)
	last_u := clamp((nodes[last_i - 1].distance - first_distance) / raw_length, 0, 0.999999)
	start_dxdu := (nodes[1].curve_x - nodes[0].curve_x) / first_u
	end_dxdu := (nodes[last_i].curve_x - nodes[last_i - 1].curve_x) / (1 - last_u)
	start_dydu := (nodes[1].curve_y - nodes[0].curve_y) / first_u
	end_dydu := (nodes[last_i].curve_y - nodes[last_i - 1].curve_y) / (1 - last_u)
	delta_x := nodes[last_i].curve_x - nodes[0].curve_x
	delta_y := nodes[last_i].curve_y - nodes[0].curve_y

	wrapped := make([]rl.Vector3, count)
	defer delete(wrapped)
	tau := f32(2 * math.PI)
	// The three radial lobes produce broad curvature reversals while remaining a single,
	// non-self-intersecting loop. The scale keeps its circumference close to the open ride.
	loop_radius := max(24, lap[last_i] / (tau * 1.08))
	start_radius := loop_radius * 1.16
	for i in 0 ..< count {
		u := clamp((nodes[i].distance - first_distance) / raw_length, 0, 1)
		lap_u := lap[i] / lap[last_i]
		theta := lap_u * tau
		raw_radial :=
			nodes[i].curve_x -
			nodes[0].curve_x -
			closure_correction(delta_x, (end_dxdu - start_dxdu) * lap[last_i] / raw_length, lap_u)
		raw_height :=
			nodes[i].curve_y -
			nodes[0].curve_y -
			closure_correction(delta_y, end_dydu - start_dydu, u)
		radial_music := road_limit(raw_radial * 0.35, loop_radius * 0.10, 0.45)
		radius := loop_radius * (1 + 0.16 * f32(math.cos(f64(theta * 3)))) + radial_music
		loop_height :=
			loop_radius *
			(0.055 * f32(math.sin(f64(theta))) - 0.028 * f32(math.sin(f64(theta * 2))))
		music_height := road_limit(raw_height * 1.15, loop_radius * 0.28, 0.12)
		wrapped[i] = {
			start_radius - radius * f32(math.cos(f64(theta))),
			loop_height + music_height,
			radius * f32(math.sin(f64(theta))),
		}
	}
	// Loop closure can tilt a locally rising coil downhill. Guarantee a gentle
	// cached ascent with a smooth lift, then return that lift to zero across the
	// mandatory recovery slalom. Both ends have zero slope, so section joins and
	// the global loop seam stay continuous.
	for section_start := 0; section_start < last_i; section_start += TRACK_SECTION_LENGTH {
		if nodes[section_start].section != SPIRAL do continue
		section_end := min(last_i, section_start + TRACK_SECTION_LENGTH - 1)
		recovery_start := section_end + 1
		if recovery_start >= last_i do continue
		recovery_end := min(last_i, recovery_start + TRACK_SECTION_LENGTH - 1)
		place_spiral(nodes, wrapped, section_start)
		cached_rise := wrapped[section_end].y - wrapped[section_start].y
		lift := max(0, SPIRAL_MIN_CACHED_RISE - cached_rise)
		if lift <= 0 do continue
		section_span := f32(max(1, section_end - section_start))
		for i in section_start ..= section_end {
			phase := f32(i - section_start) / section_span
			smooth_phase := phase * phase * (3 - 2 * phase)
			wrapped[i].y += lift * smooth_phase
		}
		recovery_span := f32(max(1, recovery_end - recovery_start))
		for i in recovery_start ..= recovery_end {
			phase := f32(i - recovery_start) / recovery_span
			smooth_phase := phase * phase * (3 - 2 * phase)
			wrapped[i].y += lift * (1 - smooth_phase)
		}
	}
	// Avoid a tiny floating-point crack from sin/cos(2*pi).
	wrapped[last_i] = wrapped[0]
	// On short laps the sampled entrance and exit chords can disagree even
	// when the analytic tangent matches. Align them without changing speed.
	if count >= 8 {
		entry := wrapped[1] - wrapped[0]
		exit := wrapped[0] - wrapped[last_i - 1]
		tangent := rl.Vector3Normalize(rl.Vector3Normalize(entry) + rl.Vector3Normalize(exit))
		wrapped[1] = wrapped[0] + tangent * rl.Vector3Length(entry)
		wrapped[last_i - 1] = wrapped[0] - tangent * rl.Vector3Length(exit)
	}
	for i in 0 ..< count {
		nodes[i].curve_x = wrapped[i].x
		nodes[i].curve_y = wrapped[i].y
		nodes[i].curve_z = wrapped[i].z
	}

	// Approach a new lane width over the last eight slices of a movement.
	// Store the eased width so pickups and echo collisions use the same lanes.
	for start := TRACK_SECTION_LENGTH; start < count; start += TRACK_SECTION_LENGTH {
		from, to := nodes[start - 8].width, nodes[start].width
		for j in 1 ..< 8 {
			t := f32(j) / 8
			nodes[start - 8 + j].width = from + (to - from) * (t * t * (3 - 2 * t))
		}
	}

	// Blend the final road width into the starting width so the physical strip also closes.
	seam_nodes := min(16, max(2, count / 4))
	for offset in 0 ..< seam_nodes {
		i := last_i - offset
		t := 1 - f32(offset) / f32(seam_nodes)
		t = t * t * (3 - 2 * t)
		nodes[i].width += (nodes[0].width - nodes[i].width) * t
	}
	nodes[last_i].width = nodes[0].width

	// Rebuild true 3D arc length after wrapping.
	nodes[0].distance = 0
	distance: f32
	for i in 1 ..< count {
		dx := nodes[i].curve_x - nodes[i - 1].curve_x
		dy := nodes[i].curve_y - nodes[i - 1].curve_y
		dz := nodes[i].curve_z - nodes[i - 1].curve_z
		distance += f32(math.sqrt(f64(dx * dx + dy * dy + dz * dz)))
		nodes[i].distance = distance
	}

	// Cache outgoing tangents and unwrap yaw continuously through the full revolution.
	previous_heading: f32
	for i in 0 ..< last_i {
		dx := nodes[i + 1].curve_x - nodes[i].curve_x
		dy := nodes[i + 1].curve_y - nodes[i].curve_y
		dz := nodes[i + 1].curve_z - nodes[i].curve_z
		planar_step := f32(math.sqrt(f64(dx * dx + dz * dz)))
		heading := f32(math.atan2(f64(dx), f64(dz)))
		if i > 0 {
			for heading - previous_heading > f32(math.PI) do heading -= tau
			for heading - previous_heading < -f32(math.PI) do heading += tau
		}
		nodes[i].heading = heading
		nodes[i].pitch = f32(math.atan2(f64(dy), f64(max(0.001, planar_step))))
		previous_heading = heading
	}
	seam_heading := nodes[0].heading
	for seam_heading - previous_heading > f32(math.PI) do seam_heading -= tau
	for seam_heading - previous_heading < -f32(math.PI) do seam_heading += tau
	nodes[last_i].heading = seam_heading
	nodes[last_i].pitch = nodes[0].pitch
}

raw_road_bank :: proc(nodes: []Track_Node, i: int) -> f32 {
	if len(nodes) < 3 do return 0
	node_i := clamp(i, 0, len(nodes) - 1)
	if track_is_closed(nodes) && (node_i == 0 || node_i == len(nodes) - 1) {
		reference := nodes[node_i].heading
		previous_heading := unwrap_angle_near(nodes[len(nodes) - 2].heading, reference)
		next_heading := unwrap_angle_near(nodes[1].heading, reference)
		return clamp((next_heading - previous_heading) * 3.6, -0.68, 0.68)
	}
	previous := nodes[max(0, node_i - 1)]
	next := nodes[min(len(nodes) - 1, node_i + 1)]
	return clamp((next.heading - previous.heading) * 3.6, -0.68, 0.68)
}

// Smooth the roll separately from the centerline: a one-slice bank spike
// moves the two rails in opposite directions even on a level road.
road_bank :: proc(nodes: []Track_Node, i: int) -> f32 {
	if len(nodes) < 6 do return raw_road_bank(nodes, i)
	closed := track_is_closed(nodes)
	weights := [?]f32{1, 4, 6, 4, 1}
	bank: f32
	for weight, j in weights {
		index := i + j - 2
		if closed do index = index %% (len(nodes) - 1)
		bank += weight * raw_road_bank(nodes, index)
	}
	return bank / 16
}

track_is_closed :: proc(nodes: []Track_Node) -> bool {
	if len(nodes) < 2 do return false
	first, last := nodes[0], nodes[len(nodes) - 1]
	dx := last.curve_x - first.curve_x
	dy := last.curve_y - first.curve_y
	dz := last.curve_z - first.curve_z
	return dx * dx + dy * dy + dz * dz < 0.0001
}

wrapped_angle_delta :: proc(angle, reference: f32) -> f32 {
	delta := angle - reference
	return f32(math.atan2(f64(math.sin(f64(delta))), f64(math.cos(f64(delta)))))
}

unwrap_angle_near :: proc(angle, reference: f32) -> f32 {
	return reference + wrapped_angle_delta(angle, reference)
}

track_sample_indices :: proc(
	nodes: []Track_Node,
	node_position: f32,
) -> (
	i, next_i: int,
	fraction: f32,
) {
	position := node_position
	if track_is_closed(nodes) {
		span := f32(len(nodes) - 1)
		position = position - f32(math.floor(f64(position / span))) * span
	} else {
		position = clamp(position, 0, f32(len(nodes) - 1))
	}
	i = int(position)
	next_i = min(i + 1, len(nodes) - 1)
	if track_is_closed(nodes) && i == len(nodes) - 1 do next_i = min(1, len(nodes) - 1)
	fraction = position - f32(i)
	return
}

// Ease in and out with zero angular velocity at the joins. The entire
// frame rotates, so objects and the camera share one continuous lane axis.
roll_angle :: proc(i: int, section: i32) -> f32 {
	if section == INVERSION {
		// Two 2.4 s half-turns separated by 1.5 s upside down. Both
		// halves reach zero angular velocity at the hold and at the joins.
		local := i % TRACK_SECTION_LENGTH
		second := local >= TRACK_SECTION_LENGTH / 2
		t := min(1, f32(min(local, TRACK_SECTION_LENGTH - 1 - local)) / 24)
		angle := f32(math.PI) * t * t * (3 - 2 * t)
		return f32(2 * math.PI) - angle if second else angle
	}
	t := f32(i % TRACK_SECTION_LENGTH) / f32(TRACK_SECTION_LENGTH - 1)
	return f32(2 * math.PI) * (t * t * (3 - 2 * t))
}

Road_Frame :: struct {
	center, side, up, forward: rl.Vector3,
	width, bank, pace:         f32,
}

road_frame :: proc(nodes: []Track_Node, i: int) -> Road_Frame {
	node := nodes[i]
	// Cached angles describe outgoing chords. Use a shared tangent for
	// both sides of each join, including the duplicate node at the seam.
	prev := max(0, i - 1)
	if i == 0 && track_is_closed(nodes) do prev = len(nodes) - 2
	yaw := f64(node.heading + wrapped_angle_delta(nodes[prev].heading, node.heading) * 0.5)
	pitch := f64((nodes[prev].pitch + node.pitch) * 0.5)
	forward := rl.Vector3 {
		f32(math.sin(yaw) * math.cos(pitch)),
		f32(math.sin(pitch)),
		f32(math.cos(yaw) * math.cos(pitch)),
	}
	side := rl.Vector3{f32(math.cos(yaw)), 0, -f32(math.sin(yaw))}
	up := rl.Vector3CrossProduct(forward, side)
	if is_roll(node.section) {
		roll := -f64(roll_angle(i, node.section))
		side = side * f32(math.cos(roll)) + up * f32(math.sin(roll))
		up = rl.Vector3CrossProduct(forward, side)
	}
	return {
		center = {node.curve_x, node.curve_y, node.curve_z},
		side = side,
		up = up,
		forward = forward,
		width = node.width,
		bank = road_bank(nodes, i),
		pace = node.pace,
	}
}

road_sample :: proc(nodes: []Track_Node, position: f32) -> Road_Frame {
	i, next, t := track_sample_indices(nodes, position)
	a := road_frame(nodes, i)
	if t == 0 do return a
	b := road_frame(nodes, next)
	// Cubic Hermite interpolation through the timed centers. Scale both
	// tangents to this chord so speed changes cannot overshoot a short slice.
	chord := b.center - a.center
	length := rl.Vector3Length(chord)
	if length < 0.00001 do return a
	m0, m1 := a.forward * length, b.forward * length
	quadratic := 3 * chord - 2 * m0 - m1
	cubic := m0 + m1 - 2 * chord
	center := a.center + t * (m0 + t * (quadratic + t * cubic))
	forward := rl.Vector3Normalize(m0 + t * (2 * quadratic + 3 * t * cubic))
	// Interpolate the lateral axis as a vector to preserve full corkscrews.
	side := a.side + (b.side - a.side) * t
	up := rl.Vector3Normalize(rl.Vector3CrossProduct(forward, side))
	return {
		center = center,
		side = rl.Vector3CrossProduct(up, forward),
		up = up,
		forward = forward,
		width = a.width + (b.width - a.width) * t,
		bank = a.bank + (b.bank - a.bank) * t,
		pace = a.pace + (b.pace - a.pace) * t,
	}
}

local_vector :: proc(base: Road_Frame, v: rl.Vector3) -> rl.Vector3 {
	return {
		rl.Vector3DotProduct(v, base.side),
		rl.Vector3DotProduct(v, base.up),
		rl.Vector3DotProduct(v, base.forward),
	}
}

local_road :: proc(base, frame: Road_Frame) -> Road_Frame {
	local := frame
	local.center = local_vector(base, frame.center - base.center)
	local.side = local_vector(base, frame.side)
	local.up = local_vector(base, frame.up)
	local.forward = local_vector(base, frame.forward)
	return local
}

road_point :: proc(frame: Road_Frame, offset: f32, lift: f32 = 0) -> rl.Vector3 {
	return frame.center + frame.side * offset + frame.up * (lift - frame.bank * offset)
}

road_near_edge_depth :: proc(nodes: []Track_Node, position: f32, base: Road_Frame) -> f32 {
	frame := local_road(base, road_sample(nodes, position))
	return min(road_point(frame, -frame.width).z, road_point(frame, frame.width).z)
}

road_near_sample_position :: proc(nodes: []Track_Node, playhead: f32, base: Road_Frame) -> f32 {
	target_z := CHASE_CAMERA_Z + ROAD_CAMERA_CLEARANCE
	front_position := playhead
	for step in 1 ..= 8 {
		back_position := playhead - f32(step)
		if road_near_edge_depth(nodes, back_position, base) <= target_z {
			for _ in 0 ..< 12 {
				middle := (back_position + front_position) * 0.5
				if road_near_edge_depth(nodes, middle, base) <= target_z do back_position = middle
				else do front_position = middle
			}
			return front_position
		}
		front_position = back_position
	}
	return front_position
}
