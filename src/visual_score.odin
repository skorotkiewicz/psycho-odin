package main

import "core:math"

// Cues are derived from already analysed slices, including on a cache hit.
// They never wrap: the road is a loop, but the music has a beginning and end.
Drop_Cue :: struct {
	index: int,
	power: f32,
}

visual_weight :: proc(n: Track_Node) -> f32 {
	return n.energy * 0.55 + n.bass * 0.35 + n.activity * 0.10
}

find_drops :: proc(nodes: []Track_Node) -> [dynamic]Drop_Cue {
	cues: [dynamic]Drop_Cue
	// Contrast the previous 1.6 seconds with the following 0.6 seconds.
	// Keep only the strongest transient in a phrase, not every kick.
	before :: 16
	after :: 6
	if len(nodes) < before + after do return cues
	prior, future: f32
	for node in nodes[:before] do prior += visual_weight(node)
	for node in nodes[before:before + after] do future += visual_weight(node)
	for i in before ..= len(nodes) - after {
		n := nodes[i]
		rise := future / after - prior / before
		accent := max(n.beat, n.onset)
		if rise > 0.14 && accent > 0.18 && n.bass > 0.10 {
			cue := Drop_Cue{i, rise * (0.65 + accent * 0.35)}
			if len(cues) == 0 || i - cues[len(cues) - 1].index >= 36 {
				append(&cues, cue)
			} else if cue.power > cues[len(cues) - 1].power {
				cues[len(cues) - 1] = cue
			}
		}
		prior += visual_weight(n) - visual_weight(nodes[i - before])
		if i + after < len(nodes) do future += visual_weight(nodes[i + after]) - visual_weight(n)
	}
	return cues
}

Visual_Score :: struct {
	reality:                              Reality_Visuals,
	time, phase, strength, psycho:        f32,
	bass, mid, high, accent, bloom:       f32,
	build, release, wave, kick_age, kick: f32,
	petals:                               int,
	kaleidoscope, shockwaves, reduced:    bool,
}

// Keep the shape tied to the audio clock. The short attack and longer
// release let a lamp unfold and close even when the frame rate changes.
lamp_bloom :: proc(onset, age: f32) -> f32 {
	if onset <= 0.24 || age <= 0 || age >= 0.42 do return 0
	t := age / 0.07 if age < 0.07 else (0.42 - age) / 0.35
	return clamp((onset - 0.24) / 0.60, 0, 1) * t * t * (3 - 2 * t)
}

visual_score :: proc(
	nodes: []Track_Node,
	cues: []Drop_Cue,
	current: int,
	fraction: f32,
	song_id: u64,
	config: Game_Config,
	strength: f32,
) -> Visual_Score {
	if strength <= 0 do return {}
	n, next := nodes[current], nodes[min(current + 1, len(nodes) - 1)]
	playhead := f32(current) + fraction
	fx := Visual_Score {
		time         = playhead * STEP,
		phase        = f32(song_id % 997) * (2 * math.PI / 997),
		petals       = 6 + 2 * int((song_id >> 12) % 4),
		bass         = n.bass + (next.bass - n.bass) * fraction,
		mid          = n.mid + (next.mid - n.mid) * fraction,
		high         = n.high + (next.high - n.high) * fraction,
		accent       = max(n.beat, n.onset) * (1 - fraction),
		kaleidoscope = config.kaleidoscope,
		shockwaves   = config.shockwaves,
		reduced      = config.reduced_motion,
	}
	// Interpolate the light envelope, not a live simulation: replay and
	// skipped frames land at exactly the same point in the choreography.
	light := max(fx.bass, fx.mid, fx.high, n.energy)
	fx.strength = strength * clamp(light * 2.2 + n.activity * 0.4, 0, 1)
	if fx.reduced {
		fx.strength *= 0.55
		fx.accent = 0
		return fx
	}
	for i := current; i >= max(0, current - 7); i -= 1 {
		age := (playhead - f32(i)) * STEP
		// Use the actual onset, not pickup beats inserted by the track generator.
		if config.neon_flowers do fx.bloom = max(fx.bloom, lamp_bloom(nodes[i].onset, age))
		kick := nodes[i].bass * max(nodes[i].beat, nodes[i].onset) * (1 - age / 0.8)
		if kick > fx.kick do fx.kick, fx.kick_age = kick, age
	}
	// Binary search also handles a restart without a mutable event cursor.
	lo, hi := 0, len(cues)
	for lo < hi {
		m := (lo + hi) / 2
		if cues[m].index < current - 12 do lo = m + 1
		else do hi = m
	}
	if lo < len(cues) {
		age := (playhead - f32(cues[lo].index)) * STEP
		power := min(1, cues[lo].power * 2.6)
		if age < 0 {
			t := clamp(1 + age / 1.8, 0, 1)
			fx.build = power * t * t * (3 - 2 * t)
		} else {
			// Release the contraction over 160 ms, not a single bright frame.
			fx.build = power * max(0, 1 - age / 0.16)
			fx.wave = clamp(age / 1.2, 0, 1)
			fx.release = power * min(1, age / 0.16) * (1 - fx.wave)
		}
		fx.strength = max(fx.strength, strength * (fx.build * 0.75 + fx.release))
	}
	return fx
}
