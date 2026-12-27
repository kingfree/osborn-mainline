//! osborn-ripple: minimal native Wayland overlay that draws a click ripple at
//! every touchscreen tap (replaces the quickshell overlay + python touchd).
//! Uses wl_shm + wlr-layer-shell (overlay, click-through); reads the touch
//! evdev directly and maps raw coordinates with hyprctl's focused monitor
//! geometry/rotation (same formula as the old osborn-touchd).

use std::ffi::CString;
use std::fs;
use std::io::Read;
use std::os::fd::{AsRawFd, BorrowedFd, RawFd};
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, Instant};

use wayland_client::protocol::{
    wl_buffer::WlBuffer,
    wl_compositor::WlCompositor,
    wl_output::{self, WlOutput},
    wl_region::WlRegion,
    wl_shm::{self, WlShm},
    wl_shm_pool::WlShmPool,
    wl_surface::WlSurface,
};
use wayland_client::protocol::wl_registry::WlRegistry;
use wayland_client::{
    delegate_noop,
    globals::{registry_queue_init, GlobalList, GlobalListContents},
    Connection, Dispatch, Proxy, QueueHandle,
};
use wayland_protocols_wlr::layer_shell::v1::client::{
    zwlr_layer_shell_v1::{Layer, ZwlrLayerShellV1},
    zwlr_layer_surface_v1::{Anchor, Event as LayerSurfaceEvent, KeyboardInteractivity, ZwlrLayerSurfaceV1},
};

const EV_SYN: u16 = 0;
const EV_ABS: u16 = 3;
const ABS_MT_SLOT: u16 = 0x2f;
const ABS_MT_POSITION_X: u16 = 0x35;
const ABS_MT_POSITION_Y: u16 = 0x36;
const ABS_MT_TRACKING_ID: u16 = 0x39;
const SYN_REPORT: u16 = 0;
const EVENT_SIZE: usize = 24; // struct input_event on 64-bit

const RING_DUR: f64 = 0.420;
const DOT_DUR: f64 = 0.280;
const LIFE: f64 = 0.440;

#[derive(Clone, Copy)]
struct Rect {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
}
impl Rect {
    fn union(a: Option<Rect>, b: Option<Rect>) -> Option<Rect> {
        match (a, b) {
            (None, x) | (x, None) => x,
            (Some(a), Some(b)) => Some(Rect { x0: a.x0.min(b.x0), y0: a.y0.min(b.y0), x1: a.x1.max(b.x1), y1: a.y1.max(b.y1) }),
        }
    }
    fn clip(self, w: i32, h: i32) -> Option<Rect> {
        let r = Rect { x0: self.x0.max(0), y0: self.y0.max(0), x1: self.x1.min(w), y1: self.y1.min(h) };
        if r.x0 < r.x1 && r.y0 < r.y1 { Some(r) } else { None }
    }
}

struct Ripple {
    born: Instant,
    x: f64, // logical surface coordinates
    y: f64,
}

struct Buffer {
    wl: WlBuffer,
    ptr: *mut u8,
    len: usize,
    w: i32,
    h: i32,
}

struct OutputState {
    scale: i32,
}

struct App {
    compositor: WlCompositor,
    shm: WlShm,
    layer_shell: ZwlrLayerShellV1,
    surface: WlSurface,
    layer_surface: ZwlrLayerSurfaceV1,
    output: WlOutput,
    width: i32,  // logical
    height: i32,
    configured: bool,
    buf: Option<Buffer>,
    scale: i32,
    ripples: Vec<Ripple>,
    last_dirty: Option<Rect>,
    accent: [u8; 3],
    color_checked: Instant,
    mon: Option<Monitor>,
    mon_checked: Option<Instant>,
    last_tap: Option<Instant>,
}

#[derive(Clone, Copy, Debug)]
struct Monitor {
    lw: f64,
    lh: f64,
    transform: i32,
}

