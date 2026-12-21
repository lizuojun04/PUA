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
            Char('a') if ctrl => self.pos = self.line().0,
            Char('e') if ctrl => self.pos = self.line().1,
            Char('u') if ctrl => {
                self.erase(0..self.pos);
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
