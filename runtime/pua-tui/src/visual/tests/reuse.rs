use super::*;
use crate::graphics::Graphics;

const PNG: &str =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
fn snapshot(s: &mut State, draft: &str) {
    s.receive(json!({"head":{"id":draft, "session":true,"cwd":"/home/test"},"commands":[],"rows":[
        {"kind":"user","text":"image","imageMarks":[[0,1]],"imageRefs":["same"]},
        {"kind":"assistant","text":format!("![](image%20one.png)\n\n{GRAPH}\n\n$x$\n\n{}", "end\n".repeat(50))}
    ]})).unwrap();
    screen(s, 100, 38);
    if !s.reading {
        press(s, F(1));
    }
    press(s, Home);
}

fn reply(s: &mut State, expected: usize) {
    rendered(s, 100);
    let requests = std::mem::take(&mut s.out);
    assert_eq!(requests.len(), expected, "{requests:?}");
    for req in requests {
        let key = req["action"].as_str().unwrap();
        assert!(matches!(key, "historyImage" | "markdownImage"));
        s.receive(json!({(key):{"draft":req["draft"],"request":req["request"],"imageId":req["imageId"],"base64":PNG}})).unwrap();
    }
    rendered(s, 100);
}

fn sync(g: &mut Graphics, s: &State) -> String {
    let mut buf = vec![];
    g.sync(&mut buf, Rect::new(0, 0, 100, 38), &s.placements)
        .unwrap();
    String::from_utf8(buf).unwrap()
}

#[test]
fn repeated_scrolling_reuses_the_same_thumbnail_image_formula_and_mermaid() {
    for mode in [Mode::Kitty, Mode::Tmux, Mode::Blocks] {
        let mut s = State::default();
        s.visual.mode = mode;
        let mut g = Graphics::default();
        snapshot(&mut s, "A");
        reply(&mut s, 2);
        let uploads = sync(&mut g, &s).matches("a=t,").count();
        if mode != Mode::Blocks {
            assert!(uploads >= 3);
        }
        for _ in 0..3 {
            press(&mut s, End);
            screen(&mut s, 100, 38);
            sync(&mut g, &s);
            press(&mut s, Home);
            reply(&mut s, 0);
            let frame = sync(&mut g, &s);
            assert!(!frame.contains("a=t,"));
            assert_eq!(frame.matches("a=p,").count(), uploads);
        }
        snapshot(&mut s, "A");
        reply(&mut s, 0);
        assert!(s.visual.job.is_none());
        assert!(!sync(&mut g, &s).contains("a=t,"));
        snapshot(&mut s, "B");
        reply(&mut s, 2);
        sync(&mut g, &s);
        snapshot(&mut s, "A");
        reply(&mut s, 0);
        assert!(!sync(&mut g, &s).contains("a=t,"));
        s.receive(json!({"forgetMedia":["B"]})).unwrap();
        snapshot(&mut s, "B");
        reply(&mut s, 2);
        s.receive(json!({"forgetMedia":["B"]})).unwrap();
        assert!(s.rows.is_empty());
        snapshot(&mut s, "A");
        reply(&mut s, 0);
    }
}

#[test]
fn exact_file_changes_and_attachment_replacements_invalidate_only_their_own_data() {
    let mut s = State::default();
    snapshot(&mut s, "A");
    reply(&mut s, 2);
    for (draft, path, n) in [
        ("B", "image one.png", 0),
        ("A", "other.png", 0),
        ("A", "/home/test/image one.png", 1),
        ("A", "./image one.png", 1),
    ] {
        s.receive(json!({"mediaChanges":{"draft":draft,"paths":[path],"images":[]}}))
            .unwrap();
        reply(&mut s, n);
    }
    s.receive(json!({"mediaChanges":{"draft":"A","paths":[],"images":["same"]}}))
        .unwrap();
    reply(&mut s, 1);
}

