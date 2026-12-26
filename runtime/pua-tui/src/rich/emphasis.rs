use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};
use std::borrow::Cow;

fn han(c: char) -> bool {
    matches!(c, '㐀'..='鿿' | '豈'..='﫿' | '\u{20000}'..='\u{323af}')
}

fn punctuation(c: char) -> bool {
    c.is_ascii_punctuation()
        || matches!(c, '、'..='〿' | '！'..='／' | '：'..='＠' | '［'..='｀' | '｛'..='～' | '“' | '”' | '‘' | '’' | '…' | '—' | '·')
}

pub fn prepare(s: &str, options: Options) -> Cow<'_, str> {
    let mut offsets = s
        .match_indices("**")
        .filter_map(|(i, _)| {
            let left = s[..i].chars().next_back()?;
            let right = s[i + 2..].chars().next()?;
            if han(left) && punctuation(right) && right != '*' {
                Some(i + 2)
            } else if punctuation(left) && left != '*' && han(right) {
                Some(i - left.len_utf8())
            } else {
                None
            }
        })
        .peekable();
    if offsets.peek().is_none() {
        return Cow::Borrowed(s);
    }
    let mut source = Cow::Borrowed(s);
    let mut code = false;
    for (event, range) in Parser::new_ext(s, options).into_offset_iter() {
        match event {
            Event::Start(Tag::CodeBlock(_)) => {
                code = true;
                continue;
            }
            Event::End(TagEnd::CodeBlock) => {
                code = false;
                continue;
            }
            Event::Text(text) if !code && text.as_ref() == &s[range.clone()] => (),
            _ => continue,
        }
        while let Some(i) = offsets.next_if(|&i| i < range.end) {
            if i < range.start {
                continue;
            }
            let replacement = match s[i..].chars().next().unwrap().len_utf8() {
                1 => "a",
                2 => "é",
                _ => "字",
            };
            source
                .to_mut()
                .replace_range(i..i + replacement.len(), replacement);
        }
        if offsets.peek().is_none() {
            break;
        }
    }
    source
}

#[cfg(test)]
mod tests {
    use super::super::markdown;
    use ratatui::style::Modifier;

    #[test]
    fn punctuation_in_chinese_strong_text_does_not_expose_delimiters() {
        let src = "公司**舞肌科技（Wuji）**的前**算法**研究员，来自**「上海」**的团队。";
        let lines = markdown(src, 120, "");
        assert_eq!(lines[0].to_string(), src.replace("**", ""));
        let strong: String = lines[0]
            .spans
            .iter()
            .filter(|s| s.style.add_modifier.contains(Modifier::BOLD))
            .map(|s| s.content.as_ref())
            .collect();
        assert_eq!(strong, "舞肌科技（Wuji）算法「上海」");
        let code = "公司**舞肌科技（Wuji）**的前成员";
        assert_eq!(markdown(&format!("`{code}`"), 120, "")[0].to_string(), code);
        assert!(
            markdown(&format!("~~~\n{code}\n~~~"), 120, "")[1]
                .to_string()
                .contains(code)
        );
        let input = "中文**手册**&amp;说明";
        assert_eq!(markdown(input, 120, "")[0].to_string(), "中文手册&说明");
    }
}
