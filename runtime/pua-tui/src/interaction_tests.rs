use crate::state::State;
use crossterm::event::{
    Event, KeyCode, KeyCode::*, KeyEvent, KeyModifiers as M, MouseEvent, MouseEventKind,
};
use ratatui::{backend::TestBackend, prelude::*};
use serde_json::json;

fn screen(state: &mut State, w: u16, h: u16) -> Buffer {
    let mut term = Terminal::new(TestBackend::new(w, h)).unwrap();
    term.draw(|f| state.draw(f)).unwrap();
    term.backend().buffer().clone()
}

fn key(state: &mut State, c: char) {
    state.event(Event::Key(KeyEvent::new(Char(c), M::CONTROL)));
}

fn press(state: &mut State, code: KeyCode) {
    state.event(Event::Key(KeyEvent::new(code, M::NONE)));
}

fn rows(buf: &Buffer) -> String {
    buf.content
        .chunks(buf.area.width as usize)
        .map(|r| r.iter().map(|c| c.symbol()).collect::<String>())
        .collect::<Vec<_>>()
        .join("\n")
}

fn home() -> State {
    let mut state = State::default();
    let entries:Vec<_>=(0..55).map(|i|json!({"agent":"Codex","path":"/data/试验","title":format!("Title {i}"),"value":{"session":i.to_string(),"agent":"codex"}})).collect();
    let cmds: Vec<_> = (0..32)
        .map(|i| [format!("command{i}"), String::new()])
        .collect();
    state
        .receive(json!({"head":{"id":"home"},"commands":cmds,"recent":entries}))
        .unwrap();
    state
}

#[test]
fn sidebar_is_opt_in_and_slash_navigation_does_not_move_it() {
    let mut s = home();
    let start = screen(&mut s, 150, 29);
    assert!(!rows(&start).contains("Title 0"));
    assert_eq!(start[(0, 24)].symbol(), " ");
    assert_eq!(start[(1, 24)].symbol(), "─");
    assert_eq!(start[(149, 24)].symbol(), "─");
    press(&mut s, Enter);
    assert!(s.out.is_empty());
    press(&mut s, F(2));
    key(&mut s, 'n');
    assert!(rows(&screen(&mut s, 150, 29)).contains("›  Title 1"));
    press(&mut s, Char('h'));
    press(&mut s, Char('/'));
    let before = screen(&mut s, 150, 29);
    for _ in 0..26 {
        key(&mut s, 'n');
    }
    s.event(Event::Mouse(MouseEvent {
        kind: MouseEventKind::ScrollUp,
        column: 61,
        row: 7,
        modifiers: M::NONE,
    }));
    assert_eq!(s.selected, Some(25));
    let after = screen(&mut s, 150, 29);
    for y in 0..29 {
        for x in 0..37 {
            assert_eq!(before[(x, y)], after[(x, y)]);
        }
    }
    press(&mut s, BackTab);
    press(&mut s, Char('l'));
    assert_eq!(s.out.last().unwrap()["action"], "sessionOptions");
    assert_eq!(s.out.last().unwrap()["value"]["session"], "1");
    press(&mut s, Enter);
    assert_eq!(s.out.last().unwrap()["action"], "recent");
    assert_eq!(s.out.last().unwrap()["value"]["session"], "1");
}

#[test]
fn vim_navigation_preserves_draft_and_session_selection() {
    let mut s = home();
    for c in "hjkl".chars() {
        press(&mut s, Char(c));
    }
    press(&mut s, F(2));
    screen(&mut s, 145, 32);
    for c in "Ggjjk".chars() {
        press(&mut s, Char(c));
    }
    let mut entries = s.recent.clone();
    entries.reverse();
    s.receive(json!({"recent":entries})).unwrap();
    press(&mut s, F(3));
    let wide = rows(&screen(&mut s, 145, 32));
    assert!(
        wide.contains("Title 1")
            && wide.contains("Trajectory")
            && wide.contains("Info")
            && !wide.contains("Files")
    );
    for c in "jjl".chars() {
        press(&mut s, Char(c));
    }
    assert_eq!(s.out.last().unwrap()["name"], "trajectory");
    s.receive(json!({"menu":{"id":5,"rows":[{"label":"a"},{"label":"b"}]}}))
        .unwrap();
    press(&mut s, Char('j'));
    press(&mut s, Char('l'));
    assert_eq!(s.out.last().unwrap()["index"], 1);
    s.receive(json!({"dismiss":5})).unwrap();
    press(&mut s, Tab);
    press(&mut s, Enter);
    assert_eq!(s.out.last().unwrap()["value"]["session"], "1");
    assert_eq!(s.draft.edit.text, "hjkl");
    for w in [20, 53, 68, 96, 102, 180] {
        for h in [6, 12, 24, 48] {
            screen(&mut s, w, h);
            press(&mut s, BackTab);
            screen(&mut s, w, h);
            press(&mut s, Esc);
        }
    }
    assert_eq!(s.draft.edit.text, "hjkl");
}

