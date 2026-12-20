const std = @import("std");
const builtin = @import("builtin");

pub const RawKey = struct {
    vk: u32,
    ctrl: bool,
    shift: bool,
    alt: bool,
    command: bool = false,
};

const SpinMutex = struct {
    locked: std.atomic.Value(bool) = .init(false),

    fn lock(self: *SpinMutex) void {
        while (self.locked.swap(true, .acquire)) std.atomic.spinLoopHint();
    }

    fn unlock(self: *SpinMutex) void {
        self.locked.store(false, .release);
    }
};

const max_queue = 64;
var queue: [max_queue]RawKey = undefined;
var q_head: usize = 0;
var q_tail: usize = 0;
var q_count: usize = 0;
var queue_mutex: SpinMutex = .{};

var game_pid: std.atomic.Value(u32) = .init(0);
var hook_thread: ?std.Thread = null;
var thread_id: std.atomic.Value(u32) = .init(0);
var stop_requested: std.atomic.Value(bool) = .init(false);
var started = false;
var wake_ctx: ?*anyopaque = null;
var wake_fn: ?*const fn (*anyopaque) void = null;
var wake_mutex: SpinMutex = .{};

pub fn setWake(ctx: *anyopaque, func: *const fn (*anyopaque) void) void {
    wake_mutex.lock();
    wake_ctx = ctx;
    wake_fn = func;
    wake_mutex.unlock();
}

fn invokeWake() void {
    wake_mutex.lock();
    const ctx = wake_ctx;
    const func = wake_fn;
    wake_mutex.unlock();
    if (func) |f| if (ctx) |c| f(c);
}

fn pushKey(key: RawKey) void {
    queue_mutex.lock();
    defer queue_mutex.unlock();
    if (q_count == max_queue) {
        q_head = (q_head + 1) % max_queue;
        q_count -= 1;
    }
    queue[q_tail] = key;
    q_tail = (q_tail + 1) % max_queue;
    q_count += 1;
}

pub fn takeKey() ?RawKey {
    queue_mutex.lock();
    defer queue_mutex.unlock();
    if (q_count == 0) return null;
    const key = queue[q_head];
    q_head = (q_head + 1) % max_queue;
    q_count -= 1;
    return key;
}

/// The game process ID whose foreground window receives global shortcuts.
pub fn setGamePid(pid: u64) void {
    const clamped: u32 = @intCast(@min(pid, std.math.maxInt(u32)));
    game_pid.store(clamped, .release);
}

pub fn start() void {
    if (builtin.os.tag != .windows or started) return;
    stop_requested.store(false, .release);
    started = true;
    hook_thread = std.Thread.spawn(.{}, hookThreadMain, .{}) catch blk: {
        started = false;
        break :blk null;
    };
}

pub fn stop() void {
    if (builtin.os.tag != .windows or !started) return;
    started = false;
    // Signal through the atomic flag as well as WM_QUIT: PostThreadMessageW can be
    // dropped if the hook thread has not created its message queue yet.
    stop_requested.store(true, .release);
    const tid = thread_id.load(.acquire);
    if (tid != 0) {
        _ = PostThreadMessageW(tid, 0x0012, 0, 0);
    }
    if (hook_thread) |t| t.join();
    hook_thread = null;
    thread_id.store(0, .release);
}

const KBDLLHOOKSTRUCT = extern struct {
    vkCode: u32,
    scanCode: u32,
    flags: u32,
    time: u32,
    dwExtraInfo: usize,
};

const POINT = extern struct { x: i32, y: i32 };
const MSG = extern struct {
    hwnd: ?*anyopaque,
    message: u32,
    wParam: usize,
    lParam: isize,
    time: u32,
    pt: POINT,
    lPrivate: u32,
};

extern "user32" fn SetWindowsHookExW(
    id_hook: c_int,
    lpfn: *const fn (c_int, usize, isize) callconv(.winapi) isize,
    hmod: ?*anyopaque,
    thread_id: u32,
) callconv(.winapi) ?*anyopaque;
extern "user32" fn UnhookWindowsHookEx(hhk: ?*anyopaque) callconv(.winapi) c_int;
extern "user32" fn CallNextHookEx(hhk: ?*anyopaque, n_code: c_int, w_param: usize, l_param: isize) callconv(.winapi) isize;
extern "user32" fn PeekMessageW(msg: *MSG, hwnd: ?*anyopaque, min: u32, max: u32, remove: u32) callconv(.winapi) c_int;
extern "user32" fn MsgWaitForMultipleObjectsEx(n_count: u32, handles: ?*const anyopaque, timeout_ms: u32, wake_mask: u32, flags: u32) callconv(.winapi) u32;
extern "user32" fn PostThreadMessageW(id_thread: u32, msg: u32, w_param: usize, l_param: isize) callconv(.winapi) c_int;
extern "user32" fn GetForegroundWindow() callconv(.winapi) ?*anyopaque;
extern "user32" fn GetWindowThreadProcessId(hwnd: ?*anyopaque, pid: *u32) callconv(.winapi) u32;
extern "user32" fn GetAsyncKeyState(vk: c_int) callconv(.winapi) i16;
extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;

fn isModifierVk(vk: u32) bool {
    return switch (vk) {
        0x10, 0x11, 0x12, 0x5B, 0x5C, 0xA0...0xA5 => true,
        else => false,
    };
}

fn keyDown(vk: c_int) bool {
    const state: u16 = @bitCast(GetAsyncKeyState(vk));
    return (state & 0x8000) != 0;
}

fn hookProc(n_code: c_int, w_param: usize, l_param: isize) callconv(.winapi) isize {
    if (n_code >= 0 and (w_param == 0x0100 or w_param == 0x0104)) {
        const pid = game_pid.load(.acquire);
        if (pid != 0) {
            if (GetForegroundWindow()) |fg| {
                var fg_pid: u32 = 0;
                _ = GetWindowThreadProcessId(fg, &fg_pid);
                if (fg_pid == pid) {
                    const info: *const KBDLLHOOKSTRUCT = @ptrFromInt(@as(usize, @bitCast(l_param)));
                    if (!isModifierVk(info.vkCode)) {
                        pushKey(.{
                            .vk = info.vkCode,
                            .ctrl = keyDown(0x11),
                            .shift = keyDown(0x10),
                            .alt = keyDown(0x12),
                        });
                        invokeWake();
                    }
                }
            }
        }
    }
    return CallNextHookEx(null, n_code, w_param, l_param);
}

fn hookThreadMain() void {
    var msg: MSG = undefined;
    // Create the message queue before publishing the thread id so WM_QUIT from
    // stop() cannot be lost.
    _ = PeekMessageW(&msg, null, 0, 0, 0);
    thread_id.store(GetCurrentThreadId(), .release);
    const hook = SetWindowsHookExW(13, &hookProc, GetModuleHandleW(null), 0) orelse return;
    defer _ = UnhookWindowsHookEx(hook);

    const PM_REMOVE = 1;
    const QS_ALLINPUT = 0x04FF;
    const MWMO_INPUTAVAILABLE = 0x0004;
    while (!stop_requested.load(.acquire)) {
        while (PeekMessageW(&msg, null, 0, 0, PM_REMOVE) != 0) {
            if (msg.message == 0x0012) return;
        }
        if (stop_requested.load(.acquire)) break;
        // Pump low-level hook callbacks immediately on input, and fall back to
        // a short timeout so a missed WM_QUIT still exits promptly.
        _ = MsgWaitForMultipleObjectsEx(0, null, 25, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    }
}
