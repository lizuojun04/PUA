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
    Call(usize),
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
            Entry::Call(i) => return Some((i, 0, 1)),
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
            let mut entries = rows.iter_mut().enumerate().peekable();
            while let Some((i, row)) = entries.next() {
                if !expanded && row.kind == "tool" {
                    let mut count = 1;
                    let mut running = !row.done;
                    while let Some((_, tool)) = entries.next_if(|(_, row)| row.kind == "tool") {
                        running |= !tool.done;
                        count += 1;
                    }
                    // Consecutive calls can arrive one at a time. Keep the tail
                    // open between results until the agent resumes its reply.
                    let live = working && (running || entries.peek().is_none());
                    if let Some((row, ..)) = top
                        && (i..i + count).contains(&row)
                    {
                        *reading = Some(
                            self.lines.len() + if live { row - i } else { 0 } + usize::from(on_gap),
                        );
                    }
                    if live {
                        self.lines.extend((i..i + count).map(Entry::Call));
                    } else {
                        self.lines.push(Entry::Tools { first: i, count });
                    }
                    self.lines.push(Entry::ToolGap(i + count - 1));
                    continue;
                }
                let height = row.lines(width, expanded).len();
                if let Some((row, offset, old)) = top
                    && row == i
                {
                    *reading = Some(self.lines.len() + (offset * height + old / 2) / old);
                }
                if row.kind == "user" {
                    self.prompts.push(self.lines.len());
                }
                self.lines.extend((0..height).map(|j| Entry::Text(i, j)));
            }
        }
        self.lines.len()
    }

    pub fn line(&self, rows: &mut [Row], index: usize) -> Line<'static> {
        match self.lines[index] {
            Entry::Text(i, j) => rows[i].lines(self.width, self.expanded)[j].clone(),
            Entry::Call(i) => rows[i].tool_line(),
            Entry::Tools { first, count } => Row::tool_summary(&rows[first..first + count]),
            Entry::ToolGap(_) => Line::default(),
        }
    }
}
