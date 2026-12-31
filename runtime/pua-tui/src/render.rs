use crate::{
    editor::Edit,
    new_chat, palette, rich, sessions,
    state::{State, string},
};
use ratatui::{prelude::*, widgets::Block};
use unicode_width::UnicodeWidthStr;

fn line(f: &mut Frame, area: Rect, n: u16, l: Line) {
    if n < area.height {
        f.render_widget(l, Rect::new(area.x, area.y + n, area.width, 1));
    }
}
pub(crate) fn editor(
    f: &mut Frame,
    area: Rect,
    e: &Edit,
    secret: bool,
    prefix: &str,
    accent: Color,
    focused: bool,
) -> Position {
    if area.is_empty() {
        return area.as_position();
    }
    let (rows, x, y) = e.layout(area.width.saturating_sub(3).max(1) as usize, secret);
    let offset = (y + 1).saturating_sub(area.height as usize);
    for (i, mut t) in rows
        .into_iter()
        .skip(offset)
        .take(area.height as usize)
        .enumerate()
    {
        let mark = if i + offset == 0 { prefix } else { "  " };
        t.spans.insert(0, mark.fg(accent).bold());
        line(f, area, i as u16, t);
    }
    let cursor = Position::new(area.x + 2 + x as u16, area.y + (y - offset) as u16);
    if focused {
        f.set_cursor_position(cursor);
    }
    cursor
}
fn styled_choice_label(label: &str) -> Vec<Span<'static>> {
    if let Some(rest) = label.strip_prefix("✓ ") {
        return vec![
            "✓ ".fg(palette::MINT).bold(),
            rest.to_owned().fg(palette::SKY).bold(),
        ];
    }
    if label.starts_with("  ") || label.starts_with("  ") {
        return vec![label.to_owned().fg(palette::SAPPHIRE).bold()];
    }
    if label.starts_with("  ") {
        return vec![label.to_owned().fg(palette::AQUA)];
    }
    if let Some(rest) = label.strip_prefix("★ ") {
        return vec!["★ ".fg(palette::AQUA), rest.to_owned().fg(palette::TEAL)];
    }
    if label.starts_with('/') && !label[1..].contains('/') {
        return vec![label.to_owned().fg(palette::SKY)];
    }
    if label.starts_with("~/") || label.starts_with('/') {
        return vec![label.to_owned().fg(palette::TEAL)];
    }
    if label.starts_with("+ ") {
        return vec![label.to_owned().fg(palette::AQUA)];
    }
    if let Some(first) = label.chars().next()
        && (('\u{e000}'..='\u{f8ff}').contains(&first)
            || ('\u{f0000}'..='\u{ffffd}').contains(&first))
        && let Some((icon, rest)) = label.split_once("  ")
    {
        let color = if icon == "" {
            palette::TEAL
        } else {
            palette::SAPPHIRE
        };
        return vec![format!("{icon}  ").fg(color), rest.to_owned().into()];
    }
    vec![label.to_owned().into()]
}

fn reference_row(row: &serde_json::Value, width: usize) -> rich::Lines {
    let label = string(&row["label"]);
    let detail = string(&row["detail"]);
    let mut spans = styled_choice_label(&label);
    if !label.starts_with("✓ ") {
        spans.insert(0, " ".dark_gray());
    }
    if !detail.is_empty() {
        spans.push(format!("  {detail}").gray());
    }
    rich::wrap_indented(Line::from(spans), width, 2)
}

