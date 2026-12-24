use crate::palette;
use crossterm::event::{
    Event, KeyCode::*, KeyEventKind, KeyModifiers, MouseButton, MouseEventKind,
};
use ratatui::{
    prelude::*,
    widgets::{Block, BorderType, Clear},
};
use unicode_width::UnicodeWidthStr;

#[derive(Default)]
pub struct Interrupt {
    stop: bool,
    rows: [Rect; 2],
}

impl Interrupt {
    pub fn event(&mut self, event: Event) -> Option<bool> {
        match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => match k.code {
                Esc | Char('h' | 'n') => return Some(false),
                Char('c') if k.modifiers.contains(KeyModifiers::CONTROL) => return Some(false),
                Enter => return Some(self.stop),
                Up | Down | Tab | BackTab | Char('j' | 'k') => self.stop = !self.stop,
                _ => {}
            },
            Event::Mouse(m) if m.kind == MouseEventKind::Down(MouseButton::Left) => {
                return self
                    .rows
                    .iter()
                    .position(|r| r.contains((m.column, m.row).into()))
                    .map(|i| i == 1);
            }
            _ => {}
        }
        None
    }

    pub fn draw(&mut self, f: &mut Frame, accent: Color) -> Rect {
        let a = f.area();
        let w = a.width.min(46);
        let h = a.height.min(7);
        let area = Rect::new((a.width - w) / 2, (a.height - h) / 2, w, h);
        if area.x > 0 {
            for y in area.top()..area.bottom() {
                let cell = &mut f.buffer_mut()[(area.x - 1, y)];
                if cell.symbol().width() > 1 {
                    cell.reset();
                }
            }
        }
        f.render_widget(Clear, area);
        f.render_widget(
            Block::bordered()
                .border_type(BorderType::Rounded)
                .border_style(palette::SAPPHIRE)
                .title(" Interrupt turn? ".fg(accent).bold()),
            area,
        );
        let row = |dy| Rect::new(area.x + 2, area.y + dy, w - 4, 1);
        for (i, (label, color)) in [("Keep running", accent), ("Interrupt", palette::CORAL)]
            .into_iter()
            .enumerate()
        {
            let rect = row(h - 5 + i as u16);
            self.rows[i] = rect;
            let text = if self.stop == (i == 1) {
                palette::select_row(f, rect);
                format!("› {label}").fg(color).bold()
            } else {
                format!("  {label}").fg(palette::TEXT)
            };
            f.render_widget(text, rect);
        }
        let hint = if w >= 40 {
            "↑↓ choose   Enter select   Esc back"
        } else if w >= 29 {
            "Enter select   Esc back"
        } else {
            "↑↓   Enter   Esc"
        };
        f.render_widget(Line::from(palette::hint_spans(hint)), row(h - 2));
        area
    }
}
