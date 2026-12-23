use super::{Lines, clip, string};
use ratatui::prelude::*;
use serde_json::Value;
use unicode_width::UnicodeWidthStr;

pub(super) struct Board<'a> {
    pub devices: &'a [Value],
    pub room: &'a Value,
    pub accent: Color,
}

fn agents(device: &Value) -> &[Value] {
    device["agents"].as_array().unwrap()
}

fn heading(device: &Value, local: bool) -> String {
    format!(
        "{} {}",
        if local { "" } else { "" },
        string(&device["name"])
    )
}

fn empty(device: &Value) -> &'static str {
    if device["ssh"] == true {
        "SSH only · Link to Hive"
    } else {
        "No agents available"
    }
}

fn centered(label: &str, width: usize) -> String {
    let text = clip(label.to_owned(), width as u16, false);
    let gap = width - text.width();
    format!("{}{text}{}", " ".repeat(gap / 2), " ".repeat(gap - gap / 2))
}

fn append(target: &mut Line<'static>, mut part: Line<'static>, width: usize) {
    let pad = width.saturating_sub(part.width());
    target.spans.append(&mut part.spans);
    target.push_span(" ".repeat(pad));
}

fn status(room: &Value, agent: &Value, accent: Color) -> (&'static str, &'static str, Color) {
    let id = &agent["id"];
    let has = |key: &str| room[key].as_array().is_some_and(|ids| ids.contains(id));
    let lead = room["members"][0] == *id;
    if has("waiting") {
        (
            if lead { " " } else { "" },
            "Waiting",
            Color::LightYellow,
        )
    } else if has("working") {
        (if lead { " " } else { "" }, "Working", Color::LightGreen)
    } else if lead {
        ("", "Lead", accent)
    } else if has("members") {
        ("", "Member", Color::LightBlue)
    } else {
        ("", "Ready", Color::Gray)
    }
}

