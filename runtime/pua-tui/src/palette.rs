use ratatui::prelude::*;

// High-saturation Sky-Sapphire Blue, Electric Cyan, Lagoon Aqua & Cool Mint-Jade (#37DDB1) spectrum.
pub const SAPPHIRE: Color = Color::from_u32(0x52bdff);
pub const SKY: Color = Color::from_u32(0x00e5ff);
pub const IMAGE_TITLE: Color = Color::from_u32(0x00bcd4);
pub const AQUA: Color = Color::from_u32(0x24dcd4);
pub const TEAL: Color = Color::from_u32(0x45e3d8);
pub const MINT: Color = Color::from_u32(0x37ddb1);
pub const GREEN: Color = Color::from_u32(0x1ac79c);

pub const PEACH: Color = Color::from_u32(0xff9452);
pub const CORAL: Color = Color::from_u32(0xff646a);

pub const TEXT: Color = Color::from_u32(0xf5f9fc);
pub const SUBTEXT1: Color = Color::from_u32(0xc4d6e2);
pub const SUBTEXT0: Color = Color::from_u32(0x8ca6b8);
pub const OVERLAY1: Color = Color::from_u32(0x60859c);
pub const TABLE_RULE: Color = Color::from_u32(0x47667b);

// Only active item title rows paint a subtle selection background; subtitles, frames and cards stay transparent.
pub const SELECT_BG: Color = Color::from_u32(0x112533);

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
            | "F1"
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
            | "hjkl"
            | "p/n"
            | "q/m"
            | "+/-"
            | "0"
            | "1"
            | "b/f"
            | "u/d"
            | "[/]"
            | "{/}"
            | "y"
            | "g/G"
            | "l"
            | "h"
            | "i"
            | "m"
            | "v"
            | "q"
            | "C"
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
            spans.push(seg.to_owned().fg(SKY).bold());
        } else {
            spans.push(seg.to_owned().gray());
        }
    }
    spans
}

pub fn hint_line(tip: &str) -> Line<'static> {
    Line::from(hint_spans(tip))
}
