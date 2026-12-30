use crate::{
    palette,
    rich::{self, Lines},
};
use crossterm::event::{KeyCode::*, KeyEvent, KeyModifiers};
use pt_render::{Adapter, Diagram, Document, Embed, Format, Renderer, preview::Grid};
use ratatui::{prelude::*, widgets::Paragraph};
use std::{borrow::Cow, sync::Arc};

pub(super) struct Pane {
    item: Embed,
    original: Option<Arc<str>>,
    pub(super) doc: Option<Document>,
    grid: Grid,
    source: bool,
    highlighted: Option<Lines>,
    offsets: Vec<usize>,
    top: usize,
    source_top: usize,
    left: u16,
    page: usize,
}

impl Pane {
    pub(super) fn new(item: Embed) -> Self {
        Self {
            item,
            original: None,
            doc: None,
            grid: Grid::default(),
            source: false,
            highlighted: None,
            offsets: Vec::new(),
            top: 0,
            source_top: 0,
            left: 0,
            page: 0,
        }
    }

    pub(super) fn table(d: &Diagram) -> Self {
        let mut pane = Self::new(Embed::standalone(Format::Tsv, d.request().shared_source()));
        pane.original = d.snippet().map(|s| s.source);
        pane
    }

    pub(super) fn update(&mut self, apply: impl FnOnce(&mut Document) -> bool) -> bool {
        let Some(doc) = &mut self.doc else {
            return false;
        };
        let pin = doc.anchor(self.top);
        let changed = apply(doc);
        if changed {
            self.top = doc.locate(pin);
        }
        changed
    }

    pub(super) fn visible(&self) -> std::ops::Range<usize> {
        if self.source {
            0..0
        } else {
            self.top..self.top.saturating_add(self.page)
        }
    }

    pub(super) fn detail(&self) -> bool {
        !self.source && self.grid.detail()
    }