fn choice(
    icons: &palette::Icons,
    f: &mut Frame,
    r: Rect,
    (label, detail): (&str, &str),
    source: Option<&str>,
    active: bool,
    accent: Color,
) {
    let source_width = if source.is_some() {
        r.width.saturating_sub(15).min(8)
    } else {
        0
    };
    let gutter = if source_width > 0 {
        source_width + 2
    } else {
        0
    };
    let right = if detail.is_empty() {
        0
    } else {
        let available = usize::from(r.width - gutter).saturating_sub(label.width() + 4);
        let budget = if source.is_some() {
            available
        } else {
            available.max(usize::from(r.width / 2))
        };
        detail.width().min(budget) as u16
    };
    let left = r.width.saturating_sub(right);
    let mut spans = vec![if active { "› ".into() } else { "  ".into() }];
    if let Some(source) = source
        && source_width > 0
    {
        let owner = sessions::clip(source.to_owned(), source_width, false);
        let padding = usize::from(gutter) - owner.width();
        let color = if active {
            palette::SUBTEXT1
        } else {
            palette::SUBTEXT0
        };
        spans.push(owner.fg(color).not_bold());
        spans.push(" ".repeat(padding).into());
    }
    if let Some(session) = sessions::choice_label(icons, label) {
        spans.extend(session);
    } else if active {
        spans.push(label.to_owned().into());
    } else {
        spans.extend(styled_choice_label(label));
    }
    let mut l = Line::from(spans);
    if active {
        l = l.fg(accent).bold();
    }
    f.render_widget(
        l,
        Rect {
            width: left.saturating_sub(1),
            ..r
        },
    );
    if right > 0 {
        let detail_color = if active {
            palette::SUBTEXT1
        } else {
            Color::Gray
        };
        f.render_widget(
            Line::from(sessions::clip(
                detail.to_owned(),
                right,
                detail.ends_with("↻ Reload"),
            ))
            .fg(detail_color)
            .right_aligned(),
            Rect {
                x: r.x + left,
                width: right,
                ..r
            },
        );
    }
    if active {
        palette::select_row(f, r);
    }
}
impl State {
    pub fn draw(&mut self, f: &mut Frame) {
        if self.transcript.renderer.mode() != self.visual.mode
            || self.transcript.renderer.cell_size() != self.visual.cell
        {
            self.transcript.renderer = self
                .transcript
                .renderer
                .clone()
                .with_mode(self.visual.mode)
                .with_cell_size(self.visual.cell);
            self.transcript.invalidate();
        }
        self.draw_frame(f);
        if self.visual.mode == pt_render::Mode::Mono {
            let area = f.area();
            crate::graphics::monochrome(f.buffer_mut(), area);
        } else {
            palette::apply(f.buffer_mut(), self.transcript.renderer.plugins());
        }
    }

    fn draw_frame(&mut self, f: &mut Frame) {
        let rect = f.area();
        self.hit.clear();
        self.placements.clear();
        if rect.height < 6 || rect.width < 20 {
            line(f, rect, 0, "Resize terminal".into());
            return;
        }
        let accent = if self.transcript.renderer.plugins().base_theme() == "night" {
            palette::NIGHT_ACCENT
        } else {
            palette::SKY
        };
        if self.menu.is_some() || self.visual.preview.is_some() {
            self.trim_diagrams(None);
        }
        if self.menu.is_some() {
            self.overlay(f, accent);
        } else if self.visual.preview.is_some() {
            self.draw_preview(f);
        } else {
            let chat = self.draw_panels(f, accent);
            if !chat.is_empty() {
                self.content(f, chat, accent);
            }
        }
        if let Some((start, label)) = &self.pending
            && self.pasting.is_none()
            && (!label.is_empty()
                || (self.resuming.is_none()
                    && (self.menu.is_some() || !self.head["since"].is_number())))
        {
            let time = start.elapsed();
            let (icon, label) = if label.is_empty() {
                (crate::details::spinner(time.as_millis()), "Working")
            } else {
                (crate::sessions::resume_frame(*start), label.as_str())
            };
            let msg = format!(" {icon} {label} · {}s ", time.as_secs());
            let width = (msg.width() as u16).min(rect.width);
            f.render_widget(
                msg.fg(accent).bold(),
                Rect::new(rect.right() - width, rect.bottom() - 1, width, 1),
            );
        }
        if let Some(dialog) = &mut self.interrupt {
            let area = dialog.draw(f, accent);
            self.placements.retain(|p| !area.intersects(p.area));
        }
        if self.transcript.tmux {
            crate::scrollback::align_emoji(f.buffer_mut());
        }
    }