#[test]
fn popup_borders_survive_wide_text_and_menu_selection() {
    let mut state = State::default();
    state
        .receive(json!({"head":{"id":"中文"},"commands":[],"recent":[{"title":"这".repeat(90)}]}))
        .unwrap();
    let mut term = Terminal::new(TestBackend::new(129, 24)).unwrap();
    term.draw(|f| state.draw(f)).unwrap();
    state.receive(json!({"menu":{"id":1,"title":"Choose agent","rows":[{"label":"Codex"},{"label":"中文"}]}})).unwrap();
    key(&mut state, 'n');
    assert_eq!(state.menu.as_ref().unwrap().select, 1);
    key(&mut state, 'p');
    assert_eq!(state.menu.as_ref().unwrap().select, 0);
    term.draw(|f| state.draw(f)).unwrap();
    let buf = term.backend().buffer();
    for y in 9..14 {
        assert_eq!(buf[(16, y)].symbol(), "│");
        assert_eq!(buf[(111, y)].symbol(), "│");
    }
}

#[test]
fn resume_refresh_preserves_the_filtered_target() {
    let mut state = State::default();
    let first = json!({"agent":"Codex","path":"/src","title":"First","value":{"session":"1"}});
    let next = json!({"agent":"Codex","path":"/src","title":"Second","value":{"session":"2"}});
    state
        .receive(
            json!({"menu":{"id":3,"sessions":true,"title":"Resume session","rows":[first,next]}}),
        )
        .unwrap();
    key(&mut state, 'n');
    state
        .receive(json!({"update":3,"sessionRows":[next,first]}))
        .unwrap();
    for (w, h) in [(20, 6), (52, 12), (195, 50)] {
        screen(&mut state, w, h);
    }
    state.event(Event::Key(KeyEvent::new(Enter, M::NONE)));
    assert_eq!(state.out[0]["value"]["session"], "2");
}

#[test]
fn sidebar_reflow_keeps_reading_anchor_and_avoids_replaying_tmux_history() {
    let mut s = State::default();
    s.transcript.tmux = true;
    let chat: Vec<_> = (0..40)
        .map(|i| json!({"kind":"user","text":format!("turn-{i} {}", "w".repeat(127))}))
        .collect();
    s.receive(json!({"head":{"id":"thread","session":true},"commands":[],"rows":chat}))
        .unwrap();
    screen(&mut s, 150, 30);
    s.transcript.history.clear();
    s.draft.scroll = Some(20);
    assert!(rows(&screen(&mut s, 150, 30)).contains("turn-10 "));
    press(&mut s, F(2));
    assert!(rows(&screen(&mut s, 150, 30)).contains("turn-10 "));
    assert!(!String::from_utf8_lossy(&s.transcript.history).contains("turn-25 "));
    press(&mut s, F(2));
    screen(&mut s, 150, 30);
    assert_eq!(s.draft.scroll, Some(20));
}

