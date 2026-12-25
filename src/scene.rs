//! Snowfall as one window draws it.

use crate::gpu::Gpu;
use crate::model::Model;
use crate::options::Options;
use bytemuck::{Pod, Zeroable};
use std::sync::{Arc, OnceLock};
use windows_sys::Win32::Foundation::SYSTEMTIME;
use windows_sys::Win32::System::SystemInformation::GetLocalTime;

/// The time between frames, in seconds.
pub const STEP: f32 = 1.0 / 60.0;
/// How long the picture takes to fade once its time is up.
const FADE_OUT: f32 = 20.0;
/// How long the snowman takes to fade in, if he was not ready when the picture first showed.
const FADE_IN: f32 = 1.5;
const SHADER: &str = include_str!("snowfall.wgsl");
/// The line of the shader that draws the snowman and all that he does.
const SNOWMAN: &str = "col = mix(col, goings_on(visitor(snowman(col, p), p), p), u.snowman);";

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct Uniforms {
    res: [f32; 2],
    time: f32,
    fade: f32,
    seed: f32,
    /// How far the snowman has faded in on the screen he stands on; 0 on the others.
    snowman: f32,
    offset: [f32; 2],
    scale: f32,
    world: f32,
    pace: f32,
    /// The saver's own two settings, in the order the shader names them.
    first: f32,
    second: f32,
    /// 1 where the village is, and 0 on a screen above it, which shows only sky and snow.
    ground: f32,
    /// 1 on a screen with nothing above it.
    moon: f32,
    /// The season, as `season` numbers them.
    festive: f32,
}

/// The season on a date: 1 from two weeks before Christmas to the day after it, 2 on New Year's
/// Eve and New Year's Day, and 0 the rest of the year.
fn season(month: u16, day: u16) -> u8 {
    match (month, day) {
        (12, 11..=26) => 1,
        (12, 31) | (1, 1) => 2,
        _ => 0,
    }
}

/// The season by the computer's own clock.
fn season_now() -> u8 {
    let mut now = SYSTEMTIME::default();
    // SAFETY: The pointer is to a local of the type the call fills.
    unsafe { GetLocalTime(&mut now) };
    season(now.wMonth, now.wDay)
}

/// Where a screen sits in the picture that all of them share.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    /// Its centre from the main screen's, in main screen heights, y up.
    pub offset: [f32; 2],
    /// Its height relative to the main screen's.
    pub scale: f32,
    /// Whether no screen is below it, so that the village stands on it.
    pub ground: bool,
    /// Whether no screen is above it, so that it has the moon.
    pub moon: bool,
    /// Whether the snowman stands on it.
    pub snowman: bool,
}

/// How far two screens overlap from left to right, in pixels.
fn overlap(a: [i32; 4], b: [i32; 4]) -> i32 {
    (a[2].min(b[2]) - a[0].max(b[0])).max(0)
}

/// Whether `a` is under `b`: lower on the desktop, and not merely beside it.
fn under(a: [i32; 4], b: [i32; 4]) -> bool {
    overlap(a, b) > 0 && a[1] + a[3] > b[1] + b[3] && a[1] >= (b[1] + b[3]) / 2
}

impl Place {
    pub const MAIN: Self = Self {
        offset: [0.0, 0.0],
        scale: 1.0,
        ground: true,
        moon: true,
        snowman: true,
    };

    /// From the desktop rectangles of the main screen, this one and all of them: left, top,
    /// right, bottom.
    pub fn of(main: [i32; 4], here: [i32; 4], all: &[[i32; 4]]) -> Self {
        let grounded = |r: [i32; 4]| !all.iter().any(|&other| under(other, r));
        // The snowman is on the main screen, unless the village is on a screen below that.
        let his = if grounded(main) {
            main
        } else {
            all.iter()
                .copied()
                .filter(|&r| under(r, main) && grounded(r))
                .max_by_key(|&r| overlap(r, main))
                .unwrap_or(main)
        };
        let centre = |r: [i32; 4]| ((r[0] + r[2]) as f32 / 2.0, (r[1] + r[3]) as f32 / 2.0);
        let (a, b) = (centre(main), centre(here));
        let height = (main[3] - main[1]).max(1) as f32;
        Self {
            offset: [(b.0 - a.0) / height, (a.1 - b.1) / height],
            scale: (here[3] - here[1]) as f32 / height,
            ground: grounded(here),
            moon: !all.iter().any(|&other| under(here, other)),
            snowman: here == his,
        }
    }
}

