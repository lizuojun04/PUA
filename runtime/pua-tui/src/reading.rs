use crate::state::State;
use crossterm::event::{Event, KeyCode::*, KeyEventKind, KeyModifiers as M, MouseEventKind};
use std::{env, process::Command};

const READ_KEY: &str = "1b 5b 32 34 3b 36 7e";

// tmux scrolls every column of its saved grid. Redirect only a bare copy-mode
// request in this pane, leaving bindings, mouse selection and copy-mode -u alone.
pub struct CopyHook {
    pane: String,
    key: String,
    active: bool,
}

impl CopyHook {
    pub fn new() -> Option<Self> {
        let pane = env::var("TMUX_PANE").ok()?;
        pane.strip_prefix('%')?.parse::<u32>().ok()?;
        let key = format!("after-copy-mode[{}]", std::process::id());
        let current = Command::new("tmux")
            .args(["show-options", "-A", "-t", &pane, "after-copy-mode"])
            .output()
            .ok()?;
        // after-copy-mode is session-scoped even with -p. Other PUA panes
        // can each have an entry, but never shadow a user's own hook.
        let hooks = String::from_utf8_lossy(&current.stdout);
        if !current.status.success()
            || hooks.lines().any(|line| {
                line != "after-copy-mode" && (!line.contains(READ_KEY) || line.starts_with(&key))
            })
        {
            return None;
        }
        Some(Self {
            pane,
            key,
            active: false,
        })
    }

    pub fn enable(&mut self, on: bool) {
        if self.active == on {
            return;
        }
        let mut cmd = Command::new("tmux");
        cmd.arg("set-hook");
        if !on {
            cmd.arg("-u");
        }
        cmd.args(["-t", &self.pane, &self.key]);
        if on {
            // CSI 24;6~ is Ctrl+Shift+F12. Sending it via the PTY orders entry
            // before subsequent paging keys without introducing a shell process.
            let pane = &self.pane;
            let condition = "#{&&:#{==:#{pane_id},PANE},#{&&:#{==:#{hook_arguments},},#{==:#{pane_mode},copy-mode}}}".replace("PANE", pane);
            cmd.arg(format!("if-shell -F '{condition}' {{ send-keys -X -t {pane} cancel ; send-keys -t {pane} -H {READ_KEY} }}"));
        }
        self.active = cmd.output().is_ok_and(|r| r.status.success()) && on;
    }
}
impl Drop for CopyHook {
    fn drop(&mut self) {
        self.enable(false);
    }
}

impl State {
    pub fn reading_event(&mut self, event: &Event) -> bool {
        if self.menu.is_some() || self.head["session"] != true {
            return false;
        }
        if let Event::Key(k) = event
            && k.kind != KeyEventKind::Release
            && k.code == F(12)
            && k.modifiers == M::CONTROL | M::SHIFT
        {
            self.reading = true;
            self.draft.scroll.get_or_insert(self.max_scroll);
            return true;
        }
        if !self.reading {
            return false;
        }
        let page = self.page.max(1) as isize;
        let delta = match event {
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => -3,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => 3,
            Event::Key(k) if k.kind != KeyEventKind::Release => {
                let ctrl = k.modifiers.contains(M::CONTROL);
                match k.code {
                    Esc | Char('q') => {
                        self.reading = false;
                        self.draft.scroll = None;
                        return true;
                    }
                    Char('v' | '[' | ' ') => {
                        if let Ok(pane) = env::var("TMUX_PANE") {
                            let _ = Command::new("tmux")
                                .args(["copy-mode", "-t", &pane])
                                .output();
                        }
                        return true;
                    }
                    Char('t') if ctrl => {
                        self.expanded = !self.expanded;
                        return true;
                    }
                    Char('p') if ctrl => -1,
                    Char('n') if ctrl => 1,
                    Char('u') if ctrl => -(page / 2).max(1),
                    Char('d') if ctrl => (page / 2).max(1),
                    Up | Char('k') => -1,
                    Down | Char('j') => 1,
                    PageUp | Char('b') => -page,
                    PageDown | Char('f') => page,
                    Home | Char('g') => isize::MIN,
                    End | Char('G') => isize::MAX,
                    _ => return true,
                }
            }
            _ => return true,
        };
        let top = self
            .draft
            .scroll
            .unwrap_or(self.max_scroll)
            .min(self.max_scroll);
        self.draft.scroll = Some(top.saturating_add_signed(delta).min(self.max_scroll));
        true
    }
}
