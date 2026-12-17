// Which files the page may read and write through the file commands: the
// files the user picked in a dialog here (and the `assets/` folder beside a
// picked project JSON), the app's own data and cache folders (the untitled
// project and the working folders), and the example projects. Anything else
// is refused with an error, so a mistake in the page (or anything injected
// into it) can't touch the rest of the disk.
//
// The dialogs run here, not in the page, so only a path the user chose gets
// in. Picked files are remembered in the app's data folder (the most recent
// few), so the last project reopens after a restart. In check mode the
// folders and files named in SUNDAYLOOPS_ARGS are allowed too: they come from
// the environment, not the page.

use std::path::{Component, Path, PathBuf};
use std::sync::Mutex;

const REMEMBERED: usize = 100;
const STORE_NAME: &str = "picked-files.json";

#[derive(Default)]
pub struct Scope {
    files: Mutex<Vec<PathBuf>>,
    folders: Mutex<Vec<PathBuf>>,
    store: Option<PathBuf>,
}

/// An absolute path with no `..` (Windows' `\\?\` prefix removed), or None.
pub fn normalized(p: &Path) -> Option<PathBuf> {
    let p = crate::files::plain(p.to_path_buf());
    if !p.is_absolute() || p.components().any(|c| matches!(c, Component::ParentDir)) { return None; }
    Some(p.components().filter(|c| !matches!(c, Component::CurDir)).collect())
}

impl Scope {
    /// A scope over the given folders, remembering picked files in `store` (if any) and reading back those it has.
    pub fn new(folders: Vec<PathBuf>, store: Option<PathBuf>) -> Self {
        let scope = Scope { store, ..Default::default() };
        for f in folders { scope.allow_folder(&f); }
        let remembered: Vec<PathBuf> = scope.store.as_ref()
            .and_then(|s| std::fs::read_to_string(s).ok())
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        for f in remembered { scope.add_file(&f); }
        scope
    }

    pub fn allow_folder(&self, folder: &Path) {
        if let Some(f) = normalized(folder) { self.folders.lock().unwrap().push(f); }
    }

    /// Allows a file (and, for project JSON, the assets folder beside it), without remembering it.
    pub fn add_file(&self, file: &Path) -> Option<PathBuf> {
        let f = normalized(file)?;
        let mut files = self.files.lock().unwrap();
        files.retain(|x| x != &f);
        files.push(f.clone());
        let excess = files.len().saturating_sub(REMEMBERED);
        files.drain(..excess);
        drop(files);
        if f.extension().is_some_and(|e| e.eq_ignore_ascii_case("json"))
            && let Some(parent) = f.parent() { self.allow_folder(&parent.join("assets")); }
        Some(f)
    }

    /// Allows a file the user picked, and remembers it for the next launch.
    pub fn allow_picked(&self, file: &Path) -> Option<PathBuf> {
        let f = self.add_file(file)?;
        if let Some(store) = &self.store {
            let files = self.files.lock().unwrap().clone();
            if let Ok(json) = serde_json::to_string(&files) {
                if let Some(dir) = store.parent() { let _ = std::fs::create_dir_all(dir); }
                let _ = std::fs::write(store, json);
            }
        }
        Some(f)
    }

    pub fn allows(&self, path: &Path) -> bool {
        let Some(p) = normalized(path) else { return false };
        self.files.lock().unwrap().contains(&p) || self.folders.lock().unwrap().iter().any(|f| p.starts_with(f))
    }

    /// Ok if allowed, else the error the page shows.
    pub fn check(&self, path: impl AsRef<Path>) -> Result<(), String> {
        let path = path.as_ref();
        if self.allows(path) { Ok(()) } else {
            Err(crate::failure::tag("outside-scope", None, format!("{} is outside the files SundayLoops may use (open or save it with the app first)", path.display())))
        }
    }
}

pub fn store_path(data_dir: &Path) -> PathBuf { data_dir.join(STORE_NAME) }

/// The paths named in check mode's arguments (query-string form; lists separated by commas).
pub fn check_mode_paths(args: &str) -> Vec<PathBuf> {
    args.split('&').filter_map(|kv| kv.split_once('=')).flat_map(|(_, v)| {
        crate::files::percent_decode(v).split(',').map(PathBuf::from).collect::<Vec<_>>()
    }).filter(|p| p.is_absolute()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn root() -> PathBuf { if cfg!(windows) { PathBuf::from(r"C:\Users\me") } else { PathBuf::from("/Users/me") } }

    #[test]
    fn refuses_what_was_not_allowed() {
        let data = root().join("Library/App");
        let scope = Scope::new(vec![data.clone()], None);
        assert!(scope.allows(&data.join("Untitled.sundayloop")));
        assert!(scope.allows(&data.join("Open/a-1/assets/star.png")));
        assert!(!scope.allows(&root().join("Library/Other/file")));
        assert!(!scope.allows(&data.join("../Other/file")), "no way out with ..");
        assert!(!scope.allows(Path::new("relative/file")));
        assert!(scope.check(root().join(".ssh/id_rsa")).is_err());
    }

    #[test]
    fn picked_files_and_their_json_assets() {
        let scope = Scope::new(vec![], None);
        let project = root().join("Documents/Advent.sundayloop");
        let json = root().join("Documents/old/Advent.json");
        scope.allow_picked(&project);
        scope.allow_picked(&json);
        assert!(scope.allows(&project));
        assert!(!scope.allows(&root().join("Documents/Other.sundayloop")), "only the file, not its folder");
        assert!(scope.allows(&root().join("Documents/old/assets/star.png")), "a JSON project's images");
        assert!(!scope.allows(&root().join("Documents/old/notes.txt")));
        assert!(!scope.allows(&root().join("Documents/assets/star.png")), "only beside JSON");
    }

    #[test]
    fn remembers_picked_files_between_launches() {
        let dir = std::env::temp_dir().join(format!("sundayloops-scope-test-{}", std::process::id()));
        let store = store_path(&dir);
        let file = root().join("Documents/Advent.sundayloop");
        Scope::new(vec![], Some(store.clone())).allow_picked(&file);
        assert!(Scope::new(vec![], Some(store)).allows(&file));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn keeps_only_the_most_recent() {
        let scope = Scope::new(vec![], None);
        for i in 0..REMEMBERED + 5 { scope.allow_picked(&root().join(format!("p{i}.sundayloop"))); }
        assert!(!scope.allows(&root().join("p0.sundayloop")));
        assert!(scope.allows(&root().join(format!("p{}.sundayloop", REMEMBERED + 4))));
    }

    #[test]
    fn check_mode_arguments() {
        let out = root().join("out");
        let args = format!("out={}&projects={},{}&heights=540,1080", out.display(), root().join("a.json").display(), root().join("b.json").display());
        let paths = check_mode_paths(&args);
        assert_eq!(paths, vec![out, root().join("a.json"), root().join("b.json")]);
    }
}
