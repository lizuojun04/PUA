use crate::palette;
use base64::{Engine, engine::general_purpose::STANDARD};
use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};
use ratatui::{prelude::*, style::Stylize};
use serde::Deserialize;
mod emphasis;
mod fences;
use fences::Fence;
pub(crate) use fences::configure_plugins;
mod lists;
mod markup;
mod math;
use crate::visual::{Kind, Layout as VisualLayout, placeholder};
mod reference;
mod snippets;
pub(crate) use snippets::{Snippet, code_block};
mod table;
pub(crate) use table::tsv;
mod template;
mod thinking;
mod todo;
mod tool_layout;
mod tool_tree;
use std::sync::LazyLock;
use syntect::{
    easy::HighlightLines,
    highlighting::{StyleModifier, Theme, ThemeItem},
    parsing::SyntaxSet,
};
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;

pub type Lines = Vec<Line<'static>>;
const USER_RULE: Color = palette::SAPPHIRE;
#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Row {
    pub kind: String,
    #[serde(rename = "detailRef")]
    pub detail_ref: Option<String>,
    #[serde(skip)]
    pub detail_requested: bool,
    #[serde(skip)]
    pub snippets: Vec<Snippet>,
    #[serde(skip)]
    pub diagrams: Vec<crate::visual::Diagram>,
    pub text: String,
    items: Vec<todo::Item>,
    #[serde(rename = "imageMarks")]
    pub image_marks: Vec<(usize, u64)>,
    #[serde(rename = "imageRefs")]
    pub image_refs: Vec<String>,
    #[serde(rename = "imageLabel")]
    image_label: Option<String>,
    #[serde(skip)]
    missing: Vec<usize>,
    pub source: String,
    pub body: Option<String>,
    pub progress: Option<String>,
    tables: Vec<Vec<Vec<String>>>,
    pub name: String,
    pub shell: bool,
    pub summary: Vec<String>,
    pub done: bool,
    pub failed: bool,
    since: Option<u64>,
    duration: Option<u64>,
    #[serde(skip)]
    thinking_layout: Option<Box<thinking::Layout>>,
    #[serde(skip)]
    cache: Option<(usize, bool, Lines)>,
    #[serde(skip)]
    tool_layout: Option<Box<tool_layout::ToolLayout>>,
}
pub fn text_tables(groups: &[Vec<Vec<String>>], width: usize) -> Lines {
    let groups: Vec<Vec<Lines>> = groups
        .iter()
        .map(|group| {
            group
                .iter()
                .map(|row| {
                    row.iter()
                        .map(|cell| Line::from(clean(cell).replace('\n', "⏎")))
                        .collect()
                })
                .collect()
        })
        .collect();
    table::tables(&groups, width, &[], &mut VisualLayout::new(None))
}

pub fn clean(s: &str) -> String {
    clean_markdown(s).replace('\t', "    ")
}

pub(crate) fn clean_markdown(s: &str) -> String {
    s.chars()
        .filter(|c| matches!(c, '\t' | '\n') || !c.is_control())
        .collect()
}

pub fn wrap(line: Line<'static>, width: usize) -> Lines {
    wrap_indented(line, width, 0)
}

pub(crate) fn wrap_indented(line: Line<'static>, width: usize, indent: usize) -> Lines {
    if line.width() <= width {
        return vec![line];
    }
    let mut lines = vec![];
    let mut current = Line::default().style(line.style);
    let mut x = 0;
    for span in line.spans {
        if placeholder(&span) {
            if x + span.width() > width && x > indent {
                lines.push(current);
                current = Line::default().style(line.style);
                x = indent;
                if indent > 0 {
                    current.push_span(" ".repeat(indent));
                }
            }
            let mut mark = span;
            let n = mark.width().min(width.saturating_sub(x));
            if n < mark.width() {
                let len = n.max(mark.content.trim_end().len());
                mark.content.to_mut().truncate(len);
            }
            x += mark.width();
            current.push_span(mark);
            continue;
        }
        let mut text = String::new();
        for g in span.content.graphemes(true) {
            let size = g.width();
            if x + size > width && x > 0 {
                if !text.is_empty() {
                    current.push_span(Span::styled(std::mem::take(&mut text), span.style));
                }
                lines.push(current);
                current = Line::default().style(line.style);
                x = indent;
                if indent > 0 {
                    current.push_span(" ".repeat(indent));
                }
            }
            text.push_str(g);
            x += size;
        }
        if !text.is_empty() {
            current.push_span(Span::styled(text, span.style));
        }
    }
    lines.push(current);
    lines
}

