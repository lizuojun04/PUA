use base64::{Engine, engine::general_purpose::STANDARD};
use image::{DynamicImage, ImageFormat};
use ratatui::prelude::*;
use std::{
    env,
    io::{self, Cursor, Write},
    process::Command,
    rc::Rc,
    sync::atomic::{AtomicU32, Ordering},
};

pub const ANCHOR: &str = "\u{10eeee}\u{305}\u{305}";

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Mode {
    #[default]
    Blocks,
    Kitty,
    Tmux,
}

impl Mode {
    pub fn detect() -> Self {
        if env::var_os("TMUX").is_none() && env::var_os("TMUX_PANE").is_none() {
            return if env::var("TERM").as_deref() == Ok("xterm-kitty") {
                Self::Kitty
            } else {
                Self::Blocks
            };
        }
        let mut cmd = Command::new("tmux");
        cmd.args(["display-message", "-p"]);
        if let Some(pane) = env::var_os("TMUX_PANE") {
            cmd.arg("-t").arg(pane);
        }
        match cmd
            .arg("#{client_termname} #{allow-passthrough} #{version}")
            .output()
        {
            Ok(result) if result.status.success() => {
                Self::tmux(&String::from_utf8_lossy(&result.stdout))
            }
            _ => Self::Blocks,
        }
    }

    // https://github.com/tmux/tmux/blob/3.3/CHANGES
    fn tmux(reply: &str) -> Self {
        let mut parts = reply.trim_end().split(' ');
        match (parts.next(), parts.next(), parts.next()) {
            (Some("xterm-kitty"), Some("on" | "all"), _) => Self::Tmux,
            (Some("xterm-kitty"), Some(""), Some(version))
                if version
                    .strip_prefix("3.")
                    .and_then(|n| n.trim_end_matches(char::is_alphabetic).parse::<u32>().ok())
                    .is_some_and(|n| n < 3) =>
            {
                Self::Tmux
            }
            _ => Self::Blocks,
        }
    }
}

pub fn cell_size() -> (f32, f32) {
    crossterm::terminal::window_size()
        .ok()
        .filter(|w| w.width > 0 && w.height > 0 && w.columns > 0 && w.rows > 0)
        .map_or((8., 16.), |w| {
            (
                w.width as f32 / w.columns as f32,
                w.height as f32 / w.rows as f32,
            )
        })
}

#[derive(Clone)]
pub struct Texture {
    id: u32,
    png: Rc<String>,
    tmux: bool,
}

#[derive(Clone, Copy, PartialEq)]
pub struct Crop {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
    pub actual: bool,
}

#[derive(Clone)]
pub struct Placement {
    texture: Texture,
    pub area: Rect,
    crop: Option<Crop>,
}

impl Texture {
    pub fn new(mode: Mode, image: &DynamicImage, original: Option<String>) -> Option<Self> {
        if mode == Mode::Blocks {
            return None;
        }
        let png = match original {
            Some(png) => png,
            None => {
                let mut buf = Cursor::new(Vec::new());
                image.write_to(&mut buf, ImageFormat::Png).ok()?;
                STANDARD.encode(buf.into_inner())
            }
        };
        Some(Self::from_png(mode, png))
    }
    pub fn fit(&self, width: u32, height: u32) -> Option<Self> {
        let bytes = STANDARD.decode(self.png.as_bytes()).ok()?;
        let image = image::load_from_memory_with_format(&bytes, ImageFormat::Png).ok()?;
        let scaled = image.thumbnail(width, height);
        let mut canvas = image::RgbaImage::new(width, height);
        let x = (width - scaled.width()) / 2;
        let y = (height - scaled.height()) / 2;
        image::imageops::overlay(&mut canvas, &scaled, x.into(), y.into());
        let mode = if self.tmux { Mode::Tmux } else { Mode::Kitty };
        Self::new(mode, &DynamicImage::ImageRgba8(canvas), None)
    }

