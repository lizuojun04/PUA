use crate::{
    render::editor,
    sessions::clip,
    state::{Menu, string},
};
use ratatui::{
    prelude::*,
    widgets::{Block, Borders, Paragraph},
};
use serde_json::Value;
mod layouts;

type Lines = Vec<Line<'static>>;

fn count(n: usize, noun: &str) -> String {
    format!("{n} {noun}{}", if n == 1 { "" } else { "s" })
}

fn activity(data: &[Value], width: u16, accent: Color) -> Lines {
    let mut lines = vec![
        Line::from("Activity".bold().fg(accent)),
        "Room and task status".gray().into(),
        Line::default(),
    ];
    if data.is_empty() {
        lines.push("No activity yet".dark_gray().into());
    }
    for item in data {
        let (state, color) = match item["state"].as_str() {
            Some("doing") => ("Working", Color::LightGreen),
            Some("need") => ("Waiting", Color::LightYellow),
            Some("done" | "Done") => ("Done", Color::Green),
            Some("Paused") => ("Paused", Color::LightYellow),
            _ => ("Open", Color::Gray),
        };
        let mut line = Line::from(state.fg(color).bold());
        if item["by"].is_string() {
            let name = string(&item["by"]);
            if line.width() + 3 + Span::raw(&name).width() <= width as usize {
                line.push_span(format!(" · {name}"));
            } else {
                lines.push(line);
                line = name.into();
            }
        }
        lines.push(line);
        if item["task"].is_string() {
            lines.push(string(&item["task"]).into());
        }
        lines.push(string(&item["room"]).gray().into());
        lines.push(Line::default());
    }
    lines
        .into_iter()
        .flat_map(|line| crate::rich::wrap(line, width as usize))
        .collect()
}

fn rooms(f: &mut Frame, area: Rect, m: &Menu, accent: Color, hit: &mut Vec<(Rect, usize)>) {
    let row = |y| Rect::new(area.x, area.y + y, area.width, 1);
    f.render_widget("Rooms".bold().fg(accent), row(0));
    editor(f, row(1), &m.edit, false, " ", accent, !m.vim);
    let rows = m.data["rows"].as_array().unwrap();
    let step = if area.height >= 7 { 2 } else { 1 };
    let visible = (area.height - 2) as usize / step;
    let first = (m.select + 1).saturating_sub(visible);
    for (i, &index) in m.matches.iter().enumerate().skip(first).take(visible) {
        let y = (2 + (i - first) * step) as u16;
        let label = clip(string(&rows[index]["label"]), area.width - 2, false);
        let mut text = format!("  {label}").into();
        if i == m.select {
            text = format!("› {label}").fg(accent).bold();
        }
        f.render_widget(text, row(y));
        if step == 2 {
            let detail = clip(string(&rows[index]["detail"]), area.width - 2, false);
            f.render_widget(format!("  {detail}").gray(), row(y + 1));
        }
        hit.push((
            Rect {
                height: step as u16,
                ..row(y)
            },
            i,
        ));
    }
    if m.matches.is_empty() {
        f.render_widget("No matching rooms".gray(), row(2));
    }
}

