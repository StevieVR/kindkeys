//! Photo Checks for pictures in messages: GantMan's open nsfw_model (MIT), the same model as the phones, as ONNX, run
//! by tract on this computer. Pictures never leave it; the parent is told only that one may show nudity.

use std::path::Path;

use tract_onnx::prelude::*;

pub const SIZE: usize = 224;
/// The model's chances that a picture is a pornographic photo or drawing, together, from which the parent is told
/// (as on the phones).
pub const NUDITY: f32 = 0.8;
/// Bigger files aren't pictures anyone sends in a message.
const MAX_BYTES: usize = 40 * 1024 * 1024;

pub struct PhotoCheck {
    model: Arc<TypedRunnableModel>,
}

/// drawings, hentai, neutral, porn, sexy.
pub type Chances = [f32; 5];

impl PhotoCheck {
    pub fn load(path: &Path) -> TractResult<PhotoCheck> {
        let model = tract_onnx::onnx()
            .model_for_path(path)?
            .with_input_fact(0, f32::fact([1, SIZE, SIZE, 3]).into())?
            .into_optimized()?
            .into_runnable()?;
        Ok(PhotoCheck { model })
    }

    /// The five chances for a 224x224 RGB picture (each colour 0 to 1, row by row).
    pub fn chances_rgb(&self, rgb: &[f32]) -> TractResult<Chances> {
        let input: Tensor = tract_ndarray::Array4::from_shape_vec((1, SIZE, SIZE, 3), rgb.to_vec())?.into();
        let out = self.model.run(tvec!(input.into()))?;
        let v = out[0].to_plain_array_view::<f32>()?;
        let v: Vec<f32> = v.iter().copied().collect();
        if v.len() != 5 {
            return Err(TractError::msg(format!("the model gave {} answers, not 5", v.len())));
        }
        Ok([v[0], v[1], v[2], v[3], v[4]])
    }

    /// The chances for a JPEG or PNG, squashed to 224x224 as the model was trained; None if it can't be read.
    pub fn chances(&self, file: &[u8]) -> Option<Chances> {
        if file.len() > MAX_BYTES {
            return None;
        }
        // HEIC (the iPhone camera's usual kind) is read with the computer's own HEIC support.
        let jpeg = if crate::heic::is_heif(file) { Some(crate::heic::to_jpeg(file)?) } else { None };
        let img = image::load_from_memory(jpeg.as_deref().unwrap_or(file)).ok()?;
        let small = img.resize_exact(SIZE as u32, SIZE as u32, image::imageops::FilterType::Triangle).to_rgb8();
        let rgb: Vec<f32> = small.as_raw().iter().map(|&b| b as f32 / 255.0).collect();
        self.chances_rgb(&rgb).ok()
    }

    /// May the picture show nudity?
    pub fn nudity(c: &Chances) -> bool {
        c[1] + c[3] >= NUDITY
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The model from the photo workflow gives the original's answers for flat colours (made there).
    #[test]
    fn matches_the_original() {
        let here = Path::new(env!("CARGO_MANIFEST_DIR"));
        let (model, flat) = (here.join("../app/resources/photo_check.onnx"), here.join("testdata/photo_check_flat.json"));
        if !model.exists() || !flat.exists() {
            eprintln!("no photo model in app/resources: skipped");
            return;
        }
        let check = PhotoCheck::load(&model).unwrap();
        let cases: Vec<serde_json::Value> = serde_json::from_slice(&std::fs::read(flat).unwrap()).unwrap();
        for c in cases {
            let rgb: Vec<f32> = c["rgb"].as_array().unwrap().iter().map(|v| v.as_f64().unwrap() as f32).collect();
            let want: Vec<f32> = c["chances"].as_array().unwrap().iter().map(|v| v.as_f64().unwrap() as f32).collect();
            let pic: Vec<f32> = (0..SIZE * SIZE).flat_map(|_| rgb.clone()).collect();
            let got = check.chances_rgb(&pic).unwrap();
            for k in 0..5 {
                assert!((got[k] - want[k]).abs() < 0.01, "{rgb:?}: {got:?} vs {want:?}");
            }
        }
        // A plain PNG goes through the same way.
        let mut png = Vec::new();
        image::RgbImage::from_pixel(300, 200, image::Rgb([20, 120, 230]))
            .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
            .unwrap();
        let c = check.chances(&png).unwrap();
        assert!((c.iter().sum::<f32>() - 1.0).abs() < 0.01);
        assert!(!PhotoCheck::nudity(&c));
    }
}
