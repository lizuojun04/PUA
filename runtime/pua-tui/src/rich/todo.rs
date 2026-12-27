use super::{Lines, clean, wrap};
use crate::{details, palette};
use ratatui::prelude::*;
use serde::Deserialize;
use std::time::SystemTime;

#[derive(Deserialize)]
pub(super) struct Item {
    status: String,
    content: String,
}

pub(super) fn lines(items: &[Item], width: usize, expanded: bool) -> Lines {
    if items.is_empty() {
        return vec![];
    }
    let total = items.len();
    let done = items
        .iter()
        .filter(|item| item.status == "completed")
        .count();
    if done == total && !expanded {
        return vec![Line::from(vec![
            "✓ ".fg(palette::TASK_DONE),
            format!("Todo · {done}/{total}  ·  Ctrl+T expand").fg(palette::SUBTEXT0),
        ])];
    }
    let mut rows = vec![Line::from(vec![
        "╷ ".fg(palette::SAPPHIRE),
        "Todo".fg(palette::SAPPHIRE).bold(),
        " · ".fg(palette::OVERLAY1),
        done.to_string().fg(palette::TASK_DONE),
        format!("/{total}").fg(palette::SUBTEXT0),
    ])];
    for item in items {
        let (mark, style) = match item.status.as_str() {
            "completed" => (
                "✓ ".fg(palette::TASK_DONE),
                Style::new().fg(palette::SUBTEXT0),
            ),
            "in_progress" => ("› ".fg(palette::SKY), Style::new().fg(palette::TEXT).bold()),
            _ => (
                " ".fg(palette::SUBTEXT0),
                Style::new().fg(palette::SUBTEXT1),
            ),
        };
        let first = rows.len();
        for text in clean(&item.content).split('\n') {
            for mut line in wrap(
                Line::from(Span::styled(text.to_owned(), style)),
                width.saturating_sub(5).max(1),
            ) {
                let icon = if rows.len() == first {
                    mark.clone()
                } else {
                    "  ".into()
                };
                line.spans.splice(0..0, ["│  ".fg(palette::OVERLAY1), icon]);
                rows.push(line);
            }
        }
    }
    rows.last_mut().unwrap().spans[0] = "╰─ ".fg(palette::OVERLAY1);
    rows
}

// Only the marker changes between animation frames, never the cached text.
pub(super) fn animate(line: &mut Line<'static>) {
    if let Some(mark) = line.spans.get_mut(1)
        && mark.content == "› "
    {
        let now = SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default();
        mark.content = format!("{} ", details::spinner(now.as_millis())).into();
    }
}

#[cfg(test)]
mod tests {
    use crate::rich::Row;
    use serde_json::json;

    #[test]
    fn plan_wraps_under_the_label_and_only_animates_active_items() {
        let mut row: Row = serde_json::from_value(json!({"kind":"plan","items":[
            {"status":"completed","content":"Fetched"},
            {"status":"in_progress","content":"Review"},
            {"status":"pending","content":"Check the literal ○\n继续测试"}
        ]}))
        .unwrap();
        let lines = row.lines(24, false, "");
        assert_eq!(lines[0].to_string(), "╷ Todo · 1/3");
        assert_eq!(lines[1].to_string(), "│  ✓ Fetched");
        assert_eq!(lines[3].to_string(), "│   Check the literal ○");
        assert_eq!(lines[4].to_string(), "╰─   继续测试");
        let active = row.transcript_line(24, false, 2, "");
        assert!(
            active
                .to_string()
                .contains(['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'])
        );
        assert_eq!(active.spans[1].style.fg, Some(super::palette::SKY));
        row.done = true;
        assert_eq!(
            row.transcript_line(24, false, 2, "").to_string(),
            "│  › Review"
        );
        let narrow = row.lines(16, false, "");
        assert!(narrow.iter().all(|l| l.width() <= 16));
        assert!(narrow[4].to_string().starts_with("│    "));
    }

    #[test]
    fn only_fully_completed_plans_auto_fold() {
        let mut row: Row = serde_json::from_value(json!({"kind":"plan","items":[
            {"status":"completed","content":"Merged"}
        ]}))
        .unwrap();
        assert_eq!(
            row.lines(60, false, "")[0].to_string(),
            "✓ Todo · 1/1  ·  Ctrl+T expand"
        );
        assert_eq!(row.lines(60, true, "")[1].to_string(), "╰─ ✓ Merged");
        assert_eq!(row.lines(60, false, "").len(), 2);
        row.items.clear();
        row.invalidate_text();
        assert!(row.lines(60, false, "").is_empty());
    }
}
