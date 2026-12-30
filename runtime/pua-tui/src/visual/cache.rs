use super::{Diagram, Document, Kind, MediaId, Status, Update};
use crate::{previews::Preview, viewer::Viewer};
use lru::LruCache;
use std::{rc::Rc, sync::Arc};

#[derive(Clone, Eq, Hash, PartialEq)]
enum Resource {
    Diagram(Kind, Arc<str>, bool),
    Thumbnail(String),
    Gallery(String),
}

#[derive(Clone, Eq, Hash, PartialEq)]
pub(super) struct Key {
    draft: Rc<str>,
    cwd: Rc<str>,
    resource: Resource,
}

pub(super) struct Download {
    pub data: String,
    pub duration: u64,
}

enum Asset {
    Download(Download),
    Rendered(Update),
    Thumbnail(Rc<Preview>),
    Gallery(Viewer),
}

pub struct Cache {
    draft: Rc<str>,
    cwd: Rc<str>,
    entries: LruCache<Key, (Asset, usize)>,
    bytes: usize,
    limit: usize,
    pub(super) trimmed: bool,
}

impl Default for Cache {
    fn default() -> Self {
        Self {
            draft: Rc::default(),
            cwd: Rc::default(),
            entries: LruCache::unbounded(),
            bytes: 0,
            limit: 128 * 1024 * 1024,
            trimmed: false,
        }
    }
}

impl Cache {
    pub fn scope(&mut self, draft: &str, cwd: &str) {
        if &*self.draft != draft || &*self.cwd != cwd {
            self.draft = draft.into();
            self.cwd = cwd.into();
        }
    }

    fn key(&self, resource: Resource) -> Key {
        Key {
            draft: self.draft.clone(),
            cwd: self.cwd.clone(),
            resource,
        }
    }

    fn insert(&mut self, key: Key, value: Asset, payload: usize) {
        let name = match &key.resource {
            Resource::Diagram(_, s, _) => s.len(),
            Resource::Thumbnail(id) | Resource::Gallery(id) => id.capacity(),
        };
        let bytes =
            payload + name + size_of::<(Key, Asset, usize)>() + key.draft.len() + key.cwd.len();
        if let Some((_, old)) = self.entries.pop(&key) {
            self.bytes -= old;
        }
        if bytes > self.limit {
            self.trimmed = true;
            return;
        }
        while self.bytes + bytes > self.limit {
            let (_, (_, old)) = self.entries.pop_lru().unwrap();
            self.bytes -= old;
            self.trimmed = true;
        }
        self.entries.put(key, (value, bytes));
        self.bytes += bytes;
    }

    pub(super) fn release_cold(
        &mut self,
        doc: &mut Document,
        slot: usize,
        visible: &std::collections::HashSet<MediaId>,
    ) {
        let Some(d) = doc.media().get(slot) else {
            return;
        };
        if d.kind() == Kind::Table
            || d.status() != Status::Ready
            || self.contains(&self.diagram_key(d))
        {
            return;
        }
        if visible.contains(&d.id()) {
            self.trimmed = true;
        } else {
            doc.release(d.id());
        }
    }

    pub(super) fn diagram_key(&self, d: &Diagram) -> Key {
        self.source_key(d.kind(), &d.request().shared_source(), d.in_table())
    }

    pub(super) fn source_key(&self, kind: Kind, src: &Arc<str>, table: bool) -> Key {
        self.key(Resource::Diagram(
            kind,
            src.clone(),
            table && kind != Kind::Picture,
        ))
    }

    pub(super) fn download(&mut self, key: Key, data: String, duration: u64) {
        let bytes = data.len();
        self.insert(key, Asset::Download(Download { data, duration }), bytes);
    }

    pub(super) fn has_download(&self, key: &Key) -> bool {
        matches!(self.entries.peek(key), Some((Asset::Download(_), _)))
    }

    pub(super) fn take_download(&mut self, key: &Key) -> Option<Download> {
        if !self.has_download(key) {
            return None;
        }
        let (Asset::Download(data), bytes) = self.entries.pop(key)? else {
            unreachable!()
        };
        self.bytes -= bytes;
        Some(data)
    }

    pub(super) fn rendered(&mut self, key: &Key) -> Option<&Update> {
        match self.entries.get(key)? {
            (Asset::Rendered(update), _) => Some(update),
            _ => None,
        }
    }
    pub(super) fn contains(&self, key: &Key) -> bool {
        self.entries.contains(key)
    }

    pub(super) fn store_art(&mut self, key: Key, update: &Update) {
        if let Some(bytes) = update.cache_bytes() {
            self.insert(key, Asset::Rendered(update.clone()), bytes);
        }
    }
    pub fn thumbnail(&mut self, id: &str) -> Option<Rc<Preview>> {
        match self
            .entries
            .get(&self.key(Resource::Thumbnail(id.into())))?
        {
            (Asset::Thumbnail(t), _) => Some(t.clone()),
            _ => None,
        }
    }

