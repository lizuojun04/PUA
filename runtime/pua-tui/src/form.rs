use crate::{editor::Edit, rich};
use crossterm::event::{
    Event, KeyCode::*, KeyEventKind, KeyModifiers as M, MouseEventKind as Mouse,
};
use ratatui::layout::Rect;
use serde::Deserialize;
use serde_json::{Value, json};

#[derive(Deserialize, Default)]
#[serde(default)]
pub struct Field {
    pub name: String,
    pub label: String,
    pub kind: String,
    pub choices: Vec<Value>,
    pub placeholder: String,
    pub preview: String,
    pub secret: bool,
    pub multiline: bool,
    pub complete: bool,
    refresh: bool,
}

#[derive(Deserialize, Default)]
#[serde(default)]
pub struct Form {
    pub fields: Vec<Field>,
    pub values: Value,
    pub message: String,
    pub error: String,
    focus: String,
    #[serde(skip)]
    pub index: usize,
    #[serde(skip)]
    pub edit: Option<Edit>,
    pub first: usize,
    #[serde(skip)]
    pub pending: bool,
    #[serde(skip)]
    pub hits: Vec<(Rect, usize)>,
    #[serde(skip)]
    pub cells: Vec<crate::grid::Cell>,
}

impl Form {
    pub fn new(data: Value) -> Result<Self, serde_json::Error> {
        let mut form: Self = serde_json::from_value(data)?;
        form.index = form
            .fields
            .iter()
            .position(|f| f.name == form.focus && !f.name.is_empty())
            .or_else(|| form.fields.iter().position(|f| !f.name.is_empty()))
            .unwrap();
        Ok(form)
    }
    fn commit(&mut self) {
        if let Some(edit) = self.edit.take() {
            self.values[&self.fields[self.index].name] = Value::String(edit.text);
        }
    }
    fn start_edit(&mut self) {
        let field = &self.fields[self.index];
        if field.kind.is_empty() && self.edit.is_none() {
            self.edit = Some(Edit::new(
                self.values[&field.name].as_str().unwrap_or("").to_owned(),
            ));
        }
    }
    fn step(&mut self, dir: isize) {
        self.commit();
        loop {
            self.index =
                (self.index as isize + dir).rem_euclid(self.fields.len() as isize) as usize;
            if !self.fields[self.index].name.is_empty() {
                break;
            }
        }
    }
    fn vertical(&mut self, dir: isize) {
        let index = self.index;
        self.step(dir);
        let Some(&cell) = self.cells.get(index) else {
            return;
        };
        while self.cells[self.index].offset == cell.offset && self.index != index {
            self.step(dir);
        }
        let target = self.cells[self.index];
        if target.cols > 0 {
            let start = self.index - target.col;
            let count = self.cells[start..]
                .iter()
                .take_while(|c| c.offset == target.offset)
                .count();
            self.index = start + cell.col.min(count - 1);
        }
    }
    fn send(&mut self, id: &Value, action: &str, out: &mut Vec<Value>) {
        self.commit();
        self.pending = true;
        out.push(json!({"id":id,"action":action,"values":self.values,"first":self.first,"focus":self.fields[self.index].name}));
    }
    pub fn event(&mut self, e: &Event, id: &Value, out: &mut Vec<Value>) {
        if self.pending {
            return;
        }
        let before = self.index;
        let refresh = self.edit.is_some() && self.fields[before].refresh;
        let sent = out.len();
        self.input(e, id, out);
        if refresh && self.edit.is_none() && out.len() == sent {
            self.send(id, &self.fields[before].name.clone(), out);
        }
    }

