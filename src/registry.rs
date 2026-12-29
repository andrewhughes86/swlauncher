//! Read and edit Wine's user.reg / system.reg text files directly.
//!
//! Only edit while no wineserver serves the prefix: the server keeps the registry in memory and
//! writes its own copy when it exits. `Launch::reg_set` picks the right route.
use crate::paths::write_atomic;
use anyhow::{Context, Result};
use std::{fs, path::{Path, PathBuf}};

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Sz(String),
    Dword(u32),
    /// Any other type, kept as the raw text.
    Other(String),
}

pub struct Registry {
    path: PathBuf,
    /// One char per byte (Latin-1), so untouched lines are written back byte for byte.
    lines: Vec<String>,
}

impl Registry {
    pub fn open(path: &Path) -> Result<Self> {
        let raw = fs::read(path).with_context(|| format!("reading {}", path.display()))?;
        let text: String = raw.iter().map(|&b| b as char).collect();
        Ok(Self { path: path.into(), lines: text.split_inclusive('\n').map(str::to_owned).collect() })
    }

    pub fn save(&self) -> Result<()> {
        let raw: Vec<u8> = self.lines.iter().flat_map(|l| l.chars()).map(|c| c as u8).collect();
        write_atomic(&self.path, &raw)
    }

    /// Line range of the key's values: after its header, up to the next header.
    fn section(&self, key: &str) -> Option<(usize, usize)> {
        let header = |l: &String| l.starts_with('[');
        let start = self.lines.iter().position(|l| {
            header(l) && l.rfind(']').is_some_and(|end| unescape(&l[1..end]).to_lowercase() == key.to_lowercase())
        })? + 1;
        let len = self.lines[start..].iter().position(header).unwrap_or(self.lines.len() - start);
        Some((start, start + len))
    }

    fn find(&self, key: &str, name: &str) -> Option<usize> {
        let (start, end) = self.section(key)?;
        (start..end).find(|&i| value_name(&self.lines[i]).is_some_and(|(n, _)| n.eq_ignore_ascii_case(name)))
    }

    pub fn has_key(&self, key: &str) -> bool {
        self.section(key).is_some()
    }

    pub fn get(&self, key: &str, name: &str) -> Option<Value> {
        let raw = value_name(&self.lines[self.find(key, name)?])?.1.trim_end();
        Some(if let Some(hex) = raw.strip_prefix("dword:") {
            Value::Dword(u32::from_str_radix(hex, 16).ok()?)
        } else if raw.len() >= 2 && raw.starts_with('"') && raw.ends_with('"') {
            Value::Sz(unescape(&raw[1..raw.len() - 1]))
        } else {
            Value::Other(raw.into())
        })
    }

    /// Set a value, creating the key if needed.
    pub fn set(&mut self, key: &str, name: &str, value: &Value) {
        let data = match value {
            Value::Sz(s) => format!("\"{}\"", escape(s)),
            Value::Dword(d) => format!("dword:{d:08x}"),
            Value::Other(raw) => raw.clone(),
        };
        let line = format!("\"{}\"={data}\n", escape(name));
        if let Some(at) = self.find(key, name) {
            // Long binary values continue on the next line after a backslash.
            let mut last = at;
            while self.lines[last].trim_end().ends_with('\\') && last + 1 < self.lines.len() {
                last += 1;
            }
            self.lines.splice(at..=last, [line]);
        } else if let Some((start, end)) = self.section(key) {
            // Keep the blank line that separates this key from the next.
            let used = self.lines[start..end].iter().rposition(|l| !l.trim().is_empty()).map_or(0, |i| i + 1);
            self.lines.insert(start + used, line);
        } else {
            if self.lines.last().is_some_and(|l| !l.ends_with('\n')) {
                self.lines.push("\n".into());
            }
            self.lines.extend(["\n".into(), format!("[{}] 0\n", escape(key)), line]);
        }
    }

    pub fn keys(&self) -> usize {
        self.lines.iter().filter(|l| l.starts_with('[')).count()
    }

