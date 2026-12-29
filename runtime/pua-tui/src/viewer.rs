use crate::{
    graphics::{Mode, Placement},
    palette,
};
use crossterm::event::{Event, KeyCode::*, KeyEventKind, MouseEventKind};
use pt_markdown::{
    CellSize,
    preview::{self, Action},
};
use ratatui::prelude::*;
use serde_json::{Value, json};

#[derive(Clone)]
pub struct Viewer(pub preview::Viewer);

impl Viewer {
    pub fn bytes(&self) -> usize {
        self.0.bytes()
    }
    pub fn new(data: String, mode: Mode) -> Option<Self> {
        preview::Viewer::image_base64(data, mode).map(Self)
    }
    pub fn frame(data: String, mode: Mode, max_side: Option<u32>) -> Option<Self> {
        preview::Viewer::frame_base64(data, mode, max_side).map(Self)
    }

    pub fn event(&mut self, event: Event, menu: &Value, out: &mut Vec<Value>) {
        let key = match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => k.code,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => Char('+'),
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => Char('-'),
            _ => return,
        };
        let id = &menu["id"];
        match key {
            Char('q' | 'm') => out.push(json!({"id":id,"cancel":true})),
            Char('c') => out.push(json!({"id":id,"step":"copy"})),
            Char('p' | 'n') if menu["gallery"] == true => {
                let step = if key == Char('p') { -1 } else { 1 };
                out.push(json!({"id":id,"step":step}));
            }
            _ => self.adjust(key),
        }
    }

    pub fn adjust(&mut self, key: crossterm::event::KeyCode) {
        self.0.adjust(match key {
            Char('+' | '=') => Action::ZoomIn,
            Char('-') => Action::ZoomOut,
            Char('0') => Action::Fit,
            Char('1') => Action::Actual,
            Char('h') => Action::Left,
            Char('l') => Action::Right,
            Char('k') | Up => Action::Up,
            Char('j') | Down => Action::Down,
            _ => return,
        });
    }

    pub fn draw(
        &mut self,
        f: &mut Frame,
        rect: Rect,
        gallery: bool,
        placements: &mut Vec<Placement>,
        cell: CellSize,
    ) {
        if rect.height < 2 || rect.width == 0 {
            return;
        }
        let size = self.canvas(f, rect, placements, cell);
        let switch = if gallery { "p/n switch  " } else { "" };
        let mode = if !self.0.is_graphic() {
            " · blocks"
        } else {
            ""
        };
        let mut hint = Line::from(format!("{size}{mode}   ").fg(palette::SAPPHIRE));
        let width = usize::from(rect.width);
        let mut keys = format!("+/- zoom  c copy  0 fit  1 actual  hjkl pan  {switch}q/m back");
        if hint.width() + keys.len() > width {
            hint = Line::from(format!("{size}   ").fg(palette::SAPPHIRE));
        }
        if hint.width() + keys.len() > width {
            keys = keys.replace("0 fit  1 actual  ", "");
        }
        if hint.width() + keys.len() > width {
            let switch = if gallery { "p/n " } else { "" };
            keys = format!("+/- c 0 1 hjkl {switch}q/m back");
        }
        if hint.width() + keys.len() > width {
            hint = Line::default();
        }
        hint.spans
            .extend(palette::hint_spans(if keys.len() <= width {
                &keys
            } else {
                "q/m back"
            }));
        f.render_widget(hint, Rect::new(rect.x, rect.bottom() - 1, rect.width, 1));
    }

    pub fn canvas(
        &mut self,
        f: &mut Frame,
        mut rect: Rect,
        placements: &mut Vec<Placement>,
        cell: CellSize,
    ) -> String {
        rect.height = rect.height.saturating_sub(1);
        self.0.canvas(f, rect, cell, placements)
    }
}
