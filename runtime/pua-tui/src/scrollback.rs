use crate::rich::Row;
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

pub fn align_emoji(buffer: &mut Buffer) {
    for cell in &mut buffer.content {
        let glyph = cell.symbol();
        if let Some(base) = glyph.strip_suffix('\u{fe0f}')
            && base.width() == 1
            && glyph.width() == 2
        {
            cell.set_symbol(&format!("{base} "));
        }
    }
}

enum Entry {
    Text(usize, usize),
    Tools { first: usize, count: usize },
    ToolGap(usize),
}

struct Block {
    id: (usize, usize),
    source: std::sync::Arc<str>,
    start: usize,
    end: usize,
}

impl Block {
    fn contains(&self, top: usize) -> bool {
        (self.start..self.end).contains(&top)
    }
}

pub struct Media {
    pub row: usize,
    pub slot: usize,
    pub start: usize,
    pub end: usize,
}

#[derive(Default)]
pub struct Transcript {
    width: usize,
    dirty: Option<usize>,
    pub renderer: pt_markdown::Renderer,
    prepended: usize,
    pin: Option<(usize, pt_markdown::Anchor)>,
    cwd: String,
    expanded: bool,
    working: bool,
    lines: Vec<Entry>,
    prompts: Vec<usize>,
    blocks: Vec<Block>,
    pub media: Vec<Media>,
    selected: Option<usize>,
    pub tmux: bool,
}

impl Transcript {
    pub fn reset(&mut self) {
        self.lines.clear();
        self.prepended = 0;
        self.dirty = None;
        self.pin = None;
        self.width = 0;
        self.prompts.clear();
        self.blocks.clear();
        self.media.clear();
        self.clear_block();
    }

    pub fn has_blocks(&self) -> bool {
        !self.blocks.is_empty()
    }

    pub fn clear_block(&mut self) {
        self.selected = None;
    }

    pub fn step_block(&mut self, top: usize, next: bool) -> Option<usize> {
        let index = match (self.selected, next) {
            (Some(i), true) => i + 1,
            (Some(i), false) => i.checked_sub(1)?,
            (None, true) => self.blocks.partition_point(|b| b.end <= top),
            (None, false) => self
                .blocks
                .partition_point(|b| b.start <= top)
                .checked_sub(1)?,
        };
        let start = self.blocks.get(index)?.start;
        self.selected = Some(index);
        Some(start)
    }

    pub fn follow_scroll(&mut self, top: usize) {
        self.selected = self.selected.filter(|&i| self.blocks[i].contains(top));
    }

