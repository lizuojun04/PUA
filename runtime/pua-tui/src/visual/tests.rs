mod copy;
mod cycle;
mod documents;
mod fences;
mod reuse;
use super::*;
use crate::scrollback::Slot;
use crate::{palette, rich};
use pt_render::Renderer;

fn pending(s: &State, i: usize) -> Option<u64> {
    s.visual
        .pending
        .iter()
        .find(|(_, t)| t.id == s.rows[0].diagrams()[i].id())
        .map(|(n, _)| *n)
}

fn populate(s: &mut State, mode: Mode, w: u32, h: u32) {
    s.visual.mode = mode;
    let row = &mut s.rows[0];
    row.prepare(&Renderer::new(mode).with_preview_key("F1 m"), 80, "");
    let doc = row.doc.as_mut().unwrap();
    let mut buf = std::io::Cursor::new(Vec::new());
    image::RgbImage::new(w, h)
        .write_to(&mut buf, image::ImageFormat::Png)
        .unwrap();
    let updates: Vec<_> = doc
        .pending(0..doc.height())
        .map(|r| r.render(buf.get_ref()))
        .collect();
    assert!(doc.apply(updates));
}

use crate::interaction_tests::{press, rows, screen};
use crossterm::event::KeyCode::*;
use serde_json::json;
use std::time::{Duration, Instant};

const GRAPH: &str = "```mermaid\nflowchart LR\n A[Browser] --> B[Gateway]\n```";

fn chat(text: &str) -> State {
    let mut s = State::default();
    s.receive(json!({"head":{"id":"one","session":true}, "commands":[],
        "rows":[{"kind":"assistant","text":text}]}))
        .unwrap();
    s
}

fn visible(s: &State) -> Vec<(usize, usize)> {
    let top = s.draft.scroll.unwrap_or(s.max_scroll);
    s.transcript
        .media
        .iter()
        .filter(|m| m.start < top + s.page && m.end > top)
        .filter_map(|m| match m.slot {
            Slot::Diagram(i) if m.diagram(&s.rows)?.status() == Status::Ready => Some((m.row, i)),
            _ => None,
        })
        .collect()
}

fn rendered(s: &mut State, width: u16) -> String {
    render_size(s, width, 38)
}

// Multi-image fixtures require a viewport tall enough to admit all reserved frames.
fn render_size(s: &mut State, width: u16, height: u16) -> String {
    let start = Instant::now();
    loop {
        let frame = screen(s, width, height);
        if s.visual.job.is_none() {
            return rows(&frame);
        }
        while !s.finish_diagram() {
            assert!(start.elapsed() < Duration::from_secs(10));
            std::thread::sleep(Duration::from_millis(5));
        }
    }
}

#[test]
fn only_closed_mermaid_fences_are_rendered() {
    let mut s = chat("```rust\nflowchart LR\n```\n\n````Mermaid\nflowchart LR\nA --> B\n");
    assert!(rendered(&mut s, 85).contains("A --> B"));
    assert!(s.rows[0].diagrams().is_empty());
    s.receive(json!({"edits":[[0,{"append":"````\n"}]]}))
        .unwrap();
    let frame = rendered(&mut s, 85);
    assert!(!frame.contains("A --> B"));
    assert_eq!(frame.matches("flowchart LR").count(), 1);
    let id = s.rows[0].diagrams()[0].id();
    s.receive(json!({"edits":[[0,{"append":"\ncontinued"}]]}))
        .unwrap();
    assert!(rows(&screen(&mut s, 74, 28)).contains("continued"));
    assert_eq!(id, s.rows[0].diagrams()[0].id());
    assert!(s.visual.job.is_none());
}

#[test]
fn multiple_diagrams_and_source_are_local_to_reading_mode() {
    let mut s = chat(&format!(
        "{GRAPH}\n\n> ~~~mermaid\n> sequenceDiagram\n> User->>Host: Hello\n> ~~~\n"
    ));
    let text = rendered(&mut s, 96);
    assert!(text.contains("Browser") && text.contains("Hello"), "{text}");
    assert_eq!(visible(&s).len(), 2);
    press(&mut s, F(1));
    assert!(rows(&screen(&mut s, 96, 38)).contains("m preview"));
    press(&mut s, Char('m'));
    assert!(rows(&screen(&mut s, 96, 38)).contains("Mermaid 1/2"));
    press(&mut s, Char('n'));
    press(&mut s, Char('s'));
    assert!(rows(&screen(&mut s, 96, 38)).contains("User->>Host: Hello"));
    press(&mut s, Char('p'));
    assert!(rows(&screen(&mut s, 96, 38)).contains("Browser"));
    press(&mut s, Char('q'));
    assert!(s.reading && s.visual.preview.is_none());
    assert!(s.out.is_empty());
}