    pub fn from_png(mode: Mode, png: String) -> Self {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let n = NEXT
            .fetch_add(1, Ordering::Relaxed)
            .wrapping_add(std::process::id());
        let tmux = mode == Mode::Tmux;
        let id = 256 + n;
        Self {
            id,
            png: Rc::new(png),
            tmux,
        }
    }

    // https://sw.kovidgoyal.net/kitty/graphics-protocol/#relative-placements
    fn anchor(&self) -> u8 {
        (16 + self.id % 240) as u8
    }
    pub fn place(
        &self,
        f: &mut Frame,
        area: Rect,
        crop: Option<Crop>,
        placements: &mut Vec<Placement>,
    ) {
        if self.tmux {
            f.buffer_mut()[(area.x, area.y)]
                .set_symbol(ANCHOR)
                .set_fg(Color::Indexed(self.anchor()));
        }
        placements.push(Placement {
            texture: self.clone(),
            area,
            crop,
        });
    }
}

impl Placement {
    fn command(&self, out: &mut impl Write, cmd: &str) -> io::Result<()> {
        if self.texture.tmux {
            write!(out, "\x1bPtmux;\x1b\x1b_G{cmd}\x1b\x1b\\\x1b\\")
        } else {
            write!(out, "\x1b_G{cmd}\x1b\\")
        }
    }

    fn upload(&self, out: &mut impl Write) -> io::Result<()> {
        if self.texture.tmux {
            self.command(
                out,
                &format!(
                    "a=T,U=1,f=32,s=1,v=1,i={},p=1,c=1,r=1,q=2;AAAAAA==",
                    self.texture.anchor()
                ),
            )?;
        }
        let mut chunks = self.texture.png.as_bytes().chunks(4096).peekable();
        let mut first = format!("a=t,f=100,i={},", self.texture.id);
        while let Some(chunk) = chunks.next() {
            let more = u8::from(chunks.peek().is_some());
            self.command(
                out,
                &format!(
                    "{first}q=2,m={more};{}",
                    std::str::from_utf8(chunk).unwrap()
                ),
            )?;
            first.clear();
        }
        Ok(())
    }

    fn display(&self, out: &mut impl Write) -> io::Result<()> {
        let a = self.area;
        let mut cmd = format!("a=p,i={},C=1,q=2", self.texture.id);
        if !self.crop.is_some_and(|crop| crop.actual) {
            cmd.push_str(&format!(",c={},r={}", a.width, a.height));
        }
        if let Some(Crop {
            x,
            y,
            width,
            height,
            ..
        }) = self.crop
        {
            cmd.push_str(&format!(",x={x},y={y},w={width},h={height}"));
        }
        if self.texture.tmux {
            cmd.push_str(&format!(",p=2,P={},Q=1", self.texture.anchor()));
            self.command(out, &cmd)
        } else {
            write!(out, "\x1b7\x1b[{};{}H", a.y + 1, a.x + 1)?;
            self.command(out, &cmd)?;
            out.write_all(b"\x1b8")
        }
    }

    fn same_image(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.texture.png, &other.texture.png)
    }
    fn unchanged(&self, other: &Self) -> bool {
        self.same_image(other) && self.area == other.area && self.crop == other.crop
    }
}

#[derive(Default)]
pub struct Graphics {
    viewport: Rect,
    placements: Vec<Placement>,
}
impl Graphics {
    pub fn clear(&mut self, out: &mut impl Write) -> io::Result<()> {
        self.sync(out, self.viewport, &[])
    }

