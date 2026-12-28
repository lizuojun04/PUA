use crate::{
    graphics::{Crop, Mode, Placement, Texture, cell_size},
    palette, rich,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use crossterm::event::{Event, KeyCode::*, KeyEventKind, MouseEventKind};
use image::{DynamicImage, GenericImageView, ImageFormat};
use ratatui::{prelude::*, widgets::Paragraph};
use serde_json::{Value, json};

#[derive(Clone)]
enum Picture {
    Graphic(Texture),
    Blocks(std::rc::Rc<DynamicImage>),
}

#[derive(Clone)]
pub struct Viewer {
    picture: Picture,
    size: (f32, f32),
    zoom: Option<f32>,
    scale: f32,
    center: (f32, f32),
    visible: (f32, f32),
}

impl Viewer {
    pub fn bytes(&self) -> usize {
        match &self.picture {
            Picture::Blocks(img) => img.as_bytes().len(),
            Picture::Graphic(t) => t.bytes(),
        }
    }
    pub fn new(data: String) -> Option<Self> {
        let bytes = STANDARD.decode(&data).ok()?;
        let format = image::guess_format(&bytes).ok()?;
        let image = image::load_from_memory_with_format(&bytes, format).ok()?;
        let texture = Texture::new(
            Mode::detect(),
            &image,
            (format == ImageFormat::Png).then_some(data),
        );
        let (w, h) = image.dimensions();
        Some(match texture {
            Some(texture) => Self::graphic(texture, w, h),
            None => Self::from_picture(Picture::Blocks(image.into()), w, h),
        })
    }

    pub fn frame(data: String, mode: Mode, max_side: Option<u32>) -> Option<Self> {
        // Only the local decoder feeds this channel. Read PNG dimensions
        // without decoding each frame again before uploading it to Kitty.
        let head = STANDARD.decode(data.get(..32)?).ok()?;
        let w = u32::from_be_bytes(head[16..20].try_into().ok()?);
        let h = u32::from_be_bytes(head[20..24].try_into().ok()?);
        if mode == Mode::Blocks || max_side.is_some_and(|limit| w.max(h) > limit) {
            let bytes = STANDARD.decode(&data).ok()?;
            let image = image::load_from_memory_with_format(&bytes, ImageFormat::Png).ok()?;
            if mode == Mode::Blocks {
                return Some(Self::from_picture(Picture::Blocks(image.into()), w, h));
            }
            let limit = max_side?;
            let scaled = image.thumbnail(limit, limit);
            let texture = Texture::new(mode, &scaled, None)?.playback();
            return Some(Self::graphic(texture, scaled.width(), scaled.height()));
        }
        Some(Self::graphic(
            Texture::from_png(mode, data).playback(),
            w,
            h,
        ))
    }

    pub fn graphic(texture: Texture, w: u32, h: u32) -> Self {
        Self::from_picture(Picture::Graphic(texture), w, h)
    }

    fn from_picture(picture: Picture, w: u32, h: u32) -> Self {
        Self {
            picture,
            size: (w as f32, h as f32),
            zoom: None,
            scale: 1.,
            center: (w as f32 / 2., h as f32 / 2.),
            visible: (w as f32, h as f32),
        }
    }

    pub fn event(&mut self, event: Event, menu: &Value, out: &mut Vec<Value>) {
        let key = match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => k.code,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => Char('+'),
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => Char('-'),
            _ => return,
        };
        let id = &menu["id"];
        match key {
            Char('q' | 'm') => out.push(json!({"id":id,"cancel":true})),
            Char('c') => out.push(json!({"id":id,"step":"copy"})),
            Char('p' | 'n') if menu["gallery"] == true => {
                let step = if key == Char('p') { -1 } else { 1 };
                out.push(json!({"id":id,"step":step}));
            }
            _ => self.adjust(key),
        }
    }

    pub fn adjust(&mut self, key: crossterm::event::KeyCode) {
        let (w, h) = self.visible;
        match key {
            Char('+' | '=') => self.zoom = Some(self.scale * 1.25),
            Char('-') => self.zoom = Some(self.scale / 1.25),
            Char('0') => self.zoom = None,
            Char('1') => self.zoom = Some(1.),
            Char('h') => self.center.0 -= w / 6.,
            Char('l') => self.center.0 += w / 6.,
            Char('k') | Up => self.center.1 -= h / 6.,
            Char('j') | Down => self.center.1 += h / 6.,
            _ => {}
        }
    }

    pub fn draw(
        &mut self,
        f: &mut Frame,
        rect: Rect,
        gallery: bool,
        placements: &mut Vec<Placement>,
    ) {
        if rect.height < 2 || rect.width == 0 {
            return;
        }
        let size = self.canvas(f, rect, placements);
        let switch = if gallery { "p/n switch  " } else { "" };
        let mode = if matches!(self.picture, Picture::Blocks(_)) {
            " · blocks"
        } else {
            ""
        };
        let mut hint = Line::from(format!("{size}{mode}   ").fg(palette::SAPPHIRE));
        let width = usize::from(rect.width);
        let mut keys = format!("+/- zoom  c copy  0 fit  1 actual  hjkl pan  {switch}q/m back");
        if hint.width() + keys.len() > width {
            keys = keys.replace("0 fit  1 actual  ", "");
        }
        if hint.width() + keys.len() > width {
            let switch = if gallery { "p/n " } else { "" };
            keys = format!("+/- c 0 1 hjkl {switch}q/m back");
        }
        if hint.width() + keys.len() > width {
            hint = Line::default();
        }
        hint.spans
            .extend(palette::hint_spans(if keys.len() <= width {
                &keys
            } else {
                "q/m back"
            }));
        f.render_widget(hint, Rect::new(rect.x, rect.bottom() - 1, rect.width, 1));
    }
    pub fn canvas(&mut self, f: &mut Frame, rect: Rect, placements: &mut Vec<Placement>) -> String {
        let (cw, ch) = cell_size();
        let (iw, ih) = self.size;
        let (aw, ah) = (rect.width as f32, (rect.height - 1) as f32);
        let fit = (aw * cw / iw).min(ah * ch / ih);
        self.scale = self
            .zoom
            .unwrap_or(fit)
            .clamp((cw / iw).min(ch / ih).min(1.), (aw * cw).min(ah * ch));
        let w = (iw * self.scale / cw).ceil().clamp(1., aw) as u16;
        let h = (ih * self.scale / ch).ceil().clamp(1., ah) as u16;
        let area = Rect::new(
            rect.x + (rect.width - w) / 2,
            rect.y + (rect.height - 1 - h) / 2,
            w,
            h,
        );
        let axis = |size: f32, pixels: f32, center: &mut f32| {
            let visible = if self.scale <= fit {
                size
            } else {
                (pixels / self.scale).round().clamp(1., size)
            };
            let start = (*center - visible / 2.).round().clamp(0., size - visible);
            *center = start + visible / 2.;
            (start as u32, visible as u32)
        };
        let (x, width) = axis(iw, aw * cw, &mut self.center.0);
        let (y, height) = axis(ih, ah * ch, &mut self.center.1);
        self.visible = (width as f32, height as f32);
        match &self.picture {
            Picture::Graphic(texture) => {
                texture.place(
                    f,
                    area,
                    Some(Crop {
                        x,
                        y,
                        width,
                        height,
                        actual: self.scale == 1.,
                    }),
                    placements,
                );
            }
            Picture::Blocks(image) => {
                let pixels = image.view(x, y, width, height);
                let thumb = image::imageops::thumbnail(&*pixels, w.into(), u32::from(h) * 2);
                f.render_widget(
                    Paragraph::new(rich::half_blocks(
                        &DynamicImage::ImageRgba8(thumb).into_rgb8(),
                    )),
                    area,
                );
            }
        }
        if self.zoom.is_none() {
            "Fit".to_owned()
        } else {
            format!("{:.0}%", self.scale * 100.)
        }
    }
}

#[cfg(test)]
mod frame_tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn playback_downscales_only_when_needed_and_preserves_geometry() {
        let mut png = Cursor::new(Vec::new());
        DynamicImage::new_rgb8(720, 540)
            .write_to(&mut png, ImageFormat::Png)
            .unwrap();
        let data = STANDARD.encode(png.get_ref());
        let frame = |bound| Viewer::frame(data.clone(), Mode::Tmux, bound).unwrap();
        assert_eq!(frame(None).size, (720., 540.));
        assert_eq!(frame(Some(800)).size, (720., 540.));
        assert_eq!(frame(Some(320)).size, (320., 240.));
        assert!(matches!(
            Viewer::frame(data, Mode::Blocks, None).unwrap().picture,
            Picture::Blocks(_)
        ));
    }
}
