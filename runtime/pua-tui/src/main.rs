mod attachments;
mod clipboard;
mod details;
mod editor;
mod form;
mod form_draw;
mod graphics;
mod grid;
mod history;
mod hive;
mod image_input;
mod interrupt;
mod palette;
mod panel_rows;
mod panels;
mod previews;
mod progress;
mod reading;
mod render;
mod review;
mod rich;
mod scrollback;
mod sessions;
mod state;
mod title;
mod viewer;
mod visual;

use base64::{Engine, engine::general_purpose::STANDARD};
use crossterm::{
    cursor::Show,
    event::{self, DisableBracketedPaste, DisableMouseCapture, EnableBracketedPaste},
    execute,
    terminal::{EnterAlternateScreen, LeaveAlternateScreen, disable_raw_mode, enable_raw_mode},
};
use ratatui::prelude::*;
use rustix::event::{PollFd, PollFlags, poll};
use serde_json::json;
use state::State;
use std::{
    env, fs,
    io::{self, BufWriter, Read, Write, stdin, stdout},
    os::unix::{fs::OpenOptionsExt, io::FromRawFd, net::UnixStream},
    process::Command,
    time::{Duration, Instant},
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
fn restore() {
    let _ = execute!(
        stdout(),
        DisableMouseCapture,
        DisableBracketedPaste,
        event::DisableFocusChange,
        Show,
        LeaveAlternateScreen
    );
    let _ = disable_raw_mode();
}
struct Screen;
impl Drop for Screen {
    fn drop(&mut self) {
        restore();
    }
}
fn start() -> io::Result<()> {
    enable_raw_mode()?;
    execute!(
        stdout(),
        EnterAlternateScreen,
        EnableBracketedPaste,
        event::EnableFocusChange
    )
}
fn edit(text: &str) -> io::Result<String> {
    let file = env::temp_dir().join(format!(
        "pua-{}-{}.md",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let mut stream = fs::OpenOptions::new()
        .write(true)
        .mode(0o600)
        .create_new(true)
        .open(&file)?;
    let result = (|| {
        stream.write_all(text.as_bytes())?;
        let editor = env::var("VISUAL")
            .or_else(|_| env::var("EDITOR"))
            .unwrap_or_else(|_| "vi".into());
        let status = Command::new("sh")
            .args(["-c", &format!("exec {editor} \"$1\""), "pua-editor"])
            .arg(&file)
            .status()?;
        if !status.success() {
            return Err(io::Error::other("Editor cancelled"));
        }
        fs::read_to_string(&file)
    })();
    let _ = fs::remove_file(file);
    result
}
const FRAME: Duration = Duration::from_millis(50);

fn main() -> Result<()> {
    if env::args().nth(1).as_deref() == Some("--licenses") {
        print!(
            "latex-rust\n{}\nSTIX Two Math\n{}\nnvim-web-devicons\n{}",
            include_str!("../licenses/latex-rust-MIT.txt"),
            include_str!("../licenses/STIX-Two-Math.txt"),
            include_str!("../../../app/assets/licenses/nvim-web-devicons.txt")
        );
        return Ok(());
    }
    if env::args().nth(1).as_deref() == Some("--fit-image") {
        return image_input::run();
    }
    let mut socket = unsafe { UnixStream::from_raw_fd(3) };
    let tty = stdin();
    let mut pending = Vec::new();
    let mut chunk = [0; 65536];
    let panic = std::panic::take_hook();
    let ui_thread = std::thread::current().id();
    std::panic::set_hook(Box::new(move |info| {
        if std::thread::current().id() == ui_thread {
            restore();
            panic(info);
        }
    }));
    let _screen = Screen;
    start()?;
    let output = BufWriter::with_capacity(65536, stdout());
    let mut terminal = Terminal::new(CrosstermBackend::new(output))?;
    let mut state = State::default();
    state.transcript.tmux = env::var_os("TMUX_PANE").is_some();
    state.visual.mode = graphics::Mode::detect();
    let kitty = state.visual.mode != graphics::Mode::Blocks;
    state
        .out
        .push(json!({"action":"notificationView","view":{"focused":true,"terminal":kitty}}));
    let mut graphics = graphics::Graphics::default();
    let mut title = title::Title::default();
    let mut dirty = true;
    let mut last_draw = Instant::now();
    let no_color = env::var_os("NO_COLOR").is_some_and(|v| !v.is_empty());
    let mut mouse = false;
    let mut overlay = false;
    let mut transfer: Option<clipboard::Transfer> = None;
    loop {
        if let Some((id, text)) = state.edit.take() {
            graphics.clear(terminal.backend_mut())?;
            restore();
            let result = edit(&text);
            start()?;
            mouse = false;
            terminal.clear()?;
            match result {
                Ok(text) if id == 0 => state.replace_external(rich::clean(&text)),
                Ok(text) => state.out.push(json!({"id":id,"text":text})),
                Err(e) => {
                    state.notice = e.to_string();
                    if id != 0 {
                        state.out.push(json!({"id":id,"cancel":true}));
                    }
                }
            }
            dirty = true;
        }
        if state.quit {
            graphics.clear(terminal.backend_mut())?;
            break;
        }
        title.tick(terminal.backend_mut())?;
        dirty |= state.finish_diagram();
        let animating = state.pasting.is_some()
            || state.resuming.is_some()
            || state.animating_recent()
            || state.pending.is_some()
            || state.menu.as_ref().is_some_and(|m| {
                m.data["loading"] == true
                    || hive::working(&m.data["hive"])
                    || (m.progress.is_some() && m.data["progress"]["done"] != true)
            })
            || (state.head["since"].is_number() && state.menu.is_none());
        if dirty || (animating && last_draw.elapsed() >= FRAME) {
            last_draw = Instant::now();
            if mouse != (state.head["mouse"] != false) {
                mouse = !mouse;
                if mouse {
                    execute!(stdout(), crossterm::style::Print("\x1b[?1000h\x1b[?1006h"))?;
                } else {
                    execute!(stdout(), DisableMouseCapture)?;
                }
            }
            let covering = state.menu.is_some() || state.visual.preview.is_some();
            if overlay != covering {
                overlay = covering;
                // ED 2 discards hidden textures on Kitty. Let ratatui diff the
                // overlay against the existing text instead of clearing the screen.
                graphics.hide(terminal.backend_mut())?;
            }
            let image_colors = no_color
                && state.menu.as_ref().map_or_else(
                    || {
                        !state.draft.edit.images.is_empty()
                            || !state.history.is_empty()
                            || state.diagram_image()
                    },
                    |m| m.picture.is_some(),
                );
            if image_colors {
                crossterm::style::force_color_output(true);
            }
            let viewport = terminal.draw(|f| state.draw(f))?.area;
            if image_colors {
                crossterm::style::force_color_output(false);
            }
            graphics.sync(terminal.backend_mut(), viewport, &state.placements)?;
            dirty = false;
        }

        state.sync_playback();
        for msg in state.out.drain(..) {
            writeln!(socket, "{msg}")?;
        }
        let keys = state.pasting.is_none() && transfer.is_none();
        let mut fds = [
            PollFd::new(
                &tty,
                if keys || transfer.is_some() {
                    PollFlags::IN
                } else {
                    PollFlags::empty()
                },
            ),
            PollFd::new(&socket, PollFlags::IN),
        ];
        let wait = if keys && event::poll(Duration::ZERO)? {
            0
        } else if animating {
            FRAME.saturating_sub(last_draw.elapsed()).as_millis() as i32 + 1
        } else {
            100
        };
        match poll(&mut fds, wait) {
            Ok(_) | Err(rustix::io::Errno::INTR) => {}
            Err(e) => return Err(e.into()),
        }
        let socket_ready = !fds[1].revents().is_empty();
        if let Some(reader) = &mut transfer
            && let Some(reply) = reader.advance(&tty, !fds[0].revents().is_empty())
        {
            writeln!(socket, "{reply}")?;
            transfer = None;
        }
        if socket_ready {
            let n = socket.read(&mut chunk)?;
            if n == 0 {
                graphics.clear(terminal.backend_mut())?;
                break;
            }
            for part in chunk[..n].split_inclusive(|&b| b == b'\n') {
                pending.extend_from_slice(part);
                if part.ends_with(b"\n") {
                    let message: serde_json::Value = serde_json::from_slice(&pending)?;
                    if message["menu"]["clipboard"] == true {
                        let id = &message["menu"]["id"];
                        match clipboard::Transfer::start(id.clone(), &message["menu"]["write"]) {
                            Ok(reader) => transfer = Some(reader),
                            Err(error) => writeln!(socket, "{}", json!({"id":id,"error":error}))?,
                        }
                        pending.clear();
                        continue;
                    }
                    if let Some(data) = message.get("terminalTitle") {
                        title.set(terminal.backend_mut(), data, state.transcript.tmux)?;
                        pending.clear();
                        continue;
                    }
                    if let Some(bytes) = message["terminalNotification"].as_str() {
                        terminal.backend_mut().write_all(bytes.as_bytes())?;
                        Write::flush(terminal.backend_mut())?;
                        pending.clear();
                        continue;
                    }
                    if let Some(text) = message["terminalCopy"].as_str() {
                        let data = STANDARD.encode(text);
                        execute!(
                            stdout(),
                            crossterm::style::Print(format!("\x1b]52;c;{data}\x07"))
                        )?;
                    }
                    state.receive(message)?;
                    pending.clear();
                    dirty = true;
                }
            }
        }
        let start = Instant::now();
        while state.pasting.is_none() && transfer.is_none() && event::poll(Duration::ZERO)? {
            let event = event::read()?;
            if matches!(event, event::Event::FocusGained | event::Event::FocusLost) {
                let focused = matches!(event, event::Event::FocusGained);
                state
                    .out
                    .push(json!({"action":"notificationView","view":{"focused":focused}}));
            } else if !matches!(event,event::Event::Mouse(m) if m.kind==event::MouseEventKind::Moved)
            {
                state.event(event);
                dirty = true;
            }
            if !state.out.is_empty()
                || state.edit.is_some()
                || start.elapsed() >= Duration::from_millis(3)
            {
                break;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod interaction_tests;
