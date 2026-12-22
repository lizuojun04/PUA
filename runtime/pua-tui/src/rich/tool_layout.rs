use super::{Line, Lines, Row, Stylize, UnicodeSegmentation, UnicodeWidthStr, clean, wrap};

// Layout needs heights for the whole history, but only the viewport needs spans.
// A double-width grapheme can leave the last column of a wrapped line empty.
struct LineSize {
    columns: usize,
    cells: Vec<u8>,
}

impl LineSize {
    fn tool(text: &str) -> Self {
        let columns = 2 + text.width();
        let cells = if text.is_ascii() {
            Vec::new()
        } else {
            text.graphemes(true).map(|s| s.width() as u8).collect()
        };
        Self { columns, cells }
    }

    fn height(&self, width: usize) -> usize {
        if self.cells.is_empty() || self.columns <= width {
            return self.columns.div_ceil(width);
        }
        let (mut rows, mut col) = (1, 2);
        for &cell in &self.cells {
            let size = usize::from(cell);
            if col + size > width {
                rows += 1;
                col = 0;
            }
            col += size;
        }
        rows
    }
}
// Each row is replaced on a Host edit. Only the wrap positions change on resize.
pub(super) struct ToolLayout {
    command: String,
    highlighted: Option<Lines>,
    output: Vec<String>,
    sizes: Vec<LineSize>,
    ends: Vec<usize>,
    width: usize,
    wrapped: Option<(usize, Lines)>,
}

impl ToolLayout {
    pub fn new(text: &str, shell: bool, body: Option<&str>) -> Self {
        let command = clean(text);
        // Shell highlighting consumes the final newline in split_inclusive.
        let measured = if shell && command.split_once("  ").is_some_and(|(_, s)| !s.is_empty()) {
            command.strip_suffix('\n').unwrap_or(&command)
        } else {
            &command
        };
        let output: Vec<_> = clean(body.unwrap_or_default())
            .lines()
            .map(str::to_owned)
            .collect();
        let sizes = measured
            .split('\n')
            .chain(output.iter().map(String::as_str))
            .map(LineSize::tool)
            .collect();
        Self {
            command,
            highlighted: None,
            output,
            sizes,
            ends: vec![],
            width: 0,
            wrapped: None,
        }
    }

    pub fn height(&mut self, width: usize) -> usize {
        if self.width != width {
            self.width = width;
            self.wrapped = None;
            self.ends.clear();
            let mut end = 0;
            for size in &self.sizes {
                end += size.height(width);
                self.ends.push(end);
            }
        }
        self.ends.last().unwrap() + 1
    }

    pub fn line(&mut self, index: usize, shell: bool, done: bool, failed: bool) -> Line<'static> {
        let row = self.ends.partition_point(|&end| end <= index);
        if row == self.ends.len() {
            return Line::default();
        }
        let offset = if row == 0 {
            index
        } else {
            index - self.ends[row - 1]
        };
        if self.wrapped.as_ref().is_none_or(|(i, _)| *i != row) {
            let headers = self.sizes.len() - self.output.len();
            let line = if row < headers {
                self.highlighted
                    .get_or_insert_with(|| Row::expanded_tool(&self.command, shell, done, failed))
                    [row]
                    .clone()
            } else {
                Line::from(format!("  {}", self.output[row - headers])).dark_gray()
            };
            self.wrapped = Some((row, wrap(line, self.width)));
        }
        self.wrapped.as_ref().unwrap().1[offset].clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn viewport_matches_full_render_across_resizes() {
        for (shell, command) in [
            (true, "shell  printf '中文⚠️ test'\n\necho \"$HOME/path\"\n"),
            (true, "sh  \n"),
            (false, "read  配置文件\n\n"),
            (false, ""),
        ] {
            let mut tool = Row {
                kind: "tool".into(),
                text: command.into(),
                done: true,
                shell,
                body: Some("abc\txyz\r\n\n路径👩‍💻测试/e\u{301} 🐱🐱🐱🐱\n".repeat(10)),
                ..Default::default()
            };
            for width in [80, 17, 42, 16, 19, 80] {
                let count = tool.height(width, true);
                let expected = tool.lines(width, true).clone();
                assert_eq!(count, expected.len());
                for (i, line) in expected.into_iter().enumerate().rev() {
                    assert_eq!(tool.transcript_line(width, true, i), line);
                }
            }
        }
    }

    #[test]
    fn only_visible_commands_are_highlighted_and_resize_keeps_the_highlight() {
        let mut tool = ToolLayout::new("shell  echo $HOME", true, Some("hidden\noutput"));
        assert_eq!(tool.height(80), 4);
        assert_eq!(tool.line(2, true, true, false).to_string(), "  output");
        assert!(tool.highlighted.is_none());
        tool.line(0, true, true, false);
        let original = tool.highlighted.as_ref().unwrap().as_ptr();
        assert_eq!(tool.height(16), 5);
        tool.line(1, true, true, false);
        assert_eq!(tool.highlighted.as_ref().unwrap().as_ptr(), original);
    }
}