    pub fn sync(
        &mut self,
        out: &mut impl Write,
        viewport: Rect,
        images: &[Placement],
    ) -> io::Result<()> {
        let resized = self.viewport != viewport;
        self.viewport = viewport;
        for old in &self.placements {
            if !resized && images.iter().any(|p| old.unchanged(p)) {
                continue;
            }
            let d = if !resized && images.iter().any(|p| old.same_image(p)) {
                'i'
            } else {
                'I'
            };
            if old.texture.tmux && d == 'I' {
                old.command(out, &format!("a=d,d=I,i={},q=2", old.texture.anchor()))?;
            }
            old.command(out, &format!("a=d,d={d},i={},q=2", old.texture.id))?;
        }
        if resized {
            self.placements.clear();
        }
        for p in images {
            if self.placements.iter().any(|old| p.unchanged(old)) {
                continue;
            }
            if !self.placements.iter().any(|old| p.same_image(old)) {
                p.upload(out)?;
            }
            p.display(out)?;
        }
        self.placements.clear();
        self.placements.extend_from_slice(images);
        out.flush()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tmux_requires_a_kitty_client_and_enabled_passthrough() {
        for reply in [
            "xterm-kitty on 3.4\n",
            "xterm-kitty all 3.5",
            "xterm-kitty  3.2a",
        ] {
            assert_eq!(Mode::tmux(reply), Mode::Tmux);
        }
        for reply in [
            "xterm-kitty ",
            "xterm-kitty off",
            "xterm-256color on",
            "screen all",
            "",
        ] {
            assert_eq!(Mode::tmux(reply), Mode::Blocks);
        }
    }

    #[test]
    fn resize_restores_unchanged_draft_and_history_placements() {
        for mode in [Mode::Kitty, Mode::Tmux] {
            let images = [Rect::new(3, 4, 20, 1), Rect::new(1, 16, 26, 2)].map(|area| Placement {
                texture: Texture::new(mode, &DynamicImage::default(), Some("AAAA".into())).unwrap(),
                area,
                crop: None,
            });
            let mut graphics = Graphics::default();
            let mut draw = |width, height| {
                let mut bytes = Vec::new();
                graphics
                    .sync(&mut bytes, Rect::new(0, 0, width, height), &images)
                    .unwrap();
                String::from_utf8(bytes).unwrap()
            };
            for size in [(80, 24), (100, 24), (100, 32)] {
                let frame = draw(size.0, size.1);
                assert_eq!(frame.matches("a=t,f=100").count(), 2);
                assert_eq!(frame.matches("a=p,").count(), 2);
                assert_eq!(
                    frame.matches("U=1").count(),
                    if mode == Mode::Tmux { 2 } else { 0 }
                );
                assert!(draw(size.0, size.1).is_empty());
            }
        }
    }

    #[test]
    fn pan_reuses_the_uploaded_image_and_close_releases_it() {
        for mode in [Mode::Kitty, Mode::Tmux] {
            let mut p = Placement {
                texture: Texture::new(mode, &DynamicImage::default(), Some("A".repeat(4100)))
                    .unwrap(),
                area: Rect::new(4, 2, 32, 16),
                crop: None,
            };
            let mut graphics = Graphics::default();
            let mut sync = |images: &[Placement]| {
                let mut bytes = Vec::new();
                graphics
                    .sync(&mut bytes, Rect::new(0, 0, 80, 24), images)
                    .unwrap();
                String::from_utf8(bytes).unwrap()
            };
            let first = sync(std::slice::from_ref(&p));
            assert!(
                first.contains("a=t,f=100,")
                    && first.contains("m=1;")
                    && first.contains("m=0;AAAA")
            );
            assert_eq!(first.contains("\x1bPtmux;\x1b\x1b_G"), mode == Mode::Tmux);
            assert_eq!(first.contains(",Q=1"), mode == Mode::Tmux);
            assert!(sync(std::slice::from_ref(&p)).is_empty());
            p.crop = Some(Crop {
                x: 42,
                y: 0,
                width: 256,
                height: 256,
                actual: true,
            });
            let next = sync(&[p]);
            assert!(next.contains("d=i,") && next.contains(",x=42,y=0,w=256,h=256"));
            assert!(!next.contains("a=t,") && !next.contains(",c="));
            assert_eq!(
                sync(&[]).matches("d=I,").count(),
                if mode == Mode::Tmux { 2 } else { 1 }
            );
        }
    }
}
