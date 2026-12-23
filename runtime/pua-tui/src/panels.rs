use crate::{
    palette,
    sessions::clip,
    state::{State, string},
};
use Side::*;
use crossterm::event::{
    KeyCode::*, KeyEvent, KeyModifiers as M, MouseEvent, MouseEventKind as Mouse,
};
use ratatui::{
    prelude::*,
    widgets::{Block, Borders},
};
use serde_json::{Value, json};
use unicode_width::UnicodeWidthStr;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Side {
    Sessions,
    Details,
}

const DETAILS: &[&str] = &["status", "trajectory"];

#[derive(Default)]
pub struct Panels {
    pub focus: Option<Side>,
    left: Panel,
    right: Panel,
}

#[derive(Default)]
struct Panel {
    open: bool,
    area: Rect,
    selected: usize,
    first: usize,
    hits: Vec<Option<usize>>,
    page: usize,
}

impl Panels {
    fn panel(&mut self, side: Side) -> &mut Panel {
        match side {
            Sessions => &mut self.left,
            Details => &mut self.right,
        }
    }
    fn layout(&mut self, mut chat: Rect) -> Rect {
        let w = chat.width;
        self.left.area = Rect::default();
        self.right.area = Rect::default();
        if w < 68 {
            if let Some(side) = self.focus {
                self.panel(side).area = chat;
                return Rect::default();
            }
            return chat;
        }
        let both = w >= 102;
        if self.left.open && (both || self.focus != Some(Details)) {
            let width = (w / 4).clamp(if w >= 100 { 36 } else { 30 }, 52);
            self.left.area = Rect::new(0, 0, width, chat.height);
            chat.x += width;
            chat.width -= width;
        }
        if self.right.open && (both || self.left.area.is_empty()) {
            let width = (w / 4).clamp(30, 46);
            chat.width -= width;
            self.right.area = Rect::new(chat.right(), 0, width, chat.height);
        }
        chat
    }

    pub fn update_selection(&mut self, old: &[Value], new: &[Value]) {
        let index = self.left.selected;
        self.left.selected = old
            .get(index)
            .and_then(|old| {
                let v = &old["value"];
                new.iter().position(|row| {
                    let other = &row["value"];
                    let id = if v["session"].is_string() {
                        "session"
                    } else {
                        "key"
                    };
                    v["action"] == other["action"]
                        && v["agent"] == other["agent"]
                        && v[id] == other[id]
                })
            })
            .unwrap_or(index.min(new.len().saturating_sub(1)));
    }
}

impl State {
    pub fn toggle_panel(&mut self, side: Side) {
        let focused = self.panels.focus == Some(side);
        let panel = self.panels.panel(side);
        panel.open = !panel.open || (!focused && panel.area.is_empty());
        if panel.open {
            if side == Details {
                panel.selected = 0;
            }
            self.panels.focus = Some(side);
            if side == Sessions
                && let Some(index) = self.recent.iter().position(|row| {
                    self.is_current(row)
                        && (self.head["session"] != true || row["value"]["key"].is_string())
                })
            {
                self.panels.left.selected = index;
            }
        } else if self.panels.focus == Some(side) {
            self.panels.focus = None;
        }
        if side == Sessions && !self.head.is_null() {
            self.out
                .push(json!({"action":"refreshRecent","visible":self.panels.left.open}));
        }
    }

    fn is_current(&self, row: &Value) -> bool {
        let value = &row["value"];
        if value["action"] == "agent" {
            return self.head["agentId"] == value["agent"];
        }
        self.head["key"].is_string() && self.head["key"] == value["key"]
    }

    fn panel_len(&self, side: Side) -> usize {
        match side {
            Sessions => self.recent.len(),
            Details => DETAILS.len(),
        }
    }