pub fn draw(f: &mut Frame, m: &mut Menu, accent: Color, hit: &mut Vec<(Rect, usize)>) -> usize {
    let a = f.area().inner(Margin::new(1, 0));
    let data = &m.data["hive"];
    let devices = data["devices"].as_array().unwrap();
    let agents = devices
        .iter()
        .map(|d| d["agents"].as_array().unwrap().len())
        .sum();
    let layout = data["layout"].as_str().unwrap_or("E");
    let name = match layout {
        "A" => "Device clusters",
        "B" => "Room hub",
        "D" => "Agent matrix",
        _ => "Honeycomb",
    };
    let label = if a.width >= 56 {
        format!(" {name}  ")
    } else {
        String::new()
    };
    let title = Line::from(vec![
        "  Hive ".bold().fg(accent),
        label.light_blue(),
        format!(
            "{} · {}",
            count(devices.len(), "device"),
            count(agents, "agent")
        )
        .gray(),
    ]);
    let legend = Line::from(vec![
        " Lead   ".fg(accent),
        " Working   ".light_green(),
        " Waiting".light_yellow(),
    ]);
    if title.width() + 2 + legend.width() <= a.width as usize {
        f.render_widget(legend.right_aligned(), Rect { height: 1, ..a });
    }
    f.render_widget(title, Rect { height: 1, ..a });
    let mut body = Rect::new(a.x, 1, a.width, a.height - 2);
    if a.height >= 18 {
        f.render_widget(
            Block::default()
                .borders(Borders::TOP | Borders::BOTTOM)
                .border_style(Color::DarkGray),
            body,
        );
        body = body.inner(Margin::new(0, 1));
    }
    let wide = body.width >= 88;
    let details = m.data["showActivity"] == true;
    let (center, right) = if wide {
        let side = (body.width / 5).clamp(20, 36);
        let [left, center, right] = Layout::horizontal([
            Constraint::Length(side),
            Constraint::Fill(1),
            Constraint::Length(if details { body.width * 2 / 5 } else { side }),
        ])
        .areas(body);
        f.render_widget(
            Block::default()
                .borders(Borders::LEFT | Borders::RIGHT)
                .border_style(Color::DarkGray),
            center,
        );
        rooms(f, left, m, accent, hit);
        (
            center.inner(Margin::new(2, 0)),
            right.inner(Margin::new(1, 0)),
        )
    } else {
        let n = (body.height / 3).max(3);
        rooms(f, Rect { height: n, ..body }, m, accent, hit);
        (
            Rect::new(body.x, body.y + n, body.width, body.height - n),
            Rect::default(),
        )
    };
    let room = m
        .matches
        .get(m.select)
        .map(|&i| &m.data["rows"][i])
        .unwrap_or(&Value::Null);
    let board = layouts::Board {
        devices,
        room,
        accent,
    };
    let width = center.width as usize;
    let activity_width = if wide { right.width } else { center.width };
    let mut events = activity(data["activity"].as_array().unwrap(), activity_width, accent);
    let map = if details && !wide {
        std::mem::take(&mut events)
    } else {
        let mut map = match layout {
            "A" | "B" => board.groups(width, layout == "B"),
            "D" => board.matrix(width),
            _ => board.honeycomb(width),
        };

        for line in &mut map {
            line.alignment = Some(Alignment::Center);
        }
        if !wide {
            map.push(Line::default());
            map.append(&mut events);
        }
        map
    };
    let height = center.height as usize;
    let max = map.len().max(events.len()).saturating_sub(height);
    m.detail_page = if max > 0 { height } else { 0 };
    m.scroll = m.scroll.min(max);
    let mut render = |lines: Lines, mut area: Rect, middle: bool| {
        let skip = m.scroll.min(lines.len().saturating_sub(height));
        if middle {
            let margin = (height.saturating_sub(lines.len()) / 2) as u16;
            area.y += margin;
            area.height -= margin;
        }
        f.render_widget(Paragraph::new(lines).scroll((skip as u16, 0)), area);
    };
    render(map, center, wide);
    if wide {
        render(events, right, false);
    }
    let page = if max > 0 { "  PgUp/PgDn more" } else { "" };
    let info = match (wide, details) {
        (true, true) => "shrink activity",
        (true, false) => "expand activity",
        (false, true) => "map",
        (false, false) => "activity",
    };
    let hint = if !m.vim {
        "Type to filter   Esc back".to_string()
    } else {
        format!(
            "v layout   i {info}{page}   j/k move   Enter open   n new room   / filter   Esc back"
        )
    };
    f.render_widget(hint.gray(), Rect::new(a.x, a.bottom() - 1, a.width, 1));
    max
}
