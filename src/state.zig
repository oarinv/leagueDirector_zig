const std = @import("std");
const Io = std.Io;
const model = @import("model.zig");
const backend = @import("backend.zig");
const binding = @import("binding.zig");
const settings = @import("settings.zig");
const sequence = @import("sequence.zig");
const i18n = @import("i18n.zig");

pub const SkyboxEntry = struct {
    name: []u8,
    path: []u8,
};

pub const TimelineState = struct {
    zoom: f64 = 20.0, // pixels per second
    view_start: f64 = 0.0,
    header_width: f32 = 146.0,
    row_height: f32 = 19.0,
    ruler_height: f32 = 18.0,
    selected: std.ArrayList(u64) = .empty,
    // Drag state
    dragging: bool = false,
    drag_start_time: f64 = 0,
    drag_primary_id: u64 = 0,
    drag_origins: std.ArrayList(DragOrigin) = .empty,
    // Panning / rubber band
    panning: bool = false,
    pan_start_x: f32 = 0,
    pan_start_view: f64 = 0,
    rubber_active: bool = false,
    rubber_start: Point = .{ .x = 0, .y = 0 },
    rubber_end: Point = .{ .x = 0, .y = 0 },
    // Double click detection
    last_press_ns: i128 = 0,
    last_press_x: f32 = 0,
    last_press_y: f32 = 0,
    last_press_was_kf: bool = false,
    last_press_id: u64 = 0,
    // Editor UI
    selected_time_value: f64 = 0,
    selected_blend: usize = 0,
    hovered_info: ?struct { track: usize, id: u64 } = null,
    slider_value: f64 = 0,
    slider_initialized: bool = false,

    pub const Point = struct { x: f32, y: f32 };

    pub const DragOrigin = struct {
        track: usize,
        id: u64,
        time: f64,
    };

    pub fn deinit(self: *TimelineState, gpa: std.mem.Allocator) void {
        self.selected.deinit(gpa);
        self.drag_origins.deinit(gpa);
    }

    pub fn isSelected(self: *const TimelineState, id: u64) bool {
        for (self.selected.items) |sid| if (sid == id) return true;
        return false;
    }

    pub fn selectOnly(self: *TimelineState, gpa: std.mem.Allocator, id: u64) void {
        self.selected.clearRetainingCapacity();
        self.selected.append(gpa, id) catch {};
    }

    pub fn toggleSelected(self: *TimelineState, gpa: std.mem.Allocator, id: u64) void {
        for (self.selected.items, 0..) |sid, i| {
            if (sid == id) {
                _ = self.selected.orderedRemove(i);
                return;
            }
        }
        self.selected.append(gpa, id) catch {};
    }

    pub fn clearSelection(self: *TimelineState) void {
        self.selected.clearRetainingCapacity();
    }
};

pub const PromptKind = enum { new_sequence, copy_sequence };

pub const MoveBack = struct {
    x: ?f64 = null,
    y: ?f64 = null,
    z: ?f64 = null,
    last_pos: model.Vec3 = .{},
    last_check_ns: i128 = 0,
};

