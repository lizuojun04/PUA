use crate::{FRAME, details::spinner, sessions::clip};
use serde_json::Value;
use std::io::{self, Write};
use std::time::Instant;

const TITLE_FRAME_MS: u128 = 100;

#[derive(Default)]
pub struct Title {
    saved: bool,
    text: String,
    spinning: Option<Instant>,
    frame: Option<u128>,
}

impl Title {
    pub fn set(&mut self, out: &mut impl Write, data: &Value, tmux: bool) -> io::Result<()> {
        self.frame = None;
        self.text = clip(
            data["text"]
                .as_str()
                .unwrap_or_default()
                .chars()
                .filter(|c| !c.is_control())
                .collect(),
            48,
            false,
        );
        if self.text.is_empty() {
            self.spinning = None;
            return self.restore(out);
        }
        // tmux owns the pane title stack. A direct Kitty window uses the xterm stack.
        if !tmux && !self.saved {
            out.write_all(b"\x1b[22;2t")?;
            self.saved = true;
        }
        self.spinning = (data["spin"] == true).then(Instant::now);
        self.tick(out)
    }

    pub fn tick(&mut self, out: &mut impl Write) -> io::Result<()> {
        if self.text.is_empty() {
            return Ok(());
        }
        let frame = self
            .spinning
            .map_or(0, |start| start.elapsed().as_millis() / TITLE_FRAME_MS);
        if self.frame == Some(frame) {
            return Ok(());
        }
        self.frame = Some(frame);
        out.write_all(b"\x1b]2;")?;
        if self.spinning.is_some() {
            write!(out, "{} ", spinner(frame * FRAME.as_millis()))?;
        }
        write!(out, "{}\x07", self.text)?;
        out.flush()
    }

    fn restore(&mut self, out: &mut impl Write) -> io::Result<()> {
        if self.saved {
            self.saved = false;
            out.write_all(b"\x1b[23;2t")?;
            out.flush()?;
        }
        Ok(())
    }
}

impl Drop for Title {
    fn drop(&mut self) {
        let _ = self.restore(&mut io::stdout());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn title_stack_is_balanced_and_animation_skips_duplicate_frames() {
        let mut title = Title::default();
        let mut out = vec![];
        title
            .set(
                &mut out,
                &json!({"text":"A\u{1b}\u{7}B","spin":true}),
                false,
            )
            .unwrap();
        title.tick(&mut out).unwrap();
        assert_eq!(out, "\x1b[22;2t\x1b]2;⠋ AB\x07".as_bytes());
        title.spinning = Some(Instant::now() - std::time::Duration::from_millis(110));
        title.tick(&mut out).unwrap();
        title.set(&mut out, &Value::Null, false).unwrap();
        assert!(out.ends_with("\x1b]2;⠙ AB\x07\x1b[23;2t".as_bytes()));
        out.clear();
        title
            .set(&mut out, &json!({"text":"测试".repeat(16)}), true)
            .unwrap();
        assert_eq!(
            out,
            format!("\x1b]2;{}测…\x07", "测试".repeat(11)).as_bytes()
        );
    }
}
