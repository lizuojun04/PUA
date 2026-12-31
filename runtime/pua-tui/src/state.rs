use crate::{
    editor::Edit,
    panels::{Panels, Side},
    rich::{self, Row},
};
use crossterm::event::{
    Event, KeyCode::*, KeyEvent, KeyEventKind, KeyModifiers as M, MouseEventKind as Mouse,
};
use ratatui::layout::Rect;
use serde_json::{Value, json};
use std::collections::HashMap;

#[derive(Default)]
pub struct Draft {
    pub edit: Edit,
    pub scroll: Option<usize>,
    pub recall: Option<usize>,
}
#[derive(Default)]
pub struct Menu {
    pub form: Option<crate::form::Form>,
    pub progress: Option<std::time::Instant>,
    pub data: Value,
    pub edit: Edit,
    pub view: Option<Row>,
    pub picture: Option<crate::viewer::Viewer>,
    pub scroll: usize,
    pub detail_page: usize,
    pub detail_table: Vec<Vec<String>>,
    pub detail: (usize, rich::Lines),
    pub select: usize,
    pub matches: Vec<usize>,
    pub vim: bool,
}
impl Menu {
    fn set_view(&mut self, value: Value, mode: pt_render::Mode) -> serde_json::Result<()> {
        let mut row: Row = serde_json::from_value(value)?;
        if row.kind == "assistant" {
            row.kind = "markdown".into();
        }
        self.picture = if row.kind == "image" {
            crate::viewer::Viewer::new(std::mem::take(&mut row.text), mode)
        } else {
            None
        };
        self.view = Some(row);
        Ok(())
    }
    fn filter(&mut self) {
        let query = if self.data["remoteSearch"] == true {
            String::new()
        } else {
            self.edit.text.to_lowercase()
        };
        if self.data["pluginCatalog"].is_object() {
            self.matches = crate::plugin_catalog::matches(&self.data["rows"], &query);
            self.select = 0;
            return;
        }
        self.matches = self.data["rows"]
            .as_array()
            .into_iter()
            .flatten()
            .enumerate()
            .filter(|(_, r)| {
                query.is_empty()
                    || fuzzy(
                        &query,
                        &["agent", "path", "title", "host", "label", "detail"]
                            .map(|k| r[k].as_str().unwrap_or(""))
                            .join(" "),
                    )
            })
            .map(|(i, _)| i)
            .collect();
        self.select = 0;
    }
    fn edited(&mut self, out: &mut Vec<Value>) {
        if self.data["remoteSearch"] != true {
            return self.filter();
        }
        if self.data["value"] == self.edit.text {
            return;
        }
        self.data["value"] = json!(self.edit.text);
        self.data["loading"] = Value::Bool(true);
        self.data["rows"] = json!([]);
        self.data["detail"] = Value::Null;
        self.detail = Default::default();
        self.matches.clear();
        self.select = 0;
        out.push(json!({"action":"menuSearch","menu":self.data["id"],"query":self.edit.text}));
    }
    fn update_rows(&mut self, v: &mut Value) {
        let catalog = self.data["pluginCatalog"].is_object();
        let selected = self.matches.get(self.select).map(|&i| {
            let row = &self.data["rows"][i];
            (row["value"].clone(), catalog.then(|| row["source"].clone()))
        });
        if self.data["remoteSearch"] == true {
            if v["query"] != self.edit.text {
                return;
            }
            self.data["rows"] = v["rows"].take();
            self.data["more"] = v["more"].take();
            self.data["detail"] = v["detail"].take();
            self.detail = Default::default();
        } else {
            if v["pluginCatalog"].is_object() {
                self.data["pluginCatalog"] = v["pluginCatalog"].take();
            }
            self.data["rows"] = v["sessionRows"].take();
        }
        self.data["loading"] = v["loading"].take();
        self.data["error"] = v["error"].take();
        self.filter();
        if let Some((value, source)) = selected
            && let Some(pos) = self.matches.iter().position(|&i| {
                let row = &self.data["rows"][i];
                row["value"] == value && source.as_ref().is_none_or(|s| row["source"] == *s)
            })
        {
            self.select = pos;
        } else if let Some(index) = v["selected"].as_u64() {
            self.select = index as usize;
        }
    }
}
pub fn string(v: &Value) -> String {
    rich::clean(v.as_str().unwrap_or("")).replace('\n', " ")
}
fn fuzzy(q: &str, s: &str) -> bool {
    let text = s.to_lowercase();
    let mut it = text.chars();
    q.chars().all(|c| it.any(|v| v == c))
}

