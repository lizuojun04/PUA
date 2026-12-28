use super::{Lines, VisualLayout, gap, placeholder, wrap};
use crate::palette::TABLE_RULE;
use pulldown_cmark::Alignment;
use ratatui::prelude::*;

pub(crate) fn tsv(source: &str, width: usize) -> Lines {
    let rows = source
        .strip_suffix('\n')
        .unwrap_or(source)
        .split('\n')
        .map(|row| row.split('\t').map(|s| Line::from(s.to_owned())).collect())
        .collect();
    tables(&[rows], width, &[], &mut VisualLayout::new(None))
        .into_iter()
        .flat_map(|line| wrap(line, width))
        .collect()
}

pub(super) fn block(line: &mut Line<'static>, span: Span<'static>) {
    if let Some(last) = line.spans.last_mut()
        && last.content != "\n"
    {
        if !placeholder(last) {
            let n = last.content.trim_end().len();
            last.content.to_mut().truncate(n);
        }
        line.push_span("\n");
    }
    line.push_span(span);
    line.push_span("\n");
}

fn cell_lines<'a>(cell: &'a Line<'static>) -> impl Iterator<Item = &'a [Span<'static>]> {
    let spans = cell
        .spans
        .strip_suffix(&[Span::raw("\n")])
        .unwrap_or(&cell.spans);
    spans.split(|span| span.content == "\n")
}

pub(super) fn tables(
    groups: &[Vec<Lines>],
    width: usize,
    align: &[Alignment],
    layout: &mut VisualLayout,
) -> Lines {
    let rows = groups.iter().flatten();
    let n = rows.clone().map(Vec::len).max().unwrap_or(0);
    if n == 0 {
        return vec![];
    }
    let mut sizes = (0..n)
        .map(|i| {
            rows.clone()
                .filter_map(|r| r.get(i))
                .flat_map(cell_lines)
                .map(|spans| spans.iter().map(Span::width).sum::<usize>())
                .max()
                .unwrap_or(1)
                .max(2)
        })
        .collect::<Vec<_>>();
    let space = width.saturating_sub(3 * (n - 1));
    let mut budget = space;
    let mut indices = (0..n).collect::<Vec<_>>();
    indices.sort_by_key(|&i| sizes[i]);
    for (j, i) in indices.into_iter().enumerate() {
        sizes[i] = sizes[i].min((budget / (n - j)).max(3));
        budget = budget.saturating_sub(sizes[i]);
    }
    let mut out = vec![];
    for rows in groups {
        gap(&mut out);
        draw_table(rows, &sizes, align, &mut out, layout);
    }
    out
}
fn draw_table(
    rows: &[Lines],
    sizes: &[usize],
    align: &[Alignment],
    out: &mut Lines,
    layout: &mut VisualLayout,
) {
    let rule = Line::from(
        sizes
            .iter()
            .map(|w| "─".repeat(*w))
            .collect::<Vec<_>>()
            .join("─┼─"),
    )
    .fg(TABLE_RULE);
    for (i, row) in rows.iter().enumerate() {
        if i > 0 {
            out.push(rule.clone());
        }
        let media = row.iter().any(|cell| cell.spans.iter().any(placeholder));
        let cells = sizes
            .iter()
            .enumerate()
            .map(|(k, &w)| {
                row.get(k)
                    .into_iter()
                    .flat_map(cell_lines)
                    .flat_map(|spans| wrap(Line::from(spans.to_vec()), w))
                    .flat_map(|line| layout.expand_cell(line))
                    .collect::<Lines>()
            })
            .collect::<Vec<_>>();
        let height = cells.iter().map(Vec::len).max().unwrap_or(0);
        for y in 0..height {
            let mut line = Line::default();
            for (k, (cell, &size)) in cells.iter().zip(sizes).enumerate() {
                if k > 0 {
                    line.push_span(" │ ".fg(TABLE_RULE));
                }
                let mut pad = size;
                let offset = if media { (height - cell.len()) / 2 } else { 0 };
                if let Some(value) = y.checked_sub(offset).and_then(|j| cell.get(j)) {
                    pad = size.saturating_sub(value.width());
                    let before = if value.alignment.is_some() {
                        pad / 2
                    } else {
                        match align.get(k) {
                            Some(Alignment::Center) => pad / 2,
                            Some(Alignment::Right) => pad,
                            _ => 0,
                        }
                    };
                    if before != 0 {
                        line.push_span(" ".repeat(before));
                        pad -= before;
                    }
                    line.spans.extend(value.spans.iter().cloned());
                }
                line.push_span(" ".repeat(pad));
            }
            out.push(if i == 0 { line.bold() } else { line });
        }
    }
}
