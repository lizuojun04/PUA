use super::palette;
use htmd::{
    HtmlToMarkdown,
    element_handler::{Element, Handlers},
};
use pulldown_cmark::{BlockQuoteKind, Event, HeadingLevel, Options, Parser, Tag, TagEnd};
use ratatui::prelude::*;
use std::borrow::Cow;

pub(super) fn strong(style: Style) -> Style {
    if style.fg.is_some() {
        style.bold()
    } else {
        style.bold().fg(palette::STRONG)
    }
}

pub(super) fn heading(level: HeadingLevel) -> Style {
    use HeadingLevel::*;
    let strong = Style::new().bold();
    match level {
        H1 => strong.fg(palette::H1).underlined(),
        H2 => strong.fg(palette::H2),
        H3 => strong.fg(palette::H3),
        H4 => strong.fg(palette::H4),
        H5 => strong.fg(palette::H5),
        H6 => strong.fg(palette::H6).italic(),
    }
}
pub(super) fn alert(k: BlockQuoteKind) -> (&'static str, Color) {
    use BlockQuoteKind::*;
    match k {
        Note => ("Note", palette::SAPPHIRE),
        Tip => ("Tip", palette::MINT),
        Important => ("Important", Color::from_u32(0xc8a8ff)),
        Warning => ("Warning", palette::PEACH),
        Caution => ("Caution", palette::CORAL),
    }
}

fn html(src: &str) -> String {
    HtmlToMarkdown::builder()
        .skip_tags(vec!["script", "style", "iframe", "object", "embed", "head"])
        .add_handler(
            vec![
                "summary", "mark", "u", "kbd", "sub", "sup", "ins", "del", "s", "b", "strong", "i",
                "em",
            ],
            |h: &dyn Handlers, e: &Element| {
                let inner = h.walk_children_content(e.node, e.context);
                let tag = e.tag;
                Some(
                    if tag == "summary" {
                        format!("**{inner}**\n\n")
                    } else {
                        format!("<{tag}>{inner}</{tag}>")
                    }
                    .into(),
                )
            },
        )
        .build()
        .convert(src)
        .unwrap_or_else(|_| src.to_string())
}

// Use Markdown token boundaries to leave literal code, math and escaped markers alone.
pub(super) fn prepare(s: &str, options: Options) -> Cow<'_, str> {
    if !s.contains('<') && !s.contains("==") {
        return Cow::Borrowed(s);
    }
    let mut edits = vec![];
    let mut mark = None;
    let mut anchor = None;
    let mut code = false;
    let mut hidden = None;
    let mut until = 0;
    for (event, r) in Parser::new_ext(s, options).into_offset_iter() {
        if r.start < until {
            continue;
        }
        if let Some((start, tag)) = hidden {
            if let Event::InlineHtml(t) = event
                && t.eq_ignore_ascii_case(tag)
            {
                edits.push((start..r.end, String::new()));
                hidden = None;
            }
            continue;
        }
        match event {
            Event::Start(Tag::CodeBlock(_)) => code = true,
            Event::End(TagEnd::CodeBlock) => code = false,
            Event::Start(Tag::HtmlBlock) => {
                let content = html(&s[r.clone()]);
                until = r.end;
                edits.push((r, format!("{content}\n\n")));
            }
            Event::InlineHtml(t) => {
                let tag = t.to_ascii_lowercase();
                let name = tag
                    .trim_start_matches('<')
                    .trim_end_matches('>')
                    .split_whitespace()
                    .next();
                if anchor.is_none()
                    && let Some(close) = match name {
                        Some("script") => Some("</script>"),
                        Some("style") => Some("</style>"),
                        Some("iframe") => Some("</iframe>"),
                        _ => None,
                    }
                {
                    hidden = Some((r.start, close));
                    continue;
                }
                if tag.starts_with("<a ") && anchor.is_none() {
                    anchor = Some(r.start)
                }
                if tag == "</a>"
                    && let Some(start) = anchor.take()
                {
                    edits.push((start..r.end, html(&s[start..r.end])));
                } else if tag.starts_with("<img ") && anchor.is_none() {
                    edits.push((r, html(&t)));
                }
            }
            Event::Text(t) if !code && anchor.is_none() && t.as_ref() == &s[r.clone()] => {
                for (off, _) in t.match_indices("==") {
                    let i = r.start + off;
                    if s[..i].ends_with(['=', '\\']) || s[i + 2..].starts_with('=') {
                        continue;
                    }
                    if let Some(start) = mark.take()
                        && !s[..i].ends_with(char::is_whitespace)
                    {
                        edits.push((start..start + 2, "<mark>".into()));
                        edits.push((i..i + 2, "</mark>".into()));
                        continue;
                    }
                    if !s[i + 2..].starts_with(char::is_whitespace) {
                        mark = Some(i)
                    }
                }
            }
            Event::End(
                TagEnd::Paragraph | TagEnd::TableCell | TagEnd::Heading(_) | TagEnd::Item,
            ) => {
                mark = None;
                anchor = None
            }
            _ => {}
        }
    }
    if let Some((start, _)) = hidden {
        edits.push((start..s.len(), String::new()));
    }
    if edits.is_empty() {
        return Cow::Borrowed(s);
    }
    edits.sort_by_key(|(r, _)| r.start);
    let mut out = String::new();
    let mut start = 0;
    for (r, t) in edits {
        if r.start < start {
            continue;
        }
        out.push_str(&s[start..r.start]);
        out.push_str(&t);
        start = r.end;
    }
    out.push_str(&s[start..]);
    Cow::Owned(out)
}