struct Device {
    path: PathBuf,
    file: fs::File,
    min_x: i32,
    max_x: i32,
    min_y: i32,
    max_y: i32,
    slot: i32,
    xs: std::collections::HashMap<i32, i32>,
    ys: std::collections::HashMap<i32, i32>,
    pending: std::collections::HashSet<i32>,
}

impl Dispatch<WlOutput, ()> for App {
    fn event(state: &mut Self, _proxy: &WlOutput, event: <WlOutput as Proxy>::Event, _data: &(), _conn: &Connection, _qh: &QueueHandle<Self>) {
        if let wl_output::Event::Scale { factor } = event {
            if factor > 0 && factor != state.scale {
                state.scale = factor;
                state.buf = None; // recreate at new scale
                eprintln!("osborn-ripple: output scale -> {}", factor);
            }
        }
    }
}

impl Dispatch<ZwlrLayerSurfaceV1, ()> for App {
    fn event(state: &mut Self, proxy: &ZwlrLayerSurfaceV1, event: <ZwlrLayerSurfaceV1 as Proxy>::Event, _data: &(), _conn: &Connection, _qh: &QueueHandle<Self>) {
        match event {
            LayerSurfaceEvent::Configure { serial, width, height } => {
                proxy.ack_configure(serial);
                let (w, h) = (width as i32, height as i32);
                if w > 0 && h > 0 {
                    if !state.configured || w != state.width || h != state.height {
                        state.width = w;
                        state.height = h;
                        state.configured = true;
                        state.buf = None;
                        state.last_dirty = None;
                        state.ripples.clear();
                    }
                }
            }
            LayerSurfaceEvent::Closed => std::process::exit(0),
            _ => {}
        }
    }
}

impl Dispatch<WlRegistry, GlobalListContents> for App {
    fn event(_state: &mut Self, _proxy: &WlRegistry, _event: <WlRegistry as Proxy>::Event, _data: &GlobalListContents, _conn: &Connection, _qh: &QueueHandle<Self>) {}
}

delegate_noop!(App: ignore WlBuffer);
delegate_noop!(App: ignore WlRegion);
delegate_noop!(App: ignore WlShmPool);
delegate_noop!(App: ignore ZwlrLayerShellV1);
delegate_noop!(App: ignore WlCompositor);
delegate_noop!(App: ignore WlShm);
delegate_noop!(App: ignore WlSurface);

fn read_accent() -> [u8; 3] {
    let home = std::env::var("HOME").unwrap_or_else(|_| "/home/osborn".into());
    let p = format!("{}/.local/state/omarchy/current/theme/colors.toml", home);
    let mut accent: Option<[u8; 3]> = None;
    let mut blue: Option<[u8; 3]> = None;
    if let Ok(s) = fs::read_to_string(p) {
        for line in s.lines() {
            let line = line.trim();
            if line.starts_with('#') { continue; }
            if let Some(eq) = line.find('=') {
                let k = line[..eq].trim();
                let mut v = line[eq + 1..].trim().trim_matches('"').trim();
                if let Some(stripped) = v.strip_prefix('#') { v = stripped; }
                if v.len() == 6 && v.chars().all(|c| c.is_ascii_hexdigit()) {
                    let r = u8::from_str_radix(&v[0..2], 16).unwrap_or(0);
                    let g = u8::from_str_radix(&v[2..4], 16).unwrap_or(0);
                    let b = u8::from_str_radix(&v[4..6], 16).unwrap_or(0);
                    if k == "accent" { accent = Some([r, g, b]); break; }
                    if k == "blue" { blue = Some([r, g, b]); }
                }
            }
        }
    }
    accent.or(blue).unwrap_or([0x7a, 0xa2, 0xf7])
}

