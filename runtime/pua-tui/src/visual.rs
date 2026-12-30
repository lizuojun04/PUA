pub(crate) mod cache;
mod picture;
mod player;
mod preview;
#[cfg(test)]
mod tests;
mod window;

use crate::state::State;
use base64::{Engine, engine::general_purpose::STANDARD};
use pt_render::{CellSize, Diagram, Document, Kind, MediaId, Mode, Request, Status, Update};
use ratatui::prelude::*;
use serde_json::{Value, json};
use std::{
    ops::Range,
    os::fd::OwnedFd,
    sync::{Arc, mpsc},
    thread::JoinHandle,
};

fn wake(fd: &Option<Arc<OwnedFd>>) {
    if let Some(fd) = fd {
        let _ = rustix::io::write(&**fd, &1_u64.to_ne_bytes());
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Destination {
    Row(usize),
    Window(usize),
    Embedded,
}

struct Target {
    dest: Destination,
    id: MediaId,
    key: cache::Key,
}

struct Job {
    targets: Vec<Target>,
    sizes: mpsc::Receiver<Update>,
    task: JoinHandle<Vec<Update>>,
}

#[derive(Default)]
pub struct Session {
    pub mode: Mode,
    pub cell: CellSize,
    pub cache: cache::Cache,
    job: Option<Job>,
    completion: Option<Arc<OwnedFd>>,
    pending: Vec<(u64, Target)>,
    next_image: u64,
    playing: Option<u64>,
    copying: Option<mpsc::Receiver<Result<Value, String>>>,
    window: Vec<Diagram>,
    pub preview: Option<preview::Preview>,
}

type Batch = Vec<(Target, Request, Option<cache::Download>)>;

impl Session {
    pub fn completion_fd(&mut self) -> std::io::Result<Arc<OwnedFd>> {
        use rustix::event::{EventfdFlags, eventfd};
        let fd = Arc::new(eventfd(0, EventfdFlags::CLOEXEC | EventfdFlags::NONBLOCK)?);
        self.completion = Some(fd.clone());
        Ok(fd)
    }

    pub fn prepend(&mut self, count: usize) {
        let pending = self.pending.iter_mut().map(|(_, t)| t);
        for t in pending.chain(self.job.iter_mut().flat_map(|j| &mut j.targets)) {
            if let Destination::Row(row) | Destination::Window(row) = &mut t.dest {
                *row += count;
            }
        }
    }

    pub fn reset(&mut self) {
        self.preview = None;
        self.copying = None;
        self.window.clear();
        self.pending.clear();
    }

    fn restore(&mut self, doc: &mut Document, range: Range<usize>) -> bool {
        let updates: Vec<_> = doc
            .visible(range)
            .filter_map(|d| {
                let update = self.cache.rendered(&self.cache.diagram_key(d))?;
                if d.status() != Status::Pending {
                    return None;
                }
                update.reuse(&d.request())
            })
            .collect();
        !updates.is_empty() && doc.apply(updates)
    }

    fn schedule(
        &mut self,
        dest: Destination,
        d: &Diagram,
        batch: &mut Batch,
        out: &mut Vec<Value>,
        draft: &Value,
    ) {
        if d.status() != Status::Pending {
            return;
        }
        let target = Target {
            dest,
            id: d.id(),
            key: self.cache.diagram_key(d),
        };
        if batch.iter().any(|(t, _, _)| t.key == target.key)
            || self.pending.iter().any(|(_, t)| t.key == target.key)
            || self
                .job
                .as_ref()
                .is_some_and(|j| j.targets.iter().any(|t| t.key == target.key))
        {
            return;
        }
        let request = d.request();
        if d.kind() == Kind::Picture && !self.cache.has_download(&target.key) {
            if matches!(dest, Destination::Row(_))
                || self
                    .pending
                    .iter()
                    .filter(|(_, t)| !matches!(t.dest, Destination::Row(_)))
                    .count()
                    < 3
            {
                self.next_image += 1;
                out.push(json!({
                    "action":"markdownImage", "draft":draft,
                    "request":self.next_image, "url":request.source()
                }));
                self.pending.push((self.next_image, target));
            }
        } else if self.job.is_none() {
            let data = self.cache.take_download(&target.key);
            batch.push((target, request, data));
        }
    }

    fn start_job(&mut self, batch: Batch) {
        if batch.is_empty() {
            return;
        }
        let measure = !matches!(batch[0].0.dest, Destination::Window(_));
        let (targets, work): (Vec<_>, Vec<_>) =
            batch.into_iter().map(|(t, r, d)| (t, (r, d))).unzip();
        let completion = self.completion.clone();
        let (tx, sizes) = mpsc::channel();
        self.job = Some(Job {
            targets,
            sizes,
            task: std::thread::spawn(move || {
                let measured = |update| {
                    if measure && tx.send(update).is_ok() {
                        wake(&completion);
                    }
                };
                let results = work
                    .into_iter()
                    .map(|(req, data)| {
                        if let Some(download) = data {
                            match STANDARD.decode(download.data) {
                                Ok(bytes) => req
                                    .render_measured(&bytes, measured)
                                    .with_duration(download.duration),
                                Err(_) => req.failed("[Image decode failed]"),
                            }
                        } else {
                            req.render_measured(&[], measured)
                        }
                    })
                    .collect();
                drop(tx);
                wake(&completion);
                results
            }),
        });
    }
}

fn visible(top: isize, height: usize) -> Range<usize> {
    (-top).max(0) as usize..(height as isize - top).max(0) as usize
}

impl State {
    fn current_request(&self, t: &Target) -> Option<Request> {
        match t.dest {
            Destination::Window(i) | Destination::Row(i) => {
                self.rows.get(i)?.doc.as_ref()?.request(t.id)
            }
            Destination::Embedded => self.visual.preview.as_ref()?.document()?.request(t.id),
        }
    }

    pub fn markdown_image(&mut self, mut result: Value) {
        if result["draft"] != self.head["id"] {
            return;
        }
        let Some(seq) = result["request"].as_u64() else {
            return;
        };
        let Some(pos) = self.visual.pending.iter().position(|(id, _)| *id == seq) else {
            return;
        };
        if let (Some(w), Some(h)) = (result["width"].as_u64(), result["height"].as_u64()) {
            let target = &self.visual.pending[pos].1;
            if !matches!(target.dest, Destination::Window(_))
                && let Some(req) = self.current_request(target)
                && let Some(size) = req.dimensions(w as u32, h as u32)
            {
                self.update_media(target.dest, vec![size]);
            }
            return;
        }
        let (_, target) = self.visual.pending.swap_remove(pos);
        let Some(request) = self.current_request(&target) else {
            return;
        };
        if let Value::String(data) = result["base64"].take() {
            self.visual.cache.download(
                target.key,
                data,
                result["durationMs"].as_u64().unwrap_or(0),
            );
        } else {
            let error = request.failed(picture::failure(&result["error"]));
            self.accept(&target, &error);
            if !matches!(target.dest, Destination::Window(_)) {
                self.update_media(target.dest, vec![error]);
            }
        }
    }

    fn accept(&mut self, target: &Target, update: &Update) {
        if let Some(slot) = self.visual.window.iter_mut().find(|d| d.id() == target.id) {
            slot.apply(update);
        }
        self.visual.cache.store_art(target.key.clone(), update);
    }

    fn update_media(&mut self, dest: Destination, updates: Vec<Update>) -> bool {
        match dest {
            Destination::Embedded => self
                .visual
                .preview
                .as_mut()
                .is_some_and(|p| p.apply(updates)),
            Destination::Row(row) => {
                let changed = self
                    .rows
                    .get_mut(row)
                    .and_then(|r| r.doc.as_mut())
                    .is_some_and(|d| d.apply(updates));
                if changed {
                    self.transcript.invalidate_from(row);
                }
                changed
            }
            Destination::Window(_) => false,
        }
    }

    pub fn finish_diagram(&mut self) -> bool {
        if let Some(fd) = &self.visual.completion {
            let _ = rustix::io::read(&**fd, &mut [0; 8]);
        }
        let Some(job) = &self.visual.job else {
            return false;
        };
        let dest = job.targets[0].dest;
        let mut batch = Vec::new();
        loop {
            match job.sizes.try_recv() {
                Ok(size) => batch.push(size),
                Err(mpsc::TryRecvError::Empty) => {
                    return !batch.is_empty() && self.update_media(dest, batch);
                }
                Err(mpsc::TryRecvError::Disconnected) => break,
            }
        }
        let job = self.visual.job.take().unwrap();
        let mut answers = job.task.join().unwrap_or_default().into_iter();
        if let Some(fd) = &self.visual.completion {
            let _ = rustix::io::read(&**fd, &mut [0; 8]);
        }
        batch.clear();
        // Body jobs contain one document. Only detached previews span rows.
        for target in job.targets {
            let answer = answers.next();
            let Some(req) = self.current_request(&target) else {
                continue;
            };
            let update = answer.unwrap_or_else(|| req.failed("[Render failed]"));
            self.accept(&target, &update);
            if !matches!(target.dest, Destination::Window(_)) {
                debug_assert_eq!(dest, target.dest);
                batch.push(update);
            }
        }
        if !batch.is_empty() {
            self.update_media(dest, batch);
        }
        true
    }

    pub fn restore_diagrams(&mut self, start: usize, height: usize) -> bool {
        let mut dirty = None;
        for (i, top) in self.transcript.visible_rows(start, height) {
            let row = &mut self.rows[i];
            let top = top + row.prefix() as isize;
            let Some(doc) = &mut row.doc else { continue };
            if self.visual.restore(doc, visible(top, height)) {
                dirty.get_or_insert(i);
            }
        }
        if let Some(row) = dirty {
            self.transcript.invalidate_from(row);
        }
        dirty.is_some()
    }

    pub fn trim_diagrams(&mut self, viewport: Option<Range<usize>>) {
        let cache = &mut self.visual.cache;
        if !std::mem::take(&mut cache.trimmed) {
            return;
        }
        let mut keep = std::collections::HashSet::new();
        if let Some(v) = viewport {
            for (i, top) in self.transcript.visible_rows(v.start, v.len()) {
                let row = &self.rows[i];
                if let Some(doc) = &row.doc {
                    keep.extend(
                        doc.visible(visible(top + row.prefix() as isize, v.len()))
                            .map(Diagram::id),
                    );
                }
            }
        }
        if let Some(preview) = &mut self.visual.preview {
            preview.trim(cache, &mut keep);
        }
        for item in &self.transcript.media {
            if let crate::scrollback::Slot::Diagram(slot) = item.slot
                && let Some(doc) = &mut self.rows[item.row].doc
            {
                cache.release_cold(doc, slot, &keep);
            }
        }
    }

    fn draw_embedded(&mut self, f: &mut Frame, body: Rect, doc: &mut Document, top: &mut usize) {
        let height = usize::from(body.height);
        let pin = doc.anchor(*top);
        if self.visual.restore(doc, *top..*top + height) {
            *top = doc.locate(pin).min(doc.height().saturating_sub(height));
        }
        // PUA applies its theme once, after drawing the complete frame.
        for (row, line) in body.rows().zip(doc.lines().iter().skip(*top)) {
            f.render_widget(line, row);
        }
        let mut frame = MediaFrame {
            session: &mut self.visual,
            out: &mut self.out,
            draft: &self.head["id"],
            placements: &mut self.placements,
        };
        frame.paint(f, body, Destination::Embedded, doc, -(*top as isize));
    }

    pub fn draw_diagrams(&mut self, f: &mut Frame, rect: Rect, start: usize) {
        let height = rect.height.into();
        let mut frame = MediaFrame {
            session: &mut self.visual,
            out: &mut self.out,
            draft: &self.head["id"],
            placements: &mut self.placements,
        };
        for (i, top) in self.transcript.visible_rows(start, height) {
            let row = &self.rows[i];
            let Some(doc) = &row.doc else { continue };
            let top = top + row.prefix() as isize;
            frame.paint(f, rect, Destination::Row(i), doc, top);
        }
    }
}

struct MediaFrame<'a> {
    session: &'a mut Session,
    out: &'a mut Vec<Value>,
    draft: &'a Value,
    placements: &'a mut Vec<crate::graphics::Placement>,
}

impl MediaFrame<'_> {
    fn paint(&mut self, f: &mut Frame, rect: Rect, dest: Destination, doc: &Document, top: isize) {
        let mut batch = Vec::new();
        for d in doc.visible(visible(top, rect.height.into())) {
            self.session
                .schedule(dest, d, &mut batch, self.out, self.draft);
            d.paint(f, rect, top, self.placements);
        }
        self.session.start_job(batch);
    }
}
