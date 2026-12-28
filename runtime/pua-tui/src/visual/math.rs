use super::{Art, Diagram, Kind, Output, cell_size, palette, placeholder, rich, unicode};
use latex_rust::{
    Color, Dim, MathFont, MathNode, MathStyle, SvgOptions, layout_with_em_size_pt, render_svg,
};
use ratatui::prelude::{Line, Span, Stylize};
use resvg::{tiny_skia, usvg};
use std::sync::LazyLock;
use unicode_width::UnicodeWidthStr;

pub(super) fn render(src: &str, display: bool, graphics: bool, table: bool) -> Output {
    let Ok(ast) = latex_rust::parse(src) else {
        return Output::Source;
    };
    if graphics && let Some(png) = raster(&ast, display, table) {
        return png;
    }
    unicode::render(&ast, display).map_or(Output::Source, Output::Text)
}

pub(super) const EM: f32 = 64.;
pub(super) const ROW: f32 = 76.;
const FRAME_INSET: usize = 4;
fn raster(ast: &MathNode, display: bool, table: bool) -> Option<Output> {
    static FONT: LazyLock<Option<MathFont>> = LazyLock::new(|| MathFont::stix_two_math().ok());
    let font = FONT.as_ref()?;
    let opts = SvgOptions {
        font_size_pt: Dim::from_i64(48),
        display,
        color: if display {
            Color::rgb(245, 249, 252)
        } else {
            Color::rgb(69, 227, 216)
        },
    };
    let style = if display {
        MathStyle::Display
    } else {
        MathStyle::Text
    };
    let layout = layout_with_em_size_pt(ast, font, style, &opts.font_size_pt).ok()?;
    let svg = render_svg(&layout, font, &opts).ok()?;
    // The SVG consists solely of glyph outlines and rules from the math font.
    let tree = usvg::Tree::from_str(&svg, &Default::default(), &Default::default()).ok()?;
    let size = tree.size();
    let (cw, ch) = cell_size();
    let row = if display { EM * 0.88 } else { ROW };
    let col = row * cw / ch;
    let multiline = display || table;
    let scale = (4096. / size.width().max(size.height()))
        .min(if multiline {
            1.
        } else {
            (row - 4.) / size.height()
        })
        .min(1.);
    let w = size.width() * scale;
    let h = size.height() * scale;
    let cols = ((w + 6.) / col).ceil().max(2.);
    let rows = if multiline {
        ((h + 10.) / row).ceil()
    } else {
        1.
    };
    let mut pixels =
        tiny_skia::Pixmap::new((cols * col).round() as u32, (rows * row).round() as u32)?;
    let dx = (pixels.width() as f32 - w) / 2.;
    let dy = if multiline {
        (pixels.height() as f32 - h) / 2.
    } else {
        let ascent = f32::from_bits(layout.height.to_ieee32_bits()) * EM * scale;
        (row * 0.77 - ascent).clamp(0., (row - h).max(0.))
    };
    resvg::render(
        &tree,
        tiny_skia::Transform::from_row(scale, 0., 0., scale, dx, dy),
        &mut pixels.as_mut(),
    );
    Some(Output::Png(
        pixels.encode_png().ok()?,
        pixels.width(),
        pixels.height(),
    ))
}

impl Diagram {
    pub(super) fn inline_cols(&self) -> usize {
        match &self.art {
            Some(Art::Image(_, w, h)) => {
                let (cw, ch) = cell_size();
                (*w as f32 * ch / (*h as f32 * cw)).round() as usize
            }
            Some(Art::Text(lines)) => lines[0].width(),
            _ => self.src.width(),
        }
    }
    pub(super) fn inline_span(&mut self, cols: usize) -> Span<'static> {
        let text = match &self.art {
            Some(Art::Image(..)) => {
                self.width = cols;
                return " ".repeat(cols).into();
            }
            Some(Art::Text(lines)) => lines[0].to_string(),
            _ => self.src.to_string(),
        };
        let text = crate::sessions::clip(text, cols as u16, false);
        let pad = " ".repeat(cols.saturating_sub(text.width()));
        (text + &pad).fg(palette::TEAL)
    }
    fn measure_formula(&mut self, width: usize) -> bool {
        let (Kind::Display, Some(Art::Image(_, w, h))) = (self.kind, &self.art) else {
            return false;
        };
        let (cw, ch) = cell_size();
        let natural = (*w as f32 * ch / (cw * EM * 0.88)).round() as usize;
        self.width = natural.clamp(1, width.saturating_sub(2 * FRAME_INSET).max(1));
        self.height = (self.width as f32 * cw * (*h as f32) / (*w as f32 * ch))
            .round()
            .max(1.) as usize;
        true
    }

    fn single_line(&self) -> bool {
        let src = self.src.trim();
        !src.contains('\n') && !src.contains(r"\\")
    }

    pub(super) fn formula_text(&self, width: usize) -> rich::Lines {
        match &self.art {
            Some(Art::Text(lines)) => {
                let cols = lines.iter().map(Line::width).max().unwrap_or(0);
                if cols > width {
                    return rich::code_block(self.source(), "math", width);
                }
                let pad = " ".repeat((width - cols) / 2);
                lines
                    .iter()
                    .cloned()
                    .map(|mut l| {
                        l.spans.insert(0, pad.clone().into());
                        l
                    })
                    .collect()
            }
            _ => rich::code_block(self.source(), "math", width),
        }
    }
}

// Each formula needs its own image bounds and source for scrolling and F1 preview.
pub(super) fn frame(
    items: &mut [Diagram],
    first: usize,
    prefix: &Line<'static>,
    lines: &mut std::vec::IntoIter<Line<'static>>,
    width: usize,
    top: usize,
) -> Option<rich::Lines> {
    if width < 7 || !items[first].measure_formula(width) {
        return None;
    }
    let mut group = vec![first];
    let mut widest = items[first].width;
    if items[first].single_line() {
        let mut consumed = 0;
        for (i, row) in lines.as_slice().iter().enumerate() {
            let Some(rest) = row.spans.strip_prefix(prefix.spans.as_slice()) else {
                break;
            };
            if rest
                .iter()
                .all(|s| !placeholder(s) && s.content.trim().is_empty())
            {
                continue;
            }
            let [span] = rest else { break };
            if !placeholder(span) {
                break;
            }
            let id = span.content.trim().parse::<usize>().unwrap();
            let next = &mut items[id];
            if next.cell.is_some() || !next.single_line() || !next.measure_formula(width) {
                break;
            }
            group.push(id);
            widest = widest.max(next.width);
            consumed = i + 1;
        }
        if consumed > 0 {
            lines.nth(consumed - 1);
        }
    }
    let frame = (widest + 2 * FRAME_INSET).min(width);
    let margin = (width - frame) / 2;
    let pad = " ".repeat(margin);
    let rule = "─".repeat(frame - 2);
    let mut body = vec![Line::from(format!("{pad}╭{rule}╮")).fg(palette::OVERLAY1)];
    let middle = Line::from(format!("{pad}│{}│", " ".repeat(frame - 2))).fg(palette::OVERLAY1);
    for (index, id) in group.into_iter().enumerate() {
        let d = &mut items[id];
        if index > 0 {
            body.push(middle.clone());
        }
        d.top = top + body.len();
        d.left = prefix.width() + margin + (frame - d.width) / 2;
        body.resize(body.len() + d.height, middle.clone());
    }
    body.push(Line::from(format!("{pad}╰{rule}╯")).fg(palette::OVERLAY1));
    Some(body)
}
