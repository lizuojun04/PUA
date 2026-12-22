use crate::rich::Row;
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

// Older tmux grids count e.g. ⚠ + VS16 as one cell, while the outer
// terminal may draw it as two. Keep the reserved width in both grids.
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

#[derive(Default)]
pub struct Transcript {
    width: usize,
    expanded: bool,
    working: bool,
    lines: Vec<Entry>,
    prompts: Vec<usize>,
    pub tmux: bool,
}

impl Transcript {
    pub fn reset(&mut self) {
        self.lines.clear();
        self.width = 0;
        self.prompts.clear();
    }

    pub fn prompt(&self, top: usize, next: bool) -> Option<usize> {
        let i = self
            .prompts
            .partition_point(|&row| row < top || (next && row == top));
        self.prompts
            .get(if next { i } else { i.checked_sub(1)? })
            .copied()
    }

    // Resolve the viewport to a transcript row, independent of wrapping and tools.
    pub fn prompt_row(&self, top: usize) -> Option<usize> {
        let end = self.prompts.partition_point(|&line| line <= top);
        let line = *self.prompts[..end].last()?;
        match self.lines[line] {
            Entry::Text(row, _) => Some(row),
            _ => None,
        }
    }

    pub fn invalidate(&mut self) {
        self.width = 0;
    }

    // Preserve the message and position within it when a sidebar changes the
    // wrap width. An absolute line number can point to a much earlier turn.
    fn anchor(&self, index: usize) -> Option<(usize, usize, usize)> {
        let (row, offset) = match *self.lines.get(index)? {
            Entry::Text(row, offset) => (row, offset),
            Entry::Tools { first, .. } => return Some((first, 0, 2)),
            Entry::ToolGap(last) => return Some((last, 1, 2)),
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
        working: bool,
        reading: &mut Option<usize>,
    ) -> usize {
        if self.width != width || self.expanded != expanded || self.working != working {
            self.working = working;
            let top = reading.and_then(|i| self.anchor(i));
            let on_gap =
                reading.is_some_and(|i| matches!(self.lines.get(i), Some(Entry::ToolGap(_))));
            self.width = width;
            self.expanded = expanded;
            self.lines.clear();
            self.prompts.clear();
            let mut i = 0;
            while i < rows.len() {
                if !expanded && rows[i].kind == "tool" {
                    let first = i;
                    let mut running = false;
                    while i < rows.len() && rows[i].kind == "tool" {
                        running |= !rows[i].done;
                        i += 1;
                    }
                    // Keep the tail open between results until the reply resumes.
                    let live = working && (running || i == rows.len());
                    if live {
                        for (j, tool) in rows[first..i].iter_mut().enumerate() {
                            let height = tool.height(width, false);
                            if let Some((row, offset, _)) = top
                                && row == first + j
                                && !on_gap
                            {
                                *reading = Some(self.lines.len() + offset.min(height - 1));
                            }
                            self.lines
                                .extend((0..height).map(|k| Entry::Text(first + j, k)));
                        }
                    } else {
                        if let Some((row, ..)) = top
                            && (first..i).contains(&row)
                        {
                            *reading = Some(self.lines.len() + usize::from(on_gap));
                        }
                        self.lines.push(Entry::Tools {
                            first,
                            count: i - first,
                        });
                    }
                    if on_gap && top.is_some_and(|(row, ..)| row == i - 1) {
                        *reading = Some(self.lines.len());
                    }
                    self.lines.push(Entry::ToolGap(i - 1));
                    continue;
                }
                let row = &mut rows[i];
                let height = row.height(width, expanded);
                if let Some((row, offset, old)) = top
                    && row == i
                {
                    *reading = Some(self.lines.len() + (offset * height + old / 2) / old);
                }
                if row.kind == "user" {
                    self.prompts.push(self.lines.len());
                }
                self.lines.extend((0..height).map(|j| Entry::Text(i, j)));
                i += 1;
            }
        }
        self.lines.len()
    }

    pub fn line(&self, rows: &mut [Row], index: usize) -> Line<'static> {
        match self.lines[index] {
            Entry::Text(i, j) => rows[i].transcript_line(self.width, self.expanded, j),
            Entry::Tools { first, count } => Row::tool_summary(&rows[first..first + count]),
            Entry::ToolGap(_) => Line::default(),
        }
    }
}
