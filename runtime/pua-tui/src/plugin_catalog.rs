use crate::{
    palette,
    render::editor,
    sessions::clip,
    state::{Menu, string},
};
use ratatui::{prelude::*, widgets::Block};
use serde_json::Value;

pub fn matches(rows: &Value, query: &str) -> Vec<usize> {
    let terms: Vec<_> = query.split_whitespace().collect();
    rows.as_array()
        .into_iter()
        .flatten()
        .enumerate()
        .filter_map(|(i, row)| {
            if terms.is_empty() {
                return Some(i);
            }
            let fields = [
                "label",
                "value",
                "status",
                "version",
                "marketplace",
                "source",
            ];
            let text = fields
                .map(|key| row[key].as_str().unwrap_or(""))
                .join(" ")
                .to_lowercase();
            terms.iter().all(|term| text.contains(term)).then_some(i)
        })
        .collect()
}

pub fn draw(f: &mut Frame, m: &Menu, accent: Color, hit: &mut Vec<(Rect, usize)>) -> usize {
    let a = f.area();
    let width = a.width.min(144);
    let rect = Rect::new((a.width - width) / 2, 0, width, a.height);
    let meta = &m.data["pluginCatalog"];
    let loading = m.data["loading"] == true;
    let title = string(&m.data["title"]);
    let rows = m.data["rows"].as_array().unwrap();
    let market = string(&meta["market"]);
    let mut heading = Line::from(format!(" {title} ").bold().fg(accent));
    if !market.is_empty() && width > 52 {
        heading.push_span(format!("· {market} ").fg(palette::SUBTEXT1));
    }
    f.render_widget(
        Block::bordered()
            .border_type(ratatui::widgets::BorderType::Rounded)
            .border_style(Style::new().fg(palette::TABLE_RULE))
            .title(heading),
        rect,
    );
    let r = rect.inner(Margin::new(2, 1));
    let line = |y| Rect::new(r.x, y, r.width, 1);
    let installed = meta["installed"].as_u64().unwrap_or(0) as usize;
    let mut summary = Line::default();
    if meta["scope"] == "local" {
        summary.push_span("Local only   ".fg(palette::PEACH));
    }
    if !rows.is_empty() {
        summary.push_span(format!("{installed} installed").fg(palette::TASK_SUCCESS));
        summary.push_span(format!("   {} available", rows.len() - installed).fg(palette::SUBTEXT0));
    }
    if loading && !rows.is_empty() {
        summary.push_span("   Loading full catalog…".fg(accent));
    }
    let mut search = line(r.y);
    let show_summary = summary.width() + 14 <= usize::from(r.width);
    if show_summary {
        search.width -= summary.width() as u16 + 1;
        f.render_widget(summary.right_aligned(), line(r.y));
    }
    editor(f, search, &m.edit, false, " ", accent, !m.vim);
    if m.vim && m.edit.text.is_empty() && search.width >= 18 {
        f.render_widget(
            "Filter plugins".fg(palette::OVERLAY1),
            Rect::new(r.x + 2, r.y, search.width - 2, 1),
        );
    }
    let footer = r.bottom() - 1;
    let count = m.matches.len();
    let page = if count == 0 {
        String::new()
    } else {
        format!("{}/{}", m.select + 1, count)
    };
    let mut hint = line(footer);
    hint.width = hint.width.saturating_sub(page.len() as u16 + 1);
    let tip = match (m.vim, hint.width) {
        (true, 61..) => "j/k move   / filter   Enter details   g/G first/last   h back",
        (true, 31..) => "/ filter  Enter details  h back",
        (true, 17..) => "/ filter   h back",
        (true, _) => "/ h",
        (false, 43..) => "↑↓ move   Enter details   Esc finish filter",
        (false, 23..) => "Enter details  Esc done",
        (false, _) => "Esc",
    };
    f.render_widget(palette::hint_line(tip), hint);
    f.render_widget(
        Line::from(page).right_aligned().fg(palette::SUBTEXT0),
        line(footer),
    );
    let mut y = r.y + 1;
    let error = string(&m.data["error"]);
    if !error.is_empty()
        || (!rows.is_empty() && !show_summary && (loading || meta["scope"] == "local"))
    {
        let note = if !error.is_empty() {
            error
        } else if meta["scope"] == "local" && loading {
            "Local · Loading full catalog…".into()
        } else if loading {
            "Loading…".into()
        } else {
            "Local only".into()
        };
        f.render_widget(clip(note, r.width, false).fg(palette::PEACH), line(y));
        y += 1;
    }
    if count == 0 {
        let message = if !rows.is_empty() {
            "No matching plugins"
        } else if loading {
            "Loading plugin catalog…"
        } else {
            "No plugins"
        };
        f.render_widget(message.fg(palette::SUBTEXT0), line(y));
        return 0;
    }
    let market_width = if market.is_empty() && r.width >= 78 {
        r.width / 4
    } else {
        0
    };
    let version = if r.width >= 46 {
        (r.width / 5).clamp(12, 24)
    } else {
        0
    };
    let status = if r.width >= 40 { 14 } else { 2 };
    let name = r.width - market_width - version - status;
    let draw_row = |f: &mut Frame, y: u16, row: Option<&Value>, active: bool| {
        if active {
            f.buffer_mut()
                .set_style(line(y), Style::new().bg(palette::SELECT_BG));
        }
        let mut cell = |offset, w, text: String, color, bold: bool| {
            if w == 0 {
                return;
            }
            let style = Style::new().fg(color);
            let span = Span::styled(
                clip(text, w, false),
                if bold { style.bold() } else { style },
            );
            f.render_widget(span, Rect::new(r.x + offset, y, w, 1));
        };
        if let Some(entry) = row {
            let (icon, word, color) = match entry["status"].as_str() {
                Some("enabled") => ("✓", "Enabled", palette::TASK_SUCCESS),
                Some("disabled") => ("−", "Disabled", palette::PEACH),
                _ => ("·", "Available", palette::SUBTEXT0),
            };
            if active {
                cell(0, 2, "›".into(), accent, true);
            }
            cell(
                2,
                name - 3,
                string(&entry["label"]),
                if active { accent } else { palette::TEXT },
                active,
            );
            cell(
                name,
                status,
                if status == 2 {
                    icon.into()
                } else {
                    format!("{icon} {word}")
                },
                color,
                false,
            );
            cell(
                name + status,
                version.saturating_sub(1),
                string(&entry["version"]),
                palette::SUBTEXT1,
                false,
            );
            cell(
                name + status + version,
                market_width,
                string(&entry["marketplace"]),
                palette::SUBTEXT0,
                false,
            );
        } else {
            cell(2, name - 3, "Plugin".into(), accent, true);
            if status > 2 {
                cell(name, status, "Status".into(), accent, true);
            }
            cell(name + status, version, "Version".into(), accent, true);
            cell(
                name + status + version,
                market_width,
                "Marketplace".into(),
                accent,
                true,
            );
        }
    };
    if footer - y >= 4 {
        draw_row(f, y, None, false);
        f.render_widget(
            "─".repeat(usize::from(r.width)).fg(palette::TABLE_RULE),
            line(y + 1),
        );
        y += 2;
    }
    let visible = usize::from(footer - y);
    let first = m
        .select
        .saturating_sub(visible / 2)
        .min(count.saturating_sub(visible));
    for (i, &idx) in m.matches.iter().enumerate().skip(first).take(visible) {
        draw_row(f, y, Some(&rows[idx]), i == m.select);
        hit.push((line(y), i));
        y += 1;
    }
    visible
}
