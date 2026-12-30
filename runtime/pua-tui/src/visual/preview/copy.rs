use super::{Body, Kind, State};
use crate::visual::wake;
use base64::{Engine, engine::general_purpose::STANDARD};
use pt_render::{
    Motion,
    clipboard::{CopyAction, Payload},
};
use serde_json::json;
use std::sync::mpsc;

impl State {
    pub(super) fn copy_preview(&mut self, key: char) {
        let p = self.visual.preview.as_ref().unwrap();
        let draft = self.head["id"].clone();
        let index = p.index;
        let p = match &p.body {
            Body::Document(doc) => {
                self.visual.copying = None;
                if let Some(text) = doc.copy(key) {
                    self.out
                        .push(json!({"action":"copyBlock","draft":draft,"text":&*text}));
                } else {
                    self.notice = "No field".into();
                }
                return;
            }
            Body::Graphic(p) => p,
        };
        if key == 'c' {
            self.visual.copying = None;
            let event = if p.kind == Kind::Picture {
                json!({"action":"copyMedia","op":"path","draft":draft,"url":&*p.source})
            } else if p.block_source.is_some() || matches!(p.kind, Kind::Mermaid | Kind::Svg) {
                let source = p.block_source.as_ref().unwrap_or(&p.source);
                json!({"action":"copyBlock","draft":draft,"text":&**source})
            } else {
                json!({"action":"copyFormula","draft":draft,"text":p.source.trim()})
            };
            self.out.push(event);
            return;
        }

        let Some(item) = self.transcript.media.get(index) else {
            return;
        };
        let Some(diagram) = self
            .visual
            .window
            .iter()
            .find(|d| d.id() == p.id)
            .or_else(|| item.diagram(&self.rows).filter(|d| d.id() == p.id))
        else {
            return;
        };
        let action = if key == 'y' {
            CopyAction::Original
        } else {
            CopyAction::Frame
        };
        if p.kind == Kind::Picture && action == CopyAction::Original {
            self.visual.copying = None;
            if let Ok(Payload::Original { target, motion }) = diagram.copy(action, None) {
                self.out
                    .push(json!({"action":"copyMedia", "op":"original", "draft":draft,
                    "url":target, "video":motion == Some(Motion::Video)}));
            }
            return;
        }

        // Freeze the actual displayed crop or frame, even if playback advances
        // while the worker is encoding it. Never substitute the poster.
        let frame = p
            .player
            .as_ref()
            .and_then(|m| m.image.as_ref())
            .or(p.image.as_ref())
            .cloned();
        if p.kind == Kind::Picture && frame.is_none() {
            if p.player.is_none() && !self.visual.mode.graphics() && p.text.is_some() {
                self.out.push(
                    json!({"action":"copyMedia", "op":"raster", "draft":draft, "url":&*p.source}),
                );
            } else {
                self.notice = "Frame not ready".into();
            }
            return;
        }
        self.notice = "Copying…".into();
        if self.visual.copying.is_some() {
            return;
        }
        let diagram = diagram.clone();
        let (tx, rx) = mpsc::channel();
        self.visual.copying = Some(rx);
        let fd = self.visual.completion.clone();
        std::thread::spawn(move || {
            let result = diagram
                .copy(action, frame.as_ref().map(|v| &v.0))
                .map_err(|e| e.to_string())
                .and_then(|payload| {
                    let Payload::Png(bytes) = payload else {
                        return Err("PNG unavailable".into());
                    };
                    let filename = match diagram.kind() {
                        Kind::Picture => "frame.png",
                        Kind::Mermaid => "mermaid.png",
                        Kind::Svg => "svg.png",
                        _ => "formula.png",
                    };
                    Ok(json!({"action":"copyMedia","op":"png","draft":draft,
                        "name":filename,"data":STANDARD.encode(bytes)}))
                });
            let _ = tx.send(result);
            wake(&fd);
        });
    }

    pub fn finish_media_copy(&mut self) -> bool {
        let Some(rx) = &self.visual.copying else {
            return false;
        };
        match rx.try_recv() {
            Err(mpsc::TryRecvError::Empty) => return false,
            Err(_) => self.notice = "Image export failed".into(),
            Ok(Err(error)) => self.notice = error,
            Ok(Ok(event)) => self.out.push(event),
        }
        self.visual.copying = None;
        true
    }
}
