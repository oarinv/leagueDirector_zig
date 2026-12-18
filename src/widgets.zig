const std = @import("std");
const i18n = @import("i18n.zig");
const dvui = @import("dvui");
const model = @import("model.zig");

pub const label_width: f32 = 150;

pub fn row(id_extra: usize, label: []const u8) *dvui.BoxWidget {
    const b = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .id_extra = id_extra,
        .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 },
    });
    i18n.labelNoFmt(@src(), i18n.tr(label), .{}, .{
        .min_size_content = .{ .w = label_width, .h = 0 },
        .gravity_y = 0.5,
        .id_extra = id_extra,
    });
    return b;
}

pub fn separator(id_extra: usize) void {
    _ = dvui.separator(@src(), .{ .expand = .horizontal, .min_size_content = .{ .w = 10, .h = 1 }, .margin = .{ .y = 3 }, .id_extra = id_extra });
}

pub fn floatInput(value: *f64, min: ?f64, max: ?f64, id_extra: usize, width: f32) bool {
    const res = dvui.textEntryNumber(@src(), f64, .{
        .value = value,
        .min = min,
        .max = max,
    }, .{
        .id_extra = id_extra,
        .min_size_content = .{ .w = width, .h = 0 },
        .expand = .horizontal,
    });
    return res.changed;
}

pub fn vectorInput(v: *model.Vec3, mins: [3]?f64, maxs: [3]?f64, id_extra: usize) bool {
    var changed = false;
    var b = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = id_extra, .padding = .{} });
    defer b.deinit();
    const names = [_][]const u8{ "X", "Y", "Z" };
    const vals = [_]*f64{ &v.x, &v.y, &v.z };
    inline for (0..3) |i| {
        i18n.label(@src(), "{s}", .{names[i]}, .{ .gravity_y = 0.5, .id_extra = id_extra * 10 + i });
        if (floatInput(vals[i], mins[i], maxs[i], id_extra * 10 + i + 1, 70)) changed = true;
    }
    return changed;
}

pub fn colorInput(c: *model.Color, id_extra: usize) bool {
    var changed = false;
    var b = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = id_extra, .padding = .{} });
    defer b.deinit();
    const names = [_][]const u8{ "R", "G", "B", "A" };
    const vals = [_]*f64{ &c.r, &c.g, &c.b, &c.a };
    inline for (0..4) |i| {
        i18n.label(@src(), "{s}", .{names[i]}, .{ .gravity_y = 0.5, .id_extra = id_extra * 10 + i });
        if (floatInput(vals[i], 0, 1, id_extra * 10 + i + 1, 48)) changed = true;
    }
    const swatch_color = dvui.Color{
        .r = @intFromFloat(std.math.clamp(c.r, 0, 1) * 255),
        .g = @intFromFloat(std.math.clamp(c.g, 0, 1) * 255),
        .b = @intFromFloat(std.math.clamp(c.b, 0, 1) * 255),
        .a = @intFromFloat(std.math.clamp(c.a, 0, 1) * 255),
    };
    var sw = dvui.box(@src(), .{}, .{
        .min_size_content = .{ .w = 20, .h = 16 },
        .background = true,
        .color_fill = .{ .color = swatch_color },
        .border = .all(1),
        .color_border = .{ .color = .{ .r = 200, .g = 200, .b = 200 } },
        .gravity_y = 0.5,
        .id_extra = id_extra * 10 + 9,
    });
    defer sw.deinit();
    return changed;
}

pub fn checkboxInput(value: *bool, label: ?[]const u8, id_extra: usize) bool {
    const tr_label: ?[]const u8 = if (label) |l| i18n.tr(l) else null;
    return dvui.checkbox(@src(), value, tr_label, .{ .id_extra = id_extra, .gravity_y = 0.5 });
}

pub fn textEntryString(buf: []u8, placeholder: ?[]const u8, id_extra: usize, expand: bool) struct { changed: bool, text: []const u8 } {
    const tr_placeholder: ?[]const u8 = if (placeholder) |p| i18n.tr(p) else null;
    var te = dvui.textEntry(@src(), .{
        .text = .{ .buffer = buf },
        .placeholder = tr_placeholder,
    }, .{
        .id_extra = id_extra,
        .min_size_content = .{ .w = 120, .h = 0 },
        .expand = if (expand) .horizontal else .none,
    });
    const changed = te.text_changed;
    const text = te.getText();
    te.deinit();
    return .{ .changed = changed, .text = text };
}