#[test]
fn an_inflight_thumbnail_survives_scrolling_and_an_obsolete_response_cannot_replace_it() {
    let mut s = State::default();
    snapshot(&mut s, "A");
    screen(&mut s, 100, 38);
    s.out.clear();
    press(&mut s, End);
    screen(&mut s, 100, 38);
    press(&mut s, Home);
    screen(&mut s, 100, 38);
    assert!(s.out.is_empty());
    s.receive(json!({"mediaChanges":{"draft":"A","images":["same"]}}))
        .unwrap();
    screen(&mut s, 100, 38);
    assert_eq!(s.out.len(), 1);
    s.receive(json!({"historyImage":{"draft":"A","imageId":"same","request":1,"base64":PNG}}))
        .unwrap();
    assert!(s.visual.cache.thumbnail("same").is_none());
    s.receive(json!({"historyImage":{"draft":"A","imageId":"same","request":2,"base64":PNG}}))
        .unwrap();
    assert!(s.visual.cache.thumbnail("same").is_some());
}

#[test]
fn gallery_asks_for_original_only_on_miss_and_discards_deleted_session() {
    let mut s = chat("");
    let menu = |text: Option<&str>| json!({"menu":{"id":42,"title":"image","view":{"kind":"image","asset":{"draft":"one","id":"img"},"text":text}}});
    s.receive(menu(None)).unwrap();
    assert_eq!(s.out.pop().unwrap()["step"], "load");
    s.receive(menu(Some(PNG))).unwrap();
    assert!(s.menu.as_ref().unwrap().picture.is_some());
    s.receive(json!({"dismiss":42})).unwrap();
    s.receive(menu(None)).unwrap();
    assert!(s.out.is_empty() && s.menu.as_ref().unwrap().picture.is_some());
    s.receive(json!({"forgetMedia":["one"]})).unwrap();
    assert!(s.menu.is_none() && s.visual.cache.gallery("img").is_none());
}

#[test]
fn delayed_picture_above_the_reader_preserves_the_visible_sentence() {
    let mut s = chat(&format!(
        "before\n\n![](image.png)\n\nVisible sentence\n\n{}",
        "tail\n".repeat(80)
    ));
    s.visual.mode = Mode::Kitty;
    s.draft.scroll = Some(0);
    let initial = rows(&screen(&mut s, 100, 38));
    let line = initial
        .lines()
        .position(|l| l.contains("Visible sentence"))
        .unwrap()
        - 1;
    press(&mut s, F(1));
    s.draft.scroll = Some(line);
    assert!(
        rows(&screen(&mut s, 100, 38))
            .lines()
            .nth(1)
            .unwrap()
            .contains("Visible sentence")
    );
    reply(&mut s, 1);
    s.draft.scroll = Some(0);
    screen(&mut s, 100, 38);
    s.draft.scroll = Some(line);
    screen(&mut s, 100, 38);
    assert!(s.visual.job.is_some());
    let frame = rendered(&mut s, 100);
    assert!(
        frame.lines().nth(1).unwrap().contains("Visible sentence"),
        "{frame}"
    );
    assert!(s.draft.scroll.unwrap() < line);
}

#[test]
fn workspace_switch_with_same_draft_and_path_rejects_old_data() {
    let mut s = chat("![](a.png)");
    screen(&mut s, 80, 30);
    let old = s.out.pop().unwrap();
    s.receive(json!({"head":{"id":"one","cwd":"/other","session":true},"commands":[]}))
        .unwrap();
    screen(&mut s, 80, 30);
    let current = s.out.pop().unwrap();
    assert_ne!(old["request"], current["request"]);
    s.receive(json!({"markdownImage":{"draft":"one","request":old["request"],"base64":PNG}}))
        .unwrap();
    assert!(rendered(&mut s, 80).contains("Loading…"));
    s.receive(json!({"markdownImage":{"draft":"one","request":current["request"],"base64":PNG}}))
        .unwrap();
    assert!(!rendered(&mut s, 80).contains("Loading…"));
}

#[test]
fn background_render_wakes_an_idle_terminal_and_clears_the_signal() {
    use rustix::event::{PollFd, PollFlags, poll};
    let mut s = chat("$$x=2$$");
    s.visual.mode = Mode::Kitty;
    let signal = s.visual.completion_fd().unwrap();
    let mut fds = [PollFd::new(&*signal, PollFlags::IN)];
    assert_eq!(poll(&mut fds, 0).unwrap(), 0);
    screen(&mut s, 90, 24);
    assert!(s.visual.job.is_some());
    assert_eq!(poll(&mut fds, 10_000).unwrap(), 1);
    rendered(&mut s, 90);
    assert_eq!(visible(&s), vec![(0, 0)]);
    assert_eq!(poll(&mut fds, 0).unwrap(), 0);
}