#[test]
fn unicode_diagram_can_pan_when_narrow_and_refits_on_resize() {
    let mut s = chat("```mermaid\nflowchart LR\n A[浏览器] --> B[Mihomo] --> C[Destination]\n```");
    assert!(rendered(&mut s, 37).contains("F1 m pan"));
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    for _ in 0..20 {
        press(&mut s, Right);
    }
    assert!(rows(&screen(&mut s, 37, 20)).contains("Destination"));
    press(&mut s, Char('q'));
    assert!(rows(&screen(&mut s, 110, 28)).contains("Destination"));
    assert!(s.visual.job.is_none());
}

#[test]
fn invalid_or_unsupported_diagram_keeps_readable_source() {
    let mut s = chat("```mermaid\nunknownDiagram\nraw text\n```");
    assert!(rendered(&mut s, 72).contains("raw text"));
    assert!(visible(&s).is_empty());
    assert!(matches!(s.rows[0].diagrams()[0].status(), Status::Source));
}

#[test]
fn late_render_cannot_land_in_a_different_session() {
    let mut s = chat(GRAPH);
    screen(&mut s, 80, 28);
    assert!(s.visual.job.is_some());
    s.receive(json!({"head":{"id":"two","session":true},"commands":[],
        "rows":[{"kind":"assistant","text":"```mermaid\nflowchart TD\n X --> Y\n```"}]}))
        .unwrap();
    let result = rendered(&mut s, 80);
    assert!(!result.contains("Browser") && result.contains("Y"));
    assert_eq!(visible(&s).len(), 1);
}

#[test]
fn graphic_is_clipped_to_the_viewport_and_reused_for_zoom() {
    let mut s = chat("~~~mermaid\nflowchart TD\nA-->B-->C-->D-->E-->F-->G-->H\n~~~");
    populate(&mut s, Mode::Kitty, 1, 1);
    screen(&mut s, 80, 18);
    let rect = s.placements[0].area;
    assert!(rect.bottom() < 18 && rect.height > 0);
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    assert!(rows(&screen(&mut s, 80, 18)).contains("Fit"));
    press(&mut s, Char('+'));
    assert!(rows(&screen(&mut s, 80, 18)).contains('%'));
    press(&mut s, Char('s'));
    assert!(rows(&screen(&mut s, 80, 18)).contains("flowchart TD"));
    assert!(s.placements.is_empty());
}

#[test]
fn all_supported_diagram_families_work_in_text_only_terminals() {
    for (source, label) in [
        ("graph LR\n A --> Browser", "Browser"),
        ("classDiagram\n Client --> Server", "Client"),
        ("stateDiagram-v2\n Ready --> Running", "Ready"),
        ("sequenceDiagram\n Alice->>Bob: Hello", "Hello"),
    ] {
        let lines = rich::markdown(&format!("```mermaid\n{source}\n```"), 120, "");
        assert!(lines.iter().any(|l| l.to_string().contains(label)));
        assert!(
            !lines
                .iter()
                .any(|l| l.to_string().contains(source.lines().next().unwrap())),
            "{source}"
        );
    }
}

#[test]
fn offscreen_diagrams_are_not_rendered_until_scrolled_into_view() {
    let mut s = chat(&format!("{GRAPH}\n\n{}", "Other text\n".repeat(50)));
    screen(&mut s, 80, 20);
    assert!(s.visual.job.is_none());
    assert!(visible(&s).is_empty());
    press(&mut s, F(1));
    press(&mut s, Home);
    assert!(rendered(&mut s, 80).contains("Browser"));
}

