const std = @import("std");
const Io = std.Io;
const model = @import("model.zig");
const binding = @import("binding.zig");

pub fn pathExists(io: Io, path: []const u8) bool {
    Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

pub fn isDir(io: Io, path: []const u8) bool {
    const st = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return st.kind == .directory;
}

pub fn ensureDir(io: Io, path: []const u8) void {
    Io.Dir.cwd().createDirPath(io, path) catch {};
}

pub fn ensureParentDir(io: Io, path: []const u8) void {
    if (std.mem.lastIndexOfAny(u8, path, "/\\")) |idx| {
        if (idx > 0) ensureDir(io, path[0..idx]);
    }
}

/// Returns `<home>/Documents/LeagueDirector/<sub_path>`, creating the
/// directory that contains it when `sub_path` has no extension.
pub fn userPath(gpa: std.mem.Allocator, io: Io, home: []const u8, sub_path: []const u8) ![]u8 {
    const path = if (sub_path.len == 0)
        try std.fmt.allocPrint(gpa, "{s}/Documents/LeagueDirector", .{home})
    else
        try std.fmt.allocPrint(gpa, "{s}/Documents/LeagueDirector/{s}", .{ home, sub_path });
    if (std.mem.lastIndexOfScalar(u8, sub_path, '.')) |dot| {
        // A dot in the basename indicates a file: create its parent directory.
        if (std.mem.lastIndexOfAny(u8, sub_path, "/\\") == null or dot > (std.mem.lastIndexOfAny(u8, sub_path, "/\\") orelse 0)) {
            ensureParentDir(io, path);
            return path;
        }
    }
    ensureDir(io, path);
    return path;
}

/// Locate a file inside the application's resources directory. Checks the
/// current working directory first, then the executable directory.
pub fn resourcePath(gpa: std.mem.Allocator, io: Io, sub_path: []const u8) ![]u8 {
    const cwd_candidate = if (sub_path.len == 0)
        try gpa.dupe(u8, "resources")
    else
        try std.fmt.allocPrint(gpa, "resources/{s}", .{sub_path});
    if (pathExists(io, cwd_candidate)) return cwd_candidate;
    gpa.free(cwd_candidate);

    const exe_dir = std.process.executableDirPathAlloc(io, gpa) catch {
        return gpa.dupe(u8, "resources");
    };
    defer gpa.free(exe_dir);
    const path = if (sub_path.len == 0)
        try std.fmt.allocPrint(gpa, "{s}/resources", .{exe_dir})
    else
        try std.fmt.allocPrint(gpa, "{s}/resources/{s}", .{ exe_dir, sub_path });
    return path;
}

pub fn homeDir(gpa: std.mem.Allocator, env: *const std.process.Environ.Map) ![]u8 {
    if (env.get("HOME")) |h| return gpa.dupe(u8, h);
    if (env.get("USERPROFILE")) |h| return gpa.dupe(u8, h);
    return gpa.dupe(u8, ".");
}

pub const Language = enum { zh, en, ko, ja, zh_hant };

pub fn parseLanguage(text: []const u8) Language {
    if (std.ascii.eqlIgnoreCase(text, "en")) return .en;
    if (std.ascii.eqlIgnoreCase(text, "ko") or std.ascii.eqlIgnoreCase(text, "kr")) return .ko;
    if (std.ascii.eqlIgnoreCase(text, "ja") or std.ascii.eqlIgnoreCase(text, "jp")) return .ja;
    if (std.ascii.eqlIgnoreCase(text, "zh-Hant") or std.ascii.eqlIgnoreCase(text, "zh_Hant") or
        std.ascii.eqlIgnoreCase(text, "zh-TW") or std.ascii.eqlIgnoreCase(text, "zh-HK") or
        std.ascii.eqlIgnoreCase(text, "tw") or std.ascii.eqlIgnoreCase(text, "hant")) return .zh_hant;
    return .zh;
}

pub fn languageCode(lang: Language) []const u8 {
    return switch (lang) {
        .zh => "zh",
        .en => "en",
        .ko => "ko",
        .ja => "ja",
        .zh_hant => "zh-Hant",
    };
}

pub const Config = struct {
    gpa: std.mem.Allocator,
    path: []u8,
    bindings: [binding.action_count]binding.Binding = @splat(.{}),
    sequence_dir: ?[]u8 = null,
    recording_output: ?[]u8 = null,
    visibility: [model.Render.field_count]?bool = @splat(null),
    manual_game_configs: std.ArrayList([]u8) = .empty,
    active_tab: usize = 0,
    language: Language = .zh,

    pub fn init(gpa: std.mem.Allocator, io: Io, home: []const u8) !Config {
        var self = Config{
            .gpa = gpa,
            .path = try userPath(gpa, io, home, "config.json"),
        };
        _ = &self;
        // Initialize defaults.
        inline for (binding.actions, 0..) |a, i| {
            self.bindings[i] = binding.Binding.parse(a.default);
        }
        return self;
    }

    pub fn deinit(self: *Config) void {
        self.gpa.free(self.path);
        if (self.sequence_dir) |d| self.gpa.free(d);
        if (self.recording_output) |d| self.gpa.free(d);
        for (self.manual_game_configs.items) |p| self.gpa.free(p);
        self.manual_game_configs.deinit(self.gpa);
    }

    pub fn load(self: *Config, io: Io, home: []const u8) void {
        const bytes = Io.Dir.cwd().readFileAlloc(io, self.path, self.gpa, .limited(8 * 1024 * 1024)) catch return;
        defer self.gpa.free(bytes);
        var arena = std.heap.ArenaAllocator.init(self.gpa);
        defer arena.deinit();
        const root = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), bytes, .{}) catch return;
        if (root != .object) return;
        const obj = root.object;

        if (obj.get("language")) |lv| {
            if (lv == .string) self.language = parseLanguage(lv.string);
        }

        if (obj.get("bindings")) |bv| {
            if (bv == .object) {
                for (binding.actions, 0..) |a, i| {
                    if (bv.object.get(a.name)) |sv| {
                        if (sv == .string) self.bindings[i] = binding.Binding.parse(sv.string);
                    }
                }
            }
        }
        if (obj.get("timeline/settings")) |tv| {
            if (tv == .object) {
                if (tv.object.get("directory")) |dv| {
                    if (dv == .string and dv.string.len > 0) {
                        if (self.sequence_dir) |old| self.gpa.free(old);
                        self.sequence_dir = self.gpa.dupe(u8, dv.string) catch null;
                    }
                }
            }
        } else if (obj.get("sequence_dir")) |dv| {
            if (dv == .string and dv.string.len > 0) {
                if (self.sequence_dir) |old| self.gpa.free(old);
                self.sequence_dir = self.gpa.dupe(u8, dv.string) catch null;
            }
        }
        if (obj.get("recording/settings")) |rv| {
            if (rv == .object) {
                if (rv.object.get("output")) |dv| {
                    if (dv == .string and dv.string.len > 0) {
                        if (self.recording_output) |old| self.gpa.free(old);
                        self.recording_output = self.gpa.dupe(u8, dv.string) catch null;
                    }
                }
            }
        } else if (obj.get("recording_output")) |dv| {
            if (dv == .string and dv.string.len > 0) {
                if (self.recording_output) |old| self.gpa.free(old);
                self.recording_output = self.gpa.dupe(u8, dv.string) catch null;
            }
        }
        if (obj.get("visible/settings")) |vv| {
            if (vv == .object) {
                inline for (@typeInfo(model.Render).@"struct".field_names, 0..) |f_name, i| {
                    if (vv.object.get(f_name)) |fv| {
                        if (model.jsonBool(fv)) |b| self.visibility[i] = b;
                    }
                }
            }
        }
        if (obj.get("game_configs")) |gv| {
            if (gv == .array) {
                for (gv.array.items) |pv| {
                    if (pv == .string and pv.string.len > 0) {
                        const p = self.gpa.dupe(u8, pv.string) catch continue;
                        self.manual_game_configs.append(self.gpa, p) catch self.gpa.free(p);
                    }
                }
            }
        }
        _ = home;
    }

    pub fn save(self: *Config, io: Io) void {
        var aw = std.Io.Writer.Allocating.init(self.gpa);
        defer aw.deinit();
        var jw: std.json.Stringify = .{ .writer = &aw.writer, .options = .{ .whitespace = .indent_4 } };
        self.writeJson(&jw) catch return;
        ensureParentDir(io, self.path);
        Io.Dir.cwd().writeFile(io, .{ .sub_path = self.path, .data = aw.written() }) catch {};
    }

    fn writeJson(self: *const Config, jw: anytype) !void {
        try jw.beginObject();

        try jw.objectField("language");
        try jw.write(languageCode(self.language));

        try jw.objectField("bindings");
        try jw.beginObject();
        inline for (binding.actions, 0..) |a, i| {
            var buf: [128]u8 = undefined;
            const s = self.bindings[i].format(&buf);
            try jw.objectField(a.name);
            try jw.write(s);
        }
        try jw.endObject();

        if (self.sequence_dir) |d| {
            try jw.objectField("timeline/settings");
            try jw.beginObject();
            try jw.objectField("directory");
            try jw.write(d);
            try jw.endObject();
        }

        if (self.recording_output) |d| {
            try jw.objectField("recording/settings");
            try jw.beginObject();
            try jw.objectField("output");
            try jw.write(d);
            try jw.endObject();
        }

        try jw.objectField("visible/settings");
        try jw.beginObject();
        inline for (@typeInfo(model.Render).@"struct".field_names, 0..) |f_name, i| {
            if (self.visibility[i]) |v| {
                try jw.objectField(f_name);
                try jw.write(v);
            }
        }
        try jw.endObject();

        if (self.manual_game_configs.items.len > 0) {
            try jw.objectField("game_configs");
            try jw.beginArray();
            for (self.manual_game_configs.items) |p| try jw.write(p);
            try jw.endArray();
        }

        try jw.endObject();
    }

    pub fn addManualGameConfig(self: *Config, path: []const u8) void {
        for (self.manual_game_configs.items) |p| {
            if (std.mem.eql(u8, p, path)) return;
        }
        const p = self.gpa.dupe(u8, path) catch return;
        self.manual_game_configs.append(self.gpa, p) catch self.gpa.free(p);
    }
};

