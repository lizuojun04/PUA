use crate::{palette, rich::Lines};
use latex_rust::{
    AtomKind, Delimiter, EnvRow, IntegralKind, MathNode as N, MatrixStyle, glyph_char,
};
use ratatui::prelude::*;
use unicode_width::UnicodeWidthStr;

struct Grid {
    lines: Vec<String>,
    base: usize,
}
impl Grid {
    fn plain(s: impl ToString) -> Self {
        Self {
            lines: vec![s.to_string()],
            base: 0,
        }
    }
    fn width(&self) -> usize {
        self.lines.iter().map(|s| s.width()).max().unwrap_or(0)
    }
    fn join(items: Vec<Self>) -> Self {
        let base = items.iter().map(|g| g.base).max().unwrap_or(0);
        let depth = items
            .iter()
            .map(|g| g.lines.len() - g.base)
            .max()
            .unwrap_or(1);
        let mut lines = vec![String::new(); base + depth];
        for item in items {
            let w = item.width();
            for (i, l) in lines.iter_mut().enumerate() {
                let text = (i + item.base)
                    .checked_sub(base)
                    .and_then(|j| item.lines.get(j))
                    .map_or("", String::as_str);
                l.push_str(text);
                l.push_str(&" ".repeat(w - text.width()));
            }
        }
        Self { lines, base }
    }
    fn stack(top: &str, mid: &str, bottom: &str) -> Self {
        let w = top.width().max(mid.width()).max(bottom.width());
        let base = usize::from(!top.is_empty());
        let lines = [top, mid, bottom]
            .into_iter()
            .filter(|s| !s.is_empty())
            .map(|s| format!("{}{s}", " ".repeat((w - s.width()) / 2)))
            .collect();
        Self { lines, base }
    }
}
fn delimiter(d: &Delimiter) -> Option<String> {
    Some(match d {
        Delimiter::Empty => String::new(),
        Delimiter::Char(c) => c.to_string(),
        Delimiter::Named(n) => glyph_char(n)?.to_string(),
    })
}
fn script(s: &str, upper: bool) -> String {
    let (raw, chars) = if upper {
        ("0123456789+-−=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ⁿⁱ")
    } else {
        ("0123456789+-−=()ijkn", "₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ᵢⱼₖₙ")
    };
    s.chars()
        .map(|c| chars.chars().nth(raw.chars().position(|r| r == c)?))
        .collect::<Option<String>>()
        .unwrap_or_else(|| format!("{}({s})", if upper { "^" } else { "_" }))
}

fn flat(n: &N) -> Option<String> {
    layout(n, false)?.lines.into_iter().next()
}
fn script_base(n: &N) -> Option<String> {
    let text = flat(n)?;
    Some(
        if matches!(n, N::Fraction(..)) || matches!(n,N::Row(items) if items.len()>1) {
            format!("({text})")
        } else {
            text
        },
    )
}

fn matrix(style: MatrixStyle, rows: &[EnvRow], display: bool) -> Option<Grid> {
    let mut cells = vec![];
    let mut widths = vec![];
    for row in rows {
        let EnvRow::Cells { cells: row, .. } = row else {
            return None;
        };
        let row = row.iter().map(flat).collect::<Option<Vec<_>>>()?;
        widths.resize(widths.len().max(row.len()), 0);
        for (w, c) in widths.iter_mut().zip(&row) {
            *w = (*w).max(c.width())
        }
        cells.push(row);
    }
    if cells.is_empty() {
        return None;
    }
    use MatrixStyle::*;
    let (l, r) = match style {
        Pmatrix => ("(", ")"),
        Bmatrix => ("[", "]"),
        BBmatrix => ("{", "}"),
        Vmatrix => ("│", "│"),
        VVmatrix => ("║", "║"),
        Cases => ("{", ""),
        _ => ("", ""),
    };
    if !display {
        let text = cells
            .iter()
            .map(|row| row.join(", "))
            .collect::<Vec<_>>()
            .join("; ");
        return Some(Grid::plain(format!("{l}{text}{r}")));
    }
    let n = cells.len();
    let mut lines = vec![];
    for (i, row) in cells.into_iter().enumerate() {
        let (left, right) = match (style, n, i) {
            (_, 1, _) => (l, r),
            (Pmatrix, _, 0) => ("⎛", "⎞"),
            (Pmatrix, _, i) if i + 1 == n => ("⎝", "⎠"),
            (Pmatrix, ..) => ("⎜", "⎟"),
            (Bmatrix, _, 0) => ("⎡", "⎤"),
            (Bmatrix, _, i) if i + 1 == n => ("⎣", "⎦"),
            (Bmatrix, ..) => ("⎢", "⎥"),
            _ => (l, r),
        };
        let text = row
            .iter()
            .zip(&widths)
            .map(|(c, w)| format!("{}{c}", " ".repeat(w - c.width())))
            .collect::<Vec<_>>()
            .join("  ");
        lines.push(format!("{left} {text} {right}"));
    }
    Some(Grid { lines, base: n / 2 })
}

