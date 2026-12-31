use crate::{palette, rich::Row};
use pt_reader::{Anchor, Decoration, Extent, Reader};
use ratatui::prelude::*;
use std::ops::Range;

struct Block {
    row: usize,
    bytes: Range<usize>,
    lines: Range<usize>,
}

#[derive(Default)]
pub struct Selection {
    blocks: Vec<Block>,
    reader: Reader,
    pub height: usize,
}

type Location = (usize, usize);

pub struct Bookmark {
    cursor: Location,
    origin: Option<Location>,
}

impl Selection {
    pub fn clear(&mut self) {
        self.reader.read();
    }

    pub fn active(&self) -> bool {
        self.reader.cursor().is_some()
    }

    pub fn visual(&self) -> bool {
        self.reader.origin().is_some()
    }

    pub fn count(&self) -> usize {
        self.reader.selected().len()
    }

    pub fn position(&self) -> Option<usize> {
        Some(self.blocks[self.reader.cursor()?].lines.start)
    }

    pub fn current(&self) -> Option<(usize, Range<usize>)> {
        let b = &self.blocks[self.reader.cursor()?];
        Some((b.row, b.lines.clone()))
    }

    // Reflow, history prepend and tool folds change line numbers. Byte
    // positions remain stable even if a streamed paragraph gains new lines.
    pub(super) fn rebuild(&mut self, row: usize, added: usize) -> Option<Bookmark> {
        let location = |i: usize| {
            let b = &self.blocks[i];
            (b.row + added, b.bytes.start)
        };
        let focus = self.reader.cursor().map(|i| Bookmark {
            cursor: location(i),
            origin: self.reader.origin().map(location),
        });
        self.blocks
            .truncate(self.blocks.partition_point(|b| b.row < row));
        focus
    }

    pub(super) fn push(&mut self, index: usize, row: &Row, base: usize, height: usize) {
        if let Some(doc) = &row.doc {
            let start = base + row.prefix();
            self.blocks.extend(doc.blocks().iter().map(|b| Block {
                row: index,
                bytes: b.bytes.clone(),
                lines: start + b.lines.start..start + b.lines.end,
            }));
        } else if height > 0 && matches!(row.kind.as_str(), "user" | "goal" | "text" | "markdown") {
            self.blocks.push(Block {
                row: index,
                bytes: 0..row.text.len(),
                lines: base..base + height.saturating_sub(1).max(1),
            });
        }
    }

    pub(super) fn finish(&mut self, height: usize, focus: Option<Bookmark>) {
        self.height = height;
        let Some(focus) = focus else { return };
        let find = |(row, offset)| {
            let i = self
                .blocks
                .partition_point(|b| b.row < row || b.row == row && b.bytes.end <= offset);
            self.blocks.get(i).filter(|b| b.row == row).map(|_| i)
        };
        let Some(cursor) = find(focus.cursor) else {
            return self.clear();
        };
        let origin = focus.origin.and_then(find);
        if self.reader.cursor() != Some(cursor) || self.reader.origin() != origin {
            self.reader.focus(origin.unwrap_or(cursor));
            if origin.is_some() {
                self.reader.start_visual();
                self.reader.select_to(cursor);
            }
        }
    }

    fn at(&self, line: usize) -> usize {
        self.blocks
            .partition_point(|b| b.lines.start <= line)
            .saturating_sub(1)
    }

    pub fn enter(&mut self, top: usize, page: usize, visual: bool) -> bool {
        if self.blocks.is_empty() {
            return false;
        }
        let middle = top + (self.height.saturating_sub(top).min(page) / 2);
        let mut i = self.at(if visual { top } else { middle });
        if i + 1 < self.blocks.len() && self.blocks[i].lines.end <= top {
            i += 1;
        }
        self.reader.focus(i);
        if visual {
            self.reader.start_visual();
        }
        true
    }

    pub fn after_copy(&mut self) {
        if self.visual() {
            self.reader.focus(self.reader.selected().start);
        }
    }

    pub fn toggle_visual(&mut self) {
        if self.visual() {
            self.reader.collapse()
        } else {
            self.reader.start_visual()
        }
    }

    pub fn step(&mut self, by: isize) {
        self.reader.step(by, self.blocks.len());
    }

    pub fn jump_to_line(&mut self, line: usize) {
        if self.active() {
            self.reader.jump(self.at(line));
        }
    }

    pub fn set_end(&mut self, last: bool) {
        self.reader
            .jump(if last { self.blocks.len() - 1 } else { 0 });
    }

    pub fn scroll(&mut self, top: usize, page: usize, delta: isize, center: bool) -> usize {
        let i = self.at(top);
        self.reader.top = Anchor {
            block: i,
            row: top.saturating_sub(self.blocks[i].lines.start),
        };
        let blocks = &self.blocks;
        let mut view = self.reader.viewport(blocks.len(), page.max(1), |i| {
            extent(blocks, i, self.height)
        });
        if center {
            view.center();
        } else if delta != 0 {
            view.scroll(delta);
        } else {
            view.fit();
        }
        let anchor = view.top();
        blocks[anchor.block].lines.start + anchor.row
    }

    pub fn paint(&self, f: &mut Frame, body: Rect, top: usize) {
        if !self.active() {
            return;
        }
        let height = body.height as usize;
        let color = Color::Rgb(0x55, 0xa9, 0x9e);
        let left = body.x - 2;
        for i in self.at(top)..self.blocks.len() {
            let block = &self.blocks[i];
            if block.lines.start >= top + height {
                break;
            }
            let y = block.lines.start as isize - top as isize;
            match self
                .reader
                .decoration(i, y, extent(&self.blocks, i, self.height), height)
            {
                Decoration::Dim(rows) => {
                    for row in rows {
                        palette::mute_row(
                            f.buffer_mut(),
                            Rect::new(body.x, body.y + row as u16, body.width, 1),
                        );
                    }
                }
                Decoration::Rail { node, stem } => {
                    if let Some((row, n)) = node {
                        f.buffer_mut()[(left, body.y + row as u16)]
                            .set_symbol(n.glyph())
                            .set_fg(color);
                    }
                    for row in stem {
                        f.buffer_mut()[(left, body.y + row as u16)]
                            .set_symbol("│")
                            .set_fg(color);
                    }
                }
                Decoration::None => {}
            }
        }
    }

    pub fn copy(&self, rows: &[Row]) -> String {
        let mut chosen = &self.blocks[self.reader.selected()];
        let mut result = String::new();
        while let Some(first) = chosen.first() {
            let n = chosen.partition_point(|b| b.row == first.row);
            let row = &rows[first.row];
            if !result.is_empty() {
                result.push_str("\n\n");
            }
            if let Some(doc) = &row.doc {
                if self.count() == 1
                    && !doc.snippets().is_empty()
                    && let Some(block) = doc.blocks().iter().find(|b| b.bytes == first.bytes)
                    && let Some(code) = doc.snippets().iter().find(|s| s.lines == block.lines)
                {
                    return code.source.to_string();
                }
                result.push_str(&doc.source()[first.bytes.start..chosen[n - 1].bytes.end]);
            } else {
                result.push_str(&row.text);
            }
            chosen = &chosen[n..];
        }
        result
    }
}

fn extent(blocks: &[Block], i: usize, height: usize) -> Extent {
    let b = &blocks[i];
    let end = blocks.get(i + 1).map_or(height, |next| next.lines.start);
    Extent {
        rows: b.lines.len(),
        gap: end - b.lines.end,
    }
}