pub const GameConfig = struct {
    path: []u8,
    enabled: bool,
};

/// Parse an INI-like game.cfg for the EnableReplayApi setting.
pub fn isGameEnabled(io: Io, gpa: std.mem.Allocator, path: []const u8) bool {
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(4 * 1024 * 1024)) catch return false;
    defer gpa.free(bytes);
    var it = std.mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == ';' or line[0] == '#') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " \t");
        if (std.ascii.eqlIgnoreCase(key, "EnableReplayApi")) {
            const val = std.mem.trim(u8, line[eq + 1 ..], " \t");
            return std.ascii.eqlIgnoreCase(val, "true") or std.mem.eql(u8, val, "1");
        }
    }
    return false;
}

/// Returns true when game.cfg was updated successfully.
pub fn setGameEnabled(io: Io, gpa: std.mem.Allocator, path: []const u8, enabled: bool) bool {
    if (!pathExists(io, path)) return false;
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(4 * 1024 * 1024)) catch return false;
    defer gpa.free(bytes);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    const value_text = if (enabled) "EnableReplayApi=1" else "EnableReplayApi=0";
    var inserted_general = false;
    const already_has_key = hasReplayKey(bytes);

    var it = std.mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        const trimmed = std.mem.trim(u8, line, " \t");
        var emitted = false;

        if (std.ascii.eqlIgnoreCase(trimmed, "[General]")) {
            out.appendSlice(gpa, line) catch return false;
            out.append(gpa, '\n') catch return false;
            emitted = true;
            if (!inserted_general and !already_has_key) {
                out.appendSlice(gpa, value_text) catch return false;
                out.append(gpa, '\n') catch return false;
                inserted_general = true;
            }
        }

        if (!emitted) {
            if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
                const key = std.mem.trim(u8, line[0..eq], " \t");
                if (std.ascii.eqlIgnoreCase(key, "EnableReplayApi")) {
                    out.appendSlice(gpa, value_text) catch return false;
                    out.append(gpa, '\n') catch return false;
                    emitted = true;
                }
            }
        }

        if (!emitted) {
            out.appendSlice(gpa, line) catch return false;
            out.append(gpa, '\n') catch return false;
        }
    }
    if (!already_has_key and !inserted_general) {
        out.appendSlice(gpa, "\n[General]\n") catch return false;
        out.appendSlice(gpa, value_text) catch return false;
        out.append(gpa, '\n') catch return false;
    }
    Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items }) catch return false;
    return true;
}

