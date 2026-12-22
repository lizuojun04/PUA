use crate::{editor::Edit, rich};
use base64::{Engine, engine::general_purpose::STANDARD};
use image::{DynamicImage, ImageFormat};
use ratatui::{
    prelude::*,
    widgets::{Block, Paragraph},
};
use std::{
    env,
    io::{self, Cursor, Write},
    rc::Rc,
};

pub struct Preview {
    pixels: DynamicImage,
    png: Option<Rc<String>>,
    cell_ratio: f32,
}

impl Preview {
    fn ratio(&self) -> f32 {
        self.cell_ratio * self.pixels.width() as f32 / self.pixels.height().max(1) as f32
    }

    pub fn new(data: &str) -> Self {
        let native =
            env::var("TERM").as_deref() == Ok("xterm-kitty") && env::var_os("TMUX").is_none();
        let cell_ratio = crossterm::terminal::window_size()
            .ok()
            .filter(|w| w.width > 0 && w.height > 0 && w.columns > 0 && w.rows > 0)
            .map_or(2., |w| {
                (w.height as f32 / w.rows as f32) / (w.width as f32 / w.columns as f32)
            });
        let decoded = STANDARD
            .decode(data)
            .ok()
            .and_then(|bytes| image::load_from_memory(&bytes).ok());
        let Some(image) = decoded else {
            return Self {
                pixels: DynamicImage::default(),
                png: None,
                cell_ratio,
            };
        };
        let png = if native {
            let mut buf = Cursor::new(Vec::new());
            let thumb = image.thumbnail(640, 384);
            thumb
                .write_to(&mut buf, ImageFormat::Png)
                .ok()
                .map(|_| Rc::new(STANDARD.encode(buf.into_inner())))
        } else {
            None
        };
        Self {
            pixels: image.thumbnail(48, 24),
            png,
            cell_ratio,
        }
    }
}

pub struct Placement {
    id: u32,
    area: Rect,
    png: Rc<String>,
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
    // Keep room for the conversation. If even the compact grid overflows,
    // scroll the preview window with the cursor in the composer.
    let native = images[0].preview.png.is_some();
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
            f.render_widget(Block::bordered().border_style(Color::White), outer);
            if let Some(png) = &p.png {
                placements.push(Placement {
                    id: m.id,
                    area: inner,
                    png: png.clone(),
                });
            } else if p.pixels.width() > 0 {
                let bitmap = p.pixels.thumbnail_exact(w.into(), u32::from(h) * 2);
                f.render_widget(Paragraph::new(rich::half_blocks(&bitmap.to_rgb8())), inner);
            } else {
                f.render_widget("?", inner);
            }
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

// Kitty placements are separate from terminal cells. Erase just our images
// when changing drafts, opening a menu, or moving the input on resize.
#[derive(Default)]
pub struct Graphics(Vec<(u32, Rect)>);
impl Graphics {
    pub fn sync(&mut self, out: &mut impl Write, images: &[Placement]) -> io::Result<()> {
        if self
            .0
            .iter()
            .copied()
            .eq(images.iter().map(|p| (p.id, p.area)))
        {
            return Ok(());
        }
        for (id, _) in self.0.drain(..) {
            write!(out, "\x1b_Ga=d,d=I,i={id},q=2\x1b\\")?;
        }
        if !images.is_empty() {
            out.write_all(b"\x1b7")?;
            for p in images {
                let a = p.area;
                write!(
                    out,
                    "\x1b[{};{}H\x1b_Ga=T,f=100,i={},c={},r={},C=1,",
                    a.y + 1,
                    a.x + 1,
                    p.id,
                    a.width,
                    a.height
                )?;
                let mut chunks = p.png.as_bytes().chunks(4096).peekable();
                while let Some(chunk) = chunks.next() {
                    let more = chunks.peek().is_some();
                    write!(out, "q=2,m={};", u8::from(more))?;
                    out.write_all(chunk)?;
                    out.write_all(b"\x1b\\")?;
                    if more {
                        out.write_all(b"\x1b_G")?;
                    }
                }
                self.0.push((p.id, p.area));
            }
            out.write_all(b"\x1b8")?;
        }
        out.flush()
    }
}
