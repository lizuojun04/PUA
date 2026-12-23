use super::{Lines, clip, string};
use ratatui::prelude::*;
use serde_json::Value;
use unicode_width::UnicodeWidthStr;

pub(super) struct Board<'a> {
    pub devices: &'a [Value],
    pub accent: Color,
}

fn agents(device: &Value) -> &[Value] {
    device["agents"].as_array().unwrap()
}

fn empty_label(device: &Value) -> &'static str {
    if device["error"].is_string() {
        "Unavailable"
    } else {
        "No agents"
    }
}

fn heading(device: &Value) -> String {
    format!(
        "{} {}",
        if device["local"] == true {
            ""
        } else {
            ""
        },
        string(&device["name"])
    )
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

pub(super) fn status(agent: &Value) -> (&'static str, &'static str, Color) {
    match agent["state"].as_str() {
        Some("Waiting") => ("", "Waiting", Color::LightYellow),
        Some("Working") => ("", "Working", Color::LightGreen),
        _ => ("", "Ready", Color::Gray),
    }
}

impl Board<'_> {
    fn badge(&self, a: &Value) -> (String, Color) {
        let (icon, _, color) = status(a);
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
                let host = heading(device);
                lines[3].push_span(centered(&host, size - 4).fg(if device["local"] == true {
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
        let cells: Vec<_> = self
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
        let mut at = 0;
        for n in widths {
            lines.extend(self.hex_row(&cells[at..at + n], size, true));
            at += n;
        }
        for d in self.devices.iter().filter(|d| agents(d).is_empty()) {
            lines.push(
                format!("{} · {}", string(&d["name"]), empty_label(d))
                    .gray()
                    .into(),
            );
        }
        lines
    }

    fn cluster(&self, device: &Value, width: usize) -> Lines {
        let mut lines = vec![
            Line::from(centered(&heading(device), width).light_blue().bold()),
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
            lines.push(centered(empty_label(device), width).gray().into());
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
            border(&heading(d), Color::LightBlue),
        ];
        for a in agents(d) {
            let (text, c) = self.badge(a);
            lines.push(border("", c));
            lines.push(border(&text, c));
        }
        if agents(d).is_empty() {
            lines.push(border(empty_label(d), Color::Gray));
        }
        lines.push(border("", Color::Gray));
        lines.push(format!("╰{bar}╯").dark_gray().into());
        lines
    }

    pub fn groups(&self, width: usize, hub: bool) -> Lines {
        let mut lines = Lines::new();
        let title = "Hive";
        let summary = super::count(self.devices.len(), "device");
        let link = if width >= 79 { 10 } else { 2 };
        let join = if hub { 19 + 2 * link } else { 9 };
        let role = |device: &Value| {
            let list = agents(device);
            if list.iter().any(|a| status(a).1 == "Waiting") {
                "Waiting"
            } else if list.iter().any(|a| status(a).1 == "Working") {
                "Working"
            } else {
                "Ready"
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
                        clip(format!("  {title} · {summary}"), width as u16, false)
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
                                centered(title, 17),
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
            let mut totals = Line::from(centered("Active", key_width).gray());
            for device in group {
                rule.push_str(&format!("┼{}", "─".repeat(w - 1)));
                header.push_span("│".dark_gray());
                header.push_span(centered(&heading(device), w - 1).light_blue().bold());
                let all = agents(device);
                let n = all.iter().filter(|a| status(a).1 != "Ready").count();
                totals.push_span("│".dark_gray());
                let text = if all.is_empty() {
                    empty_label(device).to_owned()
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
                        let (icon, state, c) = status(a);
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