#[test]
fn math_delimiters_respect_markdown_code_prices_and_escapes() {
    let mut s = chat(
        r"价格$10，$20 和 $5 and $10，变量 $HOME 和 $PATH。\$x\$ `$x^2$` `\(x\)`

$x$和\(y^2\) 与 $\alpha$。

\[
\frac{1}{2}
\]

```math
\sqrt{3}
```

```rust
let s = $a$;
```",
    );
    let text = rendered(&mut s, 100);
    for part in [
        "$10， $20",
        "$5 and $10",
        "$HOME",
        "$PATH",
        "$x$",
        "$x^2$",
        r"\(x\)",
        "x和 y² 与  α。",
        "√3",
        "$a$",
    ] {
        assert!(text.contains(part), "{part}: {text}");
    }
    assert_eq!(visible(&s).len(), 5, "{text}");
}

const FORMULAS: &str = r"当 $\alpha > 0$ 时，积分为

$$\int_{-\infty}^{+\infty} e^{-\alpha x^2}\,\mathrm{d}x = \sqrt{\frac{\pi}{\alpha}}$$

$$ A^{-1} = \frac{1}{ad-bc}\begin{pmatrix} d & -b \\ -c & a \end{pmatrix} $$";

#[test]
fn real_formula_images_resize_preview_and_copy_the_original_source() {
    for mode in [Mode::Kitty, Mode::Tmux] {
        let mut s = chat(FORMULAS);
        s.visual.mode = mode;
        let text = rendered(&mut s, 90);
        assert_eq!(s.placements.len(), 3, "{text}");
        assert_eq!(s.placements[0].area.height, 1);
        assert!(s.placements[1].area.height > 1);
        assert!(!text.contains(r"\int"));
        screen(&mut s, 32, 36);
        for p in &s.placements {
            assert!(p.area.right() <= 32);
        }
        assert!(s.visual.job.is_none());
        press(&mut s, F(1));
        press(&mut s, Char('m'));
        assert!(rows(&screen(&mut s, 110, 36)).contains("Formula 1/3"));
        press(&mut s, Char('n'));
        press(&mut s, Char('s'));
        assert!(rows(&screen(&mut s, 110, 36)).contains(r"\int"));
        press(&mut s, Char('c'));
        s.receive(json!({"notice":"Copied LaTeX"})).unwrap();
        assert!(rows(&screen(&mut s, 110, 36)).contains("Copied LaTeX"));
        assert_eq!(
            s.out.last().unwrap(),
            &json!({"action":"copyFormula", "draft":"one", "text":FORMULAS.split("$$").nth(1).unwrap()})
        );
    }
}

#[test]
fn text_math_uses_vertical_layout_in_blocks_and_flat_layout_in_tables() {
    let mut s = chat(&format!(
        "{FORMULAS}\n\n> $$\\sum_{{k=1}}^n k$$\n\n|a|b|\n|---|---|\n|$x_1$|$\\frac{{a}}{{b}}$|"
    ));
    let text = rendered(&mut s, 75);
    for expected in [
        "α > 0",
        "∫",
        "√(π/α)",
        "⎛",
        "⎠",
        "A⁻¹",
        "ad - bc",
        "∑",
        "k = 1",
        "x₁",
        "a/b",
    ] {
        assert!(text.contains(expected), "{expected}: {text}");
    }
    assert!(s.placements.is_empty());
    assert_eq!(visible(&s).len(), 6);
}

#[test]
fn streamed_math_and_mermaid_share_the_viewer_without_consuming_unclosed_input() {
    let mut s = chat(&format!("{GRAPH}\n\n$$\\frac{{a}}{{b}}"));
    assert!(rendered(&mut s, 80).contains(r"\frac"));
    assert_eq!(visible(&s).len(), 1);
    s.receive(json!({"edits":[[0,{"append":"$$\n\n$\\unknown{foo}$"}]]}))
        .unwrap();
    let text = rendered(&mut s, 80);
    assert!(text.contains(r"\unknown{foo}"), "{text}");
    assert_eq!(visible(&s).len(), 2);
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    press(&mut s, Char('n'));
    assert!(rows(&screen(&mut s, 80, 38)).contains("Formula 2/2"));
    press(&mut s, Char('s'));
    assert!(rows(&screen(&mut s, 80, 38)).contains(r"\frac{a}{b}"));
}

