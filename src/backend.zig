const std = @import("std");
const Io = std.Io;
const model = @import("model.zig");
const http = @import("http.zig");

/// Small spin lock, avoids needing an Io context at every lock site.
pub const SpinMutex = struct {
    locked: std.atomic.Value(bool) = .init(false),

    pub fn lock(self: *SpinMutex) void {
        while (self.locked.swap(true, .acquire)) {
            std.atomic.spinLoopHint();
        }
    }

    pub fn unlock(self: *SpinMutex) void {
        self.locked.store(false, .release);
    }
};

pub const Outbound = struct {
    url: []const u8,
    body: []u8,
};

pub const Shared = struct {
    gpa: std.mem.Allocator,
    io: Io,
    mutex: SpinMutex = .{},

    connected: bool = false,
    game: model.Game = .{},

    render: model.Render = .{},
    render_dirty: [model.Render.field_count]bool = @splat(false),
    render_version: u64 = 0,

    playback: model.Playback = .{},
    playback_dirty_paused: bool = false,
    playback_dirty_time: bool = false,
    playback_dirty_speed: bool = false,
    playback_version: u64 = 0,

    recording: model.Recording = .{},
    recording_pending: bool = false,
    recording_requested: bool = false,
    recording_request_ns: i128 = 0,
    recording_error: RecordingError = .none,
    recording_error_version: u64 = 0,

    particles: std.ArrayList(model.Particle) = .empty,
    particles_version: u64 = 0,
    particles_loaded: bool = false,

    outbox: std.ArrayList(Outbound) = .empty,
    quit: bool = false,
    cancel: std.atomic.Value(bool) = .init(false),

    wake_ctx: ?*anyopaque = null,
    wake_fn: ?*const fn (*anyopaque) void = null,
    wake_thread: ?std.Thread = null,

    pub fn requestStop(self: *Shared) void {
        self.mutex.lock();
        self.quit = true;
        self.cancel.store(true, .release);
        self.mutex.unlock();
        http.cancelActive();
    }

    pub fn deinit(self: *Shared) void {
        model.freeParticles(self.gpa, &self.particles);
        for (self.outbox.items) |it| self.gpa.free(it.body);
        self.outbox.deinit(self.gpa);
    }

    pub fn spawn(self: *Shared) !std.Thread {
        return std.Thread.spawn(.{ .allocator = self.gpa }, workerMain, .{self});
    }

    pub fn setWake(self: *Shared, ctx: *anyopaque, func: *const fn (*anyopaque) void) void {
        self.mutex.lock();
        self.wake_ctx = ctx;
        self.wake_fn = func;
        self.mutex.unlock();
    }

    pub fn invokeWake(self: *Shared) void {
        self.mutex.lock();
        const ctx = self.wake_ctx;
        const func = self.wake_fn;
        const quit = self.quit;
        self.mutex.unlock();
        if (quit) return;
        if (func) |f| {
            if (ctx) |c| f(c);
        }
    }

    pub fn spawnWake(self: *Shared) void {
        if (self.wake_thread != null) return;
        self.wake_thread = std.Thread.spawn(.{ .allocator = self.gpa }, wakeMain, .{self}) catch null;
    }

    pub fn setRender(self: *Shared, comptime name: []const u8, value: anytype) void {
        const idx = model.Render.fieldIndex(name);
        self.mutex.lock();
        defer self.mutex.unlock();
        @field(self.render, name) = value;
        self.render_dirty[idx] = true;
        self.render_version += 1;
    }

    pub fn toggleRenderBoolByName(self: *Shared, name: []const u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const ri = @typeInfo(model.Render).@"struct";
        inline for (ri.field_names, ri.field_types, 0..) |f_name, f_type, i| {
            if (comptime f_type == bool) {
                if (std.mem.eql(u8, f_name, name)) {
                    @field(self.render, f_name) = !@field(self.render, f_name);
                    self.render_dirty[i] = true;
                    self.render_version += 1;
                    return;
                }
            }
        }
    }

    pub fn toggleVisibilityAction(self: *Shared, field_name: []const u8) void {
        self.toggleRenderBoolByName(field_name);
    }

    pub fn setPlaybackTime(self: *Shared, time: f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.playback.time = @max(time, 0);
        self.playback.timestamp_ns = nowNs(self.io);
        self.playback_dirty_time = true;
        self.playback_version += 1;
    }

    pub fn setPlaybackSpeed(self: *Shared, speed: f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.playback.speed = speed;
        self.playback.timestamp_ns = nowNs(self.io);
        self.playback_dirty_speed = true;
        self.playback_version += 1;
    }

    pub fn togglePlay(self: *Shared) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.playback.paused = !self.playback.paused;
        self.playback.timestamp_ns = nowNs(self.io);
        self.playback_dirty_paused = true;
        self.playback_version += 1;
    }

    pub fn play(self: *Shared, time: ?f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.playback.paused = false;
        self.playback.timestamp_ns = nowNs(self.io);
        self.playback_dirty_paused = true;
        if (time) |t| {
            self.playback.time = @max(t, 0);
            self.playback_dirty_time = true;
        }
        self.playback_version += 1;
    }

    pub fn pause(self: *Shared, time: ?f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.playback.paused = true;
        self.playback.timestamp_ns = nowNs(self.io);
        self.playback_dirty_paused = true;
        if (time) |t| {
            self.playback.time = @max(t, 0);
            self.playback_dirty_time = true;
        }
        self.playback_version += 1;
    }

    pub fn adjustTime(self: *Shared, delta: f64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        const now = nowNs(self.io);
        const cur = self.playback.currentTime(now);
        self.playback.time = @max(cur + delta, 0);
        self.playback.timestamp_ns = now;
        self.playback_dirty_time = true;
        self.playback_version += 1;
    }

    pub fn copyRender(self: *Shared, out: *model.Render) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        out.* = self.render;
    }

    pub fn copyPlayback(self: *Shared, out: *model.Playback) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        out.* = self.playback;
    }

    pub fn copyRecording(self: *Shared, out: *model.Recording) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        out.* = self.recording;
    }

    pub fn takeRecordingError(self: *Shared, seen_version: *u64) ?RecordingError {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.recording_error_version == seen_version.*) return null;
        seen_version.* = self.recording_error_version;
        return self.recording_error;
    }

    pub fn copyGame(self: *Shared, out: *model.Game) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        out.* = self.game;
    }

    pub fn isConnected(self: *Shared) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.connected;
    }

    pub fn copyParticlesIfChanged(self: *Shared, allocator: std.mem.Allocator, out: *std.ArrayList(model.Particle), seen_version: *u64) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.particles_loaded or seen_version.* == self.particles_version) return;

        // Copy the names into caller-owned memory.
        var new_list: std.ArrayList(model.Particle) = .empty;
        new_list.ensureTotalCapacity(allocator, self.particles.items.len) catch return;
        for (self.particles.items) |p| {
            const name = allocator.dupe(u8, p.name) catch {
                model.freeParticles(allocator, &new_list);
                return;
            };
            new_list.appendAssumeCapacity(.{ .name = name, .enabled = p.enabled });
        }
        model.freeParticles(allocator, out);
        out.* = new_list;
        seen_version.* = self.particles_version;
    }

    pub fn enqueueOutbound(self: *Shared, url: []const u8, body: []u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.outbox.append(self.gpa, .{ .url = url, .body = body }) catch {
            self.gpa.free(body);
        };
    }

    pub fn setParticle(self: *Shared, name: []const u8, enabled: bool) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.particles.items) |*p| {
            if (std.mem.eql(u8, p.name, name)) {
                p.enabled = enabled;
                break;
            }
        }
        var aw = std.Io.Writer.Allocating.init(self.gpa);
        defer aw.deinit();
        var jw: std.json.Stringify = .{ .writer = &aw.writer };
        jw.beginObject() catch return;
        jw.objectField(name) catch return;
        jw.write(enabled) catch return;
        jw.endObject() catch return;
        const body = aw.toOwnedSlice() catch return;
        self.outbox.append(self.gpa, .{ .url = "/replay/particles", .body = body }) catch self.gpa.free(body);
    }

    pub fn startRecording(self: *Shared, codec: []const u8, start_time: f64, end_time: f64, fps: f64, lossless: bool, path: []const u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.recording.recording = true;
        self.recording.codec.set(codec);
        self.recording.path.set("");
        self.recording.startTime = start_time;
        self.recording.endTime = end_time;
        self.recording.currentTime = start_time;
        self.recording.framesPerSecond = fps;
        self.recording.enforceFrameRate = true;
        self.recording_pending = true;
        self.recording_requested = true;
        self.recording_request_ns = nowNs(self.io);
        self.recording_error = .none;
        // Build the POST body.
        var aw = std.Io.Writer.Allocating.init(self.gpa);
        defer aw.deinit();
        var jw: std.json.Stringify = .{ .writer = &aw.writer };
        jw.beginObject() catch return;
        jw.objectField("recording") catch return;
        jw.write(true) catch return;
        jw.objectField("codec") catch return;
        jw.write(codec) catch return;
        jw.objectField("startTime") catch return;
        jw.write(start_time) catch return;
        jw.objectField("endTime") catch return;
        jw.write(end_time) catch return;
        jw.objectField("framesPerSecond") catch return;
        jw.write(fps) catch return;
        jw.objectField("enforceFrameRate") catch return;
        jw.write(true) catch return;
        jw.objectField("lossless") catch return;
        jw.write(lossless) catch return;
        jw.objectField("path") catch return;
        jw.write(path) catch return;
        jw.endObject() catch return;
        const body = aw.toOwnedSlice() catch return;
        self.outbox.append(self.gpa, .{ .url = "/replay/recording", .body = body }) catch self.gpa.free(body);
    }

    pub fn stopRecording(self: *Shared) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.recording.recording = false;
        self.recording_pending = true;
        self.recording_requested = false;
        self.recording_request_ns = nowNs(self.io);
        const body = self.gpa.dupe(u8, "{\"recording\":false}") catch return;
        self.outbox.append(self.gpa, .{ .url = "/replay/recording", .body = body }) catch self.gpa.free(body);
    }

    fn setRecordingErrorLocked(self: *Shared, kind: RecordingError) void {
        self.recording_error = kind;
        self.recording_error_version += 1;
    }
};

