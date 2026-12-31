use super::*;

fn read(entries: serde_json::Value) -> State {
    let mut s = home();
    s.receive(json!({"head":{"session":true,"id":"chat"},"commands":[],"rows":entries}))
        .unwrap();
    screen(&mut s, 90, 22);
    press(&mut s, F(1));
    press(&mut s, Home);
    screen(&mut s, 90, 22);
    s
}
fn keys(s: &mut State, seq: &str) {
    for c in seq.chars() {
        press(s, Char(c));
    }
}
fn copy(s: &mut State) -> String {
    press(s, Char('y'));
    let event = s.out.pop().unwrap();
    assert_eq!(event["action"], "copyBlock");
    event["text"].as_str().unwrap().to_string()
}

#[test]
fn selects_whole_markdown_blocks_and_crosses_replies_in_both_directions() {
    let text = "# 标题\n\n**段落**\n\n\n- a\n- b\n\n| A | B |\n|-|-|\n| 1 | 2 |\n\n~~~python\nprint('中文')  \n~~~";
    let mut s = read(json!([
        {"kind":"user","text":"ask"},
        {"kind":"assistant","text":text},
        {"kind":"user","text":"next"},
        {"kind":"assistant","text":"Final"}
    ]));
    keys(&mut s, "vvj");
    assert_eq!(copy(&mut s), "# 标题");
    keys(&mut s, "jv2j");
    let buf = screen(&mut s, 68, 30);
    assert!(rows(&buf).contains("VISUAL · 3"));
    assert_eq!(
        copy(&mut s),
        "**段落**\n\n\n- a\n- b\n\n| A | B |\n|-|-|\n| 1 | 2 |"
    );
    keys(&mut s, "3j");
    assert_eq!(copy(&mut s), "print('中文')  \n");
    keys(&mut s, "v4k");
    assert_eq!(copy(&mut s), text);
    keys(&mut s, "4jvG");
    assert_eq!(
        copy(&mut s),
        "~~~python\nprint('中文')  \n~~~\n\nnext\n\nFinal"
    );
    keys(&mut s, "Gc");
    assert_eq!(s.out.pop().unwrap()["prompt"], 2);
    keys(&mut s, "[");
    assert_eq!(s.selected_prompt(), Some(2));
    keys(&mut s, "[c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 0);
    keys(&mut s, "]c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 2);
}

#[test]
fn streaming_replacements_and_prepend_keep_the_painted_selection() {
    let mut s = read(json!([
        {"kind":"user","text":"ask"},
        {"kind":"assistant","text":"~~~bash\necho first"}
    ]));
    keys(&mut s, "vvj");
    screen(&mut s, 95, 20);
    s.receive(json!({"edits":[[1,{"kind":"assistant","text":"~~~bash\necho second\n~~~"}]]}))
        .unwrap();
    assert_eq!(copy(&mut s), "echo first");
    screen(&mut s, 60, 20);
    assert_eq!(copy(&mut s), "echo second\n");
    s.receive(json!({"edits":[[1,{"append":"\n\ntail"}]]}))
        .unwrap();
    screen(&mut s, 60, 20);
    keys(&mut s, "vj");
    s.receive(json!({"prepend":[{"kind":"user","text":"older"},{"kind":"assistant","text":"before\n\n# Heading"}]})).unwrap();
    keys(&mut s, "c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 2);
    assert_eq!(
        s.transcript.copy_selection(&s.rows),
        "~~~bash\necho second\n~~~\n\ntail"
    );
    screen(&mut s, 42, 18);
    assert_eq!(copy(&mut s), "~~~bash\necho second\n~~~\n\ntail");
    keys(&mut s, "c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 2);
    keys(&mut s, "q");
    assert!(!s.transcript.selection.active() && s.reading);
    keys(&mut s, "q");
    assert!(!s.reading && s.draft.scroll.is_none());
}

#[test]
fn center_entry_dimming_rails_and_scroll_margins_leave_text_fixed() {
    let body = (0..80)
        .map(|i| format!("Para {i}"))
        .collect::<Vec<_>>()
        .join("\n\n");
    let mut s = read(json!([{"kind":"assistant","text":body}]));
    let before = screen(&mut s, 92, 22);
    assert_eq!(s.page, 20);
    keys(&mut s, "i");
    let buf = screen(&mut s, 92, 22);
    assert_eq!(copy(&mut s), "Para 5");
    assert_eq!(buf[(0, 11)].symbol(), "");
    assert_eq!(buf[(2, 11)].symbol(), before[(2, 11)].symbol());
    assert_ne!(buf[(2, 1)].fg, buf[(2, 11)].fg);
    keys(&mut s, "v3j");
    let buf = screen(&mut s, 92, 22);
    assert_eq!(s.draft.scroll, Some(1));
    for (y, mark) in [(10, ""), (11, "│"), (12, ""), (16, "")] {
        assert_eq!(buf[(0, y)].symbol(), mark, "{y}");
    }
    keys(&mut s, "zz");
    let buf = screen(&mut s, 92, 22);
    assert_eq!(buf[(0, 10)].symbol(), "");
    keys(&mut s, "Ggg");
    assert_eq!(s.draft.scroll, Some(0));
    keys(&mut s, "q");
    assert_eq!(copy(&mut s), "Para 0");
}

#[test]
fn reader_is_read_only_and_does_not_reuse_legacy_prompt_or_code_keys() {
    let mut s =
        read(json!([{"kind":"user","text":"User"},{"kind":"assistant","text":"One\n\nTwo"}]));
    keys(&mut s, "{}yC");
    press(&mut s, Enter);
    assert!(s.out.is_empty());
    keys(&mut s, "vvjioOp");
    assert_eq!(copy(&mut s), "One");
    assert!(s.draft.edit.text.is_empty());
    s.receive(json!({"head":{"id":"other","session":true},"commands":[],"rows":[]}))
        .unwrap();
    assert!(!s.reading && !s.transcript.selection.active());
    screen(&mut s, 75, 21);
    press(&mut s, F(1));
    keys(&mut s, "ivjky");
    assert!(!s.transcript.selection.active() && s.out.is_empty());
}

#[test]
fn page_inside_a_tall_block_preserves_its_source_and_reply() {
    let src = (0..80).map(|i| format!("line {i}\n")).collect::<String>();
    let mut s = read(json!([
        {"kind":"user","text":"question"},
        {"kind":"assistant","text":format!("before\n\n~~~rust\n{src}~~~\n\ntail")}
    ]));
    keys(&mut s, "vv2j");
    screen(&mut s, 48, 16);
    let top = s.draft.scroll.unwrap();
    keys(&mut s, "f");
    screen(&mut s, 48, 16);
    assert!(s.draft.scroll.unwrap() > top);
    assert_eq!(copy(&mut s), src);
    keys(&mut s, "dc");
    assert_eq!(s.out.pop().unwrap()["prompt"], 0);
    keys(&mut s, "ub");
    assert_eq!(copy(&mut s), src);
    keys(&mut s, "G");
    assert_eq!(copy(&mut s), "tail");
    keys(&mut s, "gg");
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["choice"], "prompt");
}

#[test]
fn prompt_jumps_preserve_mode_and_move_only_the_active_end() {
    let mut s = read(json!([
        {"kind":"user","text":"first"},
        {"kind":"assistant","text":"A"},
        {"kind":"user","text":"middle"},
        {"kind":"assistant","text":"B"},
        {"kind":"user","text":"last"},
        {"kind":"assistant","text":"C"}
    ]));
    keys(&mut s, "]");
    assert!(!s.transcript.selection.active());
    keys(&mut s, "vv]");
    assert_eq!(s.selected_prompt(), Some(4));
    assert!(rows(&screen(&mut s, 48, 12)).contains("BLOCK"));
    keys(&mut s, "[");
    assert_eq!(s.selected_prompt(), Some(2));
    keys(&mut s, "v[");
    assert!(rows(&screen(&mut s, 80, 12)).contains("VISUAL · 3"));
    assert_eq!(s.transcript.copy_selection(&s.rows), "first\n\nA\n\nmiddle");
    keys(&mut s, "]c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 2);
    assert!(s.transcript.selection.visual());
    assert_eq!(s.transcript.selection.count(), 1);
    keys(&mut s, "]]c");
    assert_eq!(s.out.pop().unwrap()["prompt"], 4);
    assert!(rows(&screen(&mut s, 34, 14)).contains("VISUAL · 3"));
    assert_eq!(copy(&mut s), "middle\n\nB\n\nlast");
    assert_eq!(s.selected_prompt(), Some(2));
}