#[test]
fn missing_font_glyphs_keep_readable_system_text_and_grouped_exponents_keep_their_meaning() {
    let mut s = chat(r"$\text{总计}=x$");
    s.visual.mode = Mode::Kitty;
    let text = rendered(&mut s, 68);
    assert!(text.contains("总 计 "), "{text}");
    assert!(s.placements.is_empty());
    let text = rich::markdown(r"${a+b}^2$ 与 $\frac{a}{b}^3$", 80, "");
    assert_eq!(text[0].to_string(), "(a + b)² 与 (a/b)³");
}

#[test]
fn formulas_do_not_escape_table_or_quote_bounds() {
    let mut s = chat(
        "> $x^2$ and $y$\n\n| Name | Value |\n|--|--|\n| v | $\\frac{1}{2}$ |\n\n- 中文 $x+1$",
    );
    s.visual.mode = Mode::Tmux;
    rendered(&mut s, 64);
    for width in [64, 28, 90] {
        screen(&mut s, width, 38);
        assert_eq!(s.placements.len(), 4);
        for (i, p) in s.placements.iter().enumerate() {
            assert!(p.area.right() <= width);
            if i == 2 {
                assert!(p.area.height > 1);
            } else {
                assert_eq!(p.area.height, 1);
            }
        }
    }
}

#[test]
fn adjacent_blocks_share_one_gap_and_do_not_touch_prose() {
    let mut s = chat(
        "当 $$x=2$$ 时\n\n~~~python\nx = 2\n~~~\n![](a.png)\n~~~mermaid\nflowchart LR\n A --> B\n~~~\n\n![](b.png) after",
    );
    populate(&mut s, Mode::Kitty, 128, 64);
    let doc = s.rows[0].doc.as_mut().unwrap();
    for width in [80, 28] {
        doc.resize(width);
        let lines = doc.lines();
        let mut blocks = vec![];
        for (i, line) in lines.iter().enumerate() {
            let text = line.to_string();
            if text.trim_start().starts_with('╭') {
                blocks.push(i);
                assert_eq!(lines[i - 1].width(), 0);
                assert_ne!(lines[i - 2].width(), 0);
            } else if text.trim_start().starts_with('╰') {
                assert_eq!(lines[i + 1].width(), 0);
                assert_ne!(lines[i + 2].width(), 0);
            }
        }
        assert_eq!(blocks.len(), 5);
        assert_eq!(lines[0].to_string().trim(), "当");
        assert_eq!(lines[blocks[1] - 2].to_string(), "时");
        assert_eq!(lines.last().unwrap().to_string(), "after");
    }
}

#[test]
fn centered_frame_follows_the_widest_formula_even_below_56_columns() {
    for source in ["$$y=x^2$$", "$$x$$\n\n$$a+b=c$$"] {
        let mut s = chat(source);
        s.visual.mode = Mode::Kitty;
        for width in [96, 23, 110] {
            rendered(&mut s, width);
            let row = &mut s.rows[0];
            let available = usize::from(width - 4);
            let top = row.doc.as_ref().unwrap().lines()[0].to_string();
            let frame = top.trim().chars().count();
            let widest = row
                .diagrams()
                .iter()
                .max_by_key(|d| d.columns_in_row().len())
                .unwrap();
            assert_eq!(frame, widest.columns_in_row().len() + 8);
            assert_eq!(top.find('╭'), Some((available - frame) / 2));
            assert_eq!(widest.columns_in_row().start, (available - frame) / 2 + 4);
        }
    }
}

#[test]
fn picture_frames_have_one_gap_after_content_and_none_at_the_start() {
    let mut s = chat(
        "![](first.png)![](second.png)\n\nCaption\n\n![](third.png)\n\n![Alt](alt.png)\n\n[![Link](link.png)](page.md)\n\n|Images|\n|---|\n|![](a.png)![](b.png)|",
    );
    populate(&mut s, Mode::Blocks, 4, 2);
    let doc = s.rows[0].doc.as_mut().unwrap();
    for width in [80, 26] {
        doc.resize(width);
        let lines = doc.lines();
        let frames: Vec<_> = lines
            .iter()
            .enumerate()
            .filter(|(_, line)| line.to_string().starts_with("╭─  image"))
            .map(|(i, _)| i)
            .collect();
        assert_eq!(frames.len(), 5);
        let table = lines
            .iter()
            .position(|l| l.to_string().contains("Images"))
            .unwrap();
        let pictures: Vec<_> = doc.media().iter().filter(|d| d.in_table()).collect();
        assert_eq!(pictures.len(), 2);
        for picture in pictures {
            let band = picture.lines_in_row().unwrap();
            assert!(band.start > table && lines[band].iter().all(|l| l.to_string().contains('▀')));
        }
        assert_eq!(frames[0], 0);
        for &i in &frames[1..] {
            assert_eq!(lines[i - 1].width(), 0, "missing gap at {i}");
            assert!(lines[i - 2].width() > 0, "extra gap at {i}");
        }
    }
}

