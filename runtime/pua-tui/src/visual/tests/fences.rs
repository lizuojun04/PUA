use super::*;
use pt_render::Plugins;
use ratatui::style::Modifier;

#[test]
fn markdown_plugins_share_the_registry_across_workers_and_previews() {
    aliases();
    custom_renderers();
}

fn aliases() {
    let plugins = json!([
        {"id":"aliases","name":"Aliases","markdown":{"fences":{
            "Chart":"mermaid","tex":"math","script":"code:python","mermaid":"code"
        }}},
        {"id":"data","name":"Data","markdown":{"fences":{"tsv":"table"}}}
    ]);

    assert!(
        Plugins::default()
            == Plugins::new(
                &json!([{"markdown":{"fences":{
                    "mermaid":"shell","x":"picture","y":"code:","z":"code:sh\n","bad":1
                }}}]),
                "terminal"
            )
    );
    let renderer = Renderer::default().with_plugins(Plugins::new(&plugins, "terminal"));
    let worker = renderer.clone();
    std::thread::spawn(move || {
        let render = |text| worker.render_text(text, 80, "");
        assert_eq!(
            render("~~~SCRIPT linenums\nprint(1)\n~~~"),
            render("~~~python\nprint(1)\n~~~")
        );
        assert_eq!(
            render(GRAPH),
            worker.code_block("flowchart LR\n A[Browser] --> B[Gateway]\n", "mermaid", 80)
        );
    })
    .join()
    .unwrap();

    let tsv = "Name\tValue\n猫\t**literal** | $x$  \n";
    let mut plain: rich::Row = serde_json::from_value(json!({
        "kind":"markdown", "text":format!("~~~tsv\n{tsv}~~~")
    }))
    .unwrap();
    let header = &plain.view(&renderer, 64, "")[0];
    assert!(header.style.add_modifier.contains(Modifier::BOLD));
    assert!(header.to_string().contains("Name │ Value"));
    let mut s = State::default();
    s.receive(json!({
        "head":{"id":"one","session":true,"plugins":plugins},"commands":[],
        "rows":[{"kind":"assistant","text":format!("~~~TsV extra\n{tsv}")}]
    }))
    .unwrap();
    assert!(rendered(&mut s, 84).contains("TsV"));
    assert!(s.rows[0].diagrams().is_empty());
    s.receive(json!({"edits":[[0,{"append":"~~~\n"}]]}))
        .unwrap();
    let full = rendered(&mut s, 84);
    assert!(
        full.contains("Name │ Value") && full.contains("**literal** | $x$"),
        "{full}"
    );
    assert_eq!(s.transcript.media.len(), 1);
    press(&mut s, F(1));
    press(&mut s, Char('i'));
    press(&mut s, Char('y'));
    let copied = json!({"action":"copyBlock","draft":"one","text":tsv});
    assert_eq!(s.out.pop().unwrap()["text"], tsv);
    press(&mut s, Char('m'));
    let preview = rendered(&mut s, 84);
    assert!(
        preview.contains("Table") && preview.contains("Name │ Value"),
        "{preview}"
    );
    press(&mut s, Char('s'));
    assert!(rendered(&mut s, 84).contains("Name    Value"));
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop().unwrap(), copied);
    press(&mut s, Char('q'));
    s.receive(json!({"edits":[[0,{"append":
        "\n~~~script\nif True:\n\tprint(1)  \n~~~\n\n> ~~~CHART\n> flowchart LR\n> A --> B\n> ~~~\n\n~~~tex\nx^2\n~~~"
    }]]})).unwrap();
    for width in [86, 34, 86] {
        rendered(&mut s, width);
        let row = &s.rows[0];
        assert_eq!(row.diagrams().len(), 3);
        assert!(row.diagrams()[1].kind() == Kind::Mermaid);
        assert!(row.diagrams()[2].kind() == Kind::Display);
        let sources: Vec<_> = row
            .doc
            .as_ref()
            .unwrap()
            .snippets()
            .iter()
            .map(|s| &*s.source)
            .collect();
        assert_eq!(
            sources,
            [
                tsv,
                "if True:\n\tprint(1)  \n",
                "flowchart LR\nA --> B\n",
                "x^2\n"
            ]
        );
        assert!(
            row.doc
                .as_ref()
                .unwrap()
                .snippets()
                .windows(2)
                .all(|s| s[0].lines.end < s[1].lines.start)
        );
    }
    s.receive(json!({"head":{"id":"one","session":true,"plugins":[]},"commands":[]}))
        .unwrap();
    assert!(rendered(&mut s, 86).contains("TsV"));
    assert!(s.rows[0].diagrams().is_empty());
}