#[derive(Default)]
pub struct State {
    pub visual: crate::visual::Session,
    pub transcript: crate::scrollback::Transcript,
    pub head: Value,
    pub plugins: Value,
    pub icons: crate::palette::Icons,
    pub rows: Vec<Row>,
    pub fetching_history: bool,
    pub sending: Vec<Row>,
    pub recent: Vec<Value>,
    pub recent_loading: Option<std::time::Instant>,
    pub resuming: Option<crate::sessions::Resume>,
    pub pending: Option<(std::time::Instant, String)>,
    pub pasting: Option<std::time::Instant>,
    pub commands: Vec<(String, String, String)>,
    pub draft: Draft,
    pub drafts: HashMap<String, Draft>,
    pub menu: Option<Menu>,
    pub interrupt: Option<crate::interrupt::Interrupt>,
    pub selected: Option<usize>,
    skill_dismissed: bool,
    pub panels: Panels,
    pub page: usize,
    pub max_scroll: usize,
    pub expanded: bool,
    pub reading: bool,
    pub read_keys: crate::reading::Prefix,
    pub reveal_command: Option<usize>,
    pub notice: String,
    pub placements: Vec<crate::graphics::Placement>,
    pub hit: Vec<(Rect, usize)>,
    pub out: Vec<Value>,
    pub edit: Option<(u64, String)>,
    pub quit: bool,
    ticket: u64,
    sent: HashMap<u64, Edit>,
    pub history: crate::history::History,
}
fn skill_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-')
}

