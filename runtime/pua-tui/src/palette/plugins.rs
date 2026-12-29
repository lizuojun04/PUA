use serde_json::Value;
use std::collections::HashMap;
#[derive(Default, PartialEq)]
pub struct Icons {
    pub sessions: HashMap<String, String>,
    agents: HashMap<String, String>,
}
fn glyph(value: &Value) -> Option<&str> {
    value
        .as_str()
        .filter(|s| !s.trim().is_empty() && !s.contains(char::is_control))
}

impl Icons {
    pub fn resolve(manifests: &Value, selected: &str) -> Self {
        let mut plugins = Self::default();
        let mut installed: Vec<_> = manifests
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|p| Some((p["id"].as_str()?, p)))
            .collect();
        installed.sort_unstable_by_key(|&(id, _)| (id == selected, id));
        for (_, plugin) in installed {
            let icons = &plugin["icons"];
            for (key, target) in [
                ("sessions", &mut plugins.sessions),
                ("agents", &mut plugins.agents),
            ] {
                for (name, value) in icons[key].as_object().into_iter().flatten() {
                    if let Some(icon) = glyph(value) {
                        target.insert(name.clone(), icon.to_owned());
                    }
                }
            }
        }
        plugins
    }

    pub fn agent_icon(&self, id: &Value) -> Option<String> {
        self.agents.get(id.as_str()?).cloned()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use crate::palette::*;
    use crate::{
        interaction_tests::{rows, screen},
        state::State,
    };
    use serde_json::json;

    #[test]
    fn icon_packs_layer_by_id_then_selected_theme() {
        let packs = json!([
            {"id":"z", "icons":{
                "code":{"Bash":{"glyph":"Z","color":"#12Cc00"}},
                "sessions":{"active":"★","idle":"○"}, "agents":{"acp:xyz":"ζ"}
            }},
            {"id":"a", "theme":{"base":"night","colors":{"h1":"#ABCDEF","background":"#111111","accent":"#557799"}}, "icons":{
                "code":{"bash":{"glyph":"λ","color":"#52BDFF"}},
                "sessions":{"active":"●","running":"▶"}, "agents":{"acp:xyz":"α"}
            }}
        ]);
        let mut state = State::default();
        let mut head = json!({"id":"chat","session":true,"agentId":"acp:xyz","theme":"terminal"});
        head["plugins"] = packs.clone();
        state
            .receive(json!({
                "head":head, "commands":[], "panel":"sessions",
                "recent":[
                    {"title":"Test","value":{"action":"agent","agent":"acp:xyz"}},
                    {"title":"Live","status":"active"}, {"title":"Busy","status":"running"},
                    {"title":"Idle","status":"idle"}
                ],
                "rows":[{"kind":"markdown","text":"# 标\n\n~~~BASH\necho hello\n~~~"}]
            }))
            .unwrap();
        let first = rows(&screen(&mut state, 144, 32));
        for label in ["Z BASH", "ζ Test", "★ Live", "▶ Busy", "○ Idle"] {
            assert!(first.contains(label), "{first}");
        }
        assert!(state.icons == Icons::resolve(&json!([packs[1], packs[0]]), "terminal"));

        head.as_object_mut().unwrap().remove("plugins");
        head["theme"] = json!("a");
        state.receive(json!({"head":head, "commands":[]})).unwrap();
        assert_eq!(state.transcript.renderer.plugins().base_theme(), "night");
        let frame = screen(&mut state, 144, 32);
        let selected = rows(&frame);
        for label in ["λ BASH", "α Test", "● Live", "▶ Busy", "○ Idle"] {
            assert!(selected.contains(label), "{selected}");
        }
        let heading = frame.content.iter().find(|c| c.symbol() == "标").unwrap();
        assert_eq!(heading.fg, Color::from_u32(0xabcdef));
        assert_eq!(heading.bg, Color::from_u32(0x111111));
        let icon = frame.content.iter().find(|c| c.symbol() == "λ").unwrap();
        assert_eq!(icon.fg, Color::from_u32(0x52bdff));
        let renderer = state.transcript.renderer.clone();
        std::thread::spawn(move || {
            let code = renderer.code_block("true", "bash", 80);
            assert_eq!(code[0].spans[1].content, "λ bash");
        })
        .join()
        .unwrap();

        head["plugins"] = json!([]);
        state.receive(json!({"head":head, "commands":[]})).unwrap();
        let original = rows(&screen(&mut state, 144, 32));
        assert!(original.contains(" BASH") && original.contains("󰸳 Live"));
        assert!(state.icons == Icons::default());
    }

    #[test]
    fn invalid_entries_do_not_replace_valid_icons_or_colors() {
        let packs = json!([
            {"id":"a","icons":{"sessions":{"active":"A"}}},
            {"id":"b","icons":{"sessions":{"active":"\u{1b}[2J","idle":" "},
                "code":{"c":{"glyph":"C","color":"#+12345"}},"agents":{"x":"bad\ntext"}},
             "theme":{"colors":{"text":"#fff","background":"#102030","border":"#fedcba",
                "muted":"#111111","h1":"#222222","error":"#333333","success":"#444444"}}}
        ]);
        let plugins = Icons::resolve(&packs, "b");
        assert_eq!(plugins.sessions["active"], "A");
        assert_eq!(plugins.sessions.len(), 1);
        assert!(plugins.agents.is_empty());
        let theme = pt_markdown::Plugins::new(&packs, "b");
        assert_eq!(theme.base_theme(), "tide");
        assert_eq!(theme.color_override(Color::Reset, "x"), None);
        let mut buffer = Buffer::empty(Rect::new(0, 0, 1, 1));
        buffer.content[0].set_fg(TASK_FAILURE);
        apply(&mut buffer, &theme);
        assert_eq!(buffer.content[0].bg, Color::from_u32(0x102030));
        assert_eq!(buffer.content[0].fg, Color::from_u32(0x333333));
        for (slot, symbol, rgb) in [
            (Color::DarkGray, "─", 0xfedcba),
            (TABLE_RULE, "│", 0xfedcba),
            (Color::DarkGray, "x", 0x111111),
            (H1, "x", 0x222222),
            (CORAL, "×", 0x333333),
            (Color::Green, "+", 0x444444),
        ] {
            assert_eq!(
                theme.color_override(slot, symbol),
                Some(Color::from_u32(rgb))
            );
        }
    }
}