pub(super) fn inline(
    t: &str,
    style: &mut Style,
    styles: &mut Vec<Style>,
    line: &mut Line<'static>,
) {
    let name = t
        .trim_start_matches(['<', '/'])
        .trim_end_matches('>')
        .split_whitespace()
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    let styled = match name.as_str() {
        "mark" => style
            .fg(Color::from_u32(0xffdf88))
            .bg(Color::from_u32(0x493819))
            .bold(),
        "b" | "strong" => strong(*style),
        "i" | "em" | "cite" => style.italic(),
        "del" | "s" | "strike" => style.crossed_out(),
        "u" | "ins" => style.underlined(),
        "kbd" | "code" | "samp" => style.fg(palette::INLINE_CODE),
        "sup" | "sub" => {
            line.push_span(if t.starts_with("</") {
                ")"
            } else if name == "sup" {
                "^("
            } else {
                "_("
            });
            return;
        }
        "span" | "small" | "abbr" | "div" => *style,
        _ if t.starts_with("<!--") => return,
        _ => {
            line.push_span(Span::styled(t.to_string(), *style));
            return;
        }
    };
    if t.starts_with("</") {
        *style = styles.pop().unwrap_or_default()
    } else if !t.ends_with("/>") {
        styles.push(*style);
        *style = styled
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rich::markdown;
    #[test]
    fn distinct_inline_styles_and_headers() {
        let lines = markdown(
            "# A\n## B\n### C\n#### D\n##### E\n###### F\n\n*i* ~~d~~ ==hi== **b** `==raw==`",
            100,
            "",
        );
        let spans: Vec<_> = lines.iter().flat_map(|l| &l.spans).collect();
        let style = |t: &str| {
            spans
                .iter()
                .find(|s| s.content == t)
                .unwrap_or_else(|| panic!("{t} in {spans:?}"))
                .style
        };
        let mut seen = vec![];
        for (i, s) in ["A", "B", "C", "D", "E", "F"].into_iter().enumerate() {
            let prefix = format!("{} ", "#".repeat(i + 1));
            assert_eq!(lines[i * 2].to_string(), format!("{prefix}{s}"));
            assert_eq!(style(&prefix), Style::new().fg(palette::OVERLAY1));
            assert!(!seen.contains(&style(s)));
            seen.push(style(s));
        }
        assert!(style("i").add_modifier.contains(Modifier::ITALIC));
        assert!(style("d").add_modifier.contains(Modifier::CROSSED_OUT));
        assert!(style("b").add_modifier.contains(Modifier::BOLD));
        assert!(style("hi").bg.is_some());
        assert!(style("==raw==").bg.is_none());
    }
    #[test]
    fn alerts_html_links_and_footnotes() {
        let lines = markdown(
            "> [!WARNING]\n> Check **input**\n\n<div><b>Title</b><br>More</div>\n\nRead [site](https://example.org/a?q=1)[^1]\n\n[^1]: Detail",
            100,
            "",
        );
        let text = lines
            .iter()
            .map(Line::to_string)
            .collect::<Vec<_>>()
            .join("\n");
        assert!(
            text.contains("▋ Warning")
                && text.contains("Title\nMore")
                && text.contains("[1] Detail"),
            "{text}"
        );
        let link = lines
            .iter()
            .find(|l| l.to_string().contains("site"))
            .unwrap();
        assert_eq!(
            link.spans
                .iter()
                .find(|s| s.content.contains("https://"))
                .unwrap()
                .style
                .fg,
            Some(palette::SUBTEXT0)
        );
    }
    #[test]
    fn alert_bars_keep_their_color_across_wrapped_titles_and_bodies() {
        for kind in [
            BlockQuoteKind::Note,
            BlockQuoteKind::Tip,
            BlockQuoteKind::Important,
            BlockQuoteKind::Warning,
            BlockQuoteKind::Caution,
        ] {
            let (name, color) = alert(kind);
            let source = format!("> [!{}]\n> 一段需要换行的内容", name.to_uppercase());
            let lines = markdown(&source, 9, "");
            assert!(lines.len() > 2);
            for line in lines {
                assert!(line.width() <= 9);
                assert_eq!(line.spans[0].content, "▋ ");
                assert_eq!(line.spans[0].style.fg, Some(color));
            }
        }
    }
    #[test]
    fn alignment_uses_cell_width() {
        let lines = markdown("|abcde|abcde|abcde|\n|:---|:---:|---:|\n|A|B|中|", 35, "");
        let row = lines.last().unwrap().to_string();
        let cols: Vec<_> = row.split('│').collect();
        assert!(
            cols[0].starts_with('A')
                && cols[1].trim_start().len() == cols[1].trim_end().len()
                && cols[2].ends_with('中'),
            "{row:?}"
        );
    }
}
