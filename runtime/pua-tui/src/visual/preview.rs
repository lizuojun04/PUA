use super::{Art, Kind, State};
use crate::{graphics::Placement, palette, rich::Lines, viewer::Viewer};
use crossterm::event::{Event, KeyCode::*, KeyEventKind, MouseEventKind};
use ratatui::{prelude::*, widgets::Paragraph};
use std::sync::Arc;

pub struct Preview {
    index: usize,
    count: usize,
    kind: Kind,
    source: Arc<str>,
    show_source: bool,
    image: Option<Viewer>,
    text: Lines,
    scroll: (u16, u16),
}

impl State {
    pub fn open_diagram(&mut self, index: usize) {
        let Some(&(i, k)) = self.visual.visible.get(index) else {
            self.notice = "No formula, image or diagram in view".into();
            return;
        };
        let Some(d) = self.rows.get(i).and_then(|r| r.diagrams.get(k)) else {
            return;
        };
        let (image, text) = match &d.art {
            Some(Art::Image(texture, w, h)) => {
                (Some(Viewer::graphic(texture.clone(), *w, *h)), vec![])
            }
            Some(Art::Text(lines)) => (None, lines.clone()),
            _ => return,
        };
        self.visual.preview = Some(Preview {
            index,
            count: self.visual.visible.len(),
            kind: d.kind,
            source: d.src.clone(),
            show_source: false,
            image,
            text,
            scroll: (0, 0),
        });
    }

    pub fn diagram_event(&mut self, event: &Event) -> bool {
        let Some(p) = &mut self.visual.preview else {
            return false;
        };
        let key = match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => k.code,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => {
                if p.graphic() {
                    Char('+')
                } else {
                    Up
                }
            }
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => {
                if p.graphic() {
                    Char('-')
                } else {
                    Down
                }
            }
            _ => return true,
        };
        self.notice.clear();
        match key {
            Esc | Char('q' | 'm') | F(1) => self.visual.preview = None,
            Char('c') if matches!(p.kind, Kind::Inline | Kind::Display) => {
                self.out.push(serde_json::json!({
                    "action":"copyFormula", "draft":self.head["id"], "text":p.source.trim()
                }));
            }
            Char('s') if p.kind != Kind::Picture => {
                p.show_source = !p.show_source;
                p.scroll = (0, 0);
            }
            Char('p' | 'n') if p.count > 1 => {
                let index = (p.index + if key == Char('p') { p.count - 1 } else { 1 }) % p.count;
                self.open_diagram(index);
            }
            _ if p.graphic() => p.image.as_mut().unwrap().adjust(key),
            Char('h') | Left => p.scroll.1 = p.scroll.1.saturating_sub(4),
            Char('l') | Right => p.scroll.1 = p.scroll.1.saturating_add(4),
            Char('j') | Down => p.scroll.0 = p.scroll.0.saturating_add(1),
            Char('k') | Up => p.scroll.0 = p.scroll.0.saturating_sub(1),
            _ => {}
        }
        true
    }
}

impl Preview {
    fn graphic(&self) -> bool {
        !self.show_source && self.image.is_some()
    }
    pub fn draw(&mut self, f: &mut Frame, placements: &mut Vec<Placement>, notice: &str) {
        let r = f.area();
        let page = if self.count > 1 {
            format!(" {}/{}", self.index + 1, self.count)
        } else {
            String::new()
        };
        let title = if self.kind == Kind::Picture {
            "Image"
        } else if self.kind == Kind::Mermaid {
            "Mermaid"
        } else {
            "Formula"
        };
        let mut label = Line::from(format!("{title}{page}").fg(palette::AQUA).bold());
        let mut hints = String::from(if self.kind == Kind::Picture {
            ""
        } else if self.show_source {
            "s preview  "
        } else {
            "s source  "
        });
        if matches!(self.kind, Kind::Inline | Kind::Display) {
            hints.push_str("c copy  ");
        }
        if self.count > 1 {
            hints.push_str("p/n switch  ")
        }
        if !self.show_source
            && let Some(image) = &mut self.image
        {
            let size = image.canvas(f, r, placements);
            label.push_span(format!(" · {size}").fg(palette::SAPPHIRE));
            hints.push_str("+/- zoom  0 fit  1 actual  ");
        } else {
            let lines = if self.show_source {
                self.source
                    .lines()
                    .map(|s| Line::from(s.to_owned()))
                    .collect()
            } else {
                self.text.clone()
            };
            let w = lines.iter().map(Line::width).max().unwrap_or(0);
            let h = lines.len();
            let area = Rect::new(0, 0, r.width, r.height - 1);
            self.scroll.0 = self
                .scroll
                .0
                .min(h.saturating_sub(area.height as usize) as u16);
            self.scroll.1 = self
                .scroll
                .1
                .min(w.saturating_sub(area.width as usize) as u16);
            let area = area.inner(Margin::new(
                (area.width.saturating_sub(w as u16)) / 2,
                (area.height.saturating_sub(h as u16)) / 2,
            ));
            f.render_widget(Paragraph::new(lines).scroll(self.scroll), area);
        }
        hints.push_str("hjkl pan  q/m back");
        let width = usize::from(r.width);
        if label.width() + 3 + hints.len() > width {
            hints = hints.replace("0 fit  1 actual  ", "");
        }
        if label.width() + 3 + hints.len() > width {
            label = Line::default();
        }
        if hints.len() + 3 > width {
            hints = if self.kind == Kind::Picture {
                String::new()
            } else {
                "s  ".into()
            };
            if matches!(self.kind, Kind::Inline | Kind::Display) {
                hints.push_str("c  ");
            }
            if self.count > 1 {
                hints.push_str("p/n  ");
            }
            if self.graphic() {
                hints.push_str("+/-  ");
            }
            hints.push_str("hjkl  q/m");
        }
        if !label.spans.is_empty() {
            label.push_span("   ");
        }
        label.spans.extend(palette::hint_spans(&hints));
        if !notice.is_empty() {
            label = Line::from(notice.fg(palette::AQUA));
        }
        f.render_widget(label, Rect::new(0, r.height - 1, r.width, 1));
    }
}
