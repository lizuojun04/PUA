use super::{Graphic, Kind, Lines, Placement, palette};
use ratatui::{prelude::*, widgets::Paragraph};

pub(super) struct Page {
    lines: Lines,
    width: usize,
}

impl Page {
    pub(super) fn new(lines: Lines) -> Self {
        let width = lines.iter().map(Line::width).max().unwrap_or(0);
        Self { lines, width }
    }

    fn paint(&self, f: &mut Frame, area: Rect, scroll: &mut (u16, u16)) {
        let w = self.width.min(u16::MAX as usize) as u16;
        let h = self.lines.len().min(u16::MAX as usize) as u16;
        scroll.0 = scroll.0.min(h.saturating_sub(area.height));
        scroll.1 = scroll.1.min(w.saturating_sub(area.width));
        let area = area.inner(Margin::new(
            area.width.saturating_sub(w) / 2,
            area.height.saturating_sub(h) / 2,
        ));
        let visible = self.lines.iter().skip(scroll.0.into());
        for (row, line) in area.rows().zip(visible) {
            if scroll.1 == 0 {
                f.render_widget(line, row);
            } else {
                f.render_widget(Paragraph::new(line.clone()).scroll((0, scroll.1)), row);
            }
        }
    }
}

impl Graphic {
    pub(super) fn graphic(&self) -> bool {
        !self.show_source && self.image.is_some()
    }
    pub(super) fn draw(
        &mut self,
        f: &mut Frame,
        placements: &mut Vec<Placement>,
        notice: &str,
        cell: pt_render::CellSize,
        (index, count): (usize, usize),
    ) {
        let r = f.area();
        let page = if count > 1 {
            format!(" {}/{}", index + 1, count)
        } else {
            String::new()
        };
        let title = match self.kind {
            Kind::Picture => "Image",
            Kind::Mermaid => "Mermaid",
            Kind::Svg => "SVG",
            Kind::Table => unreachable!(),
            Kind::Inline | Kind::Display => "Formula",
        };
        let mut label = Line::from(format!("{title}{page}").fg(palette::AQUA).bold());
        let mut hints = String::from(if self.kind == Kind::Picture {
            ""
        } else if self.show_source {
            "s preview  "
        } else {
            "s source  "
        });
        hints.push_str(match self.kind {
            Kind::Picture => "y original  c path  Y frame  ",
            _ => "y/Y PNG  c source  ",
        });
        if count > 1 {
            hints.push_str("p/n switch  ")
        }
        if !self.show_source
            && let Some(image) = &mut self.image
        {
            let size = image.canvas(f, r, placements, cell);
            label.push_span(format!(" · {size}").fg(palette::SAPPHIRE));
            hints.push_str("+/- zoom  0 fit  1 actual  ");
        } else {
            let area = Rect::new(0, 0, r.width, r.height - 1);
            if self.show_source {
                let page = self.source_page.get_or_insert_with(|| {
                    let source = self.block_source.as_ref().unwrap_or(&self.source);
                    Page::new(
                        source
                            .lines()
                            .map(|line| {
                                Line::from(if self.block_source.is_some() {
                                    line.replace('\t', "    ")
                                } else {
                                    line.to_owned()
                                })
                            })
                            .collect(),
                    )
                });
                page.paint(f, area, &mut self.scroll);
            } else if let Some(page) = &self.text {
                page.paint(f, area, &mut self.scroll);
            } else {
                let mut line = area;
                line.y += line.height / 2;
                line.height = 1;
                f.render_widget(
                    Line::from("Loading…".fg(palette::SUBTEXT0)).centered(),
                    line,
                );
            }
        }
        hints.push_str("hjkl pan  q/m back");
        let width = usize::from(r.width);
        if label.width() + 3 + hints.len() > width {
            hints = hints.replace("0 fit  1 actual  ", "");
        }
        if label.width() + 3 + hints.len() > width {
            label = Line::from(format!("{title}{page}").fg(palette::AQUA).bold());
        }
        if label.width() + hints.len() + 3 > width {
            hints = if self.kind == Kind::Picture {
                String::new()
            } else {
                "s  ".into()
            };
            hints.push_str("y/c/Y  ");
            if count > 1 {
                hints.push_str("p/n  ");
            }
            if self.graphic() {
                hints.push_str("+/-  ");
            }
            hints.push_str("hjkl  q/m");
        }
        if label.width() + 3 + hints.len() > width {
            label = Line::from(page.trim().to_owned().fg(palette::AQUA).bold());
        }
        if label.width() + 3 + hints.len() > width {
            hints = if count > 1 {
                "p/n  q/m".into()
            } else {
                "q/m".into()
            };
        }
        if label.width() > 0 {
            label.push_span("   ");
        }
        label.spans.extend(palette::hint_spans(&hints));
        if !notice.is_empty() {
            label = Line::from(notice.fg(palette::AQUA));
        }
        f.render_widget(label, Rect::new(0, r.height - 1, r.width, 1));
    }
}