static SYNTAX: LazyLock<SyntaxSet> = LazyLock::new(SyntaxSet::load_defaults_newlines);
static THEME: LazyLock<Theme> = LazyLock::new(|| {
    let mut theme = Theme::default();
    theme.settings.foreground = Some(syntect::highlighting::Color {
        r: 245,
        g: 249,
        b: 252,
        a: 255,
    });
    for (scope, (r, g, b)) in [
        ("source, text", (245, 249, 252)),
        ("comment", (96, 133, 156)),
        ("string", (55, 221, 177)),
        ("keyword, storage", (82, 189, 255)),
        ("constant, variable.parameter", (255, 148, 82)),
        (
            "entity.name.function, support.function, variable.function",
            (0, 229, 255),
        ),
        (
            "entity.name.type, support.class, support.type",
            (36, 220, 212),
        ),
        ("keyword.operator", (0, 229, 255)),
        (
            "variable.other.shell, variable.other.readwrite.shell",
            (36, 220, 212),
        ),
        ("punctuation.definition.string.shell", (55, 221, 177)),
    ] {
        theme.scopes.push(ThemeItem {
            scope: scope.parse().unwrap(),
            style: StyleModifier {
                foreground: Some(syntect::highlighting::Color { r, g, b, a: 255 }),
                ..Default::default()
            },
        });
    }
    theme
});
fn code(src: &str, lang: &str) -> Lines {
    let syntax = SYNTAX
        .find_syntax_by_token(lang)
        .or_else(|| SYNTAX.find_syntax_by_extension(lang))
        .unwrap_or_else(|| SYNTAX.find_syntax_plain_text());
    let mut highlighter = HighlightLines::new(syntax, &THEME);
    src.split_inclusive('\n')
        .map(|raw| {
            let s = raw.trim_end_matches('\n');
            if lang == "diff" {
                let color = match s.chars().next() {
                    Some('+') => Color::Green,
                    Some('-') => Color::Red,
                    Some('@') => Color::Cyan,
                    _ => Color::Reset,
                };
                return Line::from(s.to_owned()).fg(color);
            }
            let spans = highlighter
                .highlight_line(raw, &SYNTAX)
                .unwrap_or_default()
                .into_iter()
                .map(|(style, t)| {
                    let c = style.foreground;
                    Span::styled(
                        t.trim_end_matches('\n').to_owned(),
                        Color::Rgb(c.r, c.g, c.b),
                    )
                })
                .collect::<Vec<_>>();
            if spans.is_empty() {
                Line::from(s.to_owned())
            } else {
                Line::from(spans)
            }
        })
        .collect()
}
pub(crate) fn framed_block(
    mut body: Lines,
    label: &str,
    hint: &str,
    width: usize,
    border: Color,
    title: Color,
) -> Lines {
    if width < 7 {
        return body;
    }
    let hint = if width >= 6 + label.width() + hint.width() {
        hint
    } else {
        ""
    };
    let label = crate::sessions::clip(label.to_owned(), (width - 6 - hint.width()) as u16, false);
    let inner = width - 4;
    let rule = "─".repeat(inner - label.width() - hint.width() - 1);
    let mut lines = vec![
        Line::from(vec![
            "╭─ ".into(),
            label.fg(title),
            format!("{hint} {rule}╮").into(),
        ])
        .fg(border),
    ];
    if body.is_empty() {
        body.push(Line::default());
    }
    for mut row in body.into_iter().flat_map(|l| wrap(l, inner)) {
        let pad = " ".repeat(inner - row.width());
        row.spans.insert(0, "│ ".fg(border));
        row.push_span(format!("{pad} │").fg(border));
        lines.push(row);
    }
    lines.push(Line::from(format!("╰{}╯", "─".repeat(inner + 2))).fg(border));
    lines
}
fn gap(out: &mut Lines) {
    if out.last().is_some_and(|line| line.width() > 0) {
        out.push(Line::default());
    }
}

fn push_block(out: &mut Lines, block: impl IntoIterator<Item = Line<'static>>) {
    gap(out);
    out.extend(block);
    gap(out);
}

pub fn markdown(s: &str, width: usize, cwd: &str) -> Lines {
    markdown_body(s, width, cwd, None, &mut vec![])
}

fn markdown_body(
    s: &str,
    width: usize,
    cwd: &str,
    mut diagrams: Option<&mut Vec<crate::visual::Diagram>>,
    snippets: &mut Vec<Snippet>,
) -> Lines {
    let options = Options::ENABLE_TABLES
        | Options::ENABLE_STRIKETHROUGH
        | Options::ENABLE_TASKLISTS
        | Options::ENABLE_GFM
        | Options::ENABLE_FOOTNOTES
        | Options::ENABLE_MATH;
    let prepared = markup::prepare(s, options);
    let s = prepared.as_ref();
    let prose = options - Options::ENABLE_TABLES;
    let protected = math::protect_dollars(s, prose);
    let normalized = math::brackets(&protected, prose);
    let protected = math::protect_pipes(&normalized, options);
    let s = protected.as_ref();
    let source = emphasis::prepare(s, options);
    let registry = fences::registry();
    let mut events = Parser::new_ext(&source, options)
        .into_offset_iter()
        .map(|(event, range)| {
            if let Event::Start(Tag::CodeBlock(block)) = &event {
                let renderer = registry.resolve(block, &source[range]);
                return (event, Some(renderer));
            }
            if matches!(source, std::borrow::Cow::Owned(_))
                && let Event::Text(ref text) = event
                && text.as_ref() == &source[range.clone()]
                && source[range.clone()] != s[range.clone()]
            {
                return (Event::Text(s[range].into()), None);
            }
            (event, None)
        });
    let mut layout = VisualLayout::new(diagrams.as_deref_mut());
    snippets.clear();
    let lines = blocks(&mut events, width, cwd, &mut layout, snippets);
    let mut lines = layout.finish(lines, width);
    if !snippets.is_empty() {
        snippets::locate(&mut lines, snippets);
    }
    if let Some(diagrams) = diagrams {
        let count = snippets.len();
        snippets.extend(diagrams.iter().filter_map(crate::visual::Diagram::snippet));
        if snippets.len() != count {
            snippets.sort_by_key(|s| s.lines.start);
        }
    }
    lines
}

