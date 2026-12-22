//! The user's changes to the iPad's action ring, editable on either side: the newest edit wins.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

const MAX_ITEMS: usize = 128;
const MAX_ID: usize = 40;
const MAX_LABEL: usize = 24;
const MAX_KEYS: usize = 4;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Shortcut {
    pub label: String,
    /// Windows virtual-key codes, modifiers first.
    pub keys: Vec<u16>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Ring {
    /// Milliseconds of the latest edit.
    #[serde(default)]
    pub updated: u64,
    /// `"<section>.<seat>"` to what replaces it.
    #[serde(default)]
    pub items: BTreeMap<String, Shortcut>,
}

impl Ring {
    pub fn valid(&self) -> bool {
        self.items.len() <= MAX_ITEMS
            && self.items.iter().all(|(id, shortcut)| {
                !id.is_empty()
                    && id.len() <= MAX_ID
                    && !shortcut.label.is_empty()
                    && shortcut.label.chars().count() <= MAX_LABEL
                    && !shortcut.label.chars().any(char::is_control)
                    && (1..=MAX_KEYS).contains(&shortcut.keys.len())
                    && shortcut.keys.iter().all(|key| (8..=254).contains(key))
            })
    }
}

fn file(directory: &Path) -> std::path::PathBuf {
    directory.join("ring.json")
}

pub fn load_from(directory: &Path) -> Ring {
    std::fs::read(file(directory))
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Ring>(&bytes).ok())
        .filter(Ring::valid)
        .unwrap_or_default()
}

pub fn save_to(directory: &Path, ring: &Ring) -> std::io::Result<()> {
    if !ring.valid() {
        return Err(std::io::Error::from(std::io::ErrorKind::InvalidInput));
    }
    std::fs::create_dir_all(directory)?;
    crate::paths::write_atomic(&file(directory), &serde_json::to_vec(ring)?)
}

pub fn load() -> Ring {
    load_from(&crate::paths::data_dir())
}

/// An edit made on this PC: it is newer than whatever was there.
pub fn edit(items: BTreeMap<String, Shortcut>) -> std::io::Result<Ring> {
    let directory = crate::paths::data_dir();
    let ring = Ring {
        updated: crate::util::now_ms().max(load_from(&directory).updated + 1),
        items,
    };
    save_to(&directory, &ring)?;
    Ok(ring)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_only_well_formed_rings() {
        let dir = std::env::temp_dir().join(format!("vp-ring-test-{}", std::process::id()));
        let mut ring = Ring {
            updated: 3,
            ..Ring::default()
        };
        ring.items.insert(
            "maya.object.2".into(),
            Shortcut {
                label: "Go".into(),
                keys: vec![17, 87],
            },
        );
        save_to(&dir, &ring).unwrap();
        assert_eq!(load_from(&dir), ring);
        ring.items.get_mut("maya.object.2").unwrap().keys = vec![];
        assert!(save_to(&dir, &ring).is_err());
        assert_eq!(load_from(&dir).updated, 3);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