fn json_num(s: &str, key: &str) -> Option<f64> {
    let pat = format!("\"{}\"", key);
    let i = s.find(&pat)?;
    let rest = &s[i + pat.len()..];
    let colon = rest.find(':')?;
    let rest = rest[colon + 1..].trim_start();
    let end = rest.find(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-' || c == 'e' || c == 'E' || c == '+')).unwrap_or(rest.len());
    rest[..end].parse::<f64>().ok()
}

fn query_monitor() -> Option<Monitor> {
    let out = Command::new("hyprctl").args(["monitors", "-j"]).output().ok()?;
    if !out.status.success() { return None; }
    let s = String::from_utf8_lossy(&out.stdout);
    // split top-level {...} objects (monitor JSON contains nested objects)
    let mut objs: Vec<String> = Vec::new();
    let mut depth = 0i32;
    let mut start = 0usize;
    for (i, ch) in s.char_indices() {
        match ch {
            '{' => { if depth == 0 { start = i; } depth += 1; }
            '}' => { depth -= 1; if depth == 0 && i >= start { objs.push(s[start..=i].to_string()); } }
            _ => {}
        }
    }
    let mut chosen: Option<&str> = None;
    for o in &objs {
        if o.contains("\"focused\": true") || o.contains("\"focused\":true") { chosen = Some(o.as_str()); break; }
    }
    let obj = chosen.or_else(|| objs.first().map(|x| x.as_str()))?;
    let width = json_num(obj, "width")?;
    let height = json_num(obj, "height")?;
    let scale = json_num(obj, "scale").unwrap_or(1.0).max(1.0);
    let transform = json_num(obj, "transform").unwrap_or(0.0) as i32 & 3;
    let (mut lw, mut lh) = (width / scale, height / scale);
    if transform == 1 || transform == 3 {
        std::mem::swap(&mut lw, &mut lh);
    }
    Some(Monitor { lw, lh, transform })
}

fn logical_coords(rx: i32, ry: i32, min_x: i32, max_x: i32, min_y: i32, max_y: i32, mon: Monitor) -> (i32, i32) {
    let nx = ((rx - min_x) as f64 / (max_x - min_x).max(1) as f64).clamp(0.0, 1.0);
    let ny = ((ry - min_y) as f64 / (max_y - min_y).max(1) as f64).clamp(0.0, 1.0);
    let tt = (4 - mon.transform) & 3;
    let (ox, oy) = match tt {
        0 => (nx, ny),
        1 => (1.0 - ny, nx),
        2 => (1.0 - nx, 1.0 - ny),
        _ => (ny, 1.0 - nx),
    };
    let lx = (ox * mon.lw).clamp(0.0, (mon.lw - 1.0).max(0.0)).round() as i32;
    let ly = (oy * mon.lh).clamp(0.0, (mon.lh - 1.0).max(0.0)).round() as i32;
    (lx, ly)
}

fn ioctl_abs_range(fd: RawFd, code: u16, fallback: (i32, i32)) -> (i32, i32) {
    // EVIOCGABS(code) = _IOR('E', 0x40 + code, struct input_absinfo) = 0x80184540 + code
    let mut buf = [0i32; 6];
    let req = 0x80184540u64 + code as u64;
    let r = unsafe { libc::ioctl(fd, req as _, buf.as_mut_ptr()) };
    if r == 0 && buf[2] > buf[1] { (buf[1], buf[2]) } else { fallback }
}

fn device_name(fd: RawFd) -> String {
    let mut buf = [0u8; 256];
    let req = 0x81004506u64; // EVIOCGNAME(256) = _IOC(_IOC_READ, 'E', 0x06, 256)
    let r = unsafe { libc::ioctl(fd, req as _, buf.as_mut_ptr()) };
    if r <= 0 { return String::new(); }
    let n = (r as usize).min(buf.len());
    String::from_utf8_lossy(&buf[..n]).trim_matches(char::from(0)).to_string()
}

fn scan_devices(devs: &mut Vec<Device>) {
    let names = ["Synaptics OSBORN", "osborn-test-touch"];
    let mut found: Vec<PathBuf> = Vec::new();
    if let Ok(rd) = fs::read_dir("/dev/input") {
        for e in rd.flatten() {
            let name = e.file_name();
            if !name.to_string_lossy().starts_with("event") { continue; }
            let path = e.path();
            if let Ok(f) = fs::OpenOptions::new().read(true).custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC).open(&path) {
                let nm = device_name(f.as_raw_fd());
                if names.iter().any(|n| nm.contains(n)) {
                    let (min_x, max_x) = ioctl_abs_range(f.as_raw_fd(), ABS_MT_POSITION_X, (0, 1079));
                    let (min_y, max_y) = ioctl_abs_range(f.as_raw_fd(), ABS_MT_POSITION_Y, (0, 2159));
                    found.push(path.clone());
                    if !devs.iter().any(|d| d.path == path) {
                        eprintln!("osborn-ripple: opened {} ({}) x={}..{} y={}..{}", path.display(), nm, min_x, max_x, min_y, max_y);
                        devs.push(Device {
                            path, file: f, min_x, max_x, min_y, max_y, slot: 0,
                            xs: Default::default(), ys: Default::default(), pending: Default::default(),
                        });
                    }
                }
            }
        }
    }
    devs.retain(|d| found.contains(&d.path));
}

