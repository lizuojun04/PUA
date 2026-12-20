use crate::state::string;
use ratatui::prelude::*;
use serde_json::Value;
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

pub fn title(item: &Value, status: &str) -> (String, Color) {
    let (icon, color) = match status {
        "running" => ("󰐊", Color::Green),
        "waiting" => ("󰏤", Color::Green),
        "active" => ("󰍡", Color::LightBlue),
        _ => ("", Color::Reset),
    };
    let pin = if item["pinned"] == true { "󰐃 " } else { "" };
    (format!("{icon} {pin}{}", string(&item["title"])), color)
}

pub fn draw<'a>(
    f: &mut Frame,
    area: Rect,
    rows: impl Iterator<Item = &'a Value>,
    selected: Option<usize>,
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
            let mut line = Line::from(clip(cell, w, j == 1));
            if status.is_none() {
                line = line.dark_gray().bold();
            } else if active {
                line = line.fg(accent).bold();
            } else if j == 1 {
                line = line.dark_gray();
            }
            if j == 2
                && let Some(color) = status
            {
                line = line.fg(color);
            }
            f.render_widget(line, Rect::new(x, y, w, 1));
            x += w + 1;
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
        let (label, color) = title(s, s["status"].as_str().unwrap_or("idle"));
        let rect = draw_row(
            f,
            area.y + 1 + (i - offset) as u16,
            [agent, string(&s["path"]), label],
            selected == Some(i),
            Some(color),
        );
        hits.push((rect, i));
    }
}