impl State {
    pub fn receive(&mut self, mut v: Value) -> Result<(), serde_json::Error> {
        if let Some(value) = v["pasting"].as_bool() {
            if value {
                self.pasting.get_or_insert_with(std::time::Instant::now);
            } else {
                self.pasting = None;
            }
        }
        if let Some(value) = v["pending"].as_bool() {
            self.pending = value.then(|| (std::time::Instant::now(), string(&v["label"])));
        }
        if let Some(target) = v.get_mut("resuming") {
            self.resuming = target
                .is_object()
                .then(|| crate::sessions::Resume::new(target.take()));
        }
        if let Some(drafts) = v["forgetMedia"].as_array() {
            for draft in drafts.iter().filter_map(Value::as_str) {
                self.visual.cache.forget(draft);
                if self.head["id"] == draft {
                    self.history.clear();
                    self.visual.reset();
                    self.rows.clear();
                    self.transcript.reset();
                    if self.menu.as_ref().is_some_and(|m| m.picture.is_some()) {
                        self.out.push(
                            json!({"id": self.menu.take().unwrap().data["id"], "cancel":true}),
                        );
                    }
                }
            }
        }
        if let Some(changes) = v.get("mediaChanges") {
            self.invalidate_media(changes);
        }
        if let Some(h) = v.get("head") {
            if h.get("plugins").is_some_and(|packs| packs != &self.plugins)
                || h["theme"] != self.head["theme"]
            {
                if let Some(plugins) = h.get("plugins") {
                    self.plugins = plugins.clone();
                }
                let selected = h["theme"].as_str().unwrap_or_default();
                self.icons = crate::palette::Icons::resolve(&self.plugins, selected);
                let plugins = pt_render::Plugins::new(&self.plugins, selected);
                if self.transcript.renderer.plugins() != &plugins {
                    self.transcript.renderer =
                        self.transcript.renderer.clone().with_plugins(plugins);
                    self.transcript.invalidate();
                    for row in &mut self.rows {
                        if row.kind == "markdown" {
                            row.invalidate_text();
                        }
                    }
                    if let Some(menu) = &mut self.menu {
                        menu.detail = Default::default();
                        if let Some(row) = &mut menu.view {
                            row.invalidate_text();
                        }
                    }
                }
            }
            if h["id"] != self.head["id"] || h["stopTarget"] != self.head["stopTarget"] {
                self.interrupt = None;
            }
            if h["id"] != self.head["id"] || h["cwd"] != self.head["cwd"] {
                self.history.clear();
                self.visual.reset();
            }
            if !self.head.is_null() && h["id"] != self.head["id"] {
                self.transcript.selection.clear();
                self.read_keys = Default::default();
                self.reading = false;
                self.skill_dismissed = false;
                let id = string(&self.head["id"]);
                self.drafts.insert(id, std::mem::take(&mut self.draft));
                self.draft = self.drafts.remove(&string(&h["id"])).unwrap_or_default();
                self.draft.recall = None;
                self.selected = None;
                if h["session"] == true || self.panels.focus != Some(Side::Sessions) {
                    self.panels.focus = None;
                }
            }
            self.visual.cache.scope(
                h["id"].as_str().unwrap_or_default(),
                h["cwd"].as_str().unwrap_or_default(),
            );
            self.panels.sync_requests(&self.head, h);
            self.head = h.clone();
            self.sending = if v["head"]["sending"].is_array() {
                serde_json::from_value(v["head"]["sending"].take())?
            } else {
                vec![]
            };
            let commands = serde_json::from_value(v["commands"].take())?;
            if self.commands != commands {
                self.selected = None;
                self.commands = commands;
            }
        }
        if let Some(msg) = v["notice"].as_str() {
            self.notice = rich::clean(msg).replace('\n', " ");
        }
        if v.get("playback").is_some() {
            self.playback_frame(v["playback"].take());
        }
        if v.get("markdownImage").is_some() {
            self.markdown_image(v["markdownImage"].take());
        }
        if let Some(data) = v["historyImage"].as_object() {
            self.receive_history_image(data);
        }
        if v["insert"].is_string() || v["attachImage"].is_object() {
            self.pasting = None;
        }
        if let Some(s) = v["insert"].as_str() {
            self.draft.recall = None;
            self.draft.edit.insert(&rich::clean(s));
        }
        if let Some(img) = v["attachImage"].as_object() {
            self.draft.recall = None;
            self.draft.edit.attach(
                img["id"].as_i64().unwrap(),
                img["number"].as_u64().unwrap(),
                crate::previews::Preview::new(
                    img["base64"].as_str().unwrap(),
                    self.visual.mode,
                    self.visual.cell,
                ),
            );
            self.selected = None;
        }
        if let Some(id) = v["removeImage"].as_i64()
            && let Some(m) = self.draft.edit.images.iter().find(|m| m.id == id)
        {
            self.draft.recall = None;
            self.draft.edit.erase(m.start..m.end());
        }
        if v["quit"] == true {
            self.quit = true;
        }
        match v["panel"].as_str() {
            Some("sessions") => self.toggle_panel(Side::Sessions),
            Some("details") => self.toggle_panel(Side::Details),
            _ => {}
        }
        if v["toggle"] == true {
            self.expanded = !self.expanded;
        }
        if let Some(n) = v["accepted"].as_u64() {
            self.sent.remove(&n);
        }
        if let Some(n) = v["rejected"].as_u64()
            && let Some(text) = self.sent.remove(&n)
        {
            self.draft.recall = None;
            self.draft.edit.prepend(text);
        }
        if v["rows"].is_array() {
            self.reveal_command = None;
            self.history.clear();
            self.draft.recall = None;
            self.transcript.reset();
            self.visual.reset();
            self.fetching_history = false;
            self.rows = serde_json::from_value(v["rows"].take())?;
        }
        if let Some(older) = v["older"].as_bool() {
            self.fetching_history = false;
            self.head["older"] = json!(older);
        }
        if v["prepend"].is_array() {
            let mut rows: Vec<Row> = serde_json::from_value(v["prepend"].take())?;
            self.transcript.prepend(rows.len());
            self.visual.prepend(rows.len());
            if let Some(index) = &mut self.draft.recall {
                *index += rows.len();
            }
            if let Some(row) = &mut self.reveal_command {
                *row += rows.len();
            }
            rows.append(&mut self.rows);
            self.rows = rows;
        }
        if v["recent"].is_array() {
            let rows: Vec<Value> = serde_json::from_value(v["recent"].take())?;
            if rows.iter().any(|r| r["loading"] == true) {
                self.recent_loading
                    .get_or_insert_with(std::time::Instant::now);
            } else {
                self.recent_loading = None;
            }
            self.panels.update_selection(&self.recent, &rows);
            self.recent = rows;
        }
        if let Some(changes) = v["edits"].as_array_mut() {
            for item in changes {
                let (i, change): (usize, Value) = serde_json::from_value(item.take())?;
                if i > self.rows.len() {
                    continue;
                }
                self.transcript.invalidate_from(i);
                if let Some(chunk) = change["append"].as_str() {
                    if let Some(row) = self.rows.get_mut(i) {
                        row.text.push_str(chunk);
                        row.invalidate_text();
                    }
                    continue;
                }
                if change["reveal"] == true && !self.reading && self.draft.scroll.is_none() {
                    self.reveal_command = Some(i);
                }
                let mut row: Row = serde_json::from_value(change)?;
                if i == self.rows.len() {
                    self.rows.push(row);
                } else if let Some(old) = self.rows.get_mut(i) {
                    row.retain_document(old);
                    *old = row;
                }
            }
        }
        if v["menu"].is_object() {
            self.interrupt = None;
            let mut data = v["menu"].take();
            if data["editor"] == true {
                self.edit = Some((
                    data["id"].as_u64().unwrap(),
                    data["value"].as_str().unwrap_or("").to_owned(),
                ));
            } else {
                let edit = Edit::new(rich::clean(data["value"].as_str().unwrap_or("")));
                let mut menu = Menu {
                    detail_table: if data["detailTable"].is_array() {
                        serde_json::from_value(data["detailTable"].take())?
                    } else {
                        Vec::new()
                    },
                    form: if data["form"].is_object() {
                        Some(crate::form::Form::new(data["form"].take())?)
                    } else {
                        None
                    },
                    progress: data["progress"].is_object().then(std::time::Instant::now),
                    vim: data["input"] != true
                        && (data["sessions"] != true || self.panels.focus.is_some()),
                    data,
                    edit,
                    ..Default::default()
                };
                if menu.data["view"].is_object() {
                    let view = menu.data["view"].take();
                    if let Some(asset) = view["asset"].as_object() {
                        let id = asset["id"].as_str().unwrap();
                        if asset["draft"] != self.head["id"] {
                            self.out.push(json!({"id":menu.data["id"],"cancel":true}));
                            return Ok(());
                        }
                        if view["text"].is_string() {
                            let id = id.to_owned();
                            menu.set_view(view, self.visual.mode)?;
                            if let Some(image) = &menu.picture {
                                self.visual.cache.store_gallery(&id, image);
                            }
                        } else if let Some(image) = self.visual.cache.gallery(id) {
                            menu.picture = Some(image);
                            menu.view = Some(serde_json::from_value(json!({"kind":"image"}))?);
                        } else {
                            self.out.push(json!({"id":menu.data["id"],"step":"load"}));
                            return Ok(());
                        }
                    } else {
                        menu.set_view(view, self.visual.mode)?;
                    }
                }
                menu.filter();
                if let Some(index) = menu.data["selected"].as_u64()
                    && let Some(position) = menu.matches.iter().position(|&i| i == index as usize)
                {
                    menu.select = position;
                }
                self.menu = Some(menu);
            }
        }
        if let Some(m) = &mut self.menu {
            if v["update"] == m.data["id"] {
                if v["hiveLayout"].is_string() {
                    m.data["hive"]["layout"] = v["hiveLayout"].take();
                    m.scroll = 0;
                    m.data["showActivity"] = Value::Bool(false);
                } else if v["progress"].is_object() {
                    if v["progress"]["failed"] == true {
                        m.scroll = usize::MAX;
                    }
                    m.data["progress"] = v["progress"].take();
                } else if v["view"].is_object() {
                    m.set_view(v["view"].take(), self.visual.mode)?;
                } else if v["search"].is_object() {
                    m.update_rows(&mut v["search"]);
                } else {
                    if v["hive"].is_object() {
                        m.data["hive"] = v["hive"].take();
                    }
                    m.update_rows(&mut v);
                }
            }
            if v["id"] == m.data["id"] && v["complete"].is_string() {
                if let Some(form) = &mut m.form {
                    form.complete(&v["field"], string(&v["complete"]));
                } else {
                    m.edit = Edit::new(string(&v["complete"]));
                }
            }
            if v["dismiss"] == m.data["id"] {
                self.menu = None;
            }
        }
        Ok(())
    }
    fn skill_query(&self) -> Option<&str> {
        let edit = &self.draft.edit;
        if self.skill_dismissed || edit.text.starts_with('!') {
            return None;
        }
        let token = edit.text[..edit.pos].rsplit(char::is_whitespace).next()?;
        let q = token.strip_prefix('$')?;
        q.bytes().all(skill_byte).then_some(q)
    }