/// 1 while the picture shows, falling to 0 once it has had `dark_after` seconds, so that nothing
/// burns into the display. None means that it never goes dark.
pub fn brightness(seconds: f32, dark_after: Option<f32>) -> f32 {
    dark_after.map_or(1.0, |end| ((end - seconds) / FADE_OUT).clamp(0.0, 1.0))
}

fn build(
    device: &wgpu::Device,
    layout: &wgpu::PipelineLayout,
    format: wgpu::TextureFormat,
    source: &str,
) -> wgpu::RenderPipeline {
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("snowfall.wgsl"),
        source: wgpu::ShaderSource::Wgsl(source.into()),
    });
    device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("snowfall"),
        layout: Some(layout),
        vertex: wgpu::VertexState {
            module: &shader,
            entry_point: Some("vs"),
            compilation_options: Default::default(),
            buffers: &[],
        },
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(wgpu::FragmentState {
            module: &shader,
            entry_point: Some("fs"),
            compilation_options: Default::default(),
            targets: &[Some(format.into())],
        }),
        multiview_mask: None,
        cache: None,
    })
}

pub struct Scene {
    /// Draws the village and the snow, and is quick to make ready.
    village: wgpu::RenderPipeline,
    /// Draws the snowman too. It takes seconds to make ready, so that is done on the side, and
    /// only for the screen he stands on.
    with_snowman: Arc<OnceLock<wgpu::RenderPipeline>>,
    /// When he began to fade in.
    arrival: Option<f32>,
    drawn: bool,
    uniforms: wgpu::Buffer,
    data: wgpu::Buffer,
    group: wgpu::BindGroup,
    model: Model,
    /// How far the model has been moved on, in seconds.
    moved: f32,
    seed: f32,
    world: f32,
    place: Place,
    /// The season when the screen saver started.
    pub season: u8,
    pace: f32,
    first: f32,
    second: f32,
}

