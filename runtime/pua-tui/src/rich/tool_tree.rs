use super::{Line, Lines, Row, Stylize, clean};
use crate::{palette, sessions::clip};
use ratatui::prelude::*;

const COMMAND: Color = palette::SAPPHIRE;
const VERB: Color = palette::MINT;

fn shell_line(text: &str) -> Line<'static> {
    let mut line = Line::default();
    let mut command = true;
    let body = text.strip_suffix('…').unwrap_or(text);
    for token in body.split_inclusive(' ') {
        let operator = matches!(token.trim_end(), ";" | "|" | "&&" | "||" | "&" | "|&");
        let color = if operator {
            palette::SKY
        } else if command {
            COMMAND
        } else {
            VERB
        };
        line.push_span(token.to_owned().fg(color));
        command = operator;
    }
    if body.len() < text.len() {
        line.push_span("…".fg(palette::SUBTEXT1).bold());
    }
    line
}

impl Row {
    pub(super) fn tool_tree(&self, width: usize) -> Lines {
        let mut lines = Vec::new();
        let space = width.saturating_sub(5);
        if space > 0 {
            for summary in &self.summary {
                let text = clip(clean(summary), space as u16, false);
                if self.shell {
                    lines.push(shell_line(&text));
                    continue;
                }
                if lines.len() == 2 && self.summary.len() > 3 {
                    lines.push(Line::from("…".dark_gray()));
                    break;
                }
                let mut line = Line::default();
                if let Some((mark @ ("A" | "D" | "M"), path)) = text.split_once("  ") {
                    let color = match mark {
                        "A" => Color::Green,
                        "D" => Color::Red,
                        _ => palette::SKY,
                    };
                    line.push_span(format!("{mark}  ").fg(color));
                    line.push_span(path.to_owned().fg(palette::MINT));
                } else {
                    line.push_span(text.fg(palette::MINT));
                }
                lines.push(line);
            }
        }
        let count = lines.len();
        for (i, line) in lines.iter_mut().enumerate() {
            let branch = if i + 1 == count {
                "  └─ "
            } else {
                "  ├─ "
            };
            line.spans.insert(0, branch.dark_gray());
        }
        lines.insert(0, self.tool_line());
        lines
    }
}

#[test]
fn shell_groups_keep_one_branch_each_across_resizes() {
    let mut row = Row {
        kind: "tool".into(),
        shell: true,
        summary: [
            "git status | head",
            "cargo test",
            "npm test",
            "python3",
            "ls",
        ]
        .map(String::from)
        .into(),
        ..Default::default()
    };
    for width in [30, 15, 6, 30] {
        let lines = row.lines(width, false, "");
        assert_eq!(lines.len(), 6);
        assert!(lines[1..].iter().all(|line| line.width() <= width));
        match width {
            6 => assert_eq!(lines[5].to_string(), "  └─ …"),
            15 => {
                assert_eq!(lines[1].to_string(), "  ├─ git statu…");
                assert_eq!(lines[2].to_string(), "  ├─ cargo test");
                assert_eq!(lines[5].to_string(), "  └─ ls");
            }
            _ => assert_eq!(lines[1].to_string(), "  ├─ git status | head"),
        }
    }
}