fn blocks<'a>(
    events: &mut impl Iterator<Item = (Event<'a>, Option<Fence>)>,
    width: usize,
    cwd: &str,
    layout: &mut VisualLayout<'_>,
    snippets: &mut Vec<Snippet>,
) -> Lines {
    let mut out = vec![];
    let mut line = Line::default();
    let mut style = Style::default();
    let mut styles = vec![];
    let mut links = Vec::new();
    let mut lists = lists::Lists::default();
    let mut fence = None;
    let mut body = String::new();
    let mut rows: Vec<Lines> = vec![];
    let mut alignment = vec![];
    let mut pictures = vec![];
    while let Some((e, renderer)) = events.next() {
        let e = match e {
            Event::Text(t) if fence.is_none() && t.contains('\t') => {
                Event::Text(t.replace('\t', "    ").into())
            }
            Event::Code(t) if t.contains('\t') => Event::Code(t.replace('\t', "    ").into()),
            other => other,
        };
        if let Some((_, linked)) = pictures.last_mut()
            && matches!(&e, Event::Text(t) | Event::Code(t) if t.contains(char::is_alphanumeric))
        {
            *linked = false;
        }
        if !pictures.is_empty()
            && matches!(
                e,
                Event::End(
                    TagEnd::Paragraph
                        | TagEnd::Item
                        | TagEnd::Heading(_)
                        | TagEnd::BlockQuote(_)
                        | TagEnd::FootnoteDefinition
                ) | Event::Start(
                    Tag::List(_)
                        | Tag::BlockQuote(_)
                        | Tag::CodeBlock(_)
                        | Tag::Heading { .. }
                        | Tag::Table(_)
                ) | Event::DisplayMath(_)
                    | Event::Rule
            )
        {
            lists.flush(&mut out, &mut line, width);
            for picture in layout.pictures(&mut pictures) {
                push_block(&mut out, [picture]);
            }
        }
        match e {
            Event::Start(Tag::TableHead | Tag::TableRow) => rows.push(vec![]),
            Event::Start(Tag::Table(a)) => {
                alignment = a;
                lists.flush(&mut out, &mut line, width)
            }
            Event::End(TagEnd::TableCell) => {
                rows.last_mut().unwrap().push(std::mem::take(&mut line))
            }
            Event::End(TagEnd::Table) => {
                lists.flush(&mut out, &mut line, width);
                let table = table::tables(&[std::mem::take(&mut rows)], width, &alignment, layout);
                push_block(&mut out, table);
            }
            Event::Start(Tag::Heading { level, .. }) => {
                lists.flush(&mut out, &mut line, width);
                line.push_span(format!("{} ", "#".repeat(level as usize)).fg(palette::OVERLAY1));
                style = markup::heading(level);
            }
            Event::End(TagEnd::Heading(_)) => {
                lists.flush(&mut out, &mut line, width);
                gap(&mut out);
                style = Style::default();
            }
            Event::Start(tag @ (Tag::Strong | Tag::Emphasis | Tag::Strikethrough)) => {
                styles.push(style);
                style = match tag {
                    Tag::Emphasis => style.italic(),
                    Tag::Strikethrough => style.crossed_out(),
                    _ => markup::strong(style),
                };
            }
            Event::End(TagEnd::Strong | TagEnd::Emphasis | TagEnd::Strikethrough) => {
                style = styles.pop().unwrap_or_default()
            }
            Event::Start(Tag::Image { dest_url, .. }) => {
                let mut alt = String::new();
                for (e, _) in events.by_ref() {
                    match e {
                        Event::End(TagEnd::Image) => break,
                        Event::Text(t) | Event::Code(t) => alt.push_str(&t),
                        _ => {}
                    }
                }
                if !rows.is_empty() && layout.interactive() {
                    let image = layout.add_cell(dest_url.to_string(), Kind::Picture);
                    table::block(&mut line, image);
                    continue;
                }
                if !alt.is_empty() || !layout.interactive() || !links.is_empty() {
                    if alt.is_empty() {
                        alt = "Image".into()
                    }
                    line.push_span(Span::styled(alt, style.fg(palette::PICTURE)));
                }
                if layout.interactive() {
                    pictures.push((dest_url.to_string(), false));
                    if pictures.len() == 1 && links.is_empty() {
                        lists.flush(&mut out, &mut line, width);
                        for picture in layout.pictures(&mut pictures) {
                            push_block(&mut out, [picture]);
                        }
                    }
                }
            }
            Event::Start(Tag::Link { dest_url, .. }) => {
                styles.push(style);
                let picture = reference::picture(&dest_url);
                let color = if picture {
                    palette::PICTURE
                } else {
                    palette::WEB_LINK
                };
                style = style.fg(color).underlined();
                links.push((line.spans.len(), dest_url, picture, pictures.len()));
            }
            Event::End(TagEnd::Link) => {
                let (start, dest, picture, before) = links.pop().unwrap();
                if line.spans[start.min(line.spans.len())..]
                    .iter()
                    .any(placeholder)
                {
                    line.push_span(Span::styled(dest.to_string(), style));
                } else {
                    reference::finish(&mut line, start, &dest, cwd, picture);
                    if layout.interactive() && pictures.len() == before && picture {
                        if rows.is_empty() {
                            pictures.push((dest.to_string(), true));
                        } else {
                            table::block(
                                &mut line,
                                layout.add_cell(dest.to_string(), Kind::Picture),
                            );
                        }
                    }
                }
                style = styles.pop().unwrap_or_default();
            }
            Event::Start(Tag::List(n)) => {
                lists.flush(&mut out, &mut line, width);
                lists.start(n);
            }
            Event::End(TagEnd::List(_)) => {
                lists.end(&mut out);
                if lists.empty() {
                    gap(&mut out);
                }
            }
            Event::Start(Tag::Item) => {
                lists.flush(&mut out, &mut line, width);
                lists.item(&mut out, &mut line, width);
            }
            Event::Start(Tag::FootnoteDefinition(name)) => {
                lists.flush(&mut out, &mut line, width);
                gap(&mut out);
                line.push_span(format!("[{name}] ").fg(palette::SKY).bold());
            }
            Event::End(TagEnd::FootnoteDefinition) => lists.flush(&mut out, &mut line, width),
            Event::FootnoteReference(name) => line.push_span(format!("[{name}]").fg(palette::SKY)),
            Event::Start(Tag::BlockQuote(alert)) => {
                lists.flush(&mut out, &mut line, width);
                let inner = width.saturating_sub(2).max(1);
                let mut quote = vec![];
                let rail = if let Some(kind) = alert {
                    let (name, color) = markup::alert(kind);
                    quote.extend(wrap(Line::from(name).fg(color).bold(), inner));
                    color
                } else {
                    palette::TEAL
                };
                quote.extend(blocks(events, inner, cwd, layout, snippets));
                if width > 2 {
                    for row in &mut quote {
                        row.spans.insert(0, "▋ ".fg(rail));
                    }
                }
                push_block(&mut out, quote);
            }
            Event::End(TagEnd::BlockQuote(_)) => break,
            Event::Start(Tag::CodeBlock(_)) => {
                lists.flush(&mut out, &mut line, width);
                fence = renderer;
            }
            Event::End(TagEnd::CodeBlock) => {
                let source = std::mem::take(&mut body);
                let block = fence
                    .take()
                    .unwrap()
                    .render(source, width, layout, snippets);
                push_block(&mut out, block);
            }
            Event::DisplayMath(t) if rows.is_empty() => {
                lists.flush(&mut out, &mut line, width);
                let formula = layout.add(math::cell_source(&t), Kind::Display);
                push_block(&mut out, [Line::from(formula)]);
            }
            Event::DisplayMath(t) => {
                table::block(
                    &mut line,
                    layout.add_cell(math::cell_source(&t), Kind::Display),
                );
            }
            Event::InlineMath(t) if !rows.is_empty() => {
                line.push_span(layout.add_cell(math::cell_source(&t), Kind::Inline));
            }
            Event::InlineMath(t) => {
                if links.is_empty() {
                    line.push_span(layout.add(math::cell_source(&t), Kind::Inline));
                } else {
                    line.push_span(Span::styled(math::cell_source(&t), style));
                }
            }
            Event::Text(t) if fence.is_some() => body.push_str(&t),
            Event::InlineHtml(t)
                if ["<br>", "<br/>", "<br />"]
                    .iter()
                    .any(|br| t.eq_ignore_ascii_case(br)) =>
            {
                if rows.is_empty() {
                    lists.flush(&mut out, &mut line, width);
                } else {
                    line.push_span("\n");
                }
            }
            Event::InlineHtml(t) => markup::inline(&t, &mut style, &mut styles, &mut line),
            Event::Text(t)
                if line.spans.last().is_some_and(|s| s.content == "\n")
                    || (line.spans.is_empty()
                        && out.last().is_some_and(|l| l.spans.is_empty())) =>
            {
                let value = t.trim_start();
                if !value.is_empty() {
                    line.push_span(Span::styled(value.to_owned(), style));
                }
            }
            Event::Text(t) | Event::Html(t) => line.push_span(Span::styled(t.into_string(), style)),
            Event::Code(t) => line.push_span(Span::styled(
                t.into_string(),
                if links.is_empty() {
                    style.fg(palette::INLINE_CODE)
                } else {
                    style
                },
            )),
            Event::TaskListMarker(checked) => line.push_span(if checked {
                "[x] ".fg(palette::TASK_DONE)
            } else {
                "[ ] ".dark_gray()
            }),
            Event::SoftBreak | Event::HardBreak | Event::End(TagEnd::Item) => {
                lists.flush(&mut out, &mut line, width)
            }
            Event::End(TagEnd::Paragraph) => {
                lists.flush(&mut out, &mut line, width);
                if lists.empty() {
                    gap(&mut out);
                }
            }
            Event::Rule => {
                lists.flush(&mut out, &mut line, width);
                push_block(&mut out, [Line::from("─".repeat(width)).dark_gray()]);
            }
            _ => {}
        }
    }
    lists.flush(&mut out, &mut line, width);
    while out.last().is_some_and(|r| r.spans.is_empty()) {
        out.pop();
    }
    out.into_iter().flat_map(|line| wrap(line, width)).collect()
}
fn pairing(data: &str, width: usize) -> Lines {
    let Ok(code) = qrcode::QrCode::new(data) else {
        return vec!["Pairing code too large".into()];
    };
    let size = code.width() + 8;
    if width < size {
        return vec![format!("Widen the window to fit {size} columns").into()];
    }
    let pixel = |x, y| {
        if (4..size - 4).contains(&x)
            && (4..size - 4).contains(&y)
            && code[(x - 4, y - 4)] == qrcode::Color::Dark
        {
            Color::Rgb(0, 0, 0)
        } else {
            Color::Rgb(255, 255, 255)
        }
    };
    (0..size)
        .step_by(2)
        .map(|y| {
            Line::from(
                (0..size)
                    .map(|x| Span::styled("▀", Style::new().fg(pixel(x, y)).bg(pixel(x, y + 1))))
                    .collect::<Vec<_>>(),
            )
        })
        .collect()
}

