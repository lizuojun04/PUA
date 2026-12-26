mod math;
mod mermaid;
mod picture;
mod preview;
mod table;
#[cfg(test)]
mod tests;
mod unicode;

use crate::{
    graphics::{Crop, Mode, Texture, cell_size},
    palette,
    rich::{self, Lines},
    state::State,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use ratatui::prelude::*;
use std::{sync::Arc, thread::JoinHandle};
use unicode_width::UnicodeWidthStr;

// Only virtual spans are hidden. They reserve cells until wrapping and table
// layout have established their final coordinates.
pub fn placeholder(span: &Span) -> bool {
    span.style.add_modifier.contains(Modifier::HIDDEN)
}
#[derive(Copy, Clone, Eq, PartialEq)]
pub enum Kind {
    Mermaid,
    Picture,
    Inline,
    Display,
}
enum Output {
    Png(Vec<u8>, u32, u32),
    Text(Lines),
    Source,
}
impl Kind {
    fn render(self, src: &str, graphics: bool, table: bool) -> Output {
        match self {
            Self::Picture => picture::render(src, graphics).unwrap_or(Output::Source),
            Self::Mermaid => mermaid::render(src, graphics),
            _ => math::render(src, self == Self::Display, graphics, table),
        }
    }
}

pub fn closed(raw: &str) -> bool {
    // pulldown-cmark synthesizes End(CodeBlock) even for an incomplete stream.
    let Some((first, last)) = raw.trim_end().rsplit_once('\n') else {
        return false;
    };
    let fence = first
        .trim_start()
        .bytes()
        .take_while(|c| matches!(c, b'`' | b'~'))
        .count();
    let last = last.trim_start_matches([' ', '>', '\t']);
    fence >= 3 && last.len() >= fence && last.bytes().all(|b| b == first.trim_start().as_bytes()[0])
}

enum Art {
    Image(Texture, u32, u32),
    Text(Lines),
    Source,
}
pub struct Diagram {
    kind: Kind,
    src: Arc<str>,
    art: Option<Art>,
    request: Option<u64>,
    data: Option<String>,
    cell: Option<table::Cell>,
    top: usize,
    left: usize,
    width: usize,
    height: usize,
}
impl Diagram {
    fn new(src: String, kind: Kind) -> Self {
        Self {
            kind,
            src: src.into(),
            art: None,
            request: None,
            data: None,
            cell: None,
            top: 0,
            left: 0,
            width: 0,
            height: 0,
        }
    }

    fn lines(&mut self, width: usize, interactive: bool) -> Lines {
        if self.kind == Kind::Display {
            return self.formula_text(width);
        }
        let available = width.saturating_sub(4);
        let picture = self.kind == Kind::Picture;
        let name = if picture { "image" } else { "mermaid" };
        let hint = if interactive && width >= 30 {
            " · F1 m preview"
        } else {
            ""
        };
        let (lines, cols) = match &self.art {
            Some(Art::Image(_, w, h)) if width >= 7 => {
                let (cw, ch) = cell_size();
                let natural = if picture {
                    (*w as f32 / cw).min(14. * ch * (*w as f32) / (*h as f32 * cw))
                } else {
                    *w as f32 / 24.
                };
                let cols = available.min(natural.ceil() as usize).max(1);
                let height = (cols as f32 * cw * (*h as f32) / (*w as f32 * ch))
                    .ceil()
                    .max(1.) as usize;
                (vec![Line::default(); height], cols)
            }
            Some(Art::Text(lines)) => {
                let cols = lines.iter().map(Line::width).max().unwrap_or(0);
                if cols > available {
                    if !picture && (!interactive || width < 30) {
                        return rich::code_block(&self.src, "mermaid", width);
                    }
                    // Clip each row at the same column; wrapping would break the edges.
                    let rows = lines
                        .iter()
                        .cloned()
                        .map(|line| {
                            if line.width() <= available {
                                return line;
                            }
                            let mut first =
                                rich::wrap(line, available.saturating_sub(1).max(1)).remove(0);
                            first.push_span("…".fg(palette::AQUA));
                            first
                        })
                        .collect();
                    return rich::content_frame(rows, name, " · F1 m pan", width);
                }
                (lines.clone(), cols)
            }
            None if picture => return vec![Line::from("Loading image…".fg(palette::SUBTEXT0))],
            _ if picture => return vec![Line::from("[Image not found]".fg(palette::CORAL))],
            _ => return rich::code_block(&self.src, "mermaid", width),
        };
        let frame = (cols + 4).max(name.width() + hint.width() + 6).min(width);
        self.left += (frame - cols) / 2;
        self.width = cols;
        rich::content_frame(lines, name, hint, frame)
    }
}

pub struct Layout<'a> {
    cache: Option<&'a mut Vec<Diagram>>,
    old: std::collections::VecDeque<Diagram>,
    items: Vec<Diagram>,
}
impl<'a> Layout<'a> {
    pub fn new(mut cache: Option<&'a mut Vec<Diagram>>) -> Self {
        let old = cache
            .as_deref_mut()
            .map(std::mem::take)
            .unwrap_or_default()
            .into();
        Self {
            cache,
            old,
            items: vec![],
        }
    }
    pub fn interactive(&self) -> bool {
        self.cache.is_some()
    }
    pub fn add(&mut self, src: String, kind: Kind) -> Span<'static> {
        self.insert(src, kind, false)
    }
    fn insert(&mut self, src: String, kind: Kind, table: bool) -> Span<'static> {
        let mut d = self
            .old
            .iter()
            .position(|d| d.kind == kind && *d.src == src && d.cell.is_some() == table)
            .and_then(|i| self.old.remove(i))
            .unwrap_or_else(|| Diagram::new(src, kind));
        if self.cache.is_none() {
            d.art = Some(match kind.render(&d.src, false, table) {
                Output::Text(lines) => Art::Text(lines),
                _ => Art::Source,
            });
        }
        d.width = 0;
        d.height = 0;
        let index = self.items.len();
        let mark = if table {
            d.cell.get_or_insert_default();
            Span::raw(format!("{index:<cols$}", cols = d.cell_cols())).hidden()
        } else {
            match (&kind, &d.art) {
                (Kind::Inline, Some(Art::Source)) => d.src.to_string().fg(palette::TEAL),
                (Kind::Inline, _) => {
                    Span::raw(format!("{index:<cols$}", cols = d.inline_cols())).hidden()
                }
                _ => Span::raw(index.to_string()).hidden(),
            }
        };
        self.items.push(d);
        mark
    }
    pub fn finish(mut self, lines: Lines, width: usize) -> Lines {
        if self.items.is_empty() {
            return lines;
        }
        let mut out = Lines::new();
        let mut lines = lines.into_iter();
        while let Some(mut line) = lines.next() {
            let mut x = 0;
            let mut block = None;
            let mut cells = vec![];
            for (k, span) in line.spans.iter_mut().enumerate() {
                if placeholder(span) {
                    let id = span.content.trim().parse::<usize>().unwrap();
                    let d = &mut self.items[id];
                    d.top = out.len();
                    d.left = x;
                    if let Some(cell) = &mut d.cell {
                        cells.push((k, std::mem::take(&mut cell.head.spans)));
                        x += span.width();
                        continue;
                    }
                    if d.kind != Kind::Inline {
                        block = Some(id);
                        break;
                    }
                    d.height = 1;
                    *span = d.inline_span(span.width());
                }
                x += span.width();
            }
            for (k, spans) in cells.into_iter().rev() {
                line.spans.splice(k..=k, spans);
            }
            if let Some(id) = block {
                line.spans.pop();
                let available = width.saturating_sub(x).max(1);
                let body =
                    math::frame(&mut self.items, id, &line, &mut lines, available, out.len())
                        .unwrap_or_else(|| {
                            let d = &mut self.items[id];
                            let body = d.lines(available, self.cache.is_some());
                            d.height = body.len();
                            body
                        });
                for mut row in body {
                    row.spans.splice(0..0, line.spans.clone());
                    out.push(row);
                }
            } else {
                out.push(line);
            }
        }
        if let Some(items) = self.cache {
            *items = self.items;
        }
        out
    }
}

