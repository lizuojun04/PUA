use super::{Lines, clip, host_color, string};
use crate::palette;
use ratatui::prelude::*;
use serde_json::Value;
use unicode_width::UnicodeWidthStr;

pub(super) struct Board<'a> {
    pub devices: &'a [Value],
    pub accent: Color,
    pub spinner: &'static str,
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

pub(super) fn status(agent: &Value, spinner: &'static str) -> (&'static str, &'static str, Color) {
    match agent["state"].as_str() {
        Some("Waiting") => ("", "Waiting", Color::LightYellow),
        Some("Working") => (spinner, "Working", Color::LightGreen),
        _ => ("", "Ready", palette::TEAL),
    }
}

fn hub_center(devices: &[Value], link: usize, summary: &str) -> [String; 5] {
    let gap = " ".repeat(link);
    let bar = "─".repeat(link);
    let caption = |d: &Value| {
        if link < 7 {
            return gap.clone();
        }
        let role = if agents(d).is_empty() {
            empty_label(d)
        } else if agents(d).iter().any(|a| a["state"] == "Waiting") {
            "Waiting"
        } else if agents(d).iter().any(|a| a["state"] == "Working") {
            "Working"
        } else {
            "Ready"
        };
        centered(role, link)
    };
    let stem = if devices.len() > 2 { "┬" } else { "─" };
    [
        format!("{gap}╭─────────────────╮{gap}"),
        format!(
            "{}│      Hive       │{}",
            caption(&devices[0]),
            caption(&devices[1])
        ),
        format!("{bar}┤                ├{bar}"),
        format!("{gap}│{}│{gap}", centered(summary, 17)),
        format!("{gap}╰────────{stem}────────╯{gap}"),
    ]
}

