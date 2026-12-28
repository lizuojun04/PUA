pub(crate) mod cache;
mod math;
mod mermaid;
mod picture;
mod player;
mod preview;
mod table;
#[cfg(test)]
mod tests;
mod unicode;
mod window;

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
#[derive(Copy, Clone, Eq, Hash, PartialEq)]
pub enum Kind {
    Mermaid,
    Table,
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
            Self::Table => Output::Text(rich::tsv(src, usize::MAX)),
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

#[derive(Clone)]
enum Art {
    Image(Texture, u32, u32),
    Text(std::rc::Rc<Lines>),
    Failed(&'static str),
    Source,
}
pub struct Diagram {
    kind: Kind,
    block_source: Option<Arc<str>>,
    src: Arc<str>,
    art: Option<Art>,
    duration: u64,
    fingerprint: Option<u64>,
    request: Option<u64>,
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
            block_source: None,
            src: src.into(),
            art: None,
            duration: 0,
            fingerprint: None,
            request: None,
            cell: None,
            top: 0,
            left: 0,
            width: 0,
            height: 0,
        }
    }

    pub fn lines_in_row(&self) -> Option<std::ops::Range<usize>> {
        (self.height > 0 && !matches!(self.art, Some(Art::Source | Art::Failed(_))))
            .then_some(self.top..self.top + self.height)
    }

    pub fn snippet(&self) -> Option<rich::Snippet> {
        let source = self.block_source.as_ref()?;
        (self.height > 0).then(|| rich::Snippet {
            lines: self.top..self.top + self.height,
            source: source.clone(),
        })
    }

    fn source(&self) -> &str {
        self.block_source.as_deref().unwrap_or(&self.src)
    }

    fn lines(&mut self, width: usize, interactive: bool) -> Lines {
        if self.kind == Kind::Table {
            return rich::tsv(&self.src, width);
        }
        if self.kind == Kind::Display {
            return self.formula_text(width);
        }
        let available = width.saturating_sub(4);
        let picture = self.kind == Kind::Picture;
        let (name, title) = if picture {
            let name = match player::motion(&self.src) {
                Some(player::Motion::Gif) => " GIF",
                Some(player::Motion::Video) => " video",
                None => " image",
            };
            (name, palette::IMAGE_TITLE)
        } else {
            ("mermaid", palette::AQUA)
        };
        let hint = if interactive && width >= 30 {
            " · F1 m preview"
        } else {
            ""
        };
        let duration;
        let hint = if picture
            && self.duration > 0
            && player::motion(&self.src) == Some(player::Motion::Video)
        {
            duration = format!(" · {}{hint}", player::time(self.duration));
            &duration
        } else {
            hint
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
                        return rich::code_block(self.source(), "mermaid", width);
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
                    return rich::framed_block(
                        rows,
                        name,
                        " · F1 m pan",
                        width,
                        palette::OVERLAY1,
                        title,
                    );
                }
                (lines.as_ref().clone(), cols)
            }
            None if picture => return vec![Line::from("Loading image…".fg(palette::SUBTEXT0))],
            Some(Art::Failed(message)) => return vec![Line::from((*message).fg(palette::CORAL))],
            _ if picture => return vec![Line::from("[Image]".fg(palette::PICTURE))],
            _ => return rich::code_block(self.source(), "mermaid", width),
        };
        let frame = (cols + 4).max(name.width() + hint.width() + 6).min(width);
        self.left += (frame - cols) / 2;
        self.width = cols;
        rich::framed_block(lines, name, hint, frame, palette::OVERLAY1, title)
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
    pub fn add_fence(
        &mut self,
        source: String,
        output: Option<String>,
        kind: Kind,
    ) -> Span<'static> {
        let (body, original) = match output {
            Some(body) => (body, Some(Arc::from(source))),
            None => (source, None),
        };
        let mark = self.add(body, kind);
        let item = self.items.last_mut().unwrap();
        item.block_source = Some(original.unwrap_or_else(|| item.src.clone()));
        mark
    }
    fn insert(&mut self, src: String, kind: Kind, table: bool) -> Span<'static> {
        let mut d = self
            .old
            .iter()
            .position(|d| d.kind == kind && *d.src == src && d.cell.is_some() == table)
            .and_then(|i| self.old.remove(i))
            .unwrap_or_else(|| Diagram::new(src, kind));
        if self.cache.is_none() && kind != Kind::Table {
            d.art = Some(match kind.render(&d.src, false, table) {
                Output::Text(lines) => Art::Text(lines.into()),
                _ => Art::Source,
            });
        }
        d.width = 0;
        d.height = 0;
        d.block_source = None;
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
    // Preview-only results live outside the transcript and never trigger reflow.
    row: Option<usize>,
    sources: Vec<(Arc<str>, cache::Key)>,
    task: JoinHandle<Vec<(Output, Option<u64>, u64)>>,
}
#[derive(Default)]
pub struct Session {
    pub mode: Mode,
    pub cache: cache::Cache,
    job: Option<Job>,
    next_image: u64,
    playing: Option<u64>,
    window: window::Window,
    pub preview: Option<preview::Preview>,
}
impl Session {
    fn start_job(
        &mut self,
        row: Option<usize>,
        batch: Vec<(Kind, Arc<str>, Option<cache::Download>, bool)>,
    ) {
        let graphics = self.mode != Mode::Blocks;
        self.job = Some(Job {
            row,
            sources: batch
                .iter()
                .map(|(kind, s, _, table)| (s.clone(), self.cache.source_key(*kind, s, *table)))
                .collect(),
            task: std::thread::spawn(move || {
                batch
                    .into_iter()
                    .map(|(kind, src, data, table)| {
                        use std::hash::{DefaultHasher, Hash, Hasher};
                        let duration = data.as_ref().map_or(0, |d| d.duration);
                        let data = data.map(|d| d.data);
                        let fingerprint = data.as_ref().map(|bytes| {
                            let mut hash = DefaultHasher::new();
                            bytes.hash(&mut hash);
                            hash.finish()
                        });
                        (
                            if kind == Kind::Picture
                                && player::motion(&src) == Some(player::Motion::Video)
                            {
                                picture::poster(data.as_deref().unwrap_or_default(), graphics)
                                    .unwrap_or(Output::Source)
                            } else {
                                kind.render(data.as_deref().unwrap_or(&src), graphics, table)
                            },
                            fingerprint,
                            duration,
                        )
                    })
                    .collect()
            }),
        });
    }

