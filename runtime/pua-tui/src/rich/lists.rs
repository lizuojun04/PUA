use super::{Lines, gap, palette, wrap_indented};
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

struct Level {
    number: Option<u64>,
    indent: usize,
    first_line: bool,
    nested: bool,
}

#[derive(Default)]
pub(super) struct Lists(Vec<Level>);

impl Lists {
    pub fn empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn start(&mut self, number: Option<u64>) {
        if let Some(parent) = self.0.last_mut() {
            parent.nested = true;
        }
        self.0.push(Level {
            number,
            indent: 0,
            first_line: true,
            nested: false,
        });
    }

    pub fn end(&mut self) {
        self.0.pop();
    }

    pub fn item(&mut self, out: &mut Lines, line: &mut Line<'static>, width: usize) {
        let (level, parents) = self.0.split_last_mut().unwrap();
        if parents.is_empty() && level.nested {
            gap(out);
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
        level.nested = false;
        line.push_span((" ".repeat(pad) + &marker).fg(palette::AQUA));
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
