//! Draws the picture without a window and saves it, to look at a change:
//! `cargo test --release -- --ignored`. The pictures are target/picture-*.png.

use crate::gpu::Gpu;
use crate::options::{Options, SNOWFALL};
use crate::scene::{Place, Scene};

const WIDTH: u32 = 1720;
const HEIGHT: u32 = 720;
const SECONDS: f32 = 300.0;

fn picture(gpu: &Gpu, options: &Options, seconds: f32, season: u8) -> Vec<u8> {
    let format = wgpu::TextureFormat::Rgba8Unorm;
    let aspect = WIDTH as f32 / HEIGHT as f32;
    let mut scene = Scene::new(gpu, options, format, aspect, 7, Place::MAIN);
    // Whatever today's date, so that every antic can be looked at.
    scene.season = season;
    scene.wait_for_snowman();
    let size = wgpu::Extent3d {
        width: WIDTH,
        height: HEIGHT,
        depth_or_array_layers: 1,
    };
    let target = gpu.device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size,
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
        texture_binding_view_dimension: None,
    });
    let view = target.create_view(&Default::default());
    scene.draw(gpu, &view, (WIDTH, HEIGHT), seconds, 1.0);

    let row = (WIDTH * 4).next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
    let buffer = gpu.device.create_buffer(&wgpu::BufferDescriptor {
        label: None,
        size: u64::from(row * HEIGHT),
        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let mut encoder = gpu.device.create_command_encoder(&Default::default());
    encoder.copy_texture_to_buffer(
        target.as_image_copy(),
        wgpu::TexelCopyBufferInfo {
            buffer: &buffer,
            layout: wgpu::TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(row),
                rows_per_image: None,
            },
        },
        size,
    );
    gpu.queue.submit([encoder.finish()]);
    buffer
        .slice(..)
        .map_async(wgpu::MapMode::Read, |r| r.unwrap());
    gpu.device
        .poll(wgpu::PollType::wait_indefinitely())
        .unwrap();
    let data = buffer.slice(..).get_mapped_range().expect("readback");
    data.chunks(row as usize)
        .flat_map(|line| &line[..(WIDTH * 4) as usize])
        .copied()
        .collect()
}

#[test]
#[ignore = "needs a graphics card, and is for looking at"]
fn every_setting_draws_a_picture() {
    let gpu = Gpu::new().unwrap();
    for (name, _) in SNOWFALL {
        let options = Options {
            snowfall: name.to_string(),
            ..Options::default()
        };
        let pixels = picture(&gpu, &options, SECONDS, 1);
        gpu.check().unwrap();
        let lit = pixels.chunks(4).filter(|p| p[2] > 20).count();
        assert!(lit > 500, "{name} lit {lit}");

        save(&name.to_lowercase().replace(' ', "-"), &pixels);
    }
}

/// One picture from each of the snowman's antics: they come 60 seconds apart, 20 seconds in.
#[test]
#[ignore = "needs a graphics card, and is for looking at"]
fn every_antic_draws_a_picture() {
    let gpu = Gpu::new().unwrap();
    // Christmas has the tree, and New Year the party, in the same place in the round.
    for season in [1, 2] {
        for beat in 0..16 {
            for (moment, since) in [1.3, 2.1, 3.0].into_iter().enumerate() {
                let seconds = beat as f32 * 60.0 + 20.0 + since;
                let pixels = picture(&gpu, &Options::default(), seconds, season);
                gpu.check().unwrap();
                save(&format!("antic-{season}-{beat}-{moment}"), &pixels);
            }
        }
    }
}

fn save(name: &str, pixels: &[u8]) {
    let path = format!("{}/target/picture-{name}.png", env!("CARGO_MANIFEST_DIR"));
    let file = std::io::BufWriter::new(std::fs::File::create(path).unwrap());
    let mut png = png::Encoder::new(file, WIDTH, HEIGHT);
    png.set_color(png::ColorType::Rgba);
    png.set_depth(png::BitDepth::Eight);
    png.write_header()
        .unwrap()
        .write_image_data(pixels)
        .unwrap();
}
