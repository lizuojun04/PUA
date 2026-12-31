use crate::state::State;
use crossterm::event::{
    Event, KeyCode, KeyCode::*, KeyEvent, KeyModifiers as M, MouseEvent, MouseEventKind,
};
use ratatui::{backend::TestBackend, prelude::*};
use serde_json::json;

pub(crate) fn screen(state: &mut State, w: u16, h: u16) -> Buffer {
    let mut term = Terminal::new(TestBackend::new(w, h)).unwrap();
    term.draw(|f| state.draw(f)).unwrap();
    term.backend().buffer().clone()
}

fn key(state: &mut State, c: char) {
    state.event(Event::Key(KeyEvent::new(Char(c), M::CONTROL)));
}

pub(crate) fn press(state: &mut State, code: KeyCode) {
    state.event(Event::Key(KeyEvent::new(code, M::NONE)));
}

pub(crate) fn rows(buf: &Buffer) -> String {
    buf.content
        .chunks(buf.area.width as usize)
        .map(|r| r.iter().map(|c| c.symbol()).collect::<String>())
        .collect::<Vec<_>>()
        .join("\n")
}

fn assert_shortcut(buf: &Buffer, hint: &str) {
    let cells = buf
        .content
        .chunks(buf.area.width as usize)
        .flat_map(|row| row.windows(hint.len()))
        .find(|w| w.iter().map(|c| c.symbol()).collect::<String>() == hint)
        .unwrap_or_else(|| panic!("missing shortcut {hint}"));
    for cell in &cells[..hint.find(' ').unwrap()] {
        assert_eq!(cell.fg, crate::palette::SKY, "{hint}");
        assert!(
            cell.modifier.contains(ratatui::style::Modifier::BOLD),
            "{hint}"
        );
    }
}

fn home() -> State {
    let mut state = State::default();
    let entries:Vec<_>=(0..55).map(|i|json!({"agent":"Codex","path":"/data/试验","title":format!("Title {i}"),"value":{"session":i.to_string(),"agent":"codex"}})).collect();
    let cmds: Vec<_> = (0..32)
        .map(|i| [format!("command{i}"), String::new(), "pua".into()])
        .collect();
    state
        .receive(json!({"head":{"id":"home"},"commands":cmds,"recent":entries}))
        .unwrap();
    state
}

#[test]
fn home_opens_the_session_panel_with_keyboard_focus() {
    let mut s = home();
    s.receive(json!({"panel":"sessions"})).unwrap();
    let text = rows(&screen(&mut s, 150, 30));
    assert!(text.contains("Title 0") && text.contains("Ask anything"));
    assert!(matches!(
        s.panels.focus,
        Some(crate::panels::Side::Sessions)
    ));
    press(&mut s, Tab);
    assert!(s.panels.focus.is_none());
}

#[test]
fn prompt_shortcuts_share_one_color_and_weight() {
    let buf = screen(&mut home(), 100, 25);
    let row = buf
        .content
        .chunks(100)
        .find(|row| {
            row.iter()
                .map(|c| c.symbol())
                .collect::<String>()
                .contains("Ask anything")
        })
        .unwrap();
    for key in ["@", "$", "!", "/"] {
        let cell = row.iter().find(|cell| cell.symbol() == key).unwrap();
        assert_eq!(cell.fg, crate::palette::AQUA, "{key}");
        assert!(
            cell.modifier.contains(ratatui::style::Modifier::BOLD),
            "{key}"
        );
    }
}

#[test]
fn image_gallery_zooms_resets_and_navigates_without_editing_the_draft() {
    let mut s = home();
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
    s.receive(json!({"menu":{"id":33,"gallery":true,"view":{"kind":"image","text":png}}}))
        .unwrap();
    for (key, label) in [('1', "100%"), ('+', "125%"), ('-', "100%"), ('0', "Fit")] {
        press(&mut s, Char(key));
        assert!(rows(&screen(&mut s, 110, 25)).contains(label));
    }
    let buf = screen(&mut s, 80, 25);
    for hint in [
        "+/- zoom",
        "c copy",
        "0 fit",
        "1 actual",
        "hjkl pan",
        "p/n switch",
        "q/m back",
    ] {
        assert_shortcut(&buf, hint);
    }
    for width in [32, 48, 64] {
        assert_shortcut(&screen(&mut s, width, 20), "q/m back");
    }
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop(), Some(json!({"id":33,"step":"copy"})));
    for key in [Left, Right, Esc, Enter] {
        press(&mut s, key);
        assert!(s.out.is_empty());
    }
    for (key, step) in [(Char('p'), -1), (Char('n'), 1)] {
        press(&mut s, key);
        assert_eq!(s.out.pop(), Some(json!({"id":33,"step":step})));
    }
    press(&mut s, Char('q'));
    assert_eq!(s.out.pop(), Some(json!({"id":33,"cancel":true})));
    s.receive(json!({"menu":{"id":34,"view":{"kind":"image","text":png}}}))
        .unwrap();
    assert!(!rows(&screen(&mut s, 80, 25)).contains("p/n"));
    press(&mut s, Char('p'));
    press(&mut s, Char('n'));
    assert!(s.out.is_empty());
    press(&mut s, Char('m'));
    assert_eq!(s.out.pop(), Some(json!({"id":34,"cancel":true})));
    assert!(s.draft.edit.text.is_empty());
}

