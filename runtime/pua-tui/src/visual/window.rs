use super::{State, Status};

impl State {
    pub(super) fn prepare_window(&mut self, index: usize, count: usize) {
        let indices = [index, (index + 1) % count, (index + count - 1) % count];
        let items = &indices[..count.min(3)];
        let media = &self.transcript.media;
        let lookup = |k: usize| {
            let m = media.get(k)?;
            self.rows[m.row].diagrams().get(m.slot)
        };
        let mut slots = std::mem::take(&mut self.visual.window);
        slots.retain(|s| {
            items
                .iter()
                .any(|&k| lookup(k).is_some_and(|d| d.id() == s.id()))
        });
        let mut batch = Vec::new();
        for &k in items {
            let Some(d) = lookup(k) else { continue };
            if k == index && d.request().motion().is_some() {
                continue;
            }
            let pos = slots
                .iter()
                .position(|s| s.id() == d.id())
                .unwrap_or_else(|| {
                    slots.push(d.clone());
                    slots.len() - 1
                });
            let slot = &mut slots[pos];
            if slot.status() == Status::Pending {
                if d.status() != Status::Pending {
                    *slot = d.clone();
                } else if let Some(update) = self
                    .visual
                    .cache
                    .rendered(&self.visual.cache.diagram_key(d))
                    .and_then(|u| u.reuse(&d.request()))
                {
                    slot.apply(&update);
                }
            }
            self.visual.schedule(
                media[k].row,
                true,
                slot,
                &mut batch,
                &mut self.out,
                &self.head["id"],
            );
        }
        self.visual.window = slots;
        self.visual.start_job(batch);
    }
}