pub fn picture(data: &str, width: usize, height: usize) -> Lines {
    let Ok(bytes) = STANDARD.decode(data) else {
        return vec![];
    };
    let Ok(image) = image::load_from_memory(&bytes) else {
        return vec!["Image unavailable".into()];
    };
    let thumb = image.thumbnail(width as u32, height as u32 * 2).to_rgb8();
    half_blocks(&thumb)
}

pub fn half_blocks(thumb: &image::RgbImage) -> Lines {
    (0..thumb.height())
        .step_by(2)
        .map(|y| {
            let spans = (0..thumb.width())
                .map(|x| {
                    let color = |y| {
                        let [r, g, b] = thumb.get_pixel(x, y).0;
                        Color::Rgb(r, g, b)
                    };
                    Span::styled(
                        "▀",
                        Style::new()
                            .fg(color(y))
                            .bg(color((y + 1).min(thumb.height() - 1))),
                    )
                })
                .collect::<Vec<_>>();
            Line::from(spans)
        })
        .collect()
}
impl Row {
    pub fn invalidate_text(&mut self) {
        self.cache = None;
    }

    pub fn height(&mut self, width: usize, expanded: bool, cwd: &str) -> usize {
        if self.kind == "thinking" {
            return self.thinking_height(width, expanded);
        }
        if self.kind != "tool" || !expanded {
            return self.lines(width, expanded, cwd).len();
        }
        let layout = self.tool_layout.get_or_insert_with(|| {
            Box::new(tool_layout::ToolLayout::new(
                &self.text,
                self.shell,
                self.body.as_deref(),
                self.progress.as_deref(),
                self.image_label.as_deref(),
            ))
        });
        layout.height(width) + crate::history::height(self.image_refs.len(), width)
    }

