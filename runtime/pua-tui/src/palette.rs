use ratatui::prelude::*;

mod plugins;
pub use plugins::{agent_icon, base_theme, code_icon, configure_plugins, session_icon};

// Terminal palette.
pub const NIGHT_ACCENT: Color = Color::Rgb(122, 162, 247);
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

// Selection backgrounds cover only the active title row.
pub const SELECT_BG: Color = Color::from_u32(0x112533);

// Only text cells use indexed colors as semantic slots. Kitty anchors
// carry image IDs in the same field and bypass color resolution.
pub const H1: Color = Color::Indexed(0);
pub const H2: Color = Color::Indexed(1);
pub const H3: Color = Color::Indexed(2);
pub const H4: Color = Color::Indexed(3);
pub const H5: Color = Color::Indexed(4);
pub const H6: Color = Color::Indexed(5);
pub const STRONG: Color = Color::Indexed(6);
pub const INLINE_CODE: Color = Color::Indexed(7);
pub const WEB_LINK: Color = Color::Indexed(8);
pub const FILE_LINK: Color = Color::Indexed(9);
pub const PICTURE: Color = Color::Indexed(10);
pub const LIST_MARKER: Color = Color::Indexed(11);
pub const READING_HINT: Color = Color::Indexed(12);
pub const LOW_CONTEXT: Color = Color::Indexed(13);
pub const TASK_SUCCESS: Color = Color::Indexed(14);
pub const TASK_FAILURE: Color = Color::Indexed(15);
pub const TASK_DONE: Color = Color::Indexed(16);

pub const TIDE_SESSION: Color = Color::from_u32(0xe0efff);
pub const LOADED_SESSION_ICON: Color = Color::from_u32(0x14e4ff);

// An explicit icon RGB may coincide with a foreground recolored by the base
// palette or the selected theme. Reserve slots only for those collisions.
const ICON_BASE: u8 = 17;
const ICON_RGB: &[Color] = &[
    TEXT,
    SUBTEXT1,
    SUBTEXT0,
    OVERLAY1,
    TABLE_RULE,
    SAPPHIRE,
    SKY,
    IMAGE_TITLE,
    AQUA,
    TEAL,
    MINT,
    GREEN,
    PEACH,
    CORAL,
    NIGHT_ACCENT,
    TIDE_SESSION,
    LOADED_SESSION_ICON,
];

fn icon_color(color: Color) -> Color {
    match ICON_RGB.iter().position(|&rgb| color == rgb) {
        Some(i) => Color::Indexed(ICON_BASE + i as u8),
        None => color,
    }
}

pub fn open_badge() -> Span<'static> {
    " OPEN "
        .fg(Color::from_u32(0x74d6c1))
        .bg(Color::from_u32(0x163830))
        .bold()
}

fn foreground(color: Color, is_tide: bool) -> Color {
    let (base, rgb) = match color {
        H1 => (SKY, 0xc0d9ff),
        H2 => (SKY, 0x95bffa),
        H3 => (SAPPHIRE, 0xe08ba0),
        H4 => (TEAL, 0xa8c8df),
        H5 => (SUBTEXT1, 0x94adca),
        H6 => (SUBTEXT0, 0x8ea7b8),
        STRONG => (Color::Reset, 0x74d6c1),
        INLINE_CODE => (AQUA, 0x22b0bf),
        WEB_LINK => (SAPPHIRE, 0x99c7fc),
        FILE_LINK => (SAPPHIRE, 0x85d6d0),
        PICTURE => (SAPPHIRE, 0xc6b6ef),
        LIST_MARKER => (AQUA, 0x84deaf),
        READING_HINT if !is_tide => return Color::Yellow,
        READING_HINT | LOW_CONTEXT => return PEACH,
        TASK_SUCCESS => return if is_tide { GREEN } else { Color::Green },
        TASK_FAILURE => return if is_tide { CORAL } else { Color::Red },
        TASK_DONE => return MINT,
        _ if is_tide => return tide(terminal(color)),
        _ => return color,
    };
    if is_tide { Color::from_u32(rgb) } else { base }
}

pub fn task_mark(done: bool, failed: bool) -> Span<'static> {
    if failed {
        "× ".fg(TASK_FAILURE)
    } else if done {
        "✓ ".fg(TASK_SUCCESS)
    } else {
        "• ".yellow()
    }
}

