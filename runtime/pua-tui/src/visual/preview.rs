use super::{
    Kind, MediaId, State, Status,
    player::{Motion, Player, motion},
};
use crate::{graphics::Placement, palette, rich::Lines, viewer::Viewer};
use crossterm::event::{Event, KeyCode::*, KeyEventKind, MouseEventKind};
use ratatui::{prelude::*, widgets::Paragraph};
use serde_json::{Value, json};
use std::sync::Arc;
mod copy;

pub struct Preview {
    id: MediaId,
    index: usize,
    count: usize,
    kind: Kind,
    source: Arc<str>,
    block_source: Option<Arc<str>>,
    show_source: bool,
    image: Option<Viewer>,
    player: Option<Player>,
    text: Option<Page>,
    source_page: Option<Page>,
    scroll: (u16, u16),
}

impl State {
    pub fn open_diagram(&mut self, top: usize) {
        if let Some(index) = self.transcript.media_at(top, self.page) {
            self.select_diagram(index);
        } else {
            self.notice = "No formula, image or diagram in this conversation".into();
        }
    }

    pub(super) fn refresh_preview(&mut self) {
        if let Some(p) = &self.visual.preview {
            let m = &self.transcript.media[p.index];
            if self.rows[m.row]
                .diagrams()
                .get(m.slot)
                .is_some_and(|d| p.id != d.id())
            {
                self.select_diagram(p.index);
            }
        }
    }

    fn select_diagram(&mut self, index: usize) {
        let item = &self.transcript.media[index];
        let Some(d) = self.rows[item.row].diagrams().get(item.slot) else {
            self.visual.reset();
            return;
        };
        self.visual.preview = Some(Preview {
            id: d.id(),
            index,
            count: self.transcript.media.len(),
            kind: d.kind(),
            source: d.request().shared_source(),
            block_source: d.snippet().map(|s| s.source),
            show_source: false,
            image: None,
            player: if d.kind() == Kind::Picture {
                motion(d.request().source())
                    .map(|kind| Player::new(kind, d.duration_ms().unwrap_or(0)))
            } else {
                None
            },
            text: None,
            source_page: None,
            scroll: (0, 0),
        });
    }

