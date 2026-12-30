// loki/audio/vis.odin: lock-friendly audio tap ring buffers and FFT spectrum
// analysis for visualizers. The audio thread only calls tap_push (two stores
// and an index wrap); FFT runs on the caller's thread after copying a snapshot.
package loki_audio

import "core:math"

TAP_SIZE :: 2048
TAP_MASK :: TAP_SIZE - 1

@(private)
Tap_Ring :: struct {
	l:      [TAP_SIZE]f32,
	r:      [TAP_SIZE]f32,
	write:  int,
	peak_l: f32,
	peak_r: f32,
}

@(private)
tap_push :: #force_inline proc(ring: ^Tap_Ring, sl, sr: f32) {
	idx := ring.write
	ring.l[idx] = sl
	ring.r[idx] = sr
	ring.write = (idx + 1) & TAP_MASK
	al := abs(sl)
	ar := abs(sr)
	ring.peak_l *= 0.9995
	ring.peak_r *= 0.9995
	if al > ring.peak_l do ring.peak_l = al
	if ar > ring.peak_r do ring.peak_r = ar
}

@(private)
tap_for :: proc(s: ^Synth, track: int) -> ^Tap_Ring {
	if s == nil do return nil
	if track < 0 do return &s.master_tap
	if track >= len(s.tracks) do return nil
	return s.tracks[track].tap
}

// Copies the most recent len(dst_l) stereo samples chronologically (oldest first).
@(private)
tap_copy_recent :: proc(ring: ^Tap_Ring, dst_l, dst_r: []f32) {
	n := min(len(dst_l), min(len(dst_r), TAP_SIZE))
	start := (ring.write - n) & TAP_MASK
	for i in 0 ..< n {
		idx := (start + i) & TAP_MASK
		dst_l[i] = ring.l[idx]
		dst_r[i] = ring.r[idx]
	}
}

// Returns {peak_l, peak_r, rms_l, rms_r} with RMS over the latest 512 frames.
@(private)
tap_peaks :: proc(ring: ^Tap_Ring) -> [4]f32 {
	N :: 512
	start := (ring.write - N) & TAP_MASK
	sum_l, sum_r: f32
	for i in 0 ..< N {
		idx := (start + i) & TAP_MASK
		vl := ring.l[idx]
		vr := ring.r[idx]
		sum_l += vl * vl
		sum_r += vr * vr
	}
	return {ring.peak_l, ring.peak_r, math.sqrt(sum_l / N), math.sqrt(sum_r / N)}
}

// In-place iterative radix-2 Cooley-Tukey FFT. len(re) must be a power of 2.
@(private)
fft_radix2 :: proc(re, im: []f32) {
	n := len(re)
	// Bit-reversal permutation
	j := 0
	for i in 1 ..< n {
		bit := n >> 1
		for (j & bit) != 0 {
			j ~= bit
			bit >>= 1
		}
		j ~= bit
		if i < j {
			re[i], re[j] = re[j], re[i]
			im[i], im[j] = im[j], im[i]
		}
	}
	// Butterfly stages
	for size := 2; size <= n; size <<= 1 {
		half := size >> 1
		ang := -2.0 * math.PI / f32(size)
		wlen_r := math.cos(ang)
		wlen_i := math.sin(ang)
		for i := 0; i < n; i += size {
			wr: f32 = 1.0
			wi: f32 = 0.0
			for k in 0 ..< half {
				p := i + k
				q := p + half
				tr := wr * re[q] - wi * im[q]
				ti := wr * im[q] + wi * re[q]
				re[q] = re[p] - tr
				im[q] = im[p] - ti
				re[p] += tr
				im[p] += ti
				next_wr := wr * wlen_r - wi * wlen_i
				wi = wr * wlen_i + wi * wlen_r
				wr = next_wr
			}
		}
	}
}

// Computes log-spaced spectrum bands (24 Hz .. 18 kHz) mapped to 0..1 on a 60 dB scale.
@(private)
compute_spectrum :: proc(mono: []f32, bands: []f32) {
	if len(bands) == 0 do return
	re, im: [TAP_SIZE]f32
	inv_n := f32(1.0) / f32(TAP_SIZE - 1)
	for i in 0 ..< TAP_SIZE {
		w := 0.5 * (1.0 - math.cos(2.0 * math.PI * f32(i) * inv_n))
		re[i] = mono[i] * w if i < len(mono) else 0
	}
	fft_radix2(re[:], im[:])

	half := TAP_SIZE / 2
	inv_scale := f32(1.0) / (f32(TAP_SIZE) * 0.25) // compensate Hann window coherent gain (0.5) * half-FFT (0.5)
	min_hz :: f32(24.0)
	max_hz :: f32(18000.0)
	ratio := max_hz / min_hz
	nb := len(bands)
	for i in 0 ..< nb {
		f_lo := min_hz * math.pow(ratio, f32(i) / f32(nb))
		f_hi := min_hz * math.pow(ratio, f32(i + 1) / f32(nb))
		b_lo := clamp(int(f_lo * f32(TAP_SIZE) / f32(RATE)), 1, half - 1)
		b_hi := clamp(int(f_hi * f32(TAP_SIZE) / f32(RATE)), b_lo, half - 1)
		peak: f32
		for b := b_lo; b <= b_hi; b += 1 {
			mag := math.sqrt(re[b] * re[b] + im[b] * im[b]) * inv_scale
			if mag > peak do peak = mag
		}
		db := 20.0 * math.log10(max(peak, 1e-6))
		bands[i] = clamp((db + 60.0) / 60.0, 0.0, 1.0)
	}
}
