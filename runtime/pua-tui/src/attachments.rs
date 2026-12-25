use crate::editor::Edit;
use crate::previews::Preview;
use ratatui::prelude::*;
use std::ops::Range;
use std::rc::Rc;

fn label(number: u64) -> String {
    format!("[Image #{number}]")
}

pub fn marker(text: String) -> Span<'static> {
    text.cyan().bold()
}

#[derive(Clone)]
pub struct ImageMark {
    pub id: i64,
    pub start: usize,
    pub label: String,
    pub preview: Rc<Preview>,
}

impl ImageMark {
    pub fn end(&self) -> usize {
        self.start + self.label.len()
    }
}

impl Edit {
    pub fn attach(&mut self, id: i64, number: u64, data: &str) {
        let label = label(number);
        let mark = ImageMark {
            id,
            start: self.pos,
            preview: Rc::new(Preview::new(data)),
            label,
        };
        self.insert(&mark.label);
        let index = self.images.partition_point(|m| m.start < mark.start);
        self.images.insert(index, mark);
    }

    pub fn mark_missing(&mut self, id: i64) {
        let Some(i) = self.images.iter().position(|m| m.id == id) else {
            return;
        };
        let mark = &mut self.images[i];
        let end = mark.end();
        mark.label = "[Image not found]".into();
        self.text.replace_range(mark.start..end, &mark.label);
        let delta = mark.end() as isize - end as isize;
        if self.pos >= end {
            self.pos = self.pos.saturating_add_signed(delta);
        }
        for next in &mut self.images[i + 1..] {
            next.start = next.start.saturating_add_signed(delta);
        }
    }

    pub fn image_ids(&self) -> Vec<i64> {
        self.images.iter().map(|m| m.id).collect()
    }

    pub fn image_offsets(&self) -> Vec<usize> {
        let mut removed = 0;
        self.images
            .iter()
            .map(|m| {
                let offset = m.start - removed;
                removed += m.label.len();
                offset
            })
            .collect()
    }

    pub fn prompt(&self) -> String {
        let mut text = self.text.clone();
        for m in self.images.iter().rev() {
            text.replace_range(m.start..m.end(), "");
        }
        text
    }

    pub fn prepend(&mut self, mut earlier: Edit) {
        let tail = std::mem::take(self);
        earlier.pos = earlier.text.len();
        let offset = earlier.pos;
        earlier.insert(&tail.text);
        for mut m in tail.images {
            m.start += offset;
            earlier.images.push(m);
        }
        *self = earlier;
    }

    pub fn replace_external(&mut self, text: String) {
        let mut images = std::mem::take(&mut self.images);
        images.retain_mut(|m| {
            if let Some(i) = text.find(&m.label) {
                m.start = i;
                true
            } else {
                false
            }
        });
        images.sort_by_key(|m| m.start);
        self.images = images;
        self.pos = text.len();
        self.text = text;
    }

    pub fn erase(&mut self, mut range: Range<usize>) {
        for m in &self.images {
            if m.start < range.end && range.start < m.end() {
                range.start = m.start.min(range.start);
                range.end = m.end().max(range.end);
            }
        }
        self.images.retain_mut(|m| {
            if m.start >= range.end {
                m.start -= range.len();
                true
            } else {
                m.end() <= range.start
            }
        });
        self.pos -= self.pos.min(range.end).saturating_sub(range.start);
        self.text.drain(range);
    }

    pub fn styled(&self, start: usize, text: String) -> Line<'static> {
        if self.images.is_empty() {
            return Line::from(text);
        }
        let mut line = Line::default();
        let mut offset = 0;
        for m in &self.images {
            if m.end() <= start || m.start >= start + text.len() {
                continue;
            }
            let left = m.start.saturating_sub(start);
            let right = (m.end() - start).min(text.len());
            if left > offset {
                line.push_span(text[offset..left].to_owned());
            }
            let span = text[left..right].to_owned();
            line.push_span(if m.label == "[Image not found]" {
                span.fg(crate::palette::CORAL)
            } else {
                marker(span)
            });
            offset = right;
        }
        if offset < text.len() {
            line.push_span(text[offset..].to_owned());
        }
        line
    }
}

pub fn user_lines(text: &str, marks: &[(usize, u64)], missing: &[usize]) -> crate::rich::Lines {
    let mut lines = Vec::new();
    let mut start = 0;
    let mut line = Line::default();
    let mut append = |line: &mut Line<'static>, fragment: &str| {
        for (i, part) in fragment.split('\n').enumerate() {
            if i > 0 {
                lines.push(std::mem::take(line));
            }
            if !part.is_empty() {
                line.push_span(crate::rich::clean(part));
            }
        }
    };
    for (i, &(offset, number)) in marks.iter().enumerate() {
        let end = if offset >= start && text.is_char_boundary(offset) {
            offset
        } else {
            text.len()
        };
        append(&mut line, &text[start..end]);
        if missing.contains(&i) {
            line.push_span("[Image not found]".fg(crate::palette::CORAL));
        } else {
            line.push_span(marker(label(number)));
        }
        start = end;
    }
    append(&mut line, &text[start..]);
    lines.push(line);
    lines
}