#[test]
fn image_file_links_keep_their_label_and_request_one_preview() {
    let mut s = chat(
        "[chart](file:///work/chart%201.PNG)\n\n[![thumb](small.png)](large.png)\n\n[doc](out.md) [not an image](out.png.txt)\n\n|image|\n|---|\n|[table](img/b.jpeg)|",
    );
    let frame = render_size(&mut s, 88, 80);
    assert!(frame.contains("chart") && frame.contains("chart 1.PNG") && frame.contains("table"));
    let urls: Vec<_> = s
        .out
        .iter()
        .filter(|v| v["action"] == "markdownImage")
        .map(|v| v["url"].as_str().unwrap())
        .collect();
    assert_eq!(
        urls,
        ["file:///work/chart%201.PNG", "small.png", "img/b.jpeg"]
    );
}

#[test]
fn markdown_images_load_once_and_ignore_stale_frames() {
    let mut s = chat("before ![Photo](a.png) after\n\n|Image|\n|---|\n|![](missing.jpg)|");
    let frame = render_size(&mut s, 80, 56);
    assert!(frame.contains("Photo") && frame.contains("after") && frame.contains("Loading…"));
    rendered(&mut s, 60);
    let requests: Vec<_> = s
        .out
        .iter()
        .filter(|v| v["action"] == "markdownImage")
        .cloned()
        .collect();
    assert_eq!(requests.len(), 2);
    assert_eq!(requests[0]["url"], "a.png");
    let request = &requests[0]["request"];
    s.receive(json!({"markdownImage":{"draft":"two","request":request}}))
        .unwrap();
    let mut bytes = std::io::Cursor::new(vec![]);
    image::RgbImage::from_pixel(16, 8, image::Rgb([0, 128, 255]))
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    let data = STANDARD.encode(bytes.into_inner());
    assert_eq!(
        pt_render::preview::Viewer::image_base64(data.clone(), Mode::Kitty)
            .unwrap()
            .dimensions(),
        (16, 8)
    );
    s.receive(json!({"markdownImage":{"draft":"one","request":request,"base64":data}}))
        .unwrap();
    s.receive(json!({"markdownImage":{"draft":"one","request":requests[1]["request"]}}))
        .unwrap();
    let frame = rendered(&mut s, 80);
    assert!(frame.contains("[Image not found]") && frame.contains("image · F1 m"));
    press(&mut s, F(1));
    press(&mut s, Char('m'));
    let preview = rows(&screen(&mut s, 80, 24));
    assert!(preview.contains("Image") && preview.contains("q/m back"));
    assert!(rows(&screen(&mut s, 32, 24)).contains("q/m"));
    press(&mut s, Char('m'));
    assert!(s.reading && s.visual.preview.is_none());
}

