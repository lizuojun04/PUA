use pulldown_cmark::{Event, Options, Parser};
use std::borrow::Cow;

// A shell variable can otherwise consume the first dollar inside a code span.
pub(super) fn protect_dollars(s: &str, options: Options) -> Cow<'_, str> {
    if !s.contains('$') {
        return Cow::Borrowed(s);
    }
    let mut code = false;
    let mut dollars = Vec::new();
    let bytes = s.as_bytes();
    for (event, range) in Parser::new_ext(s, options - Options::ENABLE_MATH).into_offset_iter() {
        match event {
            Event::Start(pulldown_cmark::Tag::CodeBlock(_)) => code = true,
            Event::End(pulldown_cmark::TagEnd::CodeBlock) => code = false,
            Event::Text(_) if !code => {
                for (offset, _) in s[range.clone()].match_indices('$') {
                    let i = range.start + offset;
                    if !s[..i].ends_with(['\\', '$']) && bytes.get(i + 1) != Some(&b'$') {
                        dollars.push(i);
                    }
                }
            }
            _ => {}
        }
    }
    let mut output = String::new();
    let mut last = 0;
    let mut candidates = dollars.into_iter().peekable();
    while let Some(i) = candidates.next() {
        if let Some(&j) = candidates.peek() {
            let body = &s[i + 1..j];
            if !body.is_empty()
                && body == body.trim()
                && !body.contains(['`', '\n', '$'])
                && !bytes.get(j + 1).is_some_and(u8::is_ascii_digit)
            {
                candidates.next();
                continue;
            }
        }
        output.push_str(&s[last..i]);
        output.push_str("&#36;");
        last = i + 1;
    }
    if output.is_empty() {
        return Cow::Borrowed(s);
    }
    output.push_str(&s[last..]);
    Cow::Owned(output)
}

// Only translate escaped delimiters that Markdown consumed in prose. Code,
// link destinations and dollar math must retain their literal backslashes.
pub(super) fn brackets(s: &str, options: Options) -> Cow<'_, str> {
    if !s.contains(r"\(") && !s.contains(r"\[") {
        return Cow::Borrowed(s);
    }
    let mut open = None;
    let mut output = String::new();
    let mut last = 0;
    for (event, range) in Parser::new_ext(s, options).into_offset_iter() {
        match event {
            Event::Text(t) if range.start > 0 && s.as_bytes()[range.start - 1] == b'\\' => {
                let mark = match t.as_bytes().first() {
                    Some(b @ (b'(' | b'[' | b')' | b']')) => *b,
                    _ => continue,
                };
                if matches!(mark, b'(' | b'[') {
                    open = Some((range.start - 1, mark));
                } else if let Some((i, left)) = open.take()
                    && matches!((left, mark), (b'(', b')') | (b'[', b']'))
                {
                    let body = s[i + 2..range.start - 1].trim();
                    if body.is_empty() {
                        continue;
                    }
                    let delim = if left == b'(' { "$" } else { "$$" };
                    output.push_str(&s[last..i]);
                    output.push_str(delim);
                    output.push_str(body);
                    output.push_str(delim);
                    last = range.start + 1;
                }
            }
            Event::End(pulldown_cmark::TagEnd::Paragraph) | Event::Code(_) => open = None,
            _ => {}
        }
    }
    if last == 0 {
        return Cow::Borrowed(s);
    }
    output.push_str(&s[last..]);
    Cow::Owned(output)
}

// The GFM parser splits cells before it parses dollar math. Mask only pipes
// in complete math spans, then restore the exact TeX for rendering and copy.
const PIPE: char = '\u{f0000}';
pub(super) fn protect_pipes(s: &str, options: Options) -> Cow<'_, str> {
    if !s.contains('|') || !s.contains('$') {
        return Cow::Borrowed(s);
    }
    let mut output = String::new();
    let mut last = 0;
    for (event, range) in Parser::new_ext(s, options - Options::ENABLE_TABLES).into_offset_iter() {
        if matches!(event, Event::InlineMath(_) | Event::DisplayMath(_))
            && s[range.clone()].contains('|')
        {
            output.push_str(&s[last..range.start]);
            output.extend(
                s[range.clone()]
                    .chars()
                    .map(|c| if c == '|' { PIPE } else { c }),
            );
            last = range.end;
        }
    }
    if last == 0 {
        return Cow::Borrowed(s);
    }
    output.push_str(&s[last..]);
    Cow::Owned(output)
}

pub(super) fn cell_source(text: &str) -> String {
    text.trim().replace(PIPE, "|")
}
