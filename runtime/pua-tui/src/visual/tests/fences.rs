use super::*;
use ratatui::style::Modifier;
use serde_json::Value;

#[test]
fn markdown_plugins_share_the_registry_across_workers_and_previews() {
    // Other State tests also configure the process-wide renderer on head changes.
    const ISOLATED: &str = "PUA_TUI_FENCE_TEST";
    if std::env::var_os(ISOLATED).is_none() {
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .arg("--exact")
            .arg(std::thread::current().name().unwrap())
            .env(ISOLATED, "1")
            .status()
            .unwrap();
        assert!(status.success());
        return;
    }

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
    assert!(!rich::configure_plugins(&Value::Null));
    assert!(!rich::configure_plugins(&json!([{"markdown":{"fences":{
        "mermaid":"shell","x":"picture","y":"code:","z":"code:sh\n","bad":1
    }}}])));
    assert!(rich::configure_plugins(&plugins));
    assert!(!rich::configure_plugins(&plugins));
    std::thread::spawn(|| {
        let render = |text| rich::markdown(text, 80, "");
        assert_eq!(
            render("~~~SCRIPT linenums\nprint(1)\n~~~"),
            render("~~~python\nprint(1)\n~~~")
        );
        assert_eq!(
            render(GRAPH),
            rich::code_block("flowchart LR\n A[Browser] --> B[Gateway]\n", "mermaid", 80)
        );
    })
    .join()
    .unwrap();

    let tsv = "Name\tValue\n猫\t**literal** | $x$  \n";
    let mut plain: rich::Row = serde_json::from_value(json!({
        "kind":"markdown", "text":format!("~~~tsv\n{tsv}~~~")
    }))
    .unwrap();
    let header = &plain.lines(64, false, "")[0];
    assert!(header.style.add_modifier.contains(Modifier::BOLD));
    assert!(header.to_string().contains("Name │ Value"));
    let mut s = State::default();
    s.receive(json!({
        "head":{"id":"one","session":true,"plugins":plugins},"commands":[],
        "rows":[{"kind":"assistant","text":format!("~~~TsV extra\n{tsv}")}]
    }))
    .unwrap();
    assert!(rendered(&mut s, 84).contains("TsV"));
    assert!(s.rows[0].diagrams.is_empty());
    s.receive(json!({"edits":[[0,{"append":"~~~\n"}]]}))
        .unwrap();
    let full = rendered(&mut s, 84);
    assert!(
        full.contains("Name │ Value") && full.contains("**literal** | $x$"),
        "{full}"
    );
    assert_eq!(s.transcript.media.len(), 1);
    press(&mut s, F(1));
    press(&mut s, Char('y'));
    let copied = json!({"action":"copyBlock","draft":"one","text":tsv});
    assert_eq!(s.out.pop().unwrap(), copied);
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
        assert_eq!(row.diagrams.len(), 3);
        assert!(row.diagrams[1].kind == Kind::Mermaid);
        assert!(row.diagrams[2].kind == Kind::Display);
        let sources: Vec<_> = row.snippets.iter().map(|s| &*s.source).collect();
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
            row.snippets
                .windows(2)
                .all(|s| s[0].lines.end < s[1].lines.start)
        );
    }
    s.receive(json!({"head":{"id":"one","session":true,"plugins":[]},"commands":[]}))
        .unwrap();
    assert!(rendered(&mut s, 86).contains("TsV"));
    assert!(s.rows[0].diagrams.is_empty());
    assert!(!rich::configure_plugins(&Value::Null));
}

fn custom_renderers() {
    assert!(!rich::configure_plugins(&json!([{"markdown":{
        "renderers":{
            "a":{"target":"render:b","line":"$0"},
            "b":{"target":"render:a","line":"$0"},
            "Bad":{"target":"code","line":"$0"},
            "unsafe":{"target":"shell","line":"$0"}
        },
        "fences":{"x":"render:a","math":"render:unknown","y":"render:Bad","z":"render:unsafe"}
    }}])));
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
    assert!(!rich::configure_plugins(&plugins));
    let full = rendered(&mut s, 84);
    assert!(
        full.contains("Metric │ Value") && full.contains("Total  │ 10"),
        "{full}"
    );
    let copy = json!({"action":"copyBlock","draft":"test","text":source});
    press(&mut s, F(1));
    press(&mut s, Char('y'));
    assert_eq!(s.out.pop().unwrap(), copy);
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
    assert_eq!(&*row.diagrams[1].src, "flowchart LR\nA --> B");
    assert_eq!(&*row.diagrams[2].src, "x^2");
    assert_eq!(
        row.snippets.iter().map(|s| &*s.source).collect::<Vec<_>>(),
        [source, "42\n", "A:B\n", "x\n"]
    );
    assert!(rich::configure_plugins(&Value::Null));
}
