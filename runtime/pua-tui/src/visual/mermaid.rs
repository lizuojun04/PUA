use crate::{
    palette,
    rich::{self, Lines},
};
use mmdflux::{OutputFormat, RenderConfig, SvgThemeConfig, render_diagram};
use ratatui::prelude::*;
use resvg::{tiny_skia, usvg};
use std::sync::{Arc, LazyLock};

use super::Output;
pub(super) fn text(src: &str) -> Option<Lines> {
    let art = render_diagram(src, OutputFormat::Text, &RenderConfig::default()).ok()?;
    let mut lines = vec![];
    let mut edge = palette::SAPPHIRE;
    for s in rich::clean(&art).trim_end().lines() {
        if s.trim().is_empty() {
            if lines.last().is_some_and(|l: &Line| l.width() > 0) {
                lines.push(Line::default());
                edge = if edge == palette::SAPPHIRE {
                    palette::AQUA
                } else {
                    palette::SAPPHIRE
                };
            }
            continue;
        }
        let mut line = Line::default();
        let mut part = String::new();
        let mut color = Color::Reset;
        for ch in s.trim_end().chars() {
            let next = match ch {
                '─'..='╿' => edge,
                '►' | '▶' | '▲' | '▼' | '◄' | '◀' | '→' | '←' | '↑' | '↓' => {
                    palette::MINT
                }
                _ => Color::Reset,
            };
            if color != next && !part.is_empty() {
                line.push_span(std::mem::take(&mut part).fg(color));
            }
            part.push(ch);
            color = next;
        }
        line.push_span(part.fg(color));
        lines.push(line);
    }
    (!lines.is_empty()).then_some(lines)
}

pub(super) fn render(src: &str, graphics: bool) -> Output {
    let fonts = fonts();
    if graphics && let Some(output) = raster(src, &fonts) {
        return output;
    }
    if let Some(lines) = text(src) {
        return Output::Text(lines);
    }
    extended(src, graphics, &fonts).unwrap_or(Output::Source)
}
pub(super) fn fonts() -> impl usvg::FontResolver {
    static FONTS: LazyLock<Arc<usvg::fontdb::Database>> = LazyLock::new(|| {
        let mut db = usvg::fontdb::Database::new();
        db.load_system_fonts();
        let name = [
            "Noto Sans CJK SC",
            "Noto Sans",
            "DejaVu Sans",
            "Liberation Sans",
            "Arial",
        ]
        .into_iter()
        .find(|name| {
            db.faces()
                .any(|f| f.families.iter().any(|(n, _)| n == name))
        })
        .map(str::to_owned)
        .or_else(|| db.faces().next()?.families.first().map(|f| f.0.clone()));
        if let Some(name) = name {
            db.set_sans_serif_family(name);
        }
        Arc::new(db)
    });
    usvg::FontdbResolver::new(|| FONTS.clone())
}
fn extended(src: &str, graphics: bool, fonts: &dyn usvg::FontResolver) -> Option<Output> {
    let theme = r##"%%{init: {"theme":"dark","htmlLabels":false,"themeVariables":{"pie1":"#166498","pie2":"#11766f","pie3":"#7752a0","pie4":"#a45127","pie5":"#a33961"}}}%%"##;
    let source = if src.trim_start().starts_with("---") {
        src.to_owned()
    } else {
        format!("{theme}\n{src}")
    };
    let svg = oxmaid::render(&source).ok()?;
    let svg = svg.replacen("width=\"100%\"", "", 1);
    let doc = usvg::roxmltree::Document::parse(&svg).ok()?;
    let labels: Vec<_> = doc
        .descendants()
        .filter(|n| n.has_tag_name("text"))
        .map(|n| {
            n.descendants()
                .filter(|c| c.is_text())
                .filter_map(|c| c.text())
                .collect::<String>()
        })
        .filter(|t| !t.trim().is_empty())
        .collect();
    let image = raster_svg(&svg, labels.len(), fonts);
    if graphics && image.is_some() {
        return image;
    }
    let mut lines = match image {
        Some(Output::Png(bytes, ..)) => {
            super::picture::blocks(&image::load_from_memory(&bytes).ok()?)
        }
        _ => vec![],
    };
    if !labels.is_empty() {
        lines.extend(rich::wrap(
            Line::raw(rich::clean(&labels.join(" · ")).to_string()),
            56,
        ));
    }
    (!lines.is_empty()).then_some(Output::Text(lines))
}

fn complete(group: &usvg::Group, count: &mut usize) -> bool {
    group.children().iter().all(|node| match node {
        usvg::Node::Group(sub) => complete(sub, count),
        usvg::Node::Text(label) => {
            *count += 1;
            !label.layouted().is_empty()
                && label
                    .layouted()
                    .iter()
                    .flat_map(|s| &s.positioned_glyphs)
                    .all(|g| g.id.0 != 0)
        }
        _ => true,
    })
}