    fn complete_skill(&mut self, name: String) {
        let len = self.skill_query().unwrap().len() + 1;
        let edit = &mut self.draft.edit;
        let end = edit.pos
            + edit.text[edit.pos..]
                .bytes()
                .take_while(|b| skill_byte(*b))
                .count();
        edit.erase(edit.pos - len..end);
        edit.insert(&name);
        if edit.pos == edit.text.len() {
            edit.insert(" ");
        }
        self.selected = None;
        self.skill_dismissed = true;
    }

    pub fn suggestions(&self) -> Vec<&(String, String, String)> {
        let s = &self.draft.edit.text;
        if self.reading || self.draft.recall.is_some() {
            return vec![];
        }
        let (skill, q) = if let Some(query) = self.skill_query() {
            (true, query)
        } else if s.starts_with('/') && !s.contains(char::is_whitespace) {
            (false, &s[1..])
        } else {
            return vec![];
        };
        let mut options = self
            .commands
            .iter()
            .filter(|(name, ..)| {
                name.starts_with('$') == skill && fuzzy(q, name.trim_start_matches('$'))
            })
            .collect::<Vec<_>>();
        if !q.is_empty() {
            options.sort_by_key(|(n, ..)| {
                if n.trim_start_matches('$').starts_with(q) {
                    n.len()
                } else {
                    usize::MAX
                }
            });
        }
        options
    }
    fn navigate(&mut self, dy: isize, wheel: bool) {
        let step = if wheel { dy.signum() } else { dy };
        if let Some(m) = &mut self.menu {
            if m.view.is_some() || m.progress.is_some() {
                m.scroll = m.scroll.saturating_add_signed(dy).min(self.max_scroll);
            } else if m.data["input"] != true {
                let count = m.matches.len();
                let paged = m.data["remoteSearch"] == true
                    && (m.data["more"] == true || m.data["loading"] == true);
                m.select = if !paged && !wheel && step.abs() == 1 && count > 0 {
                    (m.select as isize + step).rem_euclid(count as isize) as usize
                } else {
                    m.select
                        .saturating_add_signed(step)
                        .min(count.saturating_sub(1))
                };
                if paged && step > 0 && m.select + 1 == count && m.data["loading"] != true {
                    m.data["loading"] = Value::Bool(true);
                    self.out.push(json!({"action":"menuSearch","menu":m.data["id"],"query":m.edit.text,"more":true}));
                }
            }
            return;
        }
        let n = self.suggestions().len();
        if n > 0 {
            let next = self.selected.unwrap_or(0) as isize + step;
            self.selected = Some(if step.abs() == 1 {
                next.rem_euclid(n as isize) as usize
            } else {
                next.clamp(0, n as isize - 1) as usize
            });
        } else if self.head["session"] == true {
            let max = self.max_scroll;
            let next = self
                .draft
                .scroll
                .unwrap_or(max)
                .saturating_add_signed(dy)
                .min(max);
            self.draft.scroll = (next < max).then_some(next);
            if dy < 0 && next == 0 {
                self.request_older();
            }
        }
    }
    pub(crate) fn open_recent(&mut self, index: usize, open: bool) {
        if let Some(row) = self.recent.get(index) {
            self.out
                .push(json!({"action":"recent","value":row["value"],"open":open}));
        }
    }
    fn choose(&mut self, open: bool) {
        let m = self.menu.as_ref().unwrap();
        let id = &m.data["id"];
        if m.data["input"] == true {
            self.out.push(json!({"id":id,"text":m.edit.text}));
        } else if m.view.is_some() {
            self.out.push(json!({"id":id}));
        } else if let Some(&index) = m.matches.get(m.select) {
            if m.data["hive"].is_object() {
                return;
            }
            if m.data["pluginCatalog"].is_object() {
                self.out.push(
                    json!({"id": id, "plugin": m.data["rows"][index], "filter": m.edit.text}),
                );
                return;
            }
            if m.data["sessions"] == true
                || m.data["directory"] == true
                || m.data["remoteSearch"] == true
            {
                self.out
                    .push(json!({"id":id,"value":m.data["rows"][index]["value"],"open":open,"filter":m.edit.text}));
                return;
            }
            self.out
                .push(json!({"id":id,"index":index,"open":open,"filter":m.edit.text}));
        }
    }
    fn notify_removed(&mut self, mut ids: Vec<i64>) {
        ids.retain(|id| !self.draft.edit.images.iter().any(|m| m.id == *id));
        if !ids.is_empty() {
            self.out
                .push(json!({"action":"removeImages","ids":ids,"draft":self.head["id"]}));
        }
    }

