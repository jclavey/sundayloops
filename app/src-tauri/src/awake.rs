//! Keeps the computer from going to sleep while an export runs: an export of
//! several loops can take longer than the idle sleep time, and sleep stalls the
//! GPU and the encoder part way through. Counted, so overlapping holds are fine;
//! the display may still sleep. Closing a laptop's lid sleeps it whatever we ask.
//!
//! Mac: an IOKit "PreventUserIdleSystemSleep" assertion. Windows: a thread that
//! holds `ES_SYSTEM_REQUIRED` (the state belongs to the thread that set it, and
//! Tauri's commands run on whichever thread is free). An app built on this crate
//! can hold another way instead (`hold_with`): the iPad app keeps its screen on,
//! since iOS suspends an app once its screen locks.

use std::sync::{Mutex, OnceLock};

struct Awake { count: u32, hold: Option<Held> }

type HoldFn = Box<dyn Fn(bool) -> bool + Send + Sync>;
static OTHER: OnceLock<HoldFn> = OnceLock::new();

/// Hold another way, instead of this platform's own: `f(true)` starts holding (and says
/// whether it could), `f(false)` ends it. Set once, before the first hold.
pub fn hold_with(f: impl Fn(bool) -> bool + Send + Sync + 'static) {
    if OTHER.set(Box::new(f)).is_err() { log::warn!("keep-awake: a way to hold was already set"); }
}

/// A hold in progress; dropping it ends it.
enum Held { Own(#[allow(dead_code)] platform::Hold), Other }

impl Held {
    fn start() -> Option<Held> {
        match OTHER.get() {
            Some(f) => f(true).then_some(Held::Other),
            None => platform::Hold::start().map(Held::Own),
        }
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        if let (Held::Other, Some(f)) = (&*self, OTHER.get()) { f(false); }
    }
}

static AWAKE: Mutex<Awake> = Mutex::new(Awake { count: 0, hold: None });

/// `true` starts a hold, `false` ends one; the computer may sleep again once every hold has ended.
#[tauri::command]
pub fn keep_awake(on: bool) {
    let mut a = AWAKE.lock().unwrap_or_else(|e| e.into_inner());
    if on {
        a.count += 1;
        if a.hold.is_none() {
            a.hold = Held::start();
            if a.hold.is_none() { log::warn!("Couldn't keep the computer awake for the export"); }
        }
    } else {
        a.count = a.count.saturating_sub(1);
        if a.count == 0 { a.hold = None; }
    }
}

#[cfg(target_os = "macos")]
mod platform {
    use std::ffi::{c_char, c_void};

    type CFStringRef = *const c_void;
    const UTF8: u32 = 0x0800_0100;      // kCFStringEncodingUTF8
    const LEVEL_ON: u32 = 255;          // kIOPMAssertionLevelOn

    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFStringCreateWithCString(alloc: *const c_void, s: *const c_char, encoding: u32) -> CFStringRef;
        fn CFRelease(cf: *const c_void);
    }
    #[link(name = "IOKit", kind = "framework")]
    unsafe extern "C" {
        fn IOPMAssertionCreateWithName(kind: CFStringRef, level: u32, name: CFStringRef, id: *mut u32) -> i32;
        fn IOPMAssertionRelease(id: u32) -> i32;
    }

    pub struct Hold(u32);

    impl Hold {
        pub fn start() -> Option<Hold> {
            unsafe {
                let kind = CFStringCreateWithCString(std::ptr::null(), c"PreventUserIdleSystemSleep".as_ptr(), UTF8);
                let name = CFStringCreateWithCString(std::ptr::null(), c"SundayLoops is exporting a video".as_ptr(), UTF8);
                let mut id = 0u32;
                let result = if kind.is_null() || name.is_null() { -1 } else { IOPMAssertionCreateWithName(kind, LEVEL_ON, name, &mut id) };
                if !kind.is_null() { CFRelease(kind); }
                if !name.is_null() { CFRelease(name); }
                (result == 0).then_some(Hold(id))
            }
        }
    }

    impl Drop for Hold {
        fn drop(&mut self) { unsafe { IOPMAssertionRelease(self.0); } }
    }
}

#[cfg(windows)]
mod platform {
    use std::sync::mpsc::{channel, Sender};
    use windows_sys::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};

    /// Ends the hold when dropped (the thread sees its channel close).
    pub struct Hold(#[allow(dead_code)] Sender<()>);

    impl Hold {
        pub fn start() -> Option<Hold> {
            let (tx, rx) = channel::<()>();
            let (ok_tx, ok_rx) = channel::<bool>();
            std::thread::Builder::new().name("keep-awake".into()).spawn(move || {
                let ok = unsafe { SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED) } != 0;
                let _ = ok_tx.send(ok);
                let _ = rx.recv();
                unsafe { SetThreadExecutionState(ES_CONTINUOUS); }
            }).ok()?;
            ok_rx.recv().unwrap_or(false).then_some(Hold(tx))
        }
    }
}

#[cfg(not(any(target_os = "macos", windows)))]
mod platform {
    pub struct Hold;
    impl Hold { pub fn start() -> Option<Hold> { Some(Hold) } }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "macos")]
    fn assertions() -> String {
        let out = std::process::Command::new("pmset").args(["-g", "assertions"]).output().expect("pmset");
        String::from_utf8_lossy(&out.stdout).into_owned()
    }

    #[test]
    fn holds_are_counted() {
        keep_awake(true);
        keep_awake(true);
        keep_awake(false);
        assert!(AWAKE.lock().unwrap().hold.is_some(), "one hold left");
        #[cfg(target_os = "macos")]
        assert!(assertions().contains("SundayLoops is exporting"), "the system lists the assertion");
        keep_awake(false);
        assert!(AWAKE.lock().unwrap().hold.is_none());
        #[cfg(target_os = "macos")]
        assert!(!assertions().contains("SundayLoops is exporting"), "and not after it ends");
        keep_awake(false);      // an extra end does nothing
        assert_eq!(AWAKE.lock().unwrap().count, 0);
    }
}