#[test]
fn sidebar_toggle_and_slash_navigation_are_independent() {
    let mut s = home();
    let start = screen(&mut s, 150, 29);
    assert!(!rows(&start).contains("Title 0"));
    assert_eq!(start[(0, 24)].symbol(), " ");
    assert_eq!(start[(1, 24)].symbol(), " ");
    assert_eq!(start[(2, 24)].symbol(), "─");
    assert_eq!(start[(147, 24)].symbol(), "─");
    assert_eq!(start[(148, 24)].symbol(), " ");
    assert_eq!(start[(149, 24)].symbol(), " ");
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
    for c in "jjkl".chars() {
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
fn menu_refresh_keeps_the_selected_filtered_row_and_vim_keys() {
    let mut state = home();
    press(&mut state, F(2));
    let entries = json!([{"label":"Codex"},{"label":"Agent 1"},{"label":"Agent 2"}]);
    state
        .receive(json!({"menu":{"id":1,"rows":entries}}))
        .unwrap();
    press(&mut state, Char('/'));
    press(&mut state, Char('a'));
    press(&mut state, Down);
    press(&mut state, Enter);
    let selection = state.out.last().unwrap().clone();
    assert_eq!(selection["index"], 2);
    assert_eq!(selection["filter"], "a");
    state.receive(json!({"menu":{"id":2,"rows":entries,"selected":selection["index"],"value":selection["filter"]}})).unwrap();
    assert_eq!(state.menu.as_ref().unwrap().select, 1);
    press(&mut state, Char('l'));
    assert_eq!(state.out.last().unwrap()["index"], 2);
    press(&mut state, Char('h'));
    assert_eq!(state.out.last().unwrap(), &json!({"id":2,"cancel":true}));
}

#[test]
fn plugin_catalog_search_tracks_ids_across_refresh_and_resize() {
    let mut s = home();
    let first = json!({"value":"日历@store","label":"日历","status":"enabled","version":"1.0",
        "source":"private-long-source-id","marketplace":"store"});
    let last = json!({"value":"mail@store","label":"Mail","status":"available","version":"2.0",
        "source":"mail-source","marketplace":"store"});
    s.receive(
        json!({"menu":{"id":3,"title":"Sample · Plugins","loading":true,
        "pluginCatalog":{"scope":"local","market":"store","installed":1},"rows":[first,last]}}),
    )
    .unwrap();
    let text = rows(&screen(&mut s, 100, 15));
    for field in [
        "日",
        "历",
        "Mail",
        "Enabled",
        "Available",
        "2.0",
        "Local only",
        "Loading full",
    ] {
        assert!(text.contains(field), "{text}");
    }
    assert!(!text.contains("@store") && !text.contains("private-long-source-id"));
    assert_eq!(text.matches("store").count(), 1);
    press(&mut s, Char('G'));
    assert_eq!(s.menu.as_ref().unwrap().select, 1);
    for c in "/STORE souRce".chars() {
        press(&mut s, Char(c));
    }
    press(&mut s, Down);
    press(&mut s, Esc);
    let mut other = last.clone();
    other["source"] = json!("other-source");
    s.receive(
        json!({"update":3,"loading":false,"pluginCatalog":{"scope":"all","installed":1},
        "sessionRows":[other,first,last]}),
    )
    .unwrap();
    assert_eq!(s.menu.as_ref().unwrap().select, 2);
    assert!(rows(&screen(&mut s, 40, 9)).contains("h back"));
    for width in [20, 34, 50, 83, 180] {
        let layout = rows(&screen(&mut s, width, 6));
        assert!(
            layout.contains("Mail") && !layout.contains("Loading"),
            "{layout}"
        );
    }
    press(&mut s, Enter);
    let result = s.out.last().unwrap();
    assert_eq!(result["plugin"], last);
    assert_eq!(result["filter"], "STORE souRce");
}

#[test]
fn plugin_catalog_distinguishes_loading_errors_and_empty_search() {
    let mut s = home();
    s.receive(json!({"menu":{"id":5,"pluginCatalog":{},"loading":true,"rows":[]}}))
        .unwrap();
    assert!(rows(&screen(&mut s, 80, 10)).contains("Loading plugin catalog"));
    press(&mut s, Char('/'));
    press(&mut s, Char('z'));
    s.receive(json!({"update":5,"pluginCatalog":{"scope":"local","installed":1},"loading":false,
        "error":"Remote unavailable","sessionRows":[{"value":"a","label":"A","status":"disabled"}]}))
        .unwrap();
    let layout = rows(&screen(&mut s, 80, 10));
    assert!(layout.contains("No matching plugins") && layout.contains("Remote unavailable"));
    press(&mut s, Backspace);
    assert!(rows(&screen(&mut s, 80, 10)).contains("Disabled"));
}

#[test]
fn confirmation_tables_reflow_and_scroll_without_changing_the_default_choice() {
    let mut s = home();
    s.receive(json!({"menu":{
        "id":8,"title":"Move chrome_devtools to PUA?",
        "detailTable":[["Field","Value"],["Source file","/home/用户/a|b/**dir**/.gemini/config/mcp_config.json"],
                       ["Program","node"],["Grant access to","Antigravity"],["Scope","All workspaces on this host"]],
        "detail":"Back up the source file and remove only this entry.\nReopen affected sessions.",
        "rows":[{"label":"Cancel"},{"label":"Confirm"}]
    }})).unwrap();
    let wide = rows(&screen(&mut s, 110, 26));
    for part in [
        "a|b/**dir**",
        "│ node",
        "│ Antigravity",
        "│ All workspaces",
        "Back up",
    ] {
        assert!(wide.contains(part), "{wide}");
    }
    assert_eq!(wide.matches('┼').count(), 4);
    let narrow = rows(&screen(&mut s, 44, 13));
    assert!(
        narrow.contains("Source file") && narrow.contains("PgUp/PgDn"),
        "{narrow}"
    );
    for _ in 0..5 {
        press(&mut s, PageDown);
    }
    let last = rows(&screen(&mut s, 44, 13));
    assert!(
        last.contains("Reopen affected sessions.")
            && last.contains("Cancel")
            && last.contains("Confirm"),
        "{last}"
    );
    assert_eq!(rows(&screen(&mut s, 110, 26)), wide);
    press(&mut s, Enter);
    assert_eq!(s.out.last().unwrap()["index"], 0);
}

#[test]
fn custom_answers_keep_choices_visible_without_filtering_or_selecting_them() {
    let mut s = home();
    s.receive(json!({"menu":{
        "id":6,"input":true,"title":"Queued question","detail":"**Targets**",
        "detailMarkdown":true,"detailDivider":true,
        "referenceRows":[{"label":"Linux","detail":"Desktop"},{"label":"✓ Android","detail":"Phone"}]
    }})).unwrap();
    press(&mut s, Char('x'));
    s.event(Event::Paste("yz".into()));
    let page = rows(&screen(&mut s, 60, 20));
    for part in ["Targets", "Linux  Desktop", "✓ Android  Phone", "› xyz"] {
        assert!(page.contains(part), "{page}");
    }
    assert!(!page.contains("**") && !page.contains(" "));
    assert!(s.hit.is_empty());
    press(&mut s, Enter);
    assert_eq!(s.out.last().unwrap(), &json!({"id":6,"text":"xyz"}));
}

#[test]
fn custom_answers_page_through_long_questions_and_wrapped_choices() {
    let mut s = home();
    s.receive(json!({"menu":{
        "id":7,"input":true,"secret":true,"title":"Queued question",
        "detail":format!("Start\n{}", "details\n".repeat(15)), "detailDivider":true,
        "referenceRows":[{"label":"Yes","detail":"Long description that wraps on narrow terminals"},
                         {"label":"No","detail":"Stop"}]
    }}))
    .unwrap();
    s.event(Event::Paste("hidden".into()));
    let first = rows(&screen(&mut s, 40, 10));
    assert!(
        first.contains("Yes") && first.contains("terminals") && first.contains("No  Stop"),
        "{first}"
    );
    assert!(!first.contains("hidden") && first.contains("PgUp/PgDn"));
    for _ in 0..6 {
        press(&mut s, PageUp);
    }
    assert!(rows(&screen(&mut s, 40, 10)).contains("Start"));
    for _ in 0..6 {
        press(&mut s, PageDown);
    }
    assert_eq!(rows(&screen(&mut s, 40, 10)), first);
    let wide = rows(&screen(&mut s, 100, 30));
    assert!(wide.contains("Start") && wide.contains("No  Stop") && !wide.contains("hidden"));
    press(&mut s, Esc);
    assert_eq!(s.out.last().unwrap(), &json!({"id":7,"cancel":true}));
}

#[test]
fn long_questions_scroll_independently_of_choices_and_custom_answers() {
    let mut s = home();
    for input in [false, true] {
        let detail = format!(
            "Start {} end of question",
            "请确认操作是否正确。".repeat(14)
        );
        let mut menu = json!({"id":1,"title":"Queued question","detail":detail,"detailDivider":true,"input":input});
        if !input {
            menu["rows"] = json!([{"label":"Yes"},{"label":"No"}]);
        }
        s.receive(json!({"menu":menu})).unwrap();
        let page = rows(&screen(&mut s, 42, 10));
        assert!(page.contains("Queued question"));
        assert!(page.contains("Start") && page.contains("PgUp/PgDn"));
        assert_eq!(page.contains(" "), !input);
        let separator = "─".repeat(38);
        let divider = page.lines().position(|s| s.contains(&separator)).unwrap();
        assert!(page.lines().nth(divider + 1).unwrap().contains(if input {
            "› "
        } else {
            " "
        }));
        if input {
            press(&mut s, Char('x'));
        } else {
            assert!(page.contains("› Yes"));
            press(&mut s, Char('j'));
        }
        for _ in 0..5 {
            press(&mut s, PageDown);
        }
        let end = rows(&screen(&mut s, 42, 10));
        assert!(end.lines().nth(divider).unwrap().contains(&separator));
        assert!(end.contains("end of question"), "{end}");
        assert!(end.contains(if input { "› x" } else { "› No" }), "{end}");
        press(&mut s, PageUp);
        assert!(!rows(&screen(&mut s, 42, 10)).contains("end of question"));
        let resized = rows(&screen(&mut s, 100, 30));
        assert!(resized.contains("Start") && !resized.contains("PgUp/PgDn"));
        assert!(resized.contains(&"─".repeat(92)));
        let tiny = rows(&screen(&mut s, 42, 6));
        assert!(
            tiny.contains("Start") && tiny.contains(if input { "› x" } else { "› No" }),
            "{tiny}"
        );
    }
}

#[test]
fn menu_keys_cycle_through_visible_items_only() {
    let mut state = home();
    let entries = json!([{"label":"Codex"},{"label":"Agent 1"},{"label":"Agent 2"}]);
    for (id, filter, last) in [(1, "", 2), (2, "agent", 1), (3, "codex", 0), (4, "zzz", 0)] {
        state
            .receive(json!({"menu":{"id":id,"rows":entries,"value":filter}}))
            .unwrap();
        press(&mut state, Char('k'));
        assert_eq!(state.menu.as_ref().unwrap().select, last);
        press(&mut state, Char('j'));
        assert_eq!(state.menu.as_ref().unwrap().select, 0);
    }
}

#[test]
fn new_chat_steps_show_progress_context_and_the_visible_choice() {
    use crate::palette::{GREEN, SKY, TABLE_RULE};
    let mut state = home();
    for (step, stage, colors) in [
        (1, "Workspace", [SKY, TABLE_RULE, TABLE_RULE]),
        (2, "Model", [GREEN, SKY, TABLE_RULE]),
        (3, "Effort", [GREEN, GREEN, SKY]),
    ] {
        let mut menu = json!({
            "id":step, "chatStep":step, "title":format!("New chat · {stage}"),
            "chatContext":{"host":"lab","agent":"Test"}, "detailDivider":true, "selected":1,
            "rows":[{"label":"~/src","chatIcon":"pin","detail":"Pinned"},
                    {"label":"~/project","chatIcon":"folder","detail":"Recent"}],
            "placeholder":"Filter folders","hint":"p pin    d default"
        });
        if step >= 2 {
            menu["chatContext"]["workspace"] = json!("~/project");
            menu["rows"] = json!([{"label":"One"},{"label":"Two"}]);
            menu["placeholder"] = json!("Filter models");
        }
        if step == 3 {
            menu["chatContext"]["model"] = json!("Two");
            menu["rows"] = json!([{"label":"Low"},{"label":"High","detail":"Default"}]);
            menu["placeholder"] = json!(null);
            menu["hint"] = json!("j/k move    Enter start chat    Esc back");
        }
        state.receive(json!({"menu":menu})).unwrap();
        let buffer = screen(&mut state, 106, 20);
        let text = rows(&buffer);
        let bars: Vec<_> = buffer
            .content
            .iter()
            .filter(|c| c.symbol() == "━")
            .map(|c| c.fg)
            .collect();
        assert_eq!(
            bars,
            colors.into_iter().flat_map(|c| [c, c]).collect::<Vec<_>>(),
            "{text}"
        );
        assert!(
            text.contains(&format!("{step}/3")) && text.contains("lab  ·  Test"),
            "{text}"
        );
        match step {
            1 => {
                assert!(
                    text.contains("  ~/src") && text.contains("›   ~/project"),
                    "{text}"
                );
                assert_shortcut(&buffer, "p pin");
                assert_shortcut(&buffer, "d default");
            }
            2 => assert!(
                text.contains("Filter models") && text.contains("›   Two"),
                "{text}"
            ),
            _ => {
                assert!(
                    text.contains("  ~/project   ›   Two") && text.contains("Default"),
                    "{text}"
                );
                assert!(!text.contains('') && text.contains("›   High"), "{text}");
                assert_shortcut(&buffer, "Enter start chat");
                press(&mut state, Up);
                let narrow = rows(&screen(&mut state, 30, 8));
                assert!(
                    narrow.contains("Effort")
                        && narrow.contains("3/3")
                        && narrow.contains("›   Low"),
                    "{narrow}"
                );
                press(&mut state, Char('/'));
                press(&mut state, Char('h'));
                let filtered = rows(&screen(&mut state, 96, 15));
                assert!(
                    filtered.contains(" h") && filtered.contains("›   High"),
                    "{filtered}"
                );
            }
        }
    }
}

#[test]
fn model_menu_keeps_current_marker_and_description_prefix() {
    let mut state = home();
    state.receive(json!({"menu":{"id":1,"title":"Model","selected":1,"rows":[
        {"label":"  Thinking effort","detail":"high"},
        {"label":"✓ GPT-6","detail":"Best model for coding and everyday work with a long description"}
    ]}})).unwrap();
    let narrow = rows(&screen(&mut state, 54, 15));
    assert!(narrow.contains("› ✓ GPT-6"), "{narrow}");
    assert!(
        narrow.contains("Best model") && narrow.contains('…'),
        "{narrow}"
    );
    let wide = rows(&screen(&mut state, 140, 15));
    assert!(
        wide.contains("Best model for coding and everyday work with a long description"),
        "{wide}"
    );
}

#[test]
fn permission_reload_stays_visible_at_the_right_edge_on_narrow_screens() {
    let mut state = home();
    state.receive(json!({"menu":{"id":1,"title":"permissions","selected":1,"rows":[
        {"label":"✓ Default","detail":"Ask before editing"},
        {"label":"  Full Access","group":1,"detail":"Skip approval prompts for each tool invocation    ↻ Reload"}
    ]}})).unwrap();
    let narrow = rows(&screen(&mut state, 48, 14));
    let line = narrow
        .lines()
        .find(|line| line.contains("Full Access"))
        .unwrap();
    assert!(line.contains("↻ Reload"), "{narrow}");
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
fn sidebar_reflow_keeps_reading_anchor() {
    let mut s = State::default();
    s.transcript.tmux = true;
    let chat: Vec<_> = (0..40)
        .map(|i| json!({"kind":"user","text":format!("turn-{i} {}", "w".repeat(127))}))
        .collect();
    s.receive(json!({"head":{"id":"thread","session":true},"commands":[],"rows":chat}))
        .unwrap();
    screen(&mut s, 150, 30);
    let anchor = s.rows[..10]
        .iter_mut()
        .map(|r| r.lines(150 - 4, false).len())
        .sum();
    s.draft.scroll = Some(anchor);
    assert!(rows(&screen(&mut s, 150, 30)).contains("turn-10 "));
    press(&mut s, F(2));
    assert!(rows(&screen(&mut s, 150, 30)).contains("turn-10 "));
    press(&mut s, F(2));
    screen(&mut s, 150, 30);
    assert_eq!(s.draft.scroll, Some(anchor));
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
    let controls: Vec<_> = ["host", "menu", "agent", "new", "resume"]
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
    assert!((1..37).all(|x| buf[(x, 10)].symbol() == " "));
    for y in [4, 6, 8, 10] {
        if y != 10 {
            assert_eq!(buf[(2, y)].symbol(), "─");
            assert_eq!(buf[(2, y)].fg, crate::palette::OVERLAY1);
        }
        s.event(Event::Mouse(MouseEvent {
            kind: MouseEventKind::Down(crossterm::event::MouseButton::Left),
            column: 4,
            row: y,
            modifiers: M::NONE,
        }));
        assert_eq!(s.out.len(), 1);
    }
    assert_eq!(buf[(3, 2)].bg, Color::Reset);
    assert_eq!(buf[(3, 5)].bg, crate::palette::SELECT_BG);
    for (i, (icon, color)) in [
        ("", crate::palette::TEXT),
        ("󰸳", crate::palette::SAPPHIRE),
        ("", crate::palette::MINT),
        ("󰏤", crate::palette::PEACH),
    ]
    .into_iter()
    .enumerate()
    {
        let y = 11 + i as u16 * 2;
        assert_eq!(buf[(3, y)].symbol(), icon);
        let icon_color = if icon == "󰸳" {
            Color::from_u32(0x14e4ff)
        } else {
            color
        };
        assert_eq!(buf[(3, y)].fg, icon_color);
        assert_eq!(buf[(5, y)].fg, color);
        assert_eq!(buf[(5, y)].bg, Color::Reset);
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
    assert_eq!(sending.matches("╭─ User ").count(), 1);
    assert!(!sending.contains("esc to interrupt"));
    assert!(state.rows.is_empty());
    head["status"] = json!("Working");
    head["stopTarget"] = json!({"instanceId":"session","turnToken":1});
    head["sending"] = json!([]);
    head["since"] = json!(now - 62500);
    state.receive(json!({"head":head,"commands":[],"edits":[[0,{"kind":"user","text":"Check now"}],[1,{"kind":"tool","text":"Read file"}]]})).unwrap();
    press(&mut state, F(3));
    let working = rows(&screen(&mut state, 150, 30));
    assert_eq!(working.matches("Check now").count(), 1);
    assert_eq!(working.matches("╭─ User ").count(), 1);
    for label in [
        "Working (1m",
        "esc to interrupt",
        "Turns",
        "Steps",
        "Files changed",
        "24%",
        "━─",
        "Workspace",
        "Permissions",
        "1.2.3",
    ] {
        assert!(working.contains(label), "{label}\n{working}");
    }
    assert!(working.contains("Tool · running") && !working.contains("Read file"));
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
fn chat_has_two_blank_cells_on_each_side_with_or_without_sidebars() {
    let mut s = home();
    s.receive(json!({"head":{"id":"chat","session":true,"status":"idle","diagnostics":2},"commands":[],"rows":[
        {"kind":"user","text":"短消息"},{"kind":"assistant","text":"First line"}
    ]})).unwrap();
    for (toggle, left, right) in [
        (None, false, false),
        (Some(F(2)), true, false),
        (Some(F(3)), true, true),
        (Some(F(2)), false, true),
        (Some(F(3)), false, false),
    ] {
        if let Some(key) = toggle {
            press(&mut s, key);
        }
        let screen = screen(&mut s, 144, 29);
        let offset = if left { 36 } else { 0 };
        let end = if right { 108 } else { 144 };
        for y in 0..29 {
            for x in [offset, offset + 1, end - 2, end - 1] {
                assert_eq!(screen[(x, y)].symbol(), " ");
            }
        }
        assert_eq!(screen[(end - 3, 24)].symbol(), "─");
        for (y, a, b) in [(1, "╭", "╮"), (2, "│", "│"), (3, "╰", "╯")] {
            assert_eq!(screen[(offset + 2, y)].symbol(), a);
            assert_eq!(screen[(end - 3, y)].symbol(), b);
        }
        for (y, ch) in [(0, "P"), (4, " "), (5, "F"), (24, "─"), (25, "›")] {
            assert_eq!(screen[(offset + 2, y)].symbol(), ch);
        }
        if toggle == Some(F(3)) && left {
            assert!(rows(&screen).contains("Diagnostics"));
        }
    }
}

#[test]
fn user_and_code_frames_have_distinct_foregrounds_and_no_background() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":[
            {"kind":"user","text":"Question"},
            {"kind":"assistant","text":"~~~User\nexample\n~~~"}
        ]}),
    )
    .unwrap();
    for theme in ["terminal", "night", "plain"] {
        let mut head = s.head.clone();
        head["theme"] = json!(theme);
        s.receive(json!({"head":head,"commands":[]})).unwrap();
        let buf = screen(&mut s, 96, 24);
        let borders: Vec<_> = buf
            .content
            .iter()
            .filter(|cell| matches!(cell.symbol(), "╭" | "╮" | "│" | "╰" | "╯"))
            .map(|cell| cell.fg)
            .collect();
        let (user, code) = if theme == "plain" {
            (Color::Reset, Color::Reset)
        } else {
            (crate::palette::SAPPHIRE, crate::palette::OVERLAY1)
        };
        assert_eq!(borders, [[user; 6], [code; 6]].concat());
        assert!(buf.content.iter().all(|cell| cell.bg == Color::Reset));
    }
}

#[test]
fn history_keeps_the_panels_styles_and_draft_but_only_expands_tools_on_request() {
    let mut s = home();
    s.transcript.tmux = true;
    let mut messages = vec![
        json!({"kind":"assistant","text":"~~~diff\n+added\n~~~\n\n|Key|Value|\n|---|---|\n|A|B|"}),
        json!({"kind":"tool","text":"test\ncheck.lua","body":"stderr","failed":true,"done":true}),
        json!({"kind":"tool","text":"second command","done":true}),
        json!({"kind":"error","text":"Connection lost"}),
    ];
    messages.extend((0..50).map(|i| json!({"kind":"user","text":format!("question-{i}")})));
    s.receive(
        json!({"head":{"session":true,"id":"chat"},"commands":[["resume","","pua"]],"rows":messages}),
    )
    .unwrap();
    press(&mut s, Char('/'));
    press(&mut s, F(2));
    press(&mut s, F(3));
    screen(&mut s, 160, 34);
    press(&mut s, F(4));
    assert!(!s.reading);
    press(&mut s, F(1));
    assert!(rows(&screen(&mut s, 160, 34)).contains("b/f page"));
    press(&mut s, Char('b'));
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
    assert_eq!(fg("╭"), crate::palette::OVERLAY1);
    let (x, y) = buf.pos_of(buf.content.iter().position(|c| c.symbol() == "┼").unwrap());
    for point in [(x, y), (x - 1, y), (x, y - 1), (x, y + 1)] {
        assert_eq!(buf[point].fg, Color::Rgb(0x47, 0x66, 0x7b));
    }
    assert_eq!(fg("K"), crate::palette::TEXT);
    assert_eq!(fg("B"), crate::palette::TEXT);
    assert_eq!(fg("+"), crate::palette::GREEN);
    key(&mut s, 't');
    let expanded = rows(&screen(&mut s, 160, 34));
    assert!(expanded.contains("check.lua") && expanded.contains("stderr"));
    key(&mut s, 't');
    assert!(!rows(&screen(&mut s, 160, 34)).contains("stderr"));
    press(&mut s, Char('q'));
    assert_eq!(s.draft.edit.text, "/");
    assert!(s.draft.scroll.is_none() && !s.reading);
    assert!(rows(&screen(&mut s, 160, 34)).contains("question-49"));
}

#[test]
fn themes_preserve_kitty_anchors_and_half_block_pixels() {
    let mut buf = Buffer::empty(Rect::new(0, 0, 3, 1));
    buf[(0, 0)]
        .set_symbol(crate::graphics::ANCHOR)
        .set_fg(Color::Indexed(16));
    buf[(1, 0)]
        .set_symbol("▀")
        .set_fg(crate::palette::SAPPHIRE)
        .set_bg(crate::palette::SELECT_BG);
    buf[(2, 0)].set_symbol("x").set_fg(Color::Red);
    for theme in ["tide", "plain", "terminal", "night"] {
        let mut frame = buf.clone();
        crate::palette::apply_theme(&mut frame, theme);
        assert_eq!(frame.content[..2], buf.content[..2]);
        if theme == "plain" {
            assert_eq!(frame[(2, 0)].fg, Color::Reset);
        }
    }
}

#[test]
fn fork_progress_remains_visible_while_attaching_the_branch() {
    let mut s = home();
    s.receive(json!({"pending":true, "label":"Forking session…", "resuming":{"session":"branch"}}))
        .unwrap();
    let text = rows(&screen(&mut s, 120, 30));
    let line = text
        .lines()
        .find(|l| l.contains("Forking session…"))
        .unwrap();
    assert!(line.chars().any(|c| ('\u{ee06}'..='\u{ee0b}').contains(&c)));
    s.receive(json!({"pending":false})).unwrap();
    assert!(!rows(&screen(&mut s, 120, 30)).contains("Forking"));
}

