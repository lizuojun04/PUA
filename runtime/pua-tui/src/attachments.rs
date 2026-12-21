use crate::editor::Edit;
use crate::previews::Preview;
use ratatui::prelude::*;
use std::ops::Range;
use std::rc::Rc;

#[derive(Clone)]
pub struct ImageMark {
    pub id: u32,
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
    pub fn attach(&mut self, id: u32, number: u64, data: &str) {
        let label = format!("[Image #{number}]");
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

    pub fn image_ids(&self) -> Vec<u32> {
        self.images.iter().map(|m| m.id).collect()
    }

    // Only marked spans represent attachments. Typing or quoting "[Image #1]"
    // in a question must leave that text intact.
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
            line.push_span(text[left..right].to_owned().cyan().bold());
            offset = right;
        }
        if offset < text.len() {
            line.push_span(text[offset..].to_owned());
        }
        line
    }
}