    pub fn playback_frame(&mut self, data: Value) {
        if let Some(player) = self.visual.preview.as_mut().and_then(|p| p.player.as_mut()) {
            player.receive(data, self.visual.mode, &mut self.out);
        }
    }
    pub fn sync_playback(&mut self) {
        let active = self
            .visual
            .preview
            .as_ref()
            .and_then(|p| p.player.as_ref())
            .map(|p| p.request);
        if let Some(id) = self.visual.playing
            && active != Some(id)
        {
            self.out
                .push(json!({"action":"playback","op":"stop","request":id}));
            self.visual.playing = None;
        }
    }
    pub fn draw_preview(&mut self, f: &mut Frame) {
        let p = self.visual.preview.as_ref().unwrap();
        let (i, n) = (p.index, p.count);
        self.prepare_window(i, n);
        let p = self.visual.preview.as_mut().unwrap();
        if let Some(player) = &mut p.player {
            if player.request == 0 {
                self.visual.next_image += 1;
                self.out.push(player.start(
                    self.visual.next_image,
                    &p.source,
                    &self.head["id"],
                    self.visual.mode,
                ));
                self.visual.playing = Some(player.request);
            }
            let page = if n > 1 {
                format!(" {}/{}", i + 1, n)
            } else {
                String::new()
            };
            player.draw(
                f,
                &mut self.placements,
                &page,
                n > 1,
                &self.notice,
                self.visual.cell,
            );
            return;
        }
        if p.image.is_none()
            && p.text.is_none()
            && let Some(slot) = self.visual.window.iter().find(|s| s.id() == p.id)
        {
            match slot.status() {
                Status::Ready if p.kind == Kind::Table => {
                    p.text = Some(Page::new(pt_markdown::markdown::tsv(&p.source, usize::MAX)))
                }
                Status::Ready => {
                    p.image = slot.viewer().map(Viewer);
                    if let Some(lines) = slot.text() {
                        p.text = Some(Page::new(lines.clone()));
                    }
                }
                Status::Failed(message) => {
                    p.text = Some(Page::new(vec![Line::from(message.fg(palette::CORAL))]))
                }
                Status::Source => p.show_source = true,
                Status::Pending => {}
            }
        }
        p.draw(f, &mut self.placements, &self.notice, self.visual.cell);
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
            Esc | Char('q' | 'm') | F(1) => {
                self.visual.preview = None;
                self.visual.window.clear();
            }
            Char(' ') if p.player.is_some() => p.player.as_mut().unwrap().toggle(&mut self.out),
            Char('h' | 'l') if p.player.as_ref().is_some_and(|m| m.kind == Motion::Video) => {
                p.player.as_mut().unwrap().seek(key == Char('l'))
            }
            Char(action @ ('c' | 'y' | 'Y')) => self.copy_preview(action),
            Char('s') if p.kind != Kind::Picture => {
                p.show_source = !p.show_source;
                p.scroll = (0, 0);
            }
            Char('p' | 'n') if p.count > 1 => {
                let index = (p.index + if key == Char('p') { p.count - 1 } else { 1 }) % p.count;
                self.select_diagram(index);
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

struct Page {
    lines: Lines,
    width: usize,
}

impl Page {
    fn new(lines: Lines) -> Self {
        let width = lines.iter().map(Line::width).max().unwrap_or(0);
        Self { lines, width }
    }

    fn paint(&self, f: &mut Frame, area: Rect, scroll: &mut (u16, u16)) {
        let w = self.width.min(u16::MAX as usize) as u16;
        let h = self.lines.len().min(u16::MAX as usize) as u16;
        scroll.0 = scroll.0.min(h.saturating_sub(area.height));
        scroll.1 = scroll.1.min(w.saturating_sub(area.width));
        let area = area.inner(Margin::new(
            area.width.saturating_sub(w) / 2,
            area.height.saturating_sub(h) / 2,
        ));
        let visible = self.lines.iter().skip(scroll.0.into());
        for (row, line) in area.rows().zip(visible) {
            if scroll.1 == 0 {
                f.render_widget(line, row);
            } else {
                f.render_widget(Paragraph::new(line.clone()).scroll((0, scroll.1)), row);
            }
        }
    }
}

impl Preview {
    fn graphic(&self) -> bool {
        !self.show_source && self.image.is_some()
    }
    pub fn draw(
        &mut self,
        f: &mut Frame,
        placements: &mut Vec<Placement>,
        notice: &str,
        cell: pt_markdown::CellSize,
    ) {
        let r = f.area();
        let page = if self.count > 1 {
            format!(" {}/{}", self.index + 1, self.count)
        } else {
            String::new()
        };
        let title = match self.kind {
            Kind::Picture => "Image",
            Kind::Mermaid => "Mermaid",
            Kind::Table => "Table",
            Kind::Inline | Kind::Display => "Formula",
        };
        let mut label = Line::from(format!("{title}{page}").fg(palette::AQUA).bold());
        let mut hints = String::from(if self.kind == Kind::Picture {
            ""
        } else if self.show_source {
            "s preview  "
        } else {
            "s source  "
        });
        hints.push_str(match self.kind {
            Kind::Picture => "y original  c path  Y frame  ",
            Kind::Table => "c copy  ",
            _ => "y/Y PNG  c source  ",
        });
        if self.count > 1 {
            hints.push_str("p/n switch  ")
        }
        if !self.show_source
            && let Some(image) = &mut self.image
        {
            let size = image.canvas(f, r, placements, cell);
            label.push_span(format!(" · {size}").fg(palette::SAPPHIRE));
            hints.push_str("+/- zoom  0 fit  1 actual  ");
        } else {
            let area = Rect::new(0, 0, r.width, r.height - 1);
            if self.show_source {
                let page = self.source_page.get_or_insert_with(|| {
                    let source = self.block_source.as_ref().unwrap_or(&self.source);
                    Page::new(
                        source
                            .lines()
                            .map(|line| {
                                Line::from(if self.block_source.is_some() {
                                    line.replace('\t', "    ")
                                } else {
                                    line.to_owned()
                                })
                            })
                            .collect(),
                    )
                });
                page.paint(f, area, &mut self.scroll);
            } else if let Some(page) = &self.text {
                page.paint(f, area, &mut self.scroll);
            } else {
                let mut line = area;
                line.y += line.height / 2;
                line.height = 1;
                f.render_widget(
                    Line::from("Loading…".fg(palette::SUBTEXT0)).centered(),
                    line,
                );
            }
        }
        hints.push_str("hjkl pan  q/m back");
        let width = usize::from(r.width);
        if label.width() + 3 + hints.len() > width {
            hints = hints.replace("0 fit  1 actual  ", "");
        }
        if label.width() + 3 + hints.len() > width {
            label = Line::from(format!("{title}{page}").fg(palette::AQUA).bold());
        }
        if label.width() + hints.len() + 3 > width {
            hints = if self.kind == Kind::Picture {
                String::new()
            } else {
                "s  ".into()
            };
            hints.push_str(if self.kind == Kind::Table {
                "c  "
            } else {
                "y/c/Y  "
            });
            if self.count > 1 {
                hints.push_str("p/n  ");
            }
            if self.graphic() {
                hints.push_str("+/-  ");
            }
            hints.push_str("hjkl  q/m");
        }
        if label.width() + 3 + hints.len() > width {
            label = Line::from(page.trim().to_owned().fg(palette::AQUA).bold());
        }
        if label.width() + 3 + hints.len() > width {
            hints = if self.count > 1 {
                "p/n  q/m".into()
            } else {
                "q/m".into()
            };
        }
        if label.width() > 0 {
            label.push_span("   ");
        }
        label.spans.extend(palette::hint_spans(&hints));
        if !notice.is_empty() {
            label = Line::from(notice.fg(palette::AQUA));
        }
        f.render_widget(label, Rect::new(0, r.height - 1, r.width, 1));
    }
}