#[test]
fn resuming_icon_tracks_the_session_in_both_lists_until_completion() {
    let mut s = home();
    press(&mut s, F(2));
    let target = s.recent[1]["value"].clone();
    s.receive(json!({"resuming":target})).unwrap();
    let has_spinner = |row: &str| row.chars().any(|c| ('\u{ee06}'..='\u{ee0b}').contains(&c));
    for _ in 0..2 {
        let b = rows(&screen(&mut s, 160, 30));
        let highlighted: Vec<_> = b.lines().filter(|l| has_spinner(l)).collect();
        assert_eq!(highlighted.len(), 1);
        assert!(highlighted[0].contains("Title 1"));
        s.recent.swap(1, 2);
    }
    let rows_for_host = json!([
        {"title":"Other", "value":{"host":"local","agent":"codex","session":"1"}},
        {"title":"Selected", "value":{"host":"remote","agent":"codex","session":"1"}},
        {"title":"Different", "value":{"host":"remote","agent":"other","session":"1"}}
    ]);
    s.receive(
        json!({"menu":{"id":4,"title":"Switch session","rows":rows_for_host,"sessions":true},
        "resuming":{"host":"remote","agent":"codex","session":"1"}}),
    )
    .unwrap();
    let b = rows(&screen(&mut s, 160, 30));
    let highlighted: Vec<_> = b.lines().filter(|l| has_spinner(l)).collect();
    assert_eq!(highlighted.len(), 1);
    assert!(highlighted[0].contains("Selected"));
    s.receive(json!({"resuming":null,"dismiss":4})).unwrap();
    assert!(!has_spinner(&rows(&screen(&mut s, 160, 30))));
}

#[test]
fn every_transcript_block_has_one_blank_line_before_the_next() {
    let mut s = home();
    s.receive(json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":[
        {"kind":"assistant","text":"Before"},
        {"kind":"tool","text":"First","body":"output","done":true},
        {"kind":"tool","text":"Second","failed":true,"done":true},
        {"kind":"assistant","text":"After\n\n# Section\n\n- One\n- Two\n\nParagraph\n\n---\n\nConclusion"},
        {"kind":"warning","text":"Warning"},
        {"kind":"error","text":"Error"},
        {"kind":"meta","text":"Done"}
    ]})).unwrap();
    for expanded in [false, true] {
        s.expanded = expanded;
        let text = rows(&screen(&mut s, 100, 38));
        let lines: Vec<_> = text.lines().map(str::trim).collect();
        let mut blocks = vec!["Before"];
        if expanded {
            blocks.extend(["output", "Second"]);
        } else {
            blocks.push("2 tool calls · 1 failed");
        }
        blocks.extend([
            "After",
            "Section",
            "Two",
            "Paragraph",
            "──",
            "Conclusion",
            "Warning",
            "Error",
        ]);
        for label in blocks {
            let i = lines.iter().position(|l| l.contains(label)).unwrap();
            assert!(
                lines[i + 1].is_empty() && !lines[i + 2].is_empty(),
                "{label}: {lines:?}"
            );
        }
    }
}

#[test]
fn settings_are_one_page_with_keyboard_navigation_and_private_fields() {
    let mut s = home();
    let frame = json!({"menu":{"id":11,"title":"Add a channel","form":{
        "fields":[{"kind":"section","label":"Basic info"},{"name":"name","label":"Name"},
            {"name":"auth","kind":"choice","label":"Protocol","choices":[{"label":"A","value":"a"},{"label":"B","value":"b"}]},
            {"name":"key","label":"API key","secret":true},{"name":"fetch","kind":"button","label":"Fetch models"}],
        "values":{"name":"","auth":"a"}
    }}});
    s.receive(frame).unwrap();
    press(&mut s, Enter);
    s.event(Event::Paste("模型".into()));
    press(&mut s, Tab);
    press(&mut s, Right);
    press(&mut s, Tab);
    s.event(Event::Paste("unprintable".into()));
    let page = rows(&screen(&mut s, 90, 15));
    assert!(page.contains("模 型") && page.contains("[B]") && page.contains("Fetch models"));
    assert!(!page.contains("unprintable"));
    press(&mut s, Tab);
    press(&mut s, BackTab);
    assert!(!rows(&screen(&mut s, 20, 6)).contains("unprintable"));
    key(&mut s, 's');
    let answer = s.out.pop().unwrap();
    assert_eq!(answer["focus"], "key");
    assert_eq!(
        answer["values"],
        json!({"name":"模型","auth":"b","key":"unprintable"})
    );
    assert_eq!(answer["action"], ":save");
    press(&mut s, Enter);
    assert!(s.out.is_empty());
}

#[test]
fn installation_tracks_only_its_own_updates_and_survives_repeated_enter() {
    let mut s = home();
    s.receive(json!({"menu":{"id":9,"title":"Install · DSH","progress":{"stage":"Starting","manager":"npm"}}})).unwrap();
    let page = rows(&screen(&mut s, 92, 12));
    assert!(
        page.contains("Starting · npm")
            && !page.contains("◉")
            && page.contains("steps complete")
            && !page.contains('%')
    );
    press(&mut s, Enter);
    assert!(s.out.is_empty());
    s.receive(json!({"update":9,"progress":{"stage":"Downloading","percent":32}}))
        .unwrap();
    s.receive(json!({"update":8,"progress":{"stage":"Done","percent":100}}))
        .unwrap();
    assert!(rows(&screen(&mut s, 80, 14)).contains("32%"));
    s.receive(json!({"update":9,"progress":{"stage":"Failed","failed":true,"done":true,"detail":"line one\nline two\nreason"}})).unwrap();
    assert!(rows(&screen(&mut s, 20, 6)).contains("reason"));
    press(&mut s, Enter);
    assert_eq!(s.out.pop().unwrap(), json!({"id":9}));
}

#[test]
fn menus_opened_by_commands_keep_tab_and_vim_navigation() {
    let mut s = home();
    s.receive(json!({"menu":{"id":3,"rows":[{"label":"Official login"},{"label":"Add channel"}]}}))
        .unwrap();
    press(&mut s, BackTab);
    assert_eq!(s.menu.as_ref().unwrap().select, 1);
    press(&mut s, Tab);
    press(&mut s, Char('j'));
    press(&mut s, Char('l'));
    assert_eq!(s.out.pop().unwrap()["index"], 1);
    press(&mut s, Char('h'));
    assert_eq!(s.out.pop().unwrap(), json!({"id":3,"cancel":true}));
}

#[test]
fn long_forms_scroll_to_the_field_and_keep_focus_on_validation_error() {
    let mut s = home();
    let fields:Vec<_>=(0..40).map(|i|json!({"name":format!("pick{i}"),"label":format!("model-{i}"),"kind":"toggle","refresh":true})).collect();
    s.receive(json!({"menu":{"id":4,"title":"Models","form":{"fields":fields,"values":{}}}}))
        .unwrap();
    for _ in 0..26 {
        press(&mut s, Tab);
    }
    assert!(rows(&screen(&mut s, 80, 14)).contains("model-26"));
    press(&mut s, Enter);
    let reply = s.out.pop().unwrap();
    assert_eq!(reply["values"]["pick26"], true);
    assert!(reply["first"].as_u64().unwrap() > 0);
    s.receive(json!({"menu":{"id":5,"title":"Models","form":{"fields":fields,"values":reply["values"],"focus":reply["focus"],"first":reply["first"],"error":"Fix the URL"}}})).unwrap();
    let page = rows(&screen(&mut s, 80, 14));
    assert!(page.contains("› [✓] model-26") && page.contains("Fix the URL"));
}

#[test]
fn enter_runs_the_highlight_even_without_prior_navigation() {
    for (input, movement, expected) in [
        ("/ex", None, "/exit"),
        ("/ex", Some(Down), "/export"),
        ("/effort high", None, "/effort high"),
        ("/zzzz", None, "/zzzz"),
    ] {
        let mut s = home();
        s.commands = vec![
            ("exit".into(), "Leave".into(), "pua".into()),
            ("effort".into(), "Thinking".into(), "pua".into()),
            ("export".into(), "Export".into(), "pua".into()),
        ];
        for c in input.chars() {
            press(&mut s, Char(c));
        }
        if let Some(k) = movement {
            press(&mut s, k);
        }
        let page = rows(&screen(&mut s, 85, 24));
        if input == "/ex" || input == "/e" {
            assert!(page.contains(&format!("› pua       {expected}")));
        }
        press(&mut s, Enter);
        assert_eq!(s.out.pop().unwrap()["text"], expected);
    }
}

#[test]
fn live_tools_show_summaries_then_fold() {
    let mut s = home();
    let head = json!({"session":true, "id":"a","status":"Working","agent":"DSH","model":"sample","effort":"high","context":{"used":12,"max":100}});
    s.transcript.tmux = true;
    s.receive(json!({"head":head,"commands":[],"rows":[
        {"kind":"tool","name":"bash","text":"bash  unlisted argument","body":"unlisted result","done":true,"shell":true,"summary":["git status ; rg | cut","cargo test && cargo build"]},
        {"kind":"tool","name":"web_fetch","text":"web_fetch  unlisted url"},
        {"kind":"tool","name":"write","text":"write  unlisted path","done":true,"failed":true}
    ]})).unwrap();
    let buf = screen(&mut s, 100, 24);
    let page = rows(&buf);
    for expected in [
        "✓ bash · done",
        "├─ git status ; rg | cut",
        "└─ cargo test && cargo build",
        "web_fetch · running",
        "× write · failed",
        "sample high",
        "Context 88% left",
    ] {
        assert!(page.contains(expected), "{page}");
    }
    assert!(!page.contains("unlisted"));
    assert!(page.contains(|c| "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏".contains(c)));
    let y = page
        .lines()
        .position(|line| line.contains("git status"))
        .unwrap() as u16;
    assert_ne!(buf[(7, y)].fg, buf[(11, y)].fg);
    assert_ne!(buf[(7, y)].fg, buf[(18, y)].fg);
    assert_ne!(buf[(4, 22)].fg, buf[(12, 22)].fg);
    assert_ne!(buf[(12, 22)].fg, buf[(93, 22)].fg);
    screen(&mut s, 40, 6);
    s.receive(json!({"edits":[[1,{"kind":"tool","name":"web_fetch","done":true,"text":"web_fetch unlisted url"}]]})).unwrap();
    assert!(rows(&screen(&mut s, 100, 24)).contains("web_fetch · done"));
    s.receive(json!({"edits":[[3,{"kind":"assistant","text":"Answer"}]]}))
        .unwrap();
    let folded = rows(&screen(&mut s, 100, 24));
    assert!(folded.contains("3 tool calls · 1 failed"));
    assert!(!folded.contains("web_fetch"));
    assert!(!folded.contains("git status"));
    s.receive(json!({"toggle":true})).unwrap();
    assert!(rows(&screen(&mut s, 100, 24)).contains("unlisted argument"));
}

#[test]
fn progress_fill_matches_bytes_and_does_not_bounce() {
    let mut s = home();
    s.receive(json!({"menu":{"id":1,"title":"Install","progress":{"stage":"Starting","step":1}}}))
        .unwrap();
    let starting = rows(&screen(&mut s, 66, 15));
    assert!(starting.contains(&format!("[{}{}]", "━".repeat(19), "─".repeat(40))));
    for (percent, filled) in [(0, 0), (1, 1), (25, 15), (50, 30), (75, 45), (100, 60)] {
        s.receive(json!({"update":1,"progress":{"stage":"Downloading","percent":percent}}))
            .unwrap();
        let page = rows(&screen(&mut s, 66, 15));
        let active = if filled == 0 {
            String::new()
        } else {
            format!("{}", "━".repeat(filled - 1))
        };
        let bar = format!("[{active}{}]", "─".repeat(60 - filled));
        assert!(page.contains(&bar), "{page}");
    }
    s.receive(json!({"update":1,"progress":{"stage":"Reloaded","percent":100,"done":true,"durationMs":65999}}))
        .unwrap();
    let done = rows(&screen(&mut s, 66, 15));
    assert!(
        done.contains("Reloaded  01:05") && done.contains("━]"),
        "{done}"
    );
    assert!(rows(&screen(&mut s, 90, 17)).contains("Reloaded  01:05"));
    s.receive(json!({"update":1,"progress":{"stage":"Reload failed","failed":true,"done":true,"durationMs":11200}}))
        .unwrap();
    assert!(rows(&screen(&mut s, 80, 16)).contains("Reload failed  00:11"));
}

#[test]
fn section_headers_are_below_rules_and_values_share_a_column() {
    let mut s = home();
    s.receive(json!({"menu":{"id":2,"title":"Channel","form":{"fields":[
        {"kind":"section","label":"Basic info"},
        {"kind":"choice","name":"preset","label":"Preset","choices":[{"value":"a","label":"Custom"}]},
        {"name":"name","label":"Name","placeholder":"Display name"},
        {"kind":"section","label":"Endpoints"},
        {"name":"url","label":"OpenAI","placeholder":"URL"}
    ],"values":{"preset":"a"}}}})).unwrap();
    let page = rows(&screen(&mut s, 100, 22));
    let lines = page.lines().collect::<Vec<_>>();
    for heading in ["Basic info", "Endpoints"] {
        let i = lines.iter().position(|l| l.contains(heading)).unwrap();
        assert!(!lines[i].contains('─') && lines[i - 1].contains("────"));
    }
    let col = |needle: &str| {
        lines
            .iter()
            .find(|l| l.contains(needle))
            .unwrap()
            .chars()
            .collect::<Vec<_>>()
            .windows(needle.chars().count())
            .position(|w| w.iter().copied().eq(needle.chars()))
            .unwrap()
    };
    assert_eq!(col("[Custom]"), col("Display name"));
    assert_eq!(col("URL"), col("Display name"));
    s.receive(json!({"pending":true})).unwrap();
    assert!(rows(&screen(&mut s, 100, 22)).contains("Working ·"));
    s.receive(json!({"pending":false})).unwrap();
    assert!(!rows(&screen(&mut s, 100, 22)).contains("Working ·"));
}

#[test]
fn channel_controls_and_spacers_share_a_divider_and_h_cycles_left() {
    let mut s = home();
    s.receive(json!({"menu":{"id":12,"title":"Channel","form":{"fields":[
        {"kind":"section","label":"Basic info"},
        {"name":"preset","label":"Preset","kind":"choice","choices":[{"label":"A","value":"a"},{"label":"B","value":"b"}]},
        {"name":"name","label":"Name","placeholder":"Display name"},
        {"kind":"toggle","label":"Use Google default for an empty Gemini URL","name":"google"},
        {"kind":"toggle","label":"Choose models · 36","name":"models"},
        {"kind":"button","label":"Test connection","name":"test"}
    ],"values":{"preset":"a"}}}})).unwrap();
    press(&mut s, Char('l'));
    assert!(rows(&screen(&mut s, 80, 23)).contains("[B]"));
    press(&mut s, Char('h'));
    assert!(s.out.is_empty());
    for width in [80, 194] {
        let page = rows(&screen(&mut s, width, 23));
        let lines: Vec<_> = page.lines().collect();
        let pos = |text: &str| lines.iter().position(|l| l.contains(text)).unwrap();
        let first = pos("Preset");
        assert_eq!(first, pos("Basic info") + 2);
        let col = lines[first].chars().position(|ch| ch == '[').unwrap() - 2;
        assert!(lines[first].contains("[A]"));
        for line in &lines[first..=pos("[ Test connection ]")] {
            assert_eq!(line.chars().nth(col), Some('│'), "{line}");
        }
        for title in [
            "[ ] Use Google default for an empty Gemini URL",
            "[ ] Choose models · 36",
            "[ Test connection ]",
        ] {
            assert!(
                lines[pos(title)]
                    .chars()
                    .take(col)
                    .collect::<String>()
                    .contains(title)
            );
        }
    }
    press(&mut s, Tab);
    press(&mut s, Enter);
    press(&mut s, Char('h'));
    press(&mut s, Char('l'));
    press(&mut s, Esc);
    assert!(rows(&screen(&mut s, 100, 25)).contains("│ hl"));
    press(&mut s, Esc);
    assert_eq!(s.out.pop().unwrap(), json!({"id":12,"cancel":true}));
}

