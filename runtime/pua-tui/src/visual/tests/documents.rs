use super::*;

fn open(s: &mut State) {
    screen(s, 110, 44);
    press(s, F(1));
    press(s, Home);
    press(s, Char('m'));
}

#[test]
fn closed_fences_and_graphics_share_order_while_inline_html_stays_in_the_reply() {
    let mut s = chat(
        "<h3>Heading</h3>\n\n~~~json\n{\"site\":\"湖岸\"}\n~~~\n\n$x$\n\n~~~html\n<b>Contact</b>\n~~~\n\n~~~python\nprint('ok')\n~~~\n\n~~~\ntext only\n~~~\n\n~~~yaml\nkey: value",
    );
    let frame = render_size(&mut s, 110, 44);
    assert!(frame.contains("Heading"));
    assert_eq!(s.transcript.media.len(), 5);
    assert!(
        s.rows[0]
            .doc
            .as_ref()
            .unwrap()
            .embeds()
            .iter()
            .filter(|e| e.presentation() == pt_render::Presentation::Source)
            .all(|e| !e.parsed())
    );
    open(&mut s);
    for (i, title) in ["JSON", "Formula", "HTML", "python", "Text", "JSON"]
        .into_iter()
        .enumerate()
    {
        let view = rendered(&mut s, 110);
        assert!(view.contains(&format!("{title} {}/5", i % 5 + 1)), "{view}");
        if title == "HTML" {
            assert!(view.contains("Contact") && !view.contains("<b>"));
            press(&mut s, Char('s'));
            assert!(rendered(&mut s, 110).contains("<b>Contact</b>"));
        }
        if title == "python" {
            let view = rendered(&mut s, 58);
            assert!(view.lines().next().unwrap().trim().is_empty());
            assert!(view.lines().nth(1).unwrap().starts_with("  print('ok')"));
        }
        press(&mut s, Char('n'));
    }
    press(&mut s, Char('p'));
    assert!(rendered(&mut s, 80).contains("JSON 1/5"));
    press(&mut s, Char('m'));
    s.receive(json!({"edits":[[0,{"append":"\n~~~\n"}]]}))
        .unwrap();
    screen(&mut s, 94, 54);
    assert_eq!(s.transcript.media.len(), 6);
    press(&mut s, Home);
    for c in "v3j".chars() {
        press(&mut s, Char(c));
    }
    press(&mut s, Char('m'));
    assert!(rendered(&mut s, 94).contains("HTML 3/6"));
}

#[test]
fn structured_views_are_lazy_reuse_the_parse_and_preserve_exact_source() {
    for (lang, source) in [
        ("json", "{\"station\":\"湖岸\"}\n"),
        ("yml", "station: 湖岸  \n"),
        ("toml", "station = \"湖岸\"\n"),
        ("html", "<p>station 湖岸</p>\n"),
    ] {
        let mut s = chat(&format!("~~~{lang}\n{source}~~~"));
        open(&mut s);
        let embed = s.rows[0].doc.as_ref().unwrap().embeds()[0].clone();
        assert!(!embed.parsed());
        assert!(rendered(&mut s, 106).contains("station"));
        assert!(embed.parsed());
        for key in ['c', 's', 'y'] {
            press(&mut s, Char(key));
            if key == 's' {
                assert!(
                    rendered(&mut s, 90).contains(&source.trim_end().replace("湖岸", "湖 岸 "))
                );
            } else {
                assert_eq!(
                    s.out.pop().unwrap(),
                    json!({"action":"copyBlock","draft":"one","text":source})
                );
            }
        }
        press(&mut s, Char('q'));
        screen(&mut s, 66, 20);
        assert!(s.rows[0].doc.as_ref().unwrap().embeds()[0].parsed());
    }
}

#[test]
fn tabular_preview_copies_quoted_fields_and_can_return_from_detail_to_the_grid() {
    let data = "key,value,notes\n1,\"lake, shore\",A\n2,\"line\nbreak\",B\n";
    let mut s = chat(&format!("~~~csv\n{data}~~~"));
    open(&mut s);
    let frame = rendered(&mut s, 78);
    assert!(frame.contains("CSV") && frame.contains("shore"), "{frame}");
    press(&mut s, Right);
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "lake, shore");
    press(&mut s, Char('j'));
    press(&mut s, Enter);
    let frame = rendered(&mut s, 44);
    assert!(frame.contains("line") && frame.contains("break"));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "line\nbreak");
    press(&mut s, Esc);
    assert!(rendered(&mut s, 44).contains("CSV"));
    press(&mut s, Char('s'));
    assert!(rendered(&mut s, 44).contains("key,value,notes"));
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop().unwrap()["text"], data);
    press(&mut s, Char('s'));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "line\nbreak");
    press(&mut s, Char('q'));
    assert!(s.visual.preview.is_none());
}

