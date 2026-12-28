use crate::{
    graphics::{Mode, Placement},
    palette, progress,
    viewer::Viewer,
};
use ratatui::prelude::*;
use serde_json::{Value, json};
use std::time::{Duration, Instant};

// tmux can discard entire batches of passthrough packets after accepting
// the write. A successful stdout flush therefore doesn't imply delivery.
#[derive(Default)]
struct FrameBudget {
    checked: Option<Instant>,
    hold_until: Option<Instant>,
    discarded: Option<u64>,
    max_side: Option<u32>,
}

impl FrameBudget {
    fn ready(&mut self, now: Instant, read_dropped: impl FnOnce() -> Option<u64>) -> bool {
        if self
            .checked
            .is_none_or(|last| now.duration_since(last) >= Duration::from_millis(500))
        {
            self.checked = Some(now);
            if let Some(bytes) = read_dropped() {
                self.observe(bytes, now);
            }
        }
        self.hold_until.is_none_or(|until| now >= until)
    }

    fn observe(&mut self, bytes: u64, now: Instant) {
        if self
            .discarded
            .replace(bytes)
            .is_some_and(|last| bytes > last)
        {
            // tmux stays in discard mode under continuous output. Leave the
            // current frame up while the queue drains, without blocking input.
            self.hold_until = Some(now + Duration::from_millis(300));
            self.max_side = Some(self.max_side.map_or(320, |n| (n / 2).max(128)));
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Motion {
    Gif,
    Video,
}

pub(super) fn motion(src: &str) -> Option<Motion> {
    let path = src.split(['?', '#']).next()?;
    let decoded = percent_encoding::percent_decode_str(path)
        .decode_utf8()
        .ok()?;
    match decoded.rsplit_once('.')?.1.to_ascii_lowercase().as_str() {
        "gif" => Some(Motion::Gif),
        "mp4" | "m4v" | "mov" | "webm" | "mkv" | "avi" | "3gp" => Some(Motion::Video),
        _ => None,
    }
}

pub(super) fn time(ms: u64) -> String {
    let s = ms / 1000;
    format!("{:02}:{:02}", s / 60, s % 60)
}

pub(super) struct Player {
    pub request: u64,
    pub kind: Motion,
    pub paused: bool,
    ended: bool,
    position: u64,
    duration: u64,
    image: Option<Viewer>,
    budget: FrameBudget,
    error: Option<String>,
}

impl Player {
    pub fn new(kind: Motion, duration: u64) -> Self {
        Self {
            kind,
            request: 0,
            paused: false,
            ended: false,
            position: 0,
            duration,
            image: None,
            budget: FrameBudget::default(),
            error: None,
        }
    }
    pub fn start(&mut self, id: u64, src: &str, draft: &Value, mode: Mode) -> Value {
        self.request = id;
        self.error = None;
        self.ended = false;
        json!({"action":"playback","op":"play","request":id,"draft":draft,"url":src,
            "offset":self.position,"gif":self.kind==Motion::Gif,"blocks":mode==Mode::Blocks,"paused":self.paused})
    }
    pub fn receive(&mut self, mut data: Value, mode: Mode, out: &mut Vec<Value>) {
        if data["request"] != self.request {
            return;
        }
        if let Some(error) = data["error"].as_str() {
            self.error = Some(error.to_owned());
        } else if data["ended"] == true {
            self.ended = true;
            self.position = self.duration.max(self.position);
        } else if let Value::String(png) = data["png"].take() {
            self.duration = data["duration"].as_u64().unwrap_or(self.duration);
            self.position = data["position"].as_u64().unwrap_or(0);
            let ready =
                mode != Mode::Tmux || self.budget.ready(Instant::now(), Mode::tmux_discarded);
            if ready
                || self.paused
                || self.duration.saturating_sub(self.position) <= 100 && self.duration > 0
            {
                self.image = Viewer::frame(png, mode, self.budget.max_side);
            }
            out.push(json!({"action":"playback","request":self.request,"op":"shown"}));
        }
    }
    pub fn toggle(&mut self, out: &mut Vec<Value>) {
        if self.ended || self.error.is_some() {
            self.position = 0;
            self.paused = false;
            self.request = 0;
        } else {
            self.paused = !self.paused;
            out.push(json!({"action":"playback","request":self.request,"op":"pause","paused":self.paused}));
        }
    }
    pub fn seek(&mut self, forward: bool) {
        let target = if forward {
            self.position + 5000
        } else {
            self.position.saturating_sub(5000)
        };
        self.position = if self.duration > 0 {
            target.min(self.duration.saturating_sub(100))
        } else {
            target
        };
        self.request = 0;
    }
    pub fn draw(&mut self, f: &mut Frame, images: &mut Vec<Placement>, page: &str, switch: bool) {
        let r = f.area();
        if r.height < 5 || r.width < 4 {
            return;
        }
        let w = r.width as usize;
        let y = r.bottom() - 3;
        if let Some(image) = &mut self.image {
            image.canvas(f, Rect::new(0, 0, r.width, r.height - 2), images);
        } else if self.error.is_none() {
            f.render_widget(
                Line::from("Loading…".fg(palette::SUBTEXT0)).centered(),
                Rect::new(0, y / 2, r.width, 1),
            );
        }
        let video = self.kind == Motion::Video;
        let title = if video { "Video" } else { "GIF" };
        let state = if self.ended {
            " · Ended"
        } else if self.paused {
            " · Paused"
        } else {
            ""
        };
        let right = if self.duration > 0 {
            format!(
                "{}% {}/{}",
                self.position.min(self.duration) * 100 / self.duration,
                time(self.position),
                time(self.duration)
            )
        } else {
            time(self.position)
        };
        let left = self
            .error
            .clone()
            .unwrap_or_else(|| format!("{title}{page}{state}"));
        let gap = w.saturating_sub(left.chars().count() + right.len());
        let color = if self.error.is_some() {
            palette::CORAL
        } else {
            palette::SUBTEXT0
        };
        let info = Line::from(vec![
            left.fg(color),
            " ".repeat(gap).into(),
            right.fg(palette::SKY),
        ]);
        f.render_widget(info, Rect::new(0, y, r.width, 1));
        f.render_widget(
            progress::bar(w, self.position, self.duration.max(1), palette::SAPPHIRE),
            Rect::new(0, y + 1, r.width, 1),
        );
        let toggle = if self.ended || self.error.is_some() {
            "replay"
        } else if self.paused {
            "play"
        } else {
            "pause"
        };
        let seek = if video { "h/l ±5s  " } else { "" };
        let cycle = if switch { "p/n switch  " } else { "" };
        let mut keys = format!("Space {toggle}  {seek}{cycle}q/m back");
        if keys.chars().count() > w {
            keys = format!(
                "Space  {}{}q/m",
                if video { "h/l  " } else { "" },
                if switch { "p/n  " } else { "" }
            );
        }
        f.render_widget(
            Line::from(palette::hint_spans(&keys)),
            Rect::new(0, y + 2, r.width, 1),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_new_tmux_drops_reduce_the_current_video_resolution() {
        let mut budget = FrameBudget::default();
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        assert!(budget.ready(start, || Some(10000)));
        assert!(budget.ready(at(500), || Some(10000)));
        assert_eq!(budget.max_side, None);
        assert!(!budget.ready(at(1000), || Some(15000)));
        assert_eq!(budget.max_side, Some(320));
        assert!(!budget.ready(at(1250), || panic!("sampled too soon")));
        assert!(budget.ready(at(1300), || panic!("sampled too soon")));
        assert!(budget.ready(at(1500), || Some(15000)));
        assert!(budget.ready(at(2000), || Some(0)));
        assert_eq!(budget.max_side, Some(320));
        assert!(!budget.ready(at(2500), || Some(500)));
        assert_eq!(budget.max_side, Some(160));
        assert!(!budget.ready(at(3000), || Some(800)));
        assert!(!budget.ready(at(3500), || Some(1600)));
        assert_eq!(budget.max_side, Some(128));
        assert_eq!(Player::new(Motion::Gif, 1000).budget.max_side, None);
    }
}
