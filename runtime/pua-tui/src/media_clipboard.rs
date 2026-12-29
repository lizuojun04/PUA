use percent_encoding::{NON_ALPHANUMERIC, percent_encode};
use pt_markdown::{
    Mode, Renderer,
    clipboard::{CopyAction, Payload},
};
use std::{
    env, fs,
    io::{self, Read, Write},
    os::unix::{ffi::OsStrExt, fs::PermissionsExt},
    path::Path,
};
use wl_clipboard_rs::copy::{MimeSource, MimeType, Options, Source};

fn offer(mime: &str, bytes: Vec<u8>) -> MimeSource {
    MimeSource {
        mime_type: MimeType::Specific(mime.to_owned()),
        source: Source::Bytes(bytes.into_boxed_slice()),
    }
}

fn file_uri(path: &Path) -> String {
    const ESCAPE: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
        .remove(b'/')
        .remove(b'.')
        .remove(b'-')
        .remove(b'_')
        .remove(b'~');
    format!(
        "file://{}\r\n",
        percent_encode(path.as_os_str().as_bytes(), ESCAPE)
    )
}

// Character-cell thumbnails have lost the original pixels. Use the same
// rasterizer (including SVG) as a graphical preview, with no terminal I/O.
fn raster(bytes: &[u8]) -> crate::Result<Vec<u8>> {
    let doc = Renderer::new(Mode::Kitty).render("![](frame.png)", 80, "");
    let mut image = doc.media()[0].clone();
    image.apply(&image.request().render(bytes));
    let Payload::Png(png) = image.copy(CopyAction::Frame, None)? else {
        return Err("PNG unavailable".into());
    };
    Ok(png)
}

pub fn run() -> crate::Result<()> {
    let mut args = env::args().skip(2);
    let op = args.next().ok_or("Missing clipboard action")?;
    let mut bytes = Vec::new();
    io::stdin().read_to_end(&mut bytes)?;
    if op == "raster" {
        return Ok(io::stdout().write_all(&raster(&bytes)?)?);
    }

    let name = args.next().ok_or("Missing image name")?;
    let name = Path::new(&name).file_name().ok_or("Invalid image name")?;
    let tmp = tempfile::Builder::new()
        .prefix("pua-clip-")
        .permissions(fs::Permissions::from_mode(0o700))
        .tempdir()?;
    let path = tmp.path().join(name);
    fs::write(&path, &bytes)?;
    // An image/* offer makes some file managers flatten an animated GIF.
    let mime = if op == "original" {
        "application/x-ptv-original"
    } else {
        "image/png"
    };
    let mut options = Options::new();
    options
        .foreground(true)
        .omit_additional_text_mime_types(true);
    let owner = options.prepare_copy_multi(vec![
        offer(mime, bytes),
        offer("text/uri-list", file_uri(&path).into_bytes()),
    ])?;
    println!("ready");
    owner.serve()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn uri_escapes_separators_and_frame_exports_use_source_resolution() {
        assert_eq!(
            file_uri(Path::new("/tmp/a #1.gif")),
            "file:///tmp/a%20%231.gif\r\n"
        );
        let png = raster(br#"<svg xmlns="http://www.w3.org/2000/svg" width="128" height="32"><rect width="128" height="32" fill="red"/></svg>"#).unwrap();
        let im = image::load_from_memory(&png).unwrap();
        assert!(im.width() >= 128);
        assert_eq!(im.width(), im.height() * 4);
        assert!(raster(b"invalid").is_err());
    }
}
