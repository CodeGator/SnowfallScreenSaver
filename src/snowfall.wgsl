struct Uniforms {
    res: vec2f,
    time: f32,
    fade: f32,
    seed: f32,
    // 1 on the main monitor (and in the preview), 0 on the others.
    main_screen: f32,
    // Where this screen's centre sits from the main one's, in main screen heights (y up), its
    // height relative to it, and a seed that all screens share.
    offset: vec2f,
    scale: f32,
    world: f32,
    // How fast things move; 1 is as designed.
    pace: f32,
    snowfall: f32,
    thaw_after: f32,
}

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> data: array<f32>;

@vertex
fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
    return vec4f(uv * 2.0 - 1.0, 0.0, 1.0);
}

fn hash(n: f32) -> f32 {
    var x = bitcast<u32>(n + 1.5);
    x = (x ^ (x >> 16u)) * 0x45d9f3bu;
    x = (x ^ (x >> 16u)) * 0x45d9f3bu;
    x = x ^ (x >> 16u);
    return f32(x >> 8u) / 16777216.0;
}

fn hash2(a: f32, b: f32) -> f32 {
    return hash(a + hash(b) * 4099.0);
}

// Smooth 1D value noise.
fn noise(x: f32) -> f32 {
    let i = floor(x);
    let f = x - i;
    return mix(hash(i), hash(i + 1.0), f * f * (3.0 - 2.0 * f));
}

const COLUMNS = 640u;
const DRIFT = 1280u;
const GROUND = 0.09;
const SNOW = vec3f(0.74, 0.79, 0.9);

fn column(x: f32) -> vec2f {
    let aspect = u.res.x / u.res.y;
    let c = clamp(x / aspect * f32(COLUMNS) - 0.5, 0.0, f32(COLUMNS) - 1.001);
    let i = u32(c);
    let f = c - f32(i);
    let a = vec2f(data[i], data[COLUMNS + i]);
    let b = vec2f(data[i + 1u], data[COLUMNS + i + 1u]);
    // Do not smear across the sheer edge of a roof.
    if (abs(a.x - b.x) > 0.03) {
        return select(a, b, f > 0.5);
    }
    return mix(a, b, f);
}

fn flakes(p: vec2f, layer: f32) -> f32 {
    let n = 38.0 - layer * 8.0;
    var q = p * n;
    q.x -= data[DRIFT] * n * (0.5 + layer * 0.35);
    q.y += u.time * u.pace * (0.05 + layer * 0.022) * n;
    q.x += 0.35 * sin(q.y * 0.6 + layer * 2.0);
    let cell = floor(q);
    let h = hash2(cell.x + layer * 101.0, cell.y);
    if (h > min(0.32 * u.snowfall, 0.6)) {
        return 0.0;
    }
    let c = 0.25 + 0.5 * vec2f(hash(h * 71.0), hash(h * 37.0));
    let r = 0.05 + 0.028 * layer;
    return smoothstep(r, r * 0.3, length(fract(q) - c)) * (0.35 + 0.18 * layer);
}