#[test]
fn tmux_emoji_width_is_stable_without_rewriting_the_original_message() {
    let mut s = home();
    s.transcript.tmux = true;
    let text = "⚠️ 中文 /dir/example/";
    s.receive(json!({"head":{"id":"test","session":true},"commands":[],"rows":[{"kind":"assistant","text":text}]})).unwrap();
    let page = screen(&mut s, 80, 24);
    assert_eq!(s.rows[0].doc.as_ref().unwrap().source(), text);
    assert_eq!(page[(2, 1)].symbol(), "⚠ ");
    assert_eq!(page[(5, 1)].symbol(), "中");
    assert!(!rows(&page).contains('\u{fe0f}'));
}

#[test]
fn reading_is_local_and_jumps_to_the_top_edge_even_for_the_last_short_turn() {
    let mut s = home();
    let mut chat = vec![];
    for i in 0..10 {
        chat.push(json!({"kind":"user","text":format!("ask-{i}")}));
        chat.push(json!({"kind":"assistant","text":"first\n\nsecond"}));
    }
    s.receive(json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":chat}))
        .unwrap();
    screen(&mut s, 110, 20);
    for k in [PageUp, PageDown] {
        press(&mut s, k);
    }
    assert_eq!(s.draft.scroll, None);
    press(&mut s, F(1));
    screen(&mut s, 110, 20);
    let top = s.draft.scroll.unwrap();
    let page = s.page;
    for (c, offset) in [('b', page), ('u', page + page / 2), ('d', page), ('f', 0)] {
        press(&mut s, Char(c));
        assert_eq!(s.draft.scroll, Some(top - offset));
    }
    press(&mut s, Char('g'));
    for i in 1..10 {
        press(&mut s, Char(']'));
        let text = rows(&screen(&mut s, 110, 20));
        assert!(text.lines().nth(1).unwrap().contains("User"));
        assert!(text.lines().nth(2).unwrap().contains(&format!("ask-{i}")));
        press(&mut s, Char('c'));
        assert_eq!(
            s.out.pop(),
            Some(json!({"action":"copy","draft":"chat","prompt":i * 2}))
        );
    }
    press(&mut s, Char('['));
    s.receive(json!({"edits":[[20,{"kind":"assistant","text":"more output\n".repeat(30)}]]}))
        .unwrap();
    assert!(
        rows(&screen(&mut s, 110, 20))
            .lines()
            .nth(2)
            .unwrap()
            .contains("ask-8")
    );
    press(&mut s, Char('j'));
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop().unwrap()["prompt"], 16);
    key(&mut s, 'c');
    assert!(s.out.is_empty() && s.reading);
    press(&mut s, F(1));
    assert!(!s.reading && s.draft.scroll.is_none());
    s.event(Event::Paste("[]bufd".into()));
    assert_eq!(s.draft.edit.text, "[]bufd");
}

#[test]
fn native_toggles_update_the_footer_and_open_info_panel() {
    let mut s = home();
    let head = |states| {
        json!({"head":{"id":"a","session":true,"agent":"Codex","status":"Ready",
        "model":"Example model","effort":"high","weekly":{"left":50},"commandStates":states},"commands":[]})
    };
    s.receive(head(json!({"Fast":true,"Ultrafast":false})))
        .unwrap();
    press(&mut s, F(3));
    let wide = rows(&screen(&mut s, 162, 31));
    assert!(wide.contains("Example model high · Fast"), "{wide}");
    assert!(
        wide.lines()
            .any(|l| l.contains("Fast") && l.ends_with("On ")),
        "{wide}"
    );
    assert!(
        wide.lines()
            .any(|l| l.contains("Ultrafast") && l.ends_with("Off ")),
        "{wide}"
    );
    s.receive(head(json!({"Fast":false,"Ultrafast":true})))
        .unwrap();
    let changed = rows(&screen(&mut s, 162, 31));
    assert!(
        changed.contains("Example model high · Ultrafast"),
        "{changed}"
    );
    assert!(
        changed
            .lines()
            .any(|l| l.contains("Fast") && l.ends_with("Off ")),
        "{changed}"
    );
    press(&mut s, F(3));
    let narrow = rows(&screen(&mut s, 48, 16));
    assert!(
        narrow.contains("Ultrafast") && narrow.contains("Weekly 50%"),
        "{narrow}"
    );
    s.receive(head(json!({"Fast":false}))).unwrap();
    assert!(!rows(&screen(&mut s, 100, 20)).contains("Fast"));
    s.receive(head(json!({}))).unwrap();
    press(&mut s, F(3));
    let cleared = rows(&screen(&mut s, 162, 31));
    assert!(!cleared.contains("Fast") && !cleared.contains("Ultrafast"));
}

#[test]
fn weekly_limit_matches_status_details_and_narrow_chat() {
    let mut s = home();
    s.receive(json!({"head":{"id":"a","session":true,"agent":"Codex","status":"idle","weekly":{"left":62},"context":{"used":87,"max":100}},"commands":[]})).unwrap();
    press(&mut s, F(3));
    let wide = rows(&screen(&mut s, 162, 31));
    assert!(
        wide.contains("Weekly 62% left · Context 13% left"),
        "{wide}"
    );
    assert!(
        wide.lines()
            .any(|l| l.contains("Weekly limit") && l.ends_with("62% left "))
    );
    press(&mut s, F(3));
    assert!(rows(&screen(&mut s, 48, 16)).contains("Weekly 62%"));
    s.receive(json!({"head":{"id":"agy","agent":"Antigravity","weekly":{"left":0,"resetsAt":1999999999000u64}},"commands":[]})).unwrap();
    press(&mut s, F(3));
    let agy = rows(&screen(&mut s, 162, 31));
    assert!(agy.contains("Weekly 0% left") && agy.contains("Resets in"));
    press(&mut s, F(3));
    s.receive(json!({"head":{"id":"b","session":true,"agent":"DSH"},"commands":[]}))
        .unwrap();
    assert!(!rows(&screen(&mut s, 100, 20)).contains("Weekly"));
}

#[test]
fn escape_requires_explicit_interruption_and_keeps_the_draft() {
    let mut s = home();
    press(&mut s, Esc);
    assert!(s.interrupt.is_none() && s.out.is_empty());
    let target = json!({"instanceId":"live","turnToken":5});
    s.receive(json!({"head":{"id":"chat","session":true,"stopTarget":target},"commands":[]}))
        .unwrap();
    s.event(Event::Paste("unsent".into()));
    press(&mut s, Esc);
    assert!(rows(&screen(&mut s, 100, 25)).contains("› Keep running"));
    press(&mut s, Enter);
    assert!(s.interrupt.is_none() && s.out.is_empty());
    press(&mut s, Esc);
    press(&mut s, Down);
    assert!(rows(&screen(&mut s, 20, 6)).contains("› Interrupt"));
    press(&mut s, Esc);
    assert!(s.interrupt.is_none() && s.out.is_empty());
    press(&mut s, Esc);
    press(&mut s, Tab);
    s.receive(json!({"head":{"id":"chat","session":true,"stopTarget":target,"status":"Working"},"commands":[]})).unwrap();
    press(&mut s, Enter);
    assert_eq!(s.out, vec![json!({"action":"stop","target":target})]);
    assert_eq!(s.draft.edit.text, "unsent");
}

#[test]
fn escape_dismisses_reading_and_drops_stale_interrupt_dialogs() {
    let mut s = home();
    let frame = |turn| json!({"head":{"id":"chat","session":true,"stopTarget":{"instanceId":"live","turnToken":turn}},"commands":[]});
    s.receive(frame(1)).unwrap();
    press(&mut s, F(1));
    press(&mut s, Esc);
    assert!(!s.reading && s.interrupt.is_none());
    press(&mut s, Esc);
    press(&mut s, Down);
    s.receive(frame(2)).unwrap();
    assert!(s.interrupt.is_none());
    press(&mut s, Esc);
    s.receive(json!({"head":{"id":"chat","session":true},"commands":[]}))
        .unwrap();
    assert!(s.interrupt.is_none());
    s.receive(frame(3)).unwrap();
    press(&mut s, Esc);
    s.receive(json!({"menu":{"id":7,"title":"Question","rows":[]}}))
        .unwrap();
    assert!(s.interrupt.is_none());
    press(&mut s, Esc);
    assert_eq!(s.out, vec![json!({"id":7,"cancel":true})]);
}

#[test]
fn clipboard_spinner_is_inline_and_never_becomes_prompt_text() {
    let mut s = home();
    s.event(Event::Paste("前后".into()));
    press(&mut s, Left);
    key(&mut s, 'v');
    assert_eq!(s.out.pop().unwrap()["action"], "paste");
    let frame = screen(&mut s, 100, 25);
    let i = frame
        .content
        .iter()
        .position(|c| c.symbol() == "前")
        .unwrap()
        + 2;
    let circle = &frame.content[i];
    assert!(("\u{ee06}"..="\u{ee0b}").contains(&circle.symbol()));
    assert_eq!(circle.fg, crate::palette::AQUA);
    assert_eq!(frame.content[i + 1].symbol(), "后");
    assert_eq!(s.draft.edit.text, "前后");
    assert!(s.draft.edit.images.is_empty());
    s.receive(json!({"attachImage":{"id":1,"number":1,"base64":""}}))
        .unwrap();
    let done = screen(&mut s, 100, 25);
    assert_eq!(done.content[i].symbol(), "[");
    assert_eq!(done.content[i].style(), circle.style());
    assert!(s.pasting.is_none());
    press(&mut s, Enter);
    let msg = s.out.pop().unwrap();
    assert_eq!(msg["text"], "前后");
    assert_eq!(msg["imageOffsets"], json!([3]));
}

#[test]
fn cancelled_menu_paste_restores_empty_prompt_and_text_paste_preserves_images() {
    let mut s = home();
    s.receive(json!({"pasting":true})).unwrap();
    assert!(!rows(&screen(&mut s, 70, 18)).contains("Ask anything"));
    s.receive(json!({"pasting":false})).unwrap();
    assert!(rows(&screen(&mut s, 70, 18)).contains("Ask anything"));
    s.receive(json!({"attachImage":{"id":1,"number":1,"base64":""}}))
        .unwrap();
    press(&mut s, Left);
    key(&mut s, 'v');
    assert!(rows(&screen(&mut s, 70, 18)).contains("[Image #1]"));
    s.receive(json!({"insert":"abc"})).unwrap();
    assert!(s.pasting.is_none());
    assert_eq!(s.draft.edit.text, "abc[Image #1]");
    assert_eq!(s.draft.edit.image_offsets(), vec![3]);
}

#[test]
fn image_marks_follow_draft_edits_send_rejection_and_session_switches() {
    let mut s = home();
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
    let attach = |id| json!({"attachImage":{"id":id,"number":id,"base64":png}});
    s.event(Event::Paste("前后".into()));
    press(&mut s, Left);
    s.receive(attach(1)).unwrap();
    s.receive(attach(2)).unwrap();
    let pic = screen(&mut s, 100, 30);
    assert!(
        rows(&pic).contains("前 [Image #1][Image #2]后"),
        "{}",
        rows(&pic)
    );
    assert!(
        pic.content
            .iter()
            .any(|c| c.symbol() == "[" && c.fg == crate::palette::AQUA)
    );
    assert!(
        pic.content
            .iter()
            .any(|c| c.symbol() == "┌" && c.fg == crate::palette::SAPPHIRE)
    );
    press(&mut s, Left);
    press(&mut s, Backspace);
    assert_eq!(s.draft.edit.text, "前[Image #2]后");
    assert_eq!(s.out.pop().unwrap()["ids"], json!([1]));
    s.receive(json!({"head":{"id":"other"},"commands":[]}))
        .unwrap();
    assert!(s.draft.edit.images.is_empty());
    s.receive(json!({"head":{"id":"home"},"commands":[]}))
        .unwrap();
    press(&mut s, Enter);
    let msg = s.out.pop().unwrap();
    assert_eq!(msg["imageIds"], json!([2]));
    assert_eq!(msg["imageOffsets"], json!([3]));
    assert_eq!(msg["text"], "前后");
    assert!(s.draft.edit.images.is_empty());
    s.receive(json!({"rejected":msg["ticket"]})).unwrap();
    assert_eq!(s.draft.edit.image_ids(), vec![2]);
    press(&mut s, Left);
    press(&mut s, Left);
    press(&mut s, Delete);
    assert_eq!(s.draft.edit.text, "前后");
    assert!(s.draft.edit.images.is_empty());
    s.receive(attach(3)).unwrap();
    key(&mut s, 'c');
    assert!(s.draft.edit.images.is_empty() && s.draft.edit.text.is_empty());
    assert!(!rows(&screen(&mut s, 100, 30)).contains("┌"));
    s.event(Event::Paste("[Image #1]".into()));
    s.receive(attach(4)).unwrap();
    s.replace_external("a [Image #4] b".into());
    assert_eq!(s.draft.edit.prompt(), "a  b");
    key(&mut s, 'u');
    assert_eq!(s.out.pop().unwrap()["ids"], json!([4]));
    assert!(s.draft.edit.images.is_empty());
}

#[test]
fn submitted_images_keep_positions_and_only_real_marks_are_styled() {
    let mut s = home();
    for id in [1, 2, 3] {
        if id == 2 {
            s.event(Event::Paste("\n前后 [Image #1]".into()));
            s.draft.edit.pos = "[Image #1]\n前".len();
        }
        s.receive(json!({"attachImage":{"id":id,"number":id,"base64":""}}))
            .unwrap();
    }
    press(&mut s, Enter);
    let msg = s.out.pop().unwrap();
    assert_eq!(msg["text"], "\n前后 [Image #1]");
    assert_eq!(msg["imageOffsets"], json!([0, 4, 4]));
    let row = json!({"kind":"user","text":msg["text"],"imageMarks":[[0,1],[4,2],[4,3]]});
    s.receive(json!({"head":{"id":"a","session":true,"sending":[row]},"commands":[]}))
        .unwrap();
    for sending in [true, false] {
        if !sending {
            s.receive(json!({"head":{"id":"a","session":true},"commands":[],"rows":[row]}))
                .unwrap();
        }
        let buf = screen(&mut s, 100, 30);
        let page = rows(&buf);
        assert!(
            page.contains("前 [Image #2][Image #3]后  [Image #1]"),
            "{page}"
        );
        let labels: Vec<_> = buf.content.iter().filter(|c| c.symbol() == "[").collect();
        assert_eq!(labels.len(), 4);
        assert!(
            labels[..3].iter().all(|c| c.fg == crate::palette::AQUA
                && c.modifier.contains(ratatui::style::Modifier::BOLD))
        );
        assert_eq!(labels[3].fg, crate::palette::TEXT);
    }
}

#[test]
fn reader_can_toggle_and_navigate_both_panels_without_losing_its_place() {
    use crate::panels::Side;
    let mut s = home();
    let chat = (0..15).map(|i|json!({"kind":"user","text":format!("ask-{i} with a long prompt that wraps when both panels are open")})).collect::<Vec<_>>();
    s.receive(json!({"head":{"session":true,"id":"home"},"commands":[],"rows":chat}))
        .unwrap();
    s.event(Event::Paste("saved draft".into()));
    screen(&mut s, 134, 24);
    press(&mut s, F(1));
    press(&mut s, Char('g'));
    press(&mut s, Char(']'));
    press(&mut s, F(2));
    assert_eq!(s.panels.focus, Some(Side::Sessions));
    assert!(rows(&screen(&mut s, 134, 24)).contains("F2 Agents"));
    press(&mut s, F(3));
    assert_eq!(s.panels.focus, Some(Side::Details));
    let both = rows(&screen(&mut s, 134, 24));
    assert!(both.contains("F2 Agents") && both.contains("F3 Details") && both.contains("b/f page"));
    assert!(both.lines().nth(2).unwrap().contains("ask-1 "));
    press(&mut s, Tab);
    assert_eq!(s.panels.focus, Some(Side::Sessions));
    press(&mut s, Tab);
    assert_eq!(s.panels.focus, None);
    press(&mut s, Char(']'));
    assert!(
        rows(&screen(&mut s, 134, 24))
            .lines()
            .nth(2)
            .unwrap()
            .contains("ask-2 ")
    );
    press(&mut s, F(2));
    press(&mut s, F(3));
    let chat = rows(&screen(&mut s, 134, 24));
    assert!(!chat.contains("F2 Agents") && !chat.contains("F3 Details"));
    assert!(chat.lines().nth(2).unwrap().contains("ask-2 "));
    assert!(s.reading);
    press(&mut s, Char('q'));
    assert_eq!(s.draft.edit.text, "saved draft");
}

