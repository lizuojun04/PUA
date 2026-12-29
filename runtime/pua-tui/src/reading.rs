use crate::state::State;
use crossterm::event::{Event, KeyCode::*, KeyEventKind, KeyModifiers as M, MouseEventKind};
use serde_json::json;

impl State {
    pub fn request_older(&mut self) {
        if self.head["older"] == true && !self.fetching_history {
            self.fetching_history = true;
            self.out
                .push(json!({"action":"olderHistory", "draft":self.head["id"]}));
        }
    }

    pub fn reading_event(&mut self, event: &Event) -> bool {
        if self.menu.is_some() || self.head["session"] != true {
            return false;
        }
        if let Event::Key(k) = event
            && k.kind != KeyEventKind::Release
            && k.code == F(1)
        {
            self.transcript.clear_block();
            self.reading = !self.reading;
            self.notice.clear();
            self.panels.focus = None;
            self.draft.scroll = self
                .reading
                .then_some(self.draft.scroll.unwrap_or(self.max_scroll));
            return true;
        }
        if !self.reading {
            return false;
        }
        if matches!(event, Event::Key(k) if k.kind != KeyEventKind::Release) {
            self.notice.clear();
        }
        match event {
            Event::Key(k) if k.kind != KeyEventKind::Release && self.panel_key(*k) => return true,
            Event::Mouse(m) if self.panel_mouse(*m) => return true,
            _ => {}
        }
        let page = self.page.max(1) as isize;
        let top = self.draft.scroll.unwrap_or(self.max_scroll);
        let delta = match event {
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => -3,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => 3,
            Event::Key(k) if k.kind != KeyEventKind::Release => match k.code {
                Esc | Char('q') => {
                    self.transcript.clear_block();
                    self.reading = false;
                    self.draft.scroll = None;
                    return true;
                }
                Char('t') if k.modifiers.contains(M::CONTROL) => {
                    self.expanded = !self.expanded;
                    return true;
                }
                Char('[' | ']') => {
                    if let Some(row) = self.transcript.prompt(top, k.code == Char(']')) {
                        self.transcript.clear_block();
                        self.draft.scroll = Some(row);
                        if row == 0 && k.code == Char('[') {
                            self.request_older();
                        }
                    } else if k.code == Char('[') {
                        self.request_older();
                    }
                    return true;
                }
                Char('{' | '}') if !k.modifiers.intersects(M::CONTROL | M::ALT) => {
                    let next = k.code == Char('}');
                    let anchor = if !next && top == self.max_scroll {
                        top + self.page.saturating_sub(1)
                    } else {
                        top
                    };
                    if let Some(start) = self.transcript.step_block(anchor, next) {
                        self.draft.scroll = Some(start);
                    } else {
                        if !next {
                            self.request_older();
                        }
                        self.notice = if next {
                            "No next code block"
                        } else {
                            "No previous code block"
                        }
                        .into();
                    }
                    return true;
                }
                Char('y') if k.modifiers.is_empty() => {
                    match self.transcript.copy_target(top, self.page) {
                        Ok(text) => self.out.push(json!({
                            "action":"copyBlock", "draft":self.head["id"], "text":text
                        })),
                        Err(hint) => self.notice = hint.into(),
                    }
                    return true;
                }
                Enter | Char('C' | 'i') if !k.modifiers.intersects(M::CONTROL | M::ALT) => {
                    if let Some(prompt) = self.transcript.prompt_row(top) {
                        let choice = match k.code {
                            Char('C') => Some("prompt"),
                            Char('i') => Some("images"),
                            _ => None,
                        };
                        self.out.push(json!({"action":"promptAction", "draft":self.head["id"], "prompt":prompt, "choice":choice}));
                    } else {
                        self.notice = "No prompt at this position".into();
                    }
                    return true;
                }
                Char('c') if k.modifiers.is_empty() => {
                    if let Some(prompt) = self.transcript.prompt_row(top) {
                        self.out.push(json!({
                            "action":"copy", "draft":self.head["id"], "prompt":prompt
                        }));
                    } else {
                        self.notice = "No prompt at this position".into();
                    }
                    return true;
                }
                Char('m') if k.modifiers.is_empty() => {
                    self.open_diagram(top);
                    return true;
                }
                Char('u') => -(page / 2).max(1),
                Char('d') => (page / 2).max(1),
                Up | Char('k') => -1,
                Down | Char('j') => 1,
                PageUp | Char('b') => -page,
                PageDown | Char('f') => page,
                Home | Char('g') => isize::MIN,
                End | Char('G') => {
                    self.transcript.clear_block();
                    self.draft.scroll = Some(self.max_scroll);
                    return true;
                }
                _ => return true,
            },
            _ => return true,
        };
        let target = top
            .saturating_add_signed(delta)
            .min(top.max(self.max_scroll));
        self.transcript.follow_scroll(target);
        self.draft.scroll = Some(target);
        if delta < 0 && target == 0 {
            self.request_older();
        }
        true
    }
}
