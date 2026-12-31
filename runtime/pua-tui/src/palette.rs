use ratatui::prelude::*;
mod plugins;
pub use plugins::Icons;
pub use pt_render::theme::*;
pub const SELECT_BG: Color = Color::from_u32(0x112533);

pub const READING_HINT: Color = Color::Indexed(240);
pub const LOW_CONTEXT: Color = Color::Indexed(241);
pub const TASK_SUCCESS: Color = Color::Indexed(242);
pub const TASK_FAILURE: Color = Color::Indexed(243);
pub const TIDE_SESSION: Color = Color::from_u32(0xe0efff);
pub const LOADED_SESSION_ICON: Color = Color::from_u32(0x14e4ff);

pub fn open_badge() -> Span<'static> {
    " OPEN "
        .fg(Color::from_u32(0x74d6c1))
        .bg(Color::from_u32(0x163830))
        .bold()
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

pub fn apply(buffer: &mut Buffer, plugins: &pt_render::Plugins) {
    let base = plugins.base_theme();
    plugins.apply_cells_with(&mut buffer.content, |fg| {
        let (role, default) = match fg {
            TIDE_SESSION => (TEXT, fg),
            LOADED_SESSION_ICON => (SKY, fg),
            READING_HINT | LOW_CONTEXT => (
                PEACH,
                if fg == READING_HINT && base == "night" {
                    Color::Yellow
                } else {
                    PEACH
                },
            ),
            TASK_SUCCESS => (GREEN, if base == "night" { Color::Green } else { GREEN }),
            TASK_FAILURE => (CORAL, if base == "night" { Color::Red } else { CORAL }),
            _ => return None,
        };
        Some(
            plugins
                .color_override(role, "")
                .unwrap_or(if base == "plain" {
                    Color::Reset
                } else {
                    default
                }),
        )
    });
}

#[cfg(test)]
pub fn apply_theme(buffer: &mut Buffer, name: &str) {
    apply(buffer, &pt_render::Plugins::theme(name));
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
            | "p"
            | "d"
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
            | "gg/G"
            | "zz"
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
            let mut head = state.head.clone();
            head["theme"] = json!(theme);
            state.receive(json!({"head":head,"commands":[]})).unwrap();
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
                let mut head = state.head.clone();
                head["theme"] = json!(theme);
                state.receive(json!({"head":head,"commands":[]})).unwrap();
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