#[test]
fn image_preview_grid_wraps_and_tracks_the_cursor_without_losing_attachments() {
    let mut s = home();
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
    for i in 1..=25 {
        s.receive(json!({"attachImage":{"id":i,"number":i,"base64":png}}))
            .unwrap();
        if i == 1 {
            s.notice = "Network unavailable".into();
            let text = rows(&screen(&mut s, 60, 30));
            assert!(text.find("Network unavailable").unwrap() < text.find('┌').unwrap());
            assert!(text.find('┘').unwrap() < text.find("[Image #1]").unwrap());
            s.notice.clear();
        }
        if i == 6 {
            let text = rows(&screen(&mut s, 60, 30));
            assert_eq!(text.matches('┌').count(), 6, "{text}");
            assert!(text.lines().filter(|l| l.contains('┌')).count() > 1);
        }
    }
    let last = rows(&screen(&mut s, 60, 30));
    assert!(last.contains("–25 of 25"), "{last}");
    press(&mut s, Home);
    let first = rows(&screen(&mut s, 60, 30));
    assert!(first.contains("Images 1–"), "{first}");
    for (w, h) in [(21, 14), (64, 19), (130, 38), (203, 57)] {
        screen(&mut s, w, h);
    }
    press(&mut s, Enter);
    assert_eq!(
        s.out.last().unwrap()["imageIds"],
        json!((1..=25).collect::<Vec<_>>())
    );
}

#[test]
fn model_grid_navigates_rows_and_keeps_the_tick_to_the_right() {
    let mut state = home();
    let mut fields: Vec<_> = (0..7)
        .map(|i| json!({"name":format!("id{i}"),"label":format!("model-{i}"),"kind":"check"}))
        .collect();
    fields.push(json!({"name":"save","label":"Save","kind":"button"}));
    state
        .receive(json!({"menu":{"id":9,"form":{"fields":fields,"values":{"id0":true}}}}))
        .unwrap();
    let wide = rows(&screen(&mut state, 62, 14));
    let first = wide.lines().find(|s| s.contains("model-0")).unwrap();
    assert!(
        first.contains("│› model-0") && first.find("[✓]").unwrap() < first.find("model-1").unwrap()
    );
    assert!(first.contains("model-2") && !first.contains("model-3"));
    press(&mut state, Right);
    press(&mut state, Down);
    press(&mut state, Char(' '));
    press(&mut state, Down);
    let narrow = rows(&screen(&mut state, 32, 10));
    assert!(narrow.contains("› model-6"));
    press(&mut state, Up);
    let form = state.menu.as_ref().unwrap().form.as_ref().unwrap();
    assert_eq!(form.index, 5);
    assert_eq!(form.values["id4"], true);
    let (r, _) = form.hits.iter().find(|(_, i)| *i == 3).unwrap();
    state.event(Event::Mouse(MouseEvent {
        kind: MouseEventKind::Down(crossterm::event::MouseButton::Left),
        column: r.right() - 2,
        row: r.y,
        modifiers: M::NONE,
    }));
    assert_eq!(state.menu.unwrap().form.unwrap().values["id3"], true);
}

#[test]
fn model_tables_keep_menu_actions_visible_and_display_all_in_the_viewer() {
    let mut state = home();
    let names: Vec<_> = (0..35).map(|i| format!("provider-model-{i:02}")).collect();
    state.receive(json!({"menu":{"id":10,"grid":names,"rows":[{"label":"Saved models"},{"label":"Edit"}]}})).unwrap();
    let wide = rows(&screen(&mut state, 130, 28));
    assert!(wide.contains("provider-model-00  │ provider-model-01"));
    assert!(wide.contains("provider-model-34"));
    let small = rows(&screen(&mut state, 42, 10));
    assert!(small.contains("35 total") && small.contains("Saved models") && small.contains("Edit"));
    state
        .receive(json!({"menu":{"id":11,"view":{"kind":"grid","text":names.join("\n")}}}))
        .unwrap();
    let small = rows(&screen(&mut state, 32, 10));
    assert!(small.contains("provider-model-00") && state.max_scroll > 0);
    for _ in 0..4 {
        press(&mut state, PageDown);
    }
    let end = rows(&screen(&mut state, 32, 10));
    assert!(end.contains("provider-model-34"));
}

#[test]
fn streaming_does_not_move_the_reading_position_inside_a_reply() {
    let mut s = home();
    let body = "Body line\n\n".repeat(45);
    s.receive(json!({"head":{"session":true,"id":"chat"},"commands":[],
        "rows":[{"kind":"assistant","text":body}]}))
        .unwrap();
    screen(&mut s, 80, 20);
    press(&mut s, F(1));
    key(&mut s, 'u');
    screen(&mut s, 80, 20);
    let top = s.draft.scroll.unwrap();
    assert!(top > 0);
    s.receive(json!({"edits":[[0,{"append":body}]]})).unwrap();
    screen(&mut s, 80, 20);
    assert_eq!(s.draft.scroll, Some(top));
    press(&mut s, Char('q'));
    screen(&mut s, 80, 20);
    assert_eq!(s.draft.scroll, None);
    assert!(s.max_scroll > top);
}

#[test]
fn completed_plan_folds_and_reopens_with_ctrl_t() {
    let mut s = home();
    s.receive(json!({"head":{"session":true,"id":"chat"},"commands":[],
        "rows":[{"kind":"plan","items":[{"status":"completed","content":"Run checks"}]}]}))
        .unwrap();
    let folded = rows(&screen(&mut s, 80, 20));
    assert!(folded.contains("✓ Todo · 1/1  ·  Ctrl+T expand"));
    assert!(!folded.contains("Run checks"));
    key(&mut s, 't');
    assert_eq!(
        s.out.pop().unwrap(),
        json!({"action":"quick","name":"tools"})
    );
    s.receive(json!({"toggle":true})).unwrap();
    assert!(rows(&screen(&mut s, 80, 20)).contains("╰─ ✓ Run checks"));
    press(&mut s, F(1));
    key(&mut s, 't');
    press(&mut s, Char('q'));
    assert_eq!(rows(&screen(&mut s, 80, 20)), folded);
}

#[test]
fn host_activity_and_expanded_tool_progress_survive_resizing() {
    let mut s = home();
    s.receive(json!({
        "head":{"session":true,"id":"chat","status":"Working","since":1,"activity":"Compacting context"},
        "commands":[],
        "rows":[
            {"kind":"plan","items":[
                {"status":"completed","content":"Read"},
                {"status":"in_progress","content":"Check"}
            ]},
            {"kind":"tool","name":"probe","text":"probe","progress":"12s · Processing"}
        ]
    }))
    .unwrap();
    s.receive(json!({"toggle":true})).unwrap();
    for w in [100, 48, 108] {
        let page = rows(&screen(&mut s, w, 24));
        for label in [
            "Compacting context (",
            "✓ Read",
            "Todo · 1/2",
            " Check",
            "12s · Processing",
        ] {
            assert_eq!(page.matches(label).count(), 1, "{page}");
        }
    }
}

#[test]
fn tool_tree_limits_branches_and_completion_has_no_meta_prefix() {
    let mut s = home();
    s.receive(json!({"head":{"session":true,"id":"chat","status":"Working"},"commands":[],"rows":[
        {"kind":"completion","text":"Worked for 31s • 2:53 PM"},
        {"kind":"tool","name":"apply_patch","summary":["M  commands.js","A  tool_tree.rs","D  third.js","A  fourth.js"],"done":true},
        {"kind":"tool","name":"view_image","summary":["test.png"]},
        {"kind":"tool","name":"shell","shell":true,"summary":["git status ; rg | cut ; cat ; cargo test && cargo build"],"done":true,"failed":true}
    ]})).unwrap();
    for w in [105, 42, 110] {
        let page = rows(&screen(&mut s, w, 26));
        assert!(
            page.lines().any(|l| l.trim() == "Worked for 31s • 2:53 PM"),
            "{page}"
        );
        for text in [
            "├─ M  commands.js",
            "├─ A  tool_tree.rs",
            "└─ …",
            "└─ test.png",
            "× shell · failed",
        ] {
            assert!(page.contains(text), "{page}");
        }
        assert!(!page.contains("fourth.js"));
        assert!(page.contains("git status ; rg | cut"));
    }
}

#[test]
fn network_results_align_and_both_socks_schemes_match_http() {
    let mut s = home();
    s.receive(json!({"menu":{"id":1,"view":{"kind":"assistant","text":
        "| Service | Result | Latency |\n| --- | --- | --- |\n| Codex | HTTP 200 | 45 ms |\n| Antigravity | Timeout | 8000 ms |"
    }}})).unwrap();
    for width in [40, 100] {
        let view = rows(&screen(&mut s, width, 15));
        let columns = |name: &str| {
            view.lines()
                .find(|l| l.contains(name))
                .unwrap()
                .chars()
                .enumerate()
                .filter_map(|(i, c)| (c == '│').then_some(i))
                .collect::<Vec<_>>()
        };
        assert_eq!(columns("Service").len(), 4);
        assert_eq!(columns("Service"), columns("Codex"));
        assert_eq!(columns("Service"), columns("Antigravity"));
        assert!(view.contains("8000 ms"));
    }
    s.receive(json!({"menu":{"id":2,"form":{
        "fields":[{"name":"a","label":"HTTP"},{"name":"b","label":"SOCKS"},{"name":"c","label":"SOCKS"}],
        "values":{"a":"http://localhost:7890","b":"socks5://localhost:7890","c":"socks5h://localhost:7890"}
    }}})).unwrap();
    let buf = screen(&mut s, 96, 18);
    let view = rows(&buf);
    for scheme in ["http://", "socks5://", "socks5h://"] {
        let (y, x) = view
            .lines()
            .enumerate()
            .find_map(|(y, line)| {
                line.split_once(scheme)
                    .map(|(prefix, _)| (y, prefix.chars().count()))
            })
            .unwrap();
        assert_eq!(buf[(x as u16, y as u16)].fg, crate::palette::TEAL);
    }
}

#[test]
fn attachment_minutes_stay_right_aligned_on_narrow_screens() {
    let mut s = home();
    s.receive(json!({"menu":{"id":1, "title":"Attachments","rows":[
        {"label":"Preview · 01a2a830-e912-733b-8ab2-e2ef8d7fc151#2","detail":"2026-12-26 15:32"},
        {"label":"Preview · a.png","detail":"2026-12-25 00:03"},
        {"label":"Preview · b.png","detail":""}
    ]}}))
    .unwrap();
    for width in [96, 40, 64] {
        let view = rows(&screen(&mut s, width, 14));
        let previews: Vec<_> = view.lines().filter(|l| l.contains("Preview")).collect();
        assert_eq!(previews.len(), 3);
        assert!(previews[0].ends_with("2026-12-26 15:32 │"), "{view}");
        assert!(previews[1].ends_with("2026-12-25 00:03 │"), "{view}");
        assert!(!previews[2].contains("2026-"));
    }
}

#[test]
fn long_model_and_attachment_menus_keep_the_selected_row_visible() {
    let mut s = home();
    let mut models = vec![json!({"label":"Thinking effort","detail":"high"})];
    models.extend((0..35).map(|i| json!({"label":format!("Model {i}"),"group":1})));
    s.receive(json!({"menu":{"id":1,"rows":models}})).unwrap();
    let view = rows(&screen(&mut s, 96, 24));
    let mut lines = view
        .lines()
        .skip_while(|r| !r.contains("Thinking effort"))
        .skip(1);
    assert!(lines.next().unwrap().contains("─────"));
    assert!(lines.next().unwrap().contains("Model 0"));
    press(&mut s, Up);
    assert!(rows(&screen(&mut s, 48, 9)).contains("› Model 34"));

    s.receive(json!({"menu":{"id":2,"rows":[
        {"label":"Paste"},{"label":"Image path"},{"label":"Preview one","group":1},
        {"label":"Preview two","group":1},{"label":"Remove one","group":2}
    ]}}))
    .unwrap();
    let view = rows(&screen(&mut s, 60, 16));
    assert_eq!(
        view.lines()
            .filter(|r| r.starts_with("│ ") && r.contains("─────"))
            .count(),
        2
    );
    for label in [
        "Paste",
        "Image path",
        "Preview one",
        "Preview two",
        "Remove one",
    ] {
        assert!(rows(&screen(&mut s, 48, 7)).contains(&format!("› {label}")));
        press(&mut s, Down);
    }
}

#[test]
fn list_divider_tracks_visible_groups_during_filtering_and_scrolling() {
    let mut s = home();
    s.receive(json!({"menu":{"id":9,"rows":[
        {"label":"Codex"},{"label":"Claude"},{"label":"Gemini"},{"label":"DSH"},
        {"label":"Add custom ACP agent","group":1},{"label":"Rescan","group":1}
    ]}}))
    .unwrap();
    for _ in 0..4 {
        press(&mut s, Char('j'));
    }
    let view = rows(&screen(&mut s, 60, 8));
    let mut lines = view.lines().skip_while(|r| !r.contains("DSH")).skip(1);
    assert!(lines.next().unwrap().contains("─────"));
    assert!(lines.next().unwrap().contains("› Add custom"));
    press(&mut s, Char('/'));
    press(&mut s, Char('d'));
    let view = rows(&screen(&mut s, 60, 15));
    let mut lines = view.lines().skip_while(|r| !r.contains("DSH")).skip(1);
    assert!(lines.next().unwrap().contains("─────"));
    assert!(lines.next().unwrap().contains("Add custom"));
    press(&mut s, Char('d'));
    let view = rows(&screen(&mut s, 60, 15));
    assert!(view.contains("Add custom"));
    assert!(
        !view
            .lines()
            .any(|r| r.starts_with("│ ") && r.contains("─────"))
    );
}

#[test]
fn session_menu_divider_skips_navigation_and_collapses_on_small_screens() {
    let mut s = home();
    s.receive(json!({"menu":{"id":10,"rows":[
        {"label":"Model & effort"},{"label":"Permission mode"},{"label":"More"},
        {"label":"Rename","group":1},{"label":"Pin","group":1},{"label":"Delete","group":1}
    ]}}))
    .unwrap();
    let view = rows(&screen(&mut s, 80, 18));
    let mut lines = view.lines().skip_while(|r| !r.contains("More")).skip(1);
    assert!(lines.next().unwrap().contains("─────"));
    assert!(lines.next().unwrap().contains("Rename"));
    for _ in 0..3 {
        press(&mut s, Char('j'));
    }
    assert!(rows(&screen(&mut s, 38, 7)).contains("› Rename"));
    press(&mut s, Char('/'));
    press(&mut s, Char('p'));
    assert!(rows(&screen(&mut s, 80, 18)).contains("Pin"));
}

