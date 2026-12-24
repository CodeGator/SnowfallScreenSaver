//! The village and the snow that settles on it, then thaws and starts again.

use crate::options::Options;

const COLUMNS: usize = 640;
const HOUSES: usize = 12;
// data: [surface; COLUMNS] [depth; COLUMNS] [wind drift] [house count] [x, half width, wall, roof]..
const DRIFT: usize = COLUMNS * 2;
// ..followed by one brightness value used to fade between villages.
const FADE: usize = DRIFT + 2 + HOUSES * 4;
const LEN: usize = FADE + 1;
const FADE_SECONDS: f32 = 4.0;

const THAW_SECONDS: f32 = 90.0;
const GROUND: f32 = 0.09;
/// Snow lies no deeper than this, however long it falls.
const DEEPEST: f32 = 0.09;

pub struct Model {
    /// How long it snows before the thaw.
    snow_seconds: f32,
    /// How many clumps fall at each step.
    clumps: usize,
    pace: f32,
    data: Vec<f32>,
    rng: Rng,
    column: f32,
    time: f32,
    aspect: f32,
}

/// Small xorshift generator; no need for a crate.
struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn unit(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 40) as f32 / (1u64 << 24) as f32
    }

    fn range(&mut self, lo: f32, hi: f32) -> f32 {
        lo + (hi - lo) * self.unit()
    }

    fn below(&mut self, n: usize) -> usize {
        ((self.unit() * n as f32) as usize).min(n - 1)
    }
}

impl Model {
    pub fn new(options: &Options, aspect: f32, seed: u64) -> Self {
        Self::village(
            options.thaw_after(),
            (24.0 * options.snowfall()).round() as usize,
            options.pace(),
            aspect,
            seed,
        )
    }

    fn village(snow_seconds: f32, clumps: usize, pace: f32, aspect: f32, seed: u64) -> Self {
        let mut rng = Rng::new(seed);
        let mut data = vec![0.0; LEN];
        let column = aspect / COLUMNS as f32;

        let count = ((aspect * 4.2) as usize).clamp(3, HOUSES);
        data[DRIFT + 1] = count as f32;
        data[FADE] = 1.0;
        let slot = aspect / count as f32;
        let shift = slot * rng.range(-0.3, 0.3);
        for i in 0..count {
            let half = slot.min(0.3) * rng.range(0.24, 0.36);
            let house = [
                slot * (i as f32 + 0.5) + shift + slot * rng.range(-0.1, 0.1),
                half,
                rng.range(0.07, 0.17),
                half * rng.range(0.55, 0.95),
            ];
            data[DRIFT + 2 + i * 4..][..4].copy_from_slice(&house);
        }

        // The surface each column's snow rests on: ground or roof.
        for c in 0..COLUMNS {
            let x = (c as f32 + 0.5) * column;
            let mut top = GROUND + 0.012 * (x * 5.0).sin() + 0.007 * (x * 13.0).sin();
            for h in data[DRIFT + 2..].chunks(4).take(count) {
                let d = (x - h[0]).abs();
                let eaves = h[1] * 1.12;
                if d < eaves {
                    top = top.max(GROUND + h[2] + h[3] * (1.0 - d / eaves));
                }
            }
            data[c] = top;
        }
        Model {
            snow_seconds,
            clumps,
            pace,
            data,
            rng,
            column,
            time: 0.0,
            aspect,
        }
    }

    pub fn step(&mut self, dt: f32) {
        self.time += dt;
        let wind = 0.04 * (self.time / 17.0).sin() + 0.025 * (self.time / 5.3).sin();
        self.data[DRIFT] += wind * self.pace * dt;

        // After each thaw, fade over to a village in a different place.
        let period = self.snow_seconds + THAW_SECONDS;
        if self.time >= period {
            let drift = self.data[DRIFT];
            let seed = self.rng.below(1 << 24) as u64;
            *self = Self::village(self.snow_seconds, self.clumps, self.pace, self.aspect, seed);
            self.data[DRIFT] = drift;
        }
        self.data[FADE] = (self.time / FADE_SECONDS)
            .min((period - self.time) / FADE_SECONDS)
            .clamp(0.0, 1.0);

        let cycle = self.time;
        let (surface, depth) = self.data[..DRIFT].split_at_mut(COLUMNS);
        if cycle >= self.snow_seconds {
            for d in depth.iter_mut() {
                *d = (*d - 0.0002 * dt - *d * 0.035 * dt).max(0.0);
            }
            return;
        }

        // Each step drops a handful of small clumps.
        for _ in 0..self.clumps {
            let c = self.rng.below(COLUMNS);
            for (offset, share) in [(0i32, 1.0), (-1, 0.6), (1, 0.6)] {
                let n = (c as i32 + offset).clamp(0, COLUMNS as i32 - 1) as usize;
                depth[n] = (depth[n] + 0.000017 * share).min(DEEPEST);
            }
        }

        // Snow too steep to hold slides downhill. Walls are cliffs it cannot climb.
        let limit = self.column * 0.9;
        let backwards = self.rng.unit() < 0.5;
        for i in 0..COLUMNS - 1 {
            let i = if backwards { COLUMNS - 2 - i } else { i };
            let diff = (surface[i] + depth[i]) - (surface[i + 1] + depth[i + 1]);
            // A roof edge holds its snow instead of shedding it all.
            let edge = (surface[i] - surface[i + 1]).abs() > limit * 3.0;
            if !edge && diff.abs() > limit {
                let (from, to) = if diff > 0.0 { (i, i + 1) } else { (i + 1, i) };
                let moved = ((diff.abs() - limit) * 0.3).min(depth[from]);
                depth[from] -= moved;
                depth[to] += moved;
            }
        }
    }

    pub fn data(&self) -> &[f32] {
        &self.data
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn deepest(snow: &Model) -> f32 {
        snow.data[COLUMNS..DRIFT].iter().fold(0.0, |a, &b| a.max(b))
    }

    #[test]
    fn snow_settles_and_then_thaws() {
        let mut snow = Model::village(240.0, 24, 1.0, 2.39, 7);
        for _ in 0..60 * 239 {
            snow.step(1.0 / 60.0);
        }
        let most = deepest(&snow);
        assert!(most > 0.01, "{most}");
        for _ in 0..60 * 85 {
            snow.step(1.0 / 60.0);
        }
        assert!(deepest(&snow) < most / 4.0);
    }
}
