use ratatui::prelude::*;

// Sapphire-led cyan-blue-green pastel spectrum (Catppuccin-Mocha luminance, hue 201°..111°).
pub const SAPPHIRE: Color = Color::from_u32(0x63c5f8);
pub const SKY: Color = Color::from_u32(0x8be3f5);
pub const AQUA: Color = Color::from_u32(0x5cead8);
pub const TEAL: Color = Color::from_u32(0x94e2d5);
pub const MINT: Color = Color::from_u32(0x76e8b0);
pub const GREEN: Color = Color::from_u32(0xa6e89b);

pub const PEACH: Color = Color::from_u32(0xfab387);
pub const CORAL: Color = Color::from_u32(0xf28b82);

pub const TEXT: Color = Color::from_u32(0xe2f1f8);
pub const SUBTEXT1: Color = Color::from_u32(0xbbd7e6);
pub const SUBTEXT0: Color = Color::from_u32(0x8bb2c7);
pub const OVERLAY1: Color = Color::from_u32(0x5e89a0);

// Only active list/menu/form selection rows paint a background; frames and cards stay transparent.
pub const SELECT_BG: Color = Color::from_u32(0x152b3b);

pub fn select_row(f: &mut Frame, area: Rect) {
    let area = area.intersection(f.area());
    if !area.is_empty() {
        f.buffer_mut().set_style(area, Style::new().bg(SELECT_BG));
    }
}

fn is_key_token(tok: &str, next: Option<&str>) -> bool {
    if tok == "/" {
        return next == Some("filter");
    }
    matches!(
        tok,
        "F2" | "F3"
            | "F4"
            | "Enter"
            | "Esc"
            | "Tab"
            | "Shift+Tab"
            | "PgUp/PgDn"
            | "Space"
            | "Arrows"
            | "↑↓"
            | "←/→"
            | "j/k"
            | "h/l"
            | "b/f"
            | "u/d"
            | "[/]"
            | "g/G"
            | "l"
            | "h"
            | "i"
            | "v"
            | "q"
            | "c"
            | "s"
    ) || tok.starts_with("Ctrl+")
        || tok.starts_with("Shift+")
        || tok.starts_with("Alt+")
}

pub fn hint_spans(tip: &str) -> Vec<Span<'static>> {
    let mut parts = Vec::new();
    let mut chars = tip.char_indices().peekable();
    while let Some(&(start, ch)) = chars.peek() {
        let ws = ch.is_whitespace();
        let mut end = start + ch.len_utf8();
        chars.next();
        while let Some(&(i, c)) = chars.peek() {
            if c.is_whitespace() != ws {
                break;
            }
            end = i + c.len_utf8();
            chars.next();
        }
        parts.push((ws, &tip[start..end]));
    }
    let mut spans = Vec::with_capacity(parts.len());
    for (idx, &(ws, seg)) in parts.iter().enumerate() {
        if ws {
            spans.push(seg.to_owned().gray());
            continue;
        }
        let next_word = parts[idx + 1..]
            .iter()
            .find_map(|&(w, s)| (!w).then_some(s));
        if is_key_token(seg, next_word) {
            spans.push(seg.to_owned().fg(SKY));
        } else {
            spans.push(seg.to_owned().gray());
        }
    }
    spans
}

pub fn hint_line(tip: &str) -> Line<'static> {
    Line::from(hint_spans(tip))
}