fn layout(n: &N, display: bool) -> Option<Grid> {
    use Grid as G;
    let plain = |s: String| Some(G::plain(s));
    let limit = |op: &str, lo: Option<&N>, hi: Option<&N>| {
        let low = if let Some(v) = lo {
            flat(v)?
        } else {
            String::new()
        };
        let high = if let Some(v) = hi {
            flat(v)?
        } else {
            String::new()
        };
        if display {
            Some(G::stack(&high, op, &low))
        } else {
            plain(format!(
                "{op}{}{}",
                script(&low, false),
                script(&high, true)
            ))
        }
    };
    match n {
        N::Row(nodes) => {
            let mut items = vec![];
            for (i, v) in nodes.iter().enumerate() {
                let space = matches!(v, N::Atom(_, AtomKind::Rel | AtomKind::Bin))
                    || matches!(v,N::Symbol(s) if matches!(s.as_str(),"neq"|"le"|"ge"|"leq"|"geq"|"to"|"times"|"cdot"|"approx"|"in"));
                if space && i > 0 {
                    items.push(G::plain(" "));
                }
                if matches!(v, N::Matrix(..)) && i > 0 && !space {
                    items.push(G::plain(" "));
                }
                items.push(layout(v, display)?);
                if (space && i > 0)
                    || matches!(
                        v,
                        N::Sum(..) | N::Product(..) | N::Limit(..) | N::Integral(..)
                    )
                {
                    items.push(G::plain(" "));
                }
            }
            Some(G::join(items))
        }
        N::Atom(c, _) => Some(G::plain(*c)),
        N::Text(s, _) | N::Operator(s, _) => plain(s.clone()),
        N::Symbol(s) => Some(G::plain(glyph_char(s)?)),
        N::Space(_) => Some(G::plain(" ")),
        N::Fraction(a, b) => {
            let a = flat(a)?;
            let b = flat(b)?;
            if display {
                Some(G::stack(&a, &"─".repeat(a.width().max(b.width()) + 2), &b))
            } else {
                let group = |s: String| if s.width() > 1 { format!("({s})") } else { s };
                plain(format!("{}/{}", group(a), group(b)))
            }
        }
        N::Radical(index, r) => {
            let i = if let Some(i) = index {
                script(&flat(i)?, true)
            } else {
                String::new()
            };
            let r = flat(r)?;
            plain(if r.width() > 1 {
                format!("{i}√({r})")
            } else {
                format!("{i}√{r}")
            })
        }
        N::Subscript(a, b) | N::Superscript(a, b) => {
            plain(script_base(a)? + &script(&flat(b)?, matches!(n, N::Superscript(..))))
        }
        N::SubSup(a, b, c) => {
            plain(script_base(a)? + &script(&flat(b)?, false) + &script(&flat(c)?, true))
        }
        N::Delimited(l, v, r) => Some(G::join(vec![
            G::plain(delimiter(l)?),
            layout(v, display)?,
            G::plain(delimiter(r)?),
        ])),
        N::SizedDelim(d, ..) => plain(delimiter(d)?),
        N::Sum(l, h) => limit("∑", l.as_deref(), h.as_deref()),
        N::Product(l, h) => limit("∏", l.as_deref(), h.as_deref()),
        N::Limit(l) => limit("lim", l.as_deref(), None),
        N::Integral(kind, l, h) => limit(
            match kind {
                IntegralKind::Int => "∫",
                IntegralKind::Iint => "∬",
                IntegralKind::Iiint => "∭",
                IntegralKind::Oint => "∮",
                IntegralKind::Oiint => "∯",
            },
            l.as_deref(),
            h.as_deref(),
        ),
        N::Matrix(style, _, rows) => matrix(*style, rows, display),
        N::Color(_, v) | N::TextColor(_, v) => layout(v, display),
        _ => None,
    }
}

pub(super) fn render(ast: &N, display: bool) -> Option<Lines> {
    let grid = layout(ast, display)?;
    if grid.width() == 0 {
        return None;
    }
    Some(
        grid.lines
            .into_iter()
            .map(|s| {
                let mut line = Line::default();
                let mut text = String::new();
                for ch in s.trim_end().chars() {
                    if "∑∏∫∬∭∮∯√─⎛⎜⎝⎞⎟⎠⎡⎤⎣⎦⎢⎥".contains(ch)
                    {
                        if !text.is_empty() {
                            line.push_span(std::mem::take(&mut text));
                        }
                        line.push_span(ch.to_string().fg(palette::TEAL));
                    } else {
                        text.push(ch);
                    }
                }
                if !text.is_empty() {
                    line.push_span(text);
                }
                line
            })
            .collect(),
    )
}
