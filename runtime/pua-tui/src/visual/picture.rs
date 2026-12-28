use super::{Art, Kind, Layout, Output, mermaid};
use crate::rich;
use base64::{Engine, engine::general_purpose::STANDARD};
use image::{DynamicImage, ImageFormat, ImageReader, Limits};
use ratatui::text::Line;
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

pub(super) fn failure(error: &serde_json::Value) -> Art {
    Art::Failed(match error.as_str() {
        Some("denied") => "[Image access denied]",
        Some("network") => "[Image download failed]",
        Some("timeout") => "[Image download timed out]",
        Some("decode") => "[Image decode failed]",
        Some("too-large") => "[Image too large]",
        Some("changed") => "[Image changed while loading]",
        Some("read") => "[Image read failed]",
        _ => "[Image not found]",
    })
}

fn web(src: &str) -> bool {
    src.starts_with("https://") || src.starts_with("http://")
}

impl Layout<'_> {
    pub fn pictures(&mut self, pictures: &mut Vec<(String, bool)>) -> rich::Lines {
        // A linked original followed by an embedded web preview is a pair.
        // Retain both if they differ, and let either stand in for a failed peer.
        let start = self.items.len();
        let mut marks = vec![];
        for (src, linked) in pictures.drain(..) {
            if self.items[start..].iter().any(|d| *d.src == src) {
                continue;
            }
            marks.push((self.add(src, Kind::Picture), linked));
        }
        let group = &mut self.items[start..];
        let mut hidden = vec![false; group.len()];
        for (i, pair) in group.windows(2).enumerate() {
            if marks[i].1 && !marks[i + 1].1 && !web(&pair[0].src) && web(&pair[1].src) {
                for side in 0..2 {
                    hidden[i + side] = matches!(pair[side].art, Some(Art::Failed(_)))
                        && matches!(pair[1 - side].art, Some(Art::Image(..) | Art::Text(_)));
                }
                if pair[0].fingerprint.is_some() && pair[0].fingerprint == pair[1].fingerprint {
                    hidden[i + 1] = true;
                }
            }
        }
        let mut lines = vec![];
        for (((mark, _), d), hide) in marks.into_iter().zip(group).zip(hidden) {
            if hide {
                // Height zero removes hidden items from the F1 carousel.
                // Keep failures so they do not start a new download on reflow.
                if !matches!(d.art, Some(Art::Failed(_))) {
                    d.art = None;
                }
                continue;
            }
            lines.push(Line::from(mark));
        }
        lines
    }
}
