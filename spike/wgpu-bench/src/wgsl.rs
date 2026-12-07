//! WGSL loading and reflection.
//!
//! `//#include "file"` lines are replaced by the file (each once), as the
//! page's wgsl.js does. Unlike the page, the layout of the settings struct
//! and the image bindings come from naga's reflection of the parsed shader,
//! as Metal's reflection data does for the app, not from a hand parser.

use naga::{ScalarKind, TypeInner};
use std::collections::HashSet;
use std::path::Path;

pub fn load(dir: &Path, file: &str, replacements: &[(&str, &str)]) -> String {
    let mut seen = HashSet::new();
    let mut out = include(dir, file, &mut seen);
    for (k, v) in replacements { out = out.replace(k, v); }
    out
}

fn include(dir: &Path, file: &str, seen: &mut HashSet<String>) -> String {
    if !seen.insert(file.to_string()) { return String::new(); }
    let text = std::fs::read_to_string(dir.join(file)).unwrap_or_else(|e| panic!("{file}: {e}"));
    text.lines().map(|line| {
        let t = line.trim_start();
        if let Some(rest) = t.strip_prefix("//#include \"") {
            include(dir, rest.split('"').next().unwrap(), seen)
        } else { line.to_string() }
    }).collect::<Vec<_>>().join("\n")
}

#[derive(Debug, Clone)]
pub enum Kind { F32, U32, I32, Vec4Array(u32) }

#[derive(Debug, Clone)]
pub struct Member { pub name: String, pub offset: u32, pub kind: Kind }

pub struct Reflection {
    pub settings: Vec<Member>,
    pub settings_size: u32,
    /// texture_2d<f32> bindings other than `src`: (binding, setting name).
    pub images: Vec<(u32, String)>,
    pub sampler_binding: Option<u32>,
}

pub fn reflect(code: &str, label: &str) -> Reflection {
    let module = naga::front::wgsl::parse_str(code).unwrap_or_else(|e| panic!("{label}: {}", e.emit_to_string(code)));
    let mut r = Reflection { settings: vec![], settings_size: 0, images: vec![], sampler_binding: None };
    for (_, var) in module.global_variables.iter() {
        let Some(b) = &var.binding else { continue };
        if b.group != 0 { continue; }
        let name = var.name.clone().unwrap_or_default();
        let ty = &module.types[var.ty];
        match &ty.inner {
            TypeInner::Struct { members, span } if b.binding == 3 => {
                r.settings_size = *span;
                for m in members {
                    let kind = match &module.types[m.ty].inner {
                        TypeInner::Scalar(s) => match s.kind {
                            ScalarKind::Float => Kind::F32, ScalarKind::Uint => Kind::U32, ScalarKind::Sint => Kind::I32,
                            k => panic!("{label}: member {:?}: unsupported {k:?}", m.name),
                        },
                        TypeInner::Array { size: naga::ArraySize::Constant(n), .. } => Kind::Vec4Array(n.get()),
                        other => panic!("{label}: member {:?}: unsupported {other:?}", m.name),
                    };
                    r.settings.push(Member { name: m.name.clone().unwrap_or_default(), offset: m.offset, kind });
                }
            }
            TypeInner::Image { class: naga::ImageClass::Sampled { .. }, .. } if name != "src" => r.images.push((b.binding, name)),
            TypeInner::Sampler { .. } if name == "imageSampler" => r.sampler_binding = Some(b.binding),
            _ => {}
        }
    }
    r
}

/// Fills the settings struct by name from the scene's values. Returns the
/// bytes and the members that had no setting.
pub fn pack(r: &Reflection, values: &serde_json::Value) -> (Vec<u8>, Vec<String>) {
    let mut buf = vec![0u8; r.settings_size.max(16) as usize];
    let mut problems = vec![];
    for m in &r.settings {
        let Some(v) = values.get(&m.name) else { problems.push(format!("member {} has no setting", m.name)); continue };
        let o = m.offset as usize;
        match m.kind {
            Kind::F32 => buf[o..o + 4].copy_from_slice(&(v.as_f64().unwrap() as f32).to_le_bytes()),
            Kind::U32 => buf[o..o + 4].copy_from_slice(&(v.as_f64().unwrap() as u32).to_le_bytes()),
            Kind::I32 => buf[o..o + 4].copy_from_slice(&(v.as_f64().unwrap() as i32).to_le_bytes()),
            Kind::Vec4Array(n) => {
                for (i, c) in v.as_array().unwrap().iter().take(n as usize).enumerate() {
                    for (j, x) in c.as_array().unwrap().iter().take(4).enumerate() {
                        let p = o + i * 16 + j * 4;
                        buf[p..p + 4].copy_from_slice(&(x.as_f64().unwrap() as f32).to_le_bytes());
                    }
                }
            }
        }
    }
    (buf, problems)
}
