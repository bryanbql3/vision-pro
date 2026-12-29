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
    /// Another seat of the iPad's catalogue (`"section.seat"` or `"menu:section"`) put in this one.
    /// `keys` may then be empty.
    #[serde(default, rename = "use", skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
}

fn plain(id: &str, extra: &[u8]) -> bool {
    !id.is_empty()
        && id.len() <= MAX_ID
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_') || extra.contains(&b))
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
        self.updated <= 9_000_000_000_000
            && self.items.len() <= MAX_ITEMS
            && self.items.iter().all(|(id, shortcut)| {
                plain(id, b"")
                    && shortcut.source.as_deref().is_none_or(|source| plain(source, b":"))
                    && !shortcut.label.is_empty()
                    && shortcut.label.chars().count() <= MAX_LABEL
                    && !shortcut.label.chars().any(char::is_control)
                    && (shortcut.source.is_some() || !shortcut.keys.is_empty())
                    && shortcut.keys.len() <= MAX_KEYS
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
                source: None,
            },
        );
        save_to(&dir, &ring).unwrap();
        assert_eq!(load_from(&dir), ring);
        ring.updated = u64::MAX;
        assert!(save_to(&dir, &ring).is_err());
        ring.updated = 4;
        for keys in [vec![0], vec![255], vec![17, 16, 18, 87, 90], vec![]] {
            ring.items.get_mut("maya.object.2").unwrap().keys = keys;
            assert!(save_to(&dir, &ring).is_err());
        }
        assert!(save_to(&dir, &ring).is_err());
        assert_eq!(load_from(&dir).updated, 3);
        // A seat replaced by a sub-menu needs no keys, and keeps its reference on disk.
        let seat = ring.items.get_mut("maya.object.2").unwrap();
        seat.source = Some("menu:maya.display".into());
        save_to(&dir, &ring).unwrap();
        assert_eq!(load_from(&dir), ring);
        ring.items.get_mut("maya.object.2").unwrap().source = Some("../x y".into());
        assert!(save_to(&dir, &ring).is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
