use crate::rich::Row;
use ratatui::prelude::*;
use std::io::{self, Write};

// tmux moves the entire screen into history on ED 2, including on Ratatui
// autoresize. ED 1 from the bottom right erases the same cells in place.
pub const ERASE: &str = "\x1b[9999;9999H\x1b[1J\x1b[H";

pub struct ScreenOutput<W>(pub W, pub bool);

impl<W: Write> Write for ScreenOutput<W> {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if self.1 && bytes == b"\x1b[2J" {
            self.0.write_all(ERASE.as_bytes())?;
            return Ok(bytes.len());
        }
        self.0.write(bytes)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.0.flush()
    }
}

enum Entry {
    Text(usize, usize),
    Tools { first: usize, count: usize },
}

#[derive(Default)]
pub struct Transcript {
    width: usize,
    expanded: bool,
    lines: Vec<Entry>,
    published: usize,
    pane: Rect,
    pub dedicated: bool,
    clear_history: bool,
    pub history: Vec<u8>,
    pub tmux: bool,
}

impl Transcript {
    pub fn reset(&mut self) {
        self.lines.clear();
        self.width = 0;
        self.published = 0;
        self.history.clear();
        self.clear_history = self.dedicated;
    }

    pub fn invalidate(&mut self) {
        self.width = 0;
    }

    // Preserve the message and position within it when a sidebar changes the
    // wrap width. An absolute line number can point to a much earlier turn.
    fn anchor(&self, index: usize) -> Option<(usize, usize, usize)> {
        let (row, offset) = match *self.lines.get(index)? {
            Entry::Text(row, offset) => (row, offset),
            Entry::Tools { first, .. } => return Some((first, 0, 1)),
        };
        let rest = self.lines[index..]
            .iter()
            .take_while(|line| matches!(line, Entry::Text(i,_) if *i==row))
            .count();
        Some((row, offset, offset + rest))
    }

    pub fn layout(
        &mut self,
        rows: &mut [Row],
        width: usize,
        expanded: bool,
        reading: &mut Option<usize>,
    ) -> usize {
        if self.width != width || self.expanded != expanded {
            let reflow = self.width != 0;
            if self.expanded != expanded && self.dedicated {
                self.published = 0;
                self.clear_history = true;
                self.history.clear();
            }
            let top = if reflow {
                reading.and_then(|i| self.anchor(i))
            } else {
                None
            };
            let archived = if reflow {
                self.anchor(self.published)
            } else {
                None
            };
            self.width = width;
            self.expanded = expanded;
            self.lines.clear();
            for (i, row) in rows.iter_mut().enumerate() {
                if !expanded && row.kind == "tool" {
                    if let Some(Entry::Tools { count, .. }) = self.lines.last_mut() {
                        *count += 1;
                    } else {
                        self.lines.push(Entry::Tools { first: i, count: 1 });
                    }
                    if top.is_some_and(|(row, ..)| row == i) {
                        *reading = Some(self.lines.len() - 1);
                    }
                    continue;
                }
                let height = row.lines(width, expanded).len();
                if let Some((row, offset, old)) = top
                    && row == i
                {
                    *reading = Some(self.lines.len() + (offset * height + old / 2) / old);
                }
                if let Some((row, offset, old)) = archived
                    && row == i
                {
                    self.published = self.lines.len() + (offset * height).div_ceil(old);
                }
                self.lines.extend((0..height).map(|j| Entry::Text(i, j)));
            }
        }
        self.lines.len()
    }

    pub fn line(&self, rows: &mut [Row], index: usize) -> Line<'static> {
        match self.lines[index] {
            Entry::Text(i, j) => rows[i].lines(self.width, self.expanded)[j].clone(),
            Entry::Tools { first, count } => Row::tool_summary(&rows[first..first + count]),
        }
    }

    pub fn resize(&mut self, area: Rect) {
        if self.pane == area {
            return;
        }
        // Reducing either dimension can reflow pane chrome into scrollback.
        // Only a fresh pane owned by this process can replace its history.
        if area.width < self.pane.width || area.height < self.pane.height {
            self.clear_history = self.dedicated;
            self.published = 0;
        } else {
            // tmux pulls rows back out of history as the pane grows taller.
            self.published = self
                .published
                .saturating_sub((area.height - self.pane.height) as usize);
        }
        self.pane = area;
    }

    pub fn archive(&mut self, rows: &mut [Row], end: usize, left: u16, theme: &str) {
        // A shared shell's history cannot be cleared when tools are folded again.
        if !self.tmux || (self.expanded && !self.dedicated) {
            return;
        }
        // Only publish lines that leave the normal follow viewport. Scrolling
        // back, opening a popup or typing a multi-line draft must not replay them.
        if self.published >= end {
            return;
        }
        let rect = Rect::new(left, 0, self.width as u16, 1);
        let blank = Buffer::empty(rect);
        let mut row = blank.clone();
        for index in self.published..end {
            row.reset();
            self.line(rows, index).render(rect, &mut row);
            crate::render::apply_theme(&mut row, theme);
            self.history.extend_from_slice(b"\x1b[1;1H\x1b[2K");
            CrosstermBackend::new(&mut self.history)
                .draw(blank.diff(&row).into_iter())
                .expect("writing to a Vec");
            self.history.extend_from_slice(b"\x1b[2;1H\n");
        }
        self.published = end;
    }

    pub fn flush(&mut self, screen: &Buffer) -> io::Result<()> {
        if std::mem::take(&mut self.clear_history) {
            io::stdout().write_all(b"\x1b[3J")?;
            io::stdout().flush()?;
        }
        if self.history.is_empty() {
            return Ok(());
        }
        // tmux saves lines scrolled off a region starting at row 1. Limit
        // damage to two rows, then restore those cells and the editor cursor.
        let rect = Rect::new(0, 0, screen.area.width, 2);
        let blank = Buffer::empty(rect);
        let mut top = blank.clone();
        top.content
            .clone_from_slice(&screen.content[..blank.content.len()]);
        let mut bytes = Vec::with_capacity(self.history.len() + 512);
        bytes.extend_from_slice(b"\x1b7\x1b[0m\x1b[1;2r");
        bytes.extend_from_slice(&self.history);
        bytes.extend_from_slice(b"\x1b[r\x1b[H\x1b[2K\x1b[2;1H\x1b[2K");
        CrosstermBackend::new(&mut bytes).draw(blank.diff(&top).into_iter())?;
        bytes.extend_from_slice(b"\x1b8");
        io::stdout().lock().write_all(&bytes)?;
        io::stdout().flush()?;
        self.history.clear();
        Ok(())
    }
}