    pub fn reset(&mut self) {
        self.preview = None;
        self.window = window::Window::default();
    }

    fn request_image(
        &mut self,
        out: &mut Vec<serde_json::Value>,
        draft: &serde_json::Value,
        src: &str,
    ) -> u64 {
        self.next_image += 1;
        let request = self.next_image;
        out.push(
            serde_json::json!({"action":"markdownImage","draft":draft,"request":request,"url":src}),
        );
        request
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
        let duration = result["durationMs"].as_u64().unwrap_or(0);
        if let Some(source) = self.visual.window.complete(request) {
            // A stale response must not repopulate an invalidated path.
            if let Some(data) = result["base64"].as_str()
                && self
                    .rows
                    .iter()
                    .flat_map(|r| &r.diagrams)
                    .any(|d| Arc::ptr_eq(&source, &d.src))
            {
                self.visual.cache.download(&source, data, duration);
            } else if let Some(slot) = self.visual.window.art_slot(&source) {
                *slot = Some(picture::failure(&result["error"]));
            }
            return;
        }
        for row in &mut self.rows {
            if let Some(d) = row.diagrams.iter_mut().find(|d| d.request == Some(request)) {
                d.request = None;
                if let Some(data) = result["base64"].as_str() {
                    self.visual.cache.download(&d.src, data, duration);
                } else {
                    d.art = Some(picture::failure(&result["error"]));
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
        let mut answers = job.task.join().unwrap_or_default().into_iter();
        for (source, key) in job.sources {
            let (result, fingerprint, duration) =
                answers.next().unwrap_or((Output::Source, None, 0));
            // A preview may close while decoding. Keep the result if its
            // source still belongs to this transcript and has not changed.
            let window = &mut self.visual.window;
            if job.row.is_none()
                && window.art_slot(&source).is_none()
                && !self
                    .rows
                    .iter()
                    .flat_map(|r| &r.diagrams)
                    .any(|d| Arc::ptr_eq(&source, &d.src))
            {
                continue;
            }
            let target = match job.row {
                Some(i) => self
                    .rows
                    .get_mut(i)
                    .and_then(|r| r.diagrams.iter_mut().find(|d| Arc::ptr_eq(&source, &d.src)))
                    .map(|d| {
                        d.fingerprint = fingerprint;
                        d.duration = duration;
                        &mut d.art
                    }),
                None => window.art_slot(&source),
            };
            if target.is_none() && job.row.is_some() {
                continue;
            }
            let art = match result {
                Output::Png(bytes, w, h) => Art::Image(
                    Texture::from_png(self.visual.mode, STANDARD.encode(bytes)),
                    w,
                    h,
                ),
                Output::Text(lines) => Art::Text(lines.into()),
                Output::Source if fingerprint.is_some() => Art::Failed("[Image decode failed]"),
                Output::Source => Art::Source,
            };
            self.visual
                .cache
                .store_art(key, &art, fingerprint, duration);
            if let Some(slot) = target {
                *slot = Some(art);
            }
            if let Some(i) = job.row {
                self.rows[i].invalidate_text();
                self.transcript.invalidate();
            }
        }
        true
    }
    // Restore before painting so a cache hit never flashes a loading placeholder.
    pub fn restore_diagrams(&mut self, start: usize, height: usize) -> bool {
        let mut changed = false;
        let cache = &mut self.visual.cache;
        for (i, top) in self.transcript.visible_rows(start, height) {
            let row = &mut self.rows[i];
            let mut restored = false;
            for d in &mut row.diagrams {
                let y = top + d.top as isize;
                if d.height == 0 || y >= height as isize || y + d.height as isize <= 0 {
                    continue;
                }
                let key = cache.diagram_key(d);
                if let Some((art, fingerprint, duration)) = cache.rendered(&key)
                    && d.art.is_none()
                {
                    d.art = Some(art.clone());
                    d.fingerprint = fingerprint;
                    d.duration = duration;
                    d.request = None;
                    restored = true;
                }
            }
            if restored {
                row.invalidate_text();
                changed = true;
            }
        }
        if changed {
            self.transcript.invalidate();
        }
        changed
    }

    // The active viewport may be larger than the cache budget. Its rows can keep
    // their live textures only until they leave the screen.
    pub fn trim_diagrams(&mut self, viewport: Option<std::ops::Range<usize>>) {
        let cache = &mut self.visual.cache;
        if !cache.trimmed {
            return;
        }
        cache.trimmed = false;
        for item in &self.transcript.media {
            let Some(d) = self.rows[item.row].diagrams.get_mut(item.slot) else {
                continue;
            };
            if matches!(d.art, None | Some(Art::Source | Art::Failed(_)))
                || cache.contains(&cache.diagram_key(d))
            {
                continue;
            }
            if viewport
                .as_ref()
                .is_some_and(|v| item.start < v.end && item.end > v.start)
            {
                cache.trimmed = true;
            } else {
                d.art = None;
                if let Some(cell) = &mut d.cell {
                    cell.fitted = None;
                }
            }
        }
    }

    pub fn draw_diagrams(&mut self, f: &mut Frame, rect: Rect, start: usize) {
        for (i, top) in self.transcript.visible_rows(start, rect.height.into()) {
            let mut batch = vec![];
            for d in &mut self.rows[i].diagrams {
                // TSV reflows with the transcript. Only the pannable preview
                // needs a full-width rendering from the worker.
                if d.kind == Kind::Table {
                    continue;
                }
                let y = top + d.top as isize;
                if d.height == 0 || y >= rect.height as isize || y + d.height as isize <= 0 {
                    continue;
                }
                if d.art.is_none() && self.visual.job.is_none() {
                    let data = if d.kind == Kind::Picture {
                        self.visual
                            .cache
                            .take_download(&self.visual.cache.diagram_key(d))
                    } else {
                        None
                    };
                    if d.kind == Kind::Picture && data.is_none() {
                        if d.request.is_none()
                            && !self.visual.window.loading(&d.src)
                            && !batch.iter().any(|(_, src, _, _)| src == &d.src)
                        {
                            d.request = Some(self.visual.request_image(
                                &mut self.out,
                                &self.head["id"],
                                &d.src,
                            ));
                        }
                        continue;
                    }
                    batch.push((d.kind, d.src.clone(), data, d.cell.is_some()));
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
                self.visual.start_job(Some(i), batch);
            }
        }
    }
}
