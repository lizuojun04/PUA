use super::{Art, Diagram, Kind};
use crate::{previews::Preview, viewer::Viewer};
use lru::LruCache;
use std::{rc::Rc, sync::Arc};

// The draft id includes the host alias, session key and backend. Relative
// Markdown paths are also scoped to the workspace that resolved them.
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
    Rendered(Art, Option<u64>, u64),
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

    pub(super) fn diagram_key(&self, d: &Diagram) -> Key {
        self.source_key(d.kind, &d.src, d.cell.is_some())
    }

    pub(super) fn source_key(&self, kind: Kind, src: &Arc<str>, table: bool) -> Key {
        self.key(Resource::Diagram(
            kind,
            src.clone(),
            table && kind != Kind::Picture,
        ))
    }

    // A reply can arrive after scrolling away, or while the decoder is busy.
    // Account for it in the same budget until a visible item consumes it.
    pub(super) fn download(&mut self, src: &Arc<str>, data: &str, duration: u64) {
        let key = self.source_key(Kind::Picture, src, false);
        if !self.contains(&key) {
            self.insert(
                key,
                Asset::Download(Download {
                    data: data.to_owned(),
                    duration,
                }),
                data.len(),
            );
        }
    }

    pub(super) fn take_download(&mut self, key: &Key) -> Option<Download> {
        if !matches!(self.entries.peek(key), Some((Asset::Download(_), _))) {
            return None;
        }
        let (Asset::Download(data), bytes) = self.entries.pop(key)? else {
            unreachable!()
        };
        self.bytes -= bytes;
        Some(data)
    }

    pub(super) fn rendered(&mut self, key: &Key) -> Option<(&Art, Option<u64>, u64)> {
        match self.entries.get(key)? {
            (Asset::Rendered(art, hash, duration), _) => Some((art, *hash, *duration)),
            _ => None,
        }
    }

    pub(super) fn contains(&self, key: &Key) -> bool {
        self.entries.contains(key)
    }

    pub(super) fn store_art(
        &mut self,
        key: Key,
        art: &Art,
        fingerprint: Option<u64>,
        duration: u64,
    ) {
        let bytes = match art {
            Art::Image(t, ..) => t.bytes(),
            Art::Text(lines) => {
                lines.capacity() * size_of::<ratatui::text::Line>()
                    + lines
                        .iter()
                        .map(|l| {
                            l.spans.capacity() * size_of::<ratatui::text::Span>()
                                + l.spans.iter().map(|s| s.content.len()).sum::<usize>()
                        })
                        .sum::<usize>()
            }
            Art::Source | Art::Failed(_) => return,
        };
        self.insert(
            key,
            Asset::Rendered(art.clone(), fingerprint, duration),
            bytes,
        );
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
        // The viewer's route applies across drafts. File changes belong to one session.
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
        if web {
            self.visual.window.forget_web();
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
        for row in &mut self.rows {
            let mut dirty = false;
            for d in &mut row.diagrams {
                if d.kind != Kind::Picture || !affected(cwd, &d.src) {
                    continue;
                }
                // New identity rejects results from an earlier in-flight render.
                d.src = Arc::from(&*d.src);
                d.art = None;
                d.fingerprint = None;
                d.duration = 0;
                d.request = None;
                if let Some(cell) = &mut d.cell {
                    cell.fitted = None;
                }
                dirty = true;
            }
            if dirty {
                row.invalidate_text();
                reload = true;
            }
        }
        if reload {
            self.transcript.invalidate();
            self.refresh_preview();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::graphics::{Mode, Texture};

    #[test]
    fn budget_evicts_least_recent_and_oversize_never_flushes_other_entries() {
        let mut cache = Cache::default();
        let art = Art::Image(Texture::from_png(Mode::Kitty, "x".repeat(1024)), 1, 1);
        let [a, b, c] =
            ["a", "b", "c"].map(|name| cache.source_key(Kind::Picture, &name.into(), false));
        cache.store_art(a.clone(), &art, None, 0);
        cache.limit = 2 * cache.bytes;
        cache.store_art(b.clone(), &art, None, 0);
        assert!(cache.rendered(&a).is_some());
        cache.store_art(c.clone(), &art, None, 0);
        assert_eq!(cache.bytes, cache.limit);
        assert!(cache.contains(&a) && !cache.contains(&b) && cache.contains(&c));
        let huge = Art::Image(
            Texture::from_png(Mode::Kitty, "z".repeat(cache.limit + 1)),
            1,
            1,
        );
        cache.store_art(b.clone(), &huge, None, 0);
        assert!(cache.contains(&a) && !cache.contains(&b) && cache.contains(&c));
        cache.forget("");
        assert_eq!(cache.bytes, 0);
    }
}