impl Board<'_> {
    fn badge(&self, a: &Value) -> (String, Color) {
        let (icon, _, color) = status(self.room, a, self.accent);
        (format!("{icon} {}", string(&a["label"])), color)
    }

    fn hex_row(&self, cells: &[(&Value, &Value)], size: usize, with_host: bool) -> Lines {
        let mut lines = vec![Line::default(); 5];
        for (i, &(device, a)) in cells.iter().enumerate() {
            if i > 0 {
                for line in &mut lines {
                    line.push_span(" ");
                }
            }
            let (name, color) = self.badge(a);
            let edge = if color == Color::Gray {
                Color::DarkGray
            } else {
                color
            };
            let bar = "─".repeat(size - 6);
            let space = " ".repeat(size - 4);
            lines[0].push_span(format!("  ╱{bar}╲  ").fg(edge));
            lines[1].push_span(format!(" ╱{space}╲ ").fg(edge));
            lines[2].push_span("⟨".fg(edge));
            lines[2].push_span(centered(&name, size - 2).fg(color).bold());
            lines[2].push_span("⟩".fg(edge));
            lines[3].push_span(" ╲".fg(edge));
            if with_host {
                let local = device == &self.devices[0];
                let host = heading(device, local);
                lines[3].push_span(centered(&host, size - 4).fg(if local {
                    Color::Rgb(150, 180, 250)
                } else {
                    Color::Rgb(200, 173, 255)
                }));
            } else {
                lines[3].push_span(space);
            }
            lines[3].push_span("╱ ".fg(edge));
            lines[4].push_span(format!("  ╲{bar}╱  ").fg(edge));
        }
        lines
    }

    pub fn honeycomb(&self, width: usize) -> Lines {
        let mut cells: Vec<_> = self
            .devices
            .iter()
            .flat_map(|d| agents(d).iter().map(move |a| (d, a)))
            .collect();
        let mut lines = Lines::new();
        let columns = ((width + 1) / 18).max(1);
        let size = 19.min((width + 1) / columns - 1);
        let mut widths = Vec::new();
        if !cells.is_empty() {
            let cols = columns.min((cells.len() - 1).isqrt() + 1);
            let rows = cells.len().div_ceil(cols);
            let extra = cells.len() % rows;
            let start = (rows - extra) / 2;
            for i in 0..rows {
                widths.push(cells.len() / rows + usize::from((start..start + extra).contains(&i)));
            }
        }
        if let Some(lead) = cells
            .iter()
            .position(|(_, a)| a["id"] == self.room["members"][0])
        {
            let mid = widths.len() / 2;
            let index = widths[..mid].iter().sum::<usize>() + widths[mid] / 2;
            let cell = cells.remove(lead);
            cells.insert(index, cell);
        }
        let mut at = 0;
        for n in widths {
            lines.extend(self.hex_row(&cells[at..at + n], size, true));
            at += n;
        }
        for d in self.devices.iter().filter(|d| agents(d).is_empty()) {
            lines.push(
                format!("{} · {}", string(&d["name"]), empty(d))
                    .gray()
                    .into(),
            );
        }
        lines
    }

    fn cluster(&self, device: &Value, width: usize) -> Lines {
        let mut lines = vec![
            Line::from(
                centered(&heading(device, device == &self.devices[0]), width)
                    .light_blue()
                    .bold(),
            ),
            Line::default(),
        ];
        let cols = ((width + 1) / 18).max(1);
        let size = 19.min((width + 1) / cols - 1);
        for group in agents(device).chunks(cols) {
            let cells: Vec<_> = group.iter().map(|a| (device, a)).collect();
            for mut row in self.hex_row(&cells, size, false) {
                row.spans
                    .insert(0, " ".repeat((width - row.width()) / 2).into());
                lines.push(row);
            }
        }
        if agents(device).is_empty() {
            lines.push(centered(empty(device), width).gray().into());
        }
        lines
    }

    fn card(&self, d: &Value, width: usize) -> Lines {
        let bar = "─".repeat(width - 2);
        let border = |label: &str, color| {
            Line::from(vec![
                "│".dark_gray(),
                centered(label, width - 2).fg(color),
                "│".dark_gray(),
            ])
        };
        let mut lines = vec![
            Line::from(format!("╭{bar}╮").dark_gray()),
            border(&heading(d, d == &self.devices[0]), Color::LightBlue),
        ];
        for a in agents(d) {
            let (text, c) = self.badge(a);
            lines.push(border("", c));
            lines.push(border(&text, c));
        }
        if agents(d).is_empty() {
            lines.push(border(empty(d), Color::Gray));
        }
        lines.push(border("", Color::Gray));
        lines.push(format!("╰{bar}╯").dark_gray().into());
        lines
    }

    pub fn groups(&self, width: usize, hub: bool) -> Lines {
        let mut lines = Lines::new();
        let room_name = if self.room["members"].is_array() {
            string(&self.room["label"])
        } else {
            "Hive".into()
        };
        let summary = if let Some(n) = self.room["members"].as_array().map(Vec::len) {
            super::count(n, "member")
        } else {
            super::count(self.devices.len(), "device")
        };
        let link = if width >= 79 { 10 } else { 2 };
        let join = if hub { 19 + 2 * link } else { 9 };
        let role = |device: &Value| {
            let list = agents(device);
            if list.iter().any(|a| a["id"] == self.room["members"][0]) {
                "Lead"
            } else if list
                .iter()
                .any(|a| status(self.room, a, self.accent).1 != "Ready")
            {
                "Workers"
            } else {
                ""
            }
        };
        let pair = width >= join + 2 * 17;
        for group in self.devices.chunks(if pair { 2 } else { 1 }) {
            if !lines.is_empty() {
                lines.push(Line::default());
            }
            let double = group.len() == 2;
            let w = if double { (width - join) / 2 } else { width };
            let w = if hub { w.min(30) } else { w.min(41) };
            let draw = |d: &Value| {
                if hub {
                    self.card(d, w)
                } else {
                    self.cluster(d, w)
                }
            };
            if !double {
                if hub {
                    lines.push(
                        clip(format!("  {room_name} · {summary}"), width as u16, false)
                            .fg(self.accent)
                            .into(),
                    );
                    lines.push("│".dark_gray().into());
                }
                lines.extend(draw(&group[0]));
                continue;
            }
            let left = draw(&group[0]);
            let right = draw(&group[1]);
            let height = left.len().max(right.len()).max(5);
            let mid = height / 2;
            for y in 0..height {
                let mut row = Line::default();
                let part = |block: &Lines| {
                    y.checked_sub((height - block.len()) / 2)
                        .and_then(|at| block.get(at))
                        .cloned()
                        .unwrap_or_default()
                };
                append(&mut row, part(&left), w);
                let bridge = if hub {
                    let gap = " ".repeat(link);
                    let bar = "─".repeat(link);
                    match y as isize - mid as isize {
                        -2 => format!("{gap}╭─────────────────╮{gap}"),
                        -1 => {
                            let caption = |d: &Value| {
                                if link >= 7 {
                                    centered(role(d), link)
                                } else {
                                    gap.clone()
                                }
                            };
                            format!(
                                "{}│{}│{}",
                                caption(&group[0]),
                                centered(&room_name, 17),
                                caption(&group[1])
                            )
                        }
                        0 => format!("{bar}┤                ├{bar}"),
                        1 => format!("{gap}│{}│{gap}", centered(&summary, 17)),
                        2 => format!("{gap}╰─────────────────╯{gap}"),
                        _ => " ".repeat(join),
                    }
                } else if y == mid {
                    "───  ───".into()
                } else {
                    " ".repeat(join)
                };
                row.push_span(bridge.fg(self.accent));
                append(&mut row, part(&right), w);
                lines.push(row);
            }
        }
        lines
    }

    pub fn matrix(&self, width: usize) -> Lines {
        let mut lines = Lines::new();
        let mut labels = Vec::new();
        fn backend(a: &Value) -> &Value {
            if a["backend"].is_string() {
                &a["backend"]
            } else {
                &a["label"]
            }
        }
        for a in self.devices.iter().flat_map(agents) {
            let id = backend(a);
            if !labels.iter().any(|(k, _)| k == &id) {
                labels.push((id, string(&a["label"])));
            }
        }
        let key_width = width.min(32) / 2;
        let per_group = ((width - key_width) / 16).max(1);
        for group in self.devices.chunks(per_group) {
            if !lines.is_empty() {
                lines.push(Line::default());
            }
            let w = ((width - key_width) / group.len()).min(24);
            let mut header = Line::from(centered("Agent", key_width).light_blue().bold());
            let mut rule = "─".repeat(key_width);
            let mut totals = Line::from(centered("Members", key_width).gray());
            for device in group {
                rule.push_str(&format!("┼{}", "─".repeat(w - 1)));
                header.push_span("│".dark_gray());
                header.push_span(
                    centered(&heading(device, device == &self.devices[0]), w - 1)
                        .light_blue()
                        .bold(),
                );
                let all = agents(device);
                let n = all
                    .iter()
                    .filter(|a| status(self.room, a, self.accent).1 != "Ready")
                    .count();
                totals.push_span("│".dark_gray());
                let text = if device["ssh"] == true {
                    "SSH only".into()
                } else {
                    format!("{n} / {}", all.len())
                };
                totals.push_span(centered(&text, w - 1).gray());
            }
            lines.push(header);
            lines.push(rule.clone().dark_gray().into());
            for (key, label) in &labels {
                let mut row = Line::from(centered(label, key_width).fg(Color::Rgb(192, 202, 245)));
                for d in group {
                    row.push_span("│".dark_gray());
                    if let Some(a) = agents(d).iter().find(|a| backend(a) == *key) {
                        let (icon, state, c) = status(self.room, a, self.accent);
                        row.push_span(centered(&format!("{icon} {state}"), w - 1).fg(c));
                    } else {
                        row.push_span(centered("—", w - 1).dark_gray());
                    }
                }
                lines.push(row);
            }
            lines.push(rule.dark_gray().into());
            lines.push(totals);
        }
        lines
    }
}