#[test]
fn big_tsv_paints_a_window_and_supports_the_last_row_in_both_views() {
    let mut src = String::from("~~~tsv\nn\tname\n");
    for i in 0..70000 {
        src.push_str(&format!("{i}\tlocation-{i}\n"));
    }
    src.push_str("~~~");
    let mut s = chat(&src);
    open(&mut s);
    assert!(s.rows[0].doc.as_ref().unwrap().height() < 40);
    for _ in 0..2 {
        assert!(rendered(&mut s, 90).contains("location-0"));
        press(&mut s, Char('G'));
        assert!(rendered(&mut s, 64).contains("location-69999"));
        press(&mut s, Char('s'));
    }
    press(&mut s, Char('w'));
    assert!(rendered(&mut s, 90).contains("location-69999"));
}

#[test]
fn switching_workspace_drops_the_html_view_and_pending_reads() {
    let mut s = chat("~~~html\n<img src='same.png'>\n~~~");
    open(&mut s);
    rendered(&mut s, 90);
    let request = s.out.pop().unwrap();
    assert_eq!(request["url"], "same.png");
    s.receive(json!({"head":{"id":"one","session":true,"cwd":"/other"},"commands":[]}))
        .unwrap();
    assert!(s.visual.preview.is_none() && s.visual.pending.is_empty());
    s.receive(
        json!({"markdownImage":{"draft":"one","request":request["request"],"error":"missing"}}),
    )
    .unwrap();
    screen(&mut s, 90, 30);
    press(&mut s, Char('m'));
    rendered(&mut s, 90);
    let new = s.out.pop().unwrap();
    assert_eq!(new["url"], "same.png");
    assert_ne!(new["request"], request["request"]);
}

#[test]
fn preview_search_matches_full_scan_across_prompts_and_table_rows() {
    let mut s = State::default();
    let mut entries = vec![];
    for i in 0..21 {
        entries.push(json!({"kind":"user","text":format!("Ask {i}")}));
        if i % 5 == 0 {
            continue;
        }
        entries.push(json!({"kind":"assistant","text":"paragraph\n\n~~~json\n{}\n~~~\n\nend"}));
        if i % 3 == 1 {
            entries.push(
                json!({"kind":"assistant","text":"| A | B |\n|---|---|\n| $x$ | ![](b.png) |"}),
            );
        }
        entries.push(json!({"kind":"assistant","text":"# End\n\nmore\n\nand more"}));
    }
    s.receive(json!({"head":{"id":"one","session":true},"commands":[],"rows":entries}))
        .unwrap();
    let t = &mut s.transcript;
    let len = t.layout(&mut s.rows, "", 72, false, false, &mut None);
    for top in 0..len {
        let first = t.prompt(top + 1, false).unwrap_or(0);
        let next = t.prompt(top, true).unwrap_or(len);
        for page in [1, 12, 50] {
            let expected = t
                .media
                .iter()
                .enumerate()
                .min_by_key(|(_, m)| {
                    let visible = m.end > top && m.start < top + page;
                    let same = (first..next).contains(&m.start);
                    let distance = m.start.saturating_sub(top) + (top + 1).saturating_sub(m.end);
                    (!visible, !visible && !same, distance)
                })
                .map(|(i, _)| i);
            assert_eq!(t.media_at(top, page), expected, "top {top}, page {page}");
        }
    }
}

#[test]
fn readonly_markdown_has_no_inactive_preview_hint_and_cjk_strong_renders() {
    let mut s = chat("**“湖岸”。**\n\n~~~json\n{}\n~~~");
    let frame = rendered(&mut s, 108);
    assert!(
        !frame.contains("**") && frame.contains("F1 m preview"),
        "{frame}"
    );
    let mut row: rich::Row =
        serde_json::from_value(json!({"kind":"markdown","text":"~~~json\n{}\n~~~"})).unwrap();
    let view = row.view(&s.transcript.renderer, 108, "");
    assert!(!view.iter().any(|l| l.to_string().contains("preview")));
}
