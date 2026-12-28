use super::{
    Lines, Snippet, VisualLayout, snippets,
    template::{self, Template},
};
use crate::visual::{Kind, closed};
use pulldown_cmark::CodeBlockKind;
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::{Arc, LazyLock, RwLock},
};

#[derive(Clone, PartialEq)]
enum Target {
    Code(Option<String>),
    Visual(Kind),
}

#[derive(Clone, PartialEq)]
struct Renderer {
    target: Target,
    template: Option<Arc<Template>>,
}

fn language(s: &str) -> bool {
    !s.is_empty() && !s.contains(|c: char| c.is_whitespace() || c.is_control())
}

impl Renderer {
    // A definition can only target a terminal renderer, never another template.
    fn parse(name: &str) -> Option<Self> {
        let target = match name {
            "table" => Target::Visual(Kind::Table),
            "code" => Target::Code(None),
            _ if name.starts_with("code:") && language(&name[5..]) => {
                Target::Code(Some(name[5..].to_owned()))
            }
            _ => Target::Visual(BUILTINS.iter().find(|(key, _)| *key == name)?.1),
        };
        Some(Self {
            target,
            template: None,
        })
    }
}

#[derive(PartialEq)]
pub(super) struct Registry(HashMap<String, Renderer>);

const BUILTINS: [(&str, Kind); 2] = [("mermaid", Kind::Mermaid), ("math", Kind::Display)];

impl Registry {
    fn new(plugins: &Value) -> Self {
        let mut mapping = HashMap::from(BUILTINS.map(|(name, kind)| {
            (
                name.into(),
                Renderer {
                    target: Target::Visual(kind),
                    template: None,
                },
            )
        }));
        let markdown = plugins
            .as_array()
            .into_iter()
            .flatten()
            .map(|p| &p["markdown"]);
        let mut definitions = HashMap::new();
        for (name, data) in markdown
            .clone()
            .flat_map(|m| m["renderers"].as_object())
            .flatten()
        {
            if template::valid_name(name)
                && let Some(mut renderer) = data["target"].as_str().and_then(Renderer::parse)
                && let Some(template) = Template::parse(data)
            {
                renderer.template = Some(Arc::new(template));
                definitions.insert(name.as_str(), renderer);
            }
        }
        for (lang, name) in markdown.flat_map(|m| m["fences"].as_object()).flatten() {
            let Some(name) = name.as_str() else {
                continue;
            };
            if !language(lang) {
                continue;
            }
            let lang = lang.to_lowercase();
            if name == "code" {
                mapping.remove(&lang);
                continue;
            }
            let renderer = match name.strip_prefix("render:") {
                Some(id) => definitions.get(id).cloned(),
                None => Renderer::parse(name),
            };
            if let Some(renderer) = renderer {
                mapping.insert(lang, renderer);
            }
        }
        Self(mapping)
    }

    pub(super) fn needs_tabs(&self) -> bool {
        self.0
            .values()
            .any(|r| r.template.is_some() || r.target == Target::Visual(Kind::Table))
    }

    pub(super) fn resolve(&self, block: &CodeBlockKind<'_>, raw: &str) -> Fence {
        let lang = match block {
            CodeBlockKind::Fenced(info) => info.split_whitespace().next().unwrap_or_default(),
            CodeBlockKind::Indented => "",
        };
        let renderer = self.0.get(&lang.to_lowercase()).filter(|r| {
            (r.template.is_none() && matches!(r.target, Target::Code(_))) || closed(raw)
        });
        Fence {
            lang: lang.into(),
            renderer: renderer.cloned(),
        }
    }
}

pub(super) struct Fence {
    lang: String,
    renderer: Option<Renderer>,
}

impl Fence {
    pub(super) fn render(
        self,
        source: String,
        width: usize,
        layout: &mut VisualLayout,
        snippets: &mut Vec<Snippet>,
    ) -> Lines {
        let Some(renderer) = self.renderer else {
            return snippets::frame(source, &self.lang, width, snippets);
        };
        let output = renderer.template.map(|template| template.expand(&source));
        match renderer.target {
            Target::Visual(kind) => {
                let native = BUILTINS
                    .iter()
                    .any(|&(name, target)| target == kind && name.eq_ignore_ascii_case(&self.lang));
                let mark = if native && output.is_none() {
                    layout.add(source, kind)
                } else {
                    layout.add_fence(source, output, kind)
                };
                vec![mark.into()]
            }
            Target::Code(alias) => {
                let syntax = alias.as_deref().unwrap_or(&self.lang);
                let Some(output) = output else {
                    return snippets::frame(source, syntax, width, snippets);
                };
                let index = snippets.len();
                let lines = snippets::frame(output, syntax, width, snippets);
                if let Some(snippet) = snippets.get_mut(index) {
                    snippet.source = source.into();
                }
                lines
            }
        }
    }
}

// Each Markdown parse keeps one snapshot, including nested quotes. Expensive
// layout and worker rendering never hold the configuration lock.
static REGISTRY: LazyLock<RwLock<Arc<Registry>>> =
    LazyLock::new(|| RwLock::new(Arc::new(Registry::new(&Value::Null))));

pub(super) fn registry() -> Arc<Registry> {
    REGISTRY.read().unwrap().clone()
}

pub(crate) fn configure_plugins(plugins: &Value) -> bool {
    let next = Registry::new(plugins);
    let mut current = REGISTRY.write().unwrap();
    if **current == next {
        return false;
    }
    *current = Arc::new(next);
    true
}
