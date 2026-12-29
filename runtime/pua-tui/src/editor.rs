use crossterm::event::{KeyCode::*, KeyEvent, KeyModifiers as Mod};
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;
#[derive(Default, Clone)]
pub struct Edit {
    pub text: String,
    pub pos: usize,
    pub images: Vec<crate::attachments::ImageMark>,
}
impl Edit {
    pub fn new(text: String) -> Self {
        Self {
            pos: text.len(),
            images: vec![],
            text,
        }
    }
    pub fn insert(&mut self, s: &str) {
        for m in &mut self.images {
            if m.start >= self.pos {
                m.start += s.len();
            }
        }
        self.text.insert_str(self.pos, s);
        self.pos += s.len();
    }
    fn back(&self) -> usize {
        if let Some(m) = self.images.iter().find(|m| m.end() == self.pos) {
            return m.start;
        }
        self.text[..self.pos]
            .grapheme_indices(true)
            .next_back()
            .map_or(0, |p| p.0)
    }
    fn next(&self) -> usize {
        if let Some(m) = self.images.iter().find(|m| m.start == self.pos) {
            return m.end();
        }
        self.pos
            + self.text[self.pos..]
                .graphemes(true)
                .next()
                .map_or(0, str::len)
    }
    fn line(&self) -> (usize, usize) {
        let start = self.text[..self.pos].rfind('\n').map_or(0, |i| i + 1);
        let end = self.pos
            + self.text[self.pos..]
                .find('\n')
                .unwrap_or(self.text.len() - self.pos);
        (start, end)
    }
    fn move_word(&mut self, forward: bool) {
        let mut word = None;
        loop {
            let to = if forward { self.next() } else { self.back() };
            if to == self.pos {
                break;
            }
            let unit = &self.text[to.min(self.pos)..to.max(self.pos)];
            if self.images.iter().any(|m| m.start == to.min(self.pos)) {
                if word.is_none() {
                    self.pos = to;
                }
                break;
            }
            let c = unit.chars().next().unwrap();
            let class = (!c.is_whitespace()).then_some(c.is_alphanumeric() || c == '_');
            if word.is_some() && word != class {
                break;
            }
            word = class;
            self.pos = to;
        }
    }
    pub fn key(&mut self, k: KeyEvent) {
        let ctrl = k.modifiers.contains(Mod::CONTROL);
        match k.code {
            Backspace => {
                let i = self.back();
                self.erase(i..self.pos);
            }
            Delete => {
                self.erase(self.pos..self.next());
            }
            Char('b') if ctrl => self.pos = self.back(),
            Char('f') if ctrl => self.pos = self.next(),
            Char('b' | 'f') if k.modifiers.contains(Mod::ALT) => {
                self.move_word(k.code == Char('f'))
            }
            Char('a') if ctrl => {
                if self.pos == self.line().0 {
                    self.pos = self.back();
                }
                self.pos = self.line().0;
            }
            Char('e') if ctrl => {
                if self.pos == self.line().1 {
                    self.pos = self.next();
                }
                self.pos = self.line().1;
            }
            Char('u') if ctrl => {
                let (start, end) = self.line();
                if start == end {
                    self.erase(self.back()..start);
                } else if self.pos == start {
                    self.pos = self.back();
                } else {
                    self.erase(start..self.pos);
                }
            }
            Char('w') if ctrl => {
                let mut p = self.text[..self.pos].trim_end().len();
                while p > 0 {
                    let c = self.text[..p].chars().next_back().unwrap();
                    if c.is_whitespace() {
                        break;
                    }
                    p -= c.len_utf8();
                }
                self.erase(p..self.pos);
            }
            Char('j') if ctrl => self.insert("\n"),
            Char(c) if !ctrl && !k.modifiers.contains(Mod::ALT) => self.insert(&c.to_string()),
            Left => self.pos = self.back(),
            Right => self.pos = self.next(),
            Home => self.pos = self.line().0,
            End => self.pos = self.line().1,
            Up | Down => {
                let (start, end) = self.line();
                let col = self.text[start..self.pos].width();
                let to = if k.code == Up && start > 0 {
                    self.text[..start - 1].rfind('\n').map_or(0, |i| i + 1)
                } else if k.code == Down && end < self.text.len() {
                    end + 1
                } else {
                    return;
                };
                self.pos = to;
                let mut x = 0;
                for g in self.text[to..]
                    .split('\n')
                    .next()
                    .unwrap_or("")
                    .graphemes(true)
                {
                    x += g.width();
                    if x > col {
                        break;
                    }
                    self.pos += g.len();
                }
                if let Some(m) = self
                    .images
                    .iter()
                    .find(|m| m.start < self.pos && self.pos < m.end())
                {
                    self.pos = m.start;
                }
            }
            _ => {}
        }
    }
    pub fn layout(
        &self,
        width: usize,
        secret: bool,
    ) -> (Vec<ratatui::text::Line<'static>>, usize, usize) {
        let mut lines = vec![];
        let mut text = String::new();
        let mut start = 0;
        let (mut x, mut cx, mut cy) = (0, 0, 0);
        for (i, g) in self.text.grapheme_indices(true) {
            let s = if secret { "•" } else { g };
            let size = s.width();
            let token = self
                .images
                .iter()
                .find(|m| m.start == i)
                .map_or(size, |m| m.label.len().min(width));
            if x + token > width && x > 0 {
                lines.push(self.styled(start, std::mem::take(&mut text)));
                start = i;
                x = 0;
            }
            if i <= self.pos {
                cx = x;
                cy = lines.len();
            }
            if s == "\n" {
                lines.push(self.styled(start, std::mem::take(&mut text)));
                start = i + g.len();
                x = 0;
            } else {
                text.push_str(s);
                x += size;
            }
        }
        if self.pos == self.text.len() {
            if x >= width {
                lines.push(self.styled(start, std::mem::take(&mut text)));
                start = self.text.len();
                x = 0;
            }
            cx = x;
            cy = lines.len();
        }
        lines.push(self.styled(start, text));
        (lines, cx, cy)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn repeated_line_motion_crosses_empty_lines_and_stops_at_edges() {
        let mut e = Edit::new("一二\n\nthree\n4".into());
        for pos in [14, 8, 7, 0, 0] {
            e.key(KeyEvent::new(Char('a'), Mod::CONTROL));
            assert_eq!(e.pos, pos);
        }
        for pos in [6, 7, 13, 15, 15] {
            e.key(KeyEvent::new(Char('e'), Mod::CONTROL));
            assert_eq!(e.pos, pos);
        }
    }
    #[test]
    fn ctrl_u_clears_one_line_then_removes_one_empty_line_at_a_time() {
        let mut e = Edit::new("第一行\n\nlast".into());
        let ctrl_u = KeyEvent::new(Char('u'), Mod::CONTROL);
        for remaining in ["第一行\n\n", "第一行\n", "第一行", "", ""] {
            e.key(ctrl_u);
            assert_eq!(e.text, remaining);
            assert_eq!(e.pos, remaining.len());
        }
    }
    #[test]
    fn ctrl_u_removes_a_middle_line_without_joining_its_neighbors() {
        let mut e = Edit::new("上行\n删除".into());
        let cursor = e.pos;
        e.insert("\n下行");
        e.attach(1, 1, Default::default());
        e.pos = cursor;
        let ctrl_u = KeyEvent::new(Char('u'), Mod::CONTROL);
        e.key(ctrl_u);
        assert_eq!(e.prompt(), "上行\n\n下行");
        e.key(ctrl_u);
        assert_eq!(e.prompt(), "上行\n下行");
        assert_eq!(e.pos, "上行".len());
        assert_eq!(e.image_offsets(), ["上行\n下行".len()]);
    }
    #[test]
    fn ctrl_u_preserves_the_suffix_and_attachments_outside_the_cut() {
        let mut e = Edit::new("前".into());
        e.attach(1, 1, Default::default());
        e.insert("\n删除");
        e.attach(2, 2, Default::default());
        let cursor = e.pos;
        e.insert("保留");
        e.attach(3, 3, Default::default());
        e.pos = cursor;
        let ctrl_u = KeyEvent::new(Char('u'), Mod::CONTROL);
        e.key(ctrl_u);
        assert_eq!(e.prompt(), "前\n保留");
        assert_eq!(e.image_ids(), [1, 3]);
        assert_eq!(e.image_offsets(), ["前".len(), "前\n保留".len()]);
        e.key(ctrl_u);
        assert_eq!(e.pos, e.images[0].end());
        assert_eq!(e.prompt(), "前\n保留");
    }
    #[test]
    fn character_and_word_motion_keep_graphemes_and_attachments_whole() {
        let mut e = Edit::new("中文\n".into());
        e.attach(1, 1, Default::default());
        let after = e.pos;
        e.insert(" hi_there! e\u{301}");
        e.key(KeyEvent::new(Char('b'), Mod::CONTROL));
        assert_eq!(&e.text[e.pos..], "e\u{301}");
        e.key(KeyEvent::new(Char('f'), Mod::CONTROL));
        let end = e.text.len();
        assert_eq!(e.pos, end);
        for pos in [end - 3, after + 9, after + 1, 7, 0] {
            e.key(KeyEvent::new(Char('b'), Mod::ALT));
            assert_eq!(e.pos, pos);
        }
        for pos in [6, after, after + 9, after + 10, end] {
            e.key(KeyEvent::new(Char('f'), Mod::ALT));
            assert_eq!(e.pos, pos);
        }
    }
    #[test]
    fn unicode_and_secrets() {
        let mut e = Edit::new("AB测试🍵".into());
        e.key(KeyEvent::new(Backspace, Mod::NONE));
        assert_eq!(
            e.layout(4, false),
            (vec![ratatui::text::Line::from("AB测"), "试".into()], 2, 1)
        );
        assert_eq!(e.layout(8, true).0[0].to_string(), "••••");
    }
}
