//! On the Mac, a Quit from outside the window (the Dock, logging out) goes
//! straight to `applicationWillTerminate:` in Tauri's window library, with no
//! event the page could stop. This adds `applicationShouldTerminate:` to its
//! app delegate: the quit is cancelled and the page is asked (`quit-requested`),
//! which offers to save and then quits through `quit`, allowed past here.

use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};

use objc2::runtime::{AnyClass, AnyObject, Imp, Sel};
use objc2::{class, msg_send, sel};
use tauri::{Emitter, Manager};

static APP: OnceLock<tauri::AppHandle> = OnceLock::new();
static ALLOWED: AtomicBool = AtomicBool::new(false);

const TERMINATE_CANCEL: usize = 0;
const TERMINATE_NOW: usize = 1;

/// The page has agreed (or there's nothing to ask about): the next quit goes ahead.
pub fn allow() { ALLOWED.store(true, Ordering::SeqCst); }

extern "C-unwind" fn should_terminate(_this: *mut AnyObject, _cmd: Sel, _sender: *mut AnyObject) -> usize {
    if ALLOWED.load(Ordering::SeqCst) { return TERMINATE_NOW; }
    match APP.get().and_then(|app| app.get_webview_window("main")) {
        Some(window) if window.emit("quit-requested", ()).is_ok() => TERMINATE_CANCEL,
        _ => TERMINATE_NOW,
    }
}

pub fn install(app: tauri::AppHandle) {
    let _ = APP.set(app);
    unsafe {
        let ns_app: *mut AnyObject = msg_send![class!(NSApplication), sharedApplication];
        let delegate: *mut AnyObject = msg_send![ns_app, delegate];
        let Some(delegate) = delegate.as_ref() else { return };
        let cls = delegate.class() as *const AnyClass as *mut AnyClass;
        let imp: Imp = std::mem::transmute(should_terminate as extern "C-unwind" fn(*mut AnyObject, Sel, *mut AnyObject) -> usize);
        // NSApplicationTerminateReply (NSUInteger), self, _cmd, sender.
        objc2::ffi::class_addMethod(cls, sel!(applicationShouldTerminate:), imp, c"Q@:@".as_ptr());
    }
}