    fn input(&mut self, e: &Event, id: &Value, out: &mut Vec<Value>) {
        let key = match e {
            Event::Key(k) if k.kind != KeyEventKind::Release => *k,
            Event::Paste(text) => {
                self.start_edit();
                if let Some(edit) = &mut self.edit {
                    edit.insert(&rich::clean(
                        &text.replace("\r\n", "\n").replace('\r', "\n"),
                    ));
                }
                return;
            }
            Event::Mouse(m) => {
                match m.kind {
                    Mouse::ScrollUp => self.vertical(-1),
                    Mouse::ScrollDown => self.vertical(1),
                    Mouse::Down(_) => {
                        if let Some(&(_, index)) = self
                            .hits
                            .iter()
                            .find(|(r, _)| r.contains((m.column, m.row).into()))
                        {
                            self.commit();
                            self.index = index;
                            self.activate(id, 1, out);
                        }
                    }
                    _ => {}
                }
                return;
            }
            _ => return,
        };
        let ctrl = key.modifiers.contains(M::CONTROL);
        match key.code {
            Esc if self.edit.is_some() => self.commit(),
            Esc | Char('c') if key.code == Esc || ctrl => out.push(json!({"id":id,"cancel":true})),
            Char('s') if ctrl => self.send(id, ":save", out),
            Char('p') if ctrl => self.step(-1),
            Char('n') if ctrl => self.step(1),
            BackTab => self.step(-1),
            Tab => self.step(if key.modifiers.contains(M::SHIFT) {
                -1
            } else {
                1
            }),
            Char('f') if ctrl && self.fields[self.index].complete => {
                self.start_edit();
                out.push(json!({"action":"complete","menu":id,"field":self.fields[self.index].name,"text":self.edit.as_ref().unwrap().text}));
            }
            Enter if self.edit.is_some() => self.step(1),
            Up | Down if !self.fields[self.index].multiline => {
                self.vertical(if key.code == Up { -1 } else { 1 })
            }
            Char('j') if ctrl && !self.fields[self.index].multiline => {}
            _ if self.edit.is_some() => self.edit.as_mut().unwrap().key(key),
            Up | Char('k') => self.vertical(-1),
            Down | Char('j') => self.vertical(1),
            Home | End => {
                self.index = if key.code == Home {
                    self.fields.len() - 1
                } else {
                    0
                };
                self.step(if key.code == Home { 1 } else { -1 });
            }
            PageDown | PageUp => {
                let dir = if key.code == PageDown { 1 } else { -1 };
                for _ in 0..self.hits.len().saturating_sub(1).max(1) {
                    let old = self.index;
                    self.step(dir);
                    if (self.index as isize - old as isize) * dir < 0 {
                        self.index = old;
                        break;
                    }
                }
            }
            Left | Char('h') if self.fields[self.index].kind == "check" => self.step(-1),
            Right | Char('l') if self.fields[self.index].kind == "check" => self.step(1),
            Left | Char('h') => self.activate(id, -1, out),
            Right | Enter | Char('l' | ' ') => self.activate(id, 1, out),
            _ => {
                self.start_edit();
                if let Some(edit) = &mut self.edit {
                    edit.key(key);
                }
            }
        }
    }
    pub fn complete(&mut self, field: &Value, text: String) {
        if field.as_str() == Some(self.fields[self.index].name.as_str()) && self.edit.is_some() {
            self.edit = Some(Edit::new(text));
        }
    }
    fn activate(&mut self, id: &Value, dir: isize, out: &mut Vec<Value>) {
        let field = &self.fields[self.index];
        let name = field.name.clone();
        match field.kind.as_str() {
            "choice" => {
                let value = &mut self.values[&name];
                let i = field
                    .choices
                    .iter()
                    .position(|o| o["value"] == *value)
                    .unwrap_or(0);
                let j = (i as isize + dir).rem_euclid(field.choices.len() as isize) as usize;
                *value = field.choices[j]["value"].clone();
            }
            "toggle" | "check" => self.values[&name] = Value::Bool(self.values[&name] != true),
            "button" if dir > 0 => return self.send(id, &name, out),
            "" => return self.start_edit(),
            _ => return,
        }
        if field.refresh {
            self.send(id, &name, out);
        }
    }
}