    pub fn replace_external(&mut self, text: String) {
        let old = self.draft.edit.image_ids();
        self.draft.recall = None;
        self.draft.edit.replace_external(text);
        self.notify_removed(old);
    }

    pub fn event(&mut self, e: Event) {
        if let Some(dialog) = &mut self.interrupt {
            if let Some(stop) = dialog.event(e) {
                self.interrupt = None;
                if stop {
                    self.out
                        .push(json!({"action":"stop","target":self.head["stopTarget"]}));
                }
            }
            return;
        }
        let old = self.draft.edit.image_ids();
        let ticket = self.ticket;
        let browsing = self.draft.recall;
        let previous = self.draft.edit.text.len();
        self.handle_event(e);
        if browsing == self.draft.recall && previous != self.draft.edit.text.len() {
            self.draft.recall = None;
        }
        if ticket == self.ticket && !old.is_empty() {
            self.notify_removed(old);
        }
    }

    fn handle_event(&mut self, e: Event) {
        if self.menu.is_none() && self.diagram_event(&e) {
            return;
        }
        if self.reading_event(&e) {
            return;
        }
        if let Some(m) = &self.menu
            && crate::review::handle(&e, &m.data, &mut self.out)
        {
            return;
        }
        if let Some(m) = &mut self.menu
            && let Some(image) = &mut m.picture
        {
            return image.event(e, &m.data, &mut self.out);
        }
        if let Some(m) = &mut self.menu
            && let Some(form) = &mut m.form
        {
            return form.event(&e, &m.data["id"], &mut self.out);
        }
        if let Some(m) = &mut self.menu
            && m.progress.is_some()
        {
            let delta = match e {
                Event::Key(k) if k.kind != KeyEventKind::Release => match k.code {
                    Esc | Char('h') => {
                        self.out.push(json!({"id":m.data["id"], "cancel":true}));
                        return;
                    }
                    Enter if m.data["progress"]["done"] == true => {
                        self.out.push(json!({"id":m.data["id"]}));
                        return;
                    }
                    Up | Char('k' | 'p') => -1,
                    Down | Char('j' | 'n') => 1,
                    PageUp => -5,
                    PageDown => 5,
                    _ => return,
                },
                Event::Mouse(mouse) if mouse.kind == Mouse::ScrollUp => -3,
                Event::Mouse(mouse) if mouse.kind == Mouse::ScrollDown => 3,
                _ => return,
            };
            self.navigate(delta, false);
            return;
        }
        match e {
            Event::Paste(s) => {
                let text = rich::clean(&s.replace("\r\n", "\n").replace('\r', "\n"));
                if let Some(m) = self.menu.as_mut() {
                    m.vim = false;
                    m.edit.insert(&text);
                    m.edited(&mut self.out);
                } else {
                    self.panels.focus = None;
                    self.draft.edit.insert(&text);
                    self.skill_dismissed = false;
                    self.selected = None;
                }
            }
            Event::Mouse(m) if self.menu.is_none() && self.panel_mouse(m) => {}
            Event::Mouse(m) => match m.kind {
                Mouse::ScrollUp => self.navigate(-3, true),
                Mouse::ScrollDown => self.navigate(3, true),
                Mouse::Down(_) => {
                    if let Some((_, i)) = self
                        .hit
                        .iter()
                        .find(|(area, _)| area.contains((m.column, m.row).into()))
                    {
                        if let Some(menu) = &mut self.menu {
                            menu.select = *i;
                            self.choose(false);
                        } else {
                            self.selected = Some(*i);
                            self.key(KeyEvent::new(Enter, M::NONE));
                        }
                    }
                }
                _ => {}
            },
            Event::Key(k) if k.kind != KeyEventKind::Release => self.key(k),
            _ => {}
        }
    }
    pub(crate) fn binding(&self, combo: &str) -> Option<&str> {
        if self.head["keys"].is_object() {
            return self.head["keys"][combo].as_str();
        }
        match combo {
            "ctrl+k" => Some("switch"),
            "ctrl+x" => Some("new"),
            "ctrl+o" => Some("open"),
            "alt+a" => Some("agent"),
            "ctrl+r" => Some("resume"),
            "ctrl+y" => Some("answer"),
            "ctrl+t" => Some("tools"),
            _ => None,
        }
    }

