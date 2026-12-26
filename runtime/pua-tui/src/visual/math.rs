use super::{Art, Diagram, Output, cell_size, palette, rich, unicode};
use latex_rust::{
    Color, Dim, MathFont, MathNode, MathStyle, SvgOptions, layout_with_em_size_pt, render_svg,
};
use ratatui::prelude::{Line, Span, Stylize};
use resvg::{tiny_skia, usvg};
use std::sync::LazyLock;
use unicode_width::UnicodeWidthStr;

pub(super) fn render(src: &str, display: bool, graphics: bool) -> Output {
    let Ok(ast) = latex_rust::parse(src) else {
        return Output::Source;
    };
    if graphics && let Some(png) = raster(&ast, display) {
        return png;
    }
    unicode::render(&ast, display).map_or(Output::Source, Output::Text)
}

const EM: f32 = 64.;
const ROW: f32 = 76.;
fn raster(ast: &MathNode, display: bool) -> Option<Output> {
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
    let scale = (4096. / size.width().max(size.height()))
        .min(if display {
            1.
        } else {
            (row - 4.) / size.height()
        })
        .min(1.);
    let w = size.width() * scale;
    let h = size.height() * scale;
    let cols = ((w + 6.) / col).ceil().max(2.);
    let rows = if display {
        ((h + 10.) / row).ceil()
    } else {
        1.
    };
    let mut pixels =
        tiny_skia::Pixmap::new((cols * col).round() as u32, (rows * row).round() as u32)?;
    let dx = (pixels.width() as f32 - w) / 2.;
    let dy = if display {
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
    pub(super) fn formula(&mut self, width: usize) -> rich::Lines {
        let inner = width.saturating_sub(4);
        match &self.art {
            Some(Art::Image(_, w, h)) if width >= 7 => {
                let (cw, ch) = cell_size();
                let natural = (*w as f32 * ch / (cw * EM * 0.88)).round() as usize;
                self.width = natural.clamp(1, inner);
                let rows = (self.width as f32 * cw * (*h as f32) / (*w as f32 * ch))
                    .round()
                    .max(1.) as usize;
                let frame = (self.width + 8).max(56).min(width);
                let margin = (width - frame) / 2;
                self.left += margin + (frame - self.width) / 2;
                let mut lines = vec![
                    Line::from(format!("{}╭{}╮", " ".repeat(margin), "─".repeat(frame - 2)))
                        .fg(palette::OVERLAY1),
                ];
                let middle =
                    Line::from(format!("{}│{}│", " ".repeat(margin), " ".repeat(frame - 2)))
                        .fg(palette::OVERLAY1);
                lines.resize(rows + 1, middle);
                lines.push(
                    Line::from(format!("{}╰{}╯", " ".repeat(margin), "─".repeat(frame - 2)))
                        .fg(palette::OVERLAY1),
                );
                lines
            }
            Some(Art::Text(lines)) => {
                let cols = lines.iter().map(Line::width).max().unwrap_or(0);
                if cols > width {
                    return rich::code_block(&self.src, "math", width);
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
            _ => rich::code_block(&self.src, "math", width),
        }
    }
}
