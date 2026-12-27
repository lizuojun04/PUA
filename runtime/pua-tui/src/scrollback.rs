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

#[derive(Default)]
pub struct Transcript {
    width: usize,
    dirty: bool,
    cwd: String,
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

    pub fn prompt_row(&self, top: usize) -> Option<usize> {
        let end = self.prompts.partition_point(|&line| line <= top);
        let line = *self.prompts[..end].last()?;
        match self.lines[line] {
            Entry::Text(row, _) => Some(row),
            _ => None,
        }
    }

    pub fn invalidate(&mut self) {
        self.dirty = true;
    }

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
        cwd: &str,
        width: usize,
        expanded: bool,
        working: bool,
        reading: &mut Option<usize>,
    ) -> usize {
        if self.cwd != cwd {
            self.cwd = cwd.to_owned();
            self.invalidate();
            for row in &mut *rows {
                if row.kind == "assistant" {
                    row.invalidate_text();
                }
            }
        }
        let reflow = self.width != width || self.expanded != expanded;
        if self.dirty || reflow || self.working != working {
            self.dirty = false;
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
                            let height = tool.height(width, false, cwd);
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
                let height = row.height(width, expanded, cwd);
                if let Some((row, offset, old)) = top
                    && row == i
                {
                    // An append grows the tail without moving the line being read.
                    let anchor = if reflow {
                        (offset * height + old / 2) / old
                    } else {
                        offset
                    };
                    *reading = Some(self.lines.len() + anchor.min(height.saturating_sub(1)));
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

    pub fn line(&self, rows: &mut [Row], index: usize) -> Line<'static> {
        match self.lines[index] {
            Entry::Text(i, j) => rows[i].transcript_line(self.width, self.expanded, j, &self.cwd),
            Entry::Tools { first, count } => Row::tool_summary(&rows[first..first + count]),
            Entry::ToolGap(_) => Line::default(),
        }
    }
}
