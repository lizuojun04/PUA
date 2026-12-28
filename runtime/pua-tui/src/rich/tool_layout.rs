use super::{Line, Lines, Row, Stylize, UnicodeSegmentation, UnicodeWidthStr, clean, wrap};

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
    pub fn new(
        text: &str,
        shell: bool,
        body: Option<&str>,
        progress: Option<&str>,
        image_label: Option<&str>,
    ) -> Self {
        let command = clean(text);
        let measured = if shell && command.split_once("  ").is_some_and(|(_, s)| !s.is_empty()) {
            command.strip_suffix('\n').unwrap_or(&command)
        } else {
            &command
        };
        let output: Vec<_> = progress
            .into_iter()
            .chain(body)
            .chain(image_label)
            .map(clean)
            .flat_map(|s| s.lines().map(str::to_owned).collect::<Vec<_>>())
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
        self.text_height() + 1
    }

    pub fn text_height(&self) -> usize {
        *self.ends.last().unwrap()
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
                Line::from(format!("  {}", self.output[row - headers])).gray()
            };
            self.wrapped = Some((row, wrap(line, self.width)));
        }
        self.wrapped.as_ref().unwrap().1[offset].clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        interaction_tests::{rows, screen},
        state::State,
    };
    use serde_json::json;

    #[test]
    fn result_images_fold_by_reference_per_group_and_load_only_when_expanded() {
        let mut state = State::default();
        let tool = |id: &str, name: &str| {
            json!({
                "kind":"tool","text":format!("read  {name}"),"done":true,"body":"output",
                "imageLabel":format!("Image · {name} · /images to preview"),"imageRefs":[id]
            })
        };
        state.receive(json!({"head":{"id":"chat","session":true},"commands":[],"rows":[
            tool("offscreen", "older.png"), {"kind":"assistant","text":"earlier\n".repeat(55)},
            {"kind":"thinking","text":"plan","duration":32000,"done":true},
            tool("a","14.png"), tool("b","14.png"), tool("a","14.png"),
            {"kind":"tool","name":"test","text":"test","done":true,"failed":true},
            {"kind":"assistant","text":"next reply"},tool("a","14.png")
        ]})).unwrap();
        let folded = rows(&screen(&mut state, 100, 43));
        assert!(
            folded
                .contains("Thinking · 32s · 4 tool calls · 2 images · 1 failed  ·  Ctrl+T expand"),
            "{folded}"
        );
        assert!(folded.contains("1 tool call · 1 image  ·  Ctrl+T expand"));
        assert!(!folded.contains("14.png") && state.out.is_empty());

        state.receive(json!({"toggle":true})).unwrap();
        let expanded = rows(&screen(&mut state, 100, 60));
        assert_eq!(
            expanded
                .matches("Image · 14.png · /images to preview")
                .count(),
            4,
            "{expanded}"
        );
        assert_eq!(expanded.matches("output").count(), 4);
        assert_eq!(
            state
                .out
                .iter()
                .map(|e| e["imageId"].as_str().unwrap())
                .collect::<Vec<_>>(),
            ["a", "b"]
        );
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
        for request in std::mem::take(&mut state.out) {
            state.receive(json!({"historyImage":{"draft":"chat","imageId":request["imageId"],"request":request["request"],"base64":png}})).unwrap();
        }
        let rendered = rows(&screen(&mut state, 100, 60));
        assert!(
            rendered.contains('▀') || !state.placements.is_empty(),
            "{rendered}"
        );
        assert!(rendered.contains("next reply") && rendered.contains("× test"));
        state.receive(json!({"toggle":true})).unwrap();
        assert_eq!(rows(&screen(&mut state, 100, 43)), folded);
        state.receive(json!({"toggle":true})).unwrap();
        screen(&mut state, 80, 40);
        assert!(state.out.is_empty());
    }

    #[test]
    fn live_result_images_do_not_expose_thumbnail_rows_until_expanded() {
        let mut state = State::default();
        state
            .receive(
                json!({"head":{"session":true,"id":"live","status":"Working"},"commands":[],"rows":[
                    {"kind":"tool","name":"read","text":"read"}
                ]}),
            )
            .unwrap();
        state
            .receive(
                json!({"edits":[[0,{"kind":"tool","name":"read","text":"read","done":true,
            "imageRefs":["a","b"],"imageLabel":"Images · a, b · /images to preview"}]]}),
            )
            .unwrap();
        let live = rows(&screen(&mut state, 80, 20));
        assert!(
            live.contains("read · done · 2 images") && !live.contains("/images"),
            "{live}"
        );
        assert!(state.out.is_empty());
        state
            .receive(json!({"edits":[[1,{"kind":"assistant","text":"answer"}]]}))
            .unwrap();
        let folded = rows(&screen(&mut state, 80, 20));
        assert!(folded.contains("1 tool call · 2 images") && folded.contains("answer"));
        assert!(state.out.is_empty());
    }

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
                image_refs: vec!["a".into(), "b".into()],
                image_label: Some("Images · 图片.png, preview.png · /images to preview".into()),
                ..Default::default()
            };
            for width in [80, 17, 42, 16, 19, 80] {
                let count = tool.height(width, true, "");
                let expected = tool.lines(width, true, "").clone();
                assert_eq!(count, expected.len());
                for (i, line) in expected.into_iter().enumerate().rev() {
                    assert_eq!(tool.transcript_line(width, true, i, ""), line);
                }
            }
        }
    }

    #[test]
    fn only_visible_commands_are_highlighted_and_resize_keeps_the_highlight() {
        let mut tool = ToolLayout::new(
            "shell  echo $HOME",
            true,
            Some("hidden\noutput"),
            None,
            None,
        );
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
