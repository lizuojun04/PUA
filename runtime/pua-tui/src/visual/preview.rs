use super::{
    Kind, MediaId, State, Status,
    player::{Motion, Player, motion},
};
use crate::{graphics::Placement, palette, rich::Lines, scrollback::Slot, viewer::Viewer};
use crossterm::event::{Event, KeyCode::*, KeyEvent, KeyEventKind, MouseEventKind};
use pt_render::{Document, Update};
use ratatui::prelude::*;
use serde_json::{Value, json};
use std::sync::Arc;
mod copy;
mod document;
mod graphic;
use document::Pane;
use graphic::Page;

pub struct Preview {
    index: usize,
    body: Body,
}

enum Body {
    Graphic(Box<Graphic>),
    Document(Box<Pane>),
}

impl Preview {
    pub(super) fn document(&self) -> Option<&Document> {
        match &self.body {
            Body::Document(p) => p.doc.as_ref(),
            Body::Graphic(_) => None,
        }
    }

    pub(super) fn apply(&mut self, updates: Vec<Update>) -> bool {
        if let Body::Document(p) = &mut self.body {
            p.update(|doc| doc.apply(updates))
        } else {
            false
        }
    }

    pub(super) fn invalidate(&mut self, ids: Vec<MediaId>) {
        if let Body::Document(p) = &mut self.body {
            p.update(|doc| doc.invalidate_many(ids));
        }
    }

    pub(super) fn trim(
        &mut self,
        cache: &mut super::cache::Cache,
        keep: &mut std::collections::HashSet<MediaId>,
    ) {
        if let Body::Document(pane) = &mut self.body {
            let visible = pane.visible();
            if let Some(doc) = &mut pane.doc {
                keep.extend(doc.visible(visible).map(pt_render::Diagram::id));
                for slot in 0..doc.media().len() {
                    cache.release_cold(doc, slot, keep);
                }
            }
        }
    }

    fn player(&mut self) -> Option<&mut Player> {
        match &mut self.body {
            Body::Graphic(p) => p.player.as_mut(),
            Body::Document(_) => None,
        }
    }
}

struct Graphic {
    id: MediaId,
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
            self.notice = "No previewable code block, formula or image".into();
        }
    }

    pub(super) fn refresh_preview(&mut self) {
        if let Some(Preview {
            index,
            body: Body::Graphic(p),
        }) = &self.visual.preview
            && let Some(d) = self
                .transcript
                .media
                .get(*index)
                .and_then(|m| m.diagram(&self.rows))
            && p.id != d.id()
        {
            self.select_diagram(*index);
        }
    }

    fn select_diagram(&mut self, index: usize) {
        let item = &self.transcript.media[index];
        let body = match item.slot {
            Slot::Fence(i) => {
                let Some(embed) = self.rows[item.row]
                    .doc
                    .as_ref()
                    .and_then(|d| d.embeds().get(i))
                else {
                    return;
                };
                Body::Document(Box::new(Pane::new(embed.clone())))
            }
            Slot::Diagram(_) => {
                let Some(d) = item.diagram(&self.rows) else {
                    return;
                };
                if d.kind() == Kind::Table {
                    Body::Document(Box::new(Pane::table(d)))
                } else {
                    Body::Graphic(Box::new(Graphic {
                        id: d.id(),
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
                    }))
                }
            }
        };
        self.visual.preview = Some(Preview { index, body });
    }

    pub fn playback_frame(&mut self, data: Value) {
        if let Some(player) = self.visual.preview.as_mut().and_then(Preview::player) {
            player.receive(data, self.visual.mode, &mut self.out);
        }
    }
    pub fn sync_playback(&mut self) {
        let active = self
            .visual
            .preview
            .as_mut()
            .and_then(Preview::player)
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
        let mut preview = self.visual.preview.take().unwrap();
        let (i, n) = (preview.index, self.transcript.media.len());
        if let Body::Document(pane) = &mut preview.body {
            let body = f.area().inner(Margin::new(2, 1));
            let base = self.head["cwd"].as_str().unwrap_or_default();
            if let Some((doc, top)) = pane.prepare(&self.transcript.renderer, base, body) {
                self.draw_embedded(f, body, doc, top);
            }
            pane.draw(f, body, (i, n), &self.notice);
        }
        self.prepare_window(i, n);
        let Body::Graphic(p) = &mut self.visual.preview.insert(preview).body else {
            return;
        };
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
        p.draw(
            f,
            &mut self.placements,
            &self.notice,
            self.visual.cell,
            (i, n),
        );
    }

    pub fn diagram_event(&mut self, event: &Event) -> bool {
        let Some(p) = &mut self.visual.preview else {
            return false;
        };
        let zoom = matches!(&p.body, Body::Graphic(g) if g.graphic());
        let input = match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => *k,
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollUp => {
                KeyEvent::from(if zoom { Char('+') } else { Up })
            }
            Event::Mouse(m) if m.kind == MouseEventKind::ScrollDown => {
                KeyEvent::from(if zoom { Char('-') } else { Down })
            }
            _ => return true,
        };
        self.notice.clear();
        let n = self.transcript.media.len();
        match input.code {
            Esc | Char('q') if matches!(&p.body, Body::Document(doc) if doc.detail()) => {
                if let Body::Document(doc) = &mut p.body {
                    doc.key(input)
                }
            }
            Esc | Char('q' | 'm') | F(1) => {
                self.visual.preview = None;
                self.visual.window.clear();
            }
            Char(action @ ('c' | 'y' | 'Y')) => self.copy_preview(action),
            Char(dir @ ('p' | 'n')) if n > 1 => {
                let index = (p.index + if dir == 'p' { n - 1 } else { 1 }) % n;
                self.select_diagram(index);
            }
            key => match &mut p.body {
                Body::Document(doc) => doc.key(input),
                Body::Graphic(p) => match key {
                    Char(' ') if p.player.is_some() => {
                        p.player.as_mut().unwrap().toggle(&mut self.out)
                    }
                    Char('h' | 'l')
                        if p.player.as_ref().is_some_and(|m| m.kind == Motion::Video) =>
                    {
                        p.player.as_mut().unwrap().seek(key == Char('l'))
                    }
                    Char('s') if p.kind != Kind::Picture => {
                        p.show_source = !p.show_source;
                        p.scroll = (0, 0);
                    }
                    _ if p.graphic() => p.image.as_mut().unwrap().adjust(key),
                    Char('h') | Left => p.scroll.1 = p.scroll.1.saturating_sub(4),
                    Char('l') | Right => p.scroll.1 = p.scroll.1.saturating_add(4),
                    Char('j') | Down => p.scroll.0 = p.scroll.0.saturating_add(1),
                    Char('k') | Up => p.scroll.0 = p.scroll.0.saturating_sub(1),
                    _ => {}
                },
            },
        }
        true
    }
}