#[test]
fn streamed_and_final_replies_keep_pending_and_rendered_pictures() {
    let mut bytes = std::io::Cursor::new(vec![]);
    image::RgbImage::new(160, 144)
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    let data = STANDARD.encode(bytes.into_inner());
    for mode in [Mode::Kitty, Mode::Tmux, Mode::Blocks] {
        let text = "![Todo](sandbox:/mnt/data/todo.png)\n\nAfter";
        let mut s = chat(text);
        s.visual.mode = mode;
        assert!(rendered(&mut s, 80).contains("Loading…"));
        let request = pending(&s, 0).unwrap();
        s.receive(json!({"edits":[[0,{"kind":"assistant","text":format!("{text} A")}]]}))
            .unwrap();
        screen(&mut s, 80, 38);
        assert_eq!(pending(&s, 0), Some(request));
        s.receive(json!({"markdownImage":{"draft":"one","request":request,"base64":data}}))
            .unwrap();
        let before = rendered(&mut s, 80);
        let y = |frame: &str| {
            frame
                .lines()
                .position(|line| line.contains("After"))
                .unwrap()
        };
        let src = s.rows[0].diagrams()[0].id();
        let mut gfx = crate::graphics::Graphics::default();
        let view = Rect::new(0, 0, 80, 38);
        gfx.sync(&mut vec![], view, &s.placements).unwrap();
        for change in [
            json!({"append":" B"}),
            json!({"kind":"assistant","text":format!("{text} final")}),
        ] {
            s.receive(json!({"edits":[[0,change]]})).unwrap();
            let frame = rows(&screen(&mut s, 80, 38));
            assert_eq!(y(&frame), y(&before));
            assert!(!frame.contains("Loading…"));
            assert_eq!(src, s.rows[0].diagrams()[0].id());
            assert!(s.visual.job.is_none());
            let mut commands = vec![];
            gfx.sync(&mut commands, view, &s.placements).unwrap();
            assert!(commands.is_empty());
        }
        screen(&mut s, 30, 38);
        assert_eq!(
            s.out
                .iter()
                .filter(|v| v["action"] == "markdownImage")
                .count(),
            1
        );
        s.receive(json!({"edits":[[0,{"kind":"assistant","text":"![](other.png)"}]]}))
            .unwrap();
        assert!(rendered(&mut s, 80).contains("Loading…"));
        assert_ne!(pending(&s, 0), Some(request));
        s.receive(json!({"markdownImage":{"draft":"one","request":request,"base64":data}}))
            .unwrap();
        assert!(rendered(&mut s, 80).contains("Loading…"));
    }
}

#[test]
fn reordered_visuals_keep_independent_slots_in_the_final_reply() {
    let mut s = chat(&format!("$x$\n\n{GRAPH}\n\n$$y$$\n\n$x$"));
    rendered(&mut s, 100);
    let ids: Vec<_> = s.rows[0].diagrams().iter().map(|d| d.id()).collect();
    assert_eq!(ids.len(), 4);
    let text = format!("{GRAPH}\n\n$x$\n\n$x$\n\n$$y$$");
    s.receive(json!({"edits":[[0,{"kind":"assistant","text":text}]]}))
        .unwrap();
    screen(&mut s, 100, 38);
    assert!(s.visual.job.is_none());
    for (idx, old) in [1, 0, 3, 2].into_iter().enumerate() {
        assert_eq!(ids[old], s.rows[0].diagrams()[idx].id());
    }
}

#[test]
fn adjacent_display_formulas_share_a_frame_but_keep_individual_previews() {
    for mode in [Mode::Kitty, Mode::Tmux] {
        let mut s = chat(
            "$$x$$\n\\[y^2\\]\n\n~~~math\nz^3\n~~~\n\nText\n\n$$a$$\n\n$$b$$\n\n### Heading\n\n$$c$$",
        );
        s.visual.mode = mode;
        for width in [90, 32, 100] {
            let text = rendered(&mut s, width);
            assert_eq!(text.matches('╭').count(), 3, "{text}");
            assert_eq!(text.matches('╰').count(), 3);
            assert_eq!(s.placements.len(), 6);
            assert_eq!(visible(&s).len(), 6);
            for i in [0, 1, 3] {
                let upper = s.placements[i].area;
                let lower = s.placements[i + 1].area;
                assert_eq!(upper.bottom() + 1, lower.top());
                assert!(lower.right() < width);
            }
        }
        press(&mut s, F(1));
        press(&mut s, Char('m'));
        press(&mut s, Char('n'));
        press(&mut s, Char('c'));
        assert_eq!(s.out.last().unwrap()["text"], "y^2");
    }
}

