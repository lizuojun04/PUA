use super::{Art, Diagram, Kind, Session, State};
use serde_json::Value;
use std::sync::Arc;

struct Slot {
    source: Arc<str>,
    art: Option<Art>,
}

#[derive(Default)]
pub(super) struct Window {
    slots: Vec<Slot>,
    // Keep in-flight reads counted even when a rapid key repeat evicts their slots.
    pending: Vec<(u64, Arc<str>)>,
}

impl Window {
    pub(super) fn forget_web(&mut self) {
        self.slots.retain(|slot| !super::picture::web(&slot.source));
        self.pending.retain(|(_, src)| !super::picture::web(src));
    }

    pub(super) fn clear(&mut self) {
        self.slots.clear();
    }

    pub(super) fn art(&self, source: &Arc<str>) -> Option<&Art> {
        self.slots
            .iter()
            .find(|s| Arc::ptr_eq(&s.source, source))?
            .art
            .as_ref()
    }

    fn slot(&mut self, source: &Arc<str>) -> Option<&mut Slot> {
        self.slots
            .iter_mut()
            .find(|s| Arc::ptr_eq(&s.source, source))
    }

    pub(super) fn art_slot(&mut self, source: &Arc<str>) -> Option<&mut Option<Art>> {
        self.slot(source).map(|s| &mut s.art)
    }

    pub(super) fn loading(&self, source: &Arc<str>) -> bool {
        self.pending.iter().any(|(_, src)| Arc::ptr_eq(src, source))
    }

    pub(super) fn complete(&mut self, request: u64) -> Option<Arc<str>> {
        let i = self.pending.iter().position(|(id, _)| *id == request)?;
        Some(self.pending.swap_remove(i).1)
    }
}

impl State {
    pub(super) fn prepare_window(&mut self, index: usize, count: usize) {
        // Keep a single copy of each occurrence even when both neighbours coincide.
        let indices = [index, (index + 1) % count, (index + count - 1) % count];
        let items = &indices[..count.min(indices.len())];
        let media = &self.transcript.media;
        self.visual.window.slots.retain(|s| {
            items.iter().any(|&k| {
                let m = &media[k];
                self.rows[m.row]
                    .diagrams
                    .get(m.slot)
                    .is_some_and(|d| Arc::ptr_eq(&d.src, &s.source))
            })
        });

        for &k in items {
            let m = &media[k];
            let Some(d) = self.rows[m.row].diagrams.get_mut(m.slot) else {
                continue;
            };
            if k == index && d.kind == Kind::Picture && super::player::motion(&d.src).is_some() {
                continue;
            }
            self.visual.prepare_item(d, &mut self.out, &self.head["id"]);
        }
    }
}

impl Session {
    fn prepare_item(&mut self, d: &Diagram, out: &mut Vec<Value>, draft: &Value) {
        let key = self.cache.diagram_key(d);
        let cached = self.cache.rendered(&key).map(|(art, ..)| art.clone());
        if d.art.is_some() || d.request.is_some() {
            return;
        }
        let window = &mut self.window;
        let pos = window
            .slots
            .iter()
            .position(|s| Arc::ptr_eq(&s.source, &d.src))
            .unwrap_or_else(|| {
                window.slots.push(Slot {
                    source: d.src.clone(),
                    art: None,
                });
                window.slots.len() - 1
            });
        let slot = &mut window.slots[pos];
        if slot.art.is_none() {
            slot.art = cached;
        }
        if slot.art.is_some()
            || self
                .job
                .as_ref()
                .is_some_and(|job| job.sources.iter().any(|(_, k)| k == &key))
        {
            return;
        }
        if d.kind == Kind::Picture && !self.cache.contains(&key) {
            if window.pending.len() < 3 && !window.loading(&d.src) {
                let id = self.request_image(out, draft, &d.src);
                self.window.pending.push((id, d.src.clone()));
            }
            return;
        }
        if self.job.is_none() {
            let data = self.cache.take_download(&key);
            self.start_job(None, vec![(d.kind, d.src.clone(), data, d.cell.is_some())]);
        }
    }
}
