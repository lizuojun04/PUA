mod details;
mod editor;
mod form;
mod form_draw;
mod panel_rows;
mod panels;
mod progress;
mod reading;
mod render;
mod rich;
mod scrollback;
mod sessions;
mod state;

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
fn in_tmux() -> bool {
    env::var_os("TMUX_PANE").is_some()
}
fn restore() {
    let _ = execute!(stdout(), DisableMouseCapture, DisableBracketedPaste, Show);
    if in_tmux() {
        let _ = execute!(stdout(), crossterm::style::Print(scrollback::ERASE));
    } else {
        let _ = execute!(stdout(), LeaveAlternateScreen);
    }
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
    if in_tmux() {
        execute!(stdout(), crossterm::style::Print(scrollback::ERASE))?;
    } else {
        execute!(stdout(), EnterAlternateScreen)?;
    }
    execute!(stdout(), EnableBracketedPaste)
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
    // The launcher reserves descriptor 3 for a private, bidirectional socket.
    let mut socket = unsafe { UnixStream::from_raw_fd(3) };
    let tty = stdin();
    let mut pending = Vec::new();
    let mut chunk = [0; 65536];
    let panic = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        restore();
        panic(info);
    }));
    let _screen = Screen;
    start()?;
    let output = scrollback::ScreenOutput(BufWriter::with_capacity(65536, stdout()), in_tmux());
    let mut terminal = Terminal::new(CrosstermBackend::new(output))?;
    let mut state = State::default();
    state.transcript.tmux = in_tmux();
    let mut copy_hook = reading::CopyHook::new();
    let mut dirty = true;
    let mut last_draw = Instant::now();
    let mut mouse = false;
    let mut overlay = false;
    loop {
        if let Some((id, text)) = state.edit.take() {
            if let Some(hook) = &mut copy_hook {
                hook.enable(false);
            }
            restore();
            let result = edit(&text);
            start()?;
            mouse = false;
            terminal.clear()?;
            match result {
                Ok(text) if id == 0 => state.draft.edit = editor::Edit::new(rich::clean(&text)),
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
            break;
        }
        // Dispatch an answer before redrawing the page it is about to replace.
        for msg in state.out.drain(..) {
            writeln!(socket, "{msg}")?;
        }
        let animating = state.resuming.is_some()
            || state.pending.is_some()
            || state.menu.as_ref().is_some_and(|m| {
                m.data["loading"] == true
                    || (m.progress.is_some() && m.data["progress"]["done"] != true)
            })
            || (state.head["since"].is_number() && state.menu.is_none());
        if dirty || (animating && last_draw.elapsed() >= FRAME) {
            last_draw = Instant::now();
            if mouse != (state.head["mouse"] != false) {
                mouse = !mouse;
                if mouse {
                    // Report clicks and wheels only. All-motion mode floods an SSH PTY.
                    execute!(stdout(), crossterm::style::Print("\x1b[?1000h\x1b[?1006h"))?;
                } else {
                    execute!(stdout(), DisableMouseCapture)?;
                }
            }
            if overlay != state.menu.is_some() {
                overlay = state.menu.is_some();
                // Queue the erase and the replacement together. This also
                // drops stale wide-cell tails without polluting tmux history.
                terminal
                    .backend_mut()
                    .write_all(scrollback::ERASE.as_bytes())?;
                terminal.swap_buffers();
            }
            let frame = terminal.draw(|f| state.draw(f))?;
            state.transcript.flush(frame.buffer)?;
            if let Some(hook) = &mut copy_hook {
                hook.enable(!overlay && state.head["session"] == true && !state.reading);
            }
            dirty = false;
        }

        // Both the PTY and host can wake the renderer. Check crossterm's
        // internal queue first, including resize signals and buffered paste.
        let mut fds = [
            PollFd::new(&tty, PollFlags::IN),
            PollFd::new(&socket, PollFlags::IN),
        ];
        let wait = if event::poll(Duration::ZERO)? {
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
        if !fds[1].revents().is_empty() {
            let n = socket.read(&mut chunk)?;
            if n == 0 {
                break;
            }
            for part in chunk[..n].split_inclusive(|&b| b == b'\n') {
                pending.extend_from_slice(part);
                if part.ends_with(b"\n") {
                    state.receive(serde_json::from_slice(&pending)?)?;
                    pending.clear();
                    dirty = true;
                }
            }
        }
        let start = Instant::now();
        while event::poll(Duration::ZERO)? {
            let event = event::read()?;
            if !matches!(event,event::Event::Mouse(m) if m.kind==event::MouseEventKind::Moved) {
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
