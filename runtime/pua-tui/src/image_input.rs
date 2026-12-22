use image::{DynamicImage, ImageFormat, codecs::jpeg::JpegEncoder, imageops::FilterType};
use std::io::{self, Cursor, Read, Write};

// The Host knows the target model only after opening the session. Use the
// renderer's codecs in a separate process so preparing a large paste cannot
// stall input or leave copies on disk.
pub fn run() -> crate::Result<()> {
    let mut args = std::env::args().skip(2);
    let side = args.next().unwrap().parse()?;
    let pixels = args.next().unwrap().parse()?;
    let budget = args.next().unwrap().parse()?;
    let format = args.next().unwrap();
    let mut bytes = Vec::new();
    io::stdin().read_to_end(&mut bytes)?;
    let image = image::load_from_memory(&bytes)?;
    io::stdout().write_all(&fit(image, side, pixels, budget, &format)?)?;
    Ok(())
}

fn fit(
    mut image: DynamicImage,
    side: u32,
    pixels: u64,
    budget: usize,
    format: &str,
) -> crate::Result<Vec<u8>> {
    let (w, h) = (image.width(), image.height());
    let scale = (side as f64 / w.max(h) as f64).min((pixels as f64 / (w as f64 * h as f64)).sqrt());
    if scale < 1.0 {
        image = image.resize_exact(
            ((w as f64 * scale) as u32).max(1),
            ((h as f64 * scale) as u32).max(1),
            FilterType::Triangle,
        );
    }
    let mut bytes = Vec::new();
    loop {
        if format != "jpeg" {
            image.write_to(&mut Cursor::new(&mut bytes), ImageFormat::Png)?;
            if bytes.len() <= budget {
                return Ok(bytes);
            }
        }
        if format != "png" {
            let rgb = image.to_rgb8();
            for quality in [90, 74] {
                bytes.clear();
                JpegEncoder::new_with_quality(&mut bytes, quality).encode_image(&rgb)?;
                if bytes.len() <= budget {
                    return Ok(bytes);
                }
            }
        }
        let longest = image.width().max(image.height());
        if longest <= 1 {
            return Err("Image cannot fit the remaining byte budget".into());
        }
        let ratio = (budget as f64 / bytes.len() as f64).sqrt() * 0.95;
        let bound = ((longest as f64 * ratio) as u32).max(1);
        image = image.resize(bound, bound, FilterType::Triangle);
        bytes.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn downscales_wide_images_and_respects_total_pixels_and_bytes() {
        let src = DynamicImage::new_rgb8(2519, 100);
        let png = fit(src.clone(), 2048, 2048 * 2048, 2_097_152, "auto").unwrap();
        let result = image::load_from_memory(&png).unwrap();
        assert_eq!((result.width(), result.height()), (2048, 81));
        let jpeg = fit(src, 2048, 40_000, 1024, "jpeg").unwrap();
        let result = image::load_from_memory(&jpeg).unwrap();
        assert!(result.width() * result.height() <= 40_000);
        assert!(jpeg.len() <= 1024);
    }
}