    fn key(&mut self, mut k: KeyEvent) {
        let ctrl = k.modifiers.contains(M::CONTROL);
        self.notice.clear();
        let alt_a = k.modifiers == M::ALT && k.code == Char('a');
        if self.menu.is_none() && !alt_a && self.panel_key(k) {
            return;
        }
        if let Some(m) = &mut self.menu
            && m.vim
            && !ctrl
        {
            k.code = match k.code {
                Char(c @ ('p' | 'd')) if m.data["folderShortcuts"] == true => {
                    if let Some(&index) = m.matches.get(m.select) {
                        self.out.push(json!({"id":m.data["id"],"index":index,"shortcut":c,"filter":m.edit.text}));
                    }
                    return;
                }
                Char('v') if m.data["hive"].is_object() => {
                    self.out
                        .push(json!({"action":"hiveLayout", "menu":m.data["id"]}));
                    return;
                }
                Char('i') if m.data["hive"].is_object() => {
                    m.data["showActivity"] = Value::Bool(m.data["showActivity"] != true);
                    m.scroll = 0;
                    return;
                }
                Char('g' | 'G') if m.data["pluginCatalog"].is_object() => {
                    m.select = if k.code == Char('g') {
                        0
                    } else {
                        m.matches.len().saturating_sub(1)
                    };
                    return;
                }
                Char('g' | 'G') if m.view.is_some() => {
                    m.scroll = if k.code == Char('g') {
                        0
                    } else {
                        self.max_scroll
                    };
                    return;
                }
                Char('j') => Down,
                Char('k') => Up,
                Char('h') => Esc,
                Char('l') if m.data["sessionOptions"] == true => {
                    if let Some(&index) = m.matches.get(m.select) {
                        self.out.push(json!({"id":m.data["id"],"value":m.data["rows"][index]["value"],"options":true,"filter":m.edit.text}));
                    }
                    return;
                }
                Char('l') => Enter,
                Char('/') if m.view.is_none() => {
                    m.vim = false;
                    return;
                }
                Char(_) => {
                    m.vim = false;
                    k.code
                }
                other => other,
            };
        }
        if let Some(m) = &mut self.menu
            && matches!(k.code, PageUp | PageDown)
        {
            let direction = if k.code == PageUp { -1 } else { 1 };
            if m.detail_page > 0 {
                m.scroll = m
                    .scroll
                    .saturating_add_signed(direction * m.detail_page as isize)
                    .min(self.max_scroll);
            } else {
                self.navigate(direction * self.page.max(1) as isize, false);
            }
            return;
        }
        let navigation = ctrl && matches!(k.code, Char('n' | 'p'));
        if navigation {
            k.code = if k.code == Char('n') { Down } else { Up };
        }
        if matches!(k.code, Up | Down) {
            let list = match &self.menu {
                Some(menu) => menu.data["input"] != true,
                None => {
                    !self.suggestions().is_empty()
                        || (navigation
                            && !self.draft.edit.text.contains('\n')
                            && self.head["session"] == true)
                }
            };
            if list {
                self.navigate(if k.code == Up { -1 } else { 1 }, false);
                return;
            }
        }
        if let Some(m) = &mut self.menu {
            let id = &m.data["id"];
            match k.code {
                Char('c') if ctrl && self.head["status"] == "Waiting" => {
                    self.out.push(json!({"action":"stop"}))
                }
                Esc if m.data["pluginCatalog"].is_object() && !m.vim => {
                    m.vim = true;
                }
                Esc if m.data["remoteSearch"] == true && !m.edit.text.is_empty() => {
                    m.edit = Edit::default();
                    m.vim = true;
                    m.edited(&mut self.out);
                }
                Esc | Char('c') if k.code == Esc || ctrl => {
                    let mut answer = json!({"id":id,"cancel":true});
                    if m.data["keepDraft"] == true && m.data["secret"] != true {
                        answer["draft"] = json!(m.edit.text);
                    }
                    self.out.push(answer)
                }
                Enter => self.choose(false),
                Char('o') if ctrl => self.choose(true),
                Tab | BackTab if m.data["input"] != true && !m.matches.is_empty() => {
                    let back = k.code == BackTab || k.modifiers.contains(M::SHIFT);
                    self.navigate(if back { -1 } else { 1 }, false);
                }
                Tab if m.data["complete"] == true => self
                    .out
                    .push(json!({"action":"complete","menu":id,"text":m.edit.text})),
                _ if m.view.is_none() => {
                    m.edit.key(k);
                    m.edited(&mut self.out);
                }
                _ => {}
            }
            return;
        }
        if (ctrl || alt_a)
            && let Char(c) = k.code
        {
            if c == 'l' {
                if self.panels.focus.is_none()
                    && let Some((name, ..)) = self.suggestions().get(self.selected.unwrap_or(0))
                {
                    if name.starts_with('$') {
                        self.complete_skill(name.clone());
                    } else {
                        self.draft.edit = Edit::new(format!("/{name} "));
                        self.selected = None;
                    }
                }
                return;
            }
            let combo = if alt_a { "alt+a" } else { &format!("ctrl+{c}") };
            if combo != "ctrl+a"
                && let Some(name) = self.binding(combo)
            {
                if name == "answer" && !self.requests().is_empty() {
                    self.open_request(self.panels.selected_request());
                } else {
                    self.out.push(json!({"action":"quick","name":name}));
                }
                return;
            }
            match c {
                's' if self.panels.focus.is_none() => k.code = Tab,
                'c' => {
                    if !self.draft.edit.text.is_empty() {
                        self.draft.edit = Edit::default();
                    } else if self.head["status"] == "Working" || self.head["status"] == "Waiting" {
                        self.out.push(json!({"action":"stop"}));
                    } else {
                        self.quit = true;
                    }
                    return;
                }
                'd' if self.draft.edit.text.is_empty() => {
                    self.quit = true;
                    return;
                }
                'g' => {
                    self.edit = Some((0, self.draft.edit.text.clone()));
                    return;
                }
                'v' => {
                    self.pasting = Some(std::time::Instant::now());
                    self.out.push(json!({"action":"paste"}));
                    return;
                }
                _ => {}
            }
        }
        let choices = self.suggestions();
        match k.code {
            Up | Down
                if k.modifiers.is_empty()
                    && (self.draft.edit.text.is_empty() || self.draft.recall.is_some()) =>
            {
                self.recall_prompt(k.code == Up);
            }
            Esc => {
                let dismiss_skill = !choices.is_empty() && self.skill_query().is_some();
                self.selected = None;
                if dismiss_skill {
                    self.skill_dismissed = true;
                } else if self.draft.edit.text.starts_with('/') {
                    self.draft.edit = Edit::default();
                } else if self.draft.scroll.is_some() {
                    self.draft.scroll = None;
                } else if self.head["stopTarget"].is_object() {
                    self.interrupt = Some(Default::default());
                }
            }
            Enter if k.modifiers.intersects(M::ALT | M::SHIFT) => self.draft.edit.insert("\n"),
            Tab if !ctrl && !choices.is_empty() => {}
            Enter | Tab => {
                let selected = self.selected.unwrap_or(0);
                if k.code == Enter
                    && let Some((name, ..)) = choices.get(selected)
                {
                    if let Some(skill) = name.strip_prefix('$') {
                        if self.selected.is_some() || self.skill_query() != Some(skill) {
                            self.complete_skill(name.clone());
                            return;
                        }
                    } else {
                        self.draft.edit = Edit::new(format!("/{name}"));
                        self.selected = None;
                    }
                }
                if self.draft.edit.text.trim().is_empty() {
                    return;
                }
                self.ticket += 1;
                let edit = std::mem::take(&mut self.draft.edit);
                self.out.push(json!({
                    "ticket":self.ticket, "text":edit.prompt(), "queue":k.code==Tab,
                    "imageIds":edit.image_ids(), "imageOffsets":edit.image_offsets()
                }));
                self.sent.insert(self.ticket, edit);
                self.draft.scroll = None;
            }
            Char('@')
                if self.draft.edit.text[..self.draft.edit.pos]
                    .chars()
                    .next_back()
                    .is_none_or(char::is_whitespace) =>
            {
                self.out.push(json!({"action":"files"}));
            }
            _ => {
                self.selected = None;
                self.skill_dismissed = false;
                self.draft.edit.key(k);
            }
        }
    }
}