    pub fn thumbnail_offset(&self, expanded: bool) -> Option<usize> {
        match self.kind.as_str() {
            "user" => Some(1),
            "tool" if expanded => self.tool_layout.as_ref().map(|layout| layout.text_height()),
            _ => None,
        }
    }

    pub fn transcript_line(
        &mut self,
        width: usize,
        expanded: bool,
        index: usize,
        cwd: &str,
    ) -> Line<'static> {
        if self.kind == "thinking" {
            return self.thinking_line(index);
        }
        if expanded && let Some(layout) = &mut self.tool_layout {
            return layout.line(index, self.shell, self.done, self.failed);
        }
        if !expanded && self.kind == "tool" && index == 0 && !self.done {
            return self.tool_line();
        }
        let mut line = self.lines(width, expanded, cwd)[index].clone();
        if self.kind == "plan" && !self.done {
            todo::animate(&mut line);
        }
        line
    }

    fn expanded_tool(text: &str, shell: bool, done: bool, failed: bool) -> Lines {
        let mark = palette::task_mark(done, failed);
        let (name, detail) = text.split_once("  ").unwrap_or((text, ""));
        let mut lines = if shell && !detail.is_empty() {
            let mut highlighted = code(detail, "sh");
            highlighted[0].spans.insert(0, format!("{name}  ").bold());
            highlighted
        } else {
            text.split('\n')
                .map(|s| Line::from(s.to_owned()).gray())
                .collect()
        };
        for (i, line) in lines.iter_mut().enumerate() {
            line.spans
                .insert(0, if i == 0 { mark.clone() } else { "  ".into() });
        }
        lines
    }

    fn activity_icon(&self) -> Span<'static> {
        if self.failed || self.done {
            palette::task_mark(self.done, self.failed)
        } else {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default();
            format!("{} ", crate::details::spinner(now.as_millis())).cyan()
        }
    }

    fn tool_line(&self) -> Line<'static> {
        let status = if self.failed {
            "failed".fg(palette::TASK_FAILURE)
        } else if self.done {
            "done".fg(palette::TASK_DONE)
        } else {
            "running".cyan()
        };
        let name = if self.name.is_empty() {
            "Tool".to_owned()
        } else {
            clean(&self.name)
        };
        let mut line = Line::from(vec![
            self.activity_icon(),
            name.bold(),
            " · ".dark_gray(),
            status,
        ]);
        Self::image_count(&mut line, self.image_refs.len());
        line
    }

    fn image_count(line: &mut Line<'static>, count: usize) {
        if count > 0 {
            let label = if count == 1 { "image" } else { "images" };
            line.push_span(" · ".dark_gray());
            line.push_span(format!("{count} {label}").gray());
        }
    }

    pub fn is_activity(&self) -> bool {
        self.kind == "tool" || (self.kind == "thinking" && self.done)
    }

    pub fn tool_summary(tools: &[Self]) -> Line<'static> {
        let count = tools.iter().filter(|r| r.kind == "tool").count();
        let failed = tools.iter().filter(|r| r.failed).count();
        let running = tools.iter().filter(|r| !r.done).count();
        let mark = palette::task_mark(running == 0, failed > 0);
        let label = if count == 1 {
            "tool call"
        } else {
            "tool calls"
        };
        let mut line = Line::from(mark);
        if count < tools.len() {
            line.push_span("Thinking".gray());
            let elapsed: Option<u64> = tools
                .iter()
                .filter(|r| r.kind == "thinking")
                .map(|r| r.duration)
                .sum();
            if let Some(ms) = elapsed {
                line.push_span(" · ".dark_gray());
                line.push_span(crate::details::duration(ms).gray());
            }
            if count > 0 {
                line.push_span(" · ".dark_gray());
            }
        }
        if count > 0 {
            line.push_span(format!("{count} {label}").gray());
        }
        let images: std::collections::HashSet<_> =
            tools.iter().flat_map(|r| &r.image_refs).collect();
        Self::image_count(&mut line, images.len());
        if failed > 0 {
            line.push_span(format!(" · {failed} failed").fg(palette::TASK_FAILURE));
        }
        if running > 0 {
            line.push_span(format!(" · {running} running").yellow());
        }
        line.push_span("  ·  ".dark_gray());
        line.push_span("Ctrl+T expand".gray());
        line
    }

    pub fn image_status(&mut self, id: &str, missing: bool) -> bool {
        let mut changed = false;
        for (i, key) in self.image_refs.iter().enumerate() {
            if key == id && self.missing.contains(&i) != missing {
                if missing {
                    self.missing.push(i);
                } else {
                    self.missing.retain(|n| *n != i);
                }
                self.cache = None;
                changed = true;
            }
        }
        changed
    }
    pub fn lines(&mut self, width: usize, expanded: bool, cwd: &str) -> &Lines {
        if !self
            .cache
            .as_ref()
            .is_some_and(|(w, e, _)| *w == width && *e == expanded)
        {
            if self.kind == "tool" && !expanded {
                self.cache = Some((width, false, self.tool_tree(width)));
                return &self.cache.as_ref().unwrap().2;
            }
            let text = if matches!(self.kind.as_str(), "assistant" | "command" | "native")
                || (self.kind == "markdown"
                    && self.text.contains('\t')
                    && fences::registry().needs_tabs())
            {
                clean_markdown(&self.text)
            } else {
                clean(&self.text)
            };
            let mut raw = match self.kind.as_str() {
                "native" => {
                    let label = clean(&self.name);
                    let phase = self
                        .progress
                        .as_deref()
                        .map_or(String::new(), |s| format!(" · {}", clean(s)));
                    let mut lines = vec![Line::from(vec![
                        Span::styled(label, Style::default().fg(palette::TEAL).bold()),
                        Span::styled(phase, Style::default().fg(palette::SUBTEXT0)),
                    ])];
                    lines.extend(markdown_body(
                        &text,
                        width,
                        cwd,
                        Some(&mut self.diagrams),
                        &mut self.snippets,
                    ));
                    lines
                }
                "goal" => {
                    let (hint, color) = match self.progress.as_deref() {
                        Some("active") => (" · Active", palette::MINT),
                        Some("complete" | "completed") => (" · Completed", palette::GREEN),
                        Some("paused") => (" · Paused", palette::PEACH),
                        Some("blocked") => (" · Blocked", palette::CORAL),
                        Some("previous") => (" · Previous", palette::SUBTEXT0),
                        Some("cleared") => (" · Cleared", palette::SUBTEXT0),
                        _ => ("", palette::TEAL),
                    };
                    let content = text.split('\n').map(|s| Line::from(s.to_owned())).collect();
                    framed_block(content, "◎ Goal", hint, width, palette::OVERLAY1, color)
                }
                "user" => {
                    let body = if self.image_marks.is_empty() {
                        text.split('\n').map(|s| Line::from(s.to_owned())).collect()
                    } else {
                        crate::attachments::user_lines(&self.text, &self.image_marks, &self.missing)
                    };
                    let height = crate::history::height(self.image_refs.len(), width);
                    let mut content = vec![Line::default(); height];
                    content.extend(body);
                    framed_block(content, "User", "", width, USER_RULE, USER_RULE)
                }
                "assistant" | "command" => markdown_body(
                    &text,
                    width,
                    cwd,
                    Some(&mut self.diagrams),
                    &mut self.snippets,
                ),
                "markdown" => markdown(&text, width, cwd),
                "text" => text
                    .lines()
                    .map(|line| Line::from(line.to_owned()))
                    .collect(),
                "tables" => text_tables(&self.tables, width),
                "plan" => todo::lines(&self.items, width, expanded),
                "completion" => vec![Line::from(text).gray()],
                "grid" => crate::grid::table(&text.lines().collect::<Vec<_>>(), width),
                "warning" | "error" => text
                    .lines()
                    .map(|s| {
                        if self.kind == "error" {
                            Line::from(format!("× {s}")).fg(palette::TASK_FAILURE)
                        } else {
                            Line::from(format!("! {s}")).yellow()
                        }
                    })
                    .collect(),
                "tool" => Self::expanded_tool(&text, self.shell, self.done, self.failed),
                "pairing" => pairing(&text, width),
                "image" => picture(&text, width, width),
                lang if lang.starts_with("code:") => code(&text, &lang[5..]),
                _ => {
                    if text.is_empty() {
                        vec![]
                    } else {
                        vec![Line::from(format!("· {text}")).dark_gray()]
                    }
                }
            };
            if !matches!(self.kind.as_str(), "goal" | "native")
                && let Some(progress) = &self.progress
            {
                raw.push(Line::from(clean(progress)).fg(palette::SAPPHIRE));
            }
            if expanded {
                for body in self.body.iter().chain(&self.image_label) {
                    raw.extend(
                        clean(body)
                            .lines()
                            .map(|line| Line::from(format!("  {line}")).gray()),
                    );
                }
            }
            gap(&mut raw);
            if expanded && self.kind == "tool" {
                raw.resize(
                    raw.len() + crate::history::height(self.image_refs.len(), width),
                    Line::default(),
                );
            }
            self.cache = Some((
                width,
                expanded,
                raw.into_iter().flat_map(|l| wrap(l, width)).collect(),
            ));
        }
        &self.cache.as_ref().unwrap().2
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn plain_views_keep_cli_lines_blank_rows_and_literal_markup() {
        let mut row = Row {
            kind: "text".into(),
            text: "Plugins\n\n  **local**\nremote".into(),
            ..Default::default()
        };
        let lines = row.lines(30, false, "");
        assert_eq!(
            lines.iter().map(Line::to_string).collect::<Vec<_>>(),
            ["Plugins", "", "  **local**", "remote", ""]
        );
    }

    #[test]
    fn user_frame_wraps_literal_text_and_preserves_indentation() {
        let mut row = Row {
            kind: "user".into(),
            text: "1234567中文\n\n  **x**".into(),
            ..Default::default()
        };
        let lines = row.lines(12, false, "");
        assert_eq!(
            lines.iter().map(ToString::to_string).collect::<Vec<_>>(),
            [
                "╭─ User ───╮",
                "│ 1234567  │",
                "│ 中文     │",
                "│          │",
                "│   **x**  │",
                "╰──────────╯",
                "",
            ]
        );
        assert_eq!(lines[0].style.fg, Some(USER_RULE));
        assert_eq!(lines[1].spans[0].style.fg, Some(USER_RULE));
        assert!(
            !lines[1].spans[1]
                .style
                .add_modifier
                .contains(Modifier::BOLD)
        );
        let wide = row.lines(142, true, "");
        assert_eq!(wide.len(), 6);
        assert!(wide[..5].iter().all(|line| line.width() == 142));
        assert!(code_block("x", "text", 142)[0].width() < 142);
    }

    #[test]
    fn pairing_stays_in_one_grid_and_never_displays_its_contents() {
        let content = "example invitation";
        let lines = pairing(content, 90);
        let size = qrcode::QrCode::new(content).unwrap().width() + 8;
        assert_eq!(lines.len(), size.div_ceil(2));
        assert!(lines.iter().all(|line| line.width() == size));
        assert!(!pairing(content, 10)[0].to_string().contains(content));
    }
    #[test]
    fn block_borders_follow_wrapped_text_and_do_not_steal_a_column() {
        for w in [12, 17, 30, 99] {
            for lang in ["text", "diff", "", "verylonglanguage"] {
                let example = format!("~~~{lang}\n磁盘 usage\n\n+ 268Mi ┌─ /home/测试\n~~~\n正文");
                let lines = markdown(&example, w, "");
                let bottom = lines.len() - 3;
                let size = lines[0].width();
                assert!(size <= w);
                assert!(
                    lines[0].to_string().starts_with('╭') && lines[0].to_string().ends_with('╮')
                );
                for line in &lines[1..bottom] {
                    assert!(line.to_string().starts_with('│') && line.to_string().ends_with('│'));
                    assert_eq!(line.width(), size);
                }
                assert_eq!(
                    lines[bottom].to_string(),
                    format!("╰{}╯", "─".repeat(size - 2))
                );
                assert_eq!(lines[bottom + 1].width(), 0);
                assert_eq!(lines[bottom + 2].to_string(), "正文");
            }
        }
    }

    #[test]
    fn text_and_table_have_one_blank_line_before_prose() {
        let mut row=Row{kind:"assistant".into(),text:
           "~~~text\n268Mi ┌─ /home/测试\n~~~\n其中 .pua 占用了 99%\n\n|目录|占用|\n|---|---|\n|.pua/runtime|205 MiB|\n\n上次迁移后".into(),..Default::default()};
        let rendered = row.lines(46, false, "");
        for label in ["其中 .pua 占用了 99%", "上次迁移后"] {
            let i = rendered
                .iter()
                .position(|l| l.to_string() == label)
                .unwrap();
            assert_eq!(rendered[i - 1].width(), 0);
            assert_ne!(rendered[i - 2].width(), 0);
        }
    }

    #[test]
    fn list_blocks_have_one_gap_on_each_side() {
        let input = "2. **在终端中直接启动**\n   ```bash\n   qq\n   ```\n   或者：\n   ```bash\n   /opt/QQ/qq\n   ```\n   后台运行\n\n- 表格\n\n  |名称|值|\n  |---|---|\n  |a|b|\n\n  说明";
        let lines = markdown(input, 60, "");
        let text: Vec<_> = lines.iter().map(Line::to_string).collect();
        for label in ["2. 在终端中直接启动", "或者：", "• 表格"] {
            let i = text.iter().position(|s| s.trim_start() == label).unwrap();
            assert!(
                text[i + 1].is_empty() && !text[i + 2].is_empty(),
                "{text:?}"
            );
        }
        for label in ["或者：", "后台运行", "说明"] {
            let i = text.iter().position(|s| s.trim_start() == label).unwrap();
            assert!(
                text[i - 1].is_empty() && !text[i - 2].is_empty(),
                "{text:?}"
            );
        }
    }

    #[test]
    fn shortcut_tables_share_columns_but_keep_separate_headers() {
        let mut row: Row = serde_json::from_value(serde_json::json!({
            "kind":"tables", "tables":[
                [["Area","Keys","Action"],["Prompt","Shift+Enter or Ctrl+J","Newline"]],
                [["Command","Shortcut","Action"],["/permissions","F2","Set permission mode"]]
            ]
        }))
        .unwrap();
        for width in [100, 36, 80] {
            let lines: Vec<_> = row
                .lines(width, false, "")
                .iter()
                .map(Line::to_string)
                .collect();
            let rules: Vec<_> = lines.iter().filter(|s| s.contains('┼')).collect();
            assert_eq!(rules.len(), 2);
            assert_eq!(rules[0], rules[1]);
            assert!(lines.iter().any(|s| s.starts_with("Area")));
            let header = lines.iter().position(|s| s.starts_with("Command")).unwrap();
            assert!(lines[header - 1].is_empty() && !lines[header - 2].is_empty());
        }
    }

    #[test]
    fn scan_rows_keep_literal_paths_in_the_last_column_across_resizes() {
        let mut row: Row = serde_json::from_value(serde_json::json!({
            "kind":"tables", "tables":[[
                ["Agent","Status","Count","Configuration file"],
                ["Antigravity","found","1","/home/用户/a|b/**demo**/.gemini/config/mcp_config.json"],
                ["Codex","empty","0","/test/line\nbreak/config.toml"],
                ["Pi","missing","—","/tmp/.pi/mcp.json"]
            ]]
        }))
        .unwrap();
        for width in [120, 44, 80] {
            let lines = row.lines(width, false, "");
            assert!(lines.iter().all(|l| l.width() <= width));
            let (gap, lines) = lines.split_last().unwrap();
            assert_eq!(gap.width(), 0);
            let mut rows = vec![String::new()];
            for line in lines {
                let text = line.to_string();
                if text.contains('┼') {
                    rows.push(String::new());
                    continue;
                }
                let columns: Vec<_> = text.split('│').collect();
                assert_eq!(columns.len(), 4, "{text}");
                rows.last_mut().unwrap().push_str(columns[3].trim());
            }
            assert_eq!(rows.len(), 4);
            assert_eq!(
                rows[1],
                "/home/用户/a|b/**demo**/.gemini/config/mcp_config.json"
            );
            assert_eq!(rows[2], "/test/line⏎break/config.toml");
            assert_eq!(rows[3], "/tmp/.pi/mcp.json");
        }
    }

    #[test]
    fn cjk_tables_and_fences() {
        let lines = markdown("|名字|N|\n|---|---|\n|A|20|\n\n~~~diff\n+ok\n~~~", 40, "");
        assert_eq!(lines[0].width(), lines[2].width());
        assert_eq!(lines[3].width(), 0);
        assert!(lines[4].to_string().contains("diff"));
        assert!(lines[5].to_string().contains("+ok"));
        assert_eq!(wrap("测试AB".into(), 4).len(), 2);
    }

    #[test]
    fn expanded_command_highlights_shell_tokens_even_after_wrapping() {
        let mut tool = Row {
            kind: "tool".into(),
            shell: true,
            done: true,
            name: "shell".into(),
            text:
                "shell  export PATH=\"$HOME/.local/bin:$PATH\"; echo '中文'\nprintf '%s' \"$PATH\""
                    .into(),
            body: Some("output".into()),
            ..Default::default()
        };
        let lines = tool.lines(30, true, "");
        let colors: std::collections::HashSet<_> = lines
            .iter()
            .flat_map(|l| &l.spans)
            .filter_map(|s| s.style.fg)
            .filter(|c| matches!(c, Color::Rgb(..)))
            .collect();
        assert!(colors.len() >= 3, "{colors:?}");
        assert!(lines.iter().all(|l| l.width() <= 30));
        assert_eq!(lines[0].spans[0].style.fg, Some(palette::TASK_SUCCESS));
        assert_eq!(
            lines
                .iter()
                .find(|l| l.to_string().contains("output"))
                .unwrap()
                .style
                .fg,
            Some(Color::Gray)
        );
    }
}