pub const RecordingError = enum { none, request_failed, rejected };

fn nowNs(io: Io) i128 {
    return Io.Clock.real.now(io).nanoseconds;
}

fn wakeMain(shared: *Shared) void {
    while (true) {
        var playing = false;
        {
            shared.mutex.lock();
            const quit = shared.quit;
            playing = shared.connected and !shared.playback.paused;
            shared.mutex.unlock();
            if (quit) break;
        }
        shared.invokeWake();
        const interval_ms: i64 = if (playing) 16 else 150;
        var slept: i64 = 0;
        while (slept < interval_ms) {
            const chunk: i64 = @min(interval_ms - slept, 15);
            Io.sleep(shared.io, Io.Duration.fromMilliseconds(chunk), .awake) catch {};
            slept += chunk;
            shared.mutex.lock();
            const quit = shared.quit;
            shared.mutex.unlock();
            if (quit) return;
        }
    }
}

fn workerMain(shared: *Shared) void {
    var client = http.HttpClient.init(shared.gpa, shared.io);
    client.cancel = &shared.cancel;
    defer client.deinit();
    while (true) {
        {
            shared.mutex.lock();
            const quit = shared.quit;
            shared.mutex.unlock();
            if (quit) break;
        }
        workerCycle(shared, &client);
        var slept: i64 = 0;
        while (slept < 120) {
            if (shared.cancel.load(.acquire)) return;
            const chunk: i64 = @min(120 - slept, 20);
            Io.sleep(shared.io, Io.Duration.fromMilliseconds(chunk), .awake) catch {};
            slept += chunk;
        }
    }
}

