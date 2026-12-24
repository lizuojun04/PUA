use crate::graphics::Mode;
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::io::{Stdin, Write};
use std::time::{Duration, Instant};

const LIMIT: usize = 8 * 1024 * 1024;

// https://sw.kovidgoyal.net/kitty/clipboard/#reading-data-from-the-system-clipboard
fn request(mode: Mode) -> Result<String, &'static str> {
    let mime = STANDARD.encode("image/png image/jpeg image/webp image/gif text/plain");
    let query = format!("\x1b]5522;type=read;{mime}\x1b\\");
    match mode {
        Mode::Kitty => Ok(query),
        Mode::Tmux => Ok(format!(
            "\x1bPtmux;{}\x1b\\",
            query.replace('\x1b', "\x1b\x1b")
        )),
        Mode::Blocks => {
            Err("Remote paste requires Kitty and tmux passthrough. Use /images to select a file.")
        }
    }
}

#[derive(Default)]
struct Response {
    pending: Vec<u8>,
    typed: Vec<u8>,
    mime: Vec<u8>,
    data: Vec<u8>,
    error: Option<&'static str>,
}

impl Response {
    fn push(&mut self, bytes: &[u8]) -> Result<bool, &'static str> {
        self.pending.extend_from_slice(bytes);
        while let Some(end) = self.pending.windows(2).position(|pair| pair == b"\x1b\\") {
            let packet = self.pending.drain(..end + 2).collect::<Vec<_>>();
            let packet = &packet[..end];
            let prefix = b"\x1b]5522;type=read:status=";
            if let Some(pos) = packet.windows(prefix.len()).position(|x| x == prefix) {
                self.typed.extend_from_slice(&packet[..pos]);
                let value = &packet[pos + prefix.len()..];
                match value {
                    b"OK" => {}
                    b"DONE" => {
                        self.typed.append(&mut self.pending);
                        return self.error.map_or(Ok(true), Err);
                    }
                    b"EPERM" => return Err("Kitty denied clipboard access."),
                    _ if value.starts_with(b"DATA:mime=") => {
                        if self.error.is_none() {
                            self.error = self.chunk(&value[10..]).err();
                        }
                    }
                    _ => return Err("Kitty could not read the clipboard."),
                }
            }
        }
        if self.pending.len() > LIMIT {
            return Err("Invalid clipboard response");
        }
        Ok(false)
    }
    fn chunk(&mut self, value: &[u8]) -> Result<(), &'static str> {
        let mut fields = value.splitn(2, |&c| c == b';');
        let mime = STANDARD
            .decode(fields.next().unwrap())
            .map_err(|_| "Invalid clipboard MIME type")?;
        if !self.mime.is_empty() && self.mime != mime {
            return Ok(());
        }
        self.mime = mime;
        let encoded = fields.next().ok_or("Missing clipboard data")?;
        STANDARD
            .decode_vec(encoded, &mut self.data)
            .map_err(|_| "Invalid clipboard data")?;
        if self.data.len() > LIMIT {
            return Err("Clipboard exceeds 8 MiB");
        }
        Ok(())
    }
    fn result(&self) -> Result<Value, &'static str> {
        if self.data.is_empty() {
            return Err("No image or text on the clipboard.");
        }
        let extension = match self.mime.as_slice() {
            b"image/png" => "png",
            b"image/jpeg" => "jpg",
            b"image/webp" => "webp",
            b"image/gif" => "gif",
            b"text/plain" => return Ok(json!({"text":String::from_utf8_lossy(&self.data)})),
            _ => return Err("Unsupported clipboard format"),
        };
        Ok(json!({"base64":STANDARD.encode(&self.data),"extension":extension}))
    }
}

pub struct Transfer {
    id: Value,
    response: Response,
    last_read: Instant,
}

impl Transfer {
    pub fn start(id: Value) -> Result<Self, &'static str> {
        let query = request(Mode::detect())?;
        let mut stdout = std::io::stdout().lock();
        stdout
            .write_all(query.as_bytes())
            .and_then(|_| stdout.flush())
            .map_err(|_| "Could not request the clipboard")?;
        Ok(Self {
            id,
            response: Response::default(),
            last_read: Instant::now(),
        })
    }

    pub fn advance(&mut self, tty: &Stdin, readable: bool) -> Option<Value> {
        let mut buf = [0; 8192];
        let result = if readable {
            self.last_read = Instant::now();
            match rustix::io::read(tty, &mut buf) {
                Err(rustix::io::Errno::INTR) => return None,
                Err(_) => Err("Clipboard connection closed"),
                Ok(n) if n == 0 || buf[..n] == [3] => Err("Paste cancelled"),
                Ok(n) => match self.response.push(&buf[..n]) {
                    Ok(false) => return None,
                    Ok(true) => self.response.result(),
                    Err(e) => Err(e),
                },
            }
        } else if self.last_read.elapsed() >= Duration::from_secs(30) {
            Err("Kitty clipboard timed out.")
        } else {
            return None;
        };
        let mut reply = result.unwrap_or_else(|error| json!({"error":error}));
        if let Ok(typed) = std::str::from_utf8(&self.response.typed)
            && !typed.is_empty()
            && !typed.contains(char::is_control)
        {
            reply["typed"] = typed.into();
        }
        reply["id"] = self.id.take();
        Some(reply)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn clipboard_reads_padded_packets_across_terminal_reads() {
        let stream = b"\x1b]5522;type=read:status=OK\x1b\\\x1b]5522;type=read:status=DATA:mime=aW1hZ2UvcG5n;YQ==\x1b\\\x1b]5522;type=read:status=DATA:mime=aW1hZ2UvcG5n;YmM=\x1b\\\x1b]5522;type=read:status=DONE\x1b\\";
        for size in [1, 7, 64, stream.len()] {
            let mut reply = Response::default();
            let mut done = false;
            for chunk in stream.chunks(size) {
                assert!(!done);
                done = reply.push(chunk).unwrap();
            }
            assert!(done);
            assert_eq!(
                reply.result().unwrap(),
                json!({"base64":"YWJj","extension":"png"})
            );
        }
    }

    #[test]
    fn typing_while_waiting_for_authorization_survives_the_reply() {
        let mut response = Response::default();
        assert!(!response.push("前".as_bytes()).unwrap());
        assert!(
            !response
                .push(b"\x1b]5522;type=read:status=OK\x1b\\more")
                .unwrap()
        );
        assert!(
            response
                .push(b"\x1b]5522;type=read:status=DONE\x1b\\text")
                .unwrap()
        );
        assert_eq!(response.typed, "前moretext".as_bytes());
    }

    #[test]
    fn clipboard_handles_text_denial_and_tmux() {
        assert!(request(Mode::Blocks).is_err());
        assert!(
            request(Mode::Tmux)
                .unwrap()
                .starts_with("\x1bPtmux;\x1b\x1b]5522;")
        );
        let mut reply = Response::default();
        assert!(reply.push(b"\x1b]5522;type=read:status=DATA:mime=dGV4dC9wbGFpbg==;eA==\x1b\\\x1b]5522;type=read:status=DONE\x1b\\").unwrap());
        assert_eq!(reply.result().unwrap(), json!({"text":"x"}));
        assert!(
            Response::default()
                .push(b"\x1b]5522;type=read:status=EPERM\x1b\\")
                .unwrap_err()
                .contains("denied")
        );
    }
}
