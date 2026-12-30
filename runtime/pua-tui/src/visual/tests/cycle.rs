use super::*;

fn distant_pictures(n: usize) -> State {
    let mut entries = vec![];
    for i in 0..n {
        entries.push(json!({"kind":"user", "text": format!("Question {i}")}));
        entries.push(json!({"kind":"assistant", "text": format!("{}\n\n![]({i}.png)\n\n{}", "before\n".repeat(40), "after\n".repeat(40))}));
    }
    let mut s = State::default();
    s.receive(json!({"head":{"id":"one","session":true}, "commands":[], "rows": entries}))
        .unwrap();
    screen(&mut s, 100, 15);
    press(&mut s, F(1));
    press(&mut s, Home);
    s
}

fn requests(s: &mut State) -> Vec<(String, u64)> {
    s.out
        .drain(..)
        .filter(|v| v["action"] == "markdownImage")
        .map(|v| {
            (
                v["url"].as_str().unwrap().to_owned(),
                v["request"].as_u64().unwrap(),
            )
        })
        .collect()
}

fn answer(s: &mut State, request: u64) {
    let mut bytes = std::io::Cursor::new(vec![]);
    image::RgbImage::from_pixel(16, 8, image::Rgb([40, 128, 255]))
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    s.receive(json!({"markdownImage":{"draft":"one","request":request,"durationMs":20000,"base64":STANDARD.encode(bytes.into_inner())}})).unwrap();
}

#[test]
fn long_history_previews_only_the_current_prompt_and_wrapping_neighbours() {
    let mut s = distant_pictures(100);
    assert!(rows(&screen(&mut s, 100, 15)).contains("m preview"));
    assert!(requests(&mut s).is_empty());
    press(&mut s, Char(']'));
    press(&mut s, Char(']'));
    press(&mut s, Char('['));
    let reading = s.draft.scroll;
    press(&mut s, Char('m'));
    assert!(rows(&screen(&mut s, 100, 15)).contains("Image 2/100"));
    let reads = requests(&mut s);
    assert_eq!(
        reads,
        [
            ("1.png".into(), 1),
            ("2.png".into(), 2),
            ("0.png".into(), 3)
        ]
    );
    for (_, id) in reads.into_iter().rev() {
        answer(&mut s, id);
    }
    assert!(!rendered(&mut s, 100).contains("Loading"));
    assert!(requests(&mut s).is_empty());
    for (page, requested) in [(1, "99.png"), (100, "98.png"), (99, "97.png")] {
        press(&mut s, Char('p'));
        let frame = rows(&screen(&mut s, 100, 15));
        assert!(frame.contains(&format!("Image {page}/100")));
        assert!(!frame.contains("Loading"));
        let next = requests(&mut s);
        assert_eq!(next.len(), 1);
        assert_eq!(next[0].0, requested);
        answer(&mut s, next[0].1);
        rendered(&mut s, 100);
    }
    press(&mut s, Char('n'));
    screen(&mut s, 100, 15);
    assert!(requests(&mut s).is_empty());
    press(&mut s, Char('m'));
    press(&mut s, Char('m'));
    assert!(rows(&screen(&mut s, 100, 15)).contains("Image 2/100"));
    assert!(requests(&mut s).is_empty());
    press(&mut s, Char('m'));
    screen(&mut s, 100, 15);
    assert_eq!(s.draft.scroll, reading);
    assert!(
        s.rows
            .iter()
            .flat_map(|r| r.diagrams())
            .all(|d| d.status() == Status::Pending
                && !s.visual.pending.iter().any(|(_, t)| t.id == d.id()))
    );
}