fn runElevatedSelf(gpa: std.mem.Allocator, io: Io, params: []const u8) bool {
    if (@import("builtin").os.tag != .windows) return false;
    const exe = std.process.executablePathAlloc(io, gpa) catch return false;
    defer gpa.free(exe);
    const exe_w = std.unicode.wtf8ToWtf16LeAllocZ(gpa, exe) catch return false;
    defer gpa.free(exe_w);
    const params_w = std.unicode.wtf8ToWtf16LeAllocZ(gpa, params) catch return false;
    defer gpa.free(params_w);
    const verb_w = std.unicode.wtf8ToWtf16LeAllocZ(gpa, "runas") catch return false;
    defer gpa.free(verb_w);

    var info: SHELLEXECUTEINFOW = std.mem.zeroes(SHELLEXECUTEINFOW);
    info.cbSize = @sizeOf(SHELLEXECUTEINFOW);
    info.fMask = SEE_MASK_NOCLOSEPROCESS;
    info.lpVerb = verb_w.ptr;
    info.lpFile = exe_w.ptr;
    info.lpParameters = params_w.ptr;
    info.nShow = 0;
    if (ShellExecuteExW(&info) == 0) return false;
    const proc = info.hProcess orelse return false;
    defer _ = CloseHandle(proc);
    _ = WaitForSingleObject(proc, 0xFFFFFFFF);
    var code: u32 = 1;
    _ = GetExitCodeProcess(proc, &code);
    return code == 0;
}

