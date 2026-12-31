use std::alloc::{alloc, dealloc, Layout};
use std::f32::consts::PI;
use std::slice;

#[no_mangle]
pub unsafe extern "C" fn shadowtag_alloc(size: usize) -> *mut u8 {
    if size == 0 {
        return std::ptr::null_mut();
    }
    let Ok(layout) = Layout::from_size_align(size, 8) else {
        return std::ptr::null_mut();
    };
    alloc(layout)
}

#[no_mangle]
pub unsafe extern "C" fn shadowtag_free(ptr: *mut u8, size: usize) {
    if ptr.is_null() || size == 0 {
        return;
    }
    if let Ok(layout) = Layout::from_size_align(size, 8) {
        dealloc(ptr, layout);
    }
}

/// Voice changer presets processed in-memory on 16-bit PCM WAV buffers.
/// 0 = Clear (HD wind-filtered + normalized)
/// 1 = Deep (tactical low pitch)
/// 2 = Chipmunk (high pitch)
/// 3 = Robot (vocoder ring modulation)
/// 4 = Anon (masked agent pitch + bandpass)
#[repr(C)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum VoiceEffect {
    Clear = 0,
    Deep = 1,
    Chipmunk = 2,
    Robot = 3,
    Anon = 4,
}

impl VoiceEffect {
    fn from_i32(v: i32) -> Self {
        match v {
            1 => Self::Deep,
            2 => Self::Chipmunk,
            3 => Self::Robot,
            4 => Self::Anon,
            _ => Self::Clear,
        }
    }
}

/// Fast Haversine distance in meters for GPS spike filtering.
#[no_mangle]
pub extern "C" fn shadowtag_haversine_m(lat1: f64, lng1: f64, lat2: f64, lng2: f64) -> f64 {
    const R: f64 = 6_371_000.0;
    let d_lat = (lat2 - lat1).to_radians();
    let d_lng = (lng2 - lng1).to_radians();
    let r_lat1 = lat1.to_radians();
    let r_lat2 = lat2.to_radians();
    let s1 = (d_lat * 0.5).sin();
    let s2 = (d_lng * 0.5).sin();
    let h = (s1 * s1 + r_lat1.cos() * r_lat2.cos() * s2 * s2).clamp(0.0, 1.0);
    2.0 * R * h.sqrt().asin()
}

/// GPS spike / anti-spoof filter.
/// Returns 1 if the point is accepted (writes smoothed lat/lng to out_lat/out_lng),
/// or 0 if it is an impossible GPS spike that should be ignored.
#[no_mangle]
pub unsafe extern "C" fn shadowtag_filter_gps(
    prev_lat: f64,
    prev_lng: f64,
    dt_seconds: f64,
    next_lat: f64,
    next_lng: f64,
    out_lat: *mut f64,
    out_lng: *mut f64,
) -> i32 {
    if !next_lat.is_finite()
        || !next_lng.is_finite()
        || !(-90.0..=90.0).contains(&next_lat)
        || !(-180.0..=180.0).contains(&next_lng)
    {
        return 0;
    }

    if !prev_lat.is_finite()
        || !prev_lng.is_finite()
        || !dt_seconds.is_finite()
        || dt_seconds <= 0.0
    {
        if !out_lat.is_null() {
            *out_lat = next_lat;
        }
        if !out_lng.is_null() {
            *out_lng = next_lng;
        }
        return 1;
    }

    let dist = shadowtag_haversine_m(prev_lat, prev_lng, next_lat, next_lng);
    let safe_dt = dt_seconds.max(0.25);
    let speed_mps = dist / safe_dt;

    // Reject sudden impossible teleport spikes (>28 m/s = 100 km/h over short intervals)
    if safe_dt < 12.0 && dist > 40.0 && speed_mps > 28.0 {
        return 0;
    }

    // Light jitter smoothing when nearly stationary (< 2.5 m)
    let alpha = if dist < 2.5 { 0.45 } else { 0.85 };
    if !out_lat.is_null() {
        *out_lat = prev_lat + (next_lat - prev_lat) * alpha;
    }
    if !out_lng.is_null() {
        *out_lng = prev_lng + (next_lng - prev_lng) * alpha;
    }
    1
}