fn scene(p: vec2f) -> vec3f {
    let aspect = u.res.x / u.res.y;
    var col = mix(vec3f(0.11, 0.13, 0.22), vec3f(0.012, 0.018, 0.045), smoothstep(0.1, 0.9, p.y));
    // The moon crosses the sky over half an hour or so.
    let path = fract(u.time / 1800.0 + 0.7);
    let moon = length(p - vec2f((path * 1.2 - 0.1) * aspect, 0.66 + 0.22 * sin(path * 3.14159)));
    col += vec3f(0.14, 0.16, 0.22) * exp(-moon * 7.0);
    col = mix(col, vec3f(0.85, 0.86, 0.8), smoothstep(0.043, 0.04, moon));

    // Distant snowy hills.
    var h = 0.24 + 0.16 * noise(p.x * 1.7 + u.seed) + 0.03 * noise(p.x * 9.0);
    if (p.y < h) { col = mix(vec3f(0.1, 0.13, 0.22), vec3f(0.17, 0.21, 0.32), smoothstep(h - 0.05, h, p.y)); }

    col += flakes(p, 0.0);

    let count = u32(data[DRIFT + 1u]);
    for (var i = 0u; i < count; i++) {
        let at = DRIFT + 2u + i * 4u;
        let x = p.x - data[at];
        let half = data[at + 1u];
        let wall = data[at + 2u];
        let roof = data[at + 3u];
        let y = p.y - GROUND;
        let k = f32(i);

        // Chimney and smoke.
        let cx = x - half * 0.5;
        let top = wall + roof * 0.95;
        if (abs(cx) < half * 0.11 && y > wall && y < top) { col = vec3f(0.07, 0.04, 0.045); }
        let rise = y - top;
        if (rise > 0.0 && rise < 0.25) {
            let bend = data[DRIFT] * 0.0 + 0.3 * rise * rise * 4.0 + 0.012 * sin(rise * 40.0 - u.time * 1.3 + k);
            let puff = noise(rise * 30.0 - u.time * 0.9 + k * 9.0);
            let width = 0.006 + rise * 0.11;
            col += vec3f(0.09, 0.1, 0.13) * puff * smoothstep(width, 0.0, abs(cx - bend)) * (1.0 - rise * 4.0);
        }

        let eaves = half * 1.12;
        if (abs(x) < half && y < wall && p.y > 0.0) {
            col = vec3f(0.075, 0.05, 0.055) * (0.8 + 0.5 * hash(k + 3.0));
            // Two windows that flicker like firelight, and a door.
            let wx = abs(x) - half * 0.52;
            let wy = y - wall * 0.56;
            if (abs(wx) < half * 0.2 && abs(wy) < wall * 0.19 && hash2(k, sign(x)) > 0.2) {
                let flicker = 0.9 + 0.1 * noise(u.time * 3.0 + k * 13.0 + sign(x) * 5.0);
                col = vec3f(1.0, 0.7, 0.3) * flicker;
                if (abs(wx) < 0.0025 || abs(wy) < 0.0025) { col *= 0.25; }
            }
            if (abs(x) < half * 0.15 && y < wall * 0.6) { col = vec3f(0.04, 0.022, 0.02); }
        } else if (abs(x) < eaves && y >= wall && y < wall + roof * (1.0 - abs(x) / eaves)) {
            col = vec3f(0.055, 0.035, 0.05);
        }
        // Warm spill on the snow in front.
        col += vec3f(0.12, 0.06, 0.01) * exp(-length(vec2f(x / half, (p.y - GROUND) / 0.04)) * 1.6)
             * select(0.0, 1.0, p.y < GROUND);
    }

    // Settled snow, lit from above.
    let s = column(p.x);
    let surface = s.x;
    let depth = s.y;
    if (p.y < surface + depth && p.y > surface - 0.004 && depth > 0.0008) {
        let below = (surface + depth - p.y);
        col = mix(SNOW, SNOW * vec3f(0.55, 0.62, 0.78), smoothstep(0.0, 0.035, below));
    }
    // The ground itself is always white.
    let ground = GROUND + 0.012 * sin(p.x * 5.0) + 0.007 * sin(p.x * 13.0);
    if (p.y < ground) {
        let shade = SNOW * mix(vec3f(0.55, 0.62, 0.78), vec3f(0.22, 0.27, 0.42), smoothstep(0.0, 0.11, ground - p.y));
        col = shade + max(col - shade, vec3f(0.0)) * vec3f(0.12, 0.05, 0.0);
    }

    col += flakes(p, 1.0) + flakes(p, 2.0) + flakes(p, 3.0) * 0.8;
    // 2 header values + 12 houses of 4 after DRIFT.
    return col * data[DRIFT + 50u];
}

// p: y runs 0 (bottom) to 1 (top), x runs 0 to the aspect ratio.
@fragment
fn fs(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let p = vec2f(pos.x, u.res.y - pos.y) / u.res.y;
    var col = scene(p);
    col += (fract(52.9829189 * fract(dot(pos.xy, vec2f(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    return vec4f(col * u.fade, 1.0);
}