pub fn setGameEnabledElevated(gpa: std.mem.Allocator, io: Io, path: []const u8, enabled: bool) bool {
    const flag = if (enabled) "--enable-replay-api" else "--disable-replay-api";
    const params = std.fmt.allocPrint(gpa, "{s} \"{s}\"", .{ flag, path }) catch return false;
    defer gpa.free(params);
    return runElevatedSelf(gpa, io, params);
}

const SHELLEXECUTEINFOW = struct {
    cbSize: u32,
    fMask: u32,
    hwnd: ?*anyopaque,
    lpVerb: ?[*:0]const u16,
    lpFile: ?[*:0]const u16,
    lpParameters: ?[*:0]const u16,
    lpDirectory: ?[*:0]const u16,
    nShow: c_int,
    hInstApp: ?*opaque {},
    lpIDList: ?*anyopaque,
    lpClass: ?[*:0]const u16,
    hkeyClass: ?*opaque {},
    dwHotKey: u32,
    hIconOrMonitor: ?*anyopaque,
    hProcess: ?*anyopaque,
};

const SEE_MASK_NOCLOSEPROCESS: u32 = 0x00000040;

extern "shell32" fn ShellExecuteExW(info: *SHELLEXECUTEINFOW) callconv(.c) c_int;
extern "kernel32" fn WaitForSingleObject(h: *anyopaque, ms: u32) callconv(.c) u32;
extern "kernel32" fn GetExitCodeProcess(h: *anyopaque, code: *u32) callconv(.c) c_int;
extern "kernel32" fn CloseHandle(h: *anyopaque) callconv(.c) c_int;

fn hasReplayKey(bytes: []const u8) bool {
    var it = std.mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
            const key = std.mem.trim(u8, line[0..eq], " \t");
            if (std.ascii.eqlIgnoreCase(key, "EnableReplayApi")) return true;
        }
    }
    return false;
}

pub fn configFilePath(gpa: std.mem.Allocator, io: Io, candidate: []const u8) ?[]u8 {
    const path = std.mem.trim(u8, candidate, " \t\r\n\"");
    if (path.len == 0) return null;
    if (std.ascii.endsWithIgnoreCase(path, "game.cfg")) {
        if (pathExists(io, path)) return gpa.dupe(u8, path) catch null;
        return null;
    }
    if (tryConfigCandidate(gpa, io, path, "{s}/DATA/CFG/game.cfg")) |p| return p;
    if (tryConfigCandidate(gpa, io, path, "{s}/Config/game.cfg")) |p| return p;
    if (tryConfigCandidate(gpa, io, path, "{s}/Game/Config/game.cfg")) |p| return p;
    if (tryConfigCandidate(gpa, io, path, "{s}/Contents/LoL/DATA/CFG/game.cfg")) |p| return p;
    if (tryConfigCandidate(gpa, io, path, "{s}/Contents/LoL/Config/game.cfg")) |p| return p;
    return null;
}

