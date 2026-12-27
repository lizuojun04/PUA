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
    s.receive(json!({"markdownImage":{"draft":"one","request":request,"base64":STANDARD.encode(bytes.into_inner())}})).unwrap();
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
            .flat_map(|r| &r.diagrams)
            .all(|d| d.art.is_none() && d.request.is_none())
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
        press(&mut s, Char('m'));
        screen(&mut s, 80, 20);
        let reads = requests(&mut s);
        assert_eq!(reads.len(), count);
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
