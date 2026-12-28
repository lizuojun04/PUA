use super::{
    Art, Diagram, Kind, Layout, cell_size, math, palette, placeholder,
    rich::{self, Lines},
};
use ratatui::prelude::*;

#[derive(Default)]
pub(super) struct Cell {
    pub head: Line<'static>,
    pub fitted: Option<(super::Texture, u32, u32)>,
}

impl Diagram {
    fn fallback(&self) -> Span<'static> {
        match (&self.kind, &self.art) {
            (Kind::Picture, None) => "Loading image…".fg(palette::SUBTEXT0),
            (Kind::Picture, Some(Art::Failed(message))) => (*message).fg(palette::CORAL),
            _ => self.src.to_string().fg(palette::TEAL),
        }
    }

    pub(super) fn cell_cols(&self) -> usize {
        match &self.art {
            Some(Art::Image(_, w, h)) => {
                let (cw, ch) = cell_size();
                let px = *w as f32;
                let cols = match self.kind {
                    Kind::Picture => (px / cw).min(14. * ch * px / (*h as f32 * cw)),
                    Kind::Display => px * ch / (cw * math::EM * 0.88),
                    _ => px * ch / (cw * math::ROW),
                };
                (cols.round() as usize).max(1)
            }
            Some(Art::Text(lines)) => lines.iter().map(Line::width).max().unwrap_or(1),
            _ => self.fallback().width(),
        }
    }

    fn cell_content(&mut self, width: usize) -> Lines {
        let mut rows = match &self.art {
            Some(Art::Image(texture, w, h)) => {
                let (cw, ch) = cell_size();
                self.width = width;
                let height = (width as f32 * cw * *h as f32 / (*w as f32 * ch)).round() as usize;
                let height = if self.kind == Kind::Picture {
                    height.clamp(1, 14)
                } else {
                    height.max(1)
                };
                // Kitty stretches placements to whole cells. Pad the thumbnail
                // when rounding changes the aspect, keeping the original for F1.
                let (tw, th) = (
                    (2. * width as f32 * cw).round() as u32,
                    (2. * height as f32 * ch).round() as u32,
                );
                let needs_fit = (tw as f32 * *h as f32 / *w as f32).round() as u32 != th;
                let cell = self.cell.as_mut().unwrap();
                if !needs_fit {
                    cell.fitted = None;
                } else if !matches!(cell.fitted, Some((_,w,h)) if w==tw && h==th) {
                    cell.fitted = texture.fit(tw, th).map(|t| (t, tw, th));
                }
                vec![Line::default(); height]
            }
            Some(Art::Text(lines)) if self.kind == Kind::Picture && lines[0].width() > width => {
                let cols = lines[0].width();
                let height = (lines.len() * width / cols).max(1);
                (0..height)
                    .map(|y| {
                        let row = &lines[y * lines.len() / height];
                        Line::from(
                            (0..width)
                                .map(|x| row.spans[x * cols / width].clone())
                                .collect::<Vec<_>>(),
                        )
                    })
                    .collect()
            }
            Some(Art::Text(lines)) => lines
                .iter()
                .flat_map(|l| rich::wrap(l.clone(), width))
                .collect(),
            _ => rich::wrap(Line::from(self.fallback()), width),
        };
        for line in &mut rows {
            line.push_span(" ".repeat(width.saturating_sub(line.width())));
        }
        self.height = rows.len();
        rows
    }
}

impl Layout<'_> {
    pub fn add_cell(&mut self, src: String, kind: Kind) -> Span<'static> {
        self.insert(src, kind, true)
    }

    // Reserve the full rectangle before row alignment. The top-left marker is
    // resolved after wrapping, quoting and list indentation have fixed x/y.
    pub fn expand_cell(&mut self, line: Line<'static>) -> Lines {
        if !line.spans.iter().any(placeholder) {
            return vec![line];
        }
        let mut parts = vec![];
        let mut center = false;
        let mut height = 1;
        for span in line.spans {
            let width = span.width();
            let rows = if placeholder(&span) {
                let id = span.content.trim().parse::<usize>().unwrap();
                let d = &mut self.items[id];
                center |= d.kind != Kind::Inline;
                let mut rows = d.cell_content(width);
                d.cell.as_mut().unwrap().head = std::mem::replace(&mut rows[0], Line::from(span));
                rows
            } else {
                vec![Line::from(span)]
            };
            height = height.max(rows.len());
            parts.push((width, rows));
        }
        let base = if center {
            Line::default().centered()
        } else {
            Line::default()
        };
        let mut result = vec![base; height];
        for (width, mut rows) in parts {
            let start = (height - rows.len()) / 2;
            for (y, row) in result.iter_mut().enumerate() {
                if let Some(part) = y.checked_sub(start).and_then(|i| rows.get_mut(i)) {
                    row.spans.append(&mut part.spans);
                } else {
                    row.push_span(" ".repeat(width));
                }
            }
        }
        result
    }
}
