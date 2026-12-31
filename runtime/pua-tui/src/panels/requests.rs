use super::{DETAILS, Panels, Side};
use crate::{palette, rich::clean, sessions::clip, state::State};
use pulldown_cmark::{Event, TagEnd};
use ratatui::prelude::*;
use serde_json::{Value, json};
use unicode_width::UnicodeWidthStr;

fn requests(head: &Value) -> &[Value] {
    head["requests"].as_array().map_or(&[], Vec::as_slice)
}

fn title(value: &Value) -> String {
    let raw = clean(value.as_str().unwrap_or_default());
    let mut text = String::new();
    for (event, _) in pt_render::markdown::Source::new(&raw).events() {
        match event {
            Event::Text(s) | Event::Code(s) | Event::DisplayMath(s) | Event::InlineMath(s) => {
                text.push_str(&s)
            }
            Event::SoftBreak
            | Event::HardBreak
            | Event::End(TagEnd::Paragraph | TagEnd::Heading(_) | TagEnd::Item) => text.push(' '),
            _ => {}
        }
    }
    let label = if text.trim().is_empty() { &raw } else { &text };
    label.split_whitespace().collect::<Vec<_>>().join(" ")
}

impl Panels {
    pub(crate) fn sync_requests(&mut self, old: &Value, new: &Value) {
        if old["id"] != new["id"] || old["requests"] != new["requests"] {
            self.request_titles = requests(new)
                .iter()
                .map(|item| title(&item["title"]))
                .collect();
            self.right.hits.clear();
            self.request_bar = Rect::default();
            if let Some(index) = self.right.selected.checked_sub(DETAILS.len()) {
                let next = requests(new);
                self.right.selected = if old["id"] != new["id"] || next.is_empty() {
                    0
                } else {
                    let id = &requests(old)[index]["id"];
                    DETAILS.len()
                        + next
                            .iter()
                            .position(|item| &item["id"] == id)
                            .unwrap_or(index.min(next.len() - 1))
                };
            }
        }
    }

    pub(crate) fn selected_request(&self) -> usize {
        if self.focus == Some(Side::Details) {
            self.right.selected.saturating_sub(DETAILS.len())
        } else {
            0
        }
    }
}

impl State {
    pub(super) fn draw_details_panel(
        &mut self,
        f: &mut Frame,
        mut area: Rect,
        trajectory: bool,
        accent: Color,
    ) {
        let items = requests(&self.head);
        if items.is_empty() {
            self.details(f, area, trajectory, accent);
            return;
        }
        let bottom = area.bottom();
        let width = area.width as usize;
        let heading = if area.height >= 5 { 2 } else { 0 };
        let reserved = items
            .len()
            .min((area.height - 2 - heading).min(area.height.div_ceil(2)) as usize);
        area.height -= heading + reserved as u16;
        let top = self.details(f, area, trajectory, accent);
        let row = |index| Rect::new(area.x, top + index, area.width, 1);
        if heading > 0 {
            f.render_widget(
                Line::from("─".repeat(width)).fg(palette::TABLE_RULE),
                row(0),
            );
            f.render_widget(
                Line::from(vec![
                    "Pending requests".fg(palette::SKY).bold(),
                    " · ".dark_gray(),
                    items.len().to_string().fg(palette::AQUA).bold(),
                ]),
                row(1),
            );
        }
        let panel = &mut self.panels.right;
        panel.hits.resize(row(heading).y as usize, None);
        panel.page = items.len().min((bottom - top - heading) as usize);
        let focus = panel.selected.saturating_sub(DETAILS.len());
        panel.first = panel
            .first
            .min(focus)
            .min(items.len().saturating_sub(panel.page))
            .max((focus + 1).saturating_sub(panel.page));
        for (i, item) in items.iter().enumerate().skip(panel.first).take(panel.page) {
            let selected =
                self.panels.focus == Some(Side::Details) && panel.selected == i + DETAILS.len();
            let (icon, label, color) = if item["approval"] == true {
                ("󰒃", "󰒃 Approval", palette::PEACH)
            } else {
                ("󰘥", "󰘥 Question", palette::SKY)
            };
            let label = if width < 24 { icon } else { label };
            let available = area.width.saturating_sub(label.width() as u16 + 3);
            let line = Line::from(vec![
                label.fg(color),
                " · ".dark_gray(),
                clip(self.panels.request_titles[i].clone(), available, false).fg(palette::SUBTEXT1),
            ]);
            let rect = row(heading + (i - panel.first) as u16);
            f.render_widget(line, rect);
            if selected {
                palette::select_row(f, rect);
            }
            panel.hits.push(Some(i + DETAILS.len()));
        }
    }

    pub(crate) fn requests(&self) -> &[Value] {
        requests(&self.head)
    }

    pub(crate) fn open_request(&mut self, index: usize) {
        let item = &self.requests()[index];
        self.out
            .push(json!({"action":"answer","draft":self.head["id"],"requestId":item["id"]}));
    }

    fn answer_key(&self) -> String {
        let Some(keys) = self.head["keys"].as_object() else {
            return "Ctrl+Y".into();
        };
        keys.iter()
            .find(|(_, value)| *value == "answer")
            .map(|(key, _)| {
                key.split('+')
                    .map(|s| {
                        if s == "ctrl" {
                            "Ctrl".into()
                        } else if s == "alt" {
                            "Alt".into()
                        } else {
                            s.to_uppercase()
                        }
                    })
                    .collect::<Vec<_>>()
                    .join("+")
            })
            .unwrap_or_else(|| "/pua:answer".into())
    }

    pub(crate) fn draw_requests(&self, f: &mut Frame, row: Rect) -> u16 {
        let bottom = row.y + 1;
        let n = self.requests().len();
        let approvals = self
            .requests()
            .iter()
            .filter(|item| item["approval"] == true)
            .count();
        let questions = n - approvals;
        let width = row.width as usize;
        let count = |n, label| format!("{n} {label}{}", if n == 1 { "" } else { "s" });
        let (icon, color) = if questions > 0 {
            ("󰘥", palette::SKY)
        } else {
            ("󰒃", palette::PEACH)
        };
        let key = self.answer_key();
        let hint = if width >= 44 {
            format!("{key} answer   F3 details ")
        } else if width >= 27 {
            format!("{key} answer ")
        } else {
            format!("{key} ")
        };
        let room = width.saturating_sub(hint.width() + 1);
        let mut summary = format!(" {icon}  {}", count(n, "pending request"));
        if summary.width() > room {
            summary = format!(" {icon} {n} pending");
        }
        if summary.width() > room {
            summary = format!("{icon} {n}");
        }
        let mut left = Line::from(summary.fg(color).bold());
        let mut kinds = Line::default();
        for (n, label, color) in [
            (questions, "question", palette::SUBTEXT1),
            (approvals, "approval", palette::PEACH),
        ] {
            if n > 0 {
                kinds.push_span(" · ".dark_gray());
                kinds.push_span(count(n, label).fg(color));
            }
        }
        if left.width() + kinds.width() <= room {
            left.spans.extend(kinds.spans);
        }
        f.render_widget(left, row);
        f.render_widget(palette::hint_line(&hint).right_aligned(), row);
        palette::select_row(f, row);
        if bottom > 3 {
            f.render_widget(
                Line::from("─".repeat(width)).fg(palette::TABLE_RULE),
                Rect {
                    y: row.y - 1,
                    ..row
                },
            );
            bottom - 2
        } else {
            bottom - 1
        }
    }
}

#[cfg(test)]
mod tests;
