struct Uniforms {
    res: vec2f,
    time: f32,
    fade: f32,
    seed: f32,
    // On the screen the snowman stands on (and in the preview), how far he has faded in, up to 1.
    // 0 on the others.
    snowman: f32,
    // Where this screen's centre sits from the main one's, in main screen heights (y up), its
    // height relative to it, and a seed that all screens share.
    offset: vec2f,
    scale: f32,
    world: f32,
    // How fast things move; 1 is as designed.
    pace: f32,
    snowfall: f32,
    thaw_after: f32,
    // 1 where the village is, 0 on a screen above it.
    ground: f32,
    // 1 on a screen with nothing above it.
    moon: f32,
    // 1 from two weeks before Christmas to the day after it, 2 on New Year's Eve and Day.
    festive: f32,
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

// How tall the snowman is, in screen heights.
const TALL = 0.4;

// Lays `paint` over `col` where the signed distance `d` is inside, `soft` being a pixel.
fn lay(col: vec3f, paint: vec3f, d: f32, soft: f32) -> vec3f {
    return mix(col, paint, smoothstep(soft, -soft, d));
}

fn oval(p: vec2f, r: vec2f) -> f32 {
    return (length(p / r) - 1.0) * min(r.x, r.y);
}

// A line from a to b, `r` thick each side.
fn stick(p: vec2f, a: vec2f, b: vec2f, r: f32) -> f32 {
    let ab = b - a;
    let t = clamp(dot(p - a, ab) / dot(ab, ab), 0.0, 1.0);
    return length(p - a - ab * t) - r;
}

// One ball of snow, lit from the moonlit upper left with a little warmth from the windows.
fn ball(col: vec3f, q: vec2f, c: vec2f, r: f32, soft: f32) -> vec3f {
    let d = q - c;
    let n = d / r;
    let normal = vec3f(n, sqrt(max(1.0 - dot(n, n), 0.0)));
    let lit = clamp(dot(normal, normalize(vec3f(-0.5, 0.6, 0.65))), 0.0, 1.0);
    var snow = mix(vec3f(0.42, 0.50, 0.70), vec3f(0.96, 0.97, 1.0), smoothstep(0.0, 0.85, lit));
    snow += vec3f(0.10, 0.05, 0.0) * max(dot(normal.xy, vec2f(0.8, -0.6)), 0.0);
    snow *= 0.97 + 0.06 * noise(q.x * 90.0 + noise(q.y * 90.0) * 7.0);
    return lay(col, snow, length(d) - r, soft);
}

fn arm(col: vec3f, q: vec2f, shoulder: vec2f, hand: vec2f, soft: f32) -> vec3f {
    let along = hand - shoulder;
    let way = normalize(along);
    let side = vec2f(-way.y, way.x);
    var d = stick(q, shoulder, hand, 0.011);
    // Two twig fingers and a thumb.
    d = min(d, stick(q, hand, hand + way * 0.055 + side * 0.03, 0.007));
    d = min(d, stick(q, hand, hand + way * 0.06 - side * 0.015, 0.007));
    d = min(d, stick(q, shoulder + along * 0.7, shoulder + along * 0.7 + way * 0.03 + side * 0.05, 0.007));
    return lay(col, vec3f(0.27, 0.16, 0.11), d, soft);
}

// Seconds from one of the snowman's antics to the next, and when in that time it begins.
const BEAT = 60.0;
const QUIET = 20.0;
const WAVE = 0;
const SNEEZE = 1;
const SLIPPED_HAT = 2;
const JUGGLE = 3;
const CARDINAL = 4;
const SHADES = 5;
const HEAD_HOP = 6;
const SHIVER = 7;
const PRAY = 8;
const TEA = 9;
const FLAKE = 10;
const FIGHT = 11;
const NEWS = 12;
const DOZE = 13;
const CAROL = 14;
// How many he does all year round. The season's own, if it has one, makes one more.
const YEAR_ROUND = 15;
const TREE = 15;
const NEW_YEAR = 16;

// 0 before `a` and after `d`, 1 from `b` to `c`, easing between.
fn during(s: f32, a: f32, b: f32, c: f32, d: f32) -> f32 {
    return smoothstep(a, b, s) * (1.0 - smoothstep(c, d, s));
}

fn turn(p: vec2f, a: f32) -> vec2f {
    return vec2f(p.x * cos(a) + p.y * sin(a), p.y * cos(a) - p.x * sin(a));
}

// A little red bird, facing left, its wings beating while `flap` is 1.
fn cardinal(under: vec3f, p: vec2f, flap: f32, soft: f32) -> vec3f {
    let red = vec3f(0.85, 0.10, 0.09);
    var col = lay(under, red * 0.7, stick(p, vec2f(0.03, 0.0), vec2f(0.095, -0.015), 0.011), soft);
    col = lay(col, red, oval(p, vec2f(0.052, 0.036)), soft);
    col = lay(col, red, length(p - vec2f(-0.036, 0.032)) - 0.027, soft);
    col = lay(col, red, stick(p, vec2f(-0.034, 0.05), vec2f(-0.012, 0.079), 0.007), soft);
    col = lay(col, vec3f(0.08, 0.03, 0.03), length(p - vec2f(-0.048, 0.032)) - 0.014, soft);
    col = lay(col, vec3f(1.0, 0.6, 0.15), stick(p, vec2f(-0.062, 0.028), vec2f(-0.08, 0.022), 0.006), soft);
    col = lay(col, vec3f(1.0), length(p - vec2f(-0.045, 0.040)) - 0.004, soft);
    let wing = turn(p - vec2f(0.008, 0.004), flap * sin(u.time * 22.0) * 0.9);
    return lay(col, red * 0.72, oval(wing - vec2f(0.022, 0.0), vec2f(0.035, 0.018)), soft);
}

// Which antic is on, and how far into it. Each round of them starts somewhere else.
fn current_antic() -> vec2f {
    let beat = floor(u.time / BEAT);
    let count = select(YEAR_ROUND, YEAR_ROUND + 1, u.festive > 0.5);
    let round = floor(beat / f32(count));
    let first = i32(hash(round + u.world) * f32(count));
    var which = (i32(beat) + first) % count;
    if (which == YEAR_ROUND) {
        which = select(TREE, NEW_YEAR, u.festive > 1.5);
    }
    return vec2f(f32(which), u.time - beat * BEAT - QUIET);
}

// Where he stands: the point on the screen at the foot of him, and how tall he looks there. It is
// picked afresh each time the screen saver starts, and he stays there.
fn stand() -> vec3f {
    let aspect = u.res.x / u.res.y;
    let across = hash(u.world + 5.0);
    let near = hash(u.world + 11.0);
    // Further back he stands higher up the screen, and looks smaller.
    let tall = TALL * mix(0.75, 1.0, near);
    let edge = 0.45 * tall;
    let x = mix(edge, max(aspect - edge, edge), across);
    return vec3f(x, mix(0.06, 0.02, near), tall);
}

// Sunglasses, `g` being from the bridge of them.
fn sunglasses(under: vec3f, g: vec2f, gleam_at: f32, soft: f32) -> vec3f {
    var frames = stick(g, vec2f(-0.05, 0.012), vec2f(0.05, 0.012), 0.006);
    for (var side = -1.0; side <= 1.0; side += 2.0) {
        frames = min(frames, oval(g - vec2f(side * 0.056, 0.0), vec2f(0.049, 0.035)));
        frames = min(frames, stick(g, vec2f(side * 0.09, 0.008), vec2f(side * 0.138, 0.012), 0.005));
    }
    let col = lay(under, vec3f(0.03, 0.03, 0.05), frames, soft);
    // A gleam runs across the lenses.
    let gleam = abs(g.x + g.y - gleam_at) - 0.008;
    return lay(col, vec3f(0.75, 0.85, 1.0), max(gleam, frames + 0.006), soft);
}

// A six armed snowflake of size `r`.
fn big_flake(under: vec3f, p: vec2f, r: f32, soft: f32) -> vec3f {
    var d = 1.0;
    for (var i = 0; i < 3; i++) {
        let a = f32(i) * 1.0471976 + 0.3;
        let way = vec2f(cos(a), sin(a)) * r;
        d = min(d, stick(p, -way, way, r * 0.13));
    }
    return lay(under, vec3f(0.90, 0.96, 1.0), d, soft);
}

// A newspaper, `p` from the middle of it, `spread` going from 0, folded, to 1, open.
fn newspaper(under: vec3f, p: vec2f, spread: f32, soft: f32) -> vec3f {
    let half = vec2f(mix(0.055, 0.25, spread), mix(0.07, 0.125, spread));
    let edge = abs(p) - half;
    var paper = vec3f(0.80, 0.79, 0.74) * (0.82 + 0.18 * smoothstep(0.0, 0.05, abs(p.x)));
    // A headline, a picture and columns of small print.
    let column_at = fract(p.x * 17.0);
    var ink = step(0.5, fract(p.y * 55.0)) * step(0.12, column_at) * step(column_at, 0.88)
            * step(p.y, half.y - 0.055) * step(-half.y + 0.012, p.y);
    ink = max(ink, step(abs(p.y - half.y + 0.028), 0.014) * step(abs(p.x), half.x - 0.025)
                   * step(0.25, fract(p.x * 38.0)));
    paper *= 1.0 - 0.55 * ink;
    let photo = max(abs(p.x + half.x * 0.45) - half.x * 0.3, abs(p.y + 0.01) - half.y * 0.3);
    if (spread > 0.5) {
        paper = lay(paper, vec3f(0.32, 0.36, 0.42), photo, soft);
    }
    return lay(under, paper, max(edge.x, edge.y), soft);
}

// A book of carols, `p` from the middle of it.
fn songbook(under: vec3f, p: vec2f, spread: f32, soft: f32) -> vec3f {
    let half = vec2f(mix(0.058, 0.13, spread), 0.076);
    let edge = abs(p) - half;
    var col = lay(under, vec3f(0.62, 0.07, 0.09), max(edge.x, edge.y), soft);
    let gold = vec3f(0.97, 0.80, 0.36);
    if (spread < 0.5) {
        let note = min(oval(p - vec2f(-0.008, -0.022), vec2f(0.020, 0.015)),
                       stick(p, vec2f(0.009, -0.02), vec2f(0.009, 0.04), 0.004));
        return lay(col, gold, min(note, stick(p, vec2f(0.009, 0.04), vec2f(0.03, 0.022), 0.005)), soft);
    }
    let page = vec2f(abs(abs(p.x) - half.x * 0.5) - half.x * 0.43, abs(p.y) - 0.062);
    var paper = vec3f(0.96, 0.93, 0.85);
    // Staves with notes on them.
    let stave = step(0.78, fract(p.y * 34.0));
    let notes = step(length(vec2f(fract(p.x * 44.0) - 0.5, fract(p.y * 34.0 + p.x * 9.0) - 0.5)), 0.3);
    paper *= 1.0 - 0.5 * max(stave, notes) * step(abs(p.y), 0.05)
                       * step(abs(abs(p.x) - half.x * 0.5), half.x * 0.34);
    return lay(col, paper, max(page.x, page.y), soft);
}

// A quaver, `p` from its head.
fn quaver(p: vec2f) -> f32 {
    let head = oval(p, vec2f(0.022, 0.016));
    let stem = stick(p, vec2f(0.018, 0.0), vec2f(0.018, 0.075), 0.004);
    return min(min(head, stem), stick(p, vec2f(0.018, 0.075), vec2f(0.046, 0.05), 0.006));
}

// A letter Z of size `r`.
fn letter_z(p: vec2f, r: f32) -> f32 {
    let top = stick(p, vec2f(-r, r), vec2f(r, r), r * 0.22);
    let slant = stick(p, vec2f(r, r), vec2f(-r, -r), r * 0.22);
    return min(min(top, slant), stick(p, vec2f(-r, -r), vec2f(r, -r), r * 0.22));
}

// A party hat, `p` from the middle of its foot.
fn party_hat(under: vec3f, p: vec2f, soft: f32) -> vec3f {
    let cone = max(-p.y, abs(p.x) - 0.075 * (1.0 - p.y / 0.19));
    let stripe = step(0.5, fract((p.y + p.x * 0.6) * 17.0));
    var col = lay(under, mix(vec3f(0.55, 0.20, 0.80), vec3f(1.0, 0.78, 0.20), stripe), cone, soft);
    col = lay(col, vec3f(0.95, 0.30, 0.55), stick(p, vec2f(-0.075, 0.0), vec2f(0.075, 0.0), 0.012), soft);
    return lay(col, vec3f(0.95, 0.30, 0.55), length(p - vec2f(0.0, 0.195)) - 0.022, soft);
}

// Which side of him has more room: 1 for the right of the screen, -1 for the left.
fn roomy_side() -> f32 {
    return select(1.0, -1.0, stand().x > 0.5 * u.res.x / u.res.y);
}

// What crosses the screen: the snowballs of a fight, and the fireworks of New Year.
fn goings_on(under: vec3f, p: vec2f) -> vec3f {
    let now = current_antic();
    let which = i32(now.x);
    let s = now.y;
    if (s < 0.0 || s > 16.0) {
        return under;
    }
    let spot = stand();
    let aspect = u.res.x / u.res.y;
    var col = under;
    if (which == FIGHT) {
        let side = roomy_side();
        let beyond = select(-0.1, aspect + 0.1, side > 0.0);
        let r = 0.05 * spot.z;
        // One comes in from off the screen and hits him.
        if (s < 1.6) {
            let go = s / 1.6;
            var at = mix(vec2f(beyond, 0.5), spot.xy + vec2f(side * 0.02, 0.70) * spot.z, go);
            at.y += 0.16 * go * (1.0 - go);
            col = ball(col, p, at, r, 1.2 / u.res.y);
        }
        // His goes back the same way, and on off the screen.
        if (s > 6.3 && s < 8.3) {
            let go = (s - 6.3) / 2.0;
            var at = mix(spot.xy + vec2f(side * 0.44, 0.78) * spot.z, vec2f(beyond, 0.45), go);
            at.y += 0.45 * go * (1.0 - go);
            col = ball(col, p, at, r, 1.2 / u.res.y);
        }
    }
    if (which == NEW_YEAR) {
        for (var i = 0; i < 9; i++) {
            let k = f32(i);
            let age = s - 2.0 - k * 1.25;
            if (age < 0.0 || age > 2.8) {
                continue;
            }
            let seed = k + u.world;
            let at = vec2f((0.08 + 0.84 * hash(seed + 31.0)) * aspect, 0.55 + 0.32 * hash(seed + 57.0));
            var tint = array<vec3f, 4>(vec3f(1.0, 0.35, 0.30), vec3f(1.0, 0.82, 0.30),
                                       vec3f(0.40, 0.75, 1.0), vec3f(0.55, 1.0, 0.50))[i % 4];
            if (age < 0.8) {
                // The rocket on its way up.
                let go = age / 0.8;
                let tip = vec2f(at.x, mix(0.15, at.y, go * (2.0 - go)));
                col += vec3f(1.0, 0.8, 0.5) * smoothstep(0.004, 0.0, stick(p, tip - vec2f(0.0, 0.03), tip, 0.001));
                continue;
            }
            let burst = age - 0.8;
            let reach = 0.30 * (1.0 - exp(-burst * 3.0));
            let d = p - at + vec2f(0.0, 0.03 * burst * burst);
            if (length(d) > reach + 0.05) {
                continue;
            }
            let step_round = 6.2831853 / 22.0;
            let a = round(atan2(d.y, d.x) / step_round) * step_round;
            let way = vec2f(cos(a), sin(a));
            let spark = min(length(d - way * reach), length(d - way * reach * 0.6) * 1.5);
            col += tint * (1.0 - burst * burst / 4.0) * (smoothstep(0.010, 0.0, spark) + 0.55 * exp(-spark * 110.0));
        }
    }
    return col;
}

// The cardinal flies in from beyond one side of the screen, sits on his hat, and flies on until it
// is off the other.
fn visitor(under: vec3f, p: vec2f) -> vec3f {
    let now = current_antic();
    let visit = now.y;
    if (i32(now.x) != CARDINAL || visit < 0.0 || visit > 8.5) {
        return under;
    }
    let aspect = u.res.x / u.res.y;
    let spot = stand();
    let perch = spot.xy + vec2f(0.01, 1.07) * spot.z;
    let come = clamp(visit / 1.8, 0.0, 1.0);
    let go = clamp((visit - 5.0) / 3.5, 0.0, 1.0);
    var at = mix(vec2f(aspect + 0.1, 0.8), perch, vec2f(come * (2.0 - come), smoothstep(0.0, 1.0, come)));
    at = mix(at, vec2f(-0.15, 0.85), vec2f(go * go, smoothstep(0.0, 1.0, go)));
    // Hopping while it sits.
    at.y += 0.005 * abs(sin(visit * 7.0)) * during(visit, 2.6, 2.8, 4.2, 4.4);
    let q = (p - at) / spot.z;
    if (dot(q, q) > 0.04) {
        return under;
    }
    let flap = 1.0 - during(visit, 1.6, 1.8, 5.0, 5.1);
    return cardinal(under, q, flap, 1.2 / (u.res.y * spot.z));
}

// Where a juggled snowball is, `go` running from 0 to 1 each time round: high over his head from
// his right to his left, then low across his middle and back again.
fn toss(go: f32) -> vec2f {
    if (go < 0.72) {
        let a = go / 0.72;
        return vec2f(0.37 - 0.74 * a, 0.66 + 2.1 * a * (1.0 - a));
    }
    let b = (go - 0.72) / 0.28;
    return vec2f(-0.37 + 0.74 * b, 0.66 - 0.5 * b * (1.0 - b));
}

// His plaid blanket, where the signed distance `d` is inside.
fn blanket(under: vec3f, q: vec2f, d: f32, soft: f32) -> vec3f {
    var wool = vec3f(0.86, 0.52, 0.16);
    wool *= 1.0 - 0.35 * step(0.6, fract(q.x * 9.0)) - 0.25 * step(0.6, fract(q.y * 9.0));
    wool = mix(wool, vec3f(0.95, 0.88, 0.70), max(step(0.93, fract(q.x * 9.0 + 0.2)),
                                                  step(0.93, fract(q.y * 9.0 + 0.2))));
    // Soft folds, then darker round the sides and along the very edge.
    wool *= 0.90 + 0.14 * sin(q.x * 48.0 + 2.5 * sin(q.y * 7.0));
    wool *= 1.0 - 0.3 * smoothstep(0.1, 0.34, abs(q.x));
    wool *= 1.0 - 0.3 * smoothstep(-0.018, 0.0, d);
    return lay(under, wool, d, soft);
}

// A bible, `p` from the middle of it, `spread` going from 0, shut, to 1, open.
fn bible(under: vec3f, p: vec2f, spread: f32, soft: f32) -> vec3f {
    let half = vec2f(mix(0.058, 0.13, spread), 0.076);
    let edge = abs(p) - half;
    var col = lay(under, vec3f(0.24, 0.09, 0.07), max(edge.x, edge.y), soft);
    let gold = vec3f(0.95, 0.76, 0.32);
    if (spread < 0.5) {
        // Its cover, with a cross.
        let cross_d = min(max(abs(p.x) - 0.008, abs(p.y) - 0.045),
                          max(abs(p.x) - 0.028, abs(p.y - 0.016) - 0.008));
        return lay(col, gold, cross_d, soft);
    }
    // Two pages of small print, and a ribbon to keep the place.
    let page = vec2f(abs(abs(p.x) - half.x * 0.5) - half.x * 0.43, abs(p.y) - 0.062);
    var paper = vec3f(0.96, 0.92, 0.82) * (0.8 + 0.2 * smoothstep(0.0, 0.035, abs(p.x)));
    let line = step(0.55, fract(p.y * 62.0)) * step(abs(abs(p.x) - half.x * 0.5), half.x * 0.34)
             * step(abs(p.y), 0.048);
    paper *= 1.0 - 0.45 * line;
    col = lay(col, paper, max(page.x, page.y), soft);
    return lay(col, vec3f(0.75, 0.08, 0.10), max(abs(p.x - 0.006) - 0.006, abs(p.y + 0.05) - 0.052), soft);
}

// How large the mug is drawn.
const MUG = 1.4;

// A mug of hot tea, `p` from the middle of it, its handle to the right and the tag of its tea bag
// hanging over the side.
fn mug(under: vec3f, p: vec2f, soft: f32) -> vec3f {
    let blue = vec3f(0.16, 0.36, 0.72);
    let handle = abs(length(p - vec2f(0.05, -0.002)) - 0.026) - 0.009;
    var col = lay(under, blue * 0.85, handle, soft);
    let edge = abs(p) - vec2f(0.036, 0.040);
    let body = length(max(edge, vec2f(0.0))) + min(max(edge.x, edge.y), 0.0) - 0.012;
    col = lay(col, blue * (1.15 - 0.45 * smoothstep(-0.04, 0.045, p.x)), body, soft);
    // A white band, and the tea just showing at the top.
    col = lay(col, vec3f(0.92, 0.93, 0.96), max(body, abs(p.y + 0.008) - 0.008), soft);
    col = lay(col, vec3f(0.55, 0.26, 0.07), oval(p - vec2f(0.0, 0.048), vec2f(0.040, 0.009)), soft);
    col = lay(col, vec3f(0.90, 0.88, 0.80), stick(p, vec2f(-0.02, 0.05), vec2f(-0.052, -0.002), 0.0025), soft);
    let tag = abs(p - vec2f(-0.053, -0.016)) - vec2f(0.013, 0.016);
    return lay(col, vec3f(0.96, 0.82, 0.40), max(tag.x, tag.y), soft);
}

// A little Christmas tree in a pot, `p` from the foot of the pot.
fn tree(under: vec3f, p: vec2f, soft: f32) -> vec3f {
    let pot = max(abs(p.x) - 0.045 - 0.2 * p.y, max(-p.y, p.y - 0.07));
    var col = lay(under, vec3f(0.70, 0.20, 0.14), pot, soft);
    for (var i = 0; i < 3; i++) {
        let low = 0.07 + 0.085 * f32(i);
        let wide = 0.17 - 0.032 * f32(i);
        let d = max(low - p.y, abs(p.x) - wide * (1.0 - (p.y - low) / 0.17));
        let green = vec3f(0.05, 0.34, 0.17) * (0.85 + 0.35 * smoothstep(low, low + 0.12, p.y));
        col = lay(col, green, d, soft);
    }
    // Lights of several colours, twinkling.
    var spots = array<vec2f, 9>(vec2f(-0.10, 0.10), vec2f(0.00, 0.12), vec2f(0.10, 0.095),
                                vec2f(-0.055, 0.18), vec2f(0.05, 0.20), vec2f(-0.02, 0.255),
                                vec2f(0.045, 0.285), vec2f(-0.035, 0.32), vec2f(0.01, 0.36));
    var shades_of = array<vec3f, 4>(vec3f(1.0, 0.25, 0.2), vec3f(1.0, 0.8, 0.25),
                                    vec3f(0.35, 0.65, 1.0), vec3f(1.0, 0.45, 0.9));
    for (var i = 0; i < 9; i++) {
        let lit = 0.65 + 0.35 * sin(u.time * 3.0 + f32(i) * 2.3);
        let d = length(p - spots[i]);
        col += shades_of[i % 4] * 0.35 * lit * exp(-d * 60.0);
        col = lay(col, shades_of[i % 4] * (0.6 + 0.4 * lit), d - 0.013, soft);
    }
    // A star on top, shining.
    let at = p - vec2f(0.0, 0.43);
    let points = min(abs(at.x) * 3.0 + abs(at.y), abs(at.x) + abs(at.y) * 3.0) - 0.04;
    col += vec3f(1.0, 0.8, 0.35) * 0.4 * exp(-length(at) * 30.0) * (0.85 + 0.15 * sin(u.time * 2.0));
    return lay(col, vec3f(1.0, 0.88, 0.40), points * 0.4, soft);
}

// The snowman stands in front of the village, somewhere new beside each one.
fn snowman(under: vec3f, p: vec2f) -> vec3f {
    let spot = stand();
    var q = (p - spot.xy) / spot.z;
    if (abs(q.x) > 0.75 || q.y < -0.08 || q.y > 1.4) {
        return under;
    }
    let soft = 1.2 / (u.res.y * spot.z);
    let t = u.time;
    var col = under;

    let now = current_antic();
    let antic = i32(now.x);
    let since = now.y;
    // Out of range for every antic but the one that is on.
    let s = array<f32, 2>(-100.0, since);
    let wave = s[i32(antic == WAVE)];
    let sneeze = s[i32(antic == SNEEZE)];
    let slip = s[i32(antic == SLIPPED_HAT)];
    let juggle = s[i32(antic == JUGGLE)];
    let visit = s[i32(antic == CARDINAL)];
    let shades = s[i32(antic == SHADES)];
    let hop = s[i32(antic == HEAD_HOP)];
    let shiver = s[i32(antic == SHIVER)];
    let pray = s[i32(antic == PRAY)];
    let teatime = s[i32(antic == TEA)];
    let festivity = s[i32(antic == TREE)];
    let catching = s[i32(antic == FLAKE)];
    let fight = s[i32(antic == FIGHT)];
    let reading = s[i32(antic == NEWS)];
    let doze = s[i32(antic == DOZE)];
    let carol = s[i32(antic == CAROL)];
    let party = s[i32(antic == NEW_YEAR)];

    // His shadow on the snow.
    col *= 1.0 - 0.35 * exp(-dot(q / vec2f(0.3, 0.045), q / vec2f(0.3, 0.045)));

    let breeze = sin(t * 1.1) * 0.6 + sin(t * 2.7) * 0.4;

    // Cold gets to him, so he trembles until his blanket has warmed him up.
    let chill = during(shiver, 0.0, 0.4, 3.2, 4.4);
    let still = q;
    q.x += 0.009 * sin(t * 38.0) * chill;

    // Where his hands are.
    var left = vec2f(-0.36, 0.46 + 0.012 * sin(t * 0.8));
    var right = vec2f(0.37, 0.50);
    let waving = during(wave, 0.0, 0.8, 4.2, 5.0);
    right = mix(right, vec2f(0.34 + sin(t * 5.0) * 0.07, 0.80), waving);
    // He brings three snowballs out from behind his back, juggles them, and puts them away again.
    let fetched = during(juggle, 0.8, 1.5, 6.8, 7.5);
    let tossing = during(juggle, 1.5, 2.1, 5.8, 6.4);
    let holding = during(juggle, 0.0, 0.5, 7.5, 8.2);
    let bob = 0.045 * sin(juggle * 7.5) * tossing;
    let left_grip = mix(vec2f(-0.05, 0.46), vec2f(-0.35, 0.62), fetched) - vec2f(0.0, -bob);
    let right_grip = mix(vec2f(0.05, 0.46), vec2f(0.35, 0.62), fetched) + vec2f(0.0, -bob);
    left = mix(left, left_grip, holding);
    right = mix(right, right_grip, holding);
    // Two in his right hand and one in his left, until they are in the air.
    var held = array<vec2f, 3>(right_grip + vec2f(-0.005, 0.045), left_grip + vec2f(0.0, 0.045),
                               right_grip + vec2f(0.055, 0.025));
    var balls: array<vec2f, 3>;
    for (var i = 0; i < 3; i++) {
        let go = fract((juggle - 1.5) * 0.8 + f32(i) / 3.0);
        balls[i] = mix(held[i], toss(go), tossing);
    }
    // Out of sight behind him until they are clear of his sides.
    let balls_in_front = juggle >= 1.5 && juggle < 6.8;
    let juggled = juggle > 0.5 && juggle < 7.5;
    // He brings his sunglasses out from behind his back, puts them on, and later puts them away.
    let behind = vec2f(0.0, 0.47);
    let aside = vec2f(0.28, 0.62);
    let drawn = during(shades, 0.9, 1.6, 5.5, 6.2);
    let worn = during(shades, 1.6, 2.3, 4.8, 5.5);
    let glasses = mix(mix(behind, aside, drawn), vec2f(0.0, 0.808), worn);
    let reach = during(shades, 0.0, 0.6, 2.4, 2.9) + during(shades, 4.3, 4.8, 6.5, 7.1);
    right = mix(right, glasses + vec2f(0.138, 0.01), reach);
    // Out of sight behind him until they are clear of his side.
    let in_front = shades >= 1.6 && shades < 5.5;
    let carried = shades > 0.6 && shades < 6.5;
    // Flailing about while he cannot see.
    let blind = during(slip, 0.6, 1.0, 3.4, 3.8);
    left = mix(left, vec2f(-0.33, 0.70 + 0.09 * sin(t * 11.0)), blind);
    right = mix(right, vec2f(0.33, 0.70 + 0.09 * sin(t * 11.0 + 2.0)), blind);
    // Thrown up in alarm when his head leaves.
    let alarm = during(hop, 0.2, 0.6, 2.4, 3.0);
    left = mix(left, vec2f(-0.31, 0.84), alarm);
    right = mix(right, vec2f(0.31, 0.84), alarm);
    // He brings out his bible, opens it, bows his head over it and prays.
    let book_out = during(pray, 0.8, 1.5, 11.4, 12.1);
    let book_front = during(pray, 1.5, 2.2, 10.7, 11.4);
    let book_spread = during(pray, 2.5, 3.1, 10.0, 10.6);
    let bow = during(pray, 4.3, 5.1, 9.0, 9.8);
    let book_at = mix(mix(vec2f(0.02, 0.47), vec2f(0.30, 0.56), book_out), vec2f(0.0, 0.48), book_front);
    let book_edge = mix(0.058, 0.13, book_spread);
    right = mix(right, book_at + vec2f(book_edge, -0.02), during(pray, 0.0, 0.6, 12.1, 12.7));
    left = mix(left, vec2f(-book_edge, 0.46), during(pray, 1.8, 2.5, 10.4, 11.0));
    let book_in_front = pray >= 1.5 && pray < 11.4;
    let book_carried = pray > 0.6 && pray < 12.1;
    // He brings out a mug of hot tea, sips it, smiles, sips again and puts it away.
    let tea_out = during(teatime, 0.8, 1.5, 10.7, 11.4);
    let tea_front = during(teatime, 1.5, 2.2, 10.0, 10.7);
    let tea_sip = during(teatime, 2.9, 3.6, 4.8, 5.4) + during(teatime, 7.2, 7.9, 8.8, 9.4);
    let tea_glad = during(teatime, 5.3, 5.8, 6.7, 7.2) + during(teatime, 9.3, 9.8, 10.4, 10.9);
    let tea_rest = mix(mix(vec2f(0.02, 0.47), vec2f(0.30, 0.56), tea_out), vec2f(0.04, 0.53), tea_front);
    let tea_at = mix(tea_rest, vec2f(0.035, 0.650), tea_sip);
    right = mix(right, tea_at + vec2f(0.07, -0.004) * MUG, during(teatime, 0.0, 0.6, 11.4, 12.0));
    let tea_in_front = teatime >= 1.5 && teatime < 10.7;
    let tea_carried = teatime > 0.6 && teatime < 11.4;
    // At Christmas time he holds up a little tree, on whichever side of him has more room.
    let side_of = select(1.0, -1.0, spot.x > 0.5 * u.res.x / u.res.y);
    let tree_out = during(festivity, 0.8, 1.9, 9.0, 10.1);
    let tree_at = mix(vec2f(0.0, 0.33), vec2f(side_of * 0.44, 0.31), tree_out);
    let tree_size = mix(0.5, 1.0, tree_out);
    let tree_held = during(festivity, 0.0, 0.6, 10.2, 10.8);
    let tree_grip = tree_at + vec2f(-side_of * 0.02, 0.025);
    if (side_of > 0.0) {
        right = mix(right, tree_grip, tree_held);
    } else {
        left = mix(left, tree_grip, tree_held);
    }
    if (festivity > 0.6 && festivity < 10.3) {
        col = tree(col, (q - tree_at) / tree_size, soft / tree_size);
    }

    // A snowball hits him; he laughs, and throws one back.
    let hit = during(fight, 1.6, 1.65, 2.4, 2.9);
    let laugh = during(fight, 2.6, 3.0, 4.0, 4.4) + during(fight, 7.2, 7.6, 8.8, 9.2);
    let ammo_back = vec2f(0.0, 0.46);
    let ammo_up = vec2f(side_of * 0.28, 0.92);
    let ammo_let_go = vec2f(side_of * 0.44, 0.76);
    var ammo = mix(ammo_back, ammo_up, during(fight, 4.9, 5.7, 20.0, 21.0));
    ammo = mix(ammo, ammo_let_go, smoothstep(6.0, 6.3, fight));
    let throwing = during(fight, 4.0, 4.5, 6.7, 7.4);
    if (side_of > 0.0) {
        right = mix(right, ammo, throwing);
    } else {
        left = mix(left, ammo, throwing);
    }
    let ammo_shown = fight > 4.5 && fight < 6.3;
    let ammo_in_front = fight >= 5.4;

    // He reads the paper, peeping over the top of it.
    let paper_out = during(reading, 0.8, 1.5, 11.8, 12.5);
    let paper_front = during(reading, 1.5, 2.2, 11.1, 11.8);
    let paper_spread = during(reading, 2.3, 3.0, 10.4, 11.1);
    let peep = during(reading, 5.0, 5.5, 6.4, 6.9) + during(reading, 8.6, 9.1, 9.7, 10.2);
    let paper_at = mix(mix(vec2f(0.02, 0.47), vec2f(0.32, 0.56), paper_out),
                       vec2f(0.0, 0.60 - 0.09 * peep), paper_front);
    let paper_half = mix(0.055, 0.25, paper_spread);
    right = mix(right, paper_at + vec2f(paper_half, -0.03), during(reading, 0.0, 0.6, 12.5, 13.1));
    left = mix(left, vec2f(-paper_half, paper_at.y - 0.03), during(reading, 1.8, 2.5, 10.8, 11.5));
    let paper_in_front = reading >= 1.5 && reading < 11.8;
    let paper_carried = reading > 0.6 && reading < 12.5;

    // He sings from his book of carols.
    let song_out = during(carol, 0.8, 1.5, 13.0, 13.7);
    let song_front = during(carol, 1.5, 2.2, 12.3, 13.0);
    let song_spread = during(carol, 2.4, 3.0, 11.6, 12.2);
    let singing = during(carol, 3.2, 3.6, 11.0, 11.4);
    let song_at = mix(mix(vec2f(0.02, 0.47), vec2f(0.30, 0.56), song_out), vec2f(0.0, 0.47), song_front);
    let song_edge = mix(0.058, 0.13, song_spread);
    right = mix(right, song_at + vec2f(song_edge, -0.02), during(carol, 0.0, 0.6, 13.7, 14.3));
    left = mix(left, vec2f(-song_edge, 0.45), during(carol, 1.8, 2.5, 12.0, 12.6));
    let song_in_front = carol >= 1.5 && carol < 13.0;
    let song_carried = carol > 0.6 && carol < 13.7;

    // At New Year he puts on a party hat and blows a squeaker while the fireworks go up.
    let cone_out = during(party, 0.8, 1.5, 14.0, 14.7);
    let cone_on = during(party, 1.5, 2.3, 13.2, 14.0);
    let cone_at = mix(mix(vec2f(0.0, 0.40), vec2f(0.34, 0.80), cone_out), vec2f(0.015, 0.975), cone_on);
    let cone_held = during(party, 0.0, 0.6, 2.4, 2.9) + during(party, 12.6, 13.1, 14.7, 15.3);
    right = mix(right, cone_at + vec2f(0.08, 0.02), cone_held);
    let cheering = during(party, 3.2, 3.6, 12.0, 12.5);
    left = mix(left, vec2f(-0.30, 0.82 + 0.05 * sin(t * 7.0)), cheering);
    right = mix(right, vec2f(0.30, 0.82 + 0.05 * sin(t * 7.0 + 2.0)), cheering);
    let cone_in_front = party >= 1.5 && party < 14.0;
    let cone_carried = party > 0.6 && party < 14.7;

    // He fetches a blanket from behind his back, wraps up in it, and later puts it away.
    let unfurl = during(shiver, 1.8, 2.6, 8.2, 8.9);
    let wrap = during(shiver, 2.8, 3.8, 7.4, 8.2);
    let taking = during(shiver, 1.0, 1.5, 9.1, 9.7);
    let grip = mix(mix(vec2f(0.04, 0.47), vec2f(0.40, 0.66), unfurl), vec2f(0.05, 0.57), wrap);
    left = mix(left, grip * vec2f(-1.0, 1.0), taking);
    right = mix(right, grip, taking);
    // Its half width at the top and at the hem, and how high each of those is.
    let top_half = mix(mix(0.05, 0.42, unfurl), 0.19, wrap);
    let hem_half = mix(mix(0.05, 0.36, unfurl), 0.32, wrap);
    let top = mix(0.49, 0.64, unfurl);
    let hem = mix(0.43, 0.05, unfurl);
    // Held out it hangs straight; round him it follows his shape, rounded at the shoulders.
    let flat_wide = mix(hem_half, top_half, clamp((q.y - hem) / (top - hem), 0.0, 1.0));
    let draped = mix(mix(0.31, 0.23, smoothstep(0.12, 0.45, q.y)), 0.12, smoothstep(0.48, 0.67, q.y));
    let wide = mix(flat_wide, draped, wrap);
    let wrapped = shiver > 1.5 && shiver < 9.1;
    col = arm(col, q, vec2f(-0.13, 0.52), left, soft);
    col = arm(col, q, vec2f(0.13, 0.54), right, soft);

    if (carried && !in_front) {
        col = sunglasses(col, q - glasses, -1.0, soft);
    }

    if (juggled && !balls_in_front) {
        for (var i = 0; i < 3; i++) {
            col = ball(col, q, balls[i], 0.045, soft);
        }
    }

    // The part of the blanket behind him.
    if (wrapped) {
        let sag = 0.05 * (1.0 - wrap) * max(1.0 - pow(q.x / top_half, 2.0), 0.0);
        let d = max(abs(q.x) - wide, max(q.y - top + sag, hem - q.y));
        col = blanket(col, q, d, soft);
    }

    if (book_carried && !book_in_front) {
        col = bible(col, q - book_at, 0.0, soft);
    }

    if (tea_carried && !tea_in_front) {
        col = mug(col, (q - tea_at) / MUG, soft / MUG);
    }

    if (ammo_shown && !ammo_in_front) {
        col = ball(col, q, ammo, 0.05, soft);
    }
    if (paper_carried && !paper_in_front) {
        col = newspaper(col, q - paper_at, 0.0, soft);
    }
    if (song_carried && !song_in_front) {
        col = songbook(col, q - song_at, 0.0, soft);
    }
    if (cone_carried && !cone_in_front) {
        col = party_hat(col, q - cone_at, soft);
    }

    col = ball(col, q, vec2f(0.0, 0.22), 0.23, soft);
    col = ball(col, q, vec2f(0.0, 0.50), 0.17, soft);
    let coal = vec3f(0.05, 0.05, 0.08);
    for (var i = 0; i < 3; i++) {
        col = lay(col, coal, length(q - vec2f(0.0, 0.55 - 0.085 * f32(i))) - 0.018, soft);
    }

    // The head tilts from side to side, rears back and jerks forward to sneeze, and now and then
    // hops right off, spins once round and lands again.
    let rear = during(sneeze, 0.0, 1.5, 1.55, 1.7);
    let achoo = during(sneeze, 1.55, 1.7, 1.9, 2.5);
    let flight = clamp((hop - 0.4) / 2.0, 0.0, 1.0);
    let lift = vec2f(0.0, 0.34 * 4.0 * flight * (1.0 - flight) - 0.035 * during(hop, 2.35, 2.5, 2.55, 2.8));
    let admire = during(festivity, 1.6, 2.4, 8.6, 9.4);
    let tilt = 0.09 * sin(t * 0.45) * (1.0 - max(bow, admire)) - 0.14 * side_of * admire
             + 0.2 * rear - 0.25 * achoo
             + 6.2831853 * smoothstep(0.0, 1.0, flight)
             + 0.20 * during(doze, 2.0, 4.5, 10.4, 10.6) + 0.11 * sin(t * 3.1) * singing
             - 0.10 * during(catching, 1.0, 2.0, 5.0, 6.0);
    // Asleep, his head sags and rises as he breathes; he wakes with a jolt.
    let asleep = during(doze, 2.5, 4.5, 10.4, 10.6);
    let jolt = during(doze, 10.4, 10.6, 10.8, 11.4);
    let head = vec2f(0.0, 0.76);
    let nod = vec2f(0.0, 0.015 * rear - 0.04 * achoo - 0.018 * bow
                         - (0.020 + 0.006 * sin(t * 2.0)) * asleep + 0.025 * jolt
                         + 0.008 * sin(t * 18.0) * laugh - 0.020 * hit);
    let h = turn(q - head - lift - nod, tilt) + head;
    col = ball(col, h, head, 0.14, soft);

    // Rosy cheeks.
    for (var side = -1.0; side <= 1.0; side += 2.0) {
        let c = (h - vec2f(side * 0.083, 0.752)) / vec2f(0.034, 0.024);
        col = mix(col, vec3f(0.98, 0.45, 0.50), 0.6 * exp(-dot(c, c)));
    }
    // Where he is looking: about him, or at whatever has caught his interest.
    var gaze = vec2f(sin(t * 0.37), sin(t * 0.23)) * vec2f(0.008, 0.004);
    let lost = during(sneeze, 2.6, 2.9, 4.4, 4.7);
    gaze = mix(gaze, vec2f(0.016, -0.014), lost);
    gaze = mix(gaze, vec2f(0.014 * cos(juggle * 5.0), 0.012), tossing);
    gaze = mix(gaze, vec2f(0.0, -0.016), during(pray, 2.8, 3.2, 10.0, 10.5));
    gaze = mix(gaze, vec2f(side_of * 0.017, -0.006), admire);
    gaze = mix(gaze, vec2f(0.008, -0.015), during(teatime, 2.1, 2.5, 3.0, 3.4));
    gaze = mix(gaze, vec2f(0.006, 0.018), during(catching, 0.3, 1.0, 4.2, 4.6));
    gaze = mix(gaze, vec2f(side_of * 0.018, 0.0), during(fight, 0.3, 0.8, 1.4, 1.6) + during(fight, 4.6, 5.0, 8.2, 8.6));
    gaze = mix(gaze, vec2f(sin(t * 1.3) * 0.012, -0.013), during(reading, 2.8, 3.2, 10.2, 10.6) * (1.0 - peep));
    gaze = mix(gaze, vec2f(sin(t * 9.0) * 0.018, 0.0), during(doze, 11.2, 11.5, 12.6, 13.0));
    let perched = during(visit, 1.2, 1.8, 4.8, 5.4);
    // Cross eyed, trying to see the bird on his hat.
    let crossed = perched * during(visit, 2.2, 2.5, 4.6, 4.9);
    let surprise = max(during(hop, 0.3, 0.5, 3.2, 3.6),
                       max(jolt, during(fight, 1.6, 1.7, 2.3, 2.7)));
    // Eyes, with a glint in each, which blink.
    let snug = during(shiver, 4.0, 4.5, 6.9, 7.4);
    let squeeze = max(max(during(sneeze, 0.9, 1.4, 1.9, 2.1), bow), max(snug, 0.45 * chill));
    // His eyes close as he drinks, and again in contentment.
    var lids = max(squeeze, max(tea_sip, tea_glad));
    lids = max(lids, max(during(catching, 4.6, 5.0, 7.4, 7.8), laugh));
    lids = max(lids, max(during(doze, 1.0, 3.0, 10.4, 10.5), 0.7 * singing * step(0.0, sin(t * 0.9))));
    let blink = (1.0 - 0.85 * smoothstep(0.12, 0.0, abs(t % 4.3 - 4.0))) * (1.0 - 0.9 * lids);
    for (var side = -1.0; side <= 1.0; side += 2.0) {
        let look = mix(gaze, vec2f(-side * 0.018, 0.016), crossed);
        let e = h - vec2f(side * 0.05, 0.805) - look;
        col = lay(col, coal, oval(e, vec2f(0.021, 0.026 * blink) * (1.0 + 0.35 * surprise)), soft);
        if (blink > 0.8) {
            col = lay(col, vec3f(1.0), length(e - vec2f(-0.007, 0.009)) - 0.006, soft);
        }
    }
    // A wide smile of coal, which rounds to an "o" when he is startled or about to sneeze.
    let yawn = during(doze, 0.4, 1.0, 1.9, 2.5);
    let note_shape = singing * (0.5 + 0.5 * sin(t * 6.5));
    let round_mouth = max(max(surprise, during(sneeze, 0.3, 0.9, 1.8, 2.2)),
                          max(yawn, max(note_shape, during(catching, 1.4, 1.9, 4.8, 5.2))));
    let gape = 1.0 + 0.7 * yawn + 0.25 * note_shape;
    let grin = 1.0 + 0.9 * during(shades, 2.2, 2.7, 4.5, 5.0) + 0.7 * snug + 0.9 * admire + 0.9 * tea_glad
               + 0.9 * during(catching, 5.0, 5.4, 7.6, 8.2) + 1.0 * laugh;
    for (var i = 0; i < 7; i++) {
        let a = f32(i) / 3.0 - 1.0;
        let smile = vec2f(a * 0.072, 0.695 + 0.034 * a * a * grin - 0.012 * (grin - 1.0));
        let open = f32(i) / 7.0 * 6.2831853;
        let o = vec2f(cos(open) * 0.028 * gape, 0.698 - 0.008 * (gape - 1.0) + sin(open) * 0.026 * gape);
        // Chattering.
        let jag = (f32(i % 2) - 0.5) * 0.03 * sin(t * 30.0);
        let chatter = vec2f(a * 0.06, 0.695 + jag);
        let mouth = mix(mix(smile, o, round_mouth), chatter, chill);
        col = lay(col, coal, length(h - mouth) - 0.0105, soft);
    }
    // Carrot nose: a cone pointing a little to one side. A good sneeze sends it flying into the
    // snow, from where it finds its own way back.
    let out = clamp((sneeze - 1.65) / 0.8, 0.0, 1.0);
    let home = smoothstep(4.6, 5.5, sneeze);
    let gone = out * (1.0 - home);
    let shift = vec2f(0.42 * gone, -0.68 * gone * gone + 0.9 * out * (1.0 - out)
                                   + 1.0 * home * (1.0 - home));
    let root = vec2f(0.0, 0.757);
    let tip = vec2f(0.115, 0.737);
    // Loose, it tumbles in the frame of the world; in place, it goes with the head.
    let loose = min(gone * 6.0, 1.0);
    let spin = (out * (1.0 - home)) * 8.0 + home * 4.566;
    let flying = turn(q - root - shift - vec2f(0.05, 0.0), select(0.0, spin, loose > 0.0)) + root + vec2f(0.05, 0.0);
    let n = mix(h, flying, loose);
    let along = clamp(dot(n - root, tip - root) / dot(tip - root, tip - root), 0.0, 1.0);
    let carrot = length(n - mix(root, tip, along)) - mix(0.024, 0.003, along);
    let orange = mix(vec3f(1.0, 0.55, 0.10), vec3f(0.80, 0.32, 0.04),
                     smoothstep(0.012, -0.018, n.y - mix(root.y, tip.y, along)));
    // Kept back until the scarf is on, so that a fallen nose lies in front of it.
    let nose_at = carrot;

    // A knitted hat with a turned-up brim and a bobble. It sometimes slides down over his eyes,
    // until he shakes it off high enough to land where it belongs.
    let down = during(slip, 0.4, 0.8, 3.3, 3.6);
    let pop = clamp((slip - 3.5) / 1.1, 0.0, 1.0);
    let hat_at = vec2f(0.0, -0.075 * down + 0.22 * 4.0 * pop * (1.0 - pop));
    let k = turn(h - hat_at - vec2f(0.0, 0.87), 0.12 * sin(t * 9.0) * blind) + vec2f(0.0, 0.87);
    let wool = vec3f(0.16, 0.45, 0.30) * (0.85 + 0.15 * sin(k.x * 260.0));
    let crown = max(oval(k - vec2f(0.0, 0.868), vec2f(0.118, 0.125)), 0.868 - k.y);
    col = lay(col, wool, crown, soft);
    let brim = stick(k, vec2f(-0.11, 0.872), vec2f(0.11, 0.872), 0.027);
    col = lay(col, vec3f(0.86, 0.84, 0.80) * (0.88 + 0.12 * sin(k.x * 300.0)), brim, soft);
    col = ball(col, k, vec2f(0.012 * breeze, 1.005), 0.038, soft);

    // A striped scarf, its tail stirring in the breeze.
    let red = vec3f(0.80, 0.10, 0.13);
    let cream = vec3f(0.93, 0.88, 0.76);
    let drop = clamp((0.64 - q.y) / 0.22, 0.0, 1.0);
    let tail_x = q.x + 0.085 + drop * drop * 0.05 * (1.0 + breeze);
    let tail = max(abs(tail_x) - (0.036 + 0.01 * drop), max(q.y - 0.65, 0.41 - q.y));
    col = lay(col, mix(red, cream, step(0.6, fract(q.y * 17.0))) * 0.85, tail, soft);
    let neckband = stick(q, vec2f(-0.105, 0.648 - 0.004 * breeze), vec2f(0.105, 0.648), 0.033)
             - 0.006 * (1.0 - min(q.x * q.x * 90.0, 1.0));
    col = lay(col, mix(red, cream, step(0.72, fract(q.x * 14.0))), neckband, soft);

    col = lay(col, orange, nose_at, soft);
    if (in_front) {
        col = sunglasses(col, mix(q, h, worn) - glasses, (shades - 3.5) * 0.35, soft);
    }

    // The sneeze blows out a cloud of snow.
    let puff = clamp((sneeze - 1.6) / 0.9, 0.0, 1.0);
    if (puff > 0.0 && puff < 1.0) {
        for (var i = 0; i < 14; i++) {
            let k2 = f32(i);
            let way = vec2f(hash(k2 + 3.0) - 0.3, hash(k2 + 19.0) - 0.7);
            let at = vec2f(0.03, 0.70) + way * puff * 0.6;
            col = mix(col, vec3f(0.95, 0.97, 1.0),
                      (1.0 - puff) * smoothstep(0.02, 0.0, length(q - at)));
        }
    }
    if (balls_in_front) {
        for (var i = 0; i < 3; i++) {
            col = ball(col, q, balls[i], 0.045, soft);
        }
    }
    if (tea_in_front) {
        // It tips towards his mouth as he drinks.
        col = mug(col, turn(q - tea_at, -0.35 * tea_sip) / MUG, soft / MUG);
        let hand = tea_at + vec2f(0.074, -0.006) * MUG;
        col = arm(col, q, hand + vec2f(0.05, -0.035), hand, soft);
        // Steam curling up from it.
        for (var i = 0; i < 2; i++) {
            let rise = q.y - tea_at.y - 0.08;
            if (rise > 0.0 && rise < 0.17) {
                let sway = 0.014 * sin(rise * 55.0 - t * 2.6 + f32(i) * 3.0) * min(rise * 25.0, 1.0);
                let across = q.x - tea_at.x - (f32(i) - 0.5) * 0.034 - sway;
                let wisp = smoothstep(0.014 + rise * 0.05, 0.0, abs(across))
                         * (1.0 - rise / 0.17) * (1.0 - 0.7 * tea_sip);
                col = mix(col, vec3f(0.92, 0.94, 1.0), 0.8 * wisp);
            }
        }
    }

    // The tongue out, and the flake that lands on it.
    let tongue = during(catching, 1.8, 2.4, 4.9, 5.3);
    if (tongue > 0.0) {
        let tongue_end = vec2f(0.004, 0.695 - 0.045 * tongue);
        col = lay(col, vec3f(0.92, 0.35, 0.45), stick(h, vec2f(0.0, 0.695), tongue_end, 0.022 * tongue), soft);
    }
    if (catching > 0.0 && catching < 5.4) {
        let fall = smoothstep(0.0, 4.4, catching);
        let flake_at = mix(vec2f(0.34, 1.38), vec2f(0.006, 0.655), fall)
                     + vec2f(0.12 * sin(catching * 2.6) * (1.0 - fall), 0.0);
        col = big_flake(col, q - flake_at, 0.045 * (1.0 - smoothstep(4.5, 5.3, catching)), soft);
    }
    // The snowball bursts, and the pieces drop to the ground.
    if (fight > 1.6 && fight < 4.0) {
        let gone = fight - 1.6;
        for (var i = 0; i < 16; i++) {
            let k = f32(i);
            let way = vec2f(hash(k + 101.0) - 0.5, hash(k + 137.0) - 0.35);
            var bit = vec2f(side_of * 0.02, 0.70) + way * (0.09 + 0.28 * (1.0 - exp(-gone * 5.0)));
            bit.y -= 0.32 * gone * gone;
            if (bit.y > 0.02) {
                col = lay(col, vec3f(0.95, 0.97, 1.0), length(q - bit) - 0.012 - 0.016 * hash(k), soft);
            }
        }
    }
    if (ammo_shown && ammo_in_front) {
        col = ball(col, q, ammo, 0.05, soft);
    }
    if (paper_in_front) {
        col = newspaper(col, q - paper_at, paper_spread, soft);
        for (var side = -1.0; side <= 1.0; side += 2.0) {
            let hand = paper_at + vec2f(side * (paper_half - 0.006), -0.04);
            let holding_on = select(during(reading, 1.8, 2.5, 10.8, 11.5), 1.0, side > 0.0);
            col = mix(col, arm(col, q, hand + vec2f(side * 0.055, -0.025), hand, soft), holding_on);
        }
    }
    if (song_in_front) {
        col = songbook(col, q - song_at, song_spread, soft);
        for (var side = -1.0; side <= 1.0; side += 2.0) {
            let hand = song_at + vec2f(side * (song_edge - 0.005), -0.03);
            let holding_on = select(during(carol, 1.8, 2.5, 12.0, 12.6), 1.0, side > 0.0);
            col = mix(col, arm(col, q, hand + vec2f(side * 0.055, -0.025), hand, soft), holding_on);
        }
    }
    // Notes float up from him as he sings.
    if (carol > 3.4 && carol < 13.0) {
        for (var i = 0; i < 6; i++) {
            let age = carol - 3.4 - f32(i) * 1.25;
            if (age > 0.0 && age < 2.6) {
                let side = select(-1.0, 1.0, i % 2 == 0);
                let note_at = vec2f(side * (0.17 + 0.13 * age) + 0.03 * sin(age * 4.0), 0.74 + 0.23 * age);
                let faded = smoothstep(2.6, 1.8, age) * smoothstep(0.0, 0.25, age);
                col = mix(col, lay(col, vec3f(1.0, 0.86, 0.45), quaver(q - note_at), soft), faded);
            }
        }
    }
    // And Zs while he sleeps.
    if (doze > 3.5 && doze < 12.0) {
        for (var i = 0; i < 4; i++) {
            let age = doze - 3.5 - f32(i) * 1.7;
            if (age > 0.0 && age < 3.0) {
                let z_at = vec2f(0.17 + 0.09 * age + 0.02 * sin(age * 3.0), 0.90 + 0.14 * age);
                let faded = smoothstep(3.0, 2.0, age) * smoothstep(0.0, 0.3, age);
                col = mix(col, lay(col, vec3f(0.80, 0.90, 1.0), letter_z(q - z_at, 0.022 + 0.012 * age), soft), faded);
            }
        }
    }
    if (cone_in_front) {
        col = party_hat(col, turn(mix(q, h, cone_on) - cone_at, -0.12 * cone_on), soft);
    }
    // The squeaker unrolls with each blow and curls up again.
    if (cheering > 0.0) {
        let blow = max(sin((party - 3.4) * 3.6), 0.0) * cheering;
        let start = vec2f(0.0, 0.69);
        let stop = start + vec2f(-0.05 - 0.24 * blow, -0.02 * blow);
        col = lay(col, vec3f(0.30, 0.80, 0.55), stick(h, start, stop, 0.014), soft);
        let curl = abs(length(h - stop - vec2f(0.0, -0.022 * (1.0 - blow))) - 0.022 * (1.0 - 0.6 * blow)) - 0.008;
        col = mix(col, lay(col, vec3f(0.95, 0.30, 0.55), curl, soft), cheering);
    }

    if (book_in_front) {
        col = bible(col, q - book_at, book_spread, soft);
        // A twig hand holds each side of it.
        for (var side = -1.0; side <= 1.0; side += 2.0) {
            let hand = book_at + vec2f(side * (book_edge - 0.005), -0.03);
            let holding_on = select(during(pray, 1.8, 2.5, 10.4, 11.0), 1.0, side > 0.0);
            let fingers = arm(col, q, hand + vec2f(side * 0.055, -0.025), hand, soft);
            col = mix(col, fingers, holding_on);
        }
    }

    // The two sides of the blanket close across his front, a twig hand holding each.
    if (wrapped && wrap > 0.0) {
        for (var side = -1.0; side <= 1.0; side += 2.0) {
            let across = q.x * side;
            let inner = mix(wide, -0.02, wrap);
            // Open at the neck, so that the scarf shows, and wavy along the hem.
            let neck_line = min(0.55 + 0.9 * abs(q.x), 0.65);
            let hem_line = 0.055 + 0.011 * sin(q.x * 34.0);
            let d = max(max(inner - across, across - wide), max(q.y - neck_line, hem_line - q.y));
            col = blanket(col, q, d, soft);
        }
        for (var side = -1.0; side <= 1.0; side += 2.0) {
            let hand = vec2f(side * mix(top_half, 0.035, wrap), 0.50);
            let held_col = arm(col, q, hand + vec2f(side * 0.05, -0.035), hand, soft);
            col = mix(col, held_col, smoothstep(0.6, 1.0, wrap));
        }
    }

    // Snow banked round his feet: a lumpy mound that melts into the ground.
    let lump = 0.004 * sin(still.x * 23.0) + 0.002 * sin(still.x * 41.0 + 1.0);
    let bank = still.y - (0.05 * (1.0 - min(still.x * still.x / 0.09, 1.0)) + lump * smoothstep(0.34, 0.2, abs(still.x)));
    let fill = mix(SNOW * vec3f(0.55, 0.62, 0.78), SNOW * 0.9, smoothstep(-0.07, 0.05, still.y));
    let cover = smoothstep(0.012, -0.012, bank) * smoothstep(0.4, 0.14, abs(still.x))
              * smoothstep(-0.07, 0.0, still.y);
    col = mix(col, fill, cover);
    return col;
}

// A wreath hung in a window, `p` from the middle of it: leaves, berries and a red bow.
fn wreath(under: vec3f, p: vec2f, r: f32) -> vec3f {
    let soft = 0.7 / u.res.y;
    let turns = atan2(p.y, p.x);
    let ring = abs(length(p) - r * (1.0 + 0.08 * sin(turns * 11.0))) - r * 0.30;
    let leaf = mix(vec3f(0.03, 0.22, 0.09), vec3f(0.10, 0.42, 0.16), 0.5 + 0.5 * sin(turns * 17.0));
    var col = lay(under, leaf, ring, soft);
    let red = vec3f(0.85, 0.08, 0.08);
    for (var i = 0; i < 3; i++) {
        let a = 0.5 + 2.1 * f32(i);
        col = lay(col, red, length(p - vec2f(cos(a), sin(a)) * r) - r * 0.15, soft);
    }
    // The bow at the foot: two loops and two tails.
    let q = vec2f(abs(p.x), p.y + r);
    let loops = oval(q - vec2f(r * 0.34, r * 0.04), vec2f(r * 0.36, r * 0.22));
    let tails = stick(q, vec2f(0.0), vec2f(r * 0.34, -r * 0.55), r * 0.11);
    return lay(col, red, min(loops, tails), soft);
}

fn scene(p: vec2f) -> vec3f {
    let aspect = u.res.x / u.res.y;
    // A screen above the village carries on from the top of the sky below it.
    let grounded = u.ground > 0.5;
    let up = select(1.0, p.y, grounded);
    var col = mix(vec3f(0.11, 0.13, 0.22), vec3f(0.012, 0.018, 0.045), smoothstep(0.1, 0.9, up));
    // The moon crosses the sky over half an hour or so.
    let path = fract(u.time / 1800.0 + 0.7);
    let moon = length(p - vec2f((path * 1.2 - 0.1) * aspect, 0.66 + 0.22 * sin(path * 3.14159)));
    col += vec3f(0.14, 0.16, 0.22) * exp(-moon * 7.0) * u.moon;
    col = mix(col, vec3f(0.85, 0.86, 0.8), smoothstep(0.043, 0.04, moon) * u.moon);

    // Sky and falling snow are all that there is above the village.
    if (!grounded) {
        return col + flakes(p, 0.0) + flakes(p, 1.0) + flakes(p, 2.0) + flakes(p, 3.0) * 0.8;
    }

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
                // At Christmas time some windows have a wreath, not the same ones in each village.
                if (abs(u.festive - 1.0) < 0.5 && hash2(data[at] * 631.0, sign(x) + 7.0) < 0.5) {
                    col = wreath(col, vec2f(wx, wy), min(half * 0.2, wall * 0.19) * 0.82);
                }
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

    col += flakes(p, 1.0);
    // The line that draws him is left out of the village's own shader: see scene.rs.
    if (u.snowman > 0.0) {
        col = mix(col, goings_on(visitor(snowman(col, p), p), p), u.snowman);
    }
    col += flakes(p, 2.0) + flakes(p, 3.0) * 0.8;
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
