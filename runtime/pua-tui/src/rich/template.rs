use serde_json::Value;

pub(super) fn valid_name(name: &str) -> bool {
    let mut bytes = name.bytes();
    bytes.next().is_some_and(|c| c.is_ascii_lowercase())
        && bytes.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'_' | b'-'))
}

#[derive(PartialEq)]
pub(super) struct Template {
    line: String,
    split: Option<String>,
    header: Option<String>,
    footer: Option<String>,
}

impl Template {
    pub(super) fn parse(data: &Value) -> Option<Self> {
        let optional = |key: &str| match data.get(key) {
            None => Some(None),
            Some(value) => Some(Some(value.as_str()?.to_owned())),
        };
        let split = optional("split")?;
        if split.as_deref() == Some("") {
            return None;
        }
        Some(Self {
            line: data["line"].as_str().filter(|s| !s.is_empty())?.to_owned(),
            split,
            header: optional("header")?,
            footer: optional("footer")?,
        })
    }

    pub(super) fn expand(&self, source: &str) -> String {
        let source = source.strip_suffix('\n').unwrap_or(source);
        let mut out = String::new();
        if let Some(header) = &self.header {
            out.push_str(header);
            out.push('\n');
        }
        for (i, row) in source.split('\n').enumerate() {
            if i != 0 {
                out.push('\n');
            }
            let mut fields = [""; 10];
            fields[0] = row;
            if let Some(split) = &self.split {
                for (field, value) in fields[1..].iter_mut().zip(row.split(split)) {
                    *field = value;
                }
            } else {
                fields[1] = row;
            }
            // Only scan the template. Substituted data is always literal.
            let mut chars = self.line.chars().peekable();
            while let Some(c) = chars.next() {
                if c == '$' {
                    match chars.peek() {
                        Some('$') => {
                            chars.next();
                        }
                        Some('0'..='9') => {
                            let index = chars.next().unwrap() as usize - '0' as usize;
                            out.push_str(fields[index]);
                            continue;
                        }
                        _ => {}
                    }
                }
                out.push(c);
            }
        }
        if let Some(footer) = &self.footer {
            out.push('\n');
            out.push_str(footer);
        }
        super::clean_markdown(&out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn expansion_is_literal_and_removes_only_the_last_newline() {
        let template = Template::parse(&json!({
            "header": "H", "split": "=>", "line": "$$ $1/$2/$9 $0 $x $", "footer": "F"
        }))
        .unwrap();
        assert_eq!(
            template.expand("a=>$1  \n猫\n\n"),
            "H\n$ a/$1  / a=>$1   $x $\n$ 猫// 猫 $x $\n$ //  $x $\nF"
        );
        let template = Template::parse(&json!({"line":"$9$$$1","split":"|"})).unwrap();
        assert_eq!(template.expand("a|b|c|d|e|f|g|h|i|j"), "i$a");
    }

    #[test]
    fn checks_names_and_types_and_strips_terminal_controls() {
        assert!(valid_name("a_b-c9"));
        for name in ["", "1", "A", "a.b", "x\n"] {
            assert!(!valid_name(name));
        }
        for bad in [
            json!({}),
            json!({"line":""}),
            json!({"line":3}),
            json!({"line":"x","header":null}),
            json!({"line":"x","footer":[]}),
            json!({"line":"x","split":""}),
            json!({"line":"x","split":false}),
        ] {
            assert!(Template::parse(&bad).is_none());
        }
        let template = Template::parse(&json!({"line":"\u{1b}$0\t$1\u{7}"})).unwrap();
        assert_eq!(template.expand("a"), "a\ta");
    }
}
