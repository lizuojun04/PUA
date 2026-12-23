use crate::{palette, rich, sessions::clip, state::string};
use ratatui::{
    prelude::*,
    widgets::{Block, BorderType},
};
use serde_json::Value;
use std::time::Duration;
use unicode_width::UnicodeWidthStr;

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
        Color::Red
    } else if done {
        Color::Green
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
    let seconds = elapsed.as_secs();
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
    let (right, filled) = if let Some(n) = pct {
        (format!(" {n}%"), len * n.min(100) as usize / 100)
    } else if done || w < 38 {
        (String::new(), 0)
    } else {
        (format!(" {step}/3 steps complete"), len * step as usize / 3)
    };
    let available = w - 4 - right.width() as u16;
    f.render_widget(clip(status, available, false).fg(color).bold(), row(1));
    f.render_widget(Line::from(right).fg(color).right_aligned(), row(1));
    f.render_widget(
        Line::from(vec![
            "[".dark_gray(),
            "━".repeat(filled).fg(color),
            "─".repeat(len - filled).dark_gray(),
            "]".dark_gray(),
        ]),
        row(2),
    );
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