    pub fn has_key_below(&self, key: &str) -> bool {
        let want = format!("[{}\\\\", escape(key));
        self.lines.iter().any(|l| l.starts_with(&want))
    }
}

/// Split `"name"=data` into the unescaped name and the raw data.
fn value_name(line: &str) -> Option<(String, &str)> {
    let rest = line.strip_prefix('"')?;
    let (mut skip, mut end) = (false, None);
    for (i, c) in rest.char_indices() {
        match c {
            _ if skip => skip = false,
            '\\' => skip = true,
            '"' => { end = Some(i); break }
            _ => {}
        }
    }
    let end = end?;
    Some((unescape(&rest[..end]), rest[end + 1..].strip_prefix('=')?))
}

fn escape(s: &str) -> String {
    let mut out = String::new();
    for unit in s.encode_utf16() {
        match unit {
            0x5c => out.push_str("\\\\"),
            0x22 => out.push_str("\\\""),
            0x20..=0x7e => out.push(unit as u8 as char),
            _ => out.push_str(&format!("\\x{unit:04x}")),
        }
    }
    out
}

fn unescape(s: &str) -> String {
    let (mut out, mut it) = (Vec::new(), s.chars().peekable());
    while let Some(c) = it.next() {
        if c != '\\' {
            out.push(c as u16);
            continue;
        }
        match it.next() {
            Some('x') => {
                let mut v = 0u16;
                for _ in 0..4 {
                    let Some(d) = it.peek().and_then(|c| c.to_digit(16)) else { break };
                    v = v << 4 | d as u16;
                    it.next();
                }
                out.push(v);
            }
            Some('n') => out.push(10),
            Some('r') => out.push(13),
            Some('t') => out.push(9),
            Some('0') => out.push(0),
            Some(other) => out.push(other as u16),
            None => {}
        }
    }
    String::from_utf16_lossy(&out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = "WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\WineBrowser] 17\n#time=1\n\"Browsers\"=\"a\\\\b\"\n\n[Software\\\\X] 1\n\"Blob\"=hex:01,\\\n  02\n\"N\"=dword:0000000a\n";

    fn open(text: &[u8]) -> (tempfile::TempDir, Registry) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("user.reg");
        fs::write(&path, text).unwrap();
        let reg = Registry::open(&path).unwrap();
        (dir, reg)
    }

    #[test]
    fn reads_values_case_insensitively() {
        let (_d, r) = open(SAMPLE.as_bytes());
        assert_eq!(r.get("software\\wine\\winebrowser", "browsers"), Some(Value::Sz("a\\b".into())));
        assert_eq!(r.get("Software\\X", "N"), Some(Value::Dword(10)));
        assert_eq!(r.get("Software\\X", "Missing"), None);
        assert_eq!(r.get("Software", "N"), None);
    }

    #[test]
    fn replaces_adds_and_creates() {
        let (_d, mut r) = open(SAMPLE.as_bytes());
        r.set("Software\\X", "Blob", &Value::Dword(1)); // drops the continuation line too
        r.set("Software\\Wine\\WineBrowser", "Other", &Value::Sz("q\"é".into()));
        r.set("New\\Key", "V", &Value::Sz("x".into()));
        r.save().unwrap();
        let r = Registry::open(&r.path).unwrap();
        let text = r.lines.concat();
        assert!(!text.contains("  02"));
        assert!(text.contains("\"Browsers\"=\"a\\\\b\"\n\"Other\"=\"q\\\"\\x00e9\"\n\n[Software"));
        assert_eq!(r.get("Software\\Wine\\WineBrowser", "Other"), Some(Value::Sz("q\"é".into())));
        assert_eq!(r.get("New\\Key", "V"), Some(Value::Sz("x".into())));
        assert_eq!(r.get("Software\\X", "N"), Some(Value::Dword(10)));
    }

    #[test]
    fn untouched_bytes_survive() {
        let raw = b"[A] 1\n\"v\"=\"\xff\xe9\"\n";
        let (_d, r) = open(raw);
        r.save().unwrap();
        assert_eq!(fs::read(&r.path).unwrap(), raw);
    }
}