#[test]
fn hive_has_one_hub_and_consistent_host_colors_after_resize() {
    let mut s = home();
    let mut devices = vec![];
    let mut entries = vec![];
    for (color, name) in ["localpc", "infini", "qh01", "lab4", "lab5"]
        .iter()
        .enumerate()
    {
        let count = [4, 1, 3, 2, 1][color];
        let agents = (0..count)
            .map(|i| json!({"label":format!("Agent{i}"),"state":"Ready"}))
            .collect::<Vec<_>>();
        devices.push(json!({"name":name, "color":color, "local":color == 0, "agents":agents}));
        entries.push(json!({"label":name, "value":name, "color":color}));
    }
    for n in [3, 4, 5] {
        s.receive(json!({"menu":{"id":8,"rows":entries[..n],"hive":{"layout":"B","devices":devices[..n],"activity":[]}}})).unwrap();
        for width in [76, 116, 180] {
            let view = rows(&screen(&mut s, width, 90));
            assert_eq!(view.matches("Hive").count(), 2, "{view}");
            assert_eq!(view.matches("").count(), n - 1, "{view}");
            if n == 3 && width == 180 {
                let column = |line: &str, c: char| line.chars().position(|x| x == c).unwrap();
                let mut map = view
                    .lines()
                    .skip_while(|s| !s.contains("────────┬────────"));
                let center = column(map.next().unwrap(), '┬');
                for line in map {
                    if line.contains('┴') {
                        assert_eq!(column(line, '┴'), center);
                        break;
                    }
                    assert_eq!(line.chars().nth(center), Some('│'), "{line}");
                }
            }
        }
    }
    for layout in ["A", "B", "D", "E"] {
        s.receive(json!({"update":8, "hiveLayout":layout})).unwrap();
        let buf = screen(&mut s, 180, 90);
        let view = rows(&buf);
        assert!(
            view.contains(" Ready") && view.matches('').count() > 1,
            "{layout}"
        );
        let mut colors = std::collections::HashSet::new();
        for name in ["localpc", "infini", "qh01", "lab4", "lab5"] {
            let mut matches = buf
                .content
                .chunks(180)
                .flat_map(|row| row.windows(name.len()))
                .filter(|cells| cells.iter().map(|c| c.symbol()).collect::<String>() == name)
                .map(|cells| cells[0].fg);
            let color = matches.next().unwrap();
            assert!(colors.insert(color));
            assert_eq!(matches.next(), Some(color), "{layout} {name}");
            assert!(matches.all(|c| c == color));
        }
    }
}

#[test]
fn sidebar_cycles_between_host_and_last_chat_and_opens_live_hive() {
    let mut s = home();
    let mut recent = vec![
        json!({"title":"Home","value":{"action":"host"}}),
        json!({"title":"Hive","value":{"action":"hive"}}),
        json!({"title":"Menu","value":{"action":"menu"}}),
    ];
    recent.extend(s.recent.clone());
    s.receive(json!({"recent":recent})).unwrap();
    press(&mut s, F(2));
    press(&mut s, Char('g'));
    press(&mut s, Char('k'));
    assert!(rows(&screen(&mut s, 95, 18)).contains("Title 54"));
    press(&mut s, Down);
    press(&mut s, Enter);
    assert_eq!(s.out.last().unwrap()["name"], "host");
    press(&mut s, Char('l'));
    assert_eq!(s.out.last().unwrap()["name"], "host");
    key(&mut s, 'n');
    press(&mut s, Char('l'));
    assert_eq!(s.out.last().unwrap()["name"], "hive");
    s.out.clear();
    let data = json!({"devices":[{"name":"Home","agents":[{"label":"Codex","backend":"codex","state":"Working"}]},
        {"name":"Lab","agents":[{"label":"DSH","backend":"dsh","state":"Waiting"}]}],
        "activity":[{"host":"home","label":"Codex","state":"Working"},{"host":"lab","label":"DSH","state":"Waiting"}]});
    s.receive(json!({"menu":{"id":7,"rows":[{"label":"Home","value":"home"},{"label":"Lab","value":"lab"}],"hive":data}})).unwrap();
    assert!(crate::hive::working(&s.menu.as_ref().unwrap().data["hive"]));
    press(&mut s, Down);
    for (id, name) in [
        ("A", "Device clusters"),
        ("B", "Device hub"),
        ("D", "Agent matrix"),
        ("E", "Honeycomb"),
    ] {
        press(&mut s, Char('v'));
        assert_eq!(
            s.out.pop().unwrap(),
            json!({"action":"hiveLayout","menu":7})
        );
        s.receive(json!({"update":7,"hiveLayout":id})).unwrap();
        for (w, h) in [(20, 6), (34, 12), (88, 18), (110, 26), (150, 38)] {
            let view = rows(&screen(&mut s, w, h));
            assert!(view.contains("Lab"), "{view}");
            if w >= 110 {
                for text in [name, "Home", "Lab", "Devices", "Activity"] {
                    assert!(view.contains(text), "{view}");
                }
                assert!(!view.contains(''));
                let has_dots = |line: &str| line.chars().any(|c| "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏".contains(c));
                assert!(view.lines().skip(1).any(has_dots), "{view}");
                if id == "D" {
                    for text in ["Ready", "Working", "Waiting"] {
                        assert!(view.contains(text), "{view}");
                    }
                }
            }
        }
        press(&mut s, Char('i'));
        let expanded = rows(&screen(&mut s, 110, 26));
        for text in [
            "DSH",
            "Devices",
            "Activity",
            "Lab",
            "Home",
            "shrink activity",
        ] {
            assert!(expanded.contains(text), "{expanded}");
        }
    }
    press(&mut s, Char('i'));
    s.receive(json!({"update":7,"sessionRows":[{"label":"Lab","value":"lab","detail":"Unavailable","error":"Update PUA Host"}],
        "hive":{"devices":[{"name":"Lab","agents":[],"error":"Update PUA Host"}],"activity":[]}})).unwrap();
    assert!(!crate::hive::working(
        &s.menu.as_ref().unwrap().data["hive"]
    ));
    let failed = rows(&screen(&mut s, 150, 38));
    assert!(
        failed.contains("Unavailable") && failed.contains("Update PUA Host"),
        "{failed}"
    );
    press(&mut s, Char('/'));
    press(&mut s, Char('v'));
    assert!(s.out.is_empty());
    press(&mut s, Enter);
    assert!(s.out.is_empty());
}

#[test]
fn thinking_preview_tracks_visual_lines_and_folds_before_the_reply() {
    let mut state = home();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;
    let mut head = json!({"session":true,"id":"chat","status":"Working","activity":"Thinking",
        "since":now-67000,"stopTarget":{"instanceId":"session","turnToken":1},"agent":"DSH"});
    state
        .receive(json!({"head":head,"commands":[],"rows":[
            {"kind":"user","text":"Check"},
            {"kind":"thinking","text":"first\nsecond\nthird\nfourth","since":now-32000},
        ]}))
        .unwrap();
    let live = rows(&screen(&mut state, 92, 24));
    assert!(
        live.contains("Thinking · 32s") && live.contains("Thinking (1m 07s · esc to interrupt)"),
        "{live}"
    );
    assert!(!live.contains("first"));
    assert!(live.contains("│ second") && live.contains("│ third") && live.contains("╰ fourth"));
    state
        .receive(json!({"edits":[[1,{"append":"\n01234567890123456789012345678901完成\n"}]]}))
        .unwrap();
    let narrow = rows(&screen(&mut state, 40, 24));
    assert!(
        !narrow.contains("third") && narrow.contains("│ fourth") && narrow.contains("╰ 完"),
        "{narrow}"
    );
    let wide = rows(&screen(&mut state, 92, 24));
    assert!(
        wide.contains("│ third") && wide.contains("╰ 0123456789"),
        "{wide}"
    );
    head["activity"] = json!("Generating");
    state.receive(json!({"head":head,"commands":[],"edits":[
        [1,{"kind":"thinking","done":true,"duration":33000,"text":"first\nsecond\nthird\nfourth"}],
        [2,{"kind":"assistant","text":"Ready!"}]
    ]})).unwrap();
    let folded = rows(&screen(&mut state, 92, 24));
    assert!(
        folded.contains("✓ Thinking · 33s")
            && folded.contains("Generating (1m")
            && folded.contains("Ready!")
    );
    assert!(!folded.contains("fourth"));
    press(&mut state, F(1));
    key(&mut state, 't');
    let expanded = rows(&screen(&mut state, 92, 24));
    assert!(
        expanded.contains("│ first") && expanded.contains("╰ fourth"),
        "{expanded}"
    );
    key(&mut state, 't');
    assert!(!rows(&screen(&mut state, 92, 24)).contains("first"));
}

#[test]
fn thinking_time_is_muted_in_live_expanded_and_collapsed_rows() {
    let mut s = home();
    for (done, expanded) in [(false, false), (true, false), (true, true)] {
        s.receive(
            json!({"head":{"session":true,"id":"a"},"commands":[],"rows":[
                {"kind":"thinking","duration":8000,"text":"step","done":done},
                {"kind":"tool","name":"read","text":"error","done":true,"failed":true}
            ]}),
        )
        .unwrap();
        s.expanded = expanded;
        let buf = screen(&mut s, 100, 20);
        let check = |label: &str, fg| {
            let cells = buf
                .content
                .windows(label.len())
                .find(|cells| cells.iter().map(|c| c.symbol()).collect::<String>() == label)
                .unwrap_or_else(|| panic!("{label}: {}", rows(&buf)));
            assert!(cells.iter().all(|cell| cell.fg == fg), "{label}");
        };
        check("8s", crate::palette::SUBTEXT0);
        if done && !expanded {
            check("1 tool call", crate::palette::SUBTEXT0);
            check("1 failed", crate::palette::CORAL);
        }
    }
}

#[test]
fn mixed_activity_folds_per_reply_and_keeps_live_thinking_visible() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"a","status":"Working"},"commands":[],"rows":[
            {"kind":"user","text":"check"},
            {"kind":"thinking","text":"phase A","duration":61000,"done":true},
            {"kind":"tool","name":"bash","text":"bash  one","done":true},
            {"kind":"thinking","text":"phase B","duration":3100,"done":true},
            {"kind":"tool","name":"read","text":"read  two","done":true,"failed":true},
            {"kind":"assistant","text":"update"},
            {"kind":"tool","name":"read","text":"read  three","done":true},
            {"kind":"thinking","text":"phase C"}
        ]}),
    )
    .unwrap();
    let page = rows(&screen(&mut s, 110, 35));
    assert!(
        page.contains("Thinking · 1m 04s · 2 tool calls · 1 failed"),
        "{page}"
    );
    assert!(page.contains("1 tool call  ·  Ctrl+T expand") && page.contains("╰ phase C"));
    assert!(!page.contains("phase A") && !page.contains("phase B"));
    s.receive(json!({"edits":[[7,{"kind":"thinking","text":"phase C","done":true}],[8,{"kind":"assistant","text":"final"}]]})).unwrap();
    let folded = rows(&screen(&mut s, 110, 35));
    assert_eq!(folded.matches("Ctrl+T expand").count(), 2);
    assert!(folded.contains("Thinking · 1 tool call"));
    s.receive(json!({"toggle":true})).unwrap();
    let expanded = rows(&screen(&mut s, 110, 35));
    for text in [
        "phase A",
        "bash  one",
        "phase B",
        "read  two",
        "update",
        "read  three",
        "phase C",
        "final",
    ] {
        assert!(expanded.contains(text), "{expanded}");
    }
}

#[test]
fn only_active_selection_rows_paint_a_background_while_cards_stay_transparent() {
    let mut s = home();
    let home_buf = screen(&mut s, 96, 22);
    assert!(home_buf.content.iter().all(|c| c.bg == Color::Reset));

    press(&mut s, Char('/'));
    let slash_buf = screen(&mut s, 96, 22);
    let bg_rows: Vec<_> = (0..22)
        .filter(|&y| (0..96).any(|x| slash_buf[(x, y)].bg != Color::Reset))
        .collect();
    assert_eq!(bg_rows.len(), 1);
    let sy = bg_rows[0];
    assert_eq!(slash_buf[(3, sy)].bg, crate::palette::SELECT_BG);

    s.receive(json!({"menu":{"id":20,"title":"Menu","rows":[{"label":"First","detail":"one"},{"label":"Second","detail":"two"}]}}))
        .unwrap();
    let menu_buf = screen(&mut s, 80, 16);
    let menu_bg_rows: Vec<_> = (0..16)
        .filter(|&y| (0..80).any(|x| menu_buf[(x, y)].bg != Color::Reset))
        .collect();
    assert_eq!(menu_bg_rows.len(), 1);
    assert_eq!(
        menu_buf[(20, menu_bg_rows[0])].bg,
        crate::palette::SELECT_BG
    );

    s.receive(json!({"menu":{"id":21,"title":"Channel","form":{
        "fields":[{"name":"a","label":"Preset","kind":"choice","choices":[{"label":"DeepSeek","value":"ds"},{"label":"OpenAI","value":"oa"}]},{"name":"b","label":"Name"}],
        "values":{"a":"ds","b":"Gateway"}
    }}}))
    .unwrap();
    let form_buf = screen(&mut s, 88, 14);
    let form_bg_rows: Vec<_> = (0..14)
        .filter(|&y| (0..88).any(|x| form_buf[(x, y)].bg != Color::Reset))
        .collect();
    assert_eq!(form_bg_rows.len(), 1);
    assert_eq!(
        form_buf[(10, form_bg_rows[0])].bg,
        crate::palette::SELECT_BG
    );

    let mut f2 = home();
    press(&mut f2, F(2));
    press(&mut f2, Char('G'));
    let f2_buf = screen(&mut f2, 152, 34);
    let f2_bg_rows: Vec<_> = (0..34)
        .filter(|&y| (0..152).any(|x| f2_buf[(x, y)].bg != Color::Reset))
        .collect();
    assert_eq!(f2_bg_rows.len(), 1);
    let ty = f2_bg_rows[0];
    assert_eq!(f2_buf[(3, ty)].bg, crate::palette::SELECT_BG);
    assert_eq!(f2_buf[(5, ty + 1)].bg, Color::Reset);
}

#[test]
fn alt_a_opens_agents_from_sidebar_and_ctrl_a_edits_even_with_custom_bindings() {
    let mut s = home();
    let alt_a = || Event::Key(KeyEvent::new(Char('a'), M::ALT));
    press(&mut s, F(2));
    assert_eq!(s.out.pop().unwrap()["action"], "refreshRecent");
    s.event(alt_a());
    assert_eq!(s.out.pop().unwrap()["name"], "agent");
    s.event(Event::Paste("one\n中文".into()));
    s.head["keys"] = json!({"ctrl+a":"agent","alt+a":"switch"});
    key(&mut s, 'a');
    assert_eq!(s.draft.edit.pos, 4);
    key(&mut s, 'a');
    assert_eq!(s.draft.edit.pos, 0);
    assert!(s.out.is_empty());
    s.event(alt_a());
    assert_eq!(s.out.pop().unwrap()["name"], "switch");
    assert_eq!(s.draft.edit.text, "one\n中文");
}

#[test]
fn prompt_completion_and_agent_selection_do_not_submit_or_steal_panel_focus() {
    let mut s = home();
    s.commands = vec![
        ("art".into(), String::new(), "pua".into()),
        ("artifact".into(), String::new(), "pua".into()),
    ];
    s.event(Event::Paste("/ar".into()));
    press(&mut s, Down);
    press(&mut s, F(2));
    assert_eq!(s.out.pop().unwrap()["action"], "refreshRecent");
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "/ar");
    press(&mut s, Tab);
    assert!(rows(&screen(&mut s, 150, 25)).contains("Ctrl+L complete"));
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "/artifact ");
    assert!(s.panels.focus.is_none());
    press(&mut s, Char('2'));
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "/artifact 2");
    assert!(s.out.is_empty());
    key(&mut s, 'a');
    assert!(s.out.is_empty());
    assert_eq!(s.draft.edit.pos, 0);
    s.event(Event::Key(KeyEvent::new(Char('a'), M::ALT)));
    assert_eq!(
        s.out.pop().unwrap(),
        json!({"action":"quick","name":"agent"})
    );
    assert_eq!(s.draft.edit.text, "/artifact 2");
    press(&mut s, Enter);
    assert_eq!(s.out.pop().unwrap()["text"], "/artifact 2");
    s.event(Event::Paste("/unknown".into()));
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "/unknown");
    assert!(s.out.is_empty());
}