fn workerCycle(shared: *Shared, client: *http.HttpClient) void {
    const gpa = shared.gpa;

    // 1. Send queued one-shot POSTs (particles, recording, sequence).
    while (true) {
        var maybe_item: ?Outbound = null;
        {
            shared.mutex.lock();
            if (shared.outbox.items.len > 0) {
                maybe_item = shared.outbox.orderedRemove(0);
            }
            shared.mutex.unlock();
        }
        const it = maybe_item orelse break;
        const is_recording = std.mem.eql(u8, it.url, "/replay/recording");
        if (client.post(it.url, it.body)) |resp_val| {
            var resp = resp_val;
            defer resp.deinit(gpa);
            if (is_recording) {
                handleRecordingResponse(shared, resp.status >= 200 and resp.status < 300, resp.body);
            }
        } else |_| {
            if (is_recording) handleRecordingResponse(shared, false, "");
        }
        gpa.free(it.body);
    }

    // 2. Send coalesced render updates.
    var render_copy: model.Render = undefined;
    var dirty_mask: [model.Render.field_count]bool = undefined;
    var render_version: u64 = 0;
    var any_render = false;
    {
        shared.mutex.lock();
        render_copy = shared.render;
        dirty_mask = shared.render_dirty;
        render_version = shared.render_version;
        for (dirty_mask) |d| {
            if (d) any_render = true;
        }
        shared.mutex.unlock();
    }
    if (any_render) {
        if (buildRenderPatch(gpa, &render_copy, &dirty_mask)) |body| {
            defer gpa.free(body);
            if (client.post("/replay/render", body)) |resp_val| {
                var resp = resp_val;
                const ok = resp.status >= 200 and resp.status < 300;
                resp.deinit(gpa);
                if (ok) {
                    shared.mutex.lock();
                    if (shared.render_version == render_version) {
                        shared.render_dirty = @splat(false);
                    }
                    shared.mutex.unlock();
                }
            } else |_| {}
        } else |_| {}
    }

    // 3. Send coalesced playback updates.
    var pb_paused = false;
    var pb_time = false;
    var pb_speed = false;
    var pb_copy: model.Playback = undefined;
    var pb_version: u64 = 0;
    {
        shared.mutex.lock();
        pb_paused = shared.playback_dirty_paused;
        pb_time = shared.playback_dirty_time;
        pb_speed = shared.playback_dirty_speed;
        pb_copy = shared.playback;
        pb_version = shared.playback_version;
        shared.mutex.unlock();
    }
    if (pb_paused or pb_time or pb_speed) {
        if (buildPlaybackPatch(gpa, &pb_copy, pb_paused, pb_time, pb_speed)) |body| {
            defer gpa.free(body);
            if (client.post("/replay/playback", body)) |resp_val| {
                var resp = resp_val;
                const ok = resp.status >= 200 and resp.status < 300;
                resp.deinit(gpa);
                if (ok) {
                    shared.mutex.lock();
                    if (shared.playback_version == pb_version) {
                        shared.playback_dirty_paused = false;
                        shared.playback_dirty_time = false;
                        shared.playback_dirty_speed = false;
                    }
                    shared.mutex.unlock();
                }
            } else |_| {}
        } else |_| {}
    }

    // 4. Poll the replay API.
    pollOnce(shared, client, "/replay/game", .game) catch {
        shared.mutex.lock();
        shared.connected = false;
        shared.mutex.unlock();
        client.disconnect();
        return;
    };
    shared.mutex.lock();
    shared.connected = true;
    shared.mutex.unlock();

    pollOnce(shared, client, "/replay/render", .render) catch {};
    pollOnce(shared, client, "/replay/playback", .playback) catch {};
    pollOnce(shared, client, "/replay/recording", .recording) catch {};
    pollOnce(shared, client, "/replay/particles", .particles) catch {};
}