    fn content(&mut self, f: &mut Frame, r: Rect, accent: Color) {
        let has_sidebar = r != f.area();
        let r = r.inner(Margin::new(2, 0));
        self.page = r.height.saturating_sub(6) as usize;
        let h = |k: &str| string(&self.head[k]);
        let busy = h("status") == "Working";
        let location = [h("host"), h("cwd"), h("git")]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join(" · ");
        let multi = r.height >= 10;
        let footer = if multi { 2 } else { 1 };
        let end = r.bottom() - footer;
        let sr = Rect::new(r.x, end, r.width, 1);
        self.status_line(f, sr, accent);
        if multi {
            let running = self.head["running"].as_u64().unwrap_or(0);
            let waiting = self.head["waiting"].as_u64().unwrap_or(0);
            let (extra, home_counts) = if self.head["pending"].as_u64().unwrap_or(0) > 0 {
                ("Ctrl+Y answer · Esc stop".to_string(), false)
            } else if busy && self.head["steer"] == true {
                ("Enter steer · Ctrl+S queue · Esc stop".into(), false)
            } else if busy {
                ("Enter queue · Esc stop".into(), false)
            } else if self.head["session"] == true {
                ("F2 sessions · F3 details · F1 read".into(), false)
            } else {
                (format!("{running} running · {waiting} waiting"), true)
            };
            let right = if extra.is_empty() {
                0
            } else {
                let available = usize::from(sr.width).saturating_sub(location.width() + 4);
                extra.width().min(available.max(usize::from(sr.width / 2))) as u16
            };
            let left = sr.width.saturating_sub(right);
            let mut loc = Line::from("  ");
            let mut first = true;
            for (part, color) in [
                (h("host"), palette::SAPPHIRE),
                (h("cwd"), palette::MINT),
                (h("git"), palette::AQUA),
            ] {
                if !part.is_empty() {
                    if !first {
                        loc.push_span(" · ".dark_gray());
                    }
                    first = false;
                    loc.push_span(part.fg(color));
                }
            }
            f.render_widget(
                loc,
                Rect {
                    y: end + 1,
                    width: left.saturating_sub(1),
                    ..sr
                },
            );
            if right > 0 {
                let clipped = sessions::clip(extra.clone(), right, false);
                let right_line = if home_counts && clipped == extra {
                    Line::from(vec![
                        format!("{running} running").fg(if running > 0 {
                            palette::MINT
                        } else {
                            Color::Gray
                        }),
                        " · ".dark_gray(),
                        format!("{waiting} waiting").fg(if waiting > 0 {
                            palette::PEACH
                        } else {
                            Color::Gray
                        }),
                    ])
                } else {
                    palette::hint_line(&clipped)
                };
                f.render_widget(
                    right_line.right_aligned(),
                    Rect {
                        x: sr.x + left,
                        y: end + 1,
                        width: right,
                        ..sr
                    },
                );
            }
        }
        let paste_view = self.pasting.map(|_| {
            let mut view = self.draft.edit.clone();
            view.insert(" ");
            view.pos -= 1;
            view
        });
        let edit = paste_view.as_ref().unwrap_or(&self.draft.edit);
        let input_height = if self.reading {
            1
        } else {
            (edit.layout((r.width - 3) as usize, false).0.len() as u16).clamp(1, r.height / 3)
        };
        let input = Rect::new(r.x, end - input_height - 1, r.width, input_height);
        line(
            f,
            r,
            input.y - 1,
            Line::from("─".repeat(r.width.into())).dark_gray(),
        );
        line(
            f,
            r,
            end - 1,
            Line::from("─".repeat(r.width.into())).dark_gray(),
        );
        if !self.reading {
            if edit.text.is_empty() {
                let shortcut = |key: &'static str| key.fg(palette::AQUA).bold();
                line(
                    f,
                    r,
                    input.y,
                    Line::from(vec![
                        "  Ask anything, ".gray(),
                        shortcut("@"),
                        " file, ".gray(),
                        shortcut("$"),
                        " skill, ".gray(),
                        shortcut("!"),
                        " shell or ".gray(),
                        shortcut("/"),
                        " commands".gray(),
                    ]),
                );
            }
            let cursor = editor(
                f,
                input,
                edit,
                false,
                "› ",
                accent,
                self.panels.focus.is_none() && self.pasting.is_none() && self.interrupt.is_none(),
            );
            if let Some(start) = self.pasting {
                f.render_widget(
                    crate::attachments::marker(sessions::resume_frame(start).into()),
                    Rect::new(cursor.x, cursor.y, 1, 1),
                );
            }
        }
        let mut bottom = input.y - 1;
        if !self.reading {
            bottom = crate::previews::draw(f, r, bottom, &self.draft.edit, &mut self.placements);
        }
        if bottom > 1
            && let Some(activity) = self.activity(r.width, accent)
        {
            bottom -= 1;
            line(f, r, bottom, activity);
        }
        if !self.notice.is_empty() && bottom > 0 {
            bottom -= 1;
            line(f, r, bottom, Line::from(self.notice.as_str()).yellow());
        }
        let choices = self.suggestions();
        let count = choices.len().min(7).min(bottom.saturating_sub(1) as usize);
        let sel = self.selected.unwrap_or(0);
        let offset = (sel + 1).saturating_sub(count);
        bottom -= count as u16;
        let showing = !choices.is_empty();
        let choices = choices
            .into_iter()
            .skip(offset)
            .take(count)
            .cloned()
            .collect::<Vec<_>>();
        if showing {
            self.page = count;
            if self.panels.focus.is_none() {
                let hint = if r.width >= 34 {
                    " Ctrl+L complete · ↑/↓ select "
                } else {
                    " Ctrl+L complete "
                };
                f.render_widget(
                    palette::hint_line(hint),
                    Rect::new(r.x + 2, input.y - 1, r.width - 4, 1),
                );
            }
        }
        for (i, (name, descr, source)) in choices.iter().enumerate().map(|(j, v)| (j + offset, v)) {
            let row = Rect::new(r.x, bottom + (i - offset) as u16, r.width, 1);
            let label = if name.starts_with('$') {
                name.clone()
            } else {
                format!("/{name}")
            };
            choice(
                &self.icons,
                f,
                row,
                (&label, descr),
                label.starts_with('/').then_some(source.as_str()),
                i == sel,
                accent,
            );
            self.hit.push((row, i));
        }
        if self.draft.scroll.is_none() {
            for row in self.sending.iter_mut().rev() {
                let lines = row.lines(r.width.into(), false);
                let size = lines.len().saturating_sub(1).min(bottom as usize);
                bottom -= size as u16;
                for (i, l) in lines.iter().take(size).enumerate() {
                    line(f, r, bottom + i as u16, l.clone());
                }
                if bottom == 0 {
                    break;
                }
            }
        }
        if self.head["session"] == true {
            let fixed = usize::from(bottom > 6);
            let height = (bottom as usize).saturating_sub(fixed);
            if !showing {
                self.page = height;
            }
            let (len, start) = loop {
                let len = self.transcript.layout(
                    &mut self.rows,
                    self.head["cwd"].as_str().unwrap_or_default(),
                    r.width.into(),
                    self.expanded,
                    busy || self.head["status"] == "Waiting",
                    &mut self.draft.scroll,
                );
                self.max_scroll = len.saturating_sub(height);
                if height > 0
                    && let Some(row) = self.reveal_command.take()
                    && self.draft.scroll.is_none()
                    && row + 1 == self.rows.len()
                {
                    let prior = height >= 5 && row > 0 && self.rows[row - 1].kind == "completion";
                    let first = row - usize::from(prior);
                    self.draft.scroll = self
                        .transcript
                        .row_start(first)
                        .filter(|&i| i < self.max_scroll);
                }
                let limit = if self.reading {
                    len.saturating_sub(1)
                } else {
                    self.max_scroll
                };
                let start = self.draft.scroll.unwrap_or(self.max_scroll).min(limit);
                if !self.restore_diagrams(start, height) {
                    break (len, start);
                }
            };
            if fixed > 0 {
                let title = string(&self.head["title"]);
                line(
                    f,
                    r,
                    0,
                    Line::from(vec![
                        "PUA  ".fg(accent).bold(),
                        title.bold(),
                        if self.fetching_history {
                            "   ↑ Loading earlier messages…".fg(palette::SUBTEXT0)
                        } else if self.draft.scroll.is_some() {
                            "   ↑ reading · Esc to follow".fg(palette::READING_HINT)
                        } else {
                            "".into()
                        },
                    ]),
                );
            }
            self.trim_diagrams(Some(start..start + height));
            if self.expanded {
                for (row, _) in self.transcript.visible_rows(start, height) {
                    let item = &mut self.rows[row];
                    if let Some(instance) = &item.detail_ref
                        && !item.detail_requested
                    {
                        item.detail_requested = true;
                        self.out.push(serde_json::json!({
                            "action": "toolDetail", "draft": self.head["id"],
                            "row": row, "instance": instance
                        }));
                    }
                }
            }
            for (i, index) in (start..len).take(height).enumerate() {
                self.transcript.paint_line(
                    f,
                    Rect::new(r.x, r.y + (fixed + i) as u16, r.width, 1),
                    &mut self.rows,
                    index,
                );
            }
            let viewport = Rect::new(r.x, r.y + fixed as u16, r.width, height as u16);
            self.draw_history_images(f, viewport, start);
            self.draw_diagrams(f, viewport, start);
            if self.reading {
                self.draft.scroll = Some(start);
                let progress = match self.transcript.block_status() {
                    Some((index, count)) => format!("Block {index}/{count}"),
                    None => format!("{}/{}", (start + 1).min(len), len),
                };
                let keys = if !self.transcript.has_blocks() && !self.transcript.media.is_empty() {
                    [
                        "[/] prompt · Enter actions · c reply · C prompt · i images · m preview · b/f page · q back",
                        "[/] prompt · Enter actions · m preview · b/f page · q back",
                        "[/] · Enter · m preview · b/f · q back",
                        "m preview · q back",
                    ]
                } else if !self.transcript.has_blocks() {
                    [
                        "[/] prompt · Enter actions · c reply · C prompt · i images · b/f page · q back",
                        "b/f page · [/] prompt · Enter actions · q back",
                        "[/] · Enter actions · b/f · q back",
                        "[/] · Enter · q back",
                    ]
                } else if !self.transcript.media.is_empty() {
                    [
                        "[/] prompt · Enter actions · c reply · C prompt · i images · {/} block · y code · m preview · b/f page · q back",
                        "[/] prompt · {/} block · y code · Enter actions · m preview · b/f page · q back",
                        "[/] · {/} · y code · m preview · b/f page · q back",
                        "{/} · y code · m preview · q back",
                    ]
                } else {
                    [
                        "[/] prompt · Enter actions · c reply · C prompt · i images · {/} block · y code · b/f page · q back",
                        "b/f page · [/] prompt · {/} block · y code · Enter actions · q back",
                        "[/] · {/} block · y code · b/f page · q back",
                        "[/] · {/} block · y code · q back",
                    ]
                }
                .into_iter()
                .find(|keys| progress.len() + 2 + keys.width() <= usize::from(r.width))
                .unwrap_or("q back");
                let mut read_bar = vec![progress.fg(accent).bold(), "  ".into()];
                read_bar.extend(palette::hint_spans(keys));
                line(f, r, input.y, Line::from(read_bar));
            }
        } else {
            self.max_scroll = 0;
            let mut y = 0;
            if bottom > 7 {
                let card = Rect::new(r.x, 0, r.width, 5);
                f.render_widget(
                    Block::bordered()
                        .border_type(ratatui::widgets::BorderType::Rounded)
                        .border_style(Style::new().fg(accent)),
                    card,
                );
                let mut agent_line = vec!["Agent       ".gray()];
                let mut first = true;
                for (part, color, bold) in [
                    (h("agent"), accent, true),
                    (h("model"), palette::SAPPHIRE, false),
                    (h("effort"), palette::MINT, false),
                    (h("channel"), palette::AQUA, false),
                ] {
                    if !part.is_empty() {
                        if !first {
                            agent_line.push(" · ".dark_gray());
                        }
                        first = false;
                        let span = part.fg(color);
                        agent_line.push(if bold { span.bold() } else { span });
                    }
                }
                let inner = card.inner(Margin::new(2, 1));
                line(
                    f,
                    inner,
                    0,
                    Line::from(vec![
                        ">_ PUA  ".fg(accent).bold(),
                        env!("CARGO_PKG_VERSION").dark_gray(),
                        "    ".into(),
                        h("host").fg(palette::SAPPHIRE).bold(),
                    ]),
                );
                line(f, inner, 1, Line::from(agent_line));
                let cwd = h("cwd");
                line(
                    f,
                    inner,
                    2,
                    Line::from(vec![
                        "Workspace   ".gray(),
                        if self.head.is_null() {
                            "…".dark_gray()
                        } else if cwd.is_empty() {
                            "Select before sending".gray()
                        } else {
                            cwd.fg(palette::MINT)
                        },
                    ]),
                );
                y = 6;
            }
            if bottom > y {
                let text = if self.head.is_null() {
                    "Connecting to PUA Host…"
                } else if has_sidebar {
                    "Enter select   l options   h back   Tab focus"
                } else if self.binding("alt+a") == Some("agent") {
                    "F2 Agents & Sessions   F3 Details   Alt+A Agent"
                } else {
                    "F2 Agents & Sessions   F3 Details   /agent"
                };
                line(f, r, y, palette::hint_line(text));
            }
        }
    }