    fn activate_panel(&mut self, side: Side, split: bool) {
        let i = self.panels.panel(side).selected;
        if i >= self.panel_len(side) {
            return;
        }
        match side {
            Sessions => {
                let item = &self.recent[i]["value"];
                if let Some(action) = item["action"].as_str() {
                    if action == "new" {
                        self.panels.focus = None;
                    }
                    if action == "agent" && self.is_current(&self.recent[i]) {
                        self.open_options(side);
                    } else {
                        self.out
                            .push(json!({"action":"quick","name":action,"arg":item["agent"]}));
                    }
                    return;
                }
                if !split {
                    self.panels.focus = None;
                }
                if split || !self.is_current(&self.recent[i]) {
                    self.open_recent(i, split);
                }
            }
            Details => {
                self.out.push(json!({"action":"quick","name":DETAILS[i]}));
            }
        }
    }

    fn open_options(&mut self, side: Side) {
        if side == Sessions
            && let Some(row) = self.recent.get(self.panels.left.selected)
        {
            let value = &row["value"];
            if value["action"] == "host" {
                self.out.push(json!({"action":"quick","name":"hosts"}));
                return;
            }
            if value["action"] == "agent" {
                self.out
                    .push(json!({"action":"quick","name":"agents","arg":value["agent"]}));
                return;
            }
            if value["session"].is_string() {
                self.out
                    .push(json!({"action":"sessionOptions","value":value}));
                return;
            }
        }
        self.activate_panel(side, false);
    }

    fn move_panel(&mut self, side: Side, by: isize) {
        let count = self.panel_len(side);
        let panel = self.panels.panel(side);
        panel.selected = if count > 0 && by.abs() == 1 {
            (panel.selected as isize + by).rem_euclid(count as isize) as usize
        } else {
            panel
                .selected
                .saturating_add_signed(by)
                .min(count.saturating_sub(1))
        };
    }

    pub fn panel_key(&mut self, key: KeyEvent) -> bool {
        match key.code {
            F(2) => {
                self.toggle_panel(Sessions);
                return true;
            }
            F(3) => {
                self.toggle_panel(Details);
                return true;
            }
            BackTab | Tab if self.panels.left.open || self.panels.right.open => {
                let p = &mut self.panels;
                let backwards = key.code == BackTab || key.modifiers.contains(M::SHIFT);
                let cycle = [
                    p.left.open.then_some(Sessions),
                    None,
                    p.right.open.then_some(Details),
                ];
                let mut index = match p.focus {
                    Some(Sessions) => 0,
                    None => 1,
                    Some(Details) => 2,
                };
                loop {
                    index = (index + if backwards { 2 } else { 1 }) % 3;
                    if index == 1 || cycle[index].is_some() {
                        p.focus = cycle[index];
                        break;
                    }
                }
                return true;
            }
            _ => {}
        }
        let Some(side) = self.panels.focus else {
            return false;
        };
        let panel = self.panels.panel(side);
        let page = panel.page.max(1) as isize;
        if key.modifiers.contains(M::CONTROL) {
            match key.code {
                Char('n') => self.move_panel(side, 1),
                Char('p') => self.move_panel(side, -1),
                Char('o') if side == Sessions => self.activate_panel(side, true),
                Char('c') => self.panels.focus = None,
                Char('x') => {
                    self.panels.focus = None;
                    return false;
                }
                _ => return false,
            }
        } else {
            match key.code {
                Char('j') | Down => self.move_panel(side, 1),
                Char('k') | Up => self.move_panel(side, -1),
                Char('g') | Home => panel.selected = 0,
                Char('G') | End => self.move_panel(side, isize::MAX),
                PageDown => self.move_panel(side, page),
                PageUp => self.move_panel(side, -page),
                Char('l') | Right => self.open_options(side),
                Enter => self.activate_panel(side, false),
                Char('h' | 'i') | Left | Esc => self.panels.focus = None,
                Char('s') if side == Sessions => self.out.push(json!({"action":"sortSessions"})),
                Char('/') if side == Sessions => {
                    self.out.push(json!({"action":"quick","name":"resume"}))
                }
                _ => {}
            }
        }
        true
    }

