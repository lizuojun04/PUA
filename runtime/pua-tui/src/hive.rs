use crate::{
    palette,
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

fn host_color(device: &Value) -> Color {
    const PALETTE: [Color; 8] = [
        palette::SAPPHIRE,
        palette::MINT,
        palette::SKY,
        palette::AQUA,
        palette::TEAL,
        Color::from_u32(0x78ceff),
        Color::from_u32(0x22cfa7),
        palette::GREEN,
    ];
    PALETTE[device["color"].as_u64().unwrap_or_default() as usize % PALETTE.len()]
}

fn count(n: usize, noun: &str) -> String {
    format!("{n} {noun}{}", if n == 1 { "" } else { "s" })
}

pub fn working(data: &Value) -> bool {
    data["activity"]
        .as_array()
        .is_some_and(|rows| rows.iter().any(|a| a["state"] == "Working"))
}

fn activity(
    data: &Value,
    selected: &Value,
    width: u16,
    accent: Color,
    spinner: &'static str,
) -> Lines {
    let mut lines = vec![
        Line::from("Activity".bold().fg(accent)),
        string(&selected["label"])
            .fg(host_color(selected))
            .bold()
            .into(),
        Line::default(),
    ];
    if let Some(error) = selected["error"].as_str() {
        lines.push("Unavailable".light_yellow().into());
        lines.push(error.to_owned().into());
    }
    for item in data["activity"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|a| a["host"] == selected["value"])
    {
        let (icon, state, color) = layouts::status(item, spinner);
        lines.push(Line::from(vec![
            format!("{icon} {state}  ").fg(color),
            string(&item["label"]).into(),
        ]));
    }
    lines
        .into_iter()
        .flat_map(|line| crate::rich::wrap(line, width as usize))
        .collect()
}

fn device_list(f: &mut Frame, area: Rect, m: &Menu, accent: Color, hit: &mut Vec<(Rect, usize)>) {
    let row = |y| Rect::new(area.x, area.y + y, area.width, 1);
    f.render_widget("Devices".bold().fg(accent), row(0));
    editor(f, row(1), &m.edit, false, " ", accent, !m.vim);
    let rows = m.data["rows"].as_array().unwrap();
    let step = if area.height >= 7 { 2 } else { 1 };
    let visible = (area.height - 2) as usize / step;
    let first = (m.select + 1).saturating_sub(visible);
    for (i, &index) in m.matches.iter().enumerate().skip(first).take(visible) {
        let y = (2 + (i - first) * step) as u16;
        let label = clip(string(&rows[index]["label"]), area.width - 2, false);
        let name = label.fg(host_color(&rows[index]));
        let text = if i == m.select {
            Line::from(vec!["› ".fg(accent).bold(), name.bold()])
        } else {
            Line::from(vec!["  ".into(), name])
        };
        f.render_widget(text, row(y));
        if step == 2 {
            let detail = clip(string(&rows[index]["detail"]), area.width - 2, false);
            f.render_widget(format!("  {detail}").gray(), row(y + 1));
        }
        let item_rect = Rect {
            height: step as u16,
            ..row(y)
        };
        if i == m.select {
            palette::select_row(f, row(y));
        }
        hit.push((item_rect, i));
    }
    if m.matches.is_empty() {
        f.render_widget("No matching devices".gray(), row(2));
    }
}

pub fn draw(f: &mut Frame, m: &mut Menu, accent: Color, hit: &mut Vec<(Rect, usize)>) -> usize {
    let a = f.area().inner(Margin::new(1, 0));
    let data = &m.data["hive"];
    let spinner = crate::details::spinner(if working(data) {
        crate::details::elapsed(0).into()
    } else {
        0
    });
    let devices = data["devices"].as_array().unwrap();
    let agents = devices
        .iter()
        .map(|d| d["agents"].as_array().unwrap().len())
        .sum();
    let layout = data["layout"].as_str().unwrap_or("E");
    let name = match layout {
        "A" => "Device clusters",
        "B" => "Device hub",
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
        " Ready   ".fg(palette::TEAL),
        format!("{spinner} Working   ").light_green(),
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
        device_list(f, left, m, accent, hit);
        (
            center.inner(Margin::new(2, 0)),
            right.inner(Margin::new(1, 0)),
        )
    } else {
        let n = (body.height / 3).max(3);
        device_list(f, Rect { height: n, ..body }, m, accent, hit);
        (
            Rect::new(body.x, body.y + n, body.width, body.height - n),
            Rect::default(),
        )
    };
    let selected = m
        .matches
        .get(m.select)
        .map(|&i| &m.data["rows"][i])
        .unwrap_or(&Value::Null);
    let board = layouts::Board {
        devices,
        accent,
        spinner,
    };
    let width = center.width as usize;
    let activity_width = if wide { right.width } else { center.width };
    let mut events = activity(data, selected, activity_width, accent, spinner);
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
        format!("v layout   i {info}{page}   j/k move   / filter   Esc back")
    };
    f.render_widget(
        palette::hint_line(&hint),
        Rect::new(a.x, a.bottom() - 1, a.width, 1),
    );
    max
}