#[test]
fn long_command_reveals_previous_duration_and_result_once_without_truncation() {
    let mut s = home();
    let done = "Worked for 5m 3s • 9:45 PM";
    s.receive(
        json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":[
            {"kind":"assistant","text":"previous reply"},
            {"kind":"completion","text":done},
            {"kind":"meta","text":"/artifact …"}
        ]}),
    )
    .unwrap();
    let result = format!(
        "/artifact\n\n## Report\n\n{}last line",
        "many lines\n\n".repeat(96)
    );
    let update =
        |text: &str, reveal| json!({"edits":[[2,{"kind":"command","text":text,"reveal":reveal}]]});
    s.receive(update("/artifact\n\nNo artifacts in this session.", true))
        .unwrap();
    assert!(rows(&screen(&mut s, 80, 20)).contains("No artifacts in this session."));
    assert_eq!(s.draft.scroll, None);
    s.receive(update(&result, true)).unwrap();
    let first = rows(&screen(&mut s, 80, 20));
    assert!(first.contains(done) && first.contains("/artifact") && first.contains("Report"));
    assert!(!first.contains("last line") && first.contains("Esc to follow"));
    press(&mut s, F(1));
    press(&mut s, Char('G'));
    assert!(rows(&screen(&mut s, 80, 20)).contains("last line"));
    press(&mut s, Esc);
    s.receive(update(&result, false)).unwrap();
    assert!(rows(&screen(&mut s, 80, 20)).contains("last line"));
    s.draft.scroll = Some(0);
    s.receive(update(&result, true)).unwrap();
    assert!(rows(&screen(&mut s, 80, 20)).contains("previous reply"));
}

#[test]
fn inline_skills_have_their_own_completion_and_preserve_draft() {
    let mut s = home();
    s.commands = vec![
        ("review".into(), String::new(), "pua".into()),
        ("$review".into(), String::new(), "pua".into()),
    ];
    press(&mut s, Char('/'));
    assert_eq!(s.suggestions().len(), 1);
    assert_eq!(s.suggestions()[0].0, "review");
    press(&mut s, Esc);
    for c in "请 $rev 检查".chars() {
        press(&mut s, Char(c));
    }
    for _ in 0..3 {
        press(&mut s, Left);
    }
    assert_eq!(s.suggestions()[0].0, "$review");
    assert!(!rows(&screen(&mut s, 100, 25)).contains("/$review"));
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "请 $review 检查");
    assert!(s.suggestions().is_empty());
    press(&mut s, End);
    press(&mut s, Char(' '));
    press(&mut s, Char('$'));
    press(&mut s, Esc);
    assert!(s.suggestions().is_empty());
    assert_eq!(s.draft.edit.text, "请 $review 检查 $");
    assert!(s.out.is_empty());
    press(&mut s, Char('r'));
    press(&mut s, Enter);
    press(&mut s, Enter);
    assert_eq!(
        s.out.last().unwrap()["text"].as_str().unwrap().trim(),
        "请 $review 检查 $review"
    );
}

#[test]
fn recent_animates_only_while_loading_and_visible() {
    let mut s = home();
    s.receive(json!({"recent":[{"title":"Recent · ","loading":true,"value":{"action":"resume"}}]}))
        .unwrap();
    assert!(!s.animating_recent());
    press(&mut s, F(2));
    assert!(s.animating_recent());
    let first = rows(&screen(&mut s, 120, 30));
    assert!(first.contains("Recent · "));
    assert!(
        first
            .chars()
            .any(|c| ('\u{ee06}'..='\u{ee0b}').contains(&c))
    );
    s.receive(json!({"recent":[{"title":"Recent · 0","value":{"action":"resume"}}]}))
        .unwrap();
    assert!(!s.animating_recent());
    assert!(rows(&screen(&mut s, 120, 30)).contains("Recent · 0"));
}

#[test]
fn prompt_history_keeps_browsing_until_edited_and_stays_in_session() {
    let mut s = home();
    s.receive(json!({"rows":[
        {"kind":"user","text":"first"},
        {"kind":"user","text":"injected","source":"injected"},
        {"kind":"assistant","text":"response"},
        {"kind":"user","text":"前\n后"},
        {"kind":"user","text":"summary","source":"compaction"}
    ]}))
    .unwrap();
    press(&mut s, Up);
    assert_eq!(s.draft.edit.text, "前\n后");
    press(&mut s, Left);
    press(&mut s, Up);
    assert_eq!(s.draft.edit.text, "first");
    press(&mut s, Up);
    assert_eq!(s.draft.edit.text, "first");
    press(&mut s, Down);
    assert_eq!(s.draft.edit.text, "前\n后");
    press(&mut s, Down);
    assert_eq!(s.draft.edit.text, "");
    press(&mut s, Up);
    press(&mut s, Char('!'));
    press(&mut s, Up);
    assert_eq!(s.draft.edit.text, "前\n后!");
    assert_eq!(s.draft.edit.pos, 3);
    s.receive(json!({"head":{"id":"another"},"commands":[],"rows":[]}))
        .unwrap();
    press(&mut s, Up);
    assert!(s.draft.edit.text.is_empty());
}

#[test]
fn prompt_history_loads_visible_images_and_restores_offsets_without_clobbering_edits() {
    let mut s = home();
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
    s.receive(
        json!({"head":{"id":"a","session":true},"commands":[],"rows":[
            {"kind":"user","text":"old","imageMarks":[[0,1]],"imageRefs":["old-ref"]},
            {"kind":"assistant","text":"line\n".repeat(60)},
            {"kind":"user","text":"前后","imageMarks":[[0,3],[3,2]],"imageRefs":["a","b"]}
        ]}),
    )
    .unwrap();
    let buf = rows(&screen(&mut s, 90, 28));
    assert!(buf.contains("[Image #3]前 [Image #2]后"), "{buf}");
    assert_eq!(s.out.len(), 2);
    assert_eq!(s.out[0]["imageId"], "a");
    assert_eq!(s.out[1]["imageId"], "b");
    s.out.clear();
    for (request, id) in [(1, "a"), (2, "b")] {
        s.receive(
            json!({"historyImage":{"draft":"a","imageId":id,"base64":png,"request":request}}),
        )
        .unwrap();
    }
    let buf = rows(&screen(&mut s, 90, 28));
    assert!(buf.contains('▀') || !s.placements.is_empty(), "{buf}");
    assert!(s.out.is_empty());
    press(&mut s, Up);
    let ids = s.draft.edit.image_ids();
    assert_eq!(s.out[0]["attachment"], ids[0]);
    assert_eq!(s.out[1]["attachment"], ids[1]);
    assert_eq!(s.draft.edit.image_offsets(), [0, 3]);
    press(&mut s, Left);
    press(&mut s, Backspace);
    press(&mut s, Char('新'));
    for id in &ids {
        s.receive(json!({"historyImage":{"draft":"a","attachment":id,"base64":png}}))
            .unwrap();
    }
    assert_eq!(s.draft.edit.text, "[Image #3]前新后");
    press(&mut s, Enter);
    let sent = s.out.last().unwrap();
    assert_eq!(sent["imageIds"], json!([ids[0]]));
    assert_eq!(sent["imageOffsets"], json!([0]));
    assert_eq!(sent["text"], "前新后");
    press(&mut s, Up);
    assert_eq!(s.draft.edit.text, "[Image #3]前[Image #2]后");
    press(&mut s, Down);
    assert!(s.draft.edit.images.is_empty());
    s.receive(json!({"historyImage":{"draft":"a","attachment":ids[0],"base64":png}}))
        .unwrap();
    assert!(s.draft.edit.text.is_empty());
    s.draft.scroll = Some(3);
    screen(&mut s, 52, 17);
    assert!(s.out.iter().any(|e| e["imageId"] == "old-ref"));
}

#[test]
fn interrupt_border_clears_only_crossing_glyphs_and_restores_the_transcript() {
    for (width, glyph) in [(80, "重"), (80, "🍵"), (82, "重"), (46, "重")] {
        let mut term = Terminal::new(TestBackend::new(width, 17)).unwrap();
        let mut dialog = crate::interrupt::Interrupt::default();
        let mut area = Rect::default();
        let background = glyph.repeat(width as usize / 2);
        for visible in [false, true, false] {
            term.draw(|f| {
                for y in 0..17 {
                    f.render_widget(background.as_str(), Rect::new(0, y, width, 1));
                }
                if visible {
                    area = dialog.draw(f, Color::Cyan);
                }
            })
            .unwrap();
            let buffer = term.backend().buffer();
            if visible {
                for y in area.rows().map(|line| line.y) {
                    let (left, right) = match y - area.top() {
                        0 => ("╭", "╮"),
                        6 => ("╰", "╯"),
                        _ => ("│", "│"),
                    };
                    assert_eq!(buffer[(area.left(), y)].symbol(), left);
                    assert_eq!(buffer[(area.right() - 1, y)].symbol(), right);
                    if area.x >= 2 {
                        assert_eq!(buffer[(area.x / 2 * 2 - 2, y)].symbol(), glyph);
                    }
                }
            } else {
                for x in (0..width).step_by(2) {
                    assert_eq!(buffer[(x, 6)].symbol(), glyph);
                }
            }
        }
    }
}

#[test]
fn prompt_actions_keep_draft_and_replace_lost_images_at_their_original_offsets() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":[
            {"kind":"user","text":"前后","imageMarks":[[3,1],[3,2]],"imageRefs":["a","b"]},
            {"kind":"assistant","text":"done"}
        ]}),
    )
    .unwrap();
    screen(&mut s, 110, 32);
    s.receive(json!({"historyImage":{"draft":"chat","imageId":"a","request":1}}))
        .unwrap();
    let buf = screen(&mut s, 110, 32);
    let text = rows(&buf);
    let y = text
        .lines()
        .position(|l| l.contains("[Image not found][Image #2]后"))
        .unwrap();
    assert!(
        buf.content[y * 110..(y + 1) * 110]
            .iter()
            .any(|c| c.symbol() == "[" && c.fg == crate::palette::CORAL)
    );
    press(&mut s, Up);
    let id = s.draft.edit.image_ids()[0];
    s.receive(json!({"historyImage":{"draft":"chat","imageId":"a","attachment":id}}))
        .unwrap();
    assert_eq!(s.draft.edit.text, "前[Image not found][Image #2]后");
    assert_eq!(s.draft.edit.image_offsets(), vec![3, 3]);
    assert_eq!(s.draft.edit.prompt(), "前后");
    press(&mut s, F(1));
    press(&mut s, Char('g'));
    let bar = screen(&mut s, 110, 32);
    assert!(rows(&bar).contains("c reply · C prompt"));
    assert_shortcut(&bar, "C prompt");
    for width in [110, 83, 53, 40, 30, 20] {
        assert_shortcut(&screen(&mut s, width, 32), "q back");
    }
    for (key, choice) in [
        (Enter, json!(null)),
        (Char('C'), json!("prompt")),
        (Char('i'), json!("images")),
    ] {
        press(&mut s, key);
        assert_eq!(
            s.out.pop(),
            Some(json!({"action":"promptAction","draft":"chat","prompt":0,"choice":choice}))
        );
    }
    assert!(s.reading);
    assert_eq!(s.draft.edit.prompt(), "前后");
}

#[test]
fn streamed_file_references_use_the_active_workspace_without_editing_the_reply() {
    let mut state = home();
    let start = "[main.rs](file:///work/app/src/main.rs";
    state
        .receive(json!({
            "commands":[],"head":{"session":true,"id":"demo","cwd":"/work/app"},
            "rows":[{"kind":"assistant","text":start}]
        }))
        .unwrap();
    screen(&mut state, 100, 18);
    state
        .receive(json!({"edits":[[0,{"append":"#L12-L14)"}]]}))
        .unwrap();
    let result = rows(&screen(&mut state, 100, 18));
    assert!(result.contains("main.rs (src/main.rs:12-14)"));
    state
        .receive(json!({"commands":[],"head":{"session":true,"id":"demo","cwd":"/work"}}))
        .unwrap();
    let changed = rows(&screen(&mut state, 100, 18));
    assert!(changed.contains("main.rs (app/src/main.rs:12-14)"));
    assert_eq!(
        state.rows[0].doc.as_ref().unwrap().source(),
        format!("{start}#L12-L14)")
    );
}

#[test]
fn question_body_uses_markdown_without_changing_command_or_answer_text() {
    let mut s = home();
    for input in [false, true] {
        for md in [true, false] {
            let mut menu = json!({"id":1,"title":"Dialog","detail":"**Confirm** `config.toml`","detailDivider":true,"detailMarkdown":md,"input":input});
            if !input {
                menu["rows"] = json!([{"label":"Yes"}]);
            }
            s.receive(json!({"menu":menu})).unwrap();
            let buf = screen(&mut s, 58, 11);
            let page = rows(&buf);
            assert_eq!(page.contains("**Confirm** `config.toml`"), !md);
            if md {
                assert!(page.contains("Confirm config.toml"));
                assert!(
                    buf.content.iter().any(|c| c.symbol() == "C"
                        && c.modifier.contains(ratatui::style::Modifier::BOLD))
                );
                assert!(
                    buf.content
                        .iter()
                        .any(|c| c.symbol() == "c" && c.fg == crate::palette::AQUA)
                );
            }
        }
    }
}

#[test]
fn folded_history_only_requests_visible_tool_details_once_per_expansion() {
    let mut s = home();
    s.receive(json!({
        "head":{"session":true,"id":"active","status":"Ready"},
        "commands":[],
        "rows":[{"kind":"tool","text":"read","detailRef":"epoch","done":true}]
    }))
    .unwrap();
    screen(&mut s, 90, 22);
    assert!(!s.out.iter().any(|m| m["action"] == "toolDetail"));
    s.receive(json!({"toggle":true})).unwrap();
    screen(&mut s, 90, 22);
    screen(&mut s, 80, 22);
    let requests: Vec<_> = s
        .out
        .iter()
        .filter(|m| m["action"] == "toolDetail")
        .collect();
    assert_eq!(requests.len(), 1);
    assert_eq!(
        requests[0],
        &json!({"action":"toolDetail","draft":"active","instance":"epoch","row":0})
    );
}

