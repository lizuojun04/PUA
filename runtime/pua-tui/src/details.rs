use crate::{
    rich::clean,
    sessions::clip,
    state::{State, string},
};
use ratatui::prelude::*;
use std::time::{SystemTime, UNIX_EPOCH};
use unicode_width::UnicodeWidthStr;

fn elapsed(start: u64) -> u64 {
    (SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64)
        .saturating_sub(start)
}
fn duration(ms: u64) -> String {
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

impl State {
    pub fn activity(&self, width: u16, accent: Color) -> Option<Line<'static>> {
        let start = self.head["since"].as_u64()?;
        let age = elapsed(start);
        let status = string(&self.head["status"]);
        let tool = string(&self.head["stats"]["tool"]);
        let stop = if self.head["canStop"] == true && width >= 38 {
            " · esc to interrupt"
        } else {
            ""
        };
        let time = format!(" ({}{stop})", duration(age));
        let limit = width.saturating_sub(time.width() as u16 + 2);
        let label = if !tool.is_empty() && status == "Working" {
            format!("{status} · {tool}")
        } else {
            status
        };
        let spinner = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];
        Some(Line::from(vec![
            format!("{} ", spinner[(age / 120 % 10) as usize]).fg(accent),
            clip(label, limit, false).bold(),
            time.dark_gray(),
        ]))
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
                format!("  {name}").dark_gray()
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
                line("No tool calls".dark_gray().into());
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
        let pair = |label: &'static str, value: String| {
            let value = clip(
                if value.is_empty() {
                    "—".to_string()
                } else {
                    value
                },
                w - label.len() as u16 - 1,
                label == "Workspace" || label == "Host",
            );
            let gap = w as usize - label.len() - value.width();
            Line::from(vec![
                label.dark_gray(),
                " ".repeat(gap).into(),
                value.into(),
            ])
        };
        let title = string(&head["title"]);
        let title = if title.is_empty() {
            string(&head["agent"])
        } else {
            title
        };
        line(clip(title, w, false).bold().into());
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
                    "━".repeat(len).fg(accent),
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