// Only style unmodified rectangular nodes. Keep custom shapes, fills and strokes intact.
fn style_nodes(svg: &str) -> Option<(String, usize)> {
    let doc = usvg::roxmltree::Document::parse(svg).ok()?;
    let labels = doc.descendants().filter(|n| n.has_tag_name("text")).count();
    let nodes: Vec<_> = doc
        .descendants()
        .filter(|n| {
            n.has_tag_name("rect")
                && n.parent().and_then(|p| p.attribute("class")) == Some("node default")
                && n.attribute("fill") == Some("#112533")
                && n.attribute("stroke") == Some("#52bdff")
                && !["rx", "ry", "style"].iter().any(|&a| n.has_attribute(a))
        })
        .collect();
    let mut rows: Vec<_> = nodes
        .iter()
        .filter_map(|n| n.attribute("y")?.parse::<f32>().ok())
        .collect();
    rows.sort_by(f32::total_cmp);
    rows.dedup();
    let mut out = String::with_capacity(svg.len());
    let mut start = 0;
    for node in nodes {
        let offset = node.range().start + "<rect".len();
        out.push_str(&svg[start..offset]);
        out.push_str(r#" rx="6" ry="6""#);
        let y: f32 = node.attribute("y")?.parse().ok()?;
        if rows.binary_search_by(|v| v.total_cmp(&y)).ok()? % 2 == 1 {
            out.push_str(r##" style="fill:#0d292b;stroke:#24dcd4""##);
        }
        start = offset;
    }
    out.push_str(&svg[start..]);
    Some((out, labels))
}

fn raster(src: &str, fonts: &dyn usvg::FontResolver) -> Option<Output> {
    let config = RenderConfig {
        svg_theme: Some(SvgThemeConfig {
            name: Some("dark".into()),
            bg: Some("#0a1016".into()),
            fg: Some("#f5f9fc".into()),
            surface: Some("#112533".into()),
            border: Some("#52bdff".into()),
            line: Some("#24dcd4".into()),
            accent: Some("#37ddb1".into()),
            ..Default::default()
        }),
        ..Default::default()
    };
    let svg = render_diagram(src, OutputFormat::Svg, &config).ok()?;
    let (svg, labels) = style_nodes(&svg)?;
    raster_svg(&svg, labels, fonts)
}
pub(super) fn raster_svg(
    svg: &str,
    labels: usize,
    fonts: &dyn usvg::FontResolver,
) -> Option<Output> {
    let opts = usvg::Options {
        style_sheet: Some("text { font-family: sans-serif; }".into()),
        ..Default::default()
    };
    // Diagrams are agent output. Never resolve local files or embedded images.
    let resolvers = usvg::Resolvers {
        font: fonts,
        image_href: usvg::ImageHrefResolver {
            resolve_data: Box::new(|_, _, _, _| None),
            resolve_string: Box::new(|_, _, _| None),
        },
    };
    let tree = usvg::Tree::from_str(svg, &opts, &resolvers).ok()?;
    let mut count = 0;
    if !complete(tree.root(), &mut count) || count < labels {
        return None;
    }
    let size = tree.size();
    // Keep enough pixels for zoom while bounding the live RGBA surface.
    let scale = 3.0_f32.min(4096. / size.width().max(size.height()));
    let mut pixels = tiny_skia::Pixmap::new(
        (size.width() * scale).ceil() as u32,
        (size.height() * scale).ceil() as u32,
    )?;
    resvg::render(
        &tree,
        tiny_skia::Transform::from_scale(scale, scale),
        &mut pixels.as_mut(),
    );
    Some(Output::Png(
        pixels.encode_png().ok()?,
        pixels.width(),
        pixels.height(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn diagram_theme_respects_custom_shapes_and_colors() {
        let (svg, _) = style_nodes(
            r##"<svg><g class="node default">
        <rect y="10" fill="#112533" stroke="#52bdff"/>
        <rect y="20" fill="#112533" stroke="#52bdff"/>
        <rect y="30" fill="#ff0000" stroke="#52bdff"/>
        <rect y="40" rx="3" fill="#112533" stroke="#52bdff"/>
        </g></svg>"##,
        )
        .unwrap();
        let doc = usvg::roxmltree::Document::parse(&svg).unwrap();
        let nodes: Vec<_> = doc
            .descendants()
            .filter(|n| n.has_tag_name("rect"))
            .collect();
        assert_eq!(nodes[0].attribute("rx"), Some("6"));
        assert!(nodes[1].attribute("style").unwrap().contains("#24dcd4"));
        assert!(!nodes[2].has_attribute("style"));
        assert_eq!(nodes[3].attribute("rx"), Some("3"));
    }

    #[test]
    fn never_emit_empty_boxes_when_no_font_can_draw_the_label() {
        let fonts = usvg::FontdbResolver::new(|| Arc::new(usvg::fontdb::Database::new()));
        let source = "flowchart LR\nA[浏览器] --> B[Gateway]";
        assert!(raster(source, &fonts).is_none());
        assert!(
            text(source)
                .unwrap()
                .iter()
                .any(|l| l.to_string().contains("浏览器"))
        );
    }
}

#[test]
fn extended_charts_rasterize_or_keep_text_without_fonts() {
    let resolver = fonts();
    for (name, src) in [
        ("pie", "pie title Status\n \"Good\" : 70\n \"Bad\" : 30"),
        ("mindmap", "mindmap\n  root((PUA))\n    Agent\n    GUI"),
        ("xy", "xychart-beta\n x-axis [Jan, Feb, Mar]\n bar [1,2,3]"),
        (
            "gantt",
            "gantt\n dateFormat YYYY-MM-DD\n section Demo\n Test :a1, 2025-01-01, 2d",
        ),
        ("er", "erDiagram\n CUSTOMER ||--o{ ORDER : places"),
        ("git", "gitGraph\n commit\n branch dev\n commit"),
        ("timeline", "timeline\n  2024 : Hello\n  2025 : World"),
        ("sankey", "sankey-beta\n\nA,B,12\nB,C,10"),
    ] {
        let art = extended(src, true, &resolver).unwrap_or_else(|| panic!("{name}"));
        if std::env::var_os("PUA_TEST_SYSTEM_FONTS").is_some() {
            assert!(matches!(art, Output::Png(..)), "{name}");
        }
        assert!(
            matches!(extended(src, false, &resolver), Some(Output::Text(..))),
            "{name}"
        );
    }
}
