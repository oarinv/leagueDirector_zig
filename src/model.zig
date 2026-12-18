const std = @import("std");

/// Small fixed-size UTF-8 string used for paths and short server strings.
pub const BoundedStr = struct {
    buf: [1024]u8 = @splat(0),
    len: usize = 0,

    pub fn slice(self: *const BoundedStr) []const u8 {
        return self.buf[0..self.len];
    }

    pub fn set(self: *BoundedStr, value: []const u8) void {
        const n = @min(value.len, self.buf.len);
        @memcpy(self.buf[0..n], value[0..n]);
        self.len = n;
    }

    pub fn format(self: *const BoundedStr, writer: *std.Io.Writer) !void {
        try writer.writeAll(self.slice());
    }
};

pub const Vec3 = struct {
    x: f64 = 0,
    y: f64 = 0,
    z: f64 = 0,

    pub fn jsonStringify(self: Vec3, jw: anytype) !void {
        try jw.beginObject();
        try jw.objectField("x");
        try jw.write(self.x);
        try jw.objectField("y");
        try jw.write(self.y);
        try jw.objectField("z");
        try jw.write(self.z);
        try jw.endObject();
    }
};

pub const Color = struct {
    r: f64 = 0,
    g: f64 = 0,
    b: f64 = 0,
    a: f64 = 0,

    pub fn jsonStringify(self: Color, jw: anytype) !void {
        try jw.beginObject();
        try jw.objectField("r");
        try jw.write(self.r);
        try jw.objectField("g");
        try jw.write(self.g);
        try jw.objectField("b");
        try jw.write(self.b);
        try jw.objectField("a");
        try jw.write(self.a);
        try jw.endObject();
    }
};

pub fn jsonF64(value: std.json.Value) ?f64 {
    return switch (value) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        .number_string => |s| std.fmt.parseFloat(f64, s) catch null,
        else => null,
    };
}

pub fn jsonBool(value: std.json.Value) ?bool {
    return switch (value) {
        .bool => |b| b,
        else => null,
    };
}

pub fn parseVec3(value: std.json.Value) ?Vec3 {
    if (value != .object) return null;
    const obj = value.object;
    return .{
        .x = if (obj.get("x")) |v| jsonF64(v) orelse 0 else 0,
        .y = if (obj.get("y")) |v| jsonF64(v) orelse 0 else 0,
        .z = if (obj.get("z")) |v| jsonF64(v) orelse 0 else 0,
    };
}

pub fn parseColor(value: std.json.Value) ?Color {
    if (value != .object) return null;
    const obj = value.object;
    return .{
        .r = if (obj.get("r")) |v| jsonF64(v) orelse 0 else 0,
        .g = if (obj.get("g")) |v| jsonF64(v) orelse 0 else 0,
        .b = if (obj.get("b")) |v| jsonF64(v) orelse 0 else 0,
        .a = if (obj.get("a")) |v| jsonF64(v) orelse 0 else 0,
    };
}

pub const Game = struct {
    processID: u64 = 0,
};

pub const Recording = struct {
    recording: bool = false,
    path: BoundedStr = .{},
    codec: BoundedStr = .{},
    startTime: f64 = 0,
    endTime: f64 = 0,
    currentTime: f64 = 0,
    width: f64 = 0,
    height: f64 = 0,
    framesPerSecond: f64 = 0,
    enforceFrameRate: bool = false,
    replaySpeed: f64 = 0,

    pub fn applyJson(self: *Recording, value: std.json.Value) void {
        if (value != .object) return;
        const obj = value.object;
        if (obj.get("path")) |v| {
            if (v == .string) self.path.set(v.string);
        }
        if (obj.get("codec")) |v| {
            if (v == .string) self.codec.set(v.string);
        }
        const rec_info = @typeInfo(Recording).@"struct";
        inline for (rec_info.field_names, rec_info.field_types) |f_name, f_type| {
            if (comptime f_type == BoundedStr) continue;
            if (obj.get(f_name)) |v| {
                switch (@typeInfo(f_type)) {
                    .bool => {
                        if (jsonBool(v)) |b| @field(self, f_name) = b;
                    },
                    .float => {
                        if (jsonF64(v)) |n| @field(self, f_name) = n;
                    },
                    else => {},
                }
            }
        }
    }
};