impl Board<'_> {
    fn badge(&self, a: &Value) -> (String, Color) {
        let (icon, _, color) = status(a, self.spinner);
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
            let edge = if color == palette::TEAL {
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
                lines[3].push_span(centered(&heading(device), size - 4).fg(host_color(device)));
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
            widths.resize(rows, cells.len() / rows);
            for index in (0..rows).step_by(2).chain((1..rows).step_by(2)).take(extra) {
                widths[index] += 1;
            }
        }
        let mut at = 0;
        for n in widths {
            if at > 0 {
                lines.push(Line::default());
            }
            lines.extend(self.hex_row(&cells[at..at + n], size, true));
            at += n;
        }
        for d in self.devices.iter().filter(|d| agents(d).is_empty()) {
            lines.push(
                format!("{} · {}", string(&d["name"]), empty_label(d))
                    .fg(host_color(d))
                    .into(),
            );
        }
        lines
    }

    fn cluster(&self, device: &Value, width: usize, side: Alignment) -> Lines {
        let title = clip(format!(" {} ", heading(device)), width as u16, false);
        let left = (width - title.width()) / 2;
        let right = width - title.width() - left;
        let padding = |n: usize, connected: bool| {
            if connected {
                "─".repeat(n)
            } else {
                " ".repeat(n)
            }
        };
        let mut lines = vec![
            Line::from(vec![
                padding(left, side == Alignment::Right).fg(self.accent),
                title.fg(host_color(device)).bold(),
                padding(right, side == Alignment::Left).fg(self.accent),
            ]),
            Line::default(),
        ];
        let cols = ((width + 1) / 18).max(1);
        let size = 19.min((width + 1) / cols - 1);
        for (i, group) in agents(device).chunks(cols).enumerate() {
            if i > 0 {
                lines.push(Line::default());
            }
            let cells: Vec<_> = group.iter().map(|a| (device, a)).collect();
            for mut row in self.hex_row(&cells, size, false) {
                let pad = (width - row.width()) / 2;
                row.spans.insert(0, " ".repeat(pad).into());
                row.push_span(" ".repeat(pad));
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
            border(&heading(d), host_color(d)),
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
        let summary = super::count(self.devices.len(), "device");
        let link = if width >= 79 { 10 } else { 2 };
        let join = if hub { 19 + 2 * link } else { 9 };
        let pair = width >= join + 34 && self.devices.len() > 1;
        let limit = if pair { (width - join) / 2 } else { width };
        let limit = limit.min(if hub { 29 } else { 41 });
        let w = limit - usize::from(limit.is_multiple_of(2));
        let center = (pair && hub).then(|| hub_center(self.devices, link, &summary));
        let draw = |device: &Value, side| {
            if hub {
                self.card(device, w)
            } else {
                self.cluster(device, w, side)
            }
        };
        if !pair && hub {
            lines.push(
                clip(format!("  Hive · {summary}"), width as u16, false)
                    .fg(self.accent)
                    .into(),
            );
        }
        for (tier, group) in self.devices.chunks(if pair { 2 } else { 1 }).enumerate() {
            if tier > 0 || (!pair && hub) {
                lines.push("│".fg(self.accent).into());
            }
            let more = (tier + 1) * 2 < self.devices.len();
            if group.len() == 1 {
                let mut block = draw(&group[0], Alignment::Center);
                if hub {
                    let half = "─".repeat(w / 2 - 1);
                    block[0] = format!("╭{half}┴{half}╮").dark_gray().into();
                    if tier + 1 < self.devices.len() && !pair {
                        *block.last_mut().unwrap() = format!("╰{half}┬{half}╯").dark_gray().into();
                    }
                }
                lines.extend(block);
                continue;
            }
            let left = draw(&group[0], Alignment::Left);
            let right = draw(&group[1], Alignment::Right);
            let height = left.len().max(right.len()).max(5);
            let mid = if hub { height / 2 } else { 0 };
            let half = join / 2;
            let rail = |c: &str| format!("{0}{c}{0}", "─".repeat(half));
            for y in 0..height {
                let part = |block: &Lines| {
                    let offset = if hub { mid - block.len() / 2 } else { 0 };
                    y.checked_sub(offset)
                        .and_then(|at| block.get(at))
                        .cloned()
                        .unwrap_or_default()
                };
                let mut row = part(&left);
                let mut end = part(&right);
                if hub && y == mid {
                    row.spans[2] = "├".dark_gray();
                    end.spans[0] = "┤".dark_gray();
                }
                row.push_span(" ".repeat(w - row.width()));
                let dy = y as isize - mid as isize;
                let bridge = if let Some(box_rows) = &center
                    && tier == 0
                    && dy.abs() <= 2
                {
                    box_rows[(dy + 2) as usize].clone()
                } else if dy == 0 {
                    if tier == 0 {
                        "───  ───".into()
                    } else {
                        rail(if more { "┼" } else { "┴" })
                    }
                } else if (dy < 0 && tier > 0) || (dy > 0 && more) {
                    centered("│", join)
                } else {
                    " ".repeat(join)
                };
                row.push_span(bridge.fg(self.accent));
                append(&mut row, end, w);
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
                header.push_span("│".fg(palette::TABLE_RULE));
                header.push_span(
                    centered(&heading(device), w - 1)
                        .fg(host_color(device))
                        .bold(),
                );
                let all = agents(device);
                let n = all
                    .iter()
                    .filter(|a| status(a, self.spinner).1 != "Ready")
                    .count();
                totals.push_span("│".fg(palette::TABLE_RULE));
                let text = if all.is_empty() {
                    empty_label(device).to_owned()
                } else {
                    format!("{n} / {}", all.len())
                };
                totals.push_span(centered(&text, w - 1).gray());
            }
            lines.push(header);
            lines.push(rule.clone().fg(palette::TABLE_RULE).into());
            for (key, label) in &labels {
                let mut row = Line::from(centered(label, key_width).fg(palette::SUBTEXT1));
                for d in group {
                    row.push_span("│".fg(palette::TABLE_RULE));
                    if let Some(a) = agents(d).iter().find(|a| backend(a) == *key) {
                        let (icon, state, c) = status(a, self.spinner);
                        row.push_span(centered(&format!("{icon} {state}"), w - 1).fg(c));
                    } else {
                        row.push_span(centered("—", w - 1).dark_gray());
                    }
                }
                lines.push(row);
            }
            lines.push(rule.fg(palette::TABLE_RULE).into());
            lines.push(totals);
        }
        lines
    }
}
