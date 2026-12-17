// Errors for the page, tagged with what kind of failure they were, so it can
// say what happened in plain words (src/editor/errors.ts) and keep the
// system's own text for Copy Details:
//
//     [disk-full 28] No space left on device (os error 28)
//
// The kind comes from the OS error code, which is the same whatever the
// system's language; then from io::ErrorKind. Errors with no tag are
// "other" to the page.

use std::fmt::Display;
use std::io;
use std::path::Path;

/// The kind of an I/O failure: a word the page knows (errors.ts `FailureKind`).
pub fn kind(e: &io::Error) -> &'static str {
    if let Some(code) = e.raw_os_error() {
        if let Some(k) = os_kind(code) { return k; }
    }
    use io::ErrorKind as K;
    match e.kind() {
        K::PermissionDenied => "permission",
        K::NotFound => "not-found",
        K::StorageFull | K::QuotaExceeded => "disk-full",
        K::ReadOnlyFilesystem => "read-only",
        K::ResourceBusy | K::ExecutableFileBusy => "in-use",
        K::InvalidFilename => "name-too-long",
        _ => "other",
    }
}

#[cfg(windows)]
fn os_kind(code: i32) -> Option<&'static str> {
    Some(match code {
        5 => "permission",                    // ERROR_ACCESS_DENIED
        32 | 33 => "in-use",                  // sharing and lock violations
        39 | 112 => "disk-full",              // ERROR_HANDLE_DISK_FULL, ERROR_DISK_FULL
        2 | 3 | 15 | 21 | 53 | 64 | 67 | 1167 => "not-found", // file, path, drive, device not ready, network path gone
        19 => "read-only",                    // ERROR_WRITE_PROTECT
        206 => "name-too-long",               // ERROR_FILENAME_EXCED_RANGE
        362..=399 => "cloud",                 // cloud file provider errors (OneDrive files kept online only)
        _ => return None,
    })
}

#[cfg(unix)]
fn os_kind(code: i32) -> Option<&'static str> {
    #[cfg(target_os = "macos")]
    const NAME_TOO_LONG: i32 = 63;
    #[cfg(not(target_os = "macos"))]
    const NAME_TOO_LONG: i32 = 36;
    #[cfg(target_os = "macos")]
    const QUOTA: i32 = 69;
    #[cfg(not(target_os = "macos"))]
    const QUOTA: i32 = 122;
    Some(match code {
        1 | 13 => "permission",               // EPERM, EACCES
        16 | 26 => "in-use",                  // EBUSY, ETXTBSY
        28 => "disk-full",                    // ENOSPC
        c if c == QUOTA => "disk-full",       // EDQUOT
        2 | 6 => "not-found",                 // ENOENT, ENXIO (a drive that's gone)
        30 => "read-only",                    // EROFS
        c if c == NAME_TOO_LONG => "name-too-long",
        _ => return None,
    })
}

/// `detail` tagged with `kind` (and the OS code, if any).
pub fn tag(kind: &str, os: Option<i32>, detail: impl Display) -> String {
    match os {
        Some(code) => format!("[{kind} {code}] {detail}"),
        None => format!("[{kind}] {detail}"),
    }
}

pub fn io(e: &io::Error) -> String { tag(kind(e), e.raw_os_error(), e) }

/// Any error, tagged when it's (or wraps) an I/O error; a zip that can't be
/// read as one is "damaged".
pub fn err<E: Display + 'static>(e: E) -> String {
    let any = &e as &dyn std::any::Any;
    if let Some(i) = any.downcast_ref::<io::Error>() { return io(i); }
    if let Some(z) = any.downcast_ref::<zip::result::ZipError>() {
        return match z {
            zip::result::ZipError::Io(i) => io(i),
            _ => tag("damaged", None, z),
        };
    }
    e.to_string()
}

/// Renames `tmp` over `dest`, removing `tmp` if that fails. Failing to replace
/// a file that's there, in a folder `tmp` was just written to, means another
/// app has it open (Windows refuses to replace an open file, often with
/// "access denied": ProPresenter playing the old video, OneDrive syncing).
pub fn replace(tmp: &Path, dest: &Path) -> Result<(), String> {
    std::fs::rename(tmp, dest).map_err(|e| {
        let _ = std::fs::remove_file(tmp);
        let k = kind(&e);
        if dest.exists() && (k == "permission" || k == "in-use") { tag("in-use", e.raw_os_error(), &e) } else { io(&e) }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tags_by_os_code_then_kind() {
        #[cfg(unix)]
        {
            assert_eq!(kind(&io::Error::from_raw_os_error(28)), "disk-full");
            assert_eq!(kind(&io::Error::from_raw_os_error(13)), "permission");
            assert_eq!(kind(&io::Error::from_raw_os_error(30)), "read-only");
        }
        #[cfg(windows)]
        {
            assert_eq!(kind(&io::Error::from_raw_os_error(112)), "disk-full");
            assert_eq!(kind(&io::Error::from_raw_os_error(32)), "in-use");
            assert_eq!(kind(&io::Error::from_raw_os_error(380)), "cloud");
        }
        assert_eq!(kind(&io::Error::new(io::ErrorKind::NotFound, "x")), "not-found");
        assert_eq!(kind(&io::Error::other("x")), "other");
        assert!(io(&io::Error::from_raw_os_error(2)).starts_with("[not-found 2] "));
        assert_eq!(err("plain"), "plain");
        assert_eq!(err(zip::result::ZipError::FileNotFound), "[damaged] specified file not found in archive");
    }

    #[test]
    fn a_missing_file_tags_not_found() {
        let e = std::fs::read("/no/such/file/here").unwrap_err();
        assert!(io(&e).starts_with("[not-found"), "{}", io(&e));
    }

    #[cfg(unix)]
    #[test]
    fn a_read_only_folder_tags_permission() {
        use std::os::unix::fs::PermissionsExt;
        let dir = std::env::temp_dir().join(format!("sl-failure-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o555)).unwrap();
        let e = std::fs::write(dir.join("x"), b"x").unwrap_err();
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o755)).unwrap();
        let _ = std::fs::remove_dir_all(&dir);
        assert!(io(&e).starts_with("[permission 13]"), "{}", io(&e));
    }
}