/// Processes a 16-bit mono PCM WAV byte buffer in-place (header preserved, samples
/// cleaned with high-pass wind removal + noise gate + normalization + optional voice changer).
/// Returns the byte length of the processed WAV (same as input length), or 0 on invalid WAV.
#[no_mangle]
pub unsafe extern "C" fn shadowtag_process_voice_wav(
    wav_ptr: *mut u8,
    wav_len: usize,
    effect_id: i32,
) -> usize {
    if wav_ptr.is_null() || wav_len < 44 || wav_len > isize::MAX as usize || wav_len > 2_000_000 {
        return 0;
    }
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let buf = slice::from_raw_parts_mut(wav_ptr, wav_len);
        if &buf[0..4] != b"RIFF" || &buf[8..12] != b"WAVE" {
            return 0;
        }

        // Locate the `data` chunk cleanly (handles standard 44-byte and extended WAV headers).
        let mut pos = 12usize;
        let mut sample_rate = 16000u32;
        let mut data_offset = 0usize;
        let mut data_bytes = 0usize;

        while buf.len().saturating_sub(pos) >= 8 {
            let chunk_id = &buf[pos..pos + 4];
            let chunk_size = u32::from_le_bytes([
                buf[pos + 4],
                buf[pos + 5],
                buf[pos + 6],
                buf[pos + 7],
            ]) as usize;
            if chunk_id == b"fmt " && buf.len().saturating_sub(pos) >= 24 {
                let audio_format = u16::from_le_bytes([buf[pos + 8], buf[pos + 9]]);
                let num_channels = u16::from_le_bytes([buf[pos + 10], buf[pos + 11]]);
                let bits_per_sample = u16::from_le_bytes([buf[pos + 22], buf[pos + 23]]);
                if audio_format != 1 || num_channels != 1 || bits_per_sample != 16 {
                    return 0;
                }
                sample_rate = u32::from_le_bytes([
                    buf[pos + 12],
                    buf[pos + 13],
                    buf[pos + 14],
                    buf[pos + 15],
                ])
                .max(8000);
            } else if chunk_id == b"data" {
                data_offset = pos + 8;
                data_bytes = chunk_size.min(buf.len().saturating_sub(data_offset));
                break;
            }
            let Some(next) = pos
                .checked_add(8)
                .and_then(|p| p.checked_add(chunk_size))
                .and_then(|p| if chunk_size % 2 == 1 { p.checked_add(1) } else { Some(p) })
            else {
                break;
            };
            pos = next;
        }

        if data_offset == 0 || data_bytes < 4 {
            return 0;
        }

        let sample_count = data_bytes / 2;
        let mut samples = Vec::with_capacity(sample_count);
        for i in 0..sample_count {
            let lo = buf[data_offset + i * 2];
            let hi = buf[data_offset + i * 2 + 1];
            samples.push(i16::from_le_bytes([lo, hi]) as f32 / 32768.0);
        }

        let effect = VoiceEffect::from_i32(effect_id);
        process_pcm_samples(&mut samples, sample_rate as f32, effect);

        for (i, &s) in samples.iter().take(sample_count).enumerate() {
            let clamped = (s.clamp(-0.98, 0.98) * 32767.0) as i16;
            let bytes = clamped.to_le_bytes();
            buf[data_offset + i * 2] = bytes[0];
            buf[data_offset + i * 2 + 1] = bytes[1];
        }

        wav_len
    }));
    result.unwrap_or(0)
}

fn process_pcm_samples(samples: &mut [f32], sample_rate: f32, effect: VoiceEffect) {
    if samples.is_empty() {
        return;
    }

    // 1. 1-pole high-pass filter (~110 Hz) to remove wind/mic-handling rumble.
    let rc = 1.0 / (2.0 * PI * 110.0);
    let dt = 1.0 / sample_rate;
    let alpha = rc / (rc + dt);
    let mut prev_x = 0.0f32;
    let mut prev_y = 0.0f32;
    for s in samples.iter_mut() {
        let y = alpha * (prev_y + *s - prev_x);
        prev_x = *s;
        prev_y = y;
        *s = y;
    }

    // 2. Smooth noise gate to keep background quiet between words.
    let mut env = 0.0f32;
    for s in samples.iter_mut() {
        let abs_s = s.abs();
        env = if abs_s > env {
            0.25 * abs_s + 0.75 * env
        } else {
            0.005 * abs_s + 0.995 * env
        };
        if env < 0.012 {
            *s *= (env / 0.012).clamp(0.0, 1.0);
        }
    }

    // 3. Apply Voice Changer DSP effect.
    match effect {
        VoiceEffect::Clear => {}
        VoiceEffect::Deep => {
            pitch_shift_granular(samples, 0.76, sample_rate);
        }
        VoiceEffect::Chipmunk => {
            pitch_shift_granular(samples, 1.36, sample_rate);
        }
        VoiceEffect::Robot => {
            for (i, s) in samples.iter_mut().enumerate() {
                let carrier = (2.0 * PI * 42.0 * (i as f32 / sample_rate)).sin();
                let mod_s = *s * (0.45 + 0.55 * carrier);
                // Crisp subtle quantization
                *s = (mod_s * 24.0).round() / 24.0;
            }
        }
        VoiceEffect::Anon => {
            pitch_shift_granular(samples, 0.84, sample_rate);
            // Radio bandpass warmth
            let mut lp = 0.0f32;
            for s in samples.iter_mut() {
                lp = lp + 0.38 * (*s - lp);
                *s = lp * 1.15;
            }
        }
    }

    // 4. Soft-knee normalization for loud, crystal-clear outdoor playback.
    let peak = samples
        .iter()
        .fold(0.0f32, |m, &s| m.max(s.abs()))
        .max(0.001);
    if peak > 0.02 {
        let gain = (0.88 / peak).min(6.0);
        for s in samples.iter_mut() {
            *s = (*s * gain).tanh();
        }
    }
}

