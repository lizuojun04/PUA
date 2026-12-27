use super::{Lines, gap, palette, wrap_indented};
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

struct Level {
    number: Option<u64>,
    indent: usize,
    first_line: bool,
    starts: Vec<usize>,
}

#[derive(Default)]
pub(super) struct Lists(Vec<Level>);

impl Lists {
    pub fn empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn start(&mut self, number: Option<u64>) {
        self.0.push(Level {
            number,
            indent: 0,
            first_line: true,
            starts: Vec::new(),
        });
    }

    pub fn end(&mut self, out: &mut Lines) {
        let level = self.0.pop().unwrap();
        let starts = level.starts;
        if starts.len() < 2 || out.len() - starts[0] == starts.len() {
            return;
        }
        let mut body = out.split_off(starts[0]).into_iter();
        for pair in starts.windows(2) {
            out.extend(body.by_ref().take(pair[1] - pair[0]));
            gap(out);
        }
        out.extend(body);
    }

    pub fn item(&mut self, out: &mut Lines, line: &mut Line<'static>, width: usize) {
        let (level, parents) = self.0.split_last_mut().unwrap();
        if parents.is_empty() {
            level.starts.push(out.len());
        }
        let marker = if let Some(n) = &mut level.number {
            let text = format!("{n}. ");
            *n += 1;
            text
        } else {
            "• ".to_owned()
        };
        let pad = parents.last().map_or(0, |l| l.indent);
        level.indent = (pad + marker.width()).min(width.saturating_sub(2));
        level.first_line = true;
        line.push_span((" ".repeat(pad) + &marker).fg(palette::LIST_MARKER));
    }

    pub fn flush(&mut self, out: &mut Lines, line: &mut Line<'static>, width: usize) {
        if line.spans.is_empty() {
            return;
        }
        let mut text = std::mem::take(line);
        if let Some(level) = self.0.last_mut() {
            if !level.first_line {
                text.spans.insert(0, " ".repeat(level.indent).into());
            }
            level.first_line = false;
            out.extend(wrap_indented(text, width, level.indent));
        } else {
            out.push(text);
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::rich::markdown;
    use ratatui::prelude::*;

    #[test]
    fn long_and_explicit_continuations_follow_the_body_not_the_number() {
        let text = "10. heading\n    - 这里是一段很长的中文，换行应当对齐正文。  \n      continuation\n11. next";
        let lines = markdown(text, 20, "");
        assert!(lines.iter().all(|line| line.width() <= 20));
        let rows: Vec<_> = lines.iter().map(Line::to_string).collect();
        assert_eq!(rows[0], "10. heading");
        assert!(rows[1].starts_with("    • 这里"));
        assert!(
            rows[2..rows.len() - 2]
                .iter()
                .all(|s| s.starts_with("      ")),
            "{rows:?}"
        );
        assert_eq!(rows[rows.len() - 3], "      continuation");
        assert_eq!(rows[rows.len() - 2], "");
        assert_eq!(rows.last().unwrap(), "11. next");
    }

    #[test]
    fn tight_lists_remain_compact() {
        let lines = markdown("- first\n- second\n- third", 30, "");
        assert_eq!(lines.len(), 3);
    }
}

#[cfg(test)]
mod spacing_tests {
    use super::super::{Row, markdown};
    #[test]
    fn resize_reflows_all_siblings_in_both_directions() {
        for text in [
            "- first\n- middle item wraps\n- last",
            "1. first\n2. middle item wraps\n3. last",
        ] {
            let mut row = Row {
                kind: "assistant".into(),
                text: text.into(),
                ..Default::default()
            };
            for (width, expected) in [(50, 0), (13, 2), (50, 0)] {
                let lines = row.lines(width, false, "");
                let body = &lines[..lines.len() - 1];
                assert_eq!(body.iter().filter(|l| l.width() == 0).count(), expected);
                if expected == 2 {
                    assert_eq!(body[1].width(), 0);
                    assert_eq!(body[body.len() - 2].width(), 0);
                }
            }
        }
    }

    #[test]
    fn a_nested_or_multiline_item_separates_all_top_level_siblings_only() {
        for src in [
            "1. A\n2. B\n   - b1\n   - b2\n3. C",
            "1. A\n2. B  \n   continuation\n3. C",
            "1. A\n2. B\n3. C\n   - c1\n   - c2",
        ] {
            let lines = markdown(src, 50, "");
            assert_eq!(
                lines.iter().filter(|l| l.width() == 0).count(),
                2,
                "{lines:?}"
            );
            for marker in ["2.", "3."] {
                let index = lines
                    .iter()
                    .position(|l| l.to_string().starts_with(marker))
                    .unwrap();
                assert_eq!(lines[index - 1].width(), 0);
            }
        }
    }
}
