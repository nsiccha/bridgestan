use crate::VERSION;
use crate::bs_safe::{BridgeStanError, Result};
use flate2::read::GzDecoder;
use log::info;
use std::io::{self, Read};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::{env::temp_dir, fs, process};
use tar::Archive;

/// The source this fork is built from, one record for BridgeStan and one for
/// each submodule. Written by `tools/update_dogfood_source.py`; this is a link
/// to the R package's copy.
const DOGFOOD_SOURCE: &str = include_str!("dogfood-source.dcf");

/// One GitHub archive: where it goes in the source tree, and what it holds.
struct Pin<'a> {
    path: &'a str,
    repo: &'a str,
    commit: &'a str,
}

/// Read `Path`, `Repo` and `Commit` records, BridgeStan's own first.
fn parse_pins(dcf: &str) -> Vec<Pin<'_>> {
    let values: Vec<&str> = dcf
        .lines()
        .filter_map(|line| line.split_once(": "))
        .map(|(_, value)| value)
        .collect();
    let (pins, _) = values.as_chunks::<3>();
    pins.iter()
        .map(|&[path, repo, commit]| Pin { path, repo, commit })
        .collect()
}

fn failed(error: impl ToString) -> BridgeStanError {
    BridgeStanError::DownloadFailed(error.to_string())
}

/// Download the BridgeStan source this crate belongs to, with the Stan and
/// Stan Math commits it pins, unless it is already present. Returns its path,
/// `~/.bridgestan/bridgestan-$VERSION-dogfood-$COMMIT`, which BridgeStan's
/// Julia, Python and R packages use as well.
/// Requires feature `download-bridgestan-src`.
pub fn download_bridgestan_src() -> Result<PathBuf> {
    let home = dirs::home_dir()
        .unwrap_or_else(temp_dir)
        .join(".bridgestan");
    install(&home, &parse_pins(DOGFOOD_SOURCE), |url| {
        let response = ureq::get(url)
            .call()
            .map_err(|e| failed(format!("{url}: {e}")))?;
        Ok(response.into_body().into_reader())
    })
}

/// Assemble the source next to its final location and move it there in one
/// step, so an interrupted download leaves no partial source behind.
fn install<R: Read>(
    home: &Path,
    pins: &[Pin],
    fetch: impl Fn(&str) -> Result<R>,
) -> Result<PathBuf> {
    static ATTEMPT: AtomicUsize = AtomicUsize::new(0);

    let destination = home.join(format!(
        "bridgestan-{VERSION}-dogfood-{}",
        &pins[0].commit[..12]
    ));
    let is_installed = || destination.join("Makefile").is_file();
    if is_installed() {
        return Ok(destination);
    }

    info!("Downloading BridgeStan");
    let attempt = ATTEMPT.fetch_add(1, Ordering::Relaxed);
    let staging = home.join(format!(".download-{}-{attempt}", process::id()));
    fs::create_dir_all(&staging).map_err(failed)?;
    let source = staging.join("bridgestan");
    let installed = pins
        .iter()
        .try_for_each(|pin| {
            let dest = match pin.path {
                "." => source.clone(),
                submodule => source.join(submodule),
            };
            unpack(pin, &dest, &staging, &fetch)
        })
        .and_then(|()| match fs::rename(&source, &destination) {
            // Another process may have installed the same source first.
            Err(e) if !is_installed() => Err(failed(e)),
            _ => Ok(()),
        });
    fs::remove_dir_all(&staging).unwrap_or_default();
    installed?;
    info!("Finished downloading BridgeStan");
    Ok(destination)
}

/// Unpack GitHub's archive of `pin` as the directory `dest`.
fn unpack<R: Read>(
    pin: &Pin,
    dest: &Path,
    staging: &Path,
    fetch: impl Fn(&str) -> Result<R>,
) -> Result<()> {
    let url = format!("{}/archive/{}.tar.gz", pin.repo, pin.commit);
    let unpacked = staging.join(pin.commit);
    unpack_files(Archive::new(GzDecoder::new(fetch(&url)?)), &unpacked)
        .map_err(|e| failed(format!("{url}: {e}")))?;
    // The archive holds one directory, `<repository>-<commit>`. A submodule's
    // directory is in its parent's archive, empty.
    let root = fs::read_dir(&unpacked)
        .map_err(failed)?
        .next()
        .ok_or_else(|| failed(format!("{url}: empty archive")))?
        .map_err(failed)?;
    if dest.is_dir() {
        fs::remove_dir(dest).map_err(failed)?;
    }
    fs::rename(root.path(), dest).map_err(failed)
}

