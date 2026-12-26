use super::{Output, mermaid};
use crate::rich;
use base64::{Engine, engine::general_purpose::STANDARD};
use image::{DynamicImage, ImageFormat, ImageReader, Limits};
use std::io::Cursor;

pub(super) fn blocks(img: &DynamicImage) -> rich::Lines {
    rich::half_blocks(&img.thumbnail(56, 26).to_rgb8())
}

pub(super) fn render(data: &str, graphics: bool) -> Option<Output> {
    let bytes = STANDARD.decode(data).ok()?;
    let mut reader = ImageReader::new(Cursor::new(&bytes))
        .with_guessed_format()
        .ok()?;
    if reader.format().is_none() {
        let svg = std::str::from_utf8(&bytes).ok()?;
        let out = mermaid::raster_svg(svg, 0, &mermaid::fonts())?;
        if graphics {
            return Some(out);
        }
        let Output::Png(bytes, ..) = out else {
            return None;
        };
        return Some(Output::Text(blocks(&image::load_from_memory(&bytes).ok()?)));
    }
    let mut limits = Limits::default();
    limits.max_alloc = Some(128 * 1024 * 1024);
    reader.limits(limits);
    let img = reader.decode().ok()?;
    if !graphics {
        return Some(Output::Text(blocks(&img)));
    }
    let mut png = Cursor::new(Vec::new());
    img.write_to(&mut png, ImageFormat::Png).ok()?;
    Some(Output::Png(png.into_inner(), img.width(), img.height()))
}
