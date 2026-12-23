use crate::{
    palette,
    rich::clean,
    sessions::clip,
    state::{State, string},
};
use ratatui::prelude::*;
use std::time::{SystemTime, UNIX_EPOCH};
use unicode_width::UnicodeWidthStr;

pub(crate) fn elapsed(start: u64) -> u64 {
    (SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64)
        .saturating_sub(start)
}
pub(crate) fn duration(ms: u64) -> String {
    let seconds = ms / 1000;
    if seconds >= 60 {
        format!("{}m {:02}s", seconds / 60, seconds % 60)
    } else {
        format!("{seconds}s")
    }
}
fn units(n: u64) -> String {
    match n {
        0..1000 => n.to_string(),
        1000..1_000_000 => format!("{:.1}K", n as f64 / 1000.),
        _ => format!("{:.2}M", n as f64 / 1e6),
    }
}

pub fn spinner(ms: u128) -> &'static str {
    const DOTS: [&str; 10] = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];
    DOTS[(ms / crate::FRAME.as_millis()) as usize % DOTS.len()]
}

impl State {
    fn activity_label(&self) -> String {
        self.head["activity"]
            .as_str()
            .map(clean)
            .unwrap_or_else(|| string(&self.head["status"]))
    }

    fn command_states(&self) -> impl Iterator<Item = (&str, bool)> {
        self.head["commandStates"]
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(name, active)| Some((name.as_str(), active.as_bool()?)))
    }

    pub fn status_line(&self, f: &mut Frame, area: Rect, accent: Color) {
        let h = |name: &str| string(&self.head[name]);
        let status_name = h("status");
        let status_color = match status_name.as_str() {
            "Working" => palette::MINT,
            "Waiting" => palette::PEACH,
            "Sending" => palette::AQUA,
            "Closed" | "Disconnected" => Color::Gray,
            _ => palette::TEAL,
        };
        let mut right = Line::from(self.activity_label().fg(status_color).bold());
        if let Some(q) = self.head["queued"].as_u64().filter(|n| *n > 0) {
            right.push_span(format!(" · {q} queued").fg(palette::AQUA));
        }
        let weekly = self.head["weekly"]["left"].as_u64();
        let quota_color = |left: u64| {
            if left <= 15 {
                palette::PEACH
            } else {
                palette::AQUA
            }
        };
        if let Some(left) = weekly {
            right.push_span(" · ".dark_gray());
            right.push_span(format!("Weekly {left}% left").fg(quota_color(left)));
        } else if let Some(status) = self.head["weekly"]["status"].as_str() {
            right.push_span(format!(" · Usage {status}").gray());
        }
        if let (Some(used), Some(max)) = (
            self.head["context"]["used"].as_u64(),
            self.head["context"]["max"].as_u64().filter(|n| *n > 0),
        ) {
            let left = 100u64.saturating_sub(used * 100 / max);
            let ctx_color = if left <= 15 {
                palette::PEACH
            } else {
                palette::TEAL
            };
            right.push_span(" · ".dark_gray());
            right.push_span(format!("Context {left}% left").fg(ctx_color));
        }
        if right.width() + 28 > area.width as usize {
            right = Line::from(status_name.fg(status_color).bold());
            if let Some(left) = weekly {
                let quota = format!("Weekly {left}%");
                let qc = quota_color(left);
                if area.width as usize >= right.width() + quota.len() + 16 {
                    right.push_span(" · ".dark_gray());
                    right.push_span(quota.fg(qc));
                } else {
                    right = Line::from(quota.fg(qc));
                }
            }
        }
        let width = (right.width() as u16).min(area.width);
        let left = area.width.saturating_sub(width + 2);
        let mut label = Line::default();
        let mut effort = h("effort");
        let mut model = h("model");
        let agent = h("agent");
        let channel = h("channel");
        let active = self
            .command_states()
            .filter_map(|(name, on)| on.then_some(name))
            .collect::<Vec<_>>()
            .join(" · ");
        let mut room = left.saturating_sub(2) as usize;
        if !active.is_empty() {
            room = room.saturating_sub(active.width() + 3);
            if room < effort.width() + 2 {
                effort.clear();
            }
        }
        let show_agent = (model.is_empty() && room >= agent.width())
            || room >= agent.width() + effort.width() + 12;
        if show_agent {
            label.push_span(agent.fg(accent).bold());
        }
        let gap = if label.width() > 0 { 3 } else { 0 };
        let limit = room
            .saturating_sub(label.width() + gap + effort.width() + usize::from(!effort.is_empty()));
        if limit == 0 {
            model.clear();
        } else {
            model = clip(model, limit as u16, false);
        }
        for (part, color, separator) in [
            (model, palette::SAPPHIRE, " · "),
            (effort, palette::AQUA, " "),
            (active, palette::MINT, " · "),
            (channel, palette::TEAL, " · "),
        ] {
            if !part.is_empty() {
                if label.width() > 0 {
                    label.push_span(separator.dark_gray());
                }
                label.push_span(part.fg(color));
            }
        }
        f.render_widget(
            label,
            Rect {
                x: area.x + 2,
                width: left.saturating_sub(2),
                ..area
            },
        );
        f.render_widget(
            right.right_aligned(),
            Rect {
                x: area.right() - width,
                width,
                ..area
            },
        );
    }

    pub fn activity(&self, width: u16, accent: Color) -> Option<Line<'static>> {
        let start = self.head["since"].as_u64()?;
        let age = elapsed(start);
        let can_stop = self.head["canStop"] == true && width >= 38;
        let dur = duration(age);
        let time_width = 3 + dur.width() + if can_stop { 19 } else { 0 };
        let limit = width.saturating_sub(time_width as u16 + 2);
        let label = self.activity_label();
        let mut spans = vec![
            format!("{} ", spinner(age.into())).fg(accent),
            clip(label, limit, false).fg(palette::SAPPHIRE).bold(),
            format!(" ({dur}").gray(),
        ];
        if can_stop {
            spans.push(" · ".gray());
            spans.push("esc".fg(palette::SKY));
            spans.push(" to interrupt".gray());
        }
        spans.push(")".gray());
        Some(Line::from(spans))
    }

    pub fn details(&self, f: &mut Frame, area: Rect, trajectory: bool, accent: Color) {
        let w = area.width;
        let mut y = area.top();
        let mut line = |l: Line| {
            if y < area.bottom() {
                f.render_widget(l, Rect::new(area.x, y, w, 1));
                y += 1;
            }
        };
        let rule = || Line::from("─".repeat(w.into())).dark_gray();
        let tab = |name: &'static str, on: bool| {
            if on {
                format!("› {name}").bold().fg(accent)
            } else {
                format!("  {name}").gray()
            }
        };
        line(Line::from(vec![
            tab("Info", !trajectory),
            "  ".into(),
            tab("Trajectory", trajectory),
        ]));
        line(rule());
        if trajectory {
            let tools: Vec<_> = self
                .rows
                .iter()
                .rev()
                .filter(|r| r.kind == "tool" || r.kind == "error")
                .take(area.height.saturating_sub(2) as usize)
                .collect();
            if tools.is_empty() {
                line("No tool calls".gray().into());
            }
            for tool in tools.into_iter().rev() {
                let mark = if tool.failed || tool.kind == "error" {
                    "× ".red()
                } else if tool.done {
                    "✓ ".green()
                } else {
                    "• ".yellow()
                };
                line(Line::from(vec![
                    mark,
                    clip(clean(&tool.text).replace('\n', " "), w - 2, false).into(),
                ]));
            }
            return;
        }
        let head = &self.head;
        let stats = &head["stats"];
        let stat = |k: &str| stats[k].as_u64().unwrap_or(0);
        let pair = |label: &str, value: String| {
            let tail = label == "Workspace" || label == "Host";
            let value_color = if value.is_empty() {
                Color::DarkGray
            } else if value == "On" {
                palette::MINT
            } else {
                match label {
                    "Weekly limit" => palette::MINT,
                    "Resets in" | "Workspace" | "Channel" => palette::TEAL,
                    "Files changed" if value != "0" => palette::AQUA,
                    "Tokens/sec" => palette::SKY,
                    "Context" | "Host" | "Model" => palette::SAPPHIRE,
                    "Cached" | "Effort" => palette::AQUA,
                    "Agent" => accent,
                    "Diagnostics" => palette::PEACH,
                    "Version" => Color::Gray,
                    _ => Color::Reset,
                }
            };
            let label = clip(label.to_owned(), w.saturating_sub(5), false);
            let value = clip(
                if value.is_empty() {
                    "—".to_string()
                } else {
                    value
                },
                w - label.width() as u16 - 1,
                tail,
            );
            let gap = w as usize - label.width() - value.width();
            Line::from(vec![
                label.gray(),
                " ".repeat(gap).into(),
                value.fg(value_color),
            ])
        };
        let title = string(&head["title"]);
        let title = if title.is_empty() {
            string(&head["agent"])
        } else {
            title
        };
        line(clip(title, w, false).fg(palette::SAPPHIRE).bold().into());
        for (name, active) in self.command_states() {
            line(pair(name, if active { "On" } else { "Off" }.into()));
        }
        if let Some(left) = head["weekly"]["left"].as_u64() {
            line(pair("Weekly limit", format!("{left}% left")));
            if let Some(reset) = head["weekly"]["resetsAt"].as_u64() {
                let now = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_secs();
                let hours = (reset / 1000).saturating_sub(now).div_ceil(3600);
                line(pair(
                    "Resets in",
                    format!("{}d {}h", hours / 24, hours % 24),
                ));
            }
        } else if let Some(status) = head["weekly"]["status"].as_str() {
            line(pair("Usage", status.to_owned()));
        }
        if head["session"] == true {
            let ms = stat("elapsed") + stats["start"].as_u64().map(elapsed).unwrap_or(0);
            line(pair("Turns", stat("turns").to_string()));
            line(pair("Time", duration(ms)));
            line(pair("Steps", stat("steps").to_string()));
            line(pair("Files changed", stat("files").to_string()));
            let speed = stats["rate"]
                .as_f64()
                .map(|rate| format!("{rate:.1}"))
                .unwrap_or_default();
            line(pair("Tokens/sec", speed));
            if let (Some(used), Some(max)) = (
                head["context"]["used"].as_u64(),
                head["context"]["max"].as_u64().filter(|n| *n > 0),
            ) {
                let pct = used * 100 / max;
                let percent = if pct == 0 && used > 0 {
                    "<1".into()
                } else {
                    pct.to_string()
                };
                line(pair(
                    "Context",
                    format!("{percent}% {}/{}", units(used), units(max)),
                ));
                let len = (pct.min(100) * w as u64 / 100) as usize;
                line(Line::from(vec![
                    "━".repeat(len).fg(palette::SAPPHIRE),
                    "─".repeat(w as usize - len).dark_gray(),
                ]));
            }
            if stat("tokens") > 0 {
                let label = if stats["partial"] == true {
                    "Known tokens"
                } else {
                    "Tokens"
                };
                line(pair(label, units(stat("tokens"))));
                let input = stat("tokens").saturating_sub(stat("output"));
                if stat("cached") > 0 && input > 0 {
                    line(pair(
                        "Cached",
                        format!(
                            "{}% {}",
                            stat("cached") * 100 / input,
                            units(stat("cached"))
                        ),
                    ));
                }
            }
            line(rule());
        }
        for (label, key) in [
            ("Agent", "agent"),
            ("Workspace", "cwd"),
            ("Host", "host"),
            ("Channel", "channel"),
            ("Model", "model"),
            ("Effort", "effort"),
        ] {
            let mut value = string(&head[key]);
            if key == "channel" && value.is_empty() {
                value = string(&head["login"]);
            }
            line(pair(label, value));
        }
        line(pair("Permissions", string(&stats["mode"])));
        line(pair("Version", string(&stats["version"])));
        if let Some(n) = head["diagnostics"].as_u64().filter(|n| *n > 0) {
            line(pair("Diagnostics", format!("{n} · Enter")));
        }
    }
}
