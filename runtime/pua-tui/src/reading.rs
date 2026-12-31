use crate::state::State;
use crossterm::event::{
    Event, KeyCode::*, KeyEvent, KeyEventKind, KeyModifiers as M, MouseEventKind,
};
use serde_json::json;

#[derive(Default)]
pub struct Prefix {
    count: isize,
    key: Option<char>,
}

impl State {
    pub fn request_older(&mut self) {
        if self.head["older"] == true && !self.fetching_history {
            self.fetching_history = true;
            self.out
                .push(json!({"action":"olderHistory", "draft":self.head["id"]}));
        }
    }

    fn close_reader(&mut self) {
        self.read_keys = Prefix::default();
        self.transcript.selection.clear();
        self.reading = false;
        self.draft.scroll = None;
    }

    fn jump_prompt(&mut self, next: bool, top: usize) {
        let pos = self.transcript.selection.position().unwrap_or(top);
        if let Some(row) = self.transcript.prompt(pos, next) {
            self.transcript.selection.jump_to_line(row);
            self.draft.scroll = Some(row);
        } else if !next {
            self.request_older();
        }
        if !next && self.draft.scroll == Some(0) {
            self.request_older();
        }
    }

    fn copy_reply(&mut self, top: usize) {
        let pos = self.transcript.selection.position().unwrap_or(top);
        if let Some(prompt) = self.transcript.prompt_row(pos) {
            self.out
                .push(json!({"action":"copy", "draft":self.head["id"], "prompt":prompt}));
        } else {
            self.notice = "No prompt at this position".into();
        }
    }

    pub(crate) fn selected_prompt(&self) -> Option<usize> {
        let index = self.transcript.selected_row()?;
        (self.transcript.selection.count() == 1
            && matches!(self.rows[index].kind.as_str(), "user" | "goal"))
        .then_some(index)
    }

    fn copy_blocks(&mut self) {
        if let Some(prompt) = self.selected_prompt() {
            self.out.push(json!({"action":"promptAction","draft":self.head["id"],"prompt":prompt,"choice":"prompt"}));
        } else {
            let text = self.transcript.copy_selection(&self.rows);
            self.out.push(json!({"action":"copyBlock","draft":self.head["id"], "text":text, "selection":true}));
        }
    }

    fn read_key(&mut self, key: KeyEvent) {
        let prefix = std::mem::take(&mut self.read_keys);
        let top = self.draft.scroll.unwrap_or(self.max_scroll);
        let page = self.page.max(1);
        let active = self.transcript.selection.active();
        if key.modifiers.intersects(M::CONTROL | M::ALT) {
            if key.code == Char('t') && key.modifiers == M::CONTROL {
                self.expanded = !self.expanded;
            }
            return;
        }
        let n = prefix.count.max(1);
        match key.code {
            Esc | Char('q') => {
                if self.transcript.selection.visual() {
                    self.transcript.selection.toggle_visual();
                } else if active {
                    self.transcript.selection.clear();
                } else {
                    self.close_reader();
                }
            }
            Char('[' | ']') => self.jump_prompt(key.code == Char(']'), top),
            Char('c') => self.copy_reply(top),
            Char('i' | 'v') if !active => {
                if !self
                    .transcript
                    .selection
                    .enter(top, page, key.code == Char('v'))
                {
                    self.notice = "No blocks to select".into();
                }
            }
            Char('v') => self.transcript.selection.toggle_visual(),
            Char('y') if active => {
                self.copy_blocks();
                self.transcript.selection.after_copy();
            }
            Enter => {
                if let Some(prompt) = self.selected_prompt() {
                    self.out.push(
                        json!({"action":"promptAction","draft":self.head["id"],"prompt":prompt}),
                    );
                }
            }
            Char('m') => {
                if let Some(i) = self.selected_prompt()
                    && !self.rows[i].image_refs.is_empty()
                {
                    self.out.push(json!({"action":"promptAction","draft":self.head["id"],"prompt":i,"choice":"images"}));
                } else {
                    self.open_diagram(top);
                }
            }
            Char(d @ '0'..='9') => {
                self.read_keys.count = prefix
                    .count
                    .saturating_mul(10)
                    .saturating_add((d as u8 - b'0') as isize);
            }
            Char('g') if prefix.key != Some('g') => self.read_keys.key = Some('g'),
            Char('z') if active && prefix.key != Some('z') => self.read_keys.key = Some('z'),
            Char('z') if active => {
                self.draft.scroll = Some(self.transcript.selection.scroll(top, page, 0, true));
            }
            Home | End | Char('g' | 'G') => {
                let last = matches!(key.code, End | Char('G'));
                if active {
                    self.transcript.selection.set_end(last);
                }
                self.draft.scroll = Some(if last { self.max_scroll } else { 0 });
                if !last {
                    self.request_older();
                }
            }
            Up | Down | Char('k' | 'j') if active => {
                let back = matches!(key.code, Up | Char('k'));
                self.transcript.selection.step(if back { -n } else { n });
                let start = self.transcript.selection.scroll(top, page, 0, false);
                self.draft.scroll = Some(start);
                if back && start == 0 {
                    self.request_older();
                }
            }
            _ => {
                let delta = match key.code {
                    Char('u') => -((page / 2).max(1) as isize),
                    Char('d') => (page / 2).max(1) as isize,
                    Char('k') | Up => -1,
                    Char('j') | Down => 1,
                    PageUp | Char('b') => -(page as isize),
                    PageDown | Char('f') => page as isize,
                    _ => return,
                };
                self.read_scroll(delta.saturating_mul(n).clamp(
                    -(self.transcript.selection.height as isize),
                    self.transcript.selection.height as isize,
                ));
            }
        }
    }