impl Scene {
    /// `aspect` is the screen's width over its height. Screens given the same `world` share it.
    pub fn new(
        gpu: &Gpu,
        options: &Options,
        format: wgpu::TextureFormat,
        aspect: f32,
        world: u64,
        place: Place,
    ) -> Self {
        // Different for each monitor, for whatever each one has to itself.
        let at = |v: f32| u64::from(v.to_bits());
        let seed = world ^ at(place.offset[0]) ^ at(place.offset[1]).rotate_left(21);
        let device = &gpu.device;
        let entry = |binding, ty| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::FRAGMENT,
            ty: wgpu::BindingType::Buffer {
                ty,
                has_dynamic_offset: false,
                min_binding_size: None,
            },
            count: None,
        };
        // Spelled out, so that a shader which ignores `data` still matches.
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: None,
            entries: &[
                entry(0, wgpu::BufferBindingType::Uniform),
                entry(1, wgpu::BufferBindingType::Storage { read_only: true }),
            ],
        });
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: None,
            bind_group_layouts: &[Some(&layout)],
            immediate_size: 0,
        });
        let village = build(
            device,
            &pipeline_layout,
            format,
            &SHADER.replace(SNOWMAN, ""),
        );
        let with_snowman = Arc::new(OnceLock::new());
        if place.snowman {
            let (device, slot) = (device.clone(), Arc::clone(&with_snowman));
            std::thread::spawn(move || {
                let _ = slot.set(build(&device, &pipeline_layout, format, SHADER));
            });
        }
        let buffer = |size: usize, usage| {
            device.create_buffer(&wgpu::BufferDescriptor {
                label: None,
                size: size as u64,
                usage: usage | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        };
        let model = Model::new(options, aspect, seed);
        let uniforms = buffer(size_of::<Uniforms>(), wgpu::BufferUsages::UNIFORM);
        let data = buffer(size_of_val(model.data()), wgpu::BufferUsages::STORAGE);
        let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: uniforms.as_entire_binding(),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: data.as_entire_binding(),
                },
            ],
        });
        Self {
            village,
            with_snowman,
            arrival: None,
            drawn: false,
            uniforms,
            data,
            group,
            model,
            moved: 0.0,
            seed: (seed % 997) as f32,
            world: (world % 997) as f32,
            place,
            season: season_now(),
            pace: options.pace(),
            first: options.snowfall(),
            second: options.thaw_after(),
        }
    }

    /// Waits until the snowman can be drawn, for a picture that must have him.
    #[cfg(test)]
    pub fn wait_for_snowman(&self) {
        self.with_snowman.wait();
    }

    /// Draws the moment `time` seconds in, at a brightness from 0 to 1.
    pub fn draw(
        &mut self,
        gpu: &Gpu,
        target: &wgpu::TextureView,
        (width, height): (u32, u32),
        time: f32,
        brightness: f32,
    ) {
        while brightness > 0.0 && self.moved + STEP / 2.0 < time {
            self.model.step(STEP);
            self.moved += STEP;
        }
        let ready = self.with_snowman.get();
        if ready.is_some() && self.arrival.is_none() {
            // Ready from the first, he is simply there.
            self.arrival = Some(if self.drawn { time } else { time - FADE_IN });
        }
        self.drawn = true;
        let arrived = self
            .arrival
            .map_or(0.0, |at| ((time - at) / FADE_IN).clamp(0.0, 1.0));
        let uniforms = Uniforms {
            res: [width as f32, height as f32],
            time,
            fade: brightness,
            seed: self.seed,
            snowman: arrived,
            offset: self.place.offset,
            scale: self.place.scale,
            world: self.world,
            pace: self.pace,
            first: self.first,
            second: self.second,
            ground: f32::from(u8::from(self.place.ground)),
            moon: f32::from(u8::from(self.place.moon)),
            festive: f32::from(self.season),
        };
        gpu.queue
            .write_buffer(&self.uniforms, 0, bytemuck::bytes_of(&uniforms));
        gpu.queue
            .write_buffer(&self.data, 0, bytemuck::cast_slice(self.model.data()));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: None,
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: target,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(ready.unwrap_or(&self.village));
            pass.set_bind_group(0, &self.group, &[]);
            // Once dark, the cleared black frame is all that is needed.
            if brightness > 0.0 {
                pass.draw(0..3, 0..1);
            }
        }
        gpu.queue.submit([encoder.finish()]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MAIN: [i32; 4] = [0, 0, 3440, 1440];

    fn roles(all: &[[i32; 4]]) -> Vec<(bool, bool, bool)> {
        all.iter()
            .map(|&here| Place::of(MAIN, here, all))
            .map(|p| (p.ground, p.moon, p.snowman))
            .collect()
    }

    #[test]
    fn a_monitor_stacked_above_is_one_screen_up() {
        assert_eq!(Place::of(MAIN, MAIN, &[MAIN]), Place::MAIN);
        let upper = [0, -1440, 3440, 0];
        let above = Place::of(MAIN, upper, &[MAIN, upper]);
        assert_eq!((above.offset, above.scale), ([0.0, 1.0], 1.0));
    }

    #[test]
    fn a_monitor_above_has_only_sky() {
        let all = [MAIN, [0, -1440, 3440, 0]];
        assert_eq!(roles(&all), [(true, false, true), (false, true, false)]);
    }

    #[test]
    fn a_monitor_below_takes_the_village_and_snowman() {
        let all = [MAIN, [760, 1440, 2680, 2520]];
        assert_eq!(roles(&all), [(false, true, false), (true, false, true)]);
    }

    #[test]
    fn monitors_beside_each_have_a_village() {
        let all = [MAIN, [-1920, 200, 0, 1280], [3440, -300, 5360, 780]];
        assert_eq!(
            roles(&all),
            [(true, true, true), (true, true, false), (true, true, false)]
        );
    }

    #[test]
    fn the_village_shader_leaves_the_snowman_out() {
        assert_eq!(SHADER.matches(SNOWMAN).count(), 1);
    }

    #[test]
    fn each_season_has_its_days() {
        let dates = [
            (12, 11, 1),
            (12, 26, 1),
            (12, 31, 2),
            (1, 1, 2),
            (12, 10, 0),
            (12, 27, 0),
            (1, 2, 0),
            (11, 25, 0),
        ];
        for (month, day, expected) in dates {
            assert_eq!(season(month, day), expected, "{month}/{day}");
        }
    }

    #[test]
    fn goes_dark_only_when_asked() {
        assert_eq!(brightness(0.0, Some(900.0)), 1.0);
        assert_eq!(brightness(890.0, Some(900.0)), 0.5);
        assert_eq!(brightness(1000.0, Some(900.0)), 0.0);
        assert_eq!(brightness(1e6, None), 1.0);
    }
}