const ResourceKind = enum { game, render, playback, recording, particles };

fn pollOnce(shared: *Shared, client: *http.HttpClient, path: []const u8, kind: ResourceKind) !void {
    const gpa = shared.gpa;
    var resp = try client.get(path);
    defer resp.deinit(gpa);
    if (resp.status < 200 or resp.status >= 300) return error.HttpStatus;

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), resp.body, .{}) catch return;

    switch (kind) {
        .game => {
            var pid: u64 = 0;
            if (root == .object) {
                if (root.object.get("processID")) |v| {
                    pid = switch (v) {
                        .integer => |i| @intCast(@max(i, 0)),
                        .float => |f| @intFromFloat(@max(f, 0)),
                        else => 0,
                    };
                }
            }
            shared.mutex.lock();
            shared.game.processID = pid;
            shared.mutex.unlock();
        },
        .render => {
            shared.mutex.lock();
            shared.render.applyJson(root, &shared.render_dirty);
            shared.mutex.unlock();
        },
        .playback => {
            const now = nowNs(shared.io);
            shared.mutex.lock();
            if (root == .object) {
                const obj = root.object;
                if (!shared.playback_dirty_paused) {
                    if (obj.get("paused")) |v| if (model.jsonBool(v)) |b| {
                        shared.playback.paused = b;
                    };
                }
                if (!shared.playback_dirty_time) {
                    if (obj.get("time")) |v| if (model.jsonF64(v)) |n| {
                        shared.playback.time = n;
                    };
                }
                if (!shared.playback_dirty_speed) {
                    if (obj.get("speed")) |v| if (model.jsonF64(v)) |n| {
                        shared.playback.speed = n;
                    };
                }
                if (obj.get("seeking")) |v| if (model.jsonBool(v)) |b| {
                    shared.playback.seeking = b;
                };
                if (obj.get("length")) |v| if (model.jsonF64(v)) |n| {
                    shared.playback.length = n;
                };
                shared.playback.timestamp_ns = now;
            }
            shared.mutex.unlock();
        },
        .recording => {
            const now = nowNs(shared.io);
            shared.mutex.lock();
            const pending = shared.recording_pending and now - shared.recording_request_ns < 2_000_000_000;
            if (shared.recording_pending and !pending) {
                // The request never produced a response; report it instead of hanging.
                shared.recording_pending = false;
                shared.recording.recording = false;
                shared.setRecordingErrorLocked(.request_failed);
            } else {
                var ignore_optimistic = false;
                if (pending and root == .object) {
                    if (root.object.get("recording")) |v| {
                        if (model.jsonBool(v)) |b| ignore_optimistic = !b;
                    }
                }
                if (!ignore_optimistic) shared.recording.applyJson(root);
            }
            shared.mutex.unlock();
        },
        .particles => {
            const new_list = model.parseParticles(gpa, root) catch return;
            shared.mutex.lock();
            model.freeParticles(gpa, &shared.particles);
            shared.particles = new_list;
            shared.particles_version += 1;
            shared.particles_loaded = true;
            shared.mutex.unlock();
        },
    }
}