    fn read_scroll(&mut self, delta: isize) {
        let top = self.draft.scroll.unwrap_or(self.max_scroll);
        let target = if self.transcript.selection.active() {
            self.transcript
                .selection
                .scroll(top, self.page, delta, false)
        } else {
            top.saturating_add_signed(delta)
                .min(top.max(self.max_scroll))
        };
        self.draft.scroll = Some(target);
        if delta < 0 && target == 0 {
            self.request_older();
        }
    }

    pub fn reading_event(&mut self, event: &Event) -> bool {
        if self.menu.is_some() || self.head["session"] != true {
            return false;
        }
        if matches!(event,Event::Key(k) if k.kind!=KeyEventKind::Release&&k.code==F(1)) {
            self.notice.clear();
            self.panels.focus = None;
            if self.reading {
                self.close_reader();
            } else {
                self.reading = true;
            }
            return true;
        }
        if !self.reading {
            return false;
        }
        match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => {
                self.notice.clear();
                if self.panel_key(*k) {
                    self.read_keys = Prefix::default();
                } else {
                    self.read_key(*k);
                }
            }
            Event::Mouse(m) if self.panel_mouse(*m) => {}
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => self.read_scroll(-3),
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => self.read_scroll(3),
            _ => {}
        }
        true
    }

    pub fn read_bar(
        &self,
        width: u16,
        start: usize,
        len: usize,
        accent: ratatui::style::Color,
    ) -> ratatui::text::Line<'static> {
        use ratatui::prelude::*;
        let selection = &self.transcript.selection;
        let (label, hints) = if selection.visual() {
            (
                format!("VISUAL · {}", selection.count()),
                &[
                    "j/k extend",
                    "y copy",
                    "v block",
                    "zz center",
                    "m preview",
                    "c reply",
                    "[/] prompt",
                ][..],
            )
        } else if selection.active() {
            let action = if self.selected_prompt().is_some() {
                "Enter actions"
            } else {
                "zz center"
            };
            (
                "BLOCK".into(),
                &[
                    "j/k move",
                    "v visual",
                    "y copy",
                    action,
                    "m preview",
                    "c reply",
                    "[/] prompt",
                ][..],
            )
        } else {
            (
                if width < 32 {
                    "READ".into()
                } else {
                    format!("READ  {}/{}", (start + 1).min(len), len)
                },
                &[
                    "i block",
                    "v visual",
                    "[/] prompt",
                    "c reply",
                    "m preview",
                    "b/f page",
                    "gg/G ends",
                ][..],
            )
        };
        let mut spans = vec![label.fg(accent).bold()];
        let mut room = usize::from(width).saturating_sub(spans[0].width() + 8);
        for &hint in hints {
            if room < hint.len() + 3 {
                continue;
            }
            spans.push(" · ".dark_gray());
            spans.extend(crate::palette::hint_spans(hint));
            room -= hint.len() + 3;
        }
        spans.push("  ".into());
        spans.extend(crate::palette::hint_spans("q back"));
        Line::from(spans)
    }
}
