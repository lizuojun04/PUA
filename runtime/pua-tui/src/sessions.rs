use crate::{palette, state::string};
use ratatui::prelude::*;
use serde_json::Value;
use std::time::Instant;
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;

pub fn clip(text: String, width: u16, tail: bool) -> String {
    let w = usize::from(width);
    if text.width() <= w {
        return text;
    }
    let mut left = w.saturating_sub(1);
    let mut fit = |g: &&str| {
        if let Some(n) = left.checked_sub(g.width()) {
            left = n;
            true
        } else {
            false
        }
    };
    if tail {
        let mut parts = text
            .graphemes(true)
            .rev()
            .take_while(&mut fit)
            .collect::<Vec<_>>();
        parts.reverse();
        format!("…{}", parts.concat())
    } else {
        format!(
            "{}…",
            text.graphemes(true).take_while(fit).collect::<String>()
        )
    }
}

pub fn resume_frame(started: Instant) -> &'static str {
    let frames = [
        "\u{ee06}", "\u{ee07}", "\u{ee08}", "\u{ee09}", "\u{ee0a}", "\u{ee0b}",
    ];
    frames[(started.elapsed().as_millis() / crate::FRAME.as_millis()) as usize % frames.len()]
}

pub struct Resume {
    target: Value,
    started: Instant,
}

impl Resume {
    pub fn new(target: Value) -> Self {
        Self {
            target,
            started: Instant::now(),
        }
    }

    fn matches(&self, row: &Value) -> bool {
        let target = &self.target;
        if row["host"].is_string() && target["host"] != row["host"] {
            return false;
        }
        if target["session"].is_string() {
            target["agent"] == row["agent"] && target["session"] == row["session"]
        } else {
            target["key"].is_string() && target["key"] == row["key"]
        }
    }
}

pub const LOADED_ICON: &str = "󰸳";

pub fn loaded_label(label: &str) -> Option<Vec<Span<'static>>> {
    let rest = label.strip_prefix(LOADED_ICON)?;
    Some(vec![
        LOADED_ICON.fg(palette::LOADED_SESSION_ICON),
        rest.to_owned().into(),
    ])
}

pub fn title(
    item: &Value,
    status: &str,
    resuming: Option<&Resume>,
) -> (&'static str, String, Color) {
    let (icon, color) = if let Some(opening) = resuming.filter(|r| r.matches(&item["value"])) {
        (resume_frame(opening.started), Color::Cyan)
    } else {
        match status {
            "running" => ("", Color::LightGreen),
            "waiting" => ("󰏤", Color::LightYellow),
            "active" => (LOADED_ICON, Color::LightBlue),
            _ => ("", Color::Reset),
        }
    };
    let pin = if item["pinned"] == true { "󰐃 " } else { "" };
    (icon, format!("{pin}{}", string(&item["title"])), color)
}

pub fn draw<'a>(
    f: &mut Frame,
    area: Rect,
    rows: impl Iterator<Item = &'a Value>,
    selected: Option<usize>,
    resuming: Option<&Resume>,
    accent: Color,
    hits: &mut Vec<(Rect, usize)>,
) {
    if area.is_empty() {
        return;
    }
    let count = area.height.saturating_sub(1) as usize;
    let offset = (selected.unwrap_or(0) + 1).saturating_sub(count);
    let usable = area.width.saturating_sub(4);
    let agent = (usable / 4).min(22);
    let path = ((usable - agent) * 2 / 5).min(72);
    let widths = [agent, path, usable - agent - path];
    let draw_row = |f: &mut Frame, y, cells: [String; 3], active, status: Option<Color>| {
        let rect = Rect::new(area.x, y, area.width, 1);
        let mut x = rect.x;
        if active {
            f.render_widget("›".fg(accent).bold(), Rect::new(x, y, 1, 1));
        }
        x += 2;
        for (j, (cell, w)) in cells.into_iter().zip(widths).enumerate() {
            let text = clip(cell, w, j == 1);
            let mut line = if j == 2
                && let Some(spans) = loaded_label(&text)
            {
                Line::from(spans)
            } else {
                Line::from(text)
            };
            if status.is_none() {
                line = line.fg(palette::SKY).bold();
            } else if active {
                line = line.fg(accent).bold();
            } else if j == 0 {
                line = line.fg(palette::SAPPHIRE);
            } else if j == 1 {
                line = line.fg(palette::MINT);
            }
            if j == 2
                && let Some(color) = status
                && (!active || color != Color::Reset)
            {
                line = line.fg(color);
            }
            f.render_widget(line, Rect::new(x, y, w, 1));
            x += w + 1;
        }
        if active {
            palette::select_row(f, rect);
        }
        rect
    };
    draw_row(
        f,
        area.y,
        ["Agent".into(), "Path".into(), "Title".into()],
        false,
        None,
    );
    for (i, s) in rows.enumerate().skip(offset).take(count) {
        let mut agent = string(&s["agent"]);
        let host = string(&s["host"]);
        if !host.is_empty() {
            agent.push('@');
            agent.push_str(&host);
        }
        let (icon, label, color) = title(s, s["status"].as_str().unwrap_or("idle"), resuming);
        let rect = draw_row(
            f,
            area.y + 1 + (i - offset) as u16,
            [agent, string(&s["path"]), format!("{icon} {label}")],
            selected == Some(i),
            Some(color),
        );
        hits.push((rect, i));
    }
}
