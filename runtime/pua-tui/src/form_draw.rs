use crate::{
    form::{Field, Form},
    palette,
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
            row.push_span(format!(" {label}  ").gray());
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
                .title(Span::styled(
                    format!(" {} ", clip(title, a.width - 4, false)),
                    Style::new().fg(accent).bold(),
                ))
                .border_style(palette::SAPPHIRE),
            a,
        );
        let area = a.inner(Margin::new(2, 1));
        let row = |y| Rect::new(area.x, y, area.width, 1);
        let tip = if self.pending {
            "Working…"
        } else if self.fields[self.index].kind == "check" {
            "Arrows move  Space toggle  Ctrl+S save  Esc back"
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
            self.message.as_str().fg(palette::MINT)
        };
        let footer = area.bottom() - 1;
        f.render_widget(palette::hint_line(&format!("{hint}{tip}")), row(footer));
        let mut bottom = footer;
        if !status.content.is_empty() {
            bottom -= 1;
            f.render_widget(status, row(bottom));
        }
        let labels = self
            .fields
            .iter()
            .filter(|r| !matches!(r.kind.as_str(), "section" | "check"))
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
        let cap = if self.fields.iter().any(|f| f.kind == "check") {
            (area.width / 2).max(area.width.saturating_sub(46))
        } else {
            (area.width * 2 / 3).max(area.width.saturating_sub(44))
        };
        let column = (labels + 3).min(cap);
        let available = area.width - column;
        let visible = (bottom - area.y) as usize;
        let extra = self.edit.as_ref().map_or(0, |e| {
            let (lines, _, _) = e.layout((available - 3) as usize, field.secret);
            (lines.len() - 1).min(visible.saturating_sub(1).min(4))
        });
        let height = visible - extra;
        let roomy = a.height >= 40 || a.height as usize >= self.fields.len() * 2 + 3;
        let (cells, total) = crate::grid::layout(&self.fields, available.into(), roomy);
        self.cells = cells;
        let offset = |i: usize| self.cells[i].offset;
        self.first = self.first.min(self.index);
        while offset(self.index) - offset(self.first) >= height {
            self.first += 1;
        }
        while self.first > 0
            && (offset(self.first - 1) == offset(self.first)
                || total - offset(self.first - 1) <= height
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
                + (offset(i) - offset(self.first) + if i > self.index { extra } else { 0 }) as u16;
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
                        .fg(palette::SAPPHIRE)
                        .bold(),
                    row(y + 1),
                );
                continue;
            }
            let value = &self.values[&field.name];
            let style = if focused {
                Style::default().fg(accent).bold()
            } else {
                Style::default()
            };
            let mark = if focused { "› " } else { "  " };
            let cell = Rect::new(line.x + column, line.y, available, count);
            let gap = roomy
                && self.fields.get(i + 1).is_some_and(|next| {
                    next.kind != "section" && (field.kind != "check" || next.kind != "check")
                });
            for row in y..(y + count + u16::from(gap)).min(bottom) {
                f.render_widget("│".dark_gray(), Rect::new(cell.x, row, 1, 1));
            }
            let pos = self.cells[i];
            if pos.cols > 0 {
                let width = available / pos.cols as u16;
                let r = Rect::new(cell.x + width * pos.col as u16, y, width, 1);
                self.hits.push((r, i));
                let name = clip(field.label.clone(), width.saturating_sub(8), false);
                let check = if value == true {
                    "[✓]".fg(palette::MINT).bold()
                } else {
                    "[ ]".dark_gray()
                };
                f.render_widget(
                    Line::from(vec![
                        "│".dark_gray(),
                        Span::styled(format!("{mark}{name}"), style),
                    ]),
                    r,
                );
                f.render_widget(
                    Line::from(check).right_aligned(),
                    Rect {
                        width: width - 1,
                        ..r
                    },
                );
                if focused {
                    palette::select_row(f, r);
                }
                continue;
            }
            let row_rect = Rect {
                height: count,
                ..line
            };
            self.hits.push((row_rect, i));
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
            let label_style = if focused {
                style
            } else if field.kind == "button" {
                Style::default().fg(palette::SAPPHIRE).bold()
            } else if field.kind == "toggle" && value == true {
                Style::default().fg(palette::MINT)
            } else {
                Style::default().fg(palette::SUBTEXT1)
            };
            f.render_widget(Span::styled(format!("{mark}{label}"), label_style), line);
            match field.kind.as_str() {
                "choice" => f.render_widget(options(field, value, available, accent), cell),
                "" => {
                    if focused && let Some(edit) = &self.edit {
                        editor(f, cell, edit, field.secret, "│ ", accent, active);
                    } else {
                        let is_secret =
                            field.secret && value.as_str().is_some_and(|s| !s.is_empty());
                        let text = if is_secret {
                            "••••••••".to_string()
                        } else if !field.preview.is_empty() {
                            field.preview.clone()
                        } else {
                            string(value)
                        };
                        let preview = if text.is_empty() {
                            field.placeholder.clone().gray()
                        } else if is_secret {
                            clip(text, available - 2, false).fg(palette::AQUA)
                        } else if text.starts_with("http://")
                            || text.starts_with("https://")
                            || text.starts_with("socks5://")
                            || text.starts_with("socks5h://")
                            || text.starts_with("~/")
                            || text.starts_with('/')
                        {
                            clip(text, available - 2, false).fg(palette::TEAL)
                        } else {
                            clip(text, available - 2, false).into()
                        };
                        f.render_widget(Line::from(vec!["│ ".dark_gray(), preview]), cell);
                    }
                }
                _ => {}
            }
            if focused {
                palette::select_row(f, line);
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
