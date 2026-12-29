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