fn parse_events(dev: &mut Device, data: &[u8]) -> Vec<(i32, i32)> {
    // returns raw (x, y) taps from this chunk (SYN_REPORT boundaries)
    let mut out = Vec::new();
    for chunk in data.chunks_exact(EVENT_SIZE) {
        let typ = u16::from_ne_bytes([chunk[16], chunk[17]]);
        let code = u16::from_ne_bytes([chunk[18], chunk[19]]);
        let val = i32::from_ne_bytes([chunk[20], chunk[21], chunk[22], chunk[23]]);
        if typ == EV_ABS {
            match code {
                ABS_MT_SLOT => dev.slot = val,
                ABS_MT_TRACKING_ID => {
                    if val >= 0 { dev.pending.insert(dev.slot); } else { dev.pending.remove(&dev.slot); }
                }
                ABS_MT_POSITION_X => { dev.xs.insert(dev.slot, val); }
                ABS_MT_POSITION_Y => { dev.ys.insert(dev.slot, val); }
                _ => {}
            }
        } else if typ == EV_SYN && code == SYN_REPORT && !dev.pending.is_empty() {
            let slots: Vec<i32> = dev.pending.drain().collect();
            for s in slots {
                if let (Some(&x), Some(&y)) = (dev.xs.get(&s), dev.ys.get(&s)) {
                    out.push((x, y));
                }
            }
        }
    }
    out
}

impl App {
    fn ensure_buffer(&mut self, qh: &QueueHandle<Self>) {
        if self.buf.is_some() || !self.configured { return; }
        let s = self.scale.max(1);
        let w = self.width * s;
        let h = self.height * s;
        if w <= 0 || h <= 0 { return; }
        let stride = w * 4;
        let len = (stride as usize) * (h as usize);
        let name = CString::new("osborn-ripple").unwrap();
        let fd = unsafe { libc::memfd_create(name.as_ptr(), libc::MFD_CLOEXEC) };
        if fd < 0 { eprintln!("osborn-ripple: memfd_create failed"); return; }
        unsafe { libc::ftruncate(fd, len as i64); }
        let ptr = unsafe { libc::mmap(std::ptr::null_mut(), len, libc::PROT_READ | libc::PROT_WRITE, libc::MAP_SHARED, fd, 0) };
        if ptr == libc::MAP_FAILED { unsafe { libc::close(fd); } eprintln!("osborn-ripple: mmap failed"); return; }
        let bfd = unsafe { BorrowedFd::borrow_raw(fd) };
        let pool = self.shm.create_pool(bfd, len as i32, qh, ());
        let wl = pool.create_buffer(0, w, h, stride, wl_shm::Format::Argb8888, qh, ());
        pool.destroy();
        unsafe { libc::close(fd); }
        self.surface.set_buffer_scale(s);
        self.buf = Some(Buffer { wl, ptr: ptr as *mut u8, len, w, h });
        eprintln!("osborn-ripple: buffer {}x{} (logical {}x{} scale {})", w, h, self.width, self.height, s);
    }

