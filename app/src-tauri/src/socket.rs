// The assistant's socket: a Unix-domain socket on every platform (Windows 10
// 1803 and later have AF_UNIX through Winsock), in the app's data folder, so
// only this user can reach it. A connection carries JSON lines both ways; one
// thread reads while another writes, so the stream is shared (`Arc`) rather
// than cloned.

use std::io::{self, BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::sync::Arc;

pub const IDENTIFIER: &str = "uk.clavey.sundayloops";

/// The app's data folder, worked out without Tauri (the relay runs without it). Tauri's
/// `app_data_dir` is the same folder.
pub fn data_dir() -> Option<PathBuf> {
    let home = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    #[cfg(target_os = "macos")]
    let base = home("HOME").map(|h| h.join("Library/Application Support"));
    #[cfg(windows)]
    let base = home("APPDATA");
    #[cfg(not(any(target_os = "macos", windows)))]
    let base = home("XDG_DATA_HOME").or_else(|| home("HOME").map(|h| h.join(".local/share")));
    base.map(|b| b.join(IDENTIFIER))
}

/// Where the app listens: SUNDAYLOOPS_SOCKET if set (tests, a second copy), else
/// `assistant.sock` in the data folder.
pub fn socket_path() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("SUNDAYLOOPS_SOCKET").filter(|p| !p.is_empty()) { return Some(PathBuf::from(p)); }
    data_dir().map(|d| d.join("assistant.sock"))
}

pub struct Stream(imp::Stream);

impl Stream {
    pub fn connect(path: &Path) -> io::Result<Stream> { imp::Stream::connect(path).map(Stream) }

    /// Writes one message and its newline.
    pub fn write_line(&self, line: &str) -> io::Result<()> {
        let mut buf = Vec::with_capacity(line.len() + 1);
        buf.extend_from_slice(line.as_bytes());
        buf.push(b'\n');
        self.0.write_all(&buf)
    }

    /// Ends the connection both ways, waking a thread blocked reading it.
    #[allow(dead_code)] // tests
    pub fn shutdown(&self) { self.0.shutdown() }

    /// The lines read from the stream, until it closes.
    pub fn lines(self: &Arc<Self>) -> impl Iterator<Item = String> {
        BufReader::with_capacity(64 * 1024, Reader(self.clone())).lines().map_while(Result::ok)
    }
}

struct Reader(Arc<Stream>);

impl Read for Reader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> { self.0.0.read(buf) }
}

pub struct Listener { inner: imp::Listener, path: PathBuf }

impl Listener {
    /// Listens at `path`, unless another listener answers there already (another copy of
    /// the app). A file left by one that quit is replaced.
    pub fn bind(path: &Path) -> io::Result<Listener> {
        if Stream::connect(path).is_ok() {
            return Err(io::Error::new(io::ErrorKind::AddrInUse, "another SundayLoops is already listening for the assistant"));
        }
        if let Some(dir) = path.parent() { std::fs::create_dir_all(dir)?; }
        let _ = std::fs::remove_file(path);
        let inner = imp::Listener::bind(path)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
        }
        Ok(Listener { inner, path: path.to_path_buf() })
    }

    pub fn accept(&self) -> io::Result<Stream> { self.inner.accept().map(Stream) }
}

impl Drop for Listener {
    fn drop(&mut self) { let _ = std::fs::remove_file(&self.path); }
}

#[cfg(unix)]
mod imp {
    use std::io::{self, Read, Write};
    use std::net::Shutdown;
    use std::os::unix::net::{UnixListener, UnixStream};
    use std::path::Path;

    pub struct Stream(UnixStream);

    impl Stream {
        pub fn connect(path: &Path) -> io::Result<Stream> { UnixStream::connect(path).map(Stream) }
        pub fn read(&self, buf: &mut [u8]) -> io::Result<usize> { (&self.0).read(buf) }
        pub fn write_all(&self, buf: &[u8]) -> io::Result<()> { (&self.0).write_all(buf) }
        pub fn shutdown(&self) { let _ = self.0.shutdown(Shutdown::Both); }
    }

    pub struct Listener(UnixListener);

    impl Listener {
        pub fn bind(path: &Path) -> io::Result<Listener> { UnixListener::bind(path).map(Listener) }
        pub fn accept(&self) -> io::Result<Stream> { self.0.accept().map(|(s, _)| Stream(s)) }
    }
}

#[cfg(windows)]
mod imp {
    use std::io;
    use std::path::Path;
    use std::sync::Once;
    use windows_sys::Win32::Networking::WinSock as ws;

    fn startup() {
        static START: Once = Once::new();
        START.call_once(|| unsafe {
            let mut data: ws::WSADATA = std::mem::zeroed();
            ws::WSAStartup(0x0202, &mut data);
        });
    }

    fn last_error() -> io::Error { io::Error::from_raw_os_error(unsafe { ws::WSAGetLastError() }) }

