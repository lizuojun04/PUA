use crate::graphics::{Crop, Mode, Placement, Texture};
use crate::{editor::Edit, palette, rich};
use base64::{Engine, engine::general_purpose::STANDARD};
use image::DynamicImage;
use ratatui::{
    prelude::*,
    widgets::{Block, Paragraph},
};
#[derive(Default)]
pub struct Preview {
    pixels: DynamicImage,
    texture: Option<Texture>,
    cell_ratio: f32,
    dimensions: (u32, u32),
}

impl Preview {
    pub fn bytes(&self) -> usize {
        self.pixels.as_bytes().len() + self.texture.as_ref().map_or(0, Texture::bytes)
    }

    pub fn ratio(&self) -> f32 {
        if self.pixels.width() == 0 {
            return 2.;
        }
        self.cell_ratio * self.pixels.width() as f32 / self.pixels.height().max(1) as f32
    }

    pub fn new(data: &str, mode: Mode, cell: pt_markdown::CellSize) -> Self {
        let (cw, ch) = cell.pixels();
        let cell_ratio = ch / cw;
        let decoded = STANDARD
            .decode(data)
            .ok()
            .and_then(|bytes| image::load_from_memory(&bytes).ok());
        let Some(image) = decoded else {
            return Self {
                pixels: DynamicImage::default(),
                texture: None,
                dimensions: (0, 0),
                cell_ratio,
            };
        };
        let thumb = if !mode.graphics() {
            None
        } else {
            Some(image.thumbnail(640, 384))
        };
        let texture = thumb
            .as_ref()
            .and_then(|thumb| Texture::from_image(mode, thumb));
        Self {
            pixels: image.thumbnail(48, 24),
            texture,
            cell_ratio,
            dimensions: thumb.map_or((0, 0), |t| (t.width(), t.height())),
        }
    }

    pub fn paint(
        &self,
        f: &mut Frame,
        inner: Rect,
        skip: u16,
        height: u16,
        placements: &mut Vec<Placement>,
    ) {
        if let Some(texture) = &self.texture {
            let crop = if inner.height == height {
                None
            } else {
                let (w, h) = self.dimensions;
                let y = h * u32::from(skip) / u32::from(height);
                Some(Crop {
                    x: 0,
                    y,
                    width: w,
                    height: (h * u32::from(skip + inner.height) / u32::from(height) - y).max(1),
                    actual: false,
                })
            };
            texture.place(f, inner, crop, placements);
        } else if self.pixels.width() > 0 {
            let bitmap = self
                .pixels
                .thumbnail_exact(inner.width.into(), u32::from(height) * 2);
            f.render_widget(
                Paragraph::new(rich::half_blocks(&bitmap.to_rgb8())).scroll((skip, 0)),
                inner,
            );
        } else {
            f.render_widget("Unavailable".fg(palette::OVERLAY1), inner);
        }
    }
}

pub fn draw(
    f: &mut Frame,
    r: Rect,
    bottom: u16,
    edit: &Edit,
    placements: &mut Vec<Placement>,
) -> u16 {
    let images = &edit.images;
    if images.is_empty() || bottom < 7 || r.width < 6 {
        return bottom;
    }
    let native = images[0].preview.texture.is_some();
    let max_cols = if native { 26 } else { 44 };
    let max_height = if native { 7 } else { 11 };
    let preferred = images
        .iter()
        .map(|m| (m.preview.ratio() * max_height as f32).round() as usize)
        .max()
        .unwrap()
        .clamp(1, max_cols)
        + 3;
    let height = (bottom / 2).max(4);
    let max_rows = usize::from((height / 5).max(1));
    let width = usize::from(r.width) + 1;
    let per_row = (width / preferred)
        .max(images.len().div_ceil(max_rows))
        .min((width / 15).max(1));
    let capacity = per_row * max_rows;
    let cursor = images.partition_point(|m| m.end() <= edit.pos);
    let first = cursor.saturating_sub(capacity);
    let end = (first + capacity).min(images.len());
    let visible = &images[first..end];
    let bands = visible.len().div_ceil(per_row) as u16;
    let per_row = visible.len().div_ceil(usize::from(bands));
    let cols = (width / per_row - 3).min(max_cols) as u16;
    let rows = ((height + 1) / bands - 3).min(max_height);
    let mut top = bottom;
    for (i, row) in visible.chunks(per_row).enumerate().rev() {
        let mut x = r.x;
        let baseline = top;
        for m in row {
            let p = &m.preview;
            let ratio = p.ratio();
            let w = ((rows as f32 * ratio).round() as u16).clamp(1, cols);
            let h = ((w as f32 / ratio).round() as u16).clamp(1, rows);
            let outer = Rect::new(x, baseline - h - 2, w + 2, h + 2);
            let inner = outer.inner(Margin::new(1, 1));
            f.render_widget(Block::bordered().border_style(palette::SAPPHIRE), outer);
            p.paint(f, inner, 0, h, placements);
            x = outer.right() + 1;
            top = top.min(outer.y);
        }
        if i != 0 {
            top -= 1;
        }
    }
    if visible.len() < images.len() {
        top -= 1;
        let label = format!("Images {}–{end} of {}", first + 1, images.len());
        f.render_widget(label.cyan(), Rect::new(r.x, top, r.width, 1));
    }
    top
}
