use crate::{palette, rich, sessions::clip, state::string};
use ratatui::{
    prelude::*,
    widgets::{Block, BorderType},
};
use serde_json::Value;
use std::time::Duration;
use unicode_width::UnicodeWidthStr;

pub fn bar(width: usize, value: u64, total: u64, color: Color) -> Line<'static> {
    let cells = (value.min(total) as u128 * width as u128 / total as u128) as usize;
    let filled = cells.max(usize::from(value > 0 && width > 0));
    let mut active = "━".repeat(filled.saturating_sub(1));
    if filled > 0 {
        active.push('');
    }
    Line::from(vec![
        active.fg(color),
        "─".repeat(width - filled).dark_gray(),
    ])
}

pub fn draw(
    f: &mut Frame,
    data: &Value,
    elapsed: Duration,
    accent: Color,
    scroll: &mut usize,
    max_scroll: &mut usize,
) {
    let p = &data["progress"];
    let done = p["done"] == true;
    let color = if p["failed"] == true {
        palette::TASK_FAILURE
    } else if done {
        palette::TASK_SUCCESS
    } else {
        accent
    };
    let a = f.area();
    let w = a.width.min(96);
    let width = (w - 4) as usize;
    let detail = rich::clean(p["detail"].as_str().unwrap_or(""));
    let lines = detail
        .lines()
        .flat_map(|s| rich::wrap(s.to_owned().into(), width))
        .collect::<Vec<_>>();
    let h = a.height.min((lines.len() + 6).clamp(9, 22) as u16);
    let rect = Rect::new((a.width - w) / 2, (a.height - h) / 2, w, h);
    let border_color = if p["failed"] == true || done {
        color
    } else {
        palette::SAPPHIRE
    };
    f.render_widget(
        Block::bordered()
            .border_type(BorderType::Rounded)
            .border_style(border_color)
            .title(Span::styled(
                format!(" {} ", clip(string(&data["title"]), w - 4, false)),
                Style::new().fg(color).bold(),
            )),
        rect,
    );
    let row = |n| Rect::new(rect.x + 2, rect.y + n, w - 4, 1);
    let seconds = if done {
        p["durationMs"].as_u64().unwrap_or_default() / 1000
    } else {
        elapsed.as_secs()
    };
    let pct = p["percent"].as_u64();
    let icon = if done {
        ""
    } else {
        crate::details::spinner(elapsed.as_millis())
    };
    let status = format!(
        "{icon} {}{}  {:02}:{:02}",
        string(&p["stage"]),
        p["manager"]
            .as_str()
            .map(|s| format!(" · {s}"))
            .unwrap_or_default(),
        seconds / 60,
        seconds % 60
    );
    let len = width - 2;
    let step = p["step"].as_u64().unwrap_or(0);
    let right = if let Some(n) = pct {
        format!(" {n}%")
    } else if done || w < 38 {
        String::new()
    } else {
        format!(" {step}/3 steps complete")
    };
    let available = w - 4 - right.width() as u16;
    f.render_widget(clip(status, available, false).fg(color).bold(), row(1));
    f.render_widget(Line::from(right).fg(color).right_aligned(), row(1));
    let mut track = match pct {
        Some(n) => bar(len, n, 100, color),
        None => bar(len, if done { 0 } else { step }, 3, color),
    };
    track.spans.insert(0, "[".dark_gray());
    track.push_span("]".dark_gray());
    f.render_widget(track, row(2));
    *max_scroll = lines.len().saturating_sub((h - 5) as usize);
    *scroll = (*scroll).min(*max_scroll);
    for (i, l) in lines
        .into_iter()
        .skip(*scroll)
        .take((h - 5) as usize)
        .enumerate()
    {
        f.render_widget(l, row(i as u16 + 3));
    }
    let tip = if done {
        "Enter / Esc back   ↑↓ details"
    } else {
        "Esc hide · operation continues on host"
    };
    f.render_widget(palette::hint_line(tip), row(h - 2));
}