pub const Playback = struct {
    paused: bool = false,
    seeking: bool = false,
    time: f64 = 0,
    speed: f64 = 0,
    length: f64 = 1,
    /// Wall-clock nanoseconds when `time` was received / set locally.
    timestamp_ns: i128 = 0,

    pub fn currentTime(self: *const Playback, now_ns: i128) f64 {
        if (self.paused) return self.time;
        const elapsed = @as(f64, @floatFromInt(now_ns - self.timestamp_ns)) / 1e9;
        const t = self.time + elapsed * self.speed;
        return @min(@max(t, 0), if (self.length > 0) self.length else t);
    }

    pub fn applyJson(self: *Playback, value: std.json.Value, now_ns: i128) void {
        if (value != .object) return;
        const obj = value.object;
        if (obj.get("paused")) |v| if (jsonBool(v)) |b| {
            self.paused = b;
        };
        if (obj.get("seeking")) |v| if (jsonBool(v)) |b| {
            self.seeking = b;
        };
        if (obj.get("time")) |v| if (jsonF64(v)) |n| {
            self.time = n;
        };
        if (obj.get("speed")) |v| if (jsonF64(v)) |n| {
            self.speed = n;
        };
        if (obj.get("length")) |v| if (jsonF64(v)) |n| {
            self.length = n;
        };
        self.timestamp_ns = now_ns;
    }
};

pub const Render = struct {
    cameraLockX: bool = false,
    cameraLockY: bool = false,
    cameraLockZ: bool = false,
    cameraMode: BoundedStr = .{},
    cameraPosition: Vec3 = .{},
    cameraRotation: Vec3 = .{},
    cameraAttached: bool = false,
    cameraMoveSpeed: f64 = 0,
    cameraLookSpeed: f64 = 0,
    fieldOfView: f64 = 0,
    nearClip: f64 = 0,
    farClip: f64 = 0,
    fogOfWar: bool = true,
    outlineSelect: bool = true,
    outlineHover: bool = true,
    floatingText: bool = true,
    navGridOffset: f64 = 0,
    simulateAllParticlesWhileOffScreen: bool = false,
    interfaceAll: bool = true,
    interfaceReplay: bool = true,
    interfaceScore: bool = true,
    interfaceScoreboard: bool = true,
    interfaceFrames: bool = true,
    interfaceMinimap: bool = true,
    interfaceTimeline: bool = true,
    interfaceChat: bool = true,
    interfaceTarget: bool = true,
    interfaceQuests: bool = true,
    interfaceAnnounce: bool = true,
    interfaceKillCallouts: bool = true,
    interfaceNeutralTimers: bool = true,
    healthBarChampions: bool = true,
    healthBarStructures: bool = true,
    healthBarWards: bool = true,
    healthBarPets: bool = true,
    healthBarMinions: bool = true,
    environment: bool = true,
    characters: bool = true,
    champions: bool = true,
    minions: bool = true,
    particles: bool = true,
    banners: bool = true,
    skyboxPath: BoundedStr = .{},
    skyboxRotation: f64 = 0,
    skyboxRadius: f64 = 0,
    skyboxOffset: f64 = 0,
    sunDirection: Vec3 = .{},
    depthFogEnabled: bool = false,
    depthFogStart: f64 = 0,
    depthFogEnd: f64 = 0,
    depthFogIntensity: f64 = 1,
    depthFogColor: Color = .{},
    heightFogEnabled: bool = false,
    heightFogStart: f64 = 0,
    heightFogEnd: f64 = 0,
    heightFogIntensity: f64 = 1,
    heightFogColor: Color = .{},
    depthOfFieldEnabled: bool = false,
    depthOfFieldDebug: bool = false,
    depthOfFieldCircle: f64 = 0,
    depthOfFieldWidth: f64 = 0,
    depthOfFieldNear: f64 = 0,
    depthOfFieldMid: f64 = 0,
    depthOfFieldFar: f64 = 0,

    pub const field_count = @typeInfo(Render).@"struct".field_names.len;

    pub fn fieldIndex(comptime name: []const u8) usize {
        const ri = @typeInfo(Render).@"struct";
        inline for (ri.field_names, 0..) |f_name, i| {
            if (comptime std.mem.eql(u8, f_name, name)) return i;
        }
        @compileError("unknown Render field: " ++ name);
    }

    pub fn applyJson(self: *Render, value: std.json.Value, dirty: ?[]const bool) void {
        if (value != .object) return;
        const obj = value.object;
        const ri = @typeInfo(Render).@"struct";
        inline for (ri.field_names, ri.field_types, 0..) |f_name, f_type, i| {
            const skip = if (dirty) |d| d[i] else false;
            if (skip) {
                // Local change is still pending; keep it.
            } else if (obj.get(f_name)) |v| {
                switch (@typeInfo(f_type)) {
                    .bool => {
                        if (jsonBool(v)) |b| @field(self, f_name) = b;
                    },
                    .float => {
                        if (jsonF64(v)) |n| @field(self, f_name) = n;
                    },
                    .@"struct" => {
                        if (f_type == BoundedStr) {
                            if (v == .string) {
                                if (comptime std.mem.eql(u8, f_name, "skyboxPath")) {
                                    // The replay API always reports a placeholder
                                    // "<path to cubemap on local file system>" instead of the
                                    // path we sent. Keep our own selected path.
                                    if (v.string.len == 0 or v.string[0] != '<') @field(self, f_name).set(v.string);
                                } else {
                                    @field(self, f_name).set(v.string);
                                }
                            }
                        } else if (f_type == Vec3) {
                            if (parseVec3(v)) |vec| @field(self, f_name) = vec;
                        } else if (f_type == Color) {
                            if (parseColor(v)) |col| @field(self, f_name) = col;
                        }
                    },
                    else => {},
                }
            }
        }
    }
};

