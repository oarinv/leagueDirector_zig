const std = @import("std");
const Io = std.Io;
const model = @import("model.zig");
const settings = @import("settings.zig");

pub const TrackName = enum(usize) {
    playbackSpeed,
    cameraPosition,
    cameraRotation,
    fieldOfView,
    nearClip,
    farClip,
    navGridOffset,
    skyboxRotation,
    skyboxRadius,
    skyboxOffset,
    sunDirection,
    depthFogEnabled,
    depthFogStart,
    depthFogEnd,
    depthFogIntensity,
    depthFogColor,
    heightFogEnabled,
    heightFogStart,
    heightFogEnd,
    heightFogIntensity,
    heightFogColor,
    depthOfFieldEnabled,
    depthOfFieldCircle,
    depthOfFieldWidth,
    depthOfFieldNear,
    depthOfFieldMid,
    depthOfFieldFar,
};

pub const track_count = @typeInfo(TrackName).@"enum".field_names.len;

pub const ValueKind = enum { float, boolean, vector, color };

pub fn trackLabel(name: TrackName) []const u8 {
    return switch (name) {
        .playbackSpeed => "playback_speed",
        .cameraPosition => "camera_position",
        .cameraRotation => "camera_rotation",
        .fieldOfView => "field_of_view",
        .nearClip => "near_clip",
        .farClip => "far_clip",
        .navGridOffset => "nav_grid_offset",
        .skyboxRotation => "skybox_rotation",
        .skyboxRadius => "skybox_radius",
        .skyboxOffset => "skybox_offset",
        .sunDirection => "sun_direction",
        .depthFogEnabled => "depth_fog_enabled",
        .depthFogStart => "depth_fog_start",
        .depthFogEnd => "depth_fog_end",
        .depthFogIntensity => "depth_fog_intensity",
        .depthFogColor => "depth_fog_color",
        .heightFogEnabled => "height_fog_enabled",
        .heightFogStart => "height_fog_start",
        .heightFogEnd => "height_fog_end",
        .heightFogIntensity => "height_fog_intensity",
        .heightFogColor => "height_fog_color",
        .depthOfFieldEnabled => "dof_enabled",
        .depthOfFieldCircle => "dof_circle",
        .depthOfFieldWidth => "dof_width",
        .depthOfFieldNear => "dof_near",
        .depthOfFieldMid => "dof_mid",
        .depthOfFieldFar => "dof_far",
    };
}

pub const blend_options = [_][]const u8{
    "linear",
    "snap",
    "smoothStep",
    "smootherStep",
    "quadraticEaseIn",
    "quadraticEaseOut",
    "quadraticEaseInOut",
    "cubicEaseIn",
    "cubicEaseOut",
    "cubicEaseInOut",
    "quarticEaseIn",
    "quarticEaseOut",
    "quarticEaseInOut",
    "quinticEaseIn",
    "quinticEaseOut",
    "quinticEaseInOut",
    "sineEaseIn",
    "sineEaseOut",
    "sineEaseInOut",
    "circularEaseIn",
    "circularEaseOut",
    "circularEaseInOut",
    "exponentialEaseIn",
    "exponentialEaseOut",
    "exponentialEaseInOut",
    "elasticEaseIn",
    "elasticEaseOut",
    "elasticEaseInOut",
    "backEaseIn",
    "backEaseOut",
    "backEaseInOut",
    "bounceEaseIn",
    "bounceEaseOut",
    "bounceEaseInOut",
};

fn blendIndex(name: []const u8) u8 {
    for (blend_options, 0..) |opt, i| {
        if (std.mem.eql(u8, opt, name)) return @intCast(i);
    }
    return 0;
}

pub const SeqValue = union(ValueKind) {
    float: f64,
    boolean: bool,
    vector: model.Vec3,
    color: model.Color,

    pub fn eql(a: SeqValue, b: SeqValue) bool {
        if (@as(ValueKind, a) != @as(ValueKind, b)) return false;
        return switch (a) {
            .float => |v| v == b.float,
            .boolean => |v| v == b.boolean,
            .vector => |v| v.x == b.vector.x and v.y == b.vector.y and v.z == b.vector.z,
            .color => |v| v.r == b.color.r and v.g == b.color.g and v.b == b.color.b and v.a == b.color.a,
        };
    }
};

