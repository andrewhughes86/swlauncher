// Wildcard matching with the semantics of NT's RtlIsNameInExpression, which Wine does not export.
// Contract: https://learn.microsoft.com/windows/win32/devnotes/rtlisnameinexpression
//
// Shared by win/swcompat.rs (no_std, Windows) and the host tests.
//
// `rows` is scratch space of at least 2 * (expr.len() + 1) bytes.
pub fn matches(expr: &[u16], name: &[u16], upcase: impl Fn(u16) -> u16, rows: &mut [u8]) -> bool {
    const DOT: u16 = b'.' as u16;
    let (m, n) = (expr.len(), name.len());
    if m == 0 || n == 0 {
        return m == n;
    }
    let last_dot = name.iter().rposition(|&c| c == DOT);
    let (mut next, mut cur) = rows.split_at_mut(m + 1);

    // cur[j] answers: does expr[j..] match name[i..]?
    for i in (0..=n).rev() {
        let end = i == n;
        let raw = if end { 0 } else { name[i] };
        let folded = if end { 0 } else { upcase(raw) };
        cur[m] = end as u8;
        for j in (0..m).rev() {
            let c = expr[j];
            let hit = if c == b'*' as u16 {
                cur[j + 1] != 0 || (!end && next[j] != 0)
            } else if c == b'<' as u16 {
                // DOS_STAR: like '*', but it cannot run past the last dot.
                cur[j + 1] != 0
                    || (!end && if Some(i) == last_dot { next[j + 1] != 0 } else { next[j] != 0 })
            } else if c == b'>' as u16 {
                // DOS_QM: one character, or nothing at a dot or at the end.
                if end || raw == DOT { cur[j + 1] != 0 } else { next[j + 1] != 0 }
            } else if c == b'"' as u16 {
                // DOS_DOT: a dot, or nothing at the end.
                if end { cur[j + 1] != 0 } else { raw == DOT && next[j + 1] != 0 }
            } else {
                !end && (c == b'?' as u16 || c == folded) && next[j + 1] != 0
            };
            cur[j] = hit as u8;
        }
        core::mem::swap(&mut next, &mut cur);
    }
    next[0] != 0
}
