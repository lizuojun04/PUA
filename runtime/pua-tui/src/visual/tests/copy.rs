use super::*;

fn png(w: u32, h: u32, c: u8) -> String {
    let mut bytes = std::io::Cursor::new(Vec::new());
    image::RgbImage::from_pixel(w, h, image::Rgb([c, 120, 70]))
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    STANDARD.encode(bytes.into_inner())
}

fn exported(s: &mut State, name: &str) -> image::RgbImage {
    let start = Instant::now();
    while !s.finish_media_copy() {
        assert!(start.elapsed() < Duration::from_secs(5), "{}", s.notice);
        std::thread::sleep(Duration::from_millis(2));
    }
    let msg = s.out.pop().unwrap();
    assert_eq!(msg["op"], "png", "{msg}");
    assert_eq!(msg["name"], name);
    assert_eq!(msg["draft"], "one");
    let data = STANDARD.decode(msg["data"].as_str().unwrap()).unwrap();
    assert_eq!(image::guess_format(&data).unwrap(), image::ImageFormat::Png);
    image::load_from_memory(&data).unwrap().to_rgb8()
}

#[test]
fn header_reserves_real_height_and_does_not_consume_the_pending_download() {
    for body in [
        "![](a.png)\n\nafter",
        "|media|\n|---|\n|![](a.png)|\n\nafter",
    ] {
        let mut s = chat(body);
        s.visual.mode = Mode::Kitty;
        screen(&mut s, 100, 48);
        let id = pending(&s, 0).unwrap();
        let before = s.rows[0].doc.as_ref().unwrap().height();
        let size = |draft: &str| json!({"markdownImage":{"draft":draft,"request":id,"width":160,"height":16}});
        s.receive(size("wrong")).unwrap();
        assert_eq!(s.rows[0].doc.as_ref().unwrap().height(), before);
        s.receive(size("one")).unwrap();
        screen(&mut s, 100, 48);
        let measured = s.rows[0].doc.as_ref().unwrap().height();
        assert!(measured < before, "{measured} vs {before}");
        assert_eq!(pending(&s, 0), Some(id));
        assert_eq!(s.rows[0].diagrams()[0].status(), Status::Pending);
        s.receive(json!({"markdownImage":{"draft":"one","request":id,"base64":png(160,16,10)}}))
            .unwrap();
        render_size(&mut s, 100, 48);
        assert_eq!(s.rows[0].doc.as_ref().unwrap().height(), measured);
        assert_eq!(s.rows[0].diagrams()[0].status(), Status::Ready);
        assert_eq!(
            s.out
                .iter()
                .filter(|x| x["action"] == "markdownImage")
                .count(),
            1
        );
    }
}

#[test]
fn gif_and_movie_copy_freeze_the_frame_instead_of_the_poster_or_later_frames() {
    for url in ["demo.gif", "demo.MP4?x=1"] {
        let mut s = chat(&format!("![]({url})"));
        s.visual.mode = Mode::Kitty;
        screen(&mut s, 90, 35);
        press(&mut s, F(1));
        press(&mut s, Char('m'));
        let screen = rows(&screen(&mut s, 90, 35));
        assert!(screen.contains("Y frame"), "{screen}");
        let request = &s.out.iter().find(|m| m["op"] == "play").unwrap()["request"].clone();
        press(&mut s, Char('y'));
        let original = s.out.pop().unwrap();
        assert_eq!(original["op"], "original");
        assert_eq!(original["url"], url);
        assert_eq!(original["video"], url.contains("MP4"));
        press(&mut s, Char('c'));
        assert_eq!(s.out.pop().unwrap()["op"], "path");
        press(&mut s, Char('Y'));
        assert_eq!(s.notice, "Frame not ready");
        let frame = |c| json!({"playback":{"request":request,"png":png(31,22,c)}});
        s.receive(frame(23)).unwrap();
        rendered(&mut s, 90);
        press(&mut s, Char('Y'));
        s.receive(frame(182)).unwrap();
        assert_eq!(exported(&mut s, "frame.png").get_pixel(0, 0)[0], 23);
    }
}

#[test]
fn picture_copy_keeps_the_url_and_exports_only_the_zoomed_region() {
    let mut s = chat("|img|\n|---|\n|![](images/a%20b.jpg)|");
    s.visual.mode = Mode::Kitty;
    screen(&mut s, 90, 38);
    let id = pending(&s, 0).unwrap();
    s.receive(json!({"markdownImage":{"draft":"one","request":id,"base64":png(830,530,9)}}))
        .unwrap();
    rendered(&mut s, 90);
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    rendered(&mut s, 90);
    for (key, op) in [('y', "original"), ('c', "path")] {
        press(&mut s, Char(key));
        let event = s.out.pop().unwrap();
        assert_eq!(event["op"], op);
        assert_eq!(event["url"], "images/a%20b.jpg");
    }
    press(&mut s, Char('+'));
    screen(&mut s, 60, 25);
    press(&mut s, Char('Y'));
    let shot = exported(&mut s, "frame.png");
    assert!(shot.width() < 830 || shot.height() < 530);
}

#[test]
fn both_png_keys_export_diagrams_even_in_character_mode_and_c_preserves_the_source() {
    for mode in [Mode::Blocks, Mode::Kitty] {
        for (md, name, src, action) in [
            (GRAPH, "mermaid.png", "flowchart LR", "copyBlock"),
            ("$$x=2$$", "formula.png", "x=2", "copyFormula"),
        ] {
            let mut s = chat(md);
            s.visual.mode = mode;
            rendered(&mut s, 100);
            press(&mut s, F(1));
            press(&mut s, Char('m'));
            rendered(&mut s, 100);
            for key in ['y', 'Y'] {
                press(&mut s, Char(key));
                assert!(exported(&mut s, name).width() > 5);
            }
            press(&mut s, Char('c'));
            let copied = s.out.pop().unwrap();
            assert_eq!(copied["action"], action);
            assert!(copied["text"].as_str().unwrap().starts_with(src));
        }
    }
}

#[test]
fn svg_can_be_exported_as_source_or_png() {
    let svg = r#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10" fill="red"/></svg>"#;
    let mut s = chat(&format!("~~~svg\n{svg}\n~~~"));
    s.visual.mode = Mode::Kitty;
    rendered(&mut s, 90);
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    assert!(rendered(&mut s, 90).contains("SVG"));
    press(&mut s, Char('c'));
    let event = s.out.pop().unwrap();
    assert_eq!(event["action"], "copyBlock");
    assert_eq!(event["text"].as_str().unwrap().trim(), svg);
    press(&mut s, Char('y'));
    let img = exported(&mut s, "svg.png");
    assert_eq!(img.width(), img.height() * 2);
}
