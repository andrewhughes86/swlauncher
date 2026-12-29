//! Logs shown on screen or saved must not carry sign-in tickets: people paste logs into bug reports.
use regex_lite::{Captures, Regex};
use std::{borrow::Cow, sync::OnceLock};

pub fn line(text: &str) -> String {
    static RULES: OnceLock<[Regex; 5]> = OnceLock::new();
    let [url, ticket, secret, long, mail] = RULES.get_or_init(|| [
        r#"(https?://[^/\s"'\\?#]+)([/?#][^\s"'\\]*)"#,
        r"\b(TGT|ST|PGT)-[A-Za-z0-9._*-]+",
        r#"(?i)\b(castgc\w*|cas|jsessionid|serverid|afs|password|ticket|token|username|x3ds_\w+)(\\?"?\s*[=:]\s*)(\\?"?)[^\s"';,\\]+"#,
        r"[A-Za-z0-9+_-]{40,}={0,2}",
        r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}",
    ].map(|r| Regex::new(r).unwrap()));
    // A local address or a plain download path says nothing about the user. A query might.
    let s = url.replace_all(text, |c: &Captures| {
        let (host, rest) = (&c[1], &c[2]);
        if host.contains("3ds.com") || rest.contains(['?', '#', ';']) { format!("{host}/…") } else { c[0].to_owned() }
    });
    let s = ticket.replace_all(&s, "<hidden>");
    let s = secret.replace_all(&s, "$1$2<hidden>");
    let s = long.replace_all(&s, |c: &Captures| {
        // Checksums and product names made of words are worth keeping.
        let t = &c[0];
        let wordy = !t.contains(|ch: char| ch.is_ascii_digit()) || t.split(['-', '_']).all(|w| w.len() < 24);
        if wordy { t.to_owned() } else { "<hidden>".into() }
    });
    let s: Cow<str> = mail.replace_all(&s, "<email>");
    s.into_owned()
}

#[cfg(test)]
mod tests {
    use super::line;

    #[test]
    fn secrets_go_and_the_rest_stays() {
        let raw = r#"CATSTART.exe -object "-Url=https://oi1-x-space.3dexperience.3ds.com:443/enovia?ticket=ST-1-abc -username=jane -Cas=\"CASTGC=TGT-99-AbCdEf-cas\" -tenant=OI1 mail jane@example.com""#;
        let out = line(raw);
        for bad in ["ST-1", "TGT-99", "AbCdEf", "jane", "enovia?"] {
            assert!(!out.contains(bad), "{bad} in {out}");
        }
        assert!(out.contains("oi1-x-space.3dexperience.3ds.com") && out.contains("-tenant=OI1"), "{out}");
        assert!(!line("CASTGC_prd_makers=TGT-1-x").contains("TGT"));
        assert!(!line("JSESSIONID=0123456789ABCDEF; Path=/").contains("0123456789"));
        assert!(!line("SetCookie Value: 9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a3928").contains("9f8e"));
        for keep in ["Extracting /home/me/Downloads/SOLIDWORKS_3DEXP_Desktop.Full-CP0500V6R2027x.HF0.8.Windows64.zip",
            "Downloading https://download.microsoft.com/a/b.exe", "the SOLIDWORKS MSI failed with code 1603"] {
            assert_eq!(line(keep), keep);
        }
    }
}
