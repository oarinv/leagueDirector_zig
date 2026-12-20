const std = @import("std");
const i18n = @import("i18n.zig");
const builtin = @import("builtin");
const dvui = @import("dvui");
const state = @import("state.zig");
const panels = @import("panels.zig");
const timeline = @import("timeline.zig");
const actions = @import("actions.zig");
const binding = @import("binding.zig");
const model = @import("model.zig");
const settings = @import("settings.zig");
const hotkeys = @import("hotkeys.zig");

const embedded_font = @embedFile("assets/NotoSansCJK-Subset.otf");
const window_icon_png = @embedFile("assets/icon.png");

extern fn SDL_SetHint(name: [*:0]const u8, value: [*:0]const u8) c_int;

fn startOptions() dvui.App.StartOptions {
    if (builtin.os.tag == .windows) {
        // dvui 的 SDL2 后端传给 SDL_SetHint 的键名有误（多了 SDL_HINT_ 前缀），
        // 这里在 SDL 初始化前设置正确的提示，启用 Per-Monitor V2 DPI 感知，
        // 避免 Windows 对窗口做位图拉伸导致界面模糊。
        _ = SDL_SetHint("SDL_WINDOWS_DPI_AWARENESS", "permonitorv2");
    }
    return .{
        .size = .{ .w = 1200, .h = 780 },
        .min_size = .{ .w = 760, .h = 520 },
        .title = "League Director",
        .app = "LeagueDirector",
        .org = "com.leaguedirector",
        .icon = window_icon_png,
    };
}

pub const dvui_app: dvui.App = .{
    .config = .{ .startFn = startOptions },
    .frameFn = frame,
    .initFn = init,
    .deinitFn = deinit,
};

pub fn main(main_init: std.process.Init) !u8 {
    if (builtin.os.tag == .windows) {
        if (runApiHelper(main_init)) |code| return code;
    }
    return dvui.App.main(main_init);
}

fn runApiHelper(main_init: std.process.Init) ?u8 {
    var it = main_init.minimal.args.iterateAllocator(main_init.gpa) catch return null;
    defer it.deinit();
    _ = it.next();
    const arg = it.next() orelse return null;

    var enable = true;
    if (std.mem.eql(u8, arg, "--enable-replay-api")) {
        enable = true;
    } else if (std.mem.eql(u8, arg, "--disable-replay-api")) {
        enable = false;
    } else return null;
    const path = it.next() orelse return 2;
    return if (settings.setGameEnabled(main_init.io, main_init.gpa, path, enable)) 0 else 1;
}

pub const panic = dvui.App.panic;

pub const std_options: std.Options = .{
    .logFn = dvui.App.logFn,
    .log_scope_levels = &.{
        .{ .scope = .SDLBackend, .level = .warn },
    },
};

var g_app: ?state.App = null;

fn init(win: *dvui.Window) !void {
    const main_init = dvui.App.main_init orelse return error.NoProcessInit;

    i18n.init(main_init.gpa, main_init.io);
    errdefer i18n.deinit();

    try dvui.addFont("CJK", embedded_font, null);
    var theme = dvui.Theme.builtin.adwaita_dark;
    theme.font_body = theme.font_body.withFamily("CJK").withSize(10);
    theme.font_heading = theme.font_heading.withFamily("CJK").withSize(10).withWeight(.bold);
    theme.font_title = theme.font_title.withFamily("CJK").withSize(12);
    theme.font_mono = theme.font_mono.withFamily("CJK").withSize(9);
    win.themeSet(theme);
    win.max_fps = 60;

    g_app = try state.App.init(main_init.gpa, main_init.io, main_init.environ_map);
    const app = &g_app.?;
    win.title(i18n.t("league_director_zig_dvui"));
    app.shared.setWake(win, &wakeWindow);
    hotkeys.setWake(win, &wakeWindow);
    app.startWorker();
    app.shared.spawnWake();
    hotkeys.start();
}

fn wakeWindow(ctx: *anyopaque) void {
    const win: *dvui.Window = @ptrCast(@alignCast(ctx));
    dvui.refresh(win, @src(), null);
}

fn deinit(win: *dvui.Window) void {
    _ = win;
    hotkeys.stop();
    if (g_app) |*app| {
        app.deinit();
        g_app = null;
    }
    i18n.deinit();
}

fn handleOverlayKeys(app: *state.App) void {
    if (app.capture_binding) |idx| {
        for (dvui.events()) |*e| {
            if (e.evt != .key) continue;
            const ke = e.evt.key;
            if (ke.code.isModifier()) continue;
            e.handled = true;
            if (ke.action != .down and ke.action != .repeat) continue;
            if (ke.code == .escape) {
                app.capture_binding = null;
                return;
            }
            if ((ke.code == .delete or ke.code == .backspace) and ke.mod == .none) {
                app.config.bindings[idx].clear();
            } else if (binding.Binding.fromEvent(ke)) |b| {
                app.config.bindings[idx] = b;
            } else {
                continue;
            }
            app.capture_binding = null;
            app.saveConfigNow();
            return;
        }
        return;
    }
    if (app.prompt != null) {
        for (dvui.events()) |*e| {
            if (e.evt != .key) continue;
            const ke = e.evt.key;
            if (ke.action != .down and ke.action != .repeat) continue;
            if (ke.code == .escape) {
                e.handled = true;
                panels.cancelPrompt(app);
                return;
            }
            if (ke.code == .enter or ke.code == .kp_enter) {
                e.handled = true;
                panels.confirmPrompt(app);
                return;
            }
        }
    }
}

