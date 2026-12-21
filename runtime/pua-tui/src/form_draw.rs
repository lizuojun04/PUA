use crate::{
    form::{Field, Form},
    render::editor,
    sessions::clip,
    state::string,
};
use ratatui::{
    prelude::*,
    widgets::{Block, BorderType},
};
use serde_json::Value;
use unicode_width::UnicodeWidthStr;

fn options(field: &Field, value: &Value, width: u16, accent: Color) -> Line<'static> {
    let mut row = Line::from("│ ".dark_gray());
    let mut active = String::new();
    for opt in &field.choices {
        let label = string(&opt["label"]);
        if opt["value"] == *value {
            active = label.clone();
            row.push_span(format!("[{label}] ").fg(accent).bold());
        } else {
            row.push_span(format!(" {label}  ").dark_gray());
        }
    }
    if row.width() > width as usize {
        Line::from(format!(
            "│ ‹ {} ›",
            clip(active, width.saturating_sub(6), false)
        ))
        .fg(accent)
    } else {
        row
    }
}

impl Form {
    pub fn draw(&mut self, f: &mut Frame, title: String, accent: Color) {
        let a = f.area();
        f.render_widget(
            Block::bordered()
                .border_type(BorderType::Rounded)
                .title(format!(" {} ", clip(title, a.width - 4, false)))
                .border_style(accent),
            a,
        );
        let area = a.inner(Margin::new(2, 1));
        let row = |y| Rect::new(area.x, y, area.width, 1);
        let tip = if self.pending {
            "Working…"
        } else if area.width < 88 {
            if self.edit.is_some() {
                "Tab next  Esc finish  Ctrl+S save"
            } else {
                "Tab move  Enter edit  Ctrl+S save  Esc back"
            }
        } else if self.edit.is_some() {
            "Tab / Shift+Tab next / previous   Enter accept   Esc finish editing   Ctrl+S save"
        } else {
            "Tab / Shift+Tab move   Enter edit / apply   h/l or ←/→ change   Ctrl+S save   Esc back"
        };
        let field = &self.fields[self.index];
        let hint = if field.complete {
            "Ctrl+F complete path   "
        } else if field.multiline {
            "Ctrl+J newline   "
        } else {
            ""
        };
        let status = if !self.error.is_empty() {
            self.error.as_str().red()
        } else {
            self.message.as_str().fg(accent)
        };
        let footer = area.bottom() - 1;
        f.render_widget(format!("{hint}{tip}").dark_gray(), row(footer));
        let mut bottom = footer;
        if !status.content.is_empty() {
            bottom -= 1;
            f.render_widget(status, row(bottom));
        }
        let labels = self
            .fields
            .iter()
            .filter(|r| r.kind != "section")
            .map(|r| {
                r.label.width()
                    + if matches!(r.kind.as_str(), "button" | "toggle") {
                        4
                    } else {
                        0
                    }
            })
            .max()
            .unwrap_or_default() as u16;
        let column = (labels + 3).min((area.width * 2 / 3).max(area.width.saturating_sub(44)));
        let available = area.width - column;
        let visible = (bottom - area.y) as usize;
        let extra = self.edit.as_ref().map_or(0, |e| {
            let (lines, _, _) = e.layout((available - 3) as usize, field.secret);
            (lines.len() - 1).min(visible.saturating_sub(1).min(4))
        });
        let height = visible - extra;
        // Keep scrolling and hit testing in terminal rows, including section
        // dividers, breathing room and a wrapped editor.
        let roomy = a.height >= 40 || a.height as usize >= self.fields.len() * 2 + 3;
        let mut offsets = vec![0usize];
        for field in &self.fields {
            let lines = if field.kind == "section" {
                3
            } else if roomy {
                2
            } else {
                1
            };
            offsets.push(offsets.last().unwrap() + lines);
        }
        let total = offsets[self.fields.len()] - usize::from(roomy);
        self.first = self.first.min(self.index);
        while offsets[self.index] - offsets[self.first] >= height {
            self.first += 1;
        }
        while self.first > 0
            && (total - offsets[self.first - 1] <= height
                || (self.first == self.index
                    && self.fields[self.first - 1].kind == "section"
                    && height >= 4))
        {
            self.first -= 1;
        }
        self.hits.clear();
        for (i, field) in self.fields.iter().enumerate().skip(self.first) {
            let focused = self.index == i;
            let active = focused && !self.pending;
            let count = if focused { extra as u16 + 1 } else { 1 };
            let y = area.y
                + (offsets[i] - offsets[self.first] + if i > self.index { extra } else { 0 })
                    as u16;
            if y >= bottom {
                break;
            }
            let line = row(y);
            if field.kind == "section" {
                if y + 1 >= bottom {
                    break;
                }
                f.render_widget("─".repeat(area.width as usize).dark_gray(), line);
                f.render_widget(
                    clip(field.label.clone(), area.width, false)
                        .fg(accent)
                        .bold(),
                    row(y + 1),
                );
                continue;
            }
            self.hits.push((
                Rect {
                    height: count,
                    ..line
                },
                i,
            ));
            let value = &self.values[&field.name];
            let style = if focused {
                Style::default().fg(accent).bold()
            } else {
                Style::default()
            };
            let mark = if focused { "› " } else { "  " };
            let label = match field.kind.as_str() {
                "button" => format!("[ {} ]", field.label),
                "toggle" => format!(
                    "[{}] {}",
                    if value == true { "✓" } else { " " },
                    field.label
                ),
                _ => field.label.clone(),
            };
            let label = clip(label, column - 3, false);
            f.render_widget(Span::styled(format!("{mark}{label}"), style), line);
            let cell = Rect::new(line.x + column, line.y, available, count);
            match field.kind.as_str() {
                "choice" => f.render_widget(options(field, value, available, accent), cell),
                "" => {
                    if focused && let Some(edit) = &self.edit {
                        editor(f, cell, edit, field.secret, "│ ", accent, active);
                    } else {
                        let text = if field.secret && value.as_str().is_some_and(|s| !s.is_empty())
                        {
                            "••••••••".to_string()
                        } else {
                            string(value)
                        };
                        let preview = if text.is_empty() {
                            field.placeholder.clone().dark_gray()
                        } else {
                            clip(text, available - 2, false).into()
                        };
                        f.render_widget(Line::from(vec!["│ ".dark_gray(), preview]), cell);
                    }
                }
                _ => {}
            }
            let gap = roomy
                && self
                    .fields
                    .get(i + 1)
                    .is_some_and(|next| next.kind != "section");
            for row in y..(y + count + u16::from(gap)).min(bottom) {
                f.render_widget("│".dark_gray(), Rect::new(cell.x, row, 1, 1));
            }
        }
        if total > height {
            let pos = format!(" {} / {} ", self.index + 1, self.fields.len());
            f.render_widget(
                Line::from(pos).right_aligned().fg(accent),
                row(a.bottom() - 1),
            );
        }
    }
}