    pub fn store_thumbnail(&mut self, id: &str, thumb: Rc<Preview>) {
        let bytes = thumb.bytes();
        self.insert(
            self.key(Resource::Thumbnail(id.into())),
            Asset::Thumbnail(thumb),
            bytes,
        );
    }

    pub fn gallery(&mut self, id: &str) -> Option<Viewer> {
        match self.entries.get(&self.key(Resource::Gallery(id.into())))? {
            (Asset::Gallery(v), _) => Some(v.clone()),
            _ => None,
        }
    }

    pub fn store_gallery(&mut self, id: &str, viewer: &Viewer) {
        self.insert(
            self.key(Resource::Gallery(id.into())),
            Asset::Gallery(viewer.clone()),
            viewer.bytes(),
        );
    }

    pub fn forget(&mut self, draft: &str) {
        self.remove_if(|k| &*k.draft == draft)
    }

    fn remove_if(&mut self, remove: impl Fn(&Key) -> bool) {
        let keys: Vec<_> = self
            .entries
            .iter()
            .filter(|(k, _)| remove(k))
            .map(|(k, _)| k.clone())
            .collect();
        for key in keys {
            self.bytes -= self.entries.pop(&key).unwrap().1;
        }
    }
}

fn image_path(cwd: &str, raw: &str) -> std::path::PathBuf {
    let mut path = std::path::PathBuf::from(cwd);
    for part in std::path::Path::new(raw).components() {
        match part {
            std::path::Component::ParentDir => {
                path.pop();
            }
            other => path.push(other),
        }
    }
    path
}

fn changed(cwd: &str, url: &str, paths: &serde_json::Value) -> bool {
    if ["https:", "http:", "data:"]
        .iter()
        .any(|p| url.starts_with(p))
    {
        return false;
    }
    let local = url
        .strip_prefix("file://")
        .or_else(|| url.strip_prefix("sandbox:"))
        .unwrap_or(url);
    let raw = local.split(['?', '#']).next().unwrap();
    let decoded = percent_encoding::percent_decode_str(raw).decode_utf8_lossy();
    let src = image_path(cwd, &decoded);
    paths
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str())
        .any(|p| image_path(cwd, p) == src)
}

impl super::State {
    pub fn invalidate_media(&mut self, changes: &serde_json::Value) {
        let draft = changes["draft"].as_str();
        let web = changes["web"] == true;
        let paths = &changes["paths"];
        let ids = &changes["images"];
        let affected = |cwd: &str, src: &str| {
            if web {
                super::picture::web(src)
            } else {
                changed(cwd, src, paths)
            }
        };
        self.visual.cache.remove_if(|key| {
            if !web && Some(&*key.draft) != draft {
                return false;
            }
            match &key.resource {
                Resource::Diagram(Kind::Picture, src, _) => affected(&key.cwd, src),
                Resource::Thumbnail(id) | Resource::Gallery(id) => {
                    ids.as_array().is_some_and(|v| v.iter().any(|i| i == id))
                }
                _ => false,
            }
        });
        if !web && (draft.is_none() || self.head["id"].as_str() != draft) {
            return;
        }

        for id in ids
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str())
        {
            self.forget_thumbnail(id);
        }
        let cwd = self.head["cwd"].as_str().unwrap_or_default();
        let mut reload = false;
        self.visual.pending.retain(|(_, target)| {
            !matches!(&target.key.resource, Resource::Diagram(Kind::Picture, src, _) if affected(cwd, src))
        });
        let affected_ids = |doc: &Document| {
            doc.media()
                .iter()
                .filter(|d| d.kind() == Kind::Picture && affected(cwd, d.request().source()))
                .map(Diagram::id)
                .collect::<Vec<_>>()
        };
        if let Some(p) = &mut self.visual.preview
            && let Some(doc) = p.document()
        {
            p.invalidate(affected_ids(doc));
        }
        for (i, row) in self.rows.iter_mut().enumerate() {
            let Some(doc) = &mut row.doc else { continue };
            let ids = affected_ids(doc);
            if doc.invalidate_many(ids) {
                self.transcript.invalidate_from(i);
                reload = true;
            }
        }
        if reload {
            self.refresh_preview();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn budget_evicts_least_recent_and_oversize_never_flushes_other_entries() {
        let mut cache = Cache::default();

        let [a, b, c] =
            ["a", "b", "c"].map(|name| cache.source_key(Kind::Picture, &name.into(), false));
        cache.download(a.clone(), "x".repeat(1024), 0);
        cache.limit = 2 * cache.bytes;
        cache.download(b.clone(), "x".repeat(1024), 0);
        assert!(cache.entries.get(&a).is_some());
        cache.download(c.clone(), "x".repeat(1024), 0);
        assert_eq!(cache.bytes, cache.limit);
        assert!(cache.contains(&a) && !cache.contains(&b) && cache.contains(&c));
        cache.download(b.clone(), "z".repeat(cache.limit + 1), 0);
        assert!(cache.contains(&a) && !cache.contains(&b) && cache.contains(&c));
        cache.forget("");
        assert_eq!(cache.bytes, 0);
    }
}
