use crate::{palette, rich, sessions, state::string};
use ratatui::{
    prelude::*,
    widgets::{Block, BorderType},
};
use serde_json::Value;
use unicode_width::UnicodeWidthStr;

pub fn frame(title: &str, step: u64, width: u16, accent: Color) -> Block<'static> {
    let (name, stage) = title.split_once(" · ").unwrap_or(("", title));
    let mut heading = Line::default();
    if width >= 34 {
        heading.push_span("─".fg(palette::OVERLAY1));
        heading.push_span(format!(" {name} ").fg(accent).bold());
        heading.push_span("·".fg(palette::OVERLAY1));
    }
    heading.push_span(format!(" {stage} ").fg(accent).bold());
    let mut progress = Line::default();
    if width >= 44 {
        for n in 1..=3 {
            let color = match n.cmp(&step) {
                std::cmp::Ordering::Less => palette::GREEN,
                std::cmp::Ordering::Equal => accent,
                std::cmp::Ordering::Greater => palette::TABLE_RULE,
            };
            progress.push_span(" ━━".fg(color));
        }
    }
    progress.push_span(format!("  {step}/3 ").fg(palette::SUBTEXT0));
    if width >= 34 {
        progress.push_span("─".fg(palette::OVERLAY1));
    }
    Block::bordered()
        .border_type(BorderType::Rounded)
        .border_style(Style::new().fg(palette::OVERLAY1))
        .title(heading)
        .title(progress.right_aligned())
}

pub fn context(data: &Value, width: usize, accent: Color) -> rich::Lines {
    let mut spans = vec![
        "  ".fg(palette::SAPPHIRE),
        string(&data["host"]).fg(palette::SUBTEXT0),
        "  ·  ".fg(palette::OVERLAY1),
        string(&data["agent"]).fg(accent).bold(),
    ];
    if data["workspace"].is_string() {
        spans.push("   ›   ".fg(palette::OVERLAY1));
        spans.push("  ".fg(palette::GREEN));
        spans.push(string(&data["workspace"]).fg(palette::TEXT));
    }
    if data["model"].is_string() {
        spans.push("   ›   ".fg(palette::OVERLAY1));
        spans.push(string(&data["model"]).fg(palette::SAPPHIRE).bold());
    }
    rich::wrap(Line::from(spans), width)
}

pub fn row(f: &mut Frame, area: Rect, entry: &Value, active: bool, accent: Color) {
    let kind = entry["chatIcon"].as_str();
    let (icon, color) = match kind {
        Some("pin") => ("", palette::PEACH),
        Some("folder") => ("", palette::GREEN),
        Some("browse") => ("", palette::SAPPHIRE),
        Some("edit") => ("", palette::SAPPHIRE),
        Some("shell") => ("", palette::SAPPHIRE),
        _ if active => ("", accent),
        _ => ("", palette::OVERLAY1),
    };
    let label = string(&entry["label"]);
    let detail = string(&entry["detail"]);
    let space = usize::from(area.width).saturating_sub(5);
    let right = detail
        .width()
        .min(space.saturating_sub(label.width() + 2).max(space / 2));
    let left = space.saturating_sub(if right > 0 { right + 2 } else { 0 });
    let path = matches!(kind, Some("pin" | "folder"));
    let mut line = Line::from(vec![
        if active { "› ".into() } else { "  ".into() },
        format!("{icon}  ").fg(if active { accent } else { color }),
        sessions::clip(label, left as u16, path).into(),
    ]);
    if active {
        line = line.fg(accent).bold();
        palette::select_row(f, area);
    }
    if right > 0 {
        let detail = sessions::clip(detail, right as u16, kind == Some("shell"));
        line.push_span(" ".repeat(usize::from(area.width) - line.width() - detail.width()));
        line.push_span(
            detail
                .fg(if active {
                    palette::SUBTEXT1
                } else {
                    palette::SUBTEXT0
                })
                .not_bold(),
        );
    }
    f.render_widget(line, area);
}