#[test]
fn mixed_media_navigates_across_replies_and_panels_without_changing_the_reading_position() {
    let mut s = State::default();
    let gap = "more\n".repeat(45);
    s.receive(
        json!({"head":{"id":"one","session":true}, "commands":[], "rows":[
            {"kind":"user","text":"First"},
            {"kind":"assistant","text":format!("![](a.png)\n\n{gap}\n\n$x$")},
            {"kind":"user","text":"Second"},
            {"kind":"assistant","text":format!("{GRAPH}\n\n{gap}\n\n$$y=2$$\n\n{gap}")}
        ]}),
    )
    .unwrap();
    screen(&mut s, 95, 14);
    press(&mut s, F(1));
    press(&mut s, Home);
    press(&mut s, Char(']'));
    let reading = s.draft.scroll;
    press(&mut s, Char('m'));
    let frame = rendered(&mut s, 95);
    assert!(
        frame.contains("Mermaid 3/4") && frame.contains("Browser"),
        "{frame}"
    );
    assert!(requests(&mut s).is_empty());
    press(&mut s, Char('n'));
    assert!(rendered(&mut s, 95).contains("Formula 4/4"));
    press(&mut s, Char('c'));
    assert_eq!(s.out.last().unwrap()["text"], "y=2");
    let request = requests(&mut s);
    assert_eq!(request.len(), 1);
    answer(&mut s, request[0].1);
    rendered(&mut s, 95);
    for (key, item) in [
        ('n', "Image 1/4"),
        ('p', "Formula 4/4"),
        ('n', "Image 1/4"),
        ('n', "Formula 2/4"),
    ] {
        press(&mut s, Char(key));
        assert!(rendered(&mut s, 95).contains(item));
    }
    press(&mut s, Char('q'));
    screen(&mut s, 95, 14);
    assert_eq!(s.draft.scroll, reading);
}

#[test]
fn fast_navigation_limits_pending_reads_and_ignores_out_of_order_replies() {
    let mut s = distant_pictures(16);
    press(&mut s, Char('m'));
    for _ in 0..6 {
        screen(&mut s, 80, 16);
        press(&mut s, Char('n'));
    }
    assert!(rows(&screen(&mut s, 80, 16)).contains("Image 7/16"));
    assert_eq!(requests(&mut s).len(), 3);
    answer(&mut s, 3);
    let frame = rows(&screen(&mut s, 80, 16));
    assert!(frame.contains("Loading"));
    assert_eq!(requests(&mut s), [("6.png".into(), 4)]);
    s.receive(json!({"markdownImage":{"draft":"one","request":4}}))
        .unwrap();
    assert!(rows(&screen(&mut s, 80, 16)).contains("[Image not found]"));
    answer(&mut s, 2);
    answer(&mut s, 1);
    assert!(rows(&screen(&mut s, 80, 16)).contains("[Image not found]"));
    press(&mut s, Char('n'));
    answer(&mut s, 5);
    let frame = rendered(&mut s, 80);
    assert!(frame.contains("Image 8/16") && !frame.contains("Loading"));
    s.receive(json!({"head":{"id":"two","session":true}, "commands":[], "rows":[{"kind":"assistant","text":"Next"}]})).unwrap();
    answer(&mut s, 6);
    assert!(s.visual.preview.is_none());
    assert!(rows(&screen(&mut s, 80, 16)).contains("Next"));
}

#[test]
fn single_and_two_item_sessions_share_pending_transcript_downloads() {
    for count in [1, 2] {
        let mut s = chat(&"![](same.png)\n\n".repeat(count));
        screen(&mut s, 80, 20);
        press(&mut s, F(1));
        press(&mut s, Home);
        press(&mut s, Char('m'));
        screen(&mut s, 80, 20);
        let reads = requests(&mut s);
        assert_eq!(reads.len(), 1);
        for (_, id) in reads {
            answer(&mut s, id);
        }
        assert!(!rendered(&mut s, 80).contains("Loading"));
        press(&mut s, Char('n'));
        let frame = rows(&screen(&mut s, 30, 12));
        assert!(frame.contains("q/m"));
        if count == 2 {
            assert!(frame.contains("2/2"));
        }
        assert!(requests(&mut s).is_empty());
    }
}