pub const Keyframe = struct {
    id: u64,
    time: f64,
    value: SeqValue,
    blend: u8 = 0,
};

pub const Track = struct {
    name: TrackName,
    items: std.ArrayList(Keyframe) = .empty,
};

const Snapshot = [track_count]std.ArrayList(Keyframe);

fn lessKeyframe(_: void, a: Keyframe, b: Keyframe) bool {
    return a.time < b.time;
}

fn writeJFloat(jw: anytype, value: f64) !void {
    var buf: [64]u8 = undefined;
    const s = model.jsonFloatString(&buf, value);
    try jw.print("{s}", .{s});
}

fn writeJFloatField(jw: anytype, name: []const u8, value: f64) !void {
    try jw.objectField(name);
    try writeJFloat(jw, value);
}

pub const Sequence = struct {
    gpa: std.mem.Allocator,
    io: Io,
    dir: []u8,
    name: []u8,
    names: std.ArrayList([]u8) = .empty,
    tracks: [track_count]std.ArrayList(Keyframe) = @splat(.empty),
    undo_stack: std.ArrayList(Snapshot) = .empty,
    redo_stack: std.ArrayList(Snapshot) = .empty,
    next_id: u64 = 1,
    sequencing: bool = false,
    file_dirty: bool = false,
    remote_dirty: bool = false,
    last_change_ns: i128 = 0,
    last_remote_ns: i128 = 0,
    last_save_ns: i128 = 0,

    pub fn init(gpa: std.mem.Allocator, io: Io, dir_path: []const u8) !Sequence {
        const dir = try gpa.dupe(u8, dir_path);
        errdefer gpa.free(dir);
        settings.ensureDir(io, dir);
        var self = Sequence{
            .gpa = gpa,
            .io = io,
            .dir = dir,
            .name = try gpa.dupe(u8, "default"),
        };
        try self.reloadNames();
        const default_path = try self.pathAlloc("default");
        defer gpa.free(default_path);
        if (settings.pathExists(io, default_path)) {
            self.loadFileInternal("default");
        } else {
            self.saveFileNow();
        }
        return self;
    }

    pub fn deinit(self: *Sequence) void {
        for (&self.tracks) |*t| t.deinit(self.gpa);
        for (self.undo_stack.items) |*s| freeSnapshot(self.gpa, s);
        self.undo_stack.deinit(self.gpa);
        for (self.redo_stack.items) |*s| freeSnapshot(self.gpa, s);
        self.redo_stack.deinit(self.gpa);
        self.freeNames();
        self.names.deinit(self.gpa);
        self.gpa.free(self.dir);
        self.gpa.free(self.name);
    }

    fn freeNames(self: *Sequence) void {
        for (self.names.items) |n| self.gpa.free(n);
        self.names.clearRetainingCapacity();
    }

    fn freeSnapshot(gpa: std.mem.Allocator, snap: *Snapshot) void {
        for (snap) |*list| list.deinit(gpa);
    }

    fn cloneSnapshot(self: *const Sequence) !Snapshot {
        var snap: Snapshot = @splat(.empty);
        errdefer freeSnapshot(self.gpa, &snap);
        for (&self.tracks, 0..) |*t, i| {
            try snap[i].appendSlice(self.gpa, t.items);
        }
        return snap;
    }

    fn restoreSnapshot(self: *Sequence, snap: Snapshot) void {
        for (&self.tracks) |*t| t.deinit(self.gpa);
        for (snap, 0..) |list, i| self.tracks[i] = list;
    }

    pub fn pushUndo(self: *Sequence) void {
        const snap = self.cloneSnapshot() catch return;
        self.undo_stack.append(self.gpa, snap) catch {
            var s = snap;
            freeSnapshot(self.gpa, &s);
            return;
        };
        if (self.undo_stack.items.len > 100) {
            var old = self.undo_stack.orderedRemove(0);
            freeSnapshot(self.gpa, &old);
        }
        for (self.redo_stack.items) |*s| freeSnapshot(self.gpa, s);
        self.redo_stack.clearRetainingCapacity();
    }

    pub fn undo(self: *Sequence) void {
        if (self.undo_stack.items.len == 0) return;
        const current = self.cloneSnapshot() catch return;
        self.redo_stack.append(self.gpa, current) catch {
            var c = current;
            freeSnapshot(self.gpa, &c);
            return;
        };
        const prev = self.undo_stack.pop().?;
        self.restoreSnapshot(prev);
        self.markChanged(0);
    }

    pub fn redo(self: *Sequence) void {
        if (self.redo_stack.items.len == 0) return;
        const current = self.cloneSnapshot() catch return;
        self.undo_stack.append(self.gpa, current) catch {
            var c = current;
            freeSnapshot(self.gpa, &c);
            return;
        };
        const next = self.redo_stack.pop().?;
        self.restoreSnapshot(next);
        self.markChanged(0);
    }

    pub fn resetHistory(self: *Sequence) void {
        for (self.undo_stack.items) |*s| freeSnapshot(self.gpa, s);
        self.undo_stack.clearRetainingCapacity();
        for (self.redo_stack.items) |*s| freeSnapshot(self.gpa, s);
        self.redo_stack.clearRetainingCapacity();
    }

    pub fn markChanged(self: *Sequence, now_ns: i128) void {
        self.file_dirty = true;
        self.remote_dirty = true;
        self.last_change_ns = now_ns;
    }

    pub fn sortAll(self: *Sequence) void {
        for (&self.tracks) |*t| {
            std.mem.sort(Keyframe, t.items, {}, lessKeyframe);
        }
    }

    pub fn sortTrack(self: *Sequence, name: TrackName) void {
        std.mem.sort(Keyframe, self.tracks[@backingInt(name)].items, {}, lessKeyframe);
    }

    pub fn track(self: *Sequence, name: TrackName) *std.ArrayList(Keyframe) {
        return &self.tracks[@backingInt(name)];
    }

    pub fn clearData(self: *Sequence) void {
        for (&self.tracks) |*t| t.clearRetainingCapacity();
        self.next_id = 1;
    }

    pub fn addKeyframe(self: *Sequence, name: TrackName, time: f64, value: SeqValue, now_ns: i128) !*Keyframe {
        self.pushUndo();
        const list = self.track(name);
        try list.append(self.gpa, .{
            .id = self.next_id,
            .time = time,
            .value = value,
            .blend = 0,
        });
        self.next_id += 1;
        self.sortTrack(name);
        self.markChanged(now_ns);
        // Return a pointer to the inserted keyframe (find by id).
        const id = self.next_id - 1;
        for (list.items) |*kf| {
            if (kf.id == id) return kf;
        }
        return &list.items[list.items.len - 1];
    }

    pub fn deleteIds(self: *Sequence, ids: []const u64, now_ns: i128) void {
        if (ids.len == 0) return;
        var any = false;
        for (ids) |id| {
            for (&self.tracks) |*t| {
                for (t.items) |kf| {
                    if (kf.id == id) {
                        any = true;
                        break;
                    }
                }
                if (any) break;
            }
            if (any) break;
        }
        if (!any) return;
        self.pushUndo();
        for (&self.tracks) |*t| {
            var i: usize = 0;
            while (i < t.items.len) {
                var remove = false;
                for (ids) |id| {
                    if (t.items[i].id == id) {
                        remove = true;
                        break;
                    }
                }
                if (remove) {
                    _ = t.orderedRemove(i);
                } else {
                    i += 1;
                }
            }
        }
        self.markChanged(now_ns);
    }

    pub fn clearKeyframes(self: *Sequence, now_ns: i128) void {
        var any = false;
        for (&self.tracks) |*t| {
            if (t.items.len > 0) any = true;
        }
        if (!any) return;
        self.pushUndo();
        for (&self.tracks) |*t| t.clearRetainingCapacity();
        self.markChanged(now_ns);
    }

    pub fn startTime(self: *const Sequence) ?f64 {
        return self.rangeMin(@backingInt(TrackName.cameraPosition), @backingInt(TrackName.cameraRotation));
    }

    pub fn endTime(self: *const Sequence) ?f64 {
        return self.rangeMax(@backingInt(TrackName.cameraPosition), @backingInt(TrackName.cameraRotation));
    }

    fn rangeMin(self: *const Sequence, a: usize, b: usize) ?f64 {
        var result: ?f64 = null;
        for ([_]usize{ a, b }) |ti| {
            for (self.tracks[ti].items) |kf| {
                if (result == null or kf.time < result.?) result = kf.time;
            }
        }
        return result;
    }

    fn rangeMax(self: *const Sequence, a: usize, b: usize) ?f64 {
        var result: ?f64 = null;
        for ([_]usize{ a, b }) |ti| {
            for (self.tracks[ti].items) |kf| {
                if (result == null or kf.time > result.?) result = kf.time;
            }
        }
        return result;
    }

    pub fn pathAlloc(self: *const Sequence, name: []const u8) ![]u8 {
        return std.fmt.allocPrint(self.gpa, "{s}/{s}.json", .{ self.dir, name });
    }

    pub fn fileExists(self: *const Sequence, name: []const u8) bool {
        const p = self.pathAlloc(name) catch return false;
        defer self.gpa.free(p);
        return settings.pathExists(self.io, p);
    }

    pub fn reloadNames(self: *Sequence) !void {
        self.freeNames();
        var dir = Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch blk: {
            settings.ensureDir(self.io, self.dir);
            break :blk Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch return;
        };
        defer dir.close(self.io);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (entry.kind != .file and entry.kind != .sym_link) continue;
            if (!std.mem.endsWith(u8, entry.name, ".json")) continue;
            const base = entry.name[0 .. entry.name.len - 5];
            const copy = try self.gpa.dupe(u8, base);
            try self.names.append(self.gpa, copy);
        }
        std.mem.sort([]u8, self.names.items, {}, struct {
            fn less(_: void, a: []u8, b: []u8) bool {
                return std.ascii.orderIgnoreCase(a, b) == .lt;
            }
        }.less);
    }

    pub fn serialize(self: *const Sequence, allocator: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(allocator);
        errdefer aw.deinit();
        var jw: std.json.Stringify = .{ .writer = &aw.writer, .options = .{ .whitespace = .indent_4 } };
        try self.writeJson(&jw);
        return aw.toOwnedSlice();
    }

    fn writeJson(self: *const Sequence, jw: anytype) !void {
        try jw.beginObject();
        inline for (@typeInfo(TrackName).@"enum".field_names, 0..) |field_name, idx| {
            try jw.objectField(field_name);
            try jw.beginArray();
            for (self.tracks[idx].items) |kf| {
                try jw.beginObject();
                try jw.objectField("blend");
                try jw.write(blend_options[kf.blend]);
                try writeJFloatField(jw, "time", kf.time);
                try jw.objectField("value");
                switch (kf.value) {
                    .float => |v| try writeJFloat(jw, v),
                    .boolean => |b| try jw.write(b),
                    .vector => |v| {
                        try jw.beginObject();
                        try writeJFloatField(jw, "x", v.x);
                        try writeJFloatField(jw, "y", v.y);
                        try writeJFloatField(jw, "z", v.z);
                        try jw.endObject();
                    },
                    .color => |c| {
                        try jw.beginObject();
                        try writeJFloatField(jw, "a", c.a);
                        try writeJFloatField(jw, "b", c.b);
                        try writeJFloatField(jw, "g", c.g);
                        try writeJFloatField(jw, "r", c.r);
                        try jw.endObject();
                    },
                }
                try jw.endObject();
            }
            try jw.endArray();
        }
        try jw.endObject();
    }

    pub fn writeToFile(self: *Sequence, name: []const u8) void {
        settings.ensureDir(self.io, self.dir);
        const path = self.pathAlloc(name) catch return;
        defer self.gpa.free(path);
        const existed = settings.pathExists(self.io, path);
        const data = self.serialize(self.gpa) catch return;
        defer self.gpa.free(data);
        Io.Dir.cwd().writeFile(self.io, .{ .sub_path = path, .data = data }) catch return;
        if (!existed) self.reloadNames() catch {};
    }

    pub fn saveFileNow(self: *Sequence) void {
        if (self.name.len == 0) return;
        self.writeToFile(self.name);
        self.file_dirty = false;
        self.last_save_ns = 0;
    }

    pub fn loadFileInternal(self: *Sequence, name: []const u8) void {
        const path = self.pathAlloc(name) catch return;
        defer self.gpa.free(path);
        const bytes = Io.Dir.cwd().readFileAlloc(self.io, path, self.gpa, .limited(64 * 1024 * 1024)) catch return;
        defer self.gpa.free(bytes);
        var arena = std.heap.ArenaAllocator.init(self.gpa);
        defer arena.deinit();
        const root = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), bytes, .{}) catch return;
        self.parseData(root);
        self.resetHistory();
        self.file_dirty = false;
        self.remote_dirty = true;
        self.last_change_ns = 0;
    }

    fn parseData(self: *Sequence, root: std.json.Value) void {
        self.clearData();
        if (root != .object) return;
        var it = root.object.iterator();
        while (it.next()) |entry| {
            const tname = std.meta.stringToEnum(TrackName, entry.key_ptr.*) orelse continue;
            if (entry.value_ptr.* != .array) continue;
            const list = self.track(tname);
            for (entry.value_ptr.array.items) |item| {
                if (item != .object) continue;
                const obj = item.object;
                const time = if (obj.get("time")) |tv| model.jsonF64(tv) orelse 0 else 0;
                const blend = if (obj.get("blend")) |bv| if (bv == .string) blendIndex(bv.string) else 0 else 0;
                const value_val = obj.get("value") orelse continue;
                var value: ?SeqValue = null;
                switch (value_val) {
                    .bool => |b| value = .{ .boolean = b },
                    .float, .integer, .number_string => if (model.jsonF64(value_val)) |f| {
                        value = .{ .float = f };
                    },
                    .object => |vo| {
                        if (vo.get("x") != null and vo.get("y") != null and vo.get("z") != null) {
                            if (model.parseVec3(value_val)) |vec| value = .{ .vector = vec };
                        } else if (vo.get("r") != null and vo.get("g") != null and vo.get("b") != null) {
                            if (model.parseColor(value_val)) |col| value = .{ .color = col };
                        }
                    },
                    else => {},
                }
                if (value) |v| {
                    list.append(self.gpa, .{
                        .id = self.next_id,
                        .time = time,
                        .value = v,
                        .blend = blend,
                    }) catch continue;
                    self.next_id += 1;
                }
            }
        }
        self.sortAll();
    }

    pub fn loadSequence(self: *Sequence, name: []const u8) void {
        self.saveFileNow();
        if (self.fileExists(name)) {
            self.gpa.free(self.name);
            self.name = self.gpa.dupe(u8, name) catch return;
            self.loadFileInternal(name);
        }
    }

    pub fn createSequence(self: *Sequence, name_in: []const u8) void {
        const name = std.mem.trim(u8, name_in, " \t");
        if (name.len == 0) return;
        self.saveFileNow();
        self.clearData();
        self.resetHistory();
        self.gpa.free(self.name);
        self.name = self.gpa.dupe(u8, name) catch return;
        self.writeToFile(self.name);
        self.file_dirty = false;
        self.remote_dirty = true;
    }

    pub fn copySequence(self: *Sequence, name_in: []const u8) void {
        const name = std.mem.trim(u8, name_in, " \t");
        if (name.len == 0) return;
        self.saveFileNow();
        self.writeToFile(name);
        self.reloadNames() catch {};
    }

    pub fn setDirectory(self: *Sequence, path: []const u8) void {
        if (path.len == 0) return;
        self.saveFileNow();
        const new_dir = self.gpa.dupe(u8, path) catch return;
        self.gpa.free(self.dir);
        self.dir = new_dir;
        settings.ensureDir(self.io, self.dir);
        self.clearData();
        self.resetHistory();
        self.reloadNames() catch {};
        self.gpa.free(self.name);
        self.name = self.gpa.dupe(u8, "default") catch return;
        if (self.fileExists("default")) {
            self.loadFileInternal("default");
        } else {
            self.writeToFile("default");
            self.file_dirty = false;
        }
    }
};