struct Job {
    row: usize,
    sources: Vec<Arc<str>>,
    task: JoinHandle<Vec<Output>>,
}
#[derive(Default)]
pub struct Session {
    pub mode: Mode,
    job: Option<Job>,
    next_image: u64,
    visible: Vec<(usize, usize)>,
    pub preview: Option<preview::Preview>,
}
impl Session {
    pub fn visible(&self) -> bool {
        !self.visible.is_empty()
    }
    pub fn reset(&mut self) {
        self.preview = None;
        self.visible.clear();
    }
}

impl State {
    pub fn markdown_image(&mut self, result: &serde_json::Value) {
        if result["draft"] != self.head["id"] {
            return;
        }
        let Some(request) = result["request"].as_u64() else {
            return;
        };
        for row in &mut self.rows {
            if let Some(d) = row.diagrams.iter_mut().find(|d| d.request == Some(request)) {
                d.request = None;
                if let Some(data) = result["base64"].as_str() {
                    d.data = Some(data.to_owned());
                } else {
                    d.art = Some(Art::Source);
                    row.invalidate_text();
                    self.transcript.invalidate();
                }
                break;
            }
        }
    }
    pub fn diagram_image(&self) -> bool {
        self.visual.preview.is_some()
            || self.rows.iter().any(|r| {
                r.diagrams
                    .iter()
                    .any(|d| matches!(d.art, Some(Art::Image(..))))
            })
    }

