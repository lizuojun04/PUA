pub(super) fn failure(error: &serde_json::Value) -> &'static str {
    match error.as_str() {
        Some("decoder-unavailable") => "[FFmpeg unavailable]",
        Some("denied") => "[Image access denied]",
        Some("network") => "[Image download failed]",
        Some("timeout") => "[Image download timed out]",
        Some("decode") => "[Image decode failed]",
        Some("too-large") => "[Image too large]",
        Some("changed") => "[Image changed while loading]",
        Some("read") => "[Image read failed]",
        _ => "[Image not found]",
    }
}

pub(super) fn web(src: &str) -> bool {
    src.split_once("://").is_some_and(|(scheme, _)| {
        scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http")
    })
}