fn terminal(color: Color) -> Color {
    match color {
        Color::Reset => TEXT,
        Color::DarkGray => OVERLAY1,
        Color::Gray => SUBTEXT0,
        Color::Cyan => AQUA,
        Color::LightBlue | Color::Blue => SAPPHIRE,
        Color::LightGreen => MINT,
        Color::Green => GREEN,
        Color::LightYellow | Color::Yellow => PEACH,
        Color::LightRed | Color::Red => CORAL,
        other => other,
    }
}

fn tide(color: Color) -> Color {
    Color::from_u32(match color {
        TEXT => 0xcddae4,
        SUBTEXT1 => 0xb8ccdc,
        SUBTEXT0 => 0x89a1b6,
        OVERLAY1 => 0x607d92,
        TABLE_RULE => 0x415f73,
        SAPPHIRE => 0x83b5eb,
        SKY => 0x66d8ea,
        IMAGE_TITLE => 0xc7b4f5,
        AQUA => 0x7adbc6,
        TEAL => 0x82cfca,
        MINT => 0x84deaf,
        GREEN => 0x72d5ac,
        PEACH => 0xf2bd84,
        CORAL => 0xf08c93,
        _ => return color,
    })
}

pub fn apply_theme(buffer: &mut Buffer, theme: &str) {
    let plugins = plugins::PLUGINS.read().unwrap();
    let plugin = plugins.theme(theme);
    let theme = plugin.map_or(theme, |t| t.base);
    let background = plugin.and_then(|t| t.background).unwrap_or(Color::Reset);
    for cell in &mut buffer.content {
        if cell.symbol() == crate::graphics::ANCHOR
            || (cell.bg != Color::Reset && cell.symbol() == "▀")
        {
            continue;
        }
        if cell.bg == Color::Reset || theme == "plain" {
            cell.bg = background;
        }
        if let Color::Indexed(index @ ICON_BASE..) = cell.fg
            && let Some(&color) = ICON_RGB.get(usize::from(index - ICON_BASE))
            && theme != "plain"
        {
            cell.fg = color;
            continue;
        }
        if let Some(color) = plugin.and_then(|t| t.color(cell.fg, cell.symbol())) {
            cell.fg = color;
            continue;
        }
        let fg = foreground(cell.fg, theme == "tide");
        cell.fg = match theme {
            "tide" => fg,
            "night" => match fg {
                Color::Reset => Color::Rgb(192, 202, 245),
                Color::DarkGray => Color::Rgb(113, 124, 160),
                other => other,
            },
            "plain" => Color::Reset,
            _ => terminal(fg),
        }
    }
}

pub fn select_row(f: &mut Frame, area: Rect) {
    let area = area.intersection(f.area());
    if !area.is_empty() {
        f.buffer_mut().set_style(area, Style::new().bg(SELECT_BG));
    }
}