/// Unpack `archive` as the new directory `dest`, with a copy of the linked file
/// in place of each symbolic link, which Windows may not let us create.
fn unpack_files(mut archive: Archive<impl Read>, dest: &Path) -> io::Result<()> {
    fs::create_dir(dest)?;
    let dest = dest.canonicalize()?;
    let mut links = Vec::new();
    for entry in archive.entries()? {
        let mut entry = entry?;
        if !entry.header().entry_type().is_symlink() {
            entry.unpack_in(&dest)?;
        } else if let Some(target) = entry.link_name()? {
            links.push((entry.path()?.into_owned(), target.into_owned()));
        }
    }
    for (link, target) in links {
        let copy = dest.join(&link);
        let file = copy.with_file_name(target).canonicalize()?;
        let is_inside = link.components().all(|c| matches!(c, Component::Normal(_)));
        if !is_inside || !file.starts_with(&dest) {
            let link = link.display();
            return Err(io::Error::other(format!("{link} leaves the archive")));
        }
        fs::copy(file, copy)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::{Compression, write::GzEncoder};
    use std::cell::Cell;
    use std::io::Cursor;

    /// GitHub's archive of the commit in `url`: BridgeStan's holds a Makefile, a
    /// link to it and the submodules' empty directories, the others one file.
    fn archive(url: &str) -> Result<Cursor<Vec<u8>>> {
        let pins = parse_pins(DOGFOOD_SOURCE);
        let pin = pins.iter().find(|pin| url.contains(pin.commit)).unwrap();
        assert_eq!(url, format!("{}/archive/{}.tar.gz", pin.repo, pin.commit));
        let mut tar = tar::Builder::new(GzEncoder::new(Vec::new(), Compression::fast()));
        let mut add = |name: &str, kind: tar::EntryType, data: &[u8]| {
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(kind);
            header.set_mode(0o755);
            header.set_size(data.len() as u64);
            let path = format!("repository-{}/{name}", pin.commit);
            tar.append_data(&mut header, path, data).unwrap();
        };
        if pin.path == "." {
            add("Makefile", tar::EntryType::Regular, pin.commit.as_bytes());
            for submodule in &pins[1..] {
                add(submodule.path, tar::EntryType::Directory, b"");
            }
            add("rust", tar::EntryType::Directory, b"");
            let mut link = tar::Header::new_gnu();
            link.set_entry_type(tar::EntryType::Symlink);
            link.set_size(0);
            let path = format!("repository-{}/rust/Makefile", pin.commit);
            tar.append_link(&mut link, path, "../Makefile").unwrap();
        } else {
            add("source.txt", tar::EntryType::Regular, pin.commit.as_bytes());
        }
        Ok(Cursor::new(tar.into_inner().unwrap().finish().unwrap()))
    }

    fn entries(home: &Path) -> Vec<PathBuf> {
        fs::read_dir(home)
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .collect()
    }

    /// A private home directory, removed when the test ends.
    struct Home(PathBuf);

    impl Home {
        fn new(name: &str) -> Self {
            let home = temp_dir().join(format!("bridgestan-{name}-{}", process::id()));
            fs::create_dir(&home).unwrap();
            Home(home)
        }
    }

    impl Drop for Home {
        fn drop(&mut self) {
            fs::remove_dir_all(&self.0).unwrap_or_default();
        }
    }

    #[test]
    fn pins_name_bridgestan_and_its_submodules() {
        let pins = parse_pins(DOGFOOD_SOURCE);
        let paths: Vec<_> = pins.iter().map(|pin| pin.path).collect();
        assert_eq!(paths, [".", "math", "stan"]);
        for pin in &pins {
            assert!(pin.repo.starts_with("https://github.com/"));
            assert_eq!(pin.commit.len(), 40);
            assert!(pin.commit.bytes().all(|c| c.is_ascii_hexdigit()));
        }
        // A Windows checkout may have converted the line endings.
        let crlf = DOGFOOD_SOURCE.replace('\n', "\r\n");
        assert_eq!(parse_pins(&crlf)[2].commit, pins[2].commit);
    }

    #[test]
    fn source_and_submodules_install_once() {
        let home = Home::new("install");
        let pins = parse_pins(DOGFOOD_SOURCE);
        let requests = Cell::new(0);
        let fetch = |url: &str| {
            requests.set(requests.get() + 1);
            archive(url)
        };
        let path = install(&home.0, &pins, fetch).unwrap();
        let read = |file: &str| fs::read_to_string(path.join(file)).unwrap();
        assert_eq!(read("Makefile"), pins[0].commit);
        assert_eq!(read("rust/Makefile"), pins[0].commit);
        assert!(!path.join("rust/Makefile").is_symlink());
        assert_eq!(read("math/source.txt"), pins[1].commit);
        assert_eq!(read("stan/source.txt"), pins[2].commit);
        assert_eq!(entries(&home.0), [path.clone()]);
        assert_eq!(install(&home.0, &pins, fetch).unwrap(), path);
        assert_eq!(requests.get(), 3);
    }

    #[test]
    fn links_out_of_the_archive_are_refused() {
        let home = Home::new("links");
        fs::write(home.0.join("secret"), "secret").unwrap();
        let mut tar = tar::Builder::new(Vec::new());
        let mut link = tar::Header::new_gnu();
        link.set_entry_type(tar::EntryType::Symlink);
        link.set_size(0);
        tar.append_link(&mut link, "copy", "../secret").unwrap();
        let archive = Archive::new(Cursor::new(tar.into_inner().unwrap()));
        let error = unpack_files(archive, &home.0.join("unpacked")).unwrap_err();
        assert!(error.to_string().contains("copy leaves the archive"));
        assert!(!home.0.join("unpacked/copy").exists());
    }

    #[test]
    fn failed_download_leaves_nothing_behind() {
        let home = Home::new("failure");
        let pins = parse_pins(DOGFOOD_SOURCE);
        let interrupted = |url: &str| {
            if url.contains(pins[2].commit) {
                return Err(failed("interrupted"));
            }
            archive(url)
        };
        let error = install(&home.0, &pins, interrupted).unwrap_err();
        assert!(error.to_string().contains("interrupted"));
        assert!(entries(&home.0).is_empty());

        let corrupt = |_: &str| Ok(Cursor::new(b"not an archive".to_vec()));
        assert!(install(&home.0, &pins, corrupt).is_err());
        assert!(entries(&home.0).is_empty());
    }
}