    /// The address for a path: AF_UNIX, the path as UTF-8, at most 107 bytes.
    fn address(path: &Path) -> io::Result<(ws::SOCKADDR_UN, i32)> {
        let bytes = path.to_str().ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "socket path isn't UTF-8"))?.as_bytes();
        let mut addr: ws::SOCKADDR_UN = unsafe { std::mem::zeroed() };
        if bytes.len() >= addr.sun_path.len() {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "socket path too long"));
        }
        addr.sun_family = ws::AF_UNIX;
        for (d, s) in addr.sun_path.iter_mut().zip(bytes) { *d = *s as _; }
        let len = (std::mem::size_of::<ws::ADDRESS_FAMILY>() + bytes.len() + 1) as i32;
        Ok((addr, len))
    }

    fn new_socket() -> io::Result<ws::SOCKET> {
        startup();
        let s = unsafe { ws::socket(ws::AF_UNIX as i32, ws::SOCK_STREAM, 0) };
        if s == ws::INVALID_SOCKET { Err(last_error()) } else { Ok(s) }
    }

    pub struct Stream(ws::SOCKET);

    // Winsock sockets may be read on one thread and written on another.
    unsafe impl Send for Stream {}
    unsafe impl Sync for Stream {}

    impl Stream {
        pub fn connect(path: &Path) -> io::Result<Stream> {
            let (addr, len) = address(path)?;
            let s = new_socket()?;
            if unsafe { ws::connect(s, &addr as *const _ as *const ws::SOCKADDR, len) } != 0 {
                let e = last_error();
                unsafe { ws::closesocket(s) };
                return Err(e);
            }
            Ok(Stream(s))
        }

        pub fn read(&self, buf: &mut [u8]) -> io::Result<usize> {
            let n = unsafe { ws::recv(self.0, buf.as_mut_ptr(), buf.len().min(i32::MAX as usize) as i32, 0) };
            if n < 0 { Err(last_error()) } else { Ok(n as usize) }
        }

        pub fn write_all(&self, mut buf: &[u8]) -> io::Result<()> {
            while !buf.is_empty() {
                let n = unsafe { ws::send(self.0, buf.as_ptr(), buf.len().min(i32::MAX as usize) as i32, 0) };
                if n <= 0 { return Err(last_error()); }
                buf = &buf[n as usize..];
            }
            Ok(())
        }

        pub fn shutdown(&self) { unsafe { ws::shutdown(self.0, ws::SD_BOTH) }; }
    }

    impl Drop for Stream {
        fn drop(&mut self) { unsafe { ws::closesocket(self.0) }; }
    }

    pub struct Listener(ws::SOCKET);

    unsafe impl Send for Listener {}
    unsafe impl Sync for Listener {}

    impl Listener {
        pub fn bind(path: &Path) -> io::Result<Listener> {
            let (addr, len) = address(path)?;
            let s = new_socket()?;
            let l = Listener(s);
            if unsafe { ws::bind(s, &addr as *const _ as *const ws::SOCKADDR, len) } != 0 { return Err(last_error()); }
            if unsafe { ws::listen(s, 8) } != 0 { return Err(last_error()); }
            Ok(l)
        }

        pub fn accept(&self) -> io::Result<Stream> {
            let s = unsafe { ws::accept(self.0, std::ptr::null_mut(), std::ptr::null_mut()) };
            if s == ws::INVALID_SOCKET { Err(last_error()) } else { Ok(Stream(s)) }
        }
    }

    impl Drop for Listener {
        fn drop(&mut self) { unsafe { ws::closesocket(self.0) }; }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_socket(name: &str) -> PathBuf {
        // Short: socket paths are limited to about 104 bytes.
        std::env::temp_dir().join(format!("sl-{name}-{}.sock", std::process::id()))
    }

    #[test]
    fn lines_both_ways_and_one_listener() {
        let path = temp_socket("lines");
        let listener = Listener::bind(&path).unwrap();
        let server = std::thread::spawn(move || {
            let s = Arc::new(listener.accept().unwrap());
            for line in s.lines() { s.write_line(&format!("echo {line}")).unwrap(); }
            drop(listener);
        });
        let c = Arc::new(Stream::connect(&path).unwrap());
        assert!(Listener::bind(&path).is_err(), "a second listener is refused while the first answers");
        c.write_line("one").unwrap();
        c.write_line(&"x".repeat(300_000)).unwrap();
        let mut lines = c.lines();
        assert_eq!(lines.next().unwrap(), "echo one");
        assert_eq!(lines.next().unwrap().len(), 300_005, "long lines (images) arrive whole");
        c.shutdown();
        server.join().unwrap();
        assert!(!path.exists(), "the socket file goes when the listener does");
    }

    #[cfg(unix)]
    #[test]
    fn only_this_user_can_use_it() {
        use std::os::unix::fs::PermissionsExt;
        let path = temp_socket("perm");
        let _l = Listener::bind(&path).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
    }

    #[test]
    fn a_file_left_behind_is_replaced() {
        let path = temp_socket("stale");
        std::fs::write(&path, "").unwrap();
        let _l = Listener::bind(&path).unwrap();
        assert!(Stream::connect(&path).is_ok());
    }
}