fn is_key_token(tok: &str, next: Option<&str>) -> bool {
    if tok == "/" {
        return matches!(next, Some("filter" | "search"));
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
            | "a"
            | "r"
            | "R"
            | "t"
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{interaction_tests::screen, state::State};
    use serde_json::json;

    fn cell<'a>(buffer: &'a Buffer, text: &str) -> &'a ratatui::buffer::Cell {
        buffer
            .content
            .iter()
            .find(|c| c.symbol() == text)
            .unwrap_or_else(|| panic!("missing {text}"))
    }

    #[test]
    fn cached_markdown_recolors_on_theme_change_and_restores_terminal() {
        let mut state = State::default();
        let mut head = json!({"session":true, "id":"chat"});
        let text = "# **一**\n## 二\n### 三 **级**\n#### 四\n##### 五\n###### 六\n\n正 **重** <b>粗</b> `码`\n\n- [**网**](https://example.org) [文](路径/lib.rs) [图](img.png) [远](https://example.org/p.JPG?q=1) ![缩](thumb.png)";
        state
            .receive(json!({"head":head, "commands":[], "rows":[{"kind":"markdown","text":text}]}))
            .unwrap();
        let original = screen(&mut state, 145, 35);
        assert_eq!(cell(&original, "重").fg, TEXT);
        assert_eq!(cell(&original, "码").fg, AQUA);
        for label in ["三", "文", "图", "网"] {
            assert_eq!(cell(&original, label).fg, SAPPHIRE);
        }
        for theme in ["tide", "plain", "night", "terminal"] {
            head["theme"] = json!(theme);
            state.receive(json!({"head":head, "commands":[]})).unwrap();
            let buf = screen(&mut state, 145, 35);
            assert!(
                buf.content
                    .iter()
                    .all(|c| !matches!(c.fg, Color::Indexed(_)))
            );
            match theme {
                "tide" => {
                    for (text, rgb) in [
                        ("一", 0xc0d9ff),
                        ("二", 0x95bffa),
                        ("三", 0xe08ba0),
                        ("级", 0xe08ba0),
                        ("四", 0xa8c8df),
                        ("五", 0x94adca),
                        ("六", 0x8ea7b8),
                        ("正", 0xcddae4),
                        ("重", 0x74d6c1),
                        ("粗", 0x74d6c1),
                        ("码", 0x22b0bf),
                        ("•", 0x84deaf),
                        ("网", 0x99c7fc),
                        ("文", 0x85d6d0),
                        ("路", 0x89a1b6),
                        ("图", 0xc6b6ef),
                        ("远", 0xc6b6ef),
                        ("缩", 0xc6b6ef),
                    ] {
                        assert_eq!(cell(&buf, text).fg, Color::from_u32(rgb), "{text}");
                    }
                    assert!(buf.content.iter().all(|c| c.bg == Color::Reset));
                    assert!(
                        cell(&buf, "网")
                            .modifier
                            .contains(Modifier::UNDERLINED | Modifier::BOLD)
                    );
                }
                "plain" => assert!(
                    buf.content
                        .iter()
                        .all(|c| c.fg == Color::Reset && c.bg == Color::Reset)
                ),
                "night" => assert_eq!(cell(&buf, "重").fg, Color::Rgb(192, 202, 245)),
                _ => assert_eq!(buf, original),
            }
        }
    }

    #[test]
    fn tide_keeps_terminal_reading_and_low_context_colors() {
        let mut state = State::default();
        state
            .receive(json!({
                "head":{"id":"a","session":true,"status":"Ready","context":{"used":91,"max":100},"weekly":{"left":7}},
                "commands":[]
            }))
            .unwrap();
        for theme in ["terminal", "tide"] {
            state.head["theme"] = json!(theme);
            state.draft.scroll = Some(0);
            let buf = screen(&mut state, 120, 20);
            assert_eq!(cell(&buf, "↑").fg, PEACH);
            assert_eq!(cell(&buf, "9").fg, PEACH);
            if theme == "tide" {
                assert_eq!(cell(&buf, "7").fg, Color::from_u32(0xf2bd84));
            }
        }
    }

    #[test]
    fn tide_matches_terminal_task_results_in_folded_and_expanded_views() {
        let mut state = State::default();
        state
            .receive(json!({
                "head":{"id":"tasks","session":true,"status":"Ready"},
                "commands":[], "rows":[
                    {"kind":"tool","text":"read","done":true},
                    {"kind":"plan","items":[{"status":"completed","content":"inspect"}]},
                    {"kind":"tool","text":"test","done":true,"failed":true}
                ]
            }))
            .unwrap();
        for expanded in [false, true] {
            state.expanded = expanded;
            for theme in ["terminal", "tide"] {
                state.head["theme"] = json!(theme);
                let buf = screen(&mut state, 100, 24);
                let checks: Vec<_> = buf
                    .content
                    .iter()
                    .filter(|c| c.symbol() == "✓")
                    .map(|c| c.fg)
                    .collect();
                assert_eq!(checks, [GREEN, MINT]);
                assert_eq!(cell(&buf, "×").fg, CORAL);
                if !expanded {
                    assert!(
                        buf.content
                            .iter()
                            .any(|c| c.symbol() == "f" && c.fg == CORAL)
                    );
                }
                if theme == "tide" {
                    assert_eq!(cell(&buf, "R").fg, Color::from_u32(0x84deaf));
                }
            }
        }
    }

    #[test]
    fn tide_separates_session_status_from_title_and_selection() {
        let mut state = State::default();
        state
            .receive(json!({
                "head":{"id":"chat","key":"a","session":true,"theme":"tide"},
                "commands":[], "recent":[
                    {"title":"当前","value":{"key":"a"}},
                    {"title":"后台","status":"active","value":{"key":"d"}},
                    {"title":"运行","status":"running","pinned":true,"value":{"key":"b"}},
                    {"title":"等待","status":"waiting","value":{"key":"c"}}
                ],
                "panel":"sessions"
            }))
            .unwrap();
        let buf = screen(&mut state, 144, 30);
        let active = cell(&buf, "当");
        assert_eq!(active.fg, TIDE_SESSION);
        assert_eq!(active.bg, SELECT_BG);
        assert!(active.modifier.contains(Modifier::BOLD));
        assert!(!active.modifier.contains(Modifier::UNDERLINED));
        let badge = &buf[(28, 2)];
        assert_eq!(badge.symbol(), "O");
        assert_eq!(badge.fg, Color::from_u32(0x74d6c1));
        assert_eq!(badge.bg, Color::from_u32(0x163830));
        let loaded: Vec<_> = buf.content.iter().filter(|c| c.symbol() == "󰸳").collect();
        assert_eq!(loaded.len(), 2);
        assert!(loaded.iter().all(|c| c.fg == Color::from_u32(0x14e4ff)));
        assert_eq!(cell(&buf, "后").fg, Color::from_u32(0xcddae4));
        for (icon, label, color) in [("", "运", 0x84deaf), ("󰏤", "等", 0xf2bd84)] {
            assert_eq!(cell(&buf, icon).fg, Color::from_u32(color));
            assert_eq!(cell(&buf, label).fg, Color::from_u32(0xcddae4));
            assert_eq!(cell(&buf, label).bg, Color::Reset);
        }
    }

    #[test]
    fn loaded_icons_in_session_pickers_do_not_recolor_the_title() {
        for table in [true, false] {
            let mut state = State::default();
            let rows = ["甲", "乙"].map(|name| {
                if table {
                    json!({"title": name, "status": "active"})
                } else {
                    json!({"label":format!("󰸳 {name}")})
                }
            });
            state
                .receive(json!({"head":{"id":"chat","theme":"tide"},"commands":[],
                "menu":{"id":4,"sessions":table,"title":"Switch session","rows":rows}}))
                .unwrap();
            let buf = screen(&mut state, 144, 30);
            let icons: Vec<_> = buf.content.iter().filter(|c| c.symbol() == "󰸳").collect();
            assert_eq!(icons.len(), 2);
            assert!(icons.iter().all(|c| c.fg == Color::from_u32(0x14e4ff)));
            let colors = if table {
                [0x83b5eb; 2]
            } else {
                [0x66d8ea, 0xcddae4]
            };
            assert_eq!(cell(&buf, "甲").fg, Color::from_u32(colors[0]));
            assert_eq!(cell(&buf, "乙").fg, Color::from_u32(colors[1]));
        }
    }

    #[test]
    fn open_badge_follows_the_session_not_the_agent_status_or_cursor() {
        use crate::interaction_tests::{press, rows};
        use crossterm::event::KeyCode::{Down, F};

        let mut state = State::default();
        let mut head = json!({"id":"chat","key":"a","session":true,"agentId":"test",
            "theme":"tide","status":"Working"});
        state
            .receive(json!({
                "head":head, "commands":[], "recent":[
                    {"title":"Agent","value":{"action":"agent","agent":"test"}},
                    {"title":"很长的中文会话标题","value":{"key":"a"}},
                    {"title":"Other","status":"active","value":{"key":"b"}}
                ]
            }))
            .unwrap();
        press(&mut state, F(2));
        press(&mut state, Down);
        let buf = screen(&mut state, 24, 10);
        let text = rows(&buf);
        assert_eq!(text.matches("OPEN").count(), 1);
        let open = text.lines().find(|s| s.contains("OPEN")).unwrap();
        assert!(open.contains("") && open.contains("很") && open.contains("…"));
        assert_eq!(cell(&buf, "很").bg, Color::Reset);
        assert_eq!(cell(&buf, "󰸳").bg, SELECT_BG);

        head["key"] = json!("b");
        state.receive(json!({"head":head,"commands":[]})).unwrap();
        let text = rows(&screen(&mut state, 144, 30));
        assert_eq!(text.matches("OPEN").count(), 1);
        assert!(
            text.lines()
                .any(|s| s.contains("Other") && s.contains("OPEN"))
        );
    }
}
