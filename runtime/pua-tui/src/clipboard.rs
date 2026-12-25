use crate::graphics::Mode;
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::io::{Stdin, Write};
use std::time::{Duration, Instant};

const PROMPT: &str = "application/x-pua-prompt+json";
const LIMIT: usize = 8 * 1024 * 1024;

// https://sw.kovidgoyal.net/kitty/clipboard/#reading-data-from-the-system-clipboard
fn request(mode: Mode) -> Result<String, &'static str> {
    let mime = STANDARD.encode(format!(
        "{PROMPT} image/png image/jpeg image/webp image/gif text/plain"
    ));
    let query = format!("\x1b]5522;type=read;{mime}\x1b\\");
    wrap(mode, query)
}

fn write_formats(mode: Mode, formats: &Value, out: &mut impl Write) -> Result<(), &'static str> {
    let mut packet = |body: &str| {
        let data = wrap(mode, format!("\x1b]5522;type={body}\x1b\\"))?;
        out.write_all(data.as_bytes())
            .map_err(|_| "Clipboard write failed")
    };
    packet("write")?;
    for (mime, data) in formats.as_object().unwrap() {
        let mime = STANDARD.encode(mime);
        for chunk in data.as_str().unwrap().as_bytes().chunks(4096) {
            let payload = std::str::from_utf8(chunk).unwrap();
            packet(&format!("wdata:mime={mime};{payload}"))?;
        }
    }
    packet("wdata")
}

fn wrap(mode: Mode, query: String) -> Result<String, &'static str> {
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
    writing: bool,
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
            let prefix: &[u8] = if self.writing {
                b"\x1b]5522;type=write:status="
            } else {
                b"\x1b]5522;type=read:status="
            };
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
                    _ if self.writing => return Err("Kitty rejected the clipboard write."),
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
            if mime != PROMPT.as_bytes() {
                return Ok(());
            }
            self.data.clear();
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
        if self.writing {
            return Ok(json!({}));
        }
        if self.mime == PROMPT.as_bytes() {
            return Ok(
                json!({"prompt":std::str::from_utf8(&self.data).map_err(|_| "Invalid prompt")?}),
            );
        }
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
    pub fn start(id: Value, formats: &Value) -> Result<Self, &'static str> {
        let mode = Mode::detect();
        let writing = formats.is_object();
        let mut stdout = std::io::BufWriter::new(std::io::stdout().lock());
        if writing {
            write_formats(mode, formats, &mut stdout)?;
        } else {
            stdout
                .write_all(request(mode)?.as_bytes())
                .map_err(|_| "Could not request the clipboard")?;
        }
        stdout
            .flush()
            .map_err(|_| "Could not contact the clipboard")?;
        Ok(Self {
            id,
            response: Response {
                writing,
                ..Default::default()
            },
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
    fn rich_prompt_precedes_plain_text_and_writes_in_tmux_chunks() {
        let mut reply = Response::default();
        let mime = STANDARD.encode(PROMPT);
        let body = STANDARD.encode("前后".repeat(1400));
        reply.chunk(b"dGV4dC9wbGFpbg==;eA==").unwrap();
        let mut bytes = Vec::new();
        write_formats(Mode::Tmux, &json!({(PROMPT): body}), &mut bytes).unwrap();
        let output = String::from_utf8(bytes).unwrap();
        assert!(output.starts_with("\x1bPtmux;\x1b\x1b]5522;type=write"));
        let chunks = output.split("type=wdata:mime=").skip(1).collect::<Vec<_>>();
        assert!(chunks.len() > 1);
        for part in chunks {
            let data = part.split('\x1b').next().unwrap();
            assert!(data.starts_with(&mime));
            reply.chunk(data.as_bytes()).unwrap();
        }
        assert_eq!(
            reply.result().unwrap(),
            json!({"prompt":"前后".repeat(1400)})
        );
        let mut response = Response {
            writing: true,
            ..Response::default()
        };
        assert!(
            response
                .push(b"\x1b]5522;type=write:status=DONE\x1b\\")
                .unwrap()
        );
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