#[test]
fn tab_cycles_chat_and_every_open_sidebar_without_sending() {
    use crate::panels::Side::{Details, Sessions};
    let mut s = home();
    press(&mut s, Char('x'));
    press(&mut s, F(3));
    for expected in [None, Some(Details), None] {
        press(&mut s, Tab);
        assert_eq!(s.panels.focus, expected);
    }
    press(&mut s, F(2));
    for expected in [None, Some(Details), Some(Sessions)] {
        press(&mut s, Tab);
        assert_eq!(s.panels.focus, expected);
    }
    for expected in [Some(Details), None, Some(Sessions)] {
        press(&mut s, BackTab);
        assert_eq!(s.panels.focus, expected);
    }
    press(&mut s, Tab);
    assert_eq!(s.draft.edit.text, "x");
    assert!(s.out.iter().all(|event| event["ticket"].is_null()));
    key(&mut s, 's');
    assert_eq!(s.out.last().unwrap()["queue"], true);
}

#[test]
fn session_colors_survive_focus_and_separators_are_not_clickable() {
    let mut s = home();
    let controls: Vec<_> = ["host", "menu", "agent", "workspace", "new", "resume"]
        .iter()
        .map(|a| json!({"title":a,"value":{"action":a}}))
        .collect();
    let mut list = controls;
    for status in ["idle", "active", "running", "waiting"] {
        list.push(json!({"title":status,"status":status,"value":{"session":status}}));
    }
    s.receive(json!({"recent":list})).unwrap();
    press(&mut s, F(2));
    let buf = screen(&mut s, 152, 34);
    for y in [4, 6, 9] {
        assert_eq!(buf[(2, y)].symbol(), "─");
        s.event(Event::Mouse(MouseEvent {
            kind: MouseEventKind::Down(crossterm::event::MouseButton::Left),
            column: 4,
            row: y,
            modifiers: M::NONE,
        }));
        assert_eq!(s.out.len(), 1);
    }
    for (i, (icon, color)) in [
        ("", Color::Reset),
        ("󰍡", Color::LightBlue),
        ("󰐊", Color::Green),
        ("󰏤", Color::Green),
    ]
    .into_iter()
    .enumerate()
    {
        let y = 11 + i as u16 * 2;
        assert_eq!(buf[(3, y)].symbol(), icon);
        assert_eq!(buf[(5, y)].fg, color);
    }
    for h in 6..21 {
        press(&mut s, Char('g'));
        for _ in 0..10 {
            assert!(rows(&screen(&mut s, 85, h)).contains("› "));
            press(&mut s, Char('j'));
        }
    }
}

#[test]
fn live_status_echo_and_inline_details_follow_the_host() {
    let mut state = home();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;
    let mut head = json!({"id":"chat","agent":"Codex","session":true,"status":"Sending","since":now,
        "sending":[{"kind":"user","text":"Check now"}],
        "context":{"used":12345,"max":50000},"title":"Demo","model":"gpt",
        "stats":{"steps":4,"turns":3,"version":"1.2.3","files":2,"tokens":3200,"mode":"default"}});
    state.receive(json!({"head":head,"commands":[]})).unwrap();
    let sending = rows(&screen(&mut state, 110, 30));
    assert!(sending.contains("Check now") && sending.contains("Sending"));
    assert!(!sending.contains("esc to interrupt"));
    assert!(state.rows.is_empty());
    head["status"] = json!("Working");
    head["canStop"] = json!(true);
    head["sending"] = json!([]);
    head["since"] = json!(now - 62500);
    state.receive(json!({"head":head,"commands":[],"edits":[[0,{"kind":"user","text":"Check now"}],[1,{"kind":"tool","text":"Read file"}]]})).unwrap();
    press(&mut state, F(3));
    let working = rows(&screen(&mut state, 150, 30));
    assert_eq!(working.matches("Check now").count(), 1);
    for label in [
        "Working (1m",
        "esc to interrupt",
        "Turns",
        "Steps",
        "Files changed",
        "24%",
        "Workspace",
        "Permissions",
        "1.2.3",
    ] {
        assert!(working.contains(label), "{label}\n{working}");
    }
    assert!(working.contains("1 running") && !working.contains("Read file"));
    press(&mut state, Char('j'));
    assert_eq!(
        rows(&screen(&mut state, 150, 30))
            .matches("Read file")
            .count(),
        1
    );
    press(&mut state, Char('k'));
    for w in [20, 42, 68, 79, 102, 148] {
        for h in [6, 8, 18, 27] {
            screen(&mut state, w, h);
        }
    }
    head["status"] = json!("idle");
    head["since"] = json!(null);
    state.receive(json!({"head":head,"commands":[]})).unwrap();
    assert!(!rows(&screen(&mut state, 150, 30)).contains("esc to interrupt"));
}