fn custom_renderers() {
    assert!(
        Plugins::default()
            == Plugins::new(
                &json!([{"markdown":{
                    "renderers":{
                        "a":{"target":"render:b","line":"$0"},
                        "b":{"target":"render:a","line":"$0"},
                        "Bad":{"target":"code","line":"$0"},
                        "unsafe":{"target":"shell","line":"$0"}
                    },
                    "fences":{"x":"render:a","math":"render:unknown","y":"render:Bad","z":"render:unsafe"}
                }}]),
                "terminal"
            )
    );
    let plugins = json!([
        {"id":"bindings","name":"Bindings","markdown":{"fences":{
            "benchlog":"render:bench","pylog":"render:py","pathlog":"render:path","squared":"render:square"
        }}},
        {"id":"formats","name":"Formats","markdown":{"renderers":{
            "bench":{"target":"table","split":"=","header":"Metric\tValue","line":"$1\t$2","footer":"Total\t10"},
            "py":{"target":"code:python","line":"print($0)"},
            "path":{"target":"mermaid","header":"flowchart LR","split":":","line":"$1 --> $2"},
            "square":{"target":"math","line":"$0^2"}
        }}}
    ]);
    let source = "time=3\nsize=7  \n";
    let mut s = State::default();
    s.receive(json!({
        "head":{"id":"test","session":true,"plugins":plugins},"commands":[],
        "rows":[{"kind":"assistant","text":format!("~~~benchlog\n{source}~~~")}]
    }))
    .unwrap();
    assert!(s.transcript.renderer.plugins() == &Plugins::new(&plugins, ""));
    let full = rendered(&mut s, 84);
    assert!(
        full.contains("Metric │ Value") && full.contains("Total  │ 10"),
        "{full}"
    );
    let copy = json!({"action":"copyBlock","draft":"test","text":source});
    press(&mut s, F(1));
    press(&mut s, Char('i'));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap()["text"], source);
    press(&mut s, Char('m'));
    assert!(rendered(&mut s, 84).contains("Metric │ Value"));
    press(&mut s, Char('s'));
    let preview = rendered(&mut s, 84);
    assert!(
        preview.contains("time=3") && !preview.contains("Metric"),
        "{preview}"
    );
    press(&mut s, Char('c'));
    assert_eq!(s.out.pop().unwrap(), copy);
    press(&mut s, Char('q'));
    s.receive(json!({"edits":[[0,{"append":
        "\n\n~~~pylog\n42\n~~~\n\n~~~pathlog\nA:B\n~~~\n\n~~~squared\nx\n~~~"
    }]]}))
    .unwrap();
    let full = rendered(&mut s, 84);
    assert!(
        full.contains("print(42)") && full.contains("python"),
        "{full}"
    );
    let row = &s.rows[0];
    assert_eq!(
        row.diagrams()[1].request().source(),
        "flowchart LR\nA --> B"
    );
    assert_eq!(row.diagrams()[2].request().source(), "x^2");
    assert_eq!(
        row.doc
            .as_ref()
            .unwrap()
            .snippets()
            .iter()
            .map(|s| &*s.source)
            .collect::<Vec<_>>(),
        [source, "42\n", "A:B\n", "x\n"]
    );
    assert!(s.transcript.renderer.plugins() != &Plugins::default());
}

#[test]
fn concurrent_windows_keep_their_own_callouts_and_unmodified_native_source() {
    let mut a = chat("");
    let mut b = chat("");
    let source = "> [!BUG]\n> **original**\n\n~~~rust\nlet x = 1;\n~~~\n\n> [!TIP]\n> 你好";
    for (client, title) in [(&mut a, "Alpha"), (&mut b, "Beta")] {
        client
            .receive(json!({
                "head":{"id":"one","session":true,"plugins":[{"id":"local","markdown":{
                    "callouts":{"bug":{"title":title,"icon":"!","quote":"│","color":"#e08ba0"}}
                }}]}, "commands":[],
                "rows":[{"kind":"native","name":"/example","progress":"done","text":source}]
            }))
            .unwrap();
    }
    for (client, title) in [(&mut a, "Alpha"), (&mut b, "Beta")] {
        let frame = rendered(client, 90);
        assert!(
            frame.contains(&format!("│ ! {title}")) && frame.contains("󰌶 Tip"),
            "{frame}"
        );
        assert!(frame.contains("/example · done"));
        let doc = client.rows[0].doc.as_ref().unwrap();
        assert_eq!(doc.source(), source);
        press(client, F(1));
        press(client, Home);
        press(client, Char('i'));
        press(client, Home);
        press(client, Char('j'));
        let page = rows(&screen(client, 90, 22));
        assert!(page.contains(" rust"), "{page}");
        press(client, Char('y'));
        assert_eq!(client.out.pop().unwrap()["text"], "let x = 1;\n");
    }
}

#[test]
fn coalesced_appends_and_authoritative_replacements_keep_exact_markdown() {
    let mut s = chat("old");
    screen(&mut s, 90, 30);
    for (edits, expected) in [
        (
            json!([[0,{"append":" part"}],[0,{"append":" two"}]]),
            "old part two",
        ),
        (
            json!([[0,{"append":" stale"}],[0,{"kind":"assistant","text":"final"}],[0,{"append":"!"}]]),
            "final!",
        ),
        (json!([[0,{"kind":"assistant","text":""}]]), ""),
    ] {
        s.receive(json!({"edits":edits})).unwrap();
        screen(&mut s, 90, 30);
        assert_eq!(s.rows[0].doc.as_ref().unwrap().source(), expected);
        assert!(s.rows[0].text.is_empty());
    }
}