    pub(super) fn copy(&self, action: char) -> Option<Cow<'_, str>> {
        if action == 'y'
            && !self.source
            && let Some(doc) = &self.doc
            && doc.table().is_some()
        {
            return self.grid.cell(doc);
        }
        Some(Cow::Borrowed(
            self.original
                .as_deref()
                .unwrap_or_else(|| self.item.source()),
        ))
    }

    pub(super) fn key(&mut self, key: KeyEvent) {
        if key.code == Char('s') {
            self.source = !self.source;
            return;
        }
        if !self.source
            && let Some(doc) = &mut self.doc
            && self.grid.key(doc, key)
        {
            return;
        }
        let raw = self.source || self.item.format().is_none();
        let top = if raw {
            &mut self.source_top
        } else {
            &mut self.top
        };
        let ctrl = key.modifiers.contains(KeyModifiers::CONTROL);
        match key.code {
            Char('j') | Down => *top = top.saturating_add(1),
            Char('k') | Up => *top = top.saturating_sub(1),
            Char('l') | Right if raw => self.left = self.left.saturating_add(4),
            Char('h') | Left if raw => self.left = self.left.saturating_sub(4),
            Char('0') => self.left = 0,
            Char('g') | Home => *top = 0,
            Char('G') | End => *top = usize::MAX,
            PageDown => *top = top.saturating_add(self.page),
            PageUp => *top = top.saturating_sub(self.page),
            Char('d') if ctrl => *top = top.saturating_add(self.page.div_ceil(2)),
            Char('u') if ctrl => *top = top.saturating_sub(self.page.div_ceil(2)),
            _ => {}
        }
    }

    pub(super) fn prepare(
        &mut self,
        renderer: &Renderer,
        base: &str,
        body: Rect,
    ) -> Option<(&mut Document, &mut usize)> {
        self.page = body.height.into();
        if self.source || self.item.format().is_none() {
            return None;
        }
        let doc = self
            .doc
            .get_or_insert_with(|| self.item.open(renderer, body.width, base).unwrap());
        doc.configure(renderer.clone(), body.width);
        if doc.table().is_some() {
            return None;
        }
        self.top = self.top.min(doc.height().saturating_sub(self.page));
        Some((doc, &mut self.top))
    }

    pub(super) fn draw(
        &mut self,
        f: &mut Frame,
        body: Rect,
        (index, count): (usize, usize),
        notice: &str,
    ) {
        let format = self.item.format();
        let mut title = if self.original.is_some() {
            "Table"
        } else if let Some(format) = format {
            format.name()
        } else if self.item.language().is_empty() {
            "Text"
        } else {
            self.item.language()
        }
        .to_owned();
        if count > 1 {
            title.push_str(&format!(" {}/{}", index + 1, count));
        }
        let hints = if self.source || format.is_none() {
            self.draw_source(f, body);
            if self.source {
                "s preview  c source  hjkl pan"
            } else {
                "s plain  c source  hjkl pan"
            }
        } else {
            let doc = self.doc.as_ref().unwrap();
            if let Some(table) = doc.table() {
                self.grid.draw(doc, f, body);
                let (row, col) = self.grid.position();
                title.push_str(&format!("  {}:{} {:?}", row + 1, col + 1, table.mode()));
                if self.grid.detail() {
                    "y cell  Enter back  jk scroll"
                } else {
                    "s source  y cell  c copy  Enter view  w wrap  hjkl move"
                }
            } else {
                "s source  c copy  jk scroll"
            }
        };
        let mut label = Line::from(title.fg(palette::AQUA).bold());
        let nav = if count > 1 {
            "p/n switch  q/m back"
        } else {
            "q/m back"
        };
        let keys = if label.width() + 5 + hints.len() + nav.len() <= f.area().width as usize {
            format!("   {hints}  {nav}")
        } else if count > 1 {
            "  s/c  p/n  q/m".into()
        } else {
            "  s/c  q/m".into()
        };
        label.spans.extend(palette::hint_spans(&keys));
        if !notice.is_empty() {
            label = Line::from(notice.fg(palette::AQUA));
        }
        f.render_widget(label, f.area().rows().next_back().unwrap());
    }

    fn draw_source(&mut self, f: &mut Frame, body: Rect) {
        let raw = self
            .original
            .as_deref()
            .unwrap_or_else(|| self.item.source());
        let plain = matches!(self.item.format(), Some(Format::Csv | Format::Tsv))
            || self.source && self.item.format().is_none();
        if plain && self.offsets.is_empty() {
            self.offsets.push(0);
            self.offsets
                .extend(raw.match_indices('\n').map(|(n, _)| n + 1));
            if self.offsets.last() != Some(&raw.len()) {
                self.offsets.push(raw.len())
            }
        }
        let lines = if plain {
            None
        } else {
            Some(
                self.highlighted
                    .get_or_insert_with(|| self.item.source_lines()),
            )
        };
        let len = lines
            .as_ref()
            .map_or_else(|| self.offsets.len().saturating_sub(1), |l| l.len());
        self.source_top = self.source_top.min(len.saturating_sub(self.page));
        let range = self.source_top..len.min(self.source_top + self.page);
        let visible;
        let slice = if let Some(lines) = lines {
            &lines[range]
        } else {
            visible = range
                .map(|i| {
                    let line = &raw[self.offsets[i]..self.offsets[i + 1]];
                    Line::from(rich::clean(line.trim_end_matches(['\r', '\n'])))
                })
                .collect::<Lines>();
            &visible[..]
        };
        if self.left > 0 {
            let width = slice.iter().map(Line::width).max().unwrap_or_default();
            self.left = self.left.min(
                width
                    .saturating_sub(body.width as usize)
                    .min(u16::MAX as usize) as u16,
            );
        }
        for (row, line) in body.rows().zip(slice) {
            if self.left == 0 {
                f.render_widget(line, row);
            } else {
                f.render_widget(Paragraph::new(line.clone()).scroll((0, self.left)), row);
            }
        }
    }
}
