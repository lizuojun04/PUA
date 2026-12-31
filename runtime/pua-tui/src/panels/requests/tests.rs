use crate::{
    interaction_tests::{press, rows, screen},
    state::State,
};
use crossterm::event::{
    Event, KeyCode::*, KeyEvent, KeyModifiers, MouseButton, MouseEvent, MouseEventKind,
};
use serde_json::{Value, json};

fn refresh(s: &mut State, requests: Value) {
    s.receive(json!({"head":{"id":"demo","session":true,"key":"one","title":"Test","requests":requests},"commands":[]})).unwrap();
}

fn click(s: &mut State, column: u16, row: u16) {
    s.event(Event::Mouse(MouseEvent {
        kind: MouseEventKind::Down(MouseButton::Left),
        column,
        row,
        modifiers: KeyModifiers::NONE,
    }));
}

#[test]
fn pending_requests_follow_ids_and_leave_the_prompt_alone() {
    let mut s = State::default();
    let items = json!([{"id":"q","title":"**Choose**\n\u{0060}mode\u{0060}"},{"id":"q2","title":"[Target](https://example.com) 是否同时部署到多台主机并继续验证？"},{"id":"p","title":"Run shell","approval":true}]);
    refresh(&mut s, items.clone());
    s.event(Event::Paste("my draft".into()));
    let chat = rows(&screen(&mut s, 144, 25));
    assert!(
        chat.contains("3 pending requests · 2 questions · 1 approval")
            && chat.contains("Ctrl+Y answer   F3 details"),
        "{chat}"
    );
    let bar = s.panels.request_bar;
    click(&mut s, bar.x + 3, bar.y);
    assert_eq!(
        s.out.pop().unwrap(),
        json!({"action":"answer","draft":"demo","requestId":"q"})
    );
    click(&mut s, bar.right() - 5, bar.y);
    let panel = rows(&screen(&mut s, 144, 40));
    for text in [
        "Pending requests · 3",
        "󰘥 Question · Choose mode",
        "󰘥 Question · Target",
        "…",
        "󰒃 Approval · Run shell",
    ] {
        assert!(panel.contains(text), "{text}\n{panel}");
    }
    assert!(!panel.contains("https://"));
    let details: Vec<_> = panel
        .lines()
        .map(|line| line.rsplit('│').next().unwrap().trim())
        .collect();
    assert!(details[18].starts_with("Version"));
    assert_eq!(details[19], "─".repeat(33));
    assert_eq!(details[20], "Pending requests · 3");
    assert_eq!(details[23], "󰒃 Approval · Run shell");
    assert!(details[24].is_empty());
    assert!(details[39].contains("j/k move"));
    press(&mut s, Char('j'));
    refresh(&mut s, json!([items[1], items[2]]));
    press(&mut s, Enter);
    assert_eq!(s.out.pop().unwrap()["requestId"], "q2");
    let panel = rows(&screen(&mut s, 144, 25));
    let row = panel
        .lines()
        .position(|l| l.contains("Approval · Run shell"))
        .unwrap();
    click(&mut s, 130, row as u16);
    assert_eq!(s.out.pop().unwrap()["requestId"], "p");
    refresh(&mut s, json!([items[2]]));
    let solo = rows(&screen(&mut s, 144, 25));
    assert!(
        solo.lines()
            .nth(21)
            .unwrap()
            .contains("Approval · Run shell")
    );
    assert!(solo.contains("1 pending request · 1 approval") && !solo.contains("0 question"));
    s.event(Event::Key(KeyEvent::new(Char('y'), KeyModifiers::CONTROL)));
    assert_eq!(s.out.pop().unwrap()["requestId"], "p");
    refresh(&mut s, json!([]));
    let done = rows(&screen(&mut s, 144, 25));
    assert!(!done.to_lowercase().contains("pending request"));
    assert_eq!(s.draft.edit.text, "my draft");
    press(&mut s, Enter);
    assert_eq!(s.out.pop().unwrap()["name"], "status");
}

#[test]
fn pending_group_follows_the_last_visible_detail_on_both_tabs() {
    let mut s = State::default();
    refresh(&mut s, json!([{"id":"q","title":"Choose"}]));
    s.head["diagnostics"] = json!(1);
    press(&mut s, F(3));
    for previous in ["Diagnostics", "No tool calls"] {
        let panel = rows(&screen(&mut s, 144, 40));
        let mut lines = panel
            .lines()
            .map(|line| line.rsplit('│').next().unwrap().trim());
        assert!(lines.any(|line| line.starts_with(previous)), "{panel}");
        assert_eq!(lines.next().unwrap(), "─".repeat(33));
        assert_eq!(lines.next().unwrap(), "Pending requests · 1");
        assert_eq!(lines.next().unwrap(), "󰘥 Question · Choose");
        press(&mut s, Char('k'));
    }
}

#[test]
fn narrow_bars_remapped_keys_and_long_queues_remain_reachable() {
    let mut s = State::default();
    let items = (1..=19)
        .map(|id| json!({"id":id,"title":format!("Item {id}")}))
        .collect();
    refresh(&mut s, Value::Array(items));
    for (w, h) in [(20, 6), (38, 10), (87, 13), (144, 20)] {
        let chat = rows(&screen(&mut s, w, h));
        assert!(chat.contains("Ctrl+Y"), "{chat}");
        press(&mut s, F(3));
        let panel = rows(&screen(&mut s, w, h));
        assert!(panel.contains("Item 1"), "{panel}");
        press(&mut s, End);
        let last = rows(&screen(&mut s, w, h));
        assert!(last.contains("Item 19"), "{last}");
        press(&mut s, Enter);
        assert_eq!(s.out.pop().unwrap()["requestId"], 19);
        press(&mut s, F(3));
    }
    s.head["keys"] = json!({"ctrl+b":"answer"});
    let chat = rows(&screen(&mut s, 84, 19));
    assert!(chat.contains("Ctrl+B answer") && !chat.contains("Ctrl+Y"));
    s.head["keys"] = json!({});
    assert!(rows(&screen(&mut s, 84, 19)).contains("/pua:answer"));
}

#[test]
fn escape_only_returns_non_secret_request_drafts() {
    for secret in [false, true] {
        let mut s = State::default();
        s.receive(json!({"menu":{"id":1,"input":true,"keepDraft":true,"secret":secret,"title":"Queued question"}})).unwrap();
        s.event(Event::Paste("partially typed".into()));
        press(&mut s, Esc);
        let result = s.out.pop().unwrap();
        assert_eq!(result["cancel"], true);
        assert_eq!(
            result["draft"].as_str(),
            (!secret).then_some("partially typed")
        );
    }
}
