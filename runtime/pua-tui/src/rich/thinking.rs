use super::{Lines, Row, clean, wrap};
use crate::{
    details::{duration, elapsed},
    palette,
};
use ratatui::prelude::*;

#[derive(Default)]
pub(super) struct Layout {
    width: usize,
    bytes: usize,
    lines: Lines,
    visible: std::ops::Range<usize>,
}

impl Layout {
    fn update(&mut self, text: &str, width: usize, expanded: bool) {
        if self.width != width {
            self.lines.clear();
            self.bytes = 0;
            self.width = width;
        }
        if self.bytes < text.len() {
            let mut tail = self.lines.pop().unwrap_or_default().to_string();
            tail.push_str(&clean(&text[self.bytes..]));
            self.bytes = text.len();
            for line in tail.split('\n') {
                self.lines.extend(wrap(Line::from(line.to_owned()), width));
            }
        }
        let end = self
            .lines
            .iter()
            .rposition(|l| l.width() > 0)
            .map_or(0, |i| i + 1);
        self.visible = if expanded {
            0..end
        } else {
            end.saturating_sub(3)..end
        };
    }
}

impl Row {
    pub(super) fn thinking_height(&mut self, width: usize, expanded: bool) -> usize {
        if self.done && !expanded {
            self.thinking_layout = None;
            return 2;
        }
        let layout = self.thinking_layout.get_or_insert_with(Default::default);
        layout.update(&self.text, width.saturating_sub(4).max(1), expanded);
        layout.visible.len() + 2
    }

    pub(super) fn thinking_line(&self, index: usize) -> Line<'static> {
        if index == 0 {
            let mark = if self.failed {
                "× ".red()
            } else if self.done {
                "✓ ".green()
            } else {
                "󰔟 ".cyan()
            };
            let mut line = Line::from(vec![mark, "Thinking".fg(palette::SAPPHIRE).bold()]);
            if let Some(ms) = self.duration.or_else(|| self.since.map(elapsed)) {
                line.push_span(" · ".dark_gray());
                line.push_span(duration(ms).fg(palette::AQUA));
            }
            return line;
        }
        let Some(layout) = &self.thinking_layout else {
            return Line::default();
        };
        let body = &layout.lines[layout.visible.clone()];
        if index > body.len() {
            return Line::default();
        }
        let branch = if index == body.len() {
            "  ╰ "
        } else {
            "  │ "
        };
        let mut line = body[index - 1].clone().fg(palette::SUBTEXT0);
        line.spans.insert(0, branch.dark_gray());
        line
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn incremental_wrapping_matches_full_text_after_resize() {
        let mut stream = Layout::default();
        let mut text = String::new();
        for i in 0..1200 {
            let width = [18, 75, 35][i / 400];
            text.push_str(["line ", "中文", "👩‍💻", "e\u{301}", "\t", "result\n"][i % 6]);
            stream.update(&text, width, false);
            assert!(stream.visible.len() <= 3);
            if i % 97 == 0 || i == 1199 {
                let mut all = Layout::default();
                all.update(&text, width, true);
                assert_eq!(stream.lines, all.lines);
                assert_eq!(stream.visible.end, all.visible.end);
            }
        }
    }
}