    pub fn panel_mouse(&mut self, m: MouseEvent) -> bool {
        for side in [Sessions, Details] {
            let n = self.panel_len(side);
            let panel = self.panels.panel(side);
            if !panel.area.contains((m.column, m.row).into()) {
                continue;
            }
            let y = m.row - panel.area.y;
            match m.kind {
                Mouse::ScrollUp => self.move_panel(side, -1),
                Mouse::ScrollDown => self.move_panel(side, 1),
                Mouse::Down(_) if y == 0 && m.column + 4 >= panel.area.right() => {
                    self.toggle_panel(side)
                }
                Mouse::Down(_) if side == Details => {
                    if y == 2 {
                        panel.selected = usize::from(m.column >= panel.area.x + 10);
                    }
                    self.panels.focus = Some(side);
                }
                Mouse::Down(_) => {
                    let index = panel.hits.get(usize::from(y)).copied().flatten();
                    let options = m.column >= panel.area.x + panel.area.width / 2;
                    self.panels.focus = Some(side);
                    if let Some(i) = index.filter(|i| *i < n) {
                        self.panels.panel(side).selected = i;
                        if options
                            && side == Sessions
                            && matches!(
                                self.recent[i]["value"]["action"].as_str(),
                                Some("agent" | "host")
                            )
                        {
                            self.open_options(side);
                        } else {
                            self.activate_panel(side, false);
                        }
                    }
                }
                _ => {}
            }
            return true;
        }
        if matches!(m.kind, Mouse::Down(_)) {
            self.panels.focus = None;
        }
        false
    }
}

impl State {
    fn session_item(&self, i: usize, accent: Color) -> (String, String, bool, Option<Color>) {
        let item = &self.recent[i];
        let current = self.is_current(item);
        if let Some(action) = item["value"]["action"].as_str() {
            let (prefix, color) = match action {
                "agent" if current => (" ", Some(accent)),
                "agent" => (" ", Some(palette::TEAL)),
                "host" => (" ", Some(palette::SAPPHIRE)),
                "hive" => (" ", Some(palette::MINT)),
                "menu" => (" ", Some(palette::SKY)),
                "workspace" => (" ", Some(palette::TEAL)),
                "new" => (" ", Some(palette::AQUA)),
                "resume" => (" ", Some(palette::SKY)),
                "archives" => (" ", Some(palette::SUBTEXT1)),
                _ => ("", None),
            };
            return (
                format!("{prefix}{}", string(&item["title"])),
                string(&item["detail"]),
                current,
                color,
            );
        }
        let status = if current {
            match self.head["status"].as_str() {
                Some("Working") => "running",
                Some("Waiting") => "waiting",
                Some("Closed") => "idle",
                _ => "active",
            }
        } else {
            item["status"].as_str().unwrap_or("idle")
        };
        let (title, color) = crate::sessions::title(item, status, self.resuming.as_ref());
        let path = string(&item["path"]);
        let folder = path.trim_end_matches('/').rsplit('/').next().unwrap_or("");
        let agent = string(&item["agent"]);
        let detail = if folder.is_empty() {
            agent
        } else {
            format!("{agent} · {folder}")
        };
        (title, detail, current, Some(color))
    }

