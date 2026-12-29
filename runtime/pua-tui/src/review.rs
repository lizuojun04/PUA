use crossterm::event::{Event, KeyCode::*, KeyEventKind, KeyModifiers as M};
use serde_json::{Value, json};

pub fn handle(event: &Event, menu: &Value, out: &mut Vec<Value>) -> bool {
    let Event::Key(k) = event else { return false };
    let Some(mode) = menu["review"].as_str() else {
        return false;
    };
    if k.kind == KeyEventKind::Release || k.modifiers.intersects(M::CONTROL | M::ALT) {
        return true;
    }
    let id = &menu["id"];
    let step = match k.code {
        Char('q') | Esc => {
            out.push(json!({"id":id,"cancel":true}));
            return true;
        }
        Char('R') => "refresh",
        _ if mode == "empty" => return true,
        Char('a') if matches!(mode, "open" | "decide") => "approve",
        Char('r') if matches!(mode, "open" | "decide") => "reject",
        Char('c') if matches!(mode, "open" | "sent") => "comment",
        Char('n') => "next",
        Char('p') => "previous",
        Char('t') | Enter => "list",
        Char('j' | 'k' | 'g' | 'G' | '+' | '-' | '=' | '0' | '1')
        | Up
        | Down
        | Left
        | Right
        | PageUp
        | PageDown => return false,
        _ => return true,
    };
    out.push(json!({"id":id,"step":step}));
    true
}

pub fn hint(mode: &str, width: u16) -> &'static str {
    match mode {
        "empty" => "R refresh  q back",
        "read" => "p/n switch  t list  R refresh  q back",
        "decide" => "a approve  r reject  p/n switch  t list  q back",
        "sent" => "c comment  p/n switch  t list  R refresh  q back",
        _ if width < 62 => "a approve  r reject  c comment  p/n switch  q back",
        _ if width < 78 => "a approve  r reject  c comment  p/n switch  t list  q back",
        _ => "a approve  r reject  c comment  p/n switch  t list  R refresh  q back",
    }
}

#[cfg(test)]
mod tests {
    use crate::{
        interaction_tests::{press, rows, screen},
        state::State,
    };
    use crossterm::event::KeyCode::Char;
    use serde_json::json;

    #[test]
    fn artifact_review_uses_the_full_view_and_gates_actions() {
        let mut state = State::default();
        for mode in ["open", "sent", "empty"] {
            state
                .receive(
                    json!({"menu":{"id":17,"title":"Artifact review","review":mode,
                "view":{"kind":"markdown","text":"# Test plan\n\nFollow up"}}}),
                )
                .unwrap();
            let text = rows(&screen(&mut state, 105, 24));
            assert!(
                text.contains("Test plan") && !text.contains("Ask anything"),
                "{text}"
            );
            assert_eq!(text.contains("a approve"), mode == "open");
            assert_eq!(text.contains("c comment"), mode != "empty");
            for (key, step) in [
                ('a', "approve"),
                ('r', "reject"),
                ('c', "comment"),
                ('p', "previous"),
                ('n', "next"),
                ('t', "list"),
                ('R', "refresh"),
            ] {
                state.out.clear();
                press(&mut state, Char(key));
                if key == 'R' || (mode != "empty" && (mode == "open" || !matches!(key, 'a' | 'r')))
                {
                    assert_eq!(state.out, vec![json!({"id":17,"step":step})]);
                } else {
                    assert!(state.out.is_empty());
                }
            }
            press(&mut state, Char('q'));
            assert_eq!(state.out.last(), Some(&json!({"id":17,"cancel":true})));
        }
    }
}
