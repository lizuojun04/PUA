use super::*;
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::{LazyLock, RwLock},
};

#[derive(Default, PartialEq)]
pub(super) struct Plugins {
    theme: Option<Theme>,
    code: HashMap<String, (String, Color)>,
    sessions: HashMap<String, String>,
    agents: HashMap<String, String>,
}

#[derive(PartialEq)]
pub(super) struct Theme {
    id: String,
    pub base: &'static str,
    foreground: HashMap<Color, Color>,
    border: Option<Color>,
    pub background: Option<Color>,
}

fn rgb(value: &Value) -> Option<Color> {
    let hex = value.as_str()?.strip_prefix('#')?;
    if hex.len() != 6 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    u32::from_str_radix(hex, 16).ok().map(Color::from_u32)
}

fn glyph(value: &Value) -> Option<&str> {
    value
        .as_str()
        .filter(|s| !s.trim().is_empty() && !s.contains(char::is_control))
}

impl Theme {
    fn parse(id: &str, theme: &Value) -> Option<Self> {
        let base = match theme["base"].as_str() {
            Some("terminal") => "terminal",
            Some("night") => "night",
            Some("plain") => "plain",
            _ => "tide",
        };
        let colors = &theme["colors"];
        let mut foreground = HashMap::new();
        let slots: &[(&str, &[Color])] = &[
            ("h1", &[H1]),
            ("h2", &[H2]),
            ("h3", &[H3]),
            ("h4", &[H4]),
            ("h5", &[H5]),
            ("h6", &[H6]),
            ("bold", &[STRONG]),
            ("code", &[INLINE_CODE]),
            ("link", &[WEB_LINK]),
            ("path", &[FILE_LINK]),
            ("image", &[PICTURE, IMAGE_TITLE]),
            ("text", &[TEXT, TIDE_SESSION]),
            ("muted", &[SUBTEXT0, SUBTEXT1, OVERLAY1]),
            (
                "accent",
                &[SKY, NIGHT_ACCENT, SAPPHIRE, AQUA, TEAL, LOADED_SESSION_ICON],
            ),
            ("success", &[MINT, GREEN, TASK_SUCCESS, TASK_DONE]),
            ("error", &[CORAL, TASK_FAILURE]),
            ("border", &[TABLE_RULE]),
        ];
        for &(name, targets) in slots {
            if let Some(color) = rgb(&colors[name]) {
                foreground.extend(targets.iter().map(|&target| (target, color)));
            }
        }
        let background = rgb(&colors["background"]);
        if foreground.is_empty() && background.is_none() {
            return None;
        }
        Some(Self {
            id: id.to_owned(),
            base,
            foreground,
            border: rgb(&colors["border"]),
            background,
        })
    }

    pub fn color(&self, fg: Color, symbol: &str) -> Option<Color> {
        // Borders share their default foreground with labels and dimmed text.
        if self.border.is_some()
            && matches!(
                fg,
                Color::DarkGray | OVERLAY1 | SAPPHIRE | SKY | NIGHT_ACCENT
            )
            && symbol.starts_with(|c| ('\u{2500}'..='\u{257f}').contains(&c))
        {
            return self.border;
        }
        self.foreground.get(&terminal(fg)).copied()
    }
}