fn handleGlobalHotkeys(app: *state.App) void {
    if (app.capture_binding != null or app.prompt != null) return;
    while (hotkeys.takeKey()) |raw| {
        inline for (binding.actions, 0..) |a, i| {
            if (app.config.bindings[i].matchesVk(raw.vk, raw.ctrl, raw.shift, raw.alt, raw.command)) {
                actions.trigger(app, a.name);
            }
        }
    }
}

fn handleGlobalKeys(app: *state.App) void {
    if (app.capture_binding != null or app.prompt != null) return;
    for (dvui.events()) |*e| {
        if (e.handled) continue;
        if (e.evt != .key) continue;
        const ke = e.evt.key;
        if (ke.action != .down and ke.action != .repeat) continue;
        if (ke.code.isModifier()) continue;
        var matched = false;
        inline for (binding.actions, 0..) |a, i| {
            if (app.config.bindings[i].matchesEvent(ke)) {
                actions.trigger(app, a.name);
                matched = true;
            }
        }
        if (matched) {
            e.handled = true;
            dvui.refresh(null, @src(), null);
        }
    }
}

const tab_names = [_][]const u8{ "timeline", "render", "visibility", "particles", "recording", "shortcuts" };

fn frame() !dvui.App.Result {
    if (g_app == null) return .close;
    const app = &g_app.?;
    const now = std.Io.Clock.real.now(app.io).nanoseconds;
    app.syncFrame(now);

    handleOverlayKeys(app);
    hotkeys.setGamePid(if (app.connected) app.game.processID else 0);
    handleGlobalHotkeys(app);

    {
        var root = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .style = .window, .background = true });
        defer root.deinit();

        if (app.connected) {
            // Header with tabs.
            {
                var header = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = .{ .r = 38, .g = 38, .b = 42 } } });
                defer header.deinit();

                var tabs = dvui.tabs(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
                defer tabs.deinit();
                for (tab_names, 0..) |name, i| {
                    if (tabs.addTabLabel(app.active_tab == i, i18n.tr(name), .{ .id_extra = i, .min_size_content = .{ .w = 76, .h = 0 } })) {
                        if (i == 5 and app.active_tab != 5) app.reloadConfigFromDisk();
                        app.active_tab = i;
                    }
                }
                // Language switch (cycles through all configured languages).
                {
                    const next_lang = i18n.nextLang();
                    const lang_label = i18n.t(i18n.langKey(next_lang));
                    if (i18n.button(@src(), lang_label, .{}, .{ .id_extra = 900, .gravity_y = 0.5, .margin = .{ .x = 4 } })) {
                        i18n.setLang(next_lang);
                        app.config.language = next_lang;
                        app.saveConfigNow();
                        dvui.currentWindow().title(i18n.t("league_director_zig_dvui"));
                    }
                }
                // Connection indicator.
                {
                    var status_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1.0, .gravity_y = 0.5 });
                    defer status_box.deinit();
                    i18n.label(@src(), "connected", .{}, .{ .color_text = .{ .color = .{ .r = 90, .g = 220, .b = 140 } }, .gravity_y = 0.5, .margin = .{ .x = 6 } });
                }
            }

            // Tab content.
            {
                var content = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
                defer content.deinit();

                switch (app.active_tab) {
                    0 => timeline.timelinePanel(app),
                    1 => {
                        var sc = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both });
                        defer sc.deinit();
                        panels.renderPanel(app);
                    },
                    2 => {
                        var sc = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both });
                        defer sc.deinit();
                        panels.visiblePanel(app);
                    },
                    3 => panels.particlesPanel(app),
                    4 => {
                        var sc = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both });
                        defer sc.deinit();
                        panels.recordingPanel(app);
                    },
                    5 => panels.bindingsPanel(app),
                    else => {},
                }
            }

            // Bottom status bar.
            {
                var status_bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = .{ .r = 32, .g = 32, .b = 35 } }, .padding = .{ .x = 6, .y = 2, .w = 6, .h = 2 } });
                defer status_bar.deinit();
                if (app.status_len > 0 and now < app.status_until_ns) {
                    i18n.label(@src(), "{s}", .{app.status_buf[0..app.status_len]}, .{ .gravity_y = 0.5 });
                } else {
                    const cur = app.playback.currentTime(now);
                    const tb = model.formatTime(cur);
                    i18n.label(@src(), "pid_d_time_s_sequence_s", .{ app.game.processID, std.mem.sliceTo(&tb, 0), app.seq.name }, .{ .gravity_y = 0.5 });
                }
            }
        } else {
            panels.connectPanel(app);
        }
    }

    // Overlays.
    panels.promptOverlay(app);
    panels.captureBindingOverlay(app);

    handleGlobalKeys(app);

    return .ok;
}