#[test]
fn block_navigation_follows_prompts_and_copies_unwrapped_source() {
    let mut s = home();
    let source = "if ready:\n\tprint('中文 and a long string which wraps at narrow widths')  \n\n";
    s.receive(json!({"head":{"session":true,"id":"blocks"},"commands":[],"rows":[
        {"kind":"user","text":"one"},
        {"kind":"assistant","text":format!("> hello\n\n```python linenums\n{source}```\n\n> ~~~bash\n> echo hi\n> ~~~")},
        {"kind":"user","text":"two"},
        {"kind":"assistant","text":"no fenced code, only `inline`"},
        {"kind":"user","text":"three"},
        {"kind":"assistant","text":"~~~zsh\nlast\n~~~"}
    ]})).unwrap();
    screen(&mut s, 108, 18);
    press(&mut s, F(1));
    press(&mut s, Char('{'));
    let buf = screen(&mut s, 108, 18);
    assert!(rows(&buf).contains("Block 3/3"));
    assert_shortcut(&buf, "{/} block");
    assert_shortcut(&buf, "y code");
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "last\n");
    press(&mut s, Char('['));
    press(&mut s, Char('['));
    press(&mut s, Char('y'));
    assert!(
        s.out.is_empty(),
        "must not take the visible block from the next reply"
    );
    press(&mut s, Char('['));
    screen(&mut s, 108, 28);
    press(&mut s, Char('y'));
    assert!(s.out.is_empty() && s.notice.contains("Select"));
    press(&mut s, Char('}'));
    let narrow = screen(&mut s, 34, 18);
    assert!(rows(&narrow).contains("Block 1/3"));
    assert_eq!(narrow[(2, 1)].fg, crate::palette::SKY);
    assert_eq!(narrow[(5, 1)].fg, Color::from_u32(0xffbc03));
    press(&mut s, Char('y'));
    assert_eq!(
        s.out.pop().unwrap(),
        json!({"action":"copyBlock","draft":"blocks","text":source})
    );
    press(&mut s, Char('}'));
    let buf = screen(&mut s, 88, 20);
    assert!(rows(&buf).lines().nth(1).unwrap().contains(" bash"));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "echo hi\n");
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop().unwrap()["prompt"], 0);
    press(&mut s, Char(']'));
    press(&mut s, Char(']'));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "last\n");
    press(&mut s, Char('q'));
    assert!(s.transcript.block_status().is_none());
}

#[test]
fn scrolling_drops_offscreen_selection_but_keeps_the_current_tall_block() {
    let mut s = home();
    let first = "early\n".repeat(45);
    s.receive(
        json!({"head":{"session":true,"id":"scroll"},"commands":[],"rows":[
            {"kind":"user","text":"earlier prompt"},
            {"kind":"assistant","text":format!("~~~\n{first}~~~")},
            {"kind":"user","text":"latest prompt"},
            {"kind":"assistant","text":"~~~\nlatest\n~~~"}
        ]}),
    )
    .unwrap();
    screen(&mut s, 82, 16);
    press(&mut s, F(1));
    press(&mut s, Char('{'));
    press(&mut s, PageUp);
    screen(&mut s, 82, 16);
    assert!(s.transcript.block_status().is_none());
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], first);
    press(&mut s, Char('}'));
    press(&mut s, Char('f'));
    press(&mut s, Char('d'));
    assert_eq!(s.transcript.block_status(), Some((1, 2)));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], first);
    press(&mut s, End);
    assert!(s.transcript.block_status().is_none());
    press(&mut s, Char('{'));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "latest\n");
    s.receive(json!({"head":{"session":true,"id":"another"},"commands":[],"rows":[]}))
        .unwrap();
    assert!(s.transcript.block_status().is_none());
}

#[test]
fn block_copy_matches_the_painted_frame_during_streaming_and_reflow() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"stream"},"commands":[],"rows":[
            {"kind":"user","text":"ask"},
            {"kind":"assistant","text":"~~~bash\necho first"}
        ]}),
    )
    .unwrap();
    screen(&mut s, 95, 20);
    press(&mut s, F(1));
    press(&mut s, Char('}'));
    let first = screen(&mut s, 95, 20);
    assert!(rows(&first).contains(" bash"));
    assert_eq!(first[(5, 1)].fg, Color::from_u32(0x89e051));
    s.receive(json!({"edits":[[1,{"kind":"assistant","text":"~~~bash\necho second\n~~~"}]]}))
        .unwrap();
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "echo first");
    let second = screen(&mut s, 60, 20);
    assert!(rows(&second).contains("echo second"));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "echo second\n");
    s.receive(json!({"edits":[[1,{"kind":"assistant","text":"no more code"}]]}))
        .unwrap();
    screen(&mut s, 60, 20);
    press(&mut s, Char('y'));
    assert!(s.transcript.block_status().is_none() && s.out.is_empty());
}

#[test]
fn online_directory_uses_host_results_and_esc_clears_before_leaving() {
    let mut s = State::default();
    s.receive(json!({"rows":[{"kind":"assistant","text":"unchanged"}]}))
        .unwrap();
    s.receive(
        json!({"menu":{"id":10,"title":"Online directory","remoteSearch":true,
        "value":"","rows":[{"label":"old","value":"old"}]}}),
    )
    .unwrap();
    assert_shortcut(&screen(&mut s, 76, 14), "/ search");
    press(&mut s, Char('/'));
    assert!(s.out.is_empty());
    s.event(Event::Paste("飞书".into()));
    assert!(rows(&screen(&mut s, 76, 14)).contains("Searching…"));
    assert_eq!(
        s.out.pop(),
        Some(json!({"action":"menuSearch","menu":10,"query":"飞书"}))
    );
    press(&mut s, Left);
    press(&mut s, Enter);
    assert!(s.out.is_empty());
    s.receive(json!({"update":10,"search":{"query":"","rows":[{"label":"stale"}]}}))
        .unwrap();
    assert!(s.menu.as_ref().unwrap().matches.is_empty());
    s.receive(json!({"update":10,"search":{"query":"飞书","selected":1,
        "rows":[{"label":"Refresh","value":":refresh"},{"label":"feishu","value":"registry:a"}]}}))
        .unwrap();
    assert_eq!(s.rows[0].text, "unchanged");
    let buf = screen(&mut s, 76, 14);
    assert!(rows(&buf).contains("› feishu"));
    assert_shortcut(&buf, "Esc clear");
    press(&mut s, Enter);
    assert_eq!(s.out.pop().unwrap()["value"], "registry:a");
    press(&mut s, Esc);
    assert_eq!(
        s.out.pop(),
        Some(json!({"action":"menuSearch","menu":10,"query":""}))
    );
    assert!(s.menu.as_ref().unwrap().vim);
    press(&mut s, Esc);
    assert_eq!(s.out.pop(), Some(json!({"id":10,"cancel":true})));
}

#[test]
fn online_directory_fetches_once_at_the_bottom_and_keeps_the_selected_entry() {
    let wheel = Event::Mouse(MouseEvent {
        kind: MouseEventKind::ScrollDown,
        column: 2,
        row: 3,
        modifiers: M::NONE,
    });
    for event in [
        Event::Key(KeyEvent::new(Char('j'), M::NONE)),
        Event::Key(KeyEvent::new(Tab, M::NONE)),
        Event::Key(KeyEvent::new(PageDown, M::NONE)),
        wheel,
    ] {
        let mut s = State::default();
        s.receive(
            json!({"menu":{"id":8,"remoteSearch":true,"value":"","more":true,
            "rows":[{"label":"A","value":"a"},{"label":"B","value":"b"}]}}),
        )
        .unwrap();
        screen(&mut s, 64, 12);
        s.event(event.clone());
        s.event(event);
        assert_eq!(
            s.out,
            vec![json!({"action":"menuSearch","menu":8,"query":"","more":true})]
        );
        assert_eq!(s.menu.as_ref().unwrap().select, 1);
        s.receive(
            json!({"update":8,"search":{"query":"","more":false,"loading":false,"selected":0,
            "rows":[{"label":"B","value":"b"},{"label":"C","value":"c"}]}}),
        )
        .unwrap();
        assert!(rows(&screen(&mut s, 64, 12)).contains("› B"));
        press(&mut s, Down);
        press(&mut s, Enter);
        assert_eq!(s.out.pop().unwrap()["value"], "c");
        assert_eq!(s.out.len(), 1);
    }
}

#[test]
fn older_history_is_requested_once_and_keeps_the_reading_anchor() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"chat","older":true},"commands":[],"rows":[
            {"kind":"user","text":"Current prompt"},
            {"kind":"assistant","text":"A\n\nB\n\nC\n\nD\n\nE\n\nF\n\nG\n\nH"}
        ]}),
    )
    .unwrap();
    screen(&mut s, 100, 15);
    press(&mut s, F(1));
    press(&mut s, Home);
    press(&mut s, PageUp);
    assert_eq!(
        s.out
            .iter()
            .filter(|m| m["action"] == "olderHistory")
            .count(),
        1
    );
    assert!(rows(&screen(&mut s, 100, 15)).contains("Current prompt"));
    s.receive(json!({"older":false,"prepend":[
        {"kind":"goal","text":"验证历史\n多行目标","progress":"complete"},
        {"kind":"assistant","text":"old reply"}
    ]}))
    .unwrap();
    let page = rows(&screen(&mut s, 100, 15));
    assert!(page.contains("Current prompt"));
    assert!(!page.contains("old reply"));
    assert_eq!(s.draft.scroll, s.transcript.row_start(2));
    press(&mut s, Char('['));
    let page = rows(&screen(&mut s, 100, 15));
    assert!(page.contains("Goal · Completed"));
    assert!(page.replace(' ', "").contains("验证历史"), "{page}");
    assert!(!page.contains("\ncomplete"));
    assert_eq!(s.transcript.prompt_row(s.draft.scroll.unwrap()), Some(0));
    press(&mut s, Char('C'));
    assert!(
        s.out
            .iter()
            .any(|m| m["action"] == "promptAction" && m["prompt"] == 0)
    );
    press(&mut s, Home);
    assert_eq!(
        s.out
            .iter()
            .filter(|m| m["action"] == "olderHistory")
            .count(),
        1
    );
}

#[test]
fn goals_fit_narrow_terminals_without_losing_the_objective() {
    let mut row: crate::rich::Row =
        serde_json::from_value(json!({"kind":"goal","progress":"active","text":"试验 goal"}))
            .unwrap();
    for width in 7..42 {
        let lines = row.lines(width, false);
        assert!(lines.iter().all(|l| l.width() <= width));
        assert!(lines.iter().any(|l| l.to_string().contains("试")));
    }
}

#[test]
#[ignore = "release timing, run with --ignored --nocapture --test-threads=1"]
fn markdown_frame_costs() {
    fn sample(label: &str, mut draw: impl FnMut(usize)) {
        let mut samples = vec![];
        for i in 0..65 {
            let start = std::time::Instant::now();
            draw(i);
            if i >= 4 {
                samples.push(start.elapsed().as_nanos());
            }
        }
        samples.sort_unstable();
        eprintln!("{label}: median {} ns, p95 {} ns", samples[30], samples[57]);
    }
    let mut screen = Terminal::new(TestBackend::new(116, 36)).unwrap();
    for (history, code) in [(0, 0), (4000, 0), (0, 150)] {
        let mut chat = State::default();
        let mut items: Vec<_> = (0..history)
            .map(|i| json!({"kind":"assistant","text":format!("## Heading {i}\n\n**数据** `a` [link](https://example.org)\n\n- x\n- y")}))
            .collect();
        let mut reply = "A new reply.\n\n".to_owned();
        if code > 0 {
            reply += &format!(
                "~~~rust\n{}~~~\n\n",
                "let total = samples.iter().sum::<i32>();\n".repeat(code)
            );
        }
        items.push(json!({"kind":"assistant", "text":reply}));
        chat.receive(
            json!({"head":{"id":"b","session":true,"theme":"tide"},"commands":[],"rows":items}),
        )
        .unwrap();
        let mut draw = |chat: &mut State| {
            screen.draw(|f| chat.draw(f)).unwrap();
        };
        draw(&mut chat);
        sample(&format!("status({history},{code})"), |i| {
            chat.head["status"] = json!(if i % 2 == 0 { "Idle" } else { "Working" });
            draw(&mut chat);
        });
        sample(&format!("stream({history},{code})"), |_| {
            chat.receive(json!({"edits":[[history,{"append":" word"}]]}))
                .unwrap();
            draw(&mut chat);
        });
        assert!(rows(screen.backend().buffer()).contains("word"));
        sample(&format!("scroll({history},{code})"), |i| {
            chat.draft.scroll = Some(chat.max_scroll.saturating_sub(i % 35));
            screen.draw(|f| chat.draw(f)).unwrap();
        });
    }
}

#[test]
fn slash_sources_are_fixed_width_and_not_part_of_input() {
    let mut s = home();
    s.receive(json!({"head":{"id":"chat","session":true,"theme":"tide"},
        "commands":[["pua:diff","Inspect changes","pua"],["diff","Show the latest diff","codex"],
        ["browse","Browse the web","long-harness"],["$skill","Skill hint","codex"]],"insert":"/"}))
        .unwrap();
    let frame = screen(&mut s, 80, 22);
    let text = rows(&frame);
    assert!(text.contains("› pua       /pua:diff"), "{text}");
    assert!(text.contains("codex     /diff"));
    assert!(text.contains("long-ha…  /browse"));
    let line = text
        .lines()
        .position(|l| l.contains("codex     /diff"))
        .unwrap() as u16;
    let x = text
        .lines()
        .nth(line as usize)
        .unwrap()
        .find("codex")
        .unwrap() as u16;
    assert_ne!(frame[(x, line)].fg, frame[(x + 10, line)].fg);
    press(&mut s, Down);
    let short = rows(&screen(&mut s, 32, 22));
    assert!(short.contains("› codex     /diff"), "{short}");
    key(&mut s, 'l');
    assert_eq!(s.draft.edit.text, "/diff ");
    s.draft.edit = crate::editor::Edit::new("$sk".into());
    let skill = rows(&screen(&mut s, 80, 22));
    assert!(skill.contains("› $skill"), "{skill}");
}

#[test]
#[ignore = "release timing, run with --ignored --nocapture --test-threads=1"]
fn markdown_history_costs() {
    use std::{hint::black_box, time::Instant};
    let mut s = State::default();
    let rows: Vec<_> = (0..4000)
        .flat_map(|i| {
            [
                json!({"kind":"user","text":format!("request {i}")}),
                json!({"kind":"assistant","text":"## Results\n\n**answer** $x^2$"}),
            ]
        })
        .collect();
    s.receive(json!({"head":{"id":"history","session":true},"commands":[],"rows":rows}))
        .unwrap();
    let mut reading = None;
    let mut lookup = Vec::new();
    let mut toggle = Vec::new();
    for i in 0..65 {
        let start = Instant::now();
        let height = s
            .transcript
            .layout(&mut s.rows, "", 116, false, i % 2 == 1, &mut reading);
        let time = start.elapsed();
        let start = Instant::now();
        for j in 0..100 {
            let top = (i * 100 + j) * 997 % height;
            black_box(s.transcript.media_at(top, 30).unwrap());
        }
        if i >= 4 {
            toggle.push(time.as_nanos());
            lookup.push(start.elapsed().as_nanos() / 100);
        }
    }
    for (label, mut samples) in [("busy layout", toggle), ("preview lookup", lookup)] {
        samples.sort_unstable();
        eprintln!("{label}: median {} ns, p95 {} ns", samples[30], samples[57]);
    }
}

#[test]
fn busy_changes_relayout_only_the_groups_whose_fold_depends_on_status() {
    let mut s = home();
    s.receive(
        json!({"head":{"session":true,"id":"a","status":"Idle"},"commands":[],"rows":[
            {"kind":"assistant","text":"~~~json\n{}\n~~~"},
            {"kind":"tool","name":"search","text":"search"},
            {"kind":"assistant","text":"progress"},
            {"kind":"tool","name":"fetch","text":"fetch","done":true}
        ]}),
    )
    .unwrap();
    for status in ["Idle", "Working", "Idle", "Working"] {
        s.head["status"] = json!(status);
        let page = rows(&screen(&mut s, 110, 48));
        assert_eq!(
            page.contains("search · running"),
            status == "Working",
            "{page}"
        );
        assert_eq!(page.contains("fetch · done"), status == "Working", "{page}");
        assert_eq!(s.transcript.media.len(), 1);
    }
    s.receive(
        json!({"edits":[[1,{"kind":"tool","name":"search","text":"search","done":true}],
        [4,{"kind":"assistant","text":"finished"}]]}),
    )
    .unwrap();
    for status in ["Working", "Idle", "Working"] {
        s.head["status"] = json!(status);
        let page = rows(&screen(&mut s, 110, 48));
        assert_eq!(page.matches("1 tool call").count(), 2, "{page}");
    }
}