#[test]
fn linked_original_keeps_punctuation_and_only_equal_web_previews_collapse() {
    for mode in [Mode::Kitty, Mode::Blocks] {
        for case in ["same", "different", "offline", "missing"] {
            let mut s = chat(
                "* **预览图**（本地原图：[mdcat-preview.png](file:///work/mdcat-preview.png)）：\n  ![mdcat 预览图](https://example.org/side-by-side.png)",
            );
            s.visual.mode = mode;
            let frame = render_size(&mut s, 96, 128);
            assert!(
                frame.replace(' ', "").contains("mdcat-preview.png)）："),
                "{frame}"
            );
            assert!(frame.rfind('：').unwrap() < frame.find("Loading…").unwrap());
            let reads = requests(&mut s);
            assert_eq!(reads.len(), 2);
            if case == "offline" {
                s.receive(
                    json!({"markdownImage":{"draft":"one","request":reads[1].1,"error":"timeout"}}),
                )
                .unwrap();
            } else if case == "different" {
                let mut buf = std::io::Cursor::new(vec![]);
                image::RgbImage::new(16, 8)
                    .write_to(&mut buf, image::ImageFormat::Png)
                    .unwrap();
                s.receive(json!({"markdownImage":{"draft":"one","request":reads[1].1,"base64":STANDARD.encode(buf.into_inner())}})).unwrap();
            } else {
                answer(&mut s, reads[1].1);
            }
            render_size(&mut s, 96, 128);
            if case == "missing" {
                s.receive(
                    json!({"markdownImage":{"draft":"one","request":reads[0].1,"error":"missing"}}),
                )
                .unwrap();
            } else {
                answer(&mut s, reads[0].1);
            }
            for width in [96, 58] {
                let frame = render_size(&mut s, width, 128);
                let n = if case == "different" { 2 } else { 1 };
                assert_eq!(s.transcript.media.len(), n, "{case}: {frame}");
                assert_eq!(frame.matches(" image").count(), n, "{case}: {frame}");
                assert!(
                    !frame.contains("[Image") && !frame.contains("Loading…"),
                    "{frame}"
                );
                assert_eq!(
                    s.transcript.media[0].slot,
                    Slot::Diagram(usize::from(case == "missing"))
                );
                assert!(requests(&mut s).is_empty());
            }
        }
    }
}

#[test]
fn web_previews_only_collapse_with_their_own_original() {
    let mut s = chat(
        "[A](a.png)：\n![A](https://example.org/a)\n[B](b.png)：\n![B](https://example.org/b)\n\n[C](c.png) 另一张图 ![D](https://example.org/d)",
    );
    render_size(&mut s, 100, 128);
    let reads = requests(&mut s);
    assert_eq!(reads.len(), 6);
    for (url, id) in reads.into_iter().rev() {
        if url == "b.png" {
            s.receive(json!({"markdownImage":{"draft":"one","request":id,"error":"missing"}}))
                .unwrap();
        } else {
            answer(&mut s, id);
        }
    }
    for width in [100, 52] {
        let frame = render_size(&mut s, width, 128);
        let slots: Vec<_> = s.transcript.media.iter().map(|m| m.slot).collect();
        assert_eq!(slots, [0, 3, 4, 5].map(Slot::Diagram), "{frame}");
        assert!(!frame.contains("[Image not found]"));
        assert!(requests(&mut s).is_empty());
    }
}

#[test]
fn markdown_image_errors_are_distinct_in_prose_and_tables() {
    for (error, label) in [
        ("denied", "access denied"),
        ("timeout", "download timed out"),
        ("missing", "not found"),
        ("decode", "decode failed"),
    ] {
        let mut s = chat("[image](one.png) in full.\n\n|example|\n|---|\n|![](two.png)|");
        render_size(&mut s, 80, 128);
        for (_, id) in requests(&mut s) {
            let result = if error == "decode" {
                json!({"draft":"one","request":id,"base64":"YWJj"})
            } else {
                json!({"draft":"one","request":id,"error":error})
            };
            s.receive(json!({"markdownImage":result})).unwrap();
        }
        let frame = render_size(&mut s, 80, 128);
        assert_eq!(frame.matches(label).count(), 2, "{frame}");
    }
}

#[test]
fn viewer_route_change_retries_web_images_without_reloading_workspace_files() {
    let mut s = chat(
        "![local](local.png)\n\n![remote](https://images.example/1.png)\n\n![pending](https://images.example/2.png)",
    );
    s.visual.mode = Mode::Kitty;
    render_size(&mut s, 90, 128);
    let reads = requests(&mut s);
    assert_eq!(reads.len(), 3);
    answer(&mut s, reads[0].1);
    s.receive(json!({"markdownImage":{"draft":"one","request":reads[1].1,"error":"network"}}))
        .unwrap();
    assert!(render_size(&mut s, 90, 128).contains("download failed"));
    s.receive(json!({"mediaChanges":{"web":true}})).unwrap();
    answer(&mut s, reads[2].1);
    let frame = render_size(&mut s, 90, 128);
    assert!(!frame.contains("download failed"));
    let retry = requests(&mut s);
    assert_eq!(
        retry.iter().map(|(url, _)| url).collect::<Vec<_>>(),
        [&reads[1].0, &reads[2].0]
    );
    for (_, id) in retry {
        answer(&mut s, id);
    }
    assert_eq!(render_size(&mut s, 90, 128).matches(" image").count(), 3);
    s.receive(json!({"mediaChanges":{"web":true}})).unwrap();
    render_size(&mut s, 90, 128);
    assert_eq!(requests(&mut s).len(), 2);
}