    fn add_tap(&mut self, raw_x: i32, raw_y: i32, min_x: i32, max_x: i32, min_y: i32, max_y: i32) {
        let now = Instant::now();
        if let Some(last) = self.last_tap {
            if now.duration_since(last) < Duration::from_millis(30) { return; }
        }
        self.last_tap = Some(now);
        if self.mon_checked.map_or(true, |t| now.duration_since(t) > Duration::from_secs(1)) {
            if let Some(m) = query_monitor() { self.mon = Some(m); }
            self.mon_checked = Some(now);
        }
        let Some(mon) = self.mon else { return; };
        let (lx, ly) = logical_coords(raw_x, raw_y, min_x, max_x, min_y, max_y, mon);
        eprintln!("osborn-ripple: tap logical {},{}", lx, ly);
        self.ripples.push(Ripple { born: now, x: lx as f64, y: ly as f64 });
        if self.ripples.len() > 16 { self.ripples.remove(0); }
    }

    fn render(&mut self, qh: &QueueHandle<Self>) -> bool {
        // returns true if a frame was committed -> flush needed
        let now = Instant::now();
        let active: Vec<(Instant, f64, f64)> = self.ripples.iter()
            .filter(|r| now.duration_since(r.born).as_secs_f64() < LIFE)
            .map(|r| (r.born, r.x, r.y))
            .collect();
        if active.is_empty() && self.last_dirty.is_none() {
            self.ripples.clear();
            return false;
        }
        self.ensure_buffer(qh);
        let Some(buf) = self.buf.as_ref() else { return false; };
        let (bw, bh) = (buf.w, buf.h);
        let s = self.scale.max(1) as f64;
        // compute new dirty union
        let mut new_dirty: Option<Rect> = None;
        let half = (23.0 * 1.6 * s + 2.0).ceil() as i32;
        for (_, x, y) in &active {
            let cx = (x * s).round() as i32;
            let cy = (y * s).round() as i32;
            let rect = Rect { x0: cx - half, y0: cy - half, x1: cx + half + 1, y1: cy + half + 1 };
            new_dirty = Rect::union(new_dirty, rect.clip(bw, bh));
        }
        let clear_rect = Rect::union(self.last_dirty, new_dirty);
        let Some(clear) = clear_rect else { self.ripples.clear(); self.last_dirty = None; return false; };
        let buf = self.buf.as_ref().unwrap();
        // clear
        let stride = buf.w as usize * 4;
        for y in clear.y0..clear.y1 {
            let off = y as usize * stride + clear.x0 as usize * 4;
            unsafe { std::ptr::write_bytes(buf.ptr.add(off), 0, (clear.x1 - clear.x0) as usize * 4); }
        }
        // draw ripples (only pixels inside new_dirty clip, each ripple loops its own bbox)
        let ac = [self.accent[0] as f64 / 255.0, self.accent[1] as f64 / 255.0, self.accent[2] as f64 / 255.0];
        let buf = self.buf.as_ref().unwrap();
        for (born, x, y) in &active {
            let t = now.duration_since(*born).as_secs_f64();
            let cx = x * s;
            let cy = y * s;
            // ring
            let rp = (t / RING_DUR).clamp(0.0, 1.0);
            let ease = 1.0 - (1.0 - rp).powi(3);
            let sc = 0.45 + 1.15 * ease;
            let ring_op = 0.95 * (1.0 - ease);
            let outer_r = 23.0 * sc * s;
            let inner_r = 20.0 * sc * s;
            // dot
            let dp = (t / DOT_DUR).clamp(0.0, 1.0);
            let dot_op = 0.85 * (1.0 - dp);
            let dot_r = 7.0 * s;
            let bhalf = half;
            let bxx0 = ((cx.round() as i32) - bhalf).max(0);
            let bxx1 = ((cx.round() as i32) + bhalf + 1).min(bw);
            let byy0 = ((cy.round() as i32) - bhalf).max(0);
            let byy1 = ((cy.round() as i32) + bhalf + 1).min(bh);
            for y in byy0..byy1 {
                let dy = y as f64 + 0.5 - cy;
                for x in bxx0..bxx1 {
                    let dx = x as f64 + 0.5 - cx;
                    let d2 = dx * dx + dy * dy;
                    let d = d2.sqrt();
                    let mut sa = 0.0f64;
                    if ring_op > 0.001 && d < outer_r + 1.0 && d > inner_r - 1.0 {
                        let a = (outer_r - d + 0.5).clamp(0.0, 1.0) * (d - inner_r + 0.5).clamp(0.0, 1.0);
                        sa = a * ring_op;
                    }
                    if dot_op > 0.001 && d < dot_r + 1.0 {
                        let a = (dot_r - d + 0.5).clamp(0.0, 1.0) * dot_op;
                        // dot over ring
                        let da = 1.0 - a;
                        sa = a + sa * da;
                    }
                    if sa <= 0.0 { continue; }
                    // source is same accent color; combined alpha sa (premultiplied)
                    let off = y as usize * stride + x as usize * 4;
                    let dst = unsafe { std::ptr::read_unaligned(buf.ptr.add(off) as *const u32) };
                    let dr = ((dst >> 16) & 0xff) as f64;
                    let dg = ((dst >> 8) & 0xff) as f64;
                    let db = (dst & 0xff) as f64;
                    let da = ((dst >> 24) & 0xff) as f64 / 255.0;
                    let inv = 1.0 - sa;
                    let or = (ac[0] * 255.0 * sa + dr * inv).min(255.0) as u32;
                    let og = (ac[1] * 255.0 * sa + dg * inv).min(255.0) as u32;
                    let ob = (ac[2] * 255.0 * sa + db * inv).min(255.0) as u32;
                    let oa = ((sa + da * inv).min(1.0) * 255.0) as u32;
                    let out = (oa << 24) | (or << 16) | (og << 8) | ob;
                    unsafe { std::ptr::write_unaligned(buf.ptr.add(off) as *mut u32, out); }
                }
            }
        }
        let buf = self.buf.as_ref().unwrap();
        self.surface.attach(Some(&buf.wl), 0, 0);
        self.surface.damage_buffer(clear.x0, clear.y0, clear.x1 - clear.x0, clear.y1 - clear.y0);
        self.surface.commit();
        self.last_dirty = new_dirty;
        if active.is_empty() { self.ripples.clear(); }
        true
    }

