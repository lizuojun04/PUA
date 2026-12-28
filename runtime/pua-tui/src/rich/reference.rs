use super::palette;
use percent_encoding::percent_decode_str;
use ratatui::prelude::*;

fn location(fragment: &str) -> Option<String> {
    let text = fragment.strip_prefix('L')?;
    let digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if let Some((first, last)) = text.split_once('-') {
        let last = last.strip_prefix('L').unwrap_or(last);
        return (digits(first) && digits(last)).then(|| format!(":{first}-{last}"));
    }
    digits(text).then(|| format!(":{text}"))
}

pub(super) fn picture(url: &str) -> bool {
    let path = url.split(['?', '#']).next().unwrap_or_default();
    if path.starts_with("//")
        || (path.split('/').next().unwrap().contains(':')
            && ![
                "file:///",
                "file://localhost/",
                "sandbox:/",
                "http://",
                "https://",
            ]
            .iter()
            .any(|prefix| path.starts_with(prefix)))
    {
        return false;
    }
    let Ok(path) = percent_decode_str(path).decode_utf8() else {
        return false;
    };
    path.rsplit_once('.').is_some_and(|(_, ext)| {
        matches!(
            ext.to_ascii_lowercase().as_str(),
            "png"
                | "jpg"
                | "jpeg"
                | "gif"
                | "webp"
                | "bmp"
                | "ico"
                | "mp4"
                | "m4v"
                | "mov"
                | "webm"
                | "mkv"
                | "avi"
                | "3gp"
        )
    })
}

fn file_target(url: &str, cwd: &str) -> Option<(String, String)> {
    let (path, fragment) = url.split_once('#').unwrap_or((url, ""));
    let path = path.split('?').next()?;
    let path = if let Some(file) = path.strip_prefix("file://") {
        let file = file.strip_prefix("localhost").unwrap_or(file);
        if !file.starts_with('/') {
            return None;
        }
        file
    } else {
        if path.starts_with("//") || path.split('/').next()?.contains(':') {
            return None;
        }
        path
    };
    let path = percent_decode_str(path).decode_utf8().ok()?;
    if path.is_empty() || path.ends_with('/') || path.chars().any(char::is_control) {
        return None;
    }
    let root = cwd.trim_end_matches('/');
    let relative = if cwd.is_empty() {
        None
    } else {
        path.strip_prefix(root).and_then(|p| p.strip_prefix('/'))
    };
    let mut target = relative.unwrap_or(&path).to_owned();
    if !fragment.is_empty() {
        target.push_str(&location(fragment).unwrap_or_else(|| format!("#{fragment}")));
    }
    Some((path.into_owned(), target))
}

pub(super) fn finish(line: &mut Line<'static>, start: usize, dest: &str, cwd: &str, picture: bool) {
    let spans = &line.spans[start.min(line.spans.len())..];
    let label: String = spans.iter().map(|s| s.content.as_ref()).collect();
    if let Some((path, target)) = file_target(dest, cwd) {
        let name = path.rsplit('/').next().unwrap();
        let short = label == dest
            || label == path
            || label.starts_with('/')
            || label.starts_with("file:")
            || path.ends_with(&format!("/{label}"));
        let title = if short || label.is_empty() {
            name
        } else {
            &label
        };
        line.spans.truncate(start);
        let color = if picture {
            palette::PICTURE
        } else {
            palette::FILE_LINK
        };
        line.push_span(title.to_owned().fg(color).underlined());
        if title != target {
            line.push_span(format!(" ({target})").fg(palette::SUBTEXT0));
        }
    } else if dest != label {
        line.push_span(format!(" ({dest})").fg(palette::SUBTEXT0));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rich::markdown;

    #[test]
    fn workspace_links_distinguish_files_and_leave_descriptions_intact() {
        let input = "[network.js](file:///home/me/PUA/runtime/tui/network.js#L33-L56) [network.js](/home/me/PUA/runtime/agents/network.js#L7) [效果图](.harness-tmp/shot%201.png)";
        let lines = markdown(input, 180, "/home/me/PUA/");
        assert_eq!(
            lines[0].to_string(),
            "network.js (runtime/tui/network.js:33-56) network.js (runtime/agents/network.js:7) 效果图 (.harness-tmp/shot 1.png)"
        );
        let title = &lines[0].spans[0];
        assert_eq!(title.style.fg, Some(palette::FILE_LINK));
        assert!(title.style.add_modifier.contains(Modifier::UNDERLINED));
        assert_eq!(lines[0].spans[1].style.fg, Some(palette::SUBTEXT0));
        assert!(
            !lines[0].spans[1]
                .style
                .add_modifier
                .contains(Modifier::UNDERLINED)
        );
    }

    #[test]
    fn reference_boundaries_and_literal_code_are_preserved() {
        let lines = markdown(
            "[/a/code/run.rs](/a/code/run.rs#L2-4) [outside](/a/code2/run.rs) [doc](https://x.org/doc#L4) `[literal](file:///a/code/run.rs)`",
            200,
            "/a/code",
        );
        assert_eq!(
            lines[0].to_string(),
            "run.rs (run.rs:2-4) outside (/a/code2/run.rs) doc (https://x.org/doc#L4) [literal](file:///a/code/run.rs)"
        );
        assert_eq!(
            file_target("file://localhost/a/code/%E4%BD%A0.rs#L1", "/a/code")
                .unwrap()
                .1,
            "你.rs:1"
        );
        assert!(file_target("file://other/a/code/secret", "/a/code").is_none());
        assert!(file_target("img%1B.png", "/a/code").is_none());
    }

    #[test]
    fn table_references_keep_both_colors() {
        let lines = markdown("|Path|\n|---|\n|[main.rs](src/main.rs#L9)|", 60, "/a");
        let row = lines.last().unwrap();
        assert_eq!(row.to_string().trim(), "main.rs (src/main.rs:9)");
        assert_eq!(row.spans[0].style.fg, Some(palette::FILE_LINK));
        assert_eq!(row.spans[1].style.fg, Some(palette::SUBTEXT0));
    }
}