#[test]
fn streaming_wider_formula_expands_the_whole_frame_and_preserves_the_first_image() {
    let mut s = chat("$$a$$");
    s.visual.mode = Mode::Kitty;
    rendered(&mut s, 112);
    let first = s.rows[0].diagrams()[0].id();
    s.receive(json!({"edits":[[0,{"append":"\n\n$$a+b+c+d+e+f+g+h+i+j+k+l+m+n+o+p+q+r$$"}]]}))
        .unwrap();
    rendered(&mut s, 112);
    assert_eq!(first, s.rows[0].diagrams()[0].id());
    let lines = s.rows[0].doc.as_ref().unwrap().lines();
    let borders: Vec<_> = lines.iter().filter(|line| line.width() != 0).collect();
    let size = borders[0].width();
    assert!(size > 56 && size <= 108);
    assert!(borders.iter().all(|l| l.width() == size));
    assert!(
        borders[1..borders.len() - 1]
            .iter()
            .all(|l| l.to_string().trim().starts_with('│'))
    );
    s.receive(json!({"edits":[[0,{"append":"\n\n$x$\n\n$$b$$"}]]}))
        .unwrap();
    assert_eq!(rendered(&mut s, 112).matches('╭').count(), 2);
}

#[test]
fn shared_formula_frames_respect_quotes_and_fallback_content() {
    let mut s = chat("> $$a$$\n>\n> $$b$$\n\n$$c$$\n\n$$\\unknown{x}$$\n\n$$d$$");
    s.visual.mode = Mode::Kitty;
    let text = rendered(&mut s, 76);
    assert_eq!(text.matches('╭').count(), 4, "{text}");
    assert!(text.contains(r"\unknown{x}"));
    assert_eq!(s.placements.len(), 4);
    assert_eq!(
        s.placements[0].area.bottom() + 1,
        s.placements[1].area.top()
    );
}

#[test]
fn content_frames_use_muted_edges_and_hints_with_bright_titles() {
    let mut s = chat(
        "~~~python\nx = 1\n~~~\n\n![test](plot.png)\n\n~~~mermaid\nflowchart LR\n A --> B\n~~~",
    );
    populate(&mut s, Mode::Kitty, 120, 60);
    let buf = screen(&mut s, 84, 38);
    let mut titles = vec![];
    for cells in buf.content.chunks(84) {
        let Some(x) = cells.iter().position(|c| c.symbol() == "╭") else {
            continue;
        };
        let code = cells[x + 3].symbol() == "";
        let picture = cells[x + 3].symbol() == "";
        let start = if code || picture { 5 } else { 3 };
        let title = cells[x + start..]
            .iter()
            .take_while(|c| c.symbol() != " ")
            .map(|c| c.symbol())
            .collect::<String>();
        let end = cells.iter().position(|c| c.symbol() == "╮").unwrap();
        for (i, cell) in cells[x..=end].iter().enumerate() {
            let expected = if (3..start + title.len()).contains(&i) {
                if code {
                    Color::from_u32(0xffbc03)
                } else if picture {
                    Color::from_u32(0x00bcd4)
                } else {
                    palette::AQUA
                }
            } else {
                palette::OVERLAY1
            };
            assert_eq!(cell.fg, expected, "{title} at {i}");
        }
        titles.push(title);
    }
    assert_eq!(titles, ["python", "image", "mermaid"]);
    assert_eq!(rows(&buf).matches("F1 m preview").count(), 2);
}

#[test]
fn scrolling_inside_a_shared_frame_anchors_the_full_formula_cycle() {
    let mut s = chat(&("$$x$$\n\n".repeat(6) + "$$y$$"));
    s.visual.mode = Mode::Kitty;
    rendered(&mut s, 80);
    press(&mut s, F(1));
    press(&mut s, Home);
    screen(&mut s, 80, 12);
    assert_eq!(visible(&s).first(), Some(&(0, 0)));
    assert!(visible(&s).len() < 7);
    press(&mut s, End);
    screen(&mut s, 80, 12);
    assert_ne!(visible(&s).first(), Some(&(0, 0)));
    assert_eq!(visible(&s).last(), Some(&(0, 6)));
    let first = visible(&s)[0].1;
    assert_eq!(s.placements.len(), visible(&s).len());
    press(&mut s, Char('m'));
    assert!(rows(&screen(&mut s, 80, 12)).contains(&format!("Formula {}/7", first + 1)));
    press(&mut s, Char('p'));
    assert!(rows(&screen(&mut s, 80, 12)).contains(&format!("Formula {first}/7")));
    press(&mut s, Char('c'));
    assert_eq!(s.out.last().unwrap()["text"], "x");
}

