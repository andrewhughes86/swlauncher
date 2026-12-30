//! Just enough PE parsing to check an import table. Every read is bounds-checked.
use anyhow::{bail, Context, Result};
use std::collections::BTreeMap;

pub struct Pe {
    pub machine: u16,
    /// Imported names per DLL. Imports by ordinal are recorded as "#n".
    pub imports: BTreeMap<String, Vec<String>>,
    sections: Vec<Section>,
}

struct Section { vsize: u32, addr: u32, raw: u32, at: u32 }

impl Pe {
    /// File offset that a RIP-relative displacement refers to, for an instruction ending at `end`.
    pub fn rip_target(&self, end: usize, displacement: i32) -> Option<usize> {
        let s = self.sections.iter().find(|s| end >= s.at as usize && end - (s.at as usize) < s.raw as usize)?;
        let rva = (end - s.at as usize) as i64 + s.addr as i64 + displacement as i64;
        offset(&self.sections, u32::try_from(rva).ok()?).ok()
    }
}

fn offset(sections: &[Section], rva: u32) -> Result<usize> {
    sections.iter()
        .find(|s| rva >= s.addr && rva - s.addr < s.vsize.max(s.raw))
        .map(|s| s.at as usize + (rva - s.addr) as usize)
        .with_context(|| format!("unmapped RVA {rva:#x}"))
}

fn u16_at(d: &[u8], at: usize) -> Result<u16> {
    Ok(u16::from_le_bytes(d.get(at..at + 2).context("truncated PE")?.try_into()?))
}
fn u32_at(d: &[u8], at: usize) -> Result<u32> {
    Ok(u32::from_le_bytes(d.get(at..at + 4).context("truncated PE")?.try_into()?))
}
fn text(d: &[u8], at: usize) -> Result<String> {
    let rest = d.get(at..).context("truncated PE")?;
    let end = rest.iter().position(|&b| b == 0).context("unterminated PE string")?;
    Ok(String::from_utf8_lossy(&rest[..end]).into_owned())
}

pub fn parse(d: &[u8]) -> Result<Pe> {
    if d.get(..2) != Some(b"MZ") {
        bail!("not a PE file");
    }
    let pe = u32_at(d, 60)? as usize;
    if d.get(pe..pe + 4) != Some(b"PE\0\0") {
        bail!("bad PE signature");
    }
    let machine = u16_at(d, pe + 4)?;
    let count = u16_at(d, pe + 6)? as usize;
    let table = pe + 24 + u16_at(d, pe + 20)? as usize;
    let (dirs, width) = match u16_at(d, pe + 24)? {
        0x20b => (pe + 24 + 112, 8),
        0x10b => (pe + 24 + 96, 4),
        other => bail!("unknown PE optional header {other:#x}"),
    };
    let mut sections = Vec::new();
    for i in 0..count {
        let s = table + i * 40;
        sections.push(Section { vsize: u32_at(d, s + 8)?, addr: u32_at(d, s + 12)?, raw: u32_at(d, s + 16)?, at: u32_at(d, s + 20)? });
    }
    let offset = |rva: u32| offset(&sections, rva);

    let mut imports = BTreeMap::new();
    let rva = u32_at(d, dirs + 8)?;
    if rva != 0 {
        let mut at = offset(rva)?;
        while d.get(at..at + 20).context("truncated import table")?.iter().any(|&b| b != 0) {
            let (original, first) = (u32_at(d, at)?, u32_at(d, at + 16)?);
            let dll = text(d, offset(u32_at(d, at + 12)?)?)?;
            let mut thunk = offset(if original != 0 { original } else { first })?;
            let mut names = Vec::new();
            loop {
                let (low, high) = (u32_at(d, thunk)?, if width == 8 { u32_at(d, thunk + 4)? } else { 0 });
                if low == 0 && high == 0 {
                    break;
                }
                let ordinal = (if width == 8 { high } else { low }) >> 31 == 1;
                names.push(if ordinal { format!("#{}", low & 0xffff) } else { text(d, offset(low)? + 2)? });
                thunk += width;
            }
            imports.insert(dll, names);
            at += 20;
        }
    }
    Ok(Pe { machine, imports, sections })
}

/// The first icon's PNG image. Windows programs store their 256-pixel icon that way.
pub fn icon_png(d: &[u8]) -> Result<&[u8]> {
    const ICON: u32 = 3;
    const GROUP_ICON: u32 = 14;
    let pe = parse(d)?;
    let head = u32_at(d, 60)? as usize + 24;
    let dirs = head + if u16_at(d, head)? == 0x20b { 112 } else { 96 };
    let base = offset(&pe.sections, u32_at(d, dirs + 16)?)?;
    // A folder of resources: (id, offset from base; the high bit marks another folder).
    let entries = |at: usize| -> Result<Vec<(u32, u32)>> {
        let count = u16_at(d, at + 12)? as usize + u16_at(d, at + 14)? as usize;
        (0..count).map(|i| Ok((u32_at(d, at + 16 + i * 8)?, u32_at(d, at + 20 + i * 8)?))).collect()
    };
    let folder = |entry: u32| base + (entry & 0x7fff_ffff) as usize;
    let kind = |id: u32| -> Result<Vec<(u32, u32)>> {
        let (_, at) = entries(base)?.into_iter().find(|e| e.0 == id).context("no icon")?;
        entries(folder(at))
    };
    // Below each name is a folder of languages. Take the first.
    let data = |entry: u32| -> Result<&[u8]> {
        let (_, leaf) = *entries(folder(entry))?.first().context("empty resource")?;
        let at = offset(&pe.sections, u32_at(d, folder(leaf))?)?;
        d.get(at..at + u32_at(d, folder(leaf) + 4)? as usize).context("truncated resource")
    };
    let group = data(kind(GROUP_ICON)?.first().context("no icon")?.1)?;
    let images = kind(ICON)?;
    for i in 0..u16_at(group, 4)? as usize {
        let id = u16_at(group, 6 + i * 14 + 12)? as u32;
        let image = data(images.iter().find(|e| e.0 == id).context("missing icon image")?.1)?;
        if image.starts_with(b"\x89PNG\r\n\x1a\n") && u32_at(image, 16)?.swap_bytes() == 256 {
            return Ok(image);
        }
    }
    bail!("no large icon")
}

#[cfg(test)]
mod tests {
    #[test]
    fn broken_files_have_no_icon() {
        assert!(super::icon_png(b"MZ").is_err());
        assert!(super::icon_png(crate::patches::TRAY).is_err()); // ours, without resources
    }

    /// Needs an installed SOLIDWORKS: SWL_TEST_CAD=.../sldworks.exe cargo test -- --ignored vendor_icon
    #[test]
    #[ignore]
    fn vendor_icon() {
        let program = std::fs::read(std::env::var("SWL_TEST_CAD").unwrap()).unwrap();
        let icon = super::icon_png(&program).unwrap();
        assert!(icon.len() > 1000 && icon.ends_with(b"IEND\xaeB`\x82"));
        if let Ok(out) = std::env::var("SWL_TEST_OUT") { std::fs::write(out, icon).unwrap(); }
    }
}