    pub fn draw_panels(&mut self, f: &mut Frame, accent: Color) -> Rect {
        let chat = self.panels.layout(f.area());
        for side in [Sessions, Details] {
            let focused = self.panels.focus == Some(side);
            let n = self.panel_len(side);
            let controls = if side == Sessions {
                self.recent
                    .iter()
                    .take_while(|row| row["value"]["action"].is_string())
                    .count()
            } else {
                0
            };
            let cuts: Vec<_> = (1..controls)
                .filter(|&i| {
                    let action = &self.recent[i]["value"]["action"];
                    (action == "agent" && self.recent[i - 1]["value"]["action"] != "agent")
                        || action == "workspace"
                        || action == "resume"
                })
                .collect();
            let p = self.panels.panel(side);
            let a = p.area;
            if a.is_empty() {
                continue;
            }
            let border_color = if focused {
                palette::SAPPHIRE
            } else {
                Color::DarkGray
            };
            let (key, title, border, dx) = match side {
                Sessions => ("F2", " Agents · Sessions", Borders::RIGHT, 1),
                Details => ("F3", " Details", Borders::LEFT, 2),
            };
            f.render_widget(
                Block::new()
                    .borders(border)
                    .border_style(Style::new().fg(border_color)),
                a,
            );
            let row = |y| Rect::new(a.x + dx, y, a.width - 3, 1);
            let header = if focused {
                Line::from(vec![
                    key.fg(palette::SAPPHIRE).bold(),
                    title.fg(accent).bold(),
                ])
            } else {
                Line::from(vec![
                    key.fg(palette::SKY).bold(),
                    title.fg(palette::SUBTEXT1).bold(),
                ])
            };
            f.render_widget(header, row(0));
            f.render_widget(
                "×".fg(if focused { accent } else { Color::DarkGray }),
                Rect::new(a.right() - 3, 0, 1, 1),
            );
            f.render_widget(
                Line::from("─".repeat((a.width - 3) as usize)).dark_gray(),
                row(1),
            );
            let hint = if focused {
                if side == Sessions {
                    "Enter select  l options"
                } else {
                    "j/k move l open h back"
                }
            } else {
                "Tab focus"
            };
            f.render_widget(palette::hint_line(hint), row(a.height - 1));
            if side == Details {
                p.page = 1;
                let trajectory = p.selected == 1;
                self.details(
                    f,
                    Rect::new(a.x + dx, 2, a.width - 3, a.height - 3),
                    trajectory,
                    accent,
                );
                continue;
            }
            if n == 0 {
                p.hits.clear();
                f.render_widget("No sessions".gray(), row(2));
                continue;
            }
            let selected = p.selected.min(n - 1);
            p.selected = selected;
            let layout =
                super::panel_rows::layout(a.height, n, controls, &cuts, selected, &mut p.first);
            p.page = layout.page;
            p.hits = layout.hits;
            for y in layout.rules {
                f.render_widget("─".repeat(row(y).width.into()).dark_gray(), row(y));
            }
            for (i, y, step) in layout.items {
                let active = i == selected && focused;
                let (title, detail, current, status) = self.session_item(i, accent);
                let width = row(y).width - 2;
                let mut text = Line::from(vec![
                    if active {
                        "› ".fg(accent).bold()
                    } else {
                        "  ".into()
                    },
                    clip(title, width, false).into(),
                ]);
                if let Some(color) = status {
                    text = text.fg(if active && i < controls { accent } else { color });
                    if current && i >= controls {
                        text = text.bold().underlined();
                    } else if active || current {
                        text = text.bold();
                    }
                } else if active || current {
                    text = text.fg(accent).bold();
                }
                if step == 1
                    && i < controls
                    && !detail.is_empty()
                    && text.width() + 6 < width as usize
                {
                    let space = row(y).width - text.width() as u16 - 1;
                    let hint = if detail == "Official sign-in" && space < 16 {
                        "Sign-in".into()
                    } else {
                        clip(detail, space, false)
                    };
                    let padding = row(y).width as usize - text.width() - hint.width();
                    let hint_color = if hint.starts_with("↑ ") {
                        palette::MINT
                    } else if active {
                        palette::SUBTEXT1
                    } else {
                        Color::Gray
                    };
                    text.push_span((" ".repeat(padding) + &hint).fg(hint_color));
                } else if step == 2 && !detail.is_empty() {
                    let offset = 4;
                    let sub = clip(detail, row(y).width - offset as u16, false);
                    let sub_line = if let Some((ag, fld)) = sub.split_once(" · ") {
                        Line::from(vec![
                            " ".repeat(offset).into(),
                            ag.to_owned().fg(palette::TEAL),
                            " · ".dark_gray(),
                            fld.to_owned().fg(if current {
                                palette::AQUA
                            } else if active {
                                palette::SUBTEXT1
                            } else {
                                Color::Gray
                            }),
                        ])
                    } else {
                        Line::from(" ".repeat(offset) + &sub).gray()
                    };
                    f.render_widget(sub_line, row(y + 1));
                }
                f.render_widget(text, row(y));
                if active {
                    palette::select_row(
                        f,
                        Rect {
                            height: step.min(a.height.saturating_sub(y)),
                            ..row(y)
                        },
                    );
                }
            }
        }
        chat
    }
}