    fn overlay(&mut self, f: &mut Frame, accent: Color) {
        let m = self.menu.as_mut().unwrap();
        self.hit.clear();
        self.placements.clear();
        if m.data["pluginCatalog"].is_object() {
            self.max_scroll = 0;
            self.page = crate::plugin_catalog::draw(f, m, accent, &mut self.hit);
            return;
        }
        if m.data["hive"].is_object() {
            self.max_scroll = crate::hive::draw(f, m, accent, &mut self.hit);
            return;
        }
        if let Some(form) = &mut m.form {
            return form.draw(f, string(&m.data["title"]), accent);
        }
        if let Some(start) = m.progress {
            return crate::progress::draw(
                f,
                &m.data,
                start.elapsed(),
                accent,
                &mut m.scroll,
                &mut self.max_scroll,
            );
        }
        let sessions = m.data["sessions"] == true;
        let search = m.data["remoteSearch"] == true;
        let full = m.view.is_some();
        let fullscreen = full || sessions || m.data["fullscreen"] == true;
        let a = f.area();

        let grid_width = a.width.min(132);
        let grid = m.data["grid"]
            .as_array()
            .filter(|items| !items.is_empty())
            .map(|items| {
                let values: Vec<_> = items.iter().map(|s| rich::clean(&string(s))).collect();
                let names: Vec<_> = values.iter().map(String::as_str).collect();
                crate::grid::table(&names, usize::from(grid_width - 4))
            });
        let w = if fullscreen {
            a.width
        } else if grid.is_some() {
            grid_width
        } else {
            a.width.min(96)
        };
        let width = usize::from(w - 4);
        let step = m.data["chatStep"].as_u64();
        let hide_search = step == Some(3) && m.vim && m.edit.text.is_empty();
        if m.detail.0 != width {
            let detail = m.data["detail"].as_str().unwrap_or_default();
            let content = if m.data["detailMarkdown"] == true {
                detail.to_owned()
            } else {
                rich::clean(detail)
            };
            let mut lines = if !m.detail_table.is_empty() {
                let mut table = rich::text_tables(std::slice::from_ref(&m.detail_table), width);
                if !content.is_empty() {
                    table.push(Line::default());
                }
                table
            } else {
                Vec::new()
            };
            if step.is_some() {
                lines = new_chat::context(&m.data["chatContext"], width, accent);
            } else if m.data["detailMarkdown"] == true {
                lines.extend(
                    self.transcript
                        .renderer
                        .clone()
                        .with_preview_key("")
                        .render_text(
                            &content,
                            width,
                            self.head["cwd"].as_str().unwrap_or_default(),
                        ),
                );
            } else {
                lines.extend(
                    content
                        .lines()
                        .flat_map(|s| rich::wrap(Line::from(s.to_owned()), width)),
                );
            }
            if let Some(rows) = m.data["referenceRows"].as_array()
                && !rows.is_empty()
            {
                if !lines.is_empty() {
                    lines.push(Line::default());
                }
                if m.detail.0 == 0 {
                    m.scroll = lines.len();
                }
                lines.extend(rows.iter().flat_map(|row| reference_row(row, width)));
            }
            m.detail = (width, lines);
        }
        let detail = &m.detail.1;
        let actions = m.data["rows"].as_array().map_or(0, Vec::len);
        let rows = m.data["rows"]
            .as_array()
            .map(Vec::as_slice)
            .unwrap_or_default();
        let dividers = rows
            .windows(2)
            .filter(|pair| pair[0]["group"] != pair[1]["group"])
            .count();
        let detail_divider = m.data["detailDivider"] == true && !detail.is_empty();
        let separators = dividers + usize::from(detail_divider);
        let height = if fullscreen {
            usize::from(a.height)
        } else if search {
            24
        } else if let Some(lines) = &grid {
            (lines.len() + actions + detail.len() + separators + 6).min(32)
        } else {
            (actions.min(19) + detail.len() + separators + 5 - usize::from(hide_search)).max(7)
        };
        let h = height.min(usize::from(a.height)) as u16;
        let rect = Rect::new((a.width - w) / 2, (a.height - h) / 2, w, h);

        let title = string(&m.data["title"]);
        let border = if self.transcript.renderer.plugins().base_theme() == "night" {
            accent
        } else {
            palette::SAPPHIRE
        };
        let block = if let Some(step) = step {
            new_chat::frame(&title, step, w, accent)
        } else {
            Block::bordered()
                .border_type(ratatui::widgets::BorderType::Rounded)
                .title(Span::styled(
                    format!(" {title} "),
                    Style::new().fg(accent).bold(),
                ))
                .border_style(Style::new().fg(border))
        };
        f.render_widget(block, rect);
        let r = rect.inner(Margin::new(2, 1));
        self.page = (r.height - 1) as usize;
        let available = usize::from(r.height - 2 + u16::from(hide_search));
        let reserved = actions.min(4).min(available / 2);
        let detail_divider = detail_divider && available > reserved + 1;
        let text_rows = available - reserved - usize::from(detail_divider);
        let mut info = detail.len().min(text_rows) as u16;
        self.max_scroll = detail.len() - usize::from(info);
        m.detail_page = if self.max_scroll > 0 {
            usize::from(info)
        } else {
            0
        };
        let review = m.data["review"]
            .as_str()
            .map(|mode| crate::review::hint(mode, r.width));
        if let Some(image) = &mut m.picture {
            if let Some(hint) = review {
                image.canvas(f, r, &mut self.placements, self.visual.cell);
                return line(f, r, r.height - 1, palette::hint_line(hint));
            }
            return image.draw(
                f,
                r,
                m.data["gallery"] == true,
                &mut self.placements,
                self.visual.cell,
            );
        }
        let tip = if let Some(hint) = review {
            hint
        } else if search {
            if !m.edit.text.is_empty() {
                "Esc clear   ↑↓ or Tab move   Enter open"
            } else if m.vim {
                "/ search   j/k or Tab move   Enter open   Esc back"
            } else {
                "Esc back   ↑↓ or Tab move   Enter open"
            }
        } else if m.detail_page > 0 {
            "PgUp/PgDn text   Enter select   Esc back"
        } else if m.vim
            && let Some(hint) = m.data["hint"].as_str()
        {
            hint
        } else if m.vim && full {
            "j/k scroll   h back"
        } else if m.vim && m.data["sessionOptions"] == true {
            "j/k move   Enter resume   l options   h back   / filter"
        } else if m.vim && !m.matches.is_empty() {
            "j/k or Tab move   l open   h back   / filter"
        } else if sessions {
            if m.data["loading"] == true {
                "Loading sessions…   Esc back"
            } else if m.matches.is_empty() {
                m.data["error"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .unwrap_or("No matching sessions   Esc back")
            } else {
                "Ctrl+N/P select   Enter open   Ctrl+O window or split   Esc back"
            }
        } else if full {
            "↑↓ scroll   PgUp/PgDn   Esc back"
        } else if m.data["complete"] == true {
            "Tab complete   Enter accept   Esc back"
        } else {
            "Enter select   Esc back"
        };
        let mut hint = Line::default();
        if m.data["loading"] == true {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default();
            hint.push_span(format!("{} ", crate::details::spinner(now.as_millis())).fg(accent));
        }
        hint.spans.extend(palette::hint_spans(&rich::clean(tip)));
        line(f, r, r.height - 1, hint);
        if let Some(view) = &mut m.view {
            let lines = view.view(
                &self.transcript.renderer,
                r.width as usize,
                self.head["cwd"].as_str().unwrap_or_default(),
            );
            self.max_scroll = lines.len().saturating_sub((r.height - 1).into());
            m.scroll = m.scroll.min(self.max_scroll);
            for (i, l) in lines
                .iter()
                .skip(m.scroll)
                .take((r.height - 1).into())
                .enumerate()
            {
                line(f, r, i as u16, l.clone());
            }
            if !m.vim {
                f.set_cursor_position((r.x, r.bottom() - 1));
            }
            return;
        }
        m.scroll = m.scroll.min(self.max_scroll);
        for (i, text) in detail.iter().skip(m.scroll).take(info.into()).enumerate() {
            line(f, r, i as u16, text.clone());
        }
        let rule = if step.is_some() {
            palette::TABLE_RULE
        } else {
            Color::DarkGray
        };
        if detail_divider {
            line(
                f,
                r,
                info,
                Line::from("─".repeat(r.width as usize)).fg(rule),
            );
            info += 1;
        }
        if let Some(lines) = grid {
            let room = (r.height - info - 2).saturating_sub((actions + dividers) as u16);
            if room > 1 {
                let limit = usize::from(room - 1);
                let more = lines.len() > limit;
                for l in lines.into_iter().take(limit - usize::from(more)) {
                    line(f, r, info, l);
                    info += 1;
                }
                if more {
                    line(
                        f,
                        r,
                        info,
                        Line::from(format!(
                            "… {} total",
                            m.data["grid"].as_array().unwrap().len()
                        ))
                        .dark_gray(),
                    );
                    info += 1;
                }
                line(
                    f,
                    r,
                    info,
                    Line::from("─".repeat(r.width as usize)).fg(accent),
                );
                info += 1;
            }
        }
        let input = m.data["input"] == true;
        let height = if input { r.height - info - 1 } else { 1 };
        if m.vim
            && m.edit.text.is_empty()
            && let Some(label) = m.data["placeholder"].as_str()
        {
            line(
                f,
                r,
                info,
                Line::from(vec![
                    "  ".fg(accent),
                    label.to_owned().fg(palette::OVERLAY1),
                ]),
            );
        } else if !hide_search {
            editor(
                f,
                Rect::new(r.x, r.y + info, r.width, height),
                &m.edit,
                m.data["secret"] == true,
                if input { "› " } else { " " },
                accent,
                !m.vim,
            );
        }
        if !input {
            let first = info + u16::from(!hide_search);
            let count = (r.height - first - 1) as usize;
            self.page = count;
            if search && m.data["loading"] == true && rows.is_empty() && count > 0 {
                return line(f, r, info + 1, Line::from("  Searching…").gray());
            }
            if sessions {
                self.page = count.saturating_sub(1);
                let area = Rect::new(r.x, r.y + info + 1, r.width, count as u16);
                sessions::draw(
                    f,
                    area,
                    m.matches.iter().map(|&i| &m.data["rows"][i]),
                    Some(m.select),
                    (&self.icons, self.resuming.as_ref()),
                    accent,
                    &mut self.hit,
                );
                return;
            }
            let divider = |i: usize| {
                count >= 3 && rows[m.matches[i - 1]]["group"] != rows[m.matches[i]]["group"]
            };
            let mut offset = m.select;
            let mut used = 1;
            while offset > 0 {
                used += 1 + usize::from(divider(offset));
                if used > count {
                    break;
                }
                offset -= 1;
            }
            let mut y = r.y + first;
            for (i, &index) in m.matches.iter().enumerate().skip(offset) {
                let split = i > offset && divider(i);
                if y + u16::from(split) >= r.bottom() - 1 {
                    break;
                }
                if split {
                    f.render_widget(
                        "─".repeat(r.width as usize).fg(rule),
                        Rect::new(r.x, y, r.width, 1),
                    );
                    y += 1;
                }
                let entry = &rows[index];
                let row = Rect::new(r.x, y, r.width, 1);
                y += 1;
                if step.is_some() {
                    new_chat::row(f, row, entry, i == m.select, accent);
                } else {
                    choice(
                        &self.icons,
                        f,
                        row,
                        (&string(&entry["label"]), &string(&entry["detail"])),
                        None,
                        i == m.select,
                        accent,
                    );
                }
                self.hit.push((row, i));
            }
        }
    }
}