#[cfg(test)]
mod flow_tests {
    use super::markdown;

    #[test]
    fn quotes_align_every_wrapped_line_paragraph_and_nested_quote() {
        let lines = markdown(
            "> 第一段很长需要换行\n>\n> > nested quote\n>\n> tail\n\n正文",
            14,
            "",
        );
        let rows: Vec<_> = lines.iter().map(ToString::to_string).collect();
        assert!(lines.iter().all(|l| l.width() <= 14));
        assert!(
            rows[..rows.len() - 2].iter().all(|s| s.starts_with("▋ ")),
            "{rows:?}"
        );
        assert!(rows.iter().any(|s| s.starts_with("▋ ▋ ")));
        assert_eq!(rows[rows.len() - 2..], ["", "正文"]);
    }

    #[test]
    fn explicit_cell_breaks_count_toward_row_height_but_inline_code_stays_literal() {
        let lines = markdown(
            "|a|b|\n|---|---|\n|x|one<br>two<br />three|\n|y|`<br>`|",
            64,
            "",
        );
        let rows: Vec<_> = lines.iter().map(ToString::to_string).collect();
        assert_eq!(rows.len(), 7, "{rows:?}");
        assert!(rows[4].ends_with("three"));
        assert_eq!(rows[5], rows[1]);
        assert!(rows[6].contains("<br>"));
        assert!(lines.iter().all(|l| l.width() == lines[0].width()));
    }