    fn next_timeout_ms(&self) -> i32 {
        let now = Instant::now();
        let active: Vec<&Ripple> = self.ripples.iter().filter(|r| now.duration_since(r.born).as_secs_f64() < LIFE).collect();
        if active.is_empty() && self.last_dirty.is_none() { return 500; }
        16
    }
}

fn main() {
    let conn = match Connection::connect_to_env() {
        Ok(c) => c,
        Err(e) => { eprintln!("osborn-ripple: connect wayland failed: {}", e); std::process::exit(1); }
    };
    let (globals, mut event_queue): (GlobalList, _) = registry_queue_init::<App>(&conn).expect("registry_queue_init");
    let qh = event_queue.handle();
    let compositor: WlCompositor = globals.bind(&qh, 1..=4, ()).expect("wl_compositor");
    let shm: WlShm = globals.bind(&qh, 1..=1, ()).expect("wl_shm");
    let layer_shell: ZwlrLayerShellV1 = globals.bind(&qh, 1..=4, ()).expect("zwlr_layer_shell_v1");
    let output: WlOutput = globals.bind(&qh, 1..=4, ()).expect("wl_output");

    let surface = compositor.create_surface(&qh, ());
    let empty_region = compositor.create_region(&qh, ());
    surface.set_input_region(Some(&empty_region));
    empty_region.destroy();
    let layer_surface = layer_shell.get_layer_surface(&surface, Some(&output), Layer::Overlay, "osborn-touch".into(), &qh, ());
    layer_surface.set_anchor(Anchor::Top | Anchor::Bottom | Anchor::Left | Anchor::Right);
    layer_surface.set_size(0, 0);
    layer_surface.set_exclusive_zone(-1);
    layer_surface.set_keyboard_interactivity(KeyboardInteractivity::None);
    surface.commit();

    let mut app = App {
        compositor: compositor.clone(),
        shm,
        layer_shell,
        surface,
        layer_surface,
        output,
        width: 0,
        height: 0,
        configured: false,
        buf: None,
        scale: 1,
        ripples: Vec::new(),
        last_dirty: None,
        accent: read_accent(),
        color_checked: Instant::now(),
        mon: None,
        mon_checked: None,
        last_tap: None,
    };
    // initial roundtrip: get output scale + layer configure
    event_queue.roundtrip(&mut app).expect("roundtrip1");
    // ensure we also had the layer_surface configure (a second roundtrip usually suffices)
    if !app.configured {
        event_queue.roundtrip(&mut app).expect("roundtrip2");
    }
    eprintln!("osborn-ripple: ready logical {}x{} scale {} configured={}", app.width, app.height, app.scale, app.configured);

    let mut devs: Vec<Device> = Vec::new();
    let mut next_scan = Instant::now();

    loop {
        event_queue.dispatch_pending(&mut app).expect("dispatch");
        let now = Instant::now();
        if now >= next_scan {
            scan_devices(&mut devs);
            next_scan = now + Duration::from_millis(500);
        }
        if now.duration_since(app.color_checked) > Duration::from_millis(2500) {
            app.accent = read_accent();
            app.color_checked = now;
        }
        // read evdev
        let mut taps: Vec<(i32, i32, i32, i32, i32, i32)> = Vec::new();
        for dev in devs.iter_mut() {
            let mut tmp = [0u8; EVENT_SIZE * 64];
            loop {
                match dev.file.read(&mut tmp) {
                    Ok(0) => break,
                    Ok(n) => {
                        for (rx, ry) in parse_events(dev, &tmp[..n]) {
                            taps.push((rx, ry, dev.min_x, dev.max_x, dev.min_y, dev.max_y));
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(_) => break,
                }
            }
        }
        for (rx, ry, mnx, mxx, mny, mxy) in taps {
            app.add_tap(rx, ry, mnx, mxx, mny, mxy);
        }
        let committed = app.render(&qh);
        let _ = conn.flush();
        let _ = qh;
        let timeout = app.next_timeout_ms();
        // poll wayland + evdev
        let mut fds: Vec<libc::pollfd> = Vec::with_capacity(1 + devs.len());
        let wfd = conn.backend().poll_fd().as_raw_fd();
        fds.push(libc::pollfd { fd: wfd, events: libc::POLLIN, revents: 0 });
        for d in &devs {
            fds.push(libc::pollfd { fd: d.file.as_raw_fd(), events: libc::POLLIN, revents: 0 });
        }
        let guard = conn.prepare_read();
        let n = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, timeout as libc::c_int) };
        if n > 0 && (fds[0].revents & libc::POLLIN) != 0 {
            if let Some(g) = guard {
                let _ = g.read();
            }
        } else if let Some(g) = guard {
            drop(g);
        }
        let _ = committed;
    }
}
