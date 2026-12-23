use super::{Line, Lines, Row, Stylize, clean};
use crate::{palette, sessions::clip};
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

const COMMAND: Color = palette::SAPPHIRE;
const VERB: Color = palette::SKY;

fn shell_lines(text: &str, width: usize, lines: &mut Lines) {
    let mut line = Line::default();
    let mut command = true;
    for token in text.split_whitespace() {
        let operator = matches!(token, ";" | "|" | "&&" | "||" | "&" | "|&");
        let color = if operator {
            palette::AQUA
        } else if command {
            COMMAND
        } else {
            VERB
        };
        if !line.spans.is_empty() {
            if line.width() + 1 + token.width() > width {
                lines.push(line);
                if lines.len() >= 4 {
                    return;
                }
                line = Line::default();
            } else {
                line.push_span(" ");
            }
        }
        line.push_span(clip(token.to_owned(), width as u16, false).fg(color));
        command = operator;
    }
    lines.push(line);
}

impl Row {
    pub(super) fn tool_tree(&self, width: usize) -> Lines {
        let mut lines = Vec::new();
        let space = width.saturating_sub(5);
        if space > 0 {
            for summary in &self.summary {
                let text = clean(summary);
                if self.shell {
                    shell_lines(&text, space, &mut lines);
                } else {
                    let text = clip(text, space as u16, false);
                    let mut line = Line::default();
                    if let Some((mark @ ("A" | "D" | "M"), path)) = text.split_once("  ") {
                        let color = match mark {
                            "A" => Color::Green,
                            "D" => Color::Red,
                            _ => palette::AQUA,
                        };
                        line.push_span(format!("{mark}  ").fg(color));
                        line.push_span(path.to_owned().fg(palette::TEAL));
                    } else {
                        line.push_span(text.fg(palette::TEAL));
                    }
                    lines.push(line);
                }
                if lines.len() > 3 {
                    lines.truncate(2);
                    lines.push(Line::from("…".dark_gray()));
                    break;
                }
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