fn handleRecordingResponse(shared: *Shared, ok: bool, body: []const u8) void {
    var arena = std.heap.ArenaAllocator.init(shared.gpa);
    defer arena.deinit();
    var parsed: ?std.json.Value = null;
    if (ok and body.len > 0) {
        parsed = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), body, .{}) catch null;
    }
    shared.mutex.lock();
    defer shared.mutex.unlock();
    shared.recording_pending = false;
    if (!ok) {
        shared.recording.recording = false;
        if (shared.recording_requested) shared.setRecordingErrorLocked(.request_failed);
        return;
    }
    if (parsed) |root| {
        shared.recording.applyJson(root);
        if (shared.recording_requested and !shared.recording.recording) {
            shared.setRecordingErrorLocked(.rejected);
        }
    } else if (shared.recording_requested) {
        shared.recording.recording = false;
        shared.setRecordingErrorLocked(.request_failed);
    }
}

fn buildRenderPatch(gpa: std.mem.Allocator, r: *const model.Render, dirty: *const [model.Render.field_count]bool) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(gpa);
    errdefer aw.deinit();
    var jw: std.json.Stringify = .{ .writer = &aw.writer };
    try jw.beginObject();
    const ri = @typeInfo(model.Render).@"struct";
    inline for (ri.field_names, 0..) |f_name, i| {
        if (dirty[i]) {
            try jw.objectField(f_name);
            try model.writeRenderField(&jw, @field(r, f_name));
        }
    }
    try jw.endObject();
    return aw.toOwnedSlice();
}

fn buildPlaybackPatch(gpa: std.mem.Allocator, p: *const model.Playback, paused: bool, time: bool, speed: bool) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(gpa);
    errdefer aw.deinit();
    var jw: std.json.Stringify = .{ .writer = &aw.writer };
    try jw.beginObject();
    if (paused) {
        try jw.objectField("paused");
        try jw.write(p.paused);
    }
    if (time) {
        try jw.objectField("time");
        try jw.write(p.time);
    }
    if (speed) {
        try jw.objectField("speed");
        try jw.write(p.speed);
    }
    try jw.endObject();
    return aw.toOwnedSlice();
}