fn tryConfigCandidate(gpa: std.mem.Allocator, io: Io, path: []const u8, comptime fmt: []const u8) ?[]u8 {
    const p = std.fmt.allocPrint(gpa, fmt, .{path}) catch return null;
    if (pathExists(io, p)) return p;
    gpa.free(p);
    return null;
}

/// Best-effort detection of installed League of Legends game.cfg files.
pub fn findInstalledGames(gpa: std.mem.Allocator, io: Io, manual: []const []u8) std.ArrayList([]u8) {
    var result: std.ArrayList([]u8) = .empty;
    var raw: std.ArrayList([]const u8) = .empty;
    defer raw.deinit(gpa);

    const os = @import("builtin").os.tag;
    if (os == .windows) {
        const queries = [_][]const []const u8{
            &.{ "reg.exe", "query", "HKCU\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall", "/s", "/v", "InstallLocation" },
            &.{ "reg.exe", "query", "HKCU\\Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\Shell\\MuiCache", "/s", "/v" },
        };
        for (queries) |argv| {
            const res = std.process.run(gpa, io, .{ .argv = argv, .stdout_limit = .limited(4 * 1024 * 1024) }) catch continue;
            defer gpa.free(res.stdout);
            defer gpa.free(res.stderr);
            var it = std.mem.splitScalar(u8, res.stdout, '\n');
            while (it.next()) |raw_line| {
                const line = std.mem.trim(u8, raw_line, " \t\r");
                if (std.ascii.findIgnoreCase(line, "league of legends.exe")) |idx| {
                    if (idx > 0) {
                        const prefix = std.mem.trim(u8, line[0..idx], " \t");
                        const loc = std.mem.trim(u8, prefix, "\"");
                        if (loc.len > 0) raw.append(gpa, loc) catch {};
                    }
                } else if (std.ascii.findIgnoreCase(line, "InstallLocation")) |_| {
                    if (std.mem.indexOf(u8, line, "REG_SZ")) |idx| {
                        const val = std.mem.trim(u8, line[idx + 6 ..], " \t\r");
                        if (val.len > 0) raw.append(gpa, val) catch {};
                    }
                }
            }
        }
        // Also try the default install locations, including the Chinese server
        // (Tencent / WeGame) layout.
        const defaults = [_][]const u8{
            "C:\\Riot Games\\League of Legends",
            "C:\\Program Files (x86)\\LeagueOfLegends",
            "C:\\Program Files\\LeagueOfLegends",
            "C:\\LeagueOfLegends",
            "C:\\WeGameApps\\英雄联盟",
            "C:\\Program Files (x86)\\WeGameApps\\英雄联盟",
            "D:\\WeGameApps\\英雄联盟",
            "D:\\LeagueOfLegends",
        };
        for (defaults) |p| raw.append(gpa, p) catch {};
    } else if (os == .macos) {
        const res = std.process.run(gpa, io, .{ .argv = &.{ "mdfind", "kMDItemCFBundleIdentifier==com.riotgames.leagueoflegends" }, .stdout_limit = .limited(4 * 1024 * 1024) }) catch null;
        if (res) |r| {
            defer gpa.free(r.stdout);
            defer gpa.free(r.stderr);
            var it = std.mem.splitScalar(u8, r.stdout, '\n');
            while (it.next()) |line| {
                const p = std.mem.trim(u8, line, " \t\r");
                if (p.len > 0) raw.append(gpa, p) catch {};
            }
        }
    }

    // Add manual entries first and deduplicate by normalized path.
    for (manual) |m| {
        if (configFilePath(gpa, io, m)) |cfg| {
            addUnique(gpa, &result, cfg);
        }
    }
    for (raw.items) |p| {
        if (configFilePath(gpa, io, p)) |cfg| addUnique(gpa, &result, cfg);
    }
    std.mem.sort([]u8, result.items, {}, struct {
        fn less(_: void, a: []u8, b: []u8) bool {
            return std.ascii.orderIgnoreCase(a, b) == .lt;
        }
    }.less);
    return result;
}

fn addUnique(gpa: std.mem.Allocator, list: *std.ArrayList([]u8), path: []u8) void {
    for (list.items) |p| {
        if (std.ascii.eqlIgnoreCase(p, path)) {
            gpa.free(path);
            return;
        }
    }
    list.append(gpa, path) catch gpa.free(path);
}
