use base64::{Engine, engine::general_purpose::STANDARD};
use image::{DynamicImage, ImageFormat};
use lru::LruCache;
use ratatui::prelude::*;
use std::{
    env,
    io::{self, Cursor, Write},
    process::Command,
    rc::{Rc, Weak},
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
        tmux_value("#{client_termname} #{allow-passthrough} #{version}")
            .map_or(Self::Blocks, |reply| Self::tmux(&reply))
    }

    pub fn tmux_discarded() -> Option<u64> {
        tmux_value("#{client_discarded}")?.trim().parse().ok()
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

fn tmux_value(format: &str) -> Option<String> {
    let mut cmd = Command::new("tmux");
    cmd.args(["display-message", "-p"]);
    if let Some(pane) = env::var_os("TMUX_PANE") {
        cmd.arg("-t").arg(pane);
    }
    let result = cmd.arg(format).output().ok()?;
    result
        .status
        .success()
        .then(|| String::from_utf8_lossy(&result.stdout).into_owned())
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
    playback: bool,
    pixels: usize,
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
    anchor: u8,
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
    pub fn bytes(&self) -> usize {
        self.png.capacity()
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
        // Account for decoded pixels at the terminal, not compressed PNG size.
        let pixels = png
            .get(..32)
            .and_then(|s| STANDARD.decode(s).ok())
            .filter(|b| b.starts_with(b"\x89PNG\r\n\x1a\n"))
            .map_or(png.len(), |b| {
                let w = u32::from_be_bytes(b[16..20].try_into().unwrap()) as usize;
                let h = u32::from_be_bytes(b[20..24].try_into().unwrap()) as usize;
                w.saturating_mul(h).saturating_mul(4)
            });
        Self {
            id,
            pixels,
            png: Rc::new(png),
            tmux,
            playback: false,
        }
    }

    pub fn playback(mut self) -> Self {
        self.playback = true;
        self
    }

    // https://sw.kovidgoyal.net/kitty/graphics-protocol/#relative-placements
    fn anchor(&self) -> u8 {
        // Full-screen playback has a single placement. Changing its placeholder
        // color would detach the previous frame before the next upload starts.
        let seed = if self.playback {
            std::process::id()
        } else {
            self.id
        };
        (16 + seed % 240) as u8
    }
    pub fn place(
        &self,
        f: &mut Frame,
        area: Rect,
        crop: Option<Crop>,
        placements: &mut Vec<Placement>,
    ) {
        // A cached image may occur more than once in the same frame.
        let mut anchor = self.anchor();
        for _ in 0..240 {
            if !placements.iter().any(|p| p.anchor == anchor) {
                break;
            }
            anchor = anchor.checked_add(1).unwrap_or(16);
        }
        if self.tmux {
            f.buffer_mut()[(area.x, area.y)]
                .set_symbol(ANCHOR)
                .set_fg(Color::Indexed(anchor));
        }
        placements.push(Placement {
            texture: self.clone(),
            anchor,
            area,
            crop,
        });
    }
}

impl Placement {
    fn command(&self, out: &mut impl Write, cmd: &str) -> io::Result<()> {
        command(out, self.texture.tmux, cmd)
    }
    fn upload_anchor(&self, out: &mut impl Write) -> io::Result<()> {
        if self.texture.tmux {
            self.command(
                out,
                &format!(
                    "a=T,U=1,f=32,s=1,v=1,i={},p=1,c=1,r=1,q=2;AAAAAA==",
                    self.anchor
                ),
            )?;
        }
        Ok(())
    }
    fn upload(&self, out: &mut impl Write) -> io::Result<()> {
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
        let mut cmd = format!("a=p,i={},p={},C=1,q=2", self.texture.id, self.anchor);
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
            cmd.push_str(&format!(",P={},Q=1", self.anchor));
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
        self.same_image(other)
            && self.anchor == other.anchor
            && self.area == other.area
            && self.crop == other.crop
    }
}

fn command(out: &mut impl Write, tmux: bool, cmd: &str) -> io::Result<()> {
    if tmux {
        write!(out, "\x1bPtmux;\x1b\x1b_G{cmd}\x1b\x1b\\\x1b\\")
    } else {
        write!(out, "\x1b_G{cmd}\x1b\\")
    }
}

struct Upload {
    png: Weak<String>,
    bytes: usize,
    tmux: bool,
}

pub struct Graphics {
    viewport: Rect,
    placements: Vec<Placement>,
    hidden: LruCache<u32, Upload>,
    bytes: usize,
    limit: usize,
}

impl Default for Graphics {
    fn default() -> Self {
        Self {
            viewport: Rect::default(),
            placements: Vec::new(),
            hidden: LruCache::unbounded(),
            bytes: 0,
            limit: 64 * 1024 * 1024,
        }
    }
}

impl Graphics {
    fn release(&mut self, out: &mut impl Write, id: u32) -> io::Result<()> {
        let upload = self.hidden.pop(&id).unwrap();
        self.bytes -= upload.bytes;
        command(out, upload.tmux, &format!("a=d,d=I,i={id},q=2"))
    }

    pub fn clear(&mut self, out: &mut impl Write) -> io::Result<()> {
        self.hide(out)?;
        while let Some((&id, _)) = self.hidden.peek_lru() {
            self.release(out, id)?;
        }
        out.flush()
    }

    pub fn hide(&mut self, out: &mut impl Write) -> io::Result<()> {
        self.sync(out, self.viewport, &[])
    }

    pub fn sync(
        &mut self,
        out: &mut impl Write,
        viewport: Rect,
        images: &[Placement],
    ) -> io::Result<()> {
        if self.viewport != viewport {
            // A terminal resize can clear all Kitty image ids.
            self.clear(out)?;
            self.viewport = viewport;
        }
        if let ([old], [next]) = (self.placements.as_slice(), images)
            && old.texture.playback
            && next.texture.playback
            && !old.same_image(next)
        {
            // Upload into a new image ID while the visible frame stays in place.
            // Only the two small placement commands belong to the swap.
            next.upload(out)?;
            next.display(out)?;
            old.command(out, &format!("a=d,d=I,i={},q=2", old.texture.id))?;
            self.placements[0] = next.clone();
            return out.flush();
        }
        for old in &self.placements {
            if images.iter().any(|p| old.unchanged(p)) {
                continue;
            }
            let t = &old.texture;
            old.command(out, &format!("a=d,d=i,i={},p={},q=2", t.id, old.anchor))?;
            if t.tmux && !images.iter().any(|p| p.anchor == old.anchor) {
                old.command(out, &format!("a=d,d=I,i={},q=2", old.anchor))?;
            }
            if images.iter().any(|p| old.same_image(p)) {
                continue;
            }
            let upload = Upload {
                png: Rc::downgrade(&t.png),
                bytes: t.pixels,
                tmux: t.tmux,
            };
            if self.hidden.put(t.id, upload).is_none() {
                self.bytes += t.pixels;
            }
        }
        for (i, p) in images.iter().enumerate() {
            if self.placements.iter().any(|old| p.unchanged(old)) {
                continue;
            }
            if !self.placements.iter().any(|old| p.anchor == old.anchor) {
                p.upload_anchor(out)?;
            }
            if !self
                .placements
                .iter()
                .chain(&images[..i])
                .any(|old| p.same_image(old))
            {
                if let Some(upload) = self.hidden.pop(&p.texture.id) {
                    self.bytes -= upload.bytes;
                } else {
                    p.upload(out)?;
                }
            }
            p.display(out)?;
        }
        self.placements.clear();
        self.placements.extend_from_slice(images);
        let expired = self
            .hidden
            .iter()
            .filter(|(_, u)| u.png.strong_count() == 0)
            .map(|(&id, _)| id)
            .collect::<Vec<_>>();
        for id in expired {
            self.release(out, id)?;
        }
        let shown = images
            .iter()
            .enumerate()
            .filter(|(i, p)| !images[..*i].iter().any(|old| p.same_image(old)))
            .map(|(_, p)| p.texture.pixels)
            .sum::<usize>();
        while self.bytes > self.limit.saturating_sub(shown) {
            let (&id, _) = self.hidden.peek_lru().unwrap();
            self.release(out, id)?;
        }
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
                anchor: 16 + area.x as u8,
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
    fn hidden_uploads_reuse_pixels_until_eviction_or_exit() {
        for mode in [Mode::Kitty, Mode::Tmux] {
            let view = Rect::new(0, 0, 80, 24);
            let p = Placement {
                texture: Texture::from_png(mode, "AAAA".into()),
                anchor: 16,
                area: view,
                crop: None,
            };
            let q = Placement {
                texture: Texture::from_png(mode, "BBBB".into()),
                ..p.clone()
            };
            let mut g = Graphics {
                limit: 4,
                ..Default::default()
            };
            let draw = |g: &mut Graphics, images: &[Placement]| {
                let mut out = vec![];
                g.sync(&mut out, view, images).unwrap();
                String::from_utf8(out).unwrap()
            };
            let one = std::slice::from_ref(&p);
            let delete = format!("d=I,i={},", p.texture.id);
            assert!(draw(&mut g, one).contains("a=t,"));
            assert!(!draw(&mut g, &[]).contains(&delete));
            let back = draw(&mut g, one);
            assert!(back.contains("a=p,") && !back.contains("a=t,"));
            assert!(draw(&mut g, &[q]).contains(&delete));
            let other = Placement {
                anchor: 17,
                ..p.clone()
            };
            let twice = draw(&mut g, &[p.clone(), other]);
            assert_eq!(twice.matches("a=t,").count(), 1);
            assert_eq!(twice.matches("a=p,").count(), 2);
            let remove = draw(&mut g, one);
            assert!(remove.contains(",p=17,") && !remove.contains(&delete));
            let mut out = vec![];
            g.clear(&mut out).unwrap();
            assert!(String::from_utf8(out).unwrap().contains(&delete));
            assert!(g.hidden.is_empty() && g.placements.is_empty() && g.bytes == 0);
        }
    }

    #[test]
    fn playback_keeps_the_old_frame_visible_until_the_new_frame_is_placed() {
        for mode in [Mode::Kitty, Mode::Tmux] {
            let mut graphics = Graphics::default();
            let view = Rect::new(0, 0, 80, 24);
            let frame = || {
                let texture = Texture::from_png(mode, "A".repeat(8196)).playback();
                Placement {
                    anchor: texture.anchor(),
                    texture,
                    area: Rect::new(2, 0, 76, 21),
                    crop: None,
                }
            };
            let draw = |g: &mut Graphics, p: &Placement| {
                let mut bytes = Vec::new();
                g.sync(&mut bytes, view, std::slice::from_ref(p)).unwrap();
                String::from_utf8(bytes).unwrap()
            };
            let mut visible = frame();
            let first = draw(&mut graphics, &visible);
            assert_eq!(first.contains("U=1"), mode == Mode::Tmux);
            for _ in 0..3 {
                let next = frame();
                assert_eq!(next.anchor, visible.anchor);
                assert_ne!(next.texture.id, visible.texture.id);
                let swap = draw(&mut graphics, &next);
                let uploaded = swap.find("m=0;AAAA").unwrap();
                let placed = swap.find(&format!("a=p,i={},", next.texture.id)).unwrap();
                let deleted = swap.find("a=d,").unwrap();
                assert!(uploaded < placed && placed < deleted);
                assert_eq!(swap.matches("a=d,").count(), 1);
                assert!(swap.contains(&format!("d=I,i={},", visible.texture.id)));
                assert!(!swap.contains("U=1"));
                assert_eq!(
                    swap.contains(&format!("P={},Q=1", next.anchor)),
                    mode == Mode::Tmux
                );
                assert!(graphics.hidden.is_empty());
                assert!(draw(&mut graphics, &next).is_empty());
                visible = next;
            }
            let mut close = Vec::new();
            graphics.clear(&mut close).unwrap();
            let close = String::from_utf8(close).unwrap();
            assert!(close.contains(&format!("d=I,i={},", visible.texture.id)));
            assert_eq!(
                close.contains(&format!("d=I,i={},", visible.anchor)),
                mode == Mode::Tmux
            );
        }
    }

    #[test]
    fn pan_reuses_the_uploaded_image_and_close_releases_it() {
        for mode in [Mode::Kitty, Mode::Tmux] {
            let mut p = Placement {
                anchor: 16,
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