/// Write a JSON value for a Render field.
pub fn writeRenderField(jw: anytype, value: anytype) !void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .bool => try jw.write(value),
        .float => try jw.write(value),
        .@"struct" => {
            if (T == BoundedStr) {
                try jw.write(value.slice());
            } else {
                try jw.write(value);
            }
        },
        else => @compileError("unsupported render field type: " ++ @typeName(T)),
    }
}

pub const Particle = struct {
    name: []u8,
    enabled: bool,
};

pub fn parseParticles(allocator: std.mem.Allocator, value: std.json.Value) !std.ArrayList(Particle) {
    var list: std.ArrayList(Particle) = .empty;
    errdefer {
        for (list.items) |p| allocator.free(p.name);
        list.deinit(allocator);
    }
    if (value != .object) return list;
    var it = value.object.iterator();
    while (it.next()) |entry| {
        const name = try allocator.dupe(u8, entry.key_ptr.*);
        errdefer allocator.free(name);
        const enabled = jsonBool(entry.value_ptr.*) orelse true;
        try list.append(allocator, .{ .name = name, .enabled = enabled });
    }
    // Sort by name like the original QListWidget with sorting enabled.
    std.mem.sort(Particle, list.items, {}, struct {
        fn less(_: void, a: Particle, b: Particle) bool {
            return std.ascii.orderIgnoreCase(a.name, b.name) == .lt;
        }
    }.less);
    return list;
}

pub fn freeParticles(allocator: std.mem.Allocator, list: *std.ArrayList(Particle)) void {
    for (list.items) |p| allocator.free(p.name);
    list.deinit(allocator);
    list.* = .empty;
}

pub fn formatTime(seconds_in: f64) [16]u8 {
    const seconds = if (seconds_in < 0) 0 else seconds_in;
    const mins: u64 = @intFromFloat(@floor(seconds / 60.0));
    const secs = seconds - @as(f64, @floatFromInt(mins)) * 60.0;
    var buf: [16]u8 = @splat(0);
    _ = std.fmt.bufPrint(&buf, "{d:0>2}:{d:0>5.2}", .{ mins, secs }) catch {};
    return buf;
}

/// Format an f64 as JSON while keeping a decimal point, so that Python's
/// json.loads produces a float instead of an integer.
pub fn jsonFloatString(buf: []u8, value: f64) []const u8 {
    if (std.math.isNan(value) or std.math.isInf(value)) {
        return "0.0";
    }
    const s = std.fmt.bufPrint(buf, "{d}", .{value}) catch "0.0";
    if (std.mem.indexOfAny(u8, s, ".eE") != null) return s;
    // Append ".0" when the printed number looks like an integer.
    const rest = buf[s.len..];
    if (rest.len >= 2) {
        rest[0] = '.';
        rest[1] = '0';
        return buf[0 .. s.len + 2];
    }
    return s;
}

test "format time" {
    const s = formatTime(73.25);
    try std.testing.expectEqualStrings("01:13.25", std.mem.sliceTo(&s, 0));
}