/// Time-preserving granular pitch shifter (OLA with Hann-windowed 32ms grains)
/// so Deep/Chipmunk/Anon preserve natural speaking speed while shifting pitch!
fn pitch_shift_granular(samples: &mut [f32], pitch_ratio: f32, sample_rate: f32) {
    let n = samples.len();
    if n < 64 {
        return;
    }
    let grain = ((sample_rate * 0.032) as usize).clamp(128, 1024);
    let hop = grain / 2;
    let mut out = vec![0.0f32; n];
    let mut norm = vec![0.0f32; n];

    let mut pos = 0usize;
    while pos + grain < n {
        for i in 0..grain {
            let win = 0.5 * (1.0 - (2.0 * PI * i as f32 / grain as f32).cos());
            let src_f = pos as f32 + (i as f32) * pitch_ratio;
            let idx0 = (src_f.floor() as usize).min(n - 1);
            let idx1 = (idx0 + 1).min(n - 1);
            let frac = src_f - src_f.floor();
            let val = samples[idx0] * (1.0 - frac) + samples[idx1] * frac;
            out[pos + i] += val * win;
            norm[pos + i] += win;
        }
        pos += hop;
    }

    for i in 0..n {
        if norm[i] > 1e-4 {
            samples[i] = out[i] / norm[i];
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gps_filter_rejects_teleport_spike_and_allows_sprint() {
        let mut lat = 0.0;
        let mut lng = 0.0;
        // 500m in 1s -> 500 m/s -> rejected
        let ok = unsafe {
            shadowtag_filter_gps(37.7749, -122.4194, 1.0, 37.7794, -122.4194, &mut lat, &mut lng)
        };
        assert_eq!(ok, 0);

        // ~11m in 2s -> 5.5 m/s -> accepted
        let ok2 = unsafe {
            shadowtag_filter_gps(37.7749, -122.4194, 2.0, 37.7750, -122.4194, &mut lat, &mut lng)
        };
        assert_eq!(ok2, 1);
        assert!(lat > 37.7749);
    }

    #[test]
    fn voice_wav_processor_handles_all_effects() {
        let mut wav = vec![0u8; 44 + 3200];
        wav[0..4].copy_from_slice(b"RIFF");
        wav[8..12].copy_from_slice(b"WAVE");
        wav[12..16].copy_from_slice(b"fmt ");
        wav[16..20].copy_from_slice(&16u32.to_le_bytes());
        wav[20..22].copy_from_slice(&1u16.to_le_bytes()); // PCM
        wav[22..24].copy_from_slice(&1u16.to_le_bytes()); // mono
        wav[24..28].copy_from_slice(&16000u32.to_le_bytes());
        wav[28..32].copy_from_slice(&32000u32.to_le_bytes()); // byte rate
        wav[32..34].copy_from_slice(&2u16.to_le_bytes()); // block align
        wav[34..36].copy_from_slice(&16u16.to_le_bytes()); // 16-bit
        wav[36..40].copy_from_slice(b"data");
        wav[40..44].copy_from_slice(&3200u32.to_le_bytes());
        for i in 0..1600 {
            let s = ((2.0 * PI * 220.0 * (i as f32 / 16000.0)).sin() * 8000.0) as i16;
            let b = s.to_le_bytes();
            wav[44 + i * 2] = b[0];
            wav[44 + i * 2 + 1] = b[1];
        }
        for eff in 0..=4 {
            let mut copy = wav.clone();
            let out_len = unsafe { shadowtag_process_voice_wav(copy.as_mut_ptr(), copy.len(), eff) };
            assert_eq!(out_len, wav.len());
        }
    }
}