pub const App = struct {
    gpa: std.mem.Allocator,
    io: Io,
    home: []u8,
    shared: backend.Shared,
    worker: ?std.Thread = null,
    config: settings.Config,
    seq: sequence.Sequence,

    // Snapshots of server state, refreshed every frame.
    render: model.Render = .{},
    playback: model.Playback = .{},
    recording: model.Recording = .{},
    game: model.Game = .{},
    connected: bool = false,
    prev_connected: bool = false,

    particles: std.ArrayList(model.Particle) = .empty,
    particles_seen_version: u64 = 0,
    particle_search_buf: [128]u8 = @splat(0),

    // UI state
    active_tab: usize = 0,
    prompt: ?PromptKind = null,
    prompt_buf: [128]u8 = @splat(0),
    seq_list_open: bool = false,
    color_picker_open: bool = false,
    color_picker_target: usize = 0,
    capture_binding: ?usize = null,
    skyboxes: std.ArrayList(SkyboxEntry) = .empty,
    skyboxes_loaded: bool = false,
    move_back: MoveBack = .{},
    last_move_back_send_ns: i128 = 0,
    status_buf: [256]u8 = @splat(0),
    status_len: usize = 0,
    status_until_ns: i128 = 0,

    // Recording panel state
    rec_start_time: f64 = 0,
    rec_end_time: f64 = 0,
    rec_fps: f64 = 60,
    rec_lossless: bool = false,
    rec_output_dir: []u8,
    recorded_paths: std.ArrayList([]u8) = .empty,
    recording_error_seen_version: u64 = 0,

    // Connect panel state
    game_configs: std.ArrayList(settings.GameConfig) = .empty,
    manual_path_buf: [512]u8 = @splat(0),

    // Timeline
    tl: TimelineState = .{},

    // Config persistence
    config_dirty: bool = false,
    last_config_save_ns: i128 = 0,
    last_seq_remote_ns: i128 = 0,

    pub fn init(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) !App {
        const home = try settings.homeDir(gpa, env);
        errdefer gpa.free(home);

        // Make sure the base directory exists.
        const base_dir = try settings.userPath(gpa, io, home, "");
        defer gpa.free(base_dir);

        var config = try settings.Config.init(gpa, io, home);
        errdefer config.deinit();
        config.load(io, home);
        i18n.setLang(config.language);

        const seq_dir_owned: []u8 = if (config.sequence_dir) |d|
            try gpa.dupe(u8, d)
        else
            try settings.userPath(gpa, io, home, "sequences");
        defer gpa.free(seq_dir_owned);
        var seq = try sequence.Sequence.init(gpa, io, seq_dir_owned);
        errdefer seq.deinit();

        const rec_dir: []u8 = if (config.recording_output) |d|
            try gpa.dupe(u8, d)
        else
            try settings.userPath(gpa, io, home, "recordings");
        settings.ensureDir(io, rec_dir);

        var shared = backend.Shared{ .gpa = gpa, .io = io };
        errdefer shared.deinit();

        // Apply saved visibility settings to the render defaults.
        inline for (@typeInfo(model.Render).@"struct".field_names, @typeInfo(model.Render).@"struct".field_types, 0..) |f_name, f_type, i| {
            if (comptime f_type == bool) {
                if (config.visibility[i]) |v| {
                    @field(shared.render, f_name) = v;
                    shared.render_dirty[i] = true;
                }
            }
        }

        var self = App{
            .gpa = gpa,
            .io = io,
            .home = home,
            .shared = shared,
            .config = config,
            .seq = seq,
            .rec_output_dir = rec_dir,
        };

        self.loadSkyboxes();
        self.reloadGameConfigs();
        // Sync initial snapshots.
        self.render = self.shared.render;
        self.prev_connected = false;

        return self;
    }

    pub fn startWorker(self: *App) void {
        self.worker = self.shared.spawn() catch null;
    }

    pub fn deinit(self: *App) void {
        // Signal cancellation before joining so in-flight HTTP requests and
        // background sleeps exit as quickly as possible.
        self.shared.requestStop();
        if (self.worker) |t| t.join();
        if (self.shared.wake_thread) |t| t.join();

        self.saveEverything();
        self.config.deinit();
        self.seq.deinit();
        self.shared.deinit();
        self.tl.deinit(self.gpa);
        model.freeParticles(self.gpa, &self.particles);
        for (self.skyboxes.items) |s| {
            self.gpa.free(s.name);
            self.gpa.free(s.path);
        }
        self.skyboxes.deinit(self.gpa);
        for (self.recorded_paths.items) |p| self.gpa.free(p);
        self.recorded_paths.deinit(self.gpa);
        for (self.game_configs.items) |g| self.gpa.free(g.path);
        self.game_configs.deinit(self.gpa);
        self.gpa.free(self.rec_output_dir);
        self.gpa.free(self.home);
    }

    pub fn setStatus(self: *App, comptime fmt: []const u8, args: anytype) void {
        const s = i18n.formatBuf(&self.status_buf, fmt, args) catch return;
        self.status_len = s.len;
        self.status_until_ns = Io.Clock.real.now(self.io).nanoseconds + 5_000_000_000;
    }

    pub fn markConfigDirty(self: *App) void {
        self.config_dirty = true;
    }

    pub fn saveConfigNow(self: *App) void {
        self.config.save(self.io);
        self.config_dirty = false;
    }

    /// Flush pending changes and reload local config.json before editing shortcuts.
    pub fn reloadConfigFromDisk(self: *App) void {
        if (self.config_dirty) self.saveConfigNow();
        self.config.load(self.io, self.home);
    }

    pub fn saveEverything(self: *App) void {
        self.seq.saveFileNow();
        self.config.save(self.io);
        self.config_dirty = false;
    }

    pub fn syncFrame(self: *App, now_ns: i128) void {
        self.shared.copyRender(&self.render);
        self.shared.copyPlayback(&self.playback);
        self.shared.copyRecording(&self.recording);
        self.shared.copyGame(&self.game);
        self.connected = self.shared.isConnected();

        if (self.shared.takeRecordingError(&self.recording_error_seen_version)) |err| {
            switch (err) {
                .none => {},
                .request_failed => self.setStatus("failed_to_send_recording_request_check_that_the_game_replay", .{}),
                .rejected => self.setStatus("the_game_rejected_the_recording_request_make_sure_the_replay", .{}),
            }
        }

        self.shared.copyParticlesIfChanged(self.gpa, &self.particles, &self.particles_seen_version);

        if (self.connected and !self.prev_connected) {
            // Re-assert saved visibility settings on first connect (like the original did).
            inline for (@typeInfo(model.Render).@"struct".field_names, @typeInfo(model.Render).@"struct".field_types, 0..) |_, f_type, i| {
                if (comptime f_type == bool) {
                    if (self.config.visibility[i] != null) {
                        self.shared.mutex.lock();
                        self.shared.render_dirty[i] = true;
                        self.shared.render_version += 1;
                        self.shared.mutex.unlock();
                    }
                }
            }
            self.loadSkyboxes();
        }
        self.prev_connected = self.connected;

        // Track recording paths.
        if (self.recording.path.len > 0) {
            const path = self.recording.path.slice();
            const is_video = std.ascii.endsWithIgnoreCase(path, ".webm") or std.ascii.endsWithIgnoreCase(path, ".mp4");
            if (is_video) {
                var exists = false;
                for (self.recorded_paths.items) |p| {
                    if (std.mem.eql(u8, p, path)) {
                        exists = true;
                        break;
                    }
                }
                if (!exists) {
                    if (self.gpa.dupe(u8, path)) |copy| {
                        self.recorded_paths.append(self.gpa, copy) catch self.gpa.free(copy);
                    } else |_| {}
                }
            }
        }

        // Debounced sequence file save (1s).
        if (self.seq.file_dirty and now_ns - self.seq.last_change_ns > 1_000_000_000) {
            self.seq.saveFileNow();
        }

        // Debounced sequence remote send.
        if (self.seq.sequencing and self.seq.remote_dirty and now_ns - self.last_seq_remote_ns > 120_000_000) {
            const payload = self.seq.serialize(self.gpa) catch null;
            if (payload) |body| {
                self.shared.enqueueOutbound("/replay/sequence", body);
                self.seq.remote_dirty = false;
                self.last_seq_remote_ns = now_ns;
            }
        }

        // Debounced config save.
        if (self.config_dirty and now_ns - self.last_config_save_ns > 1_000_000_000) {
            self.config.save(self.io);
            self.config_dirty = false;
            self.last_config_save_ns = now_ns;
        }

        // Camera move-back timer (600ms, like the original).
        if (now_ns - self.move_back.last_check_ns > 600_000_000) {
            self.move_back.last_check_ns = now_ns;
            if (self.move_back.x != null or self.move_back.y != null or self.move_back.z != null) {
                if (self.render.cameraPosition.x != self.move_back.last_pos.x or
                    self.render.cameraPosition.y != self.move_back.last_pos.y or
                    self.render.cameraPosition.z != self.move_back.last_pos.z)
                {
                    self.move_back.last_pos = self.render.cameraPosition;
                } else {
                    var pos = self.render.cameraPosition;
                    var changed = false;
                    if (self.move_back.x) |v| if (pos.x != v) {
                        pos.x = v;
                        changed = true;
                    };
                    if (self.move_back.y) |v| if (pos.y != v) {
                        pos.y = v;
                        changed = true;
                    };
                    if (self.move_back.z) |v| if (pos.z != v) {
                        pos.z = v;
                        changed = true;
                    };
                    if (changed) {
                        self.shared.mutex.lock();
                        self.shared.render.cameraPosition = pos;
                        const idx = model.Render.fieldIndex("cameraPosition");
                        self.shared.render_dirty[idx] = true;
                        self.shared.render_version += 1;
                        self.shared.mutex.unlock();
                    }
                }
            }
        }
    }

    pub fn loadSkyboxes(self: *App) void {
        // Clear existing entries.
        for (self.skyboxes.items) |s| {
            self.gpa.free(s.name);
            self.gpa.free(s.path);
        }
        self.skyboxes.clearRetainingCapacity();
        self.skyboxes_loaded = true;

        const res_dir = settings.resourcePath(self.gpa, self.io, "skyboxes") catch return;
        defer self.gpa.free(res_dir);
        const user_dir = settings.userPath(self.gpa, self.io, self.home, "skyboxes") catch null;
        defer if (user_dir) |d| self.gpa.free(d);

        const cwd_owned: ?[:0]u8 = std.process.currentPathAlloc(self.io, self.gpa) catch null;
        defer if (cwd_owned) |c| self.gpa.free(c);

        addSkyboxDir(self, res_dir, if (cwd_owned) |c| c.ptr[0..c.len] else null);
        if (user_dir) |d| addSkyboxDir(self, d, if (cwd_owned) |c| c.ptr[0..c.len] else null);

        std.mem.sort(SkyboxEntry, self.skyboxes.items, {}, struct {
            fn less(_: void, a: SkyboxEntry, b: SkyboxEntry) bool {
                return std.ascii.orderIgnoreCase(a.name, b.name) == .lt;
            }
        }.less);
    }

    fn addSkyboxDir(self: *App, dir_path: []const u8, cwd: ?[]const u8) void {
        var dir = Io.Dir.cwd().openDir(self.io, dir_path, .{ .iterate = true }) catch return;
        defer dir.close(self.io);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.ascii.endsWithIgnoreCase(entry.name, ".dds")) continue;
            const sep = std.fs.path.sep_str;
            const full = if (std.fs.path.isAbsolute(dir_path))
                std.fmt.allocPrint(self.gpa, "{s}{s}{s}", .{ dir_path, sep, entry.name }) catch continue
            else if (cwd) |c|
                std.fmt.allocPrint(self.gpa, "{s}{s}{s}{s}{s}", .{ c, sep, dir_path, sep, entry.name }) catch continue
            else
                std.fmt.allocPrint(self.gpa, "{s}{s}{s}", .{ dir_path, sep, entry.name }) catch continue;
            if (@import("builtin").os.tag == .windows) {
                // Normalize separators for the replay API (expects native Windows paths).
                for (full) |*ch| {
                    if (ch.* == '/') ch.* = '\\';
                }
            }
            const name = self.gpa.dupe(u8, entry.name) catch {
                self.gpa.free(full);
                continue;
            };
            self.skyboxes.append(self.gpa, .{ .name = name, .path = full }) catch {
                self.gpa.free(name);
                self.gpa.free(full);
            };
        }
    }

    pub fn reloadGameConfigs(self: *App) void {
        for (self.game_configs.items) |g| self.gpa.free(g.path);
        self.game_configs.clearRetainingCapacity();

        const paths = settings.findInstalledGames(self.gpa, self.io, self.config.manual_game_configs.items);
        var list = paths;
        defer {
            for (list.items) |p| self.gpa.free(p);
            list.deinit(self.gpa);
        }
        for (list.items) |p| {
            const enabled = settings.isGameEnabled(self.io, self.gpa, p);
            const copy = self.gpa.dupe(u8, p) catch continue;
            self.game_configs.append(self.gpa, .{ .path = copy, .enabled = enabled }) catch self.gpa.free(copy);
        }
    }

    pub fn triggerMoveBack(self: *App, axis: u8) void {
        switch (axis) {
            0 => self.move_back.x = if (self.move_back.x == null) self.render.cameraPosition.x else null,
            1 => self.move_back.y = if (self.move_back.y == null) self.render.cameraPosition.y else null,
            2 => self.move_back.z = if (self.move_back.z == null) self.render.cameraPosition.z else null,
            else => {},
        }
        self.move_back.last_pos = self.render.cameraPosition;
    }

    pub fn setSequencing(self: *App, enabled: bool) void {
        if (self.seq.sequencing == enabled) return;
        self.seq.sequencing = enabled;
        if (enabled) {
            self.seq.remote_dirty = true;
            self.last_seq_remote_ns = 0;
        } else {
            const body = self.gpa.dupe(u8, "{}") catch return;
            self.shared.enqueueOutbound("/replay/sequence", body);
            self.seq.remote_dirty = false;
        }
    }

    pub fn buildRecordingPath(self: *App, buf: []u8) []const u8 {
        if (buf.len < 64) return "";
        var n: usize = 0;
        for (self.rec_output_dir) |c| {
            if (n >= buf.len - 40) return "";
            buf[n] = if (c == '\\') '/' else c;
            n += 1;
        }
        while (n > 1 and buf[n - 1] == '/') n -= 1;
        const ns = Io.Clock.real.now(self.io).nanoseconds;
        const stamp: u64 = @intCast(@max(@divTrunc(ns, 1_000_000), 0));
        const tail = std.fmt.bufPrint(buf[n..], "/LeagueDirector_{d}.webm", .{stamp}) catch return "";
        return buf[0 .. n + tail.len];
    }

    pub fn setRecordingOutput(self: *App, path: []const u8) void {
        if (!settings.pathExists(self.io, path) or !settings.isDir(self.io, path)) return;
        const copy = self.gpa.dupe(u8, path) catch return;
        self.gpa.free(self.rec_output_dir);
        self.rec_output_dir = copy;
        if (self.config.recording_output) |old| self.gpa.free(old);
        self.config.recording_output = self.gpa.dupe(u8, path) catch null;
        self.markConfigDirty();
    }

    pub fn setSequenceDirectory(self: *App, path: []const u8) void {
        if (!settings.pathExists(self.io, path) or !settings.isDir(self.io, path)) return;
        self.seq.setDirectory(path);
        if (self.config.sequence_dir) |old| self.gpa.free(old);
        self.config.sequence_dir = self.gpa.dupe(u8, self.seq.dir) catch null;
        self.markConfigDirty();
    }
};
