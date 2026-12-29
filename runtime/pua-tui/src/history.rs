use crate::{
    editor::Edit,
    palette,
    previews::Preview,
    state::{State, string},
};
use ratatui::{
    prelude::*,
    widgets::{Block, Borders},
};
use serde_json::{Map, Value, json};
use std::{
    collections::{HashMap, HashSet},
    rc::Rc,
};

const BAND: usize = 7;
fn columns(width: usize) -> usize {
    ((width.saturating_sub(4) + 1) / 23).max(1)
}
pub fn height(count: usize, width: usize) -> usize {
    if width < 10 {
        return 0;
    }
    count.div_ceil(columns(width)) * BAND
}

#[derive(Default)]
pub struct History {
    next_id: i64,
    serial: u64,
    pending: HashMap<String, u64>,
    visible: HashMap<String, Option<Rc<Preview>>>,
}

impl History {
    pub fn clear(&mut self) {
        self.visible.clear();
        self.pending.clear();
    }
}

impl State {
    pub fn recall_prompt(&mut self, older: bool) {
        let current = self.draft.recall.unwrap_or(self.rows.len());
        let user = |i: &usize| {
            let r = &self.rows[*i];
            r.kind == "user"
                && (r.source.is_empty() || r.source == "user")
                && (!r.text.is_empty() || !r.image_marks.is_empty())
        };
        let next = if older {
            let Some(i) = (0..current).rev().find(user) else {
                return;
            };
            Some(i)
        } else {
            (current + 1..self.rows.len()).find(user)
        };
        self.draft.recall = next;
        self.selected = None;
        let Some(i) = next else {
            self.draft.edit = Edit::default();
            return;
        };
        let row = &self.rows[i];
        let mut edit = Edit::new(row.text.clone());
        let mut extra = 0;
        for (n, &(offset, number)) in row.image_marks.iter().enumerate() {
            self.history.next_id -= 1;
            let attachment = self.history.next_id;
            edit.pos = if row.text.is_char_boundary(offset) {
                offset + extra
            } else {
                edit.text.len()
            };
            edit.attach(attachment, number, Preview::default());
            extra = edit.text.len() - row.text.len();
            self.out.push(json!({
                "action":"historyImage", "draft":self.head["id"], "attachment":attachment,
                "number":number, "imageId":row.image_refs.get(n)
            }));
        }
        edit.pos = edit.text.len();
        self.draft.edit = edit;
    }

    pub fn receive_history_image(&mut self, data: &Map<String, Value>) {
        let draft = &data["draft"];
        let payload = data.get("base64").and_then(Value::as_str).unwrap_or("");
        if let Some(id) = data.get("attachment").and_then(Value::as_i64) {
            let current = draft == &self.head["id"];
            let edit = if current {
                Some(&mut self.draft.edit)
            } else {
                self.drafts.get_mut(&string(draft)).map(|d| &mut d.edit)
            };
            if let Some(edit) = edit
                && let Some(mark) = edit.images.iter_mut().find(|m| m.id == id)
            {
                mark.preview = Rc::new(Preview::new(payload, self.visual.mode, self.visual.cell));
                if payload.is_empty() {
                    edit.mark_missing(id);
                }
                if current && payload.is_empty() {
                    self.notice = "Image unavailable. Remove it or paste it again.".into();
                }
            }
        } else if draft == &self.head["id"] {
            let id = data["imageId"].as_str().unwrap();
            let Some(request) = data.get("request").and_then(Value::as_u64) else {
                return;
            };
            if self.history.pending.get(id) != Some(&request) {
                return;
            }
            self.history.pending.remove(id);
            let preview = Rc::new(Preview::new(payload, self.visual.mode, self.visual.cell));
            if !payload.is_empty() {
                self.visual.cache.store_thumbnail(id, preview.clone());
            }
            if let Some(slot) = self.history.visible.get_mut(id) {
                *slot = Some(preview);
            }
            for row in &mut self.rows {
                if row.image_status(id, payload.is_empty()) {
                    self.transcript.invalidate();
                }
            }
        }
    }

    pub fn forget_thumbnail(&mut self, id: &str) {
        self.history.pending.remove(id);
        self.history.visible.remove(id);
    }

    pub fn draw_history_images(&mut self, f: &mut Frame, rect: Rect, start: usize) {
        let width = usize::from(rect.width);
        let cols = columns(width);
        let mut visible = HashSet::new();
        for (i, top) in self.transcript.visible_rows(start, rect.height.into()) {
            let row = &self.rows[i];
            if row.image_refs.is_empty() || width < 10 {
                continue;
            }
            let Some(offset) = row.thumbnail_offset(self.expanded) else {
                continue;
            };
            let mut left = rect.x + 2;
            let mut y = top + offset as isize;
            for (n, id) in row.image_refs.iter().enumerate() {
                if n > 0 && n % cols == 0 {
                    left = rect.x + 2;
                    y += BAND as isize;
                }
                if y >= rect.height as isize {
                    break;
                }
                if y + BAND as isize <= 0 {
                    continue;
                }
                visible.insert(id.as_str());
                let cached = self.visual.cache.thumbnail(id);
                let preview = self.history.visible.entry(id.clone()).or_insert_with(|| {
                    if cached.is_some() {return cached;}
                    if !self.history.pending.contains_key(id) {
                        self.history.serial += 1;
                        let request = self.history.serial;
                        self.history.pending.insert(id.clone(), request);
                        self.out.push(json!({"action":"historyImage","draft":self.head["id"],"imageId":id,"request":request}));
                    }
                    None
                });
                let max_w = (rect.width - 6).min(20);
                let max_h = BAND as u16 - 2;
                let ratio = preview.as_ref().map_or(2., |p| p.ratio());
                let w = ((max_h as f32 * ratio).round() as u16).clamp(1, max_w);
                let h = ((w as f32 / ratio).round() as u16).clamp(1, max_h);
                let top = y + (max_h - h) as isize;
                let screen = |line: isize| rect.y + line.clamp(0, rect.height as isize) as u16;
                let bottom = top + h as isize + 1;
                let mut borders = Borders::LEFT | Borders::RIGHT;
                if top >= 0 {
                    borders |= Borders::TOP;
                }
                if bottom < rect.height as isize {
                    borders |= Borders::BOTTOM;
                }
                let outer = Rect::new(left, screen(top), w + 2, screen(bottom + 1) - screen(top));
                let frame = Block::new()
                    .borders(borders)
                    .border_style(palette::SAPPHIRE);
                let inner = frame.inner(outer);
                f.render_widget(frame, outer);
                if !inner.is_empty() {
                    if let Some(p) = preview {
                        p.paint(f, inner, (-top - 1).max(0) as u16, h, &mut self.placements);
                    } else {
                        f.render_widget("…".fg(palette::OVERLAY1), inner);
                    }
                }
                left += w + 3;
            }
        }
        self.history
            .visible
            .retain(|key, _| visible.contains(key.as_str()));
    }
}
