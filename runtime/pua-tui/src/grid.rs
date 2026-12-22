use crate::{form::Field, rich};
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

fn columns(width: usize, labels: impl Iterator<Item = usize>, padding: usize) -> usize {
    (width / (labels.max().unwrap_or_default() + padding)).max(1)
}

pub fn table(items: &[&str], width: usize) -> rich::Lines {
    let cols = columns(width, items.iter().map(|s| s.width()), 3).min(items.len().max(1));
    let size = width / cols;
    let mut lines = vec![];
    for row in items.chunks(cols) {
        if cols == 1 {
            lines.extend(rich::wrap(Line::from(row[0].to_owned()), width));
            continue;
        }
        let mut line = Line::default();
        for (i, item) in row.iter().enumerate() {
            if i > 0 {
                line.push_span(" │ ".dark_gray());
            }
            line.push_span(item.to_string());
            if i + 1 < row.len() {
                line.push_span(" ".repeat(size - item.width() - 3));
            }
        }
        lines.push(line);
    }
    lines
}

#[derive(Clone, Copy, Default)]
pub struct Cell {
    pub offset: usize,
    pub col: usize,
    pub cols: usize,
}

// A run of checks shares display rows, but keeps one field per keyboard/mouse target.
pub fn layout(fields: &[Field], width: usize, roomy: bool) -> (Vec<Cell>, usize) {
    let mut cells = Vec::with_capacity(fields.len());
    let mut offset = 0;
    let spacing = if roomy { 2 } else { 1 };
    let mut rest = fields;
    while let Some(field) = rest.first() {
        if field.kind == "check" {
            let n = rest.iter().take_while(|f| f.kind == "check").count();
            let cols = columns(width, rest[..n].iter().map(|f| f.label.width()), 8).min(n);
            for i in 0..n {
                cells.push(Cell {
                    offset: offset + i / cols,
                    col: i % cols,
                    cols,
                });
            }
            offset += n.div_ceil(cols) + spacing - 1;
            rest = &rest[n..];
        } else {
            cells.push(Cell {
                offset,
                ..Cell::default()
            });
            offset += if field.kind == "section" { 3 } else { spacing };
            rest = &rest[1..];
        }
    }
    (cells, offset - (spacing - 1))
}