    pub fn copy_target(&self, top: usize, page: usize) -> Result<&str, &'static str> {
        if let Some(i) = self.selected
            && self.blocks[i].contains(top)
        {
            return Ok(&self.blocks[i].source);
        }
        let end = self
            .prompt(top, true)
            .unwrap_or(self.lines.len())
            .min(top + page);
        let i = self.blocks.partition_point(|b| b.end <= top);
        if self.blocks.get(i).is_none_or(|b| b.start >= end) {
            return Err("No visible code block in this reply");
        }
        if self.blocks.get(i + 1).is_some_and(|b| b.start < end) {
            return Err("Select a code block with { or }");
        }
        Ok(&self.blocks[i].source)
    }

    pub fn block_status(&self) -> Option<(usize, usize)> {
        self.selected.map(|i| (i + 1, self.blocks.len()))
    }

    pub fn media_at(&self, top: usize, page: usize) -> Option<usize> {
        let next = self.prompt(top, true).unwrap_or(self.lines.len());
        let start = self
            .prompts
            .iter()
            .rev()
            .find(|&&p| p <= top)
            .copied()
            .unwrap_or(0);
        self.media
            .iter()
            .enumerate()
            .min_by_key(|(_, m)| {
                let visible = m.end > top && m.start < top + page;
                let in_reply = m.start >= start && m.start < next;
                let distance = m.start.saturating_sub(top) + (top + 1).saturating_sub(m.end);
                (!visible, !visible && !in_reply, distance)
            })
            .map(|(index, _)| index)
    }

    pub fn prompt(&self, top: usize, next: bool) -> Option<usize> {
        let i = self
            .prompts
            .partition_point(|&row| row < top || (next && row == top));
        self.prompts
            .get(if next { i } else { i.checked_sub(1)? })
            .copied()
    }

    pub fn prompt_row(&self, top: usize) -> Option<usize> {
        let end = self.prompts.partition_point(|&line| line <= top);
        let line = *self.prompts[..end].last()?;
        match self.lines[line] {
            Entry::Text(row, _) => Some(row),
            _ => None,
        }
    }

    pub fn row_start(&self, row: usize) -> Option<usize> {
        self.lines
            .iter()
            .rposition(|entry| matches!(entry, Entry::Text(i, 0) if *i == row))
    }

    pub fn prepend(&mut self, count: usize) {
        self.prepended += count;
        for item in &mut self.media {
            item.row += count;
        }
        self.invalidate();
    }

    pub fn invalidate(&mut self) {
        self.invalidate_from(0);
    }
    pub fn invalidate_from(&mut self, row: usize) {
        self.dirty = Some(self.dirty.map_or(row, |i| i.min(row)));
    }

    fn anchor(&self, index: usize) -> Option<(usize, usize, usize)> {
        let (row, offset) = match *self.lines.get(index)? {
            Entry::Text(row, offset) => (row, offset),
            Entry::Tools { first, .. } => return Some((first, 0, 2)),
            Entry::ToolGap(last) => return Some((last, 1, 2)),
        };
        let rest =
            self.lines[index..].partition_point(|line| matches!(line, Entry::Text(i,_) if *i==row));
        Some((row, offset, offset + rest))
    }

    pub fn layout(
        &mut self,
        rows: &mut [Row],
        cwd: &str,
        width: usize,
        expanded: bool,
        working: bool,
        reading: &mut Option<usize>,
    ) -> usize {
        if self.width == 0 {
            self.renderer = self.renderer.clone().with_preview_key("F1 m");
        }
        if self.cwd != cwd {
            self.cwd = cwd.to_owned();
            for row in rows.iter_mut().filter(|row| row.kind == "markdown") {
                row.invalidate_text();
            }
            self.invalidate();
        }
        let reflow = self.width != width || self.expanded != expanded;
        if self.dirty.is_some() || reflow || self.working != working {
            let mut i = self.dirty.take().unwrap_or(0);
            if reflow || self.working != working {
                i = 0;
            }
            // An append can change the fold boundary of the preceding activity.
            while i > 0 && rows[i - 1].is_activity() {
                i -= 1;
            }
            self.working = working;
            let added = std::mem::take(&mut self.prepended);
            let pin = self
                .pin
                .take()
                .filter(|(index, _)| *reading == Some(*index));
            let top = reading
                .and_then(|i| self.anchor(i))
                .map(|(row, offset, height)| (row + added, offset, height));
            let on_gap =
                reading.is_some_and(|i| matches!(self.lines.get(i), Some(Entry::ToolGap(_))));
            self.width = width;
            self.expanded = expanded;
            let keep = self.lines.partition_point(|entry| match entry {
                Entry::Text(row, _) | Entry::ToolGap(row) => *row < i,
                Entry::Tools { first, .. } => *first < i,
            });
            self.lines.truncate(keep);
            self.prompts
                .truncate(self.prompts.partition_point(|&line| line < keep));
            let focus = self.selected.take().map(|i| {
                let b = &self.blocks[i];
                (
                    (b.id.0 + added, b.id.1),
                    reading.unwrap_or(0).saturating_sub(b.start),
                )
            });
            self.blocks
                .truncate(self.blocks.partition_point(|b| b.id.0 < i));
            self.media
                .truncate(self.media.partition_point(|m| m.row < i));
            if let Some((id, _)) = focus
                && id.0 < i
            {
                self.selected = Some(self.blocks.partition_point(|b| b.id < id));
            }
            while i < rows.len() {
                if !expanded && rows[i].is_activity() {
                    let first = i;
                    let mut live = None;
                    let mut tail = first;
                    while i < rows.len() && rows[i].is_activity() {
                        rows[i].detail_requested = false;
                        if rows[i].kind == "thinking" {
                            tail = i + 1;
                        } else if !rows[i].done && live.is_none() {
                            live = Some(tail);
                        }
                        i += 1;
                    }
                    let fold_end = if working {
                        live.unwrap_or(if i == rows.len() { tail } else { i })
                    } else {
                        i
                    };
                    if fold_end > first {
                        if let Some((row, ..)) = top
                            && (first..fold_end).contains(&row)
                        {
                            *reading = Some(self.lines.len() + usize::from(on_gap));
                        }
                        self.lines.push(Entry::Tools {
                            first,
                            count: fold_end - first,
                        });
                    }
                    if fold_end < i {
                        for (j, tool) in rows[fold_end..i].iter_mut().enumerate() {
                            let height = tool.height(width, false);
                            if let Some((row, offset, _)) = top
                                && row == fold_end + j
                                && !on_gap
                            {
                                *reading = Some(self.lines.len() + offset.min(height - 1));
                            }
                            self.lines
                                .extend((0..height).map(|k| Entry::Text(fold_end + j, k)));
                        }
                    }
                    if on_gap && top.is_some_and(|(row, ..)| row == i - 1) {
                        *reading = Some(self.lines.len());
                    }
                    self.lines.push(Entry::ToolGap(i - 1));
                    continue;
                }
                let row = &mut rows[i];
                row.prepare(&self.renderer, width, cwd);
                let height = row.height(width, expanded);
                if let Some((active, offset, old)) = top
                    && active == i
                {
                    let anchor = if reflow {
                        (offset * height + old / 2) / old
                    } else if let (Some((_, pin)), Some(doc)) = (pin, &row.doc) {
                        row.prefix() + doc.locate(pin)
                    } else {
                        offset
                    };
                    *reading = Some(self.lines.len() + anchor.min(height.saturating_sub(1)));
                }
                if matches!(row.kind.as_str(), "user" | "goal") {
                    self.prompts.push(self.lines.len());
                }
                let base = self.lines.len() + row.prefix();
                for (slot, diagram) in row.diagrams().iter().enumerate() {
                    if let Some(lines) = diagram.lines_in_row() {
                        self.media.push(Media {
                            row: i,
                            slot,
                            start: base + lines.start,
                            end: base + lines.end,
                        });
                    }
                }
                for (n, snippet) in row.snippets().iter().enumerate() {
                    let start = base + snippet.lines.start;
                    let end = base + snippet.lines.end;
                    if let Some((id, offset)) = focus
                        && id == (i, n)
                    {
                        self.selected = Some(self.blocks.len());
                        *reading = Some((start + offset).min(end - 1));
                    }
                    self.blocks.push(Block {
                        id: (i, n),
                        source: snippet.source.clone(),
                        start,
                        end,
                    });
                }
                self.lines.extend((0..height).map(|j| Entry::Text(i, j)));
                i += 1;
            }
        }
        self.pin = reading.and_then(|index| {
            let Entry::Text(i, offset) = *self.lines.get(index)? else {
                return None;
            };
            let row = &rows[i];
            let doc = row.doc.as_ref()?;
            let relative = offset.checked_sub(row.prefix())?;
            (!doc.media().is_empty() && relative < doc.height())
                .then(|| (index, doc.anchor(relative)))
        });
        self.lines.len()
    }

    pub fn visible_rows(
        &self,
        start: usize,
        height: usize,
    ) -> impl Iterator<Item = (usize, isize)> + '_ {
        self.lines
            .iter()
            .skip(start)
            .take(height)
            .enumerate()
            .filter_map(|(i, entry)| match *entry {
                Entry::Text(row, offset) if i == 0 || offset == 0 => {
                    Some((row, i as isize - offset as isize))
                }
                _ => None,
            })
    }

    pub fn paint_line(&self, f: &mut Frame, area: Rect, rows: &mut [Row], index: usize) {
        if let Entry::Text(i, j) = self.lines[index]
            && let Some(line) = rows[i].content(j)
            && self
                .selected
                .is_none_or(|n| !self.blocks[n].contains(index))
        {
            f.render_widget(line, area);
        } else {
            f.render_widget(self.line(rows, index), area);
        }
    }
    pub fn line(&self, rows: &mut [Row], index: usize) -> Line<'static> {
        match self.lines[index] {
            Entry::Text(i, j) => {
                let mut line = rows[i].transcript_line(self.width, self.expanded, j);
                if let Some(n) = self.selected
                    && self.blocks[n].contains(index)
                {
                    let block = &self.blocks[n];
                    if index == block.start || index + 1 == block.end {
                        line.style.fg = Some(crate::palette::SKY);
                    } else {
                        for span in &mut line.spans {
                            if span.style.fg == Some(crate::palette::OVERLAY1) {
                                span.style.fg = Some(crate::palette::SKY);
                            }
                        }
                    }
                }
                line
            }
            Entry::Tools { first, count } => Row::tool_summary(&rows[first..first + count]),
            Entry::ToolGap(_) => Line::default(),
        }
    }
}
