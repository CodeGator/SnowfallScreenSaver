//! Snowfall as one window draws it.

use crate::gpu::Gpu;
use crate::model::Model;
use crate::options::Options;
use bytemuck::{Pod, Zeroable};

/// The time between frames, in seconds.
pub const STEP: f32 = 1.0 / 60.0;
/// How long the picture takes to fade once its time is up.
const FADE_OUT: f32 = 20.0;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct Uniforms {
    res: [f32; 2],
    time: f32,
    fade: f32,
    seed: f32,
    main_screen: f32,
    offset: [f32; 2],
    scale: f32,
    world: f32,
    pace: f32,
    /// The saver's own two settings, in the order the shader names them.
    first: f32,
    second: f32,
    _pad: f32,
}

/// Where a screen sits in the picture that all of them share.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    /// Its centre from the main screen's, in main screen heights, y up.
    pub offset: [f32; 2],
    /// Its height relative to the main screen's.
    pub scale: f32,
}

impl Place {
    pub const MAIN: Self = Self {
        offset: [0.0, 0.0],
        scale: 1.0,
    };

    /// From the desktop rectangles of the main screen and this one: left, top, right, bottom.
    pub fn of(main: [i32; 4], here: [i32; 4]) -> Self {
        let centre = |r: [i32; 4]| ((r[0] + r[2]) as f32 / 2.0, (r[1] + r[3]) as f32 / 2.0);
        let (a, b) = (centre(main), centre(here));
        let height = (main[3] - main[1]).max(1) as f32;
        Self {
            offset: [(b.0 - a.0) / height, (a.1 - b.1) / height],
            scale: (here[3] - here[1]) as f32 / height,
        }
    }
}

/// 1 while the picture shows, falling to 0 once it has had `dark_after` seconds, so that nothing
/// burns into the display. None means that it never goes dark.
pub fn brightness(seconds: f32, dark_after: Option<f32>) -> f32 {
    dark_after.map_or(1.0, |end| ((end - seconds) / FADE_OUT).clamp(0.0, 1.0))
}

pub struct Scene {
    pipeline: wgpu::RenderPipeline,
    uniforms: wgpu::Buffer,
    data: wgpu::Buffer,
    group: wgpu::BindGroup,
    model: Model,
    /// How far the model has been moved on, in seconds.
    moved: f32,
    seed: f32,
    world: f32,
    place: Place,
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
        let shader = device.create_shader_module(wgpu::include_wgsl!("snowfall.wgsl"));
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
        let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("snowfall"),
            layout: Some(&pipeline_layout),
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
        });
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
            pipeline,
            uniforms,
            data,
            group,
            model,
            moved: 0.0,
            seed: (seed % 997) as f32,
            world: (world % 997) as f32,
            place,
            pace: options.pace(),
            first: options.snowfall(),
            second: options.thaw_after(),
        }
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
        let uniforms = Uniforms {
            res: [width as f32, height as f32],
            time,
            fade: brightness,
            seed: self.seed,
            main_screen: f32::from(u8::from(self.place == Place::MAIN)),
            offset: self.place.offset,
            scale: self.place.scale,
            world: self.world,
            pace: self.pace,
            first: self.first,
            second: self.second,
            _pad: 0.0,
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
            pass.set_pipeline(&self.pipeline);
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

    #[test]
    fn a_monitor_stacked_above_is_one_screen_up() {
        let main = [0, 0, 3440, 1440];
        assert_eq!(Place::of(main, main), Place::MAIN);
        let above = Place::of(main, [0, -1440, 3440, 0]);
        assert_eq!((above.offset, above.scale), ([0.0, 1.0], 1.0));
    }

    #[test]
    fn goes_dark_only_when_asked() {
        assert_eq!(brightness(0.0, Some(900.0)), 1.0);
        assert_eq!(brightness(890.0, Some(900.0)), 0.5);
        assert_eq!(brightness(1000.0, Some(900.0)), 0.0);
        assert_eq!(brightness(1e6, None), 1.0);
    }
}
