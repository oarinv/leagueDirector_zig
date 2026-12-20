const std = @import("std");
const dvui = @import("dvui");
const Io = std.Io;
const settings = @import("settings.zig");

pub const Lang = settings.Language;

var current: Lang = .zh;
var base_allocator: std.mem.Allocator = std.heap.page_allocator;
var arena: ?std.heap.ArenaAllocator = null;
var zh_map: std.StringHashMapUnmanaged([]const u8) = .empty;
var en_map: std.StringHashMapUnmanaged([]const u8) = .empty;
var ko_map: std.StringHashMapUnmanaged([]const u8) = .empty;
var ja_map: std.StringHashMapUnmanaged([]const u8) = .empty;
var hant_map: std.StringHashMapUnmanaged([]const u8) = .empty;

/// Load UI language tables from resources/lang/*.json.
pub fn init(allocator: std.mem.Allocator, io: Io) void {
    base_allocator = allocator;
    arena = std.heap.ArenaAllocator.init(allocator);
    loadMap(&zh_map, io, "lang/zh.json");
    loadMap(&en_map, io, "lang/en.json");
    loadMap(&ko_map, io, "lang/ko.json");
    loadMap(&ja_map, io, "lang/ja.json");
    loadMap(&hant_map, io, "lang/zh-Hant.json");
}

pub fn deinit() void {
    if (arena) |*a| a.deinit();
    arena = null;
    zh_map = .empty;
    en_map = .empty;
    ko_map = .empty;
    ja_map = .empty;
    hant_map = .empty;
}

fn loadMap(map: *std.StringHashMapUnmanaged([]const u8), io: Io, rel: []const u8) void {
    const a = if (arena) |*ar| ar.allocator() else return;
    const path = settings.resourcePath(base_allocator, io, rel) catch return;
    defer base_allocator.free(path);
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, base_allocator, .limited(4 * 1024 * 1024)) catch return;
    defer base_allocator.free(bytes);
    const root = std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{ .allocate = .alloc_always }) catch return;
    if (root != .object) return;
    var it = root.object.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.* != .string) continue;
        map.put(a, entry.key_ptr.*, entry.value_ptr.string) catch {};
    }
}

pub fn setLang(lang: Lang) void {
    current = lang;
}

fn mapFor(lang: Lang) *std.StringHashMapUnmanaged([]const u8) {
    return switch (lang) {
        .zh => &zh_map,
        .en => &en_map,
        .ko => &ko_map,
        .ja => &ja_map,
        .zh_hant => &hant_map,
    };
}

pub const all_langs = [_]Lang{ .zh, .en, .ko, .ja, .zh_hant };

pub fn currentLang() Lang {
    return current;
}

pub fn langFromIndex(index: usize) Lang {
    return if (index < all_langs.len) all_langs[index] else .zh;
}

pub fn langIndex(lang: Lang) usize {
    for (all_langs, 0..) |item, i| {
        if (item == lang) return i;
    }
    return 0;
}

pub fn langKey(lang: Lang) []const u8 {
    return switch (lang) {
        .zh => "simplified_chinese",
        .en => "english",
        .ko => "korean",
        .ja => "japanese",
        .zh_hant => "traditional_chinese",
    };
}

/// Translate a language key using the loaded configuration.
pub fn tr(key: []const u8) []const u8 {
    if (mapFor(current).get(key)) |v| return v;
    if (mapFor(.en).get(key)) |v| return v;
    if (zh_map.get(key)) |v| return v;
    return key;
}

pub fn t(key: []const u8) []const u8 {
    return tr(key);
}

fn appendBytes(buf: []u8, pos: *usize, bytes: []const u8) void {
    const available = buf.len - pos.*;
    const n = @min(available, bytes.len);
    @memcpy(buf[pos.* .. pos.* + n], bytes[0..n]);
    pos.* += n;
}

fn renderArg(buf: []u8, pos: *usize, spec: []const u8, arg: anytype) void {
    const T = @TypeOf(arg);
    const info = @typeInfo(T);
    const is_str = switch (info) {
        .pointer => |p| p.size == .slice and p.child == u8,
        else => false,
    };
    if (comptime is_str) {
        appendBytes(buf, pos, arg);
        return;
    }
    var tmp: [128]u8 = undefined;
    const text: []const u8 = switch (info) {
        .int, .comptime_int => std.fmt.bufPrint(&tmp, "{d}", .{arg}) catch "",
        .float, .comptime_float => blk: {
            if (std.mem.eql(u8, spec, "d:.2")) break :blk std.fmt.bufPrint(&tmp, "{d:.2}", .{arg}) catch "";
            if (std.mem.eql(u8, spec, "d:.1")) break :blk std.fmt.bufPrint(&tmp, "{d:.1}", .{arg}) catch "";
            if (std.mem.eql(u8, spec, "d:.4")) break :blk std.fmt.bufPrint(&tmp, "{d:.4}", .{arg}) catch "";
            if (std.mem.eql(u8, spec, "d:.0")) break :blk std.fmt.bufPrint(&tmp, "{d:.0}", .{arg}) catch "";
            break :blk std.fmt.bufPrint(&tmp, "{d}", .{arg}) catch "";
        },
        else => std.fmt.bufPrint(&tmp, "{any}", .{arg}) catch "",
    };
    appendBytes(buf, pos, text);
}

fn formatInto(buf: []u8, tpl: []const u8, args: anytype) []const u8 {
    if (std.mem.indexOfScalar(u8, tpl, '{') == null) return tpl;
    var out_pos: usize = 0;
    var tpl_pos: usize = 0;
    var arg_failed = false;
    inline for (args) |arg| {
        while (!arg_failed) {
            const open = std.mem.indexOfScalarPos(u8, tpl, tpl_pos, '{') orelse {
                arg_failed = true;
                break;
            };
            const close = std.mem.indexOfScalarPos(u8, tpl, open + 1, '}') orelse {
                arg_failed = true;
                break;
            };
            appendBytes(buf, &out_pos, tpl[tpl_pos..open]);
            renderArg(buf, &out_pos, tpl[open + 1 .. close], arg);
            tpl_pos = close + 1;
            break;
        }
    }
    if (tpl_pos < tpl.len) appendBytes(buf, &out_pos, tpl[tpl_pos..]);
    return buf[0..out_pos];
}

pub fn label(src: std.builtin.SourceLocation, key: []const u8, args: anytype, opts: dvui.Options) void {
    const tpl = tr(key);
    if (std.mem.indexOfScalar(u8, tpl, '{') == null) {
        dvui.labelNoFmt(src, tpl, .{}, opts);
        return;
    }
    var buf: [4096]u8 = undefined;
    const text = formatInto(&buf, tpl, args);
    dvui.labelNoFmt(src, text, .{}, opts);
}

pub fn labelNoFmt(src: std.builtin.SourceLocation, key: []const u8, init_opts: dvui.LabelWidget.InitOptions, opts: dvui.Options) void {
    dvui.labelNoFmt(src, tr(key), init_opts, opts);
}

pub fn button(src: std.builtin.SourceLocation, key: []const u8, init_opts: dvui.ButtonWidget.InitOptions, opts: dvui.Options) bool {
    return dvui.button(src, tr(key), init_opts, opts);
}

pub fn formatBuf(buf: []u8, key: []const u8, args: anytype) ![]const u8 {
    const tpl = tr(key);
    if (std.mem.indexOfScalar(u8, tpl, '{') == null) {
        const n = @min(buf.len, tpl.len);
        @memcpy(buf[0..n], tpl[0..n]);
        return buf[0..n];
    }
    return formatInto(buf, tpl, args);
}