#[test]
fn chat_has_a_one_cell_gutter_with_or_without_sidebars() {
    let mut s = home();
    s.receive(json!({"head":{"id":"chat","session":true,"status":"idle","diagnostics":2},"commands":[],"rows":[{"kind":"assistant","text":"First line"}]})).unwrap();
    for (toggle, left) in [
        (None, false),
        (Some(F(2)), true),
        (Some(F(3)), true),
        (Some(F(2)), false),
        (Some(F(3)), false),
    ] {
        if let Some(key) = toggle {
            press(&mut s, key);
        }
        let screen = screen(&mut s, 144, 29);
        let offset = if left { 36 } else { 0 };
        for (y, ch) in [(0, "P"), (1, "F"), (24, "─"), (25, "›")] {
            assert_eq!(screen[(offset, y)].symbol(), " ");
            assert_eq!(screen[(offset + 1, y)].symbol(), ch);
        }
        if toggle == Some(F(3)) && left {
            assert!(rows(&screen).contains("Diagnostics"));
        }
    }
}

#[test]
fn history_keeps_the_panels_styles_and_draft_but_only_expands_tools_on_request() {
    let mut s = home();
    s.transcript.tmux = true;
    s.transcript.dedicated = true;
    let mut messages = vec![
        json!({"kind":"assistant","text":"~~~diff\n+added\n~~~\n\n|Key|Value|\n|---|---|\n|A|B|"}),
        json!({"kind":"tool","text":"test\ncheck.lua","body":"stderr","failed":true,"done":true}),
        json!({"kind":"tool","text":"second command","done":true}),
        json!({"kind":"error","text":"Connection lost"}),
    ];
    messages.extend((0..50).map(|i| json!({"kind":"user","text":format!("question-{i}")})));
    s.receive(
        json!({"head":{"session":true,"id":"chat"},"commands":[["resume",""]],"rows":messages}),
    )
    .unwrap();
    press(&mut s, Char('/'));
    press(&mut s, F(2));
    press(&mut s, F(3));
    screen(&mut s, 160, 34);
    assert!(!String::from_utf8_lossy(&s.transcript.history).contains("stderr"));
    s.event(Event::Key(KeyEvent::new(F(12), M::CONTROL | M::SHIFT)));
    assert!(rows(&screen(&mut s, 160, 34)).contains("v tmux"));
    press(&mut s, PageUp);
    assert!(!rows(&screen(&mut s, 160, 34)).contains("question-49"));
    press(&mut s, Char('g'));
    let buf = screen(&mut s, 160, 34);
    let top = rows(&buf);
    for label in [
        "F2 Agents",
        "F3 Details",
        "2 tool calls · 1 failed",
        "Connection lost",
    ] {
        assert!(top.contains(label), "{label}");
    }
    assert!(!top.contains("check.lua") && !top.contains("stderr"));
    let fg = |c| {
        buf.content
            .iter()
            .find(|cell| cell.symbol() == c)
            .unwrap()
            .fg
    };
    assert_eq!(fg("╭"), Color::Rgb(122, 162, 247));
    assert_eq!(fg("┼"), Color::Rgb(77, 193, 186));
    assert_eq!(fg("+"), Color::Green);
    key(&mut s, 't');
    let expanded = rows(&screen(&mut s, 160, 34));
    assert!(expanded.contains("check.lua") && expanded.contains("stderr"));
    assert!(String::from_utf8_lossy(&s.transcript.history).contains("stderr"));
    key(&mut s, 't');
    assert!(!rows(&screen(&mut s, 160, 34)).contains("stderr"));
    assert!(!String::from_utf8_lossy(&s.transcript.history).contains("stderr"));
    press(&mut s, Char('q'));
    assert_eq!(s.draft.edit.text, "/");
    assert!(s.draft.scroll.is_none() && !s.reading);
    assert!(rows(&screen(&mut s, 160, 34)).contains("question-49"));
}