    #[test]
    fn rules_precede_each_row_even_when_only_the_last_wraps() {
        let lines = markdown("|a|b|\n|---|---|\n|x|1|\n|y|2|\n|z|3<br>4|", 40, "");
        let rows: Vec<_> = lines.iter().map(ToString::to_string).collect();
        assert_eq!(rows.len(), 8);
        assert_eq!(rows[3], rows[1]);
        assert_eq!(rows[5], rows[1]);
        assert!(rows[7].trim_end().ends_with('4'));
    }

    #[test]
    fn rules_separate_logical_rows_at_every_width_without_a_bottom_rule() {
        let text =
            "|A|B|C|\n|---|---|---|\n|x|abcdefghij|123456789012|\n|y|b|c|\n|z|long entry|end|";
        for width in [80, 20, 80] {
            let lines = markdown(text, width, "");
            let rows: Vec<_> = lines.iter().map(ToString::to_string).collect();
            assert_eq!(rows[1].matches('┼').count(), 2);
            assert_eq!(rows.iter().filter(|s| s.contains('┼')).count(), 3);
            for label in ['x', 'y', 'z'] {
                let start = rows.iter().position(|s| s.starts_with(label)).unwrap();
                assert_eq!(lines[start - 1], lines[1]);
            }
            assert!(rows.last().unwrap().contains('│'));
            assert!(rows.iter().all(|s| !s.trim_matches([' ', '│']).is_empty()));
            assert!(lines.iter().all(|l| l.width() == lines[0].width()));
        }
    }
}