#[test]
fn movie_controls_follow_the_current_item_and_drop_late_frames() {
    let mut s = chat("[movie](clip.MP4?token=test)\n\n![loop](loop.gif)\n\n![still](still.png)");
    s.visual.mode = Mode::Kitty;
    render_size(&mut s, 94, 128);
    let reads = requests(&mut s);
    assert_eq!(reads.len(), 3);
    for (_, id) in &reads {
        answer(&mut s, *id);
    }
    let body = render_size(&mut s, 94, 128);
    assert!(
        body.contains("video · 00:20") && body.contains("GIF"),
        "{body}"
    );
    s.receive(json!({"rows":[{"kind":"assistant","text":"[movie](clip.MP4?token=test)\n\n![loop](loop.gif)\n\n![still](still.png)"}]})).unwrap();
    assert!(render_size(&mut s, 94, 128).contains("video · 00:20"));
    assert!(requests(&mut s).is_empty());
    press(&mut s, F(1));
    press(&mut s, Home);
    press(&mut s, Char('m'));
    let first = rows(&screen(&mut s, 94, 45));
    assert!(first.contains("Video 1/3"), "{first}");
    let play = s.out.iter().find(|m| m["op"] == "play").unwrap().clone();
    let id = play["request"].as_u64().unwrap();
    s.receive(json!({"playback":{"request":id,"duration":20000,"position":6000,"png":"bad"}}))
        .unwrap();
    let bar = rows(&screen(&mut s, 94, 45));
    assert!(
        bar.contains("30% 00:06/00:20") && bar.contains(""),
        "{bar}"
    );
    press(&mut s, Char(' '));
    press(&mut s, Char('l'));
    screen(&mut s, 94, 45);
    assert!(
        s.out
            .iter()
            .any(|m| m["op"] == "play" && m["offset"] == 11000 && m["paused"] == true)
    );
    press(&mut s, Char('h'));
    screen(&mut s, 94, 45);
    assert!(
        s.out
            .iter()
            .any(|m| m["op"] == "play" && m["offset"] == 6000)
    );
    press(&mut s, Char('n'));
    screen(&mut s, 94, 45);
    s.receive(json!({"playback":{"request":id,"error":"outdated"}}))
        .unwrap();
    let second = rows(&screen(&mut s, 94, 45));
    assert!(
        second.contains("GIF 2/3") && !second.contains("outdated"),
        "{second}"
    );
    press(&mut s, Char('n'));
    screen(&mut s, 94, 45);
    s.sync_playback();
    assert!(s.out.iter().any(|m| m["op"] == "stop"));
    press(&mut s, Char('p'));
    screen(&mut s, 94, 45);
    press(&mut s, Char('m'));
    s.sync_playback();
    assert!(s.visual.preview.is_none());
    assert_eq!(s.out.iter().filter(|m| m["op"] == "stop").count(), 2);
}

#[test]
fn nested_html_media_use_the_session_transport_and_ignore_retired_previews() {
    let mut s = chat("~~~html\n<img src='assets/lake.png'>\n~~~\n\n~~~json\n{}\n~~~");
    s.visual.mode = Mode::Kitty;
    screen(&mut s, 90, 44);
    assert!(requests(&mut s).is_empty());
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    screen(&mut s, 90, 44);
    let reads = requests(&mut s);
    assert_eq!(reads.len(), 1);
    assert_eq!(reads[0].0, "assets/lake.png");
    press(&mut s, Char('n'));
    answer(&mut s, reads[0].1);
    assert!(rendered(&mut s, 90).contains("JSON"));
    assert!(s.placements.is_empty());
    press(&mut s, Char('p'));
    screen(&mut s, 90, 44);
    let id = requests(&mut s)[0].1;
    s.receive(json!({"markdownImage":{"draft":"one","request":id,"width":16,"height":8}}))
        .unwrap();
    answer(&mut s, id);
    rendered(&mut s, 90);
    assert_eq!(s.placements.len(), 1);
    press(&mut s, Char('s'));
    assert!(rendered(&mut s, 90).contains("<img"));
    assert!(s.placements.is_empty());
    press(&mut s, Char('s'));
    rendered(&mut s, 96);
    assert_eq!(s.placements.len(), 1);
    assert!(requests(&mut s).is_empty());
    s.receive(json!({"mediaChanges":{"draft":"one","paths":["assets/lake.png"]}}))
        .unwrap();
    screen(&mut s, 96, 44);
    assert_eq!(requests(&mut s).len(), 1);
}