    pub fn finish_diagram(&mut self) -> bool {
        if !self
            .visual
            .job
            .as_ref()
            .is_some_and(|j| j.task.is_finished())
        {
            return false;
        }
        let job = self.visual.job.take().unwrap();
        let Some(row) = self.rows.get_mut(job.row) else {
            return true;
        };
        let mut answers = job.task.join().unwrap_or_default().into_iter();
        for source in job.sources {
            let result = answers.next().unwrap_or(Output::Source);
            let Some(slot) = row
                .diagrams
                .iter_mut()
                .find(|d| Arc::ptr_eq(&source, &d.src))
            else {
                continue;
            };
            slot.art = Some(match result {
                Output::Png(bytes, w, h) => Art::Image(
                    Texture::from_png(self.visual.mode, STANDARD.encode(bytes)),
                    w,
                    h,
                ),
                Output::Text(lines) => Art::Text(lines),
                Output::Source => Art::Source,
            });
        }
        row.invalidate_text();
        self.transcript.invalidate();
        true
    }
    pub fn draw_diagrams(&mut self, f: &mut Frame, rect: Rect, start: usize) {
        self.visual.visible.clear();
        for (i, top) in self.transcript.visible_rows(start, rect.height.into()) {
            let mut batch = vec![];
            for (k, d) in self.rows[i].diagrams.iter_mut().enumerate() {
                let y = top + d.top as isize;
                if d.height == 0 || y >= rect.height as isize || y + d.height as isize <= 0 {
                    continue;
                }
                if d.art.is_none() && self.visual.job.is_none() {
                    if d.kind == Kind::Picture && d.data.is_none() {
                        if d.request.is_none() {
                            self.visual.next_image += 1;
                            d.request = Some(self.visual.next_image);
                            self.out.push(serde_json::json!({"action":"markdownImage","draft":self.head["id"],"request":self.visual.next_image,"url":d.src.as_ref()}));
                        }
                        continue;
                    }
                    batch.push((d.kind, d.src.clone(), d.data.take(), d.cell.is_some()));
                }
                if matches!(d.art, Some(Art::Image(..) | Art::Text(_))) {
                    self.visual.visible.push((i, k));
                }
                let Some(Art::Image(texture, w, h)) = &d.art else {
                    continue;
                };
                if d.width == 0 || d.left + d.width > usize::from(rect.width) {
                    continue;
                }
                let (texture, w, h) = d
                    .cell
                    .as_ref()
                    .and_then(|c| c.fitted.as_ref())
                    .map_or((texture, w, h), |(t, w, h)| (t, w, h));
                let border = usize::from(
                    d.cell.is_none() && matches!(d.kind, Kind::Picture | Kind::Mermaid),
                );
                let height = d.height - 2 * border;
                let y = y + border as isize;
                let skip = (-y).max(0) as usize;
                let visible = height
                    .saturating_sub(skip)
                    .min((rect.height as usize).saturating_sub(y.max(0) as usize));
                if visible == 0 {
                    continue;
                }
                let area = Rect::new(
                    rect.x + d.left as u16,
                    rect.y + y.max(0) as u16,
                    d.width as u16,
                    visible as u16,
                );
                let crop = (height != visible).then(|| {
                    let sy = skip * (*h as usize) / height;
                    Crop {
                        x: 0,
                        y: sy as u32,
                        width: *w,
                        height: (((skip + visible) * (*h as usize) / height - sy).max(1)) as u32,
                        actual: false,
                    }
                });
                texture.place(f, area, crop, &mut self.placements);
            }
            if !batch.is_empty() {
                let graphics = self.visual.mode != Mode::Blocks;
                self.visual.job = Some(Job {
                    row: i,
                    sources: batch.iter().map(|(_, s, _, _)| s.clone()).collect(),
                    task: std::thread::spawn(move || {
                        batch
                            .into_iter()
                            .map(|(kind, src, data, table)| {
                                kind.render(data.as_deref().unwrap_or(&src), graphics, table)
                            })
                            .collect()
                    }),
                });
            }
        }
    }
}