impl Plugins {
    fn resolve(manifests: &Value, selected: &str) -> Self {
        let mut plugins = Self::default();
        // The client loader validates v1 manifests and rejects duplicate IDs.
        let mut installed: Vec<_> = manifests
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|p| Some((p["id"].as_str()?, p)))
            .collect();
        plugins.theme = installed
            .iter()
            .find(|(id, _)| *id == selected)
            .and_then(|(id, p)| Theme::parse(id, &p["theme"]));
        installed.sort_unstable_by_key(|&(id, _)| (plugins.theme(id).is_some(), id));
        for (_, plugin) in installed {
            let icons = &plugin["icons"];
            for (lang, mark) in icons["code"].as_object().into_iter().flatten() {
                if let (Some(icon), Some(color)) = (glyph(&mark["glyph"]), rgb(&mark["color"])) {
                    plugins.code.insert(
                        lang.to_ascii_lowercase(),
                        (icon.to_owned(), icon_color(color)),
                    );
                }
            }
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

    pub fn theme(&self, id: &str) -> Option<&Theme> {
        self.theme.as_ref().filter(|t| t.id == id)
    }
}

pub(super) static PLUGINS: LazyLock<RwLock<Plugins>> = LazyLock::new(RwLock::default);

pub fn configure_plugins(manifests: &Value, selected: &str) -> bool {
    let next = Plugins::resolve(manifests, selected);
    let mut current = PLUGINS.write().unwrap();
    if *current == next {
        return false;
    }
    *current = next;
    true
}

pub fn base_theme(theme: &Value) -> &str {
    let id = theme.as_str().unwrap_or_default();
    PLUGINS.read().unwrap().theme(id).map_or(id, |t| t.base)
}

pub fn code_icon(language: &str) -> Option<(String, Color)> {
    PLUGINS.read().unwrap().code.get(language).cloned()
}

pub fn session_icon(status: &str) -> Option<String> {
    PLUGINS.read().unwrap().sessions.get(status).cloned()
}

pub fn agent_icon(id: &Value) -> Option<String> {
    PLUGINS.read().unwrap().agents.get(id.as_str()?).cloned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        interaction_tests::{rows, screen},
        rich,
        state::State,
    };
    use serde_json::json;

    #[test]
    fn icon_packs_layer_by_id_then_selected_theme() {
        // A head change in any other State test would reset the workers' palette.
        const ISOLATED: &str = "PUA_TUI_PALETTE_TEST";
        if std::env::var_os(ISOLATED).is_none() {
            let status = std::process::Command::new(std::env::current_exe().unwrap())
                .arg("--exact")
                .arg(std::thread::current().name().unwrap())
                .env(ISOLATED, "1")
                .status()
                .unwrap();
            assert!(status.success());
            return;
        }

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
        assert!(!configure_plugins(&json!([packs[1], packs[0]]), "terminal"));

        head.as_object_mut().unwrap().remove("plugins");
        head["theme"] = json!("a");
        state.receive(json!({"head":head, "commands":[]})).unwrap();
        assert_eq!(base_theme(&head["theme"]), "night");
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
        std::thread::spawn(|| {
            let code = rich::code_block("true", "bash", 80);
            assert_eq!(code[0].spans[1].content, "λ bash");
        })
        .join()
        .unwrap();

        head["plugins"] = json!([]);
        state.receive(json!({"head":head, "commands":[]})).unwrap();
        let original = rows(&screen(&mut state, 144, 32));
        assert!(original.contains(" BASH") && original.contains("󰸳 Live"));
        assert!(!configure_plugins(&Value::Null, "a"));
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
        let plugins = Plugins::resolve(&packs, "b");
        assert_eq!(plugins.sessions["active"], "A");
        assert_eq!(plugins.sessions.len(), 1);
        assert!(plugins.agents.is_empty() && plugins.code.is_empty());
        let theme = plugins.theme("b").unwrap();
        assert_eq!(theme.base, "tide");
        assert_eq!(theme.background, Some(Color::from_u32(0x102030)));
        assert_eq!(theme.color(Color::Reset, "x"), None);
        for (slot, symbol, rgb) in [
            (Color::DarkGray, "─", 0xfedcba),
            (TABLE_RULE, "│", 0xfedcba),
            (Color::DarkGray, "x", 0x111111),
            (H1, "x", 0x222222),
            (TASK_FAILURE, "×", 0x333333),
            (Color::Green, "+", 0x444444),
        ] {
            assert_eq!(theme.color(slot, symbol), Some(Color::from_u32(rgb)));
        }
    }
}