#[test]
fn cells_preserve_tex_and_separate_display_from_surrounding_words() {
    for mode in [Mode::Kitty, Mode::Tmux, Mode::Blocks] {
        let mut s = chat(
            r"| Type | One | Two |
|---|---|---|
| value | $|x|$ | $$|x|$$ |
| norm | $\|x\|$ | $$P(A|B)$$ |
| test | use $x=2$ now | before $$x=2$$ after |

outside $$x=2$$ end",
        );
        s.visual.mode = mode;
        for width in [82, 38, 69] {
            let text = rendered(&mut s, width);
            let items = &s.rows[0].diagrams();
            assert_eq!(
                items.iter().map(|d| d.source()).collect::<Vec<_>>(),
                ["|x|", "|x|", r"\|x\|", "P(A|B)", "x=2", "x=2", "x=2"],
                "{text}"
            );
            assert!(items[..6].iter().all(|d| d.in_table()));
            assert!(!items[6].in_table());
            let before = text.lines().position(|l| l.contains("before")).unwrap();
            let after = text.lines().position(|l| l.contains("after")).unwrap();
            assert!(after >= before + 2, "{text}");
            assert!(items[1].columns_in_row().start > items[0].columns_in_row().start);
            assert_eq!(visible(&s).len(), 7);
        }
    }
}

#[test]
fn table_pictures_stay_side_by_side_and_preview_in_source_order() {
    let mut bytes = std::io::Cursor::new(vec![]);
    image::RgbImage::new(240, 110)
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    let data = STANDARD.encode(bytes.into_inner());
    for mode in [Mode::Kitty, Mode::Tmux, Mode::Blocks] {
        let mut s = chat(
            "| A | B | C |\n|---|---|---|\n| ![first](a.png) | ![second](b.png) | ![third](c.png) |",
        );
        s.visual.mode = mode;
        rendered(&mut s, 80);
        for i in [2, 0, 1] {
            let request = pending(&s, i).unwrap();
            s.receive(json!({"markdownImage":{"draft":"one","request":request,"base64":data}}))
                .unwrap();
            rendered(&mut s, 80);
        }
        s.receive(json!({"edits":[[0,{"append":"\n\ncontinued"}]]}))
            .unwrap();
        for width in [80, 34, 60] {
            let text = rendered(&mut s, width);
            assert!(
                !text.contains("first")
                    && !text.contains("╭─  image")
                    && text.contains("continued"),
                "{text}"
            );
            assert_eq!(visible(&s).len(), 3);
            let d = &s.rows[0].diagrams();
            for cells in d.windows(2) {
                assert_eq!(
                    cells[0].lines_in_row().unwrap().start,
                    cells[1].lines_in_row().unwrap().start
                );
                assert!(cells[0].columns_in_row().end < cells[1].columns_in_row().start);
            }
            if mode == Mode::Blocks {
                assert!(text.contains('▀'));
            } else {
                assert_eq!(s.placements.len(), 3);
                assert!(s.placements[2].area.right() <= width);
            }
        }
        assert_eq!(
            s.out
                .iter()
                .filter(|v| v["action"] == "markdownImage")
                .count(),
            3
        );
        press(&mut s, F(1));
        press(&mut s, Char('m'));
        for (key, n) in [('n', 2), ('n', 3), ('p', 2)] {
            press(&mut s, Char(key));
            assert!(rows(&screen(&mut s, 80, 38)).contains(&format!("Image {n}/3")));
        }
    }
}

#[test]
fn code_navigation_uses_final_positions_after_lists_and_diagrams_expand() {
    let mut s = chat(
        "1. nested\n   - item\n2. more\n\n![demo](shot.png)\n\n> ~~~rust\n> let x = 1;\n> ~~~\n\n~~~\ntext\n~~~",
    );
    populate(&mut s, Mode::Kitty, 650, 510);
    screen(&mut s, 90, 30);
    press(&mut s, F(1));
    press(&mut s, Home);
    for c in "vv2j".chars() {
        press(&mut s, Char(c));
    }
    let frame = screen(&mut s, 90, 30);
    assert!(
        rows(&frame)
            .lines()
            .any(|l| l.starts_with("") && l.contains("▋ ╭─  rust"))
    );
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "let x = 1;\n");
    press(&mut s, Char('j'));
    let frame = screen(&mut s, 72, 30);
    assert!(
        rows(&frame)
            .lines()
            .any(|l| l.starts_with("") && l.contains("╭─ 󰈙 text"))
    );
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], "text\n");
}
