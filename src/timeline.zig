const std = @import("std");
const i18n = @import("i18n.zig");
const dvui = @import("dvui");
const model = @import("model.zig");
const state = @import("state.zig");
const sequence = @import("sequence.zig");
const widgets = @import("widgets.zig");
const panels = @import("panels.zig");

const TrackName = sequence.TrackName;
const SeqValue = sequence.SeqValue;

fn nowNs(app: *state.App) i128 {
    return std.Io.Clock.real.now(app.io).nanoseconds;
}

fn forEachKeyframe(app: *state.App, comptime cb: anytype) void {
    for (&app.seq.tracks, 0..) |*track, ti| {
        for (track.items) |*kf| {
            cb(app, ti, kf);
        }
    }
}

fn selectedCount(app: *state.App) usize {
    var count: usize = 0;
    for (app.seq.tracks) |track| {
        for (track.items) |kf| {
            if (app.tl.isSelected(kf.id)) count += 1;
        }
    }
    return count;
}

fn findById(app: *state.App, id: u64) ?struct { track: usize, kf: *sequence.Keyframe } {
    for (&app.seq.tracks, 0..) |*track, ti| {
        for (track.items) |*kf| {
            if (kf.id == id) return .{ .track = ti, .kf = kf };
        }
    }
    return null;
}

pub fn currentValueForTrack(app: *state.App, name: TrackName) SeqValue {
    return switch (name) {
        .playbackSpeed => .{ .float = app.playback.speed },
        .cameraPosition => .{ .vector = app.render.cameraPosition },
        .cameraRotation => .{ .vector = app.render.cameraRotation },
        .fieldOfView => .{ .float = app.render.fieldOfView },
        .nearClip => .{ .float = app.render.nearClip },
        .farClip => .{ .float = app.render.farClip },
        .navGridOffset => .{ .float = app.render.navGridOffset },
        .skyboxRotation => .{ .float = app.render.skyboxRotation },
        .skyboxRadius => .{ .float = app.render.skyboxRadius },
        .skyboxOffset => .{ .float = app.render.skyboxOffset },
        .sunDirection => .{ .vector = app.render.sunDirection },
        .depthFogEnabled => .{ .boolean = app.render.depthFogEnabled },
        .depthFogStart => .{ .float = app.render.depthFogStart },
        .depthFogEnd => .{ .float = app.render.depthFogEnd },
        .depthFogIntensity => .{ .float = app.render.depthFogIntensity },
        .depthFogColor => .{ .color = app.render.depthFogColor },
        .heightFogEnabled => .{ .boolean = app.render.heightFogEnabled },
        .heightFogStart => .{ .float = app.render.heightFogStart },
        .heightFogEnd => .{ .float = app.render.heightFogEnd },
        .heightFogIntensity => .{ .float = app.render.heightFogIntensity },
        .heightFogColor => .{ .color = app.render.heightFogColor },
        .depthOfFieldEnabled => .{ .boolean = app.render.depthOfFieldEnabled },
        .depthOfFieldCircle => .{ .float = app.render.depthOfFieldCircle },
        .depthOfFieldWidth => .{ .float = app.render.depthOfFieldWidth },
        .depthOfFieldNear => .{ .float = app.render.depthOfFieldNear },
        .depthOfFieldMid => .{ .float = app.render.depthOfFieldMid },
        .depthOfFieldFar => .{ .float = app.render.depthOfFieldFar },
    };
}

pub fn addKeyframe(app: *state.App, name: TrackName) void {
    const now = nowNs(app);
    const t = app.playback.currentTime(now);
    const value = currentValueForTrack(app, name);
    _ = app.seq.addKeyframe(name, t, value, now) catch return;
}

fn deleteSelected(app: *state.App) void {
    if (app.tl.selected.items.len == 0) return;
    const now = nowNs(app);
    app.seq.deleteIds(app.tl.selected.items, now);
    app.tl.clearSelection();
}

fn selectAllKeyframes(app: *state.App) void {
    app.tl.selected.clearRetainingCapacity();
    for (app.seq.tracks) |track| {
        for (track.items) |kf| {
            app.tl.selected.append(app.gpa, kf.id) catch {};
        }
    }
}

fn selectAdjacent(app: *state.App) void {
    var to_add: std.ArrayList(u64) = .empty;
    defer to_add.deinit(app.gpa);
    const selected_copy = app.gpa.dupe(u64, app.tl.selected.items) catch return;
    defer app.gpa.free(selected_copy);
    for (selected_copy) |sid| {
        const found = findById(app, sid) orelse continue;
        const t = found.kf.time;
        for (app.seq.tracks) |track| {
            for (track.items) |kf| {
                if (@abs(kf.time - t) < 0.05) {
                    if (!app.tl.isSelected(kf.id)) {
                        var dup = false;
                        for (to_add.items) |aid| if (aid == kf.id) {
                            dup = true;
                            break;
                        };
                        if (!dup) to_add.append(app.gpa, kf.id) catch {};
                    }
                }
            }
        }
    }
    for (to_add.items) |id| app.tl.selected.append(app.gpa, id) catch {};
}

fn selectStep(app: *state.App, forward: bool) void {
    var next_ids: std.ArrayList(u64) = .empty;
    defer next_ids.deinit(app.gpa);
    const selected_copy = app.gpa.dupe(u64, app.tl.selected.items) catch return;
    defer app.gpa.free(selected_copy);
    for (selected_copy) |sid| {
        const found = findById(app, sid) orelse continue;
        const items = app.seq.tracks[found.track].items;
        const cur_t = found.kf.time;
        var best: ?*sequence.Keyframe = null;
        for (items) |*kf| {
            if (kf.id == sid) continue;
            if (forward) {
                if (kf.time > cur_t + 1e-9) {
                    if (best == null or kf.time < best.?.time) best = kf;
                }
            } else {
                if (kf.time < cur_t - 1e-9) {
                    if (best == null or kf.time > best.?.time) best = kf;
                }
            }
        }
        if (best) |b| next_ids.append(app.gpa, b.id) catch {};
    }
    if (next_ids.items.len > 0) {
        app.tl.clearSelection();
        for (next_ids.items) |id| app.tl.selected.append(app.gpa, id) catch {};
    }
}

fn seekSelectedKeyframe(app: *state.App) void {
    var sum: f64 = 0;
    var count: usize = 0;
    for (app.seq.tracks) |track| {
        for (track.items) |kf| {
            if (app.tl.isSelected(kf.id)) {
                sum += kf.time;
                count += 1;
            }
        }
    }
    if (count > 0) {
        app.shared.pause(sum / @as(f64, @floatFromInt(count)));
    }
}

fn pruneSelection(app: *state.App) void {
    var i: usize = 0;
    while (i < app.tl.selected.items.len) {
        if (findById(app, app.tl.selected.items[i]) == null) {
            _ = app.tl.selected.orderedRemove(i);
        } else {
            i += 1;
        }
    }
}

fn duplicateSelectedNoUndo(app: *state.App, now: i128) void {
    const selected_copy = app.gpa.dupe(u64, app.tl.selected.items) catch return;
    defer app.gpa.free(selected_copy);
    var new_ids: std.ArrayList(u64) = .empty;
    defer new_ids.deinit(app.gpa);
    for (selected_copy) |sid| {
        const found = findById(app, sid) orelse continue;
        const new_kf = sequence.Keyframe{
            .id = app.seq.next_id,
            .time = found.kf.time,
            .value = found.kf.value,
            .blend = found.kf.blend,
        };
        app.seq.tracks[found.track].append(app.gpa, new_kf) catch continue;
        new_ids.append(app.gpa, new_kf.id) catch {};
        app.seq.next_id += 1;
    }
    if (new_ids.items.len > 0) {
        app.seq.sortAll();
        app.tl.selected.clearRetainingCapacity();
        for (new_ids.items) |id| app.tl.selected.append(app.gpa, id) catch {};
        app.seq.markChanged(now);
    }
}

pub fn handleAction(app: *state.App, name: []const u8) void {
    const now = nowNs(app);
    if (std.mem.eql(u8, name, "sequence_del_kf")) {
        deleteSelected(app);
    } else if (std.mem.eql(u8, name, "sequence_next_kf")) {
        selectStep(app, true);
    } else if (std.mem.eql(u8, name, "sequence_prev_kf")) {
        selectStep(app, false);
    } else if (std.mem.eql(u8, name, "sequence_adj_kf")) {
        selectAdjacent(app);
    } else if (std.mem.eql(u8, name, "sequence_all_kf")) {
        selectAllKeyframes(app);
    } else if (std.mem.eql(u8, name, "sequence_seek_kf")) {
        seekSelectedKeyframe(app);
    } else if (std.mem.eql(u8, name, "sequence_apply")) {
        app.setSequencing(!app.seq.sequencing);
    } else if (std.mem.eql(u8, name, "sequence_play")) {
        app.setSequencing(true);
        if (app.seq.startTime()) |st| {
            app.shared.play(st);
        } else {
            app.shared.play(null);
        }
    } else if (std.mem.eql(u8, name, "sequence_new")) {
        app.prompt = .new_sequence;
        @memset(&app.prompt_buf, 0);
    } else if (std.mem.eql(u8, name, "sequence_copy")) {
        app.prompt = .copy_sequence;
        @memset(&app.prompt_buf, 0);
    } else if (std.mem.eql(u8, name, "sequence_clear")) {
        app.seq.clearKeyframes(now);
        app.tl.clearSelection();
    } else if (std.mem.eql(u8, name, "sequence_undo")) {
        app.seq.undo();
        app.seq.markChanged(now);
    } else if (std.mem.eql(u8, name, "sequence_redo")) {
        app.seq.redo();
        app.seq.markChanged(now);
    } else if (std.mem.eql(u8, name, "kf_position")) {
        addKeyframe(app, .cameraPosition);
    } else if (std.mem.eql(u8, name, "kf_rotation")) {
        addKeyframe(app, .cameraRotation);
    } else if (std.mem.eql(u8, name, "kf_speed")) {
        addKeyframe(app, .playbackSpeed);
    } else if (std.mem.eql(u8, name, "kf_fov")) {
        addKeyframe(app, .fieldOfView);
    } else if (std.mem.eql(u8, name, "kf_near_clip")) {
        addKeyframe(app, .nearClip);
    } else if (std.mem.eql(u8, name, "kf_far_clip")) {
        addKeyframe(app, .farClip);
    } else if (std.mem.eql(u8, name, "kf_nav_grid")) {
        addKeyframe(app, .navGridOffset);
    } else if (std.mem.eql(u8, name, "kf_sky_rotation")) {
        addKeyframe(app, .skyboxRotation);
    } else if (std.mem.eql(u8, name, "kf_sky_radius")) {
        addKeyframe(app, .skyboxRadius);
    } else if (std.mem.eql(u8, name, "kf_sky_offset")) {
        addKeyframe(app, .skyboxOffset);
    } else if (std.mem.eql(u8, name, "kf_sun_direction")) {
        addKeyframe(app, .sunDirection);
    } else if (std.mem.eql(u8, name, "kf_depth_fog_enable")) {
        addKeyframe(app, .depthFogEnabled);
    } else if (std.mem.eql(u8, name, "kf_depth_fog_start")) {
        addKeyframe(app, .depthFogStart);
    } else if (std.mem.eql(u8, name, "kf_depth_fog_end")) {
        addKeyframe(app, .depthFogEnd);
    } else if (std.mem.eql(u8, name, "kf_depth_fog_intensity")) {
        addKeyframe(app, .depthFogIntensity);
    } else if (std.mem.eql(u8, name, "kf_depth_fog_color")) {
        addKeyframe(app, .depthFogColor);
    } else if (std.mem.eql(u8, name, "kf_height_fog_enable")) {
        addKeyframe(app, .heightFogEnabled);
    } else if (std.mem.eql(u8, name, "kf_height_fog_start")) {
        addKeyframe(app, .heightFogStart);
    } else if (std.mem.eql(u8, name, "kf_height_fog_end")) {
        addKeyframe(app, .heightFogEnd);
    } else if (std.mem.eql(u8, name, "kf_height_fog_intensity")) {
        addKeyframe(app, .heightFogIntensity);
    } else if (std.mem.eql(u8, name, "kf_height_fog_color")) {
        addKeyframe(app, .heightFogColor);
    } else if (std.mem.eql(u8, name, "kf_dof_enabled")) {
        addKeyframe(app, .depthOfFieldEnabled);
    } else if (std.mem.eql(u8, name, "kf_dof_circle")) {
        addKeyframe(app, .depthOfFieldCircle);
    } else if (std.mem.eql(u8, name, "kf_dof_width")) {
        addKeyframe(app, .depthOfFieldWidth);
    } else if (std.mem.eql(u8, name, "kf_dof_near")) {
        addKeyframe(app, .depthOfFieldNear);
    } else if (std.mem.eql(u8, name, "kf_dof_mid")) {
        addKeyframe(app, .depthOfFieldMid);
    } else if (std.mem.eql(u8, name, "kf_dof_far")) {
        addKeyframe(app, .depthOfFieldFar);
    }
}

fn drawTextAt(rs: dvui.RectScale, text: []const u8, x_nat: f32, y_nat: f32, color: dvui.Color) void {
    const p = rs.pointToPhysical(.{ .x = x_nat, .y = y_nat });
    dvui.renderText(.{
        .font = dvui.Font.theme(.body),
        .text = text,
        .rs = rs,
        .p = p,
        .color = color,
    }) catch {};
}

fn drawDiamond(rs: dvui.RectScale, cx: f32, cy: f32, half_nat: f32, color: dvui.Color) void {
    const p = rs.pointToPhysical(.{ .x = cx, .y = cy });
    const h = half_nat * rs.s;
    var builder: dvui.Path.Builder = .init(dvui.currentWindow().lifo());
    defer builder.deinit();
    builder.addPoint(.{ .x = p.x, .y = p.y - h });
    builder.addPoint(.{ .x = p.x + h, .y = p.y });
    builder.addPoint(.{ .x = p.x, .y = p.y + h });
    builder.addPoint(.{ .x = p.x - h, .y = p.y });
    builder.build().fillConvex(.{ .color = .{ .color = color }, .fade = 0 });
}

fn copyTimeString(t: f64) [16]u8 {
    return model.formatTime(t);
}

fn formatValue(buf: []u8, value: SeqValue) []const u8 {
    return switch (value) {
        .float => |v| std.fmt.bufPrint(buf, "{d:.3}", .{v}) catch "",
        .boolean => |b| if (b) "true" else "false",
        .vector => |v| std.fmt.bufPrint(buf, "({d:.2}, {d:.2}, {d:.2})", .{ v.x, v.y, v.z }) catch "",
        .color => |c| std.fmt.bufPrint(buf, "({d:.2}, {d:.2}, {d:.2}, {d:.2})", .{ c.r, c.g, c.b, c.a }) catch "",
    };
}

const Hit = struct {
    track: usize,
    id: u64,
};

fn hitKeyframe(app: *state.App, mx: f32, my: f32) ?Hit {
    const tl = &app.tl;
    if (my < tl.ruler_height or mx < tl.header_width) return null;
    const row_f = (my - tl.ruler_height) / tl.row_height;
    const track_idx_floor: usize = @intFromFloat(@floor(@max(row_f, 0)));
    var best: ?Hit = null;
    var best_dist: f32 = 8.0;
    // Search nearby rows (in case of overlapping keyframes from other rows is not needed; same row only).
    if (track_idx_floor < sequence.track_count) {
        const track = &app.seq.tracks[track_idx_floor];
        const cy = tl.ruler_height + (@as(f32, @floatFromInt(track_idx_floor)) + 0.5) * tl.row_height;
        for (track.items) |kf| {
            const kx = tl.header_width + @as(f32, @floatCast((kf.time - tl.view_start) * tl.zoom));
            const dx = kx - mx;
            const dy = cy - my;
            const dist = @sqrt(dx * dx + dy * dy);
            if (dist <= best_dist) {
                best_dist = dist;
                best = .{ .track = track_idx_floor, .id = kf.id };
            }
        }
    }
    return best;
}

fn hitPlus(app: *state.App, mx: f32, my: f32) ?usize {
    const tl = &app.tl;
    if (mx < tl.header_width - 22 or mx > tl.header_width or my < tl.ruler_height) return null;
    const row = @floor((my - tl.ruler_height) / tl.row_height);
    if (row < 0 or row >= @as(f32, @floatFromInt(sequence.track_count))) return null;
    return @intFromFloat(row);
}

fn timeAtX(app: *state.App, mx: f32) f64 {
    return app.tl.view_start + (@as(f64, mx) - @as(f64, app.tl.header_width)) / app.tl.zoom;
}

fn xAtTime(app: *state.App, t: f64) f32 {
    return app.tl.header_width + @as(f32, @floatCast((t - app.tl.view_start) * app.tl.zoom));
}

fn snapTime(app: *state.App, time_in: f64, primary_track: usize, now: i128) f64 {
    const tl = &app.tl;
    const tol_time = (4.0 / @as(f64, @floatCast(dvui.windowNaturalScale()))) / tl.zoom;
    var t = time_in;
    // Snap to playback cursor.
    const cursor = app.playback.currentTime(now);
    if (@abs(t - cursor) < tol_time) return cursor;
    // Snap to keyframes in other tracks.
    var best: ?f64 = null;
    var best_dist = tol_time;
    for (app.seq.tracks, 0..) |track, ti| {
        if (ti == primary_track) continue;
        for (track.items) |kf| {
            if (tl.isSelected(kf.id)) continue;
            const d = @abs(kf.time - t);
            if (d < best_dist) {
                best_dist = d;
                best = kf.time;
            }
        }
    }
    if (best) |b| t = b;
    return t;
}

pub fn timelinePanel(app: *state.App) void {
    const now = nowNs(app);
    pruneSelection(app);

    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both });
    defer scroll.deinit();

    var root = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(5) });
    defer root.deinit();

    // Playback controls row.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        const play_label = if (app.playback.seeking) "seeking" else if (app.playback.paused) "play" else "pause";
        var play_btn = i18n.button(@src(), play_label, .{}, .{ .min_size_content = .{ .w = 66, .h = 0 } });
        _ = &play_btn;
        if (play_btn) {
            if (!app.playback.seeking) app.shared.togglePlay();
        }
        i18n.label(@src(), "speed", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 8 }, .id_extra = 1 });
        var speed_f: f32 = @floatCast(app.playback.speed);
        if (dvui.sliderEntry(@src(), "{d:0.2}", .{ .value = &speed_f, .min = 0, .max = 8, .interval = 0.1 }, .{ .expand = .horizontal, .id_extra = 2, .min_size_content = .{ .w = 100, .h = 0 } })) {
            const speed: f64 = @floatCast(speed_f);
            if (speed != app.playback.speed) app.shared.setPlaybackSpeed(speed);
        }
        const speeds = [_]f64{ 0.5, 1, 2, 4 };
        const speed_labels = [_][]const u8{ "x0.5", "x1", "x2", "x4" };
        inline for (speeds, 0..) |s, i| {
            if (i18n.button(@src(), speed_labels[i], .{}, .{ .id_extra = 10 + i, .margin = .{ .x = 2 } })) {
                app.shared.setPlaybackSpeed(s);
            }
        }
    }

    // Time jump buttons.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        const deltas = [_]i32{ -120, -60, -30, -10, -5, 5, 10, 30, 60, 120 };
        inline for (deltas, 0..) |d, i| {
            var buf: [16]u8 = undefined;
            const label = if (d > 0)
                std.fmt.bufPrint(&buf, "+{d}s", .{d}) catch "button"
            else
                std.fmt.bufPrint(&buf, "{d}s", .{d}) catch "button";
            if (i18n.button(@src(), label, .{}, .{ .id_extra = 20 + i, .min_size_content = .{ .w = 46, .h = 0 }, .margin = .{ .x = 1 } })) {
                app.shared.adjustTime(@floatFromInt(d));
            }
        }
    }

    // Time slider.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        const cur = app.playback.currentTime(now);
        const time_buf = copyTimeString(cur);
        i18n.label(@src(), "{s}", .{std.mem.sliceTo(&time_buf, 0)}, .{ .gravity_y = 0.5, .id_extra = 30, .min_size_content = .{ .w = 72, .h = 0 } });
        var tval_f: f32 = @floatCast(cur);
        const len = if (app.playback.length > 0) app.playback.length else @as(f64, 1);
        if (dvui.sliderEntry(@src(), "{d:0.2}", .{ .value = &tval_f, .min = 0, .max = @floatCast(len), .interval = 0.05 }, .{ .expand = .horizontal, .id_extra = 31, .min_size_content = .{ .w = 100, .h = 0 } })) {
            const tval: f64 = @floatCast(tval_f);
            if (@abs(tval - app.playback.currentTime(now)) > 1e-6) {
                app.shared.setPlaybackTime(tval);
            }
        }
    }

    // Horizontal time scroll row.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        i18n.label(@src(), "time_scroll", .{}, .{ .gravity_y = 0.5, .id_extra = 32 });
        var max_time: f32 = @floatCast(@max(app.playback.length, 0));
        for (app.seq.tracks) |track| {
            for (track.items) |kf| {
                max_time = @max(max_time, @as(f32, @floatCast(kf.time)));
            }
        }
        if (max_time < 1.0) max_time = 1.0;
        var view_f: f32 = @floatCast(@max(app.tl.view_start, 0));
        if (dvui.sliderEntry(@src(), "{d:0.1}", .{ .value = &view_f, .min = 0, .max = max_time, .interval = 0.1 }, .{ .expand = .horizontal, .id_extra = 33, .min_size_content = .{ .w = 100, .h = 0 } })) {
            app.tl.view_start = @max(0, @as(f64, @floatCast(view_f)));
        }
    }

    // Sequence selector row.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        var name_buf: [160]u8 = undefined;
        const label = std.fmt.bufPrint(&name_buf, "{s}  ▼", .{app.seq.name}) catch app.seq.name;
        if (i18n.button(@src(), label, .{}, .{ .expand = .horizontal, .id_extra = 40 })) {
            app.seq_list_open = !app.seq_list_open;
        }
        if (i18n.button(@src(), "open_folder", .{}, .{ .id_extra = 41, .margin = .{ .x = 4 } })) {
            if (dvui.dialogNativeFolderSelect(app.gpa, .{ .title = i18n.tr("choose_sequence_folder"), .path = app.seq.dir }) catch null) |p| {
                defer app.gpa.free(p);
                app.setSequenceDirectory(p);
                app.tl.clearSelection();
            }
        }

        // Scrollable sequence list popup with independent vertical/horizontal scrollbars.
        if (dvui.popup(@src(), .{ .open_flag = &app.seq_list_open }, .{ .id_extra = 45 })) |pop| {
            defer pop.deinit();
            const arena = dvui.currentWindow().arena();
            var names: std.ArrayList([]const u8) = .empty;
            for (app.seq.names.items) |n| names.append(arena, n) catch {};
            if (names.items.len == 0) names.append(arena, app.seq.name) catch {};

            var sc = dvui.scrollArea(@src(), .{ .vertical = .auto, .vertical_bar = .auto, .horizontal = .auto, .horizontal_bar = .auto }, .{
                .expand = .both,
                .id_extra = 46,
                .min_size_content = .{ .w = 320, .h = 200 },
                .max_size_content = .size(.{ .w = 320, .h = 200 }),
            });
            defer sc.deinit();

            for (names.items, 0..) |n, i| {
                const row_w: f32 = @as(f32, @floatFromInt(n.len)) * 6.5 + 40.0;
                var item = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = 100 + i, .min_size_content = .{ .w = @max(row_w, 300.0), .h = 0 }, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
                defer item.deinit();
                const is_current = std.mem.eql(u8, n, app.seq.name);
                const item_label = if (is_current)
                    std.fmt.allocPrint(arena, "✓ {s}", .{n}) catch n
                else
                    n;
                if (i18n.button(@src(), item_label, .{}, .{ .id_extra = 200 + i, .min_size_content = .{ .w = row_w, .h = 0 }, .expand = .horizontal })) {
                    if (!is_current) {
                        app.seq.loadSequence(n);
                        app.tl.clearSelection();
                    }
                    app.seq_list_open = false;
                }
            }
        }
    }

    // Sequence action row.
    {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 2 } });
        defer row_box.deinit();
        var apply = app.seq.sequencing;
        if (widgets.checkboxInput(&apply, "apply_sequence", 50)) {
            app.setSequencing(apply);
        }
        if (i18n.button(@src(), "play_sequence", .{}, .{ .id_extra = 51, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_play");
        }
        if (i18n.button(@src(), "copy_sequence", .{}, .{ .id_extra = 52, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_copy");
        }
        if (i18n.button(@src(), "new_sequence", .{}, .{ .id_extra = 53, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_new");
        }
        if (i18n.button(@src(), "clear_sequence", .{}, .{ .id_extra = 54, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_clear");
        }
        if (i18n.button(@src(), "undo", .{}, .{ .id_extra = 55, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_undo");
        }
        if (i18n.button(@src(), "redo", .{}, .{ .id_extra = 56, .margin = .{ .x = 4 } })) {
            handleAction(app, "sequence_redo");
        }
    }

    // Timeline canvas.
    drawTimelineCanvas(app, now);

    // Hovered keyframe info.
    if (app.tl.hovered_info) |hi| {
        if (app.seq.tracks[hi.track].items.len > 0) {
            for (app.seq.tracks[hi.track].items, 0..) |kf, idx| {
                if (kf.id == hi.id) {
                    var vbuf: [96]u8 = undefined;
                    const vs = formatValue(&vbuf, kf.value);
                    i18n.label(@src(), "keyframe_time_d_2_blend_s_value_s", .{ kf.time, sequence.blend_options[kf.blend], vs }, .{ .margin = .{ .y = 2 } });
                    const is_sel = app.tl.isSelected(kf.id);
                    var overlapping = false;
                    if (idx > 0) {
                        const prev = app.seq.tracks[hi.track].items[idx - 1];
                        if (@abs(xAtTime(app, kf.time) - xAtTime(app, prev.time)) < 6.0) overlapping = true;
                    }
                    if (is_sel) {
                        i18n.label(@src(), "yellow_selected_keyframe", .{}, .{ .margin = .{ .y = 2 }, .color_text = .{ .color = .{ .r = 255, .g = 220, .b = 70 } } });
                    } else if (overlapping) {
                        i18n.label(@src(), "red_too_close_to_or_overlapping_the_previous_keyframe_on_thi", .{}, .{ .margin = .{ .y = 2 }, .color_text = .{ .color = .{ .r = 255, .g = 120, .b = 90 } } });
                    } else {
                        i18n.label(@src(), "blue_normal_keyframe", .{}, .{ .margin = .{ .y = 2 }, .color_text = .{ .color = .{ .r = 80, .g = 195, .b = 245 } } });
                    }
                    break;
                }
            }
        }
    }

    // Selected keyframe editor.
    drawSelectedEditor(app, now);

    // Bottom hover notes / legend.
    {
        var legend = dvui.box(@src(), .{ .dir = .vertical }, .{
            .expand = .horizontal,
            .padding = .all(6),
            .margin = .{ .y = 4 },
            .background = true,
            .color_fill = .{ .color = .{ .r = 34, .g = 34, .b = 38 } },
        });
        defer legend.deinit();
        i18n.label(@src(), "controls_hover_a_keyframe_for_color_status", .{}, .{ .font = .theme(.heading), .color_text = .{ .color = .{ .r = 130, .g = 190, .b = 255 } }, .margin = .{ .y = 2 } });
        i18n.label(@src(), "wheel_scroll_track_list_vertically_does_not_change_time", .{}, .{ .margin = .{ .y = 1 } });
        i18n.label(@src(), "shift_wheel_horizontal_scroll_pan_timeline_left_right", .{}, .{ .margin = .{ .y = 1 } });
        i18n.label(@src(), "ctrl_wheel_zoom_timeline_at_cursor", .{}, .{ .margin = .{ .y = 1 } });
        i18n.label(@src(), "right_middle_drag_pan_alt_drag_keyframe_duplicate_shift_drag", .{}, .{ .margin = .{ .y = 1 } });
        i18n.label(@src(), "yellow_currently_selected_keyframe_dark_outline", .{}, .{ .margin = .{ .y = 1 }, .color_text = .{ .color = .{ .r = 255, .g = 220, .b = 70 } } });
        i18n.label(@src(), "red_orange_too_close_to_or_overlapping_the_previous_keyframe", .{}, .{ .margin = .{ .y = 1 }, .color_text = .{ .color = .{ .r = 255, .g = 120, .b = 90 } } });
        i18n.label(@src(), "blue_cyan_normal_keyframe_on_the_left_adds_a_keyframe_not_a", .{}, .{ .margin = .{ .y = 1 }, .color_text = .{ .color = .{ .r = 80, .g = 195, .b = 245 } } });
        i18n.label(@src(), "blend_mode_is_set_in_the_blend_dropdown_in_the_keyframe_edit", .{}, .{ .margin = .{ .y = 1 }, .color_text = .{ .color = .{ .r = 170, .g = 170, .b = 170 } } });
    }
}

fn drawTimelineCanvas(app: *state.App, now: i128) void {
    const tl = &app.tl;
    const total_height: f32 = tl.ruler_height + @as(f32, @floatFromInt(sequence.track_count)) * tl.row_height;
    var canvas = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .w = 300, .h = total_height }, .id_extra = 60 });
    defer canvas.deinit();

    const rs = canvas.data().contentRectScale();
    const old_clip = dvui.clip(rs.r);
    defer dvui.clipSet(old_clip);

    const width_nat: f32 = if (rs.s > 0) rs.r.w / rs.s else 300;
    const height_nat: f32 = if (rs.s > 0) rs.r.h / rs.s else total_height;

    // --- Handle events ---
    const cur_time = app.playback.currentTime(now);
    app.tl.hovered_info = null;
    for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, canvas.data())) continue;
        switch (e.evt) {
            .mouse => |me| {
                const mp = rs.pointFromPhysical(me.p);
                const mx: f32 = @floatCast(mp.x);
                const my: f32 = @floatCast(mp.y);
                switch (me.action) {
                    .press => {
                        if (me.button == .right or me.button == .middle) {
                            e.handle(@src(), canvas.data());
                            tl.panning = true;
                            tl.pan_start_x = mx;
                            tl.pan_start_view = tl.view_start;
                            dvui.captureMouse(canvas.data(), e.num);
                            dvui.dragPreStart(me.button, me.p, .{ .cursor = .arrow_all });
                            continue;
                        }
                        if (me.button != .left) continue;
                        // Plus button in the header column.
                        if (hitPlus(app, mx, my)) |ti| {
                            e.handle(@src(), canvas.data());
                            addKeyframe(app, @fromBackingInt(@intCast(ti)));
                            continue;
                        }
                        const is_double = (now - tl.last_press_ns) < 350_000_000 and
                            @abs(mx - tl.last_press_x) < 6 and @abs(my - tl.last_press_y) < 6;
                        const hit = hitKeyframe(app, mx, my);
                        if (hit) |h| {
                            e.handle(@src(), canvas.data());
                            const found_kf = findById(app, h.id) orelse continue;
                            if (is_double and tl.last_press_was_kf and tl.last_press_id == h.id) {
                                app.shared.pause(found_kf.kf.time);
                                tl.last_press_ns = 0;
                                continue;
                            }
                            tl.last_press_ns = now;
                            tl.last_press_x = mx;
                            tl.last_press_y = my;
                            tl.last_press_was_kf = true;
                            tl.last_press_id = h.id;

                            if (me.mod.shift()) {
                                tl.toggleSelected(app.gpa, h.id);
                            } else if (!tl.isSelected(h.id)) {
                                tl.selectOnly(app.gpa, h.id);
                            }
                            if (!tl.isSelected(h.id)) continue;

                            // Begin dragging the selected keyframes.
                            app.seq.pushUndo();
                            if (me.mod.alt()) {
                                duplicateSelectedNoUndo(app, now);
                            }
                            tl.drag_origins.clearRetainingCapacity();
                            tl.drag_start_time = timeAtX(app, mx);
                            tl.drag_primary_id = if (tl.isSelected(h.id)) h.id else if (tl.selected.items.len > 0) tl.selected.items[0] else h.id;
                            for (app.seq.tracks, 0..) |track, ti| {
                                for (track.items) |kf| {
                                    if (tl.isSelected(kf.id)) {
                                        tl.drag_origins.append(app.gpa, .{ .track = ti, .id = kf.id, .time = kf.time }) catch {};
                                    }
                                }
                            }
                            tl.dragging = tl.drag_origins.items.len > 0;
                            if (tl.dragging) {
                                dvui.captureMouse(canvas.data(), e.num);
                                dvui.dragPreStart(me.button, me.p, .{ .cursor = .crosshair });
                            }
                        } else {
                            e.handle(@src(), canvas.data());
                            if (is_double and !tl.last_press_was_kf) {
                                const t = timeAtX(app, mx);
                                app.shared.pause(t);
                                tl.last_press_ns = 0;
                                continue;
                            }
                            tl.last_press_ns = now;
                            tl.last_press_x = mx;
                            tl.last_press_y = my;
                            tl.last_press_was_kf = false;
                            if (!me.mod.shift()) tl.clearSelection();
                            tl.rubber_active = true;
                            tl.rubber_start = .{ .x = mx, .y = my };
                            tl.rubber_end = .{ .x = mx, .y = my };
                            dvui.captureMouse(canvas.data(), e.num);
                            dvui.dragPreStart(me.button, me.p, .{ .cursor = .crosshair });
                        }
                    },
                    .release => {
                        if (me.button == .left) {
                            if (tl.dragging) {
                                tl.dragging = false;
                                app.seq.sortAll();
                                app.seq.markChanged(now);
                                tl.drag_origins.clearRetainingCapacity();
                                dvui.captureMouse(null, e.num);
                                dvui.dragEnd(me.button);
                                e.handle(@src(), canvas.data());
                            } else if (tl.rubber_active) {
                                tl.rubber_active = false;
                                dvui.captureMouse(null, e.num);
                                dvui.dragEnd(me.button);
                                e.handle(@src(), canvas.data());
                                const x0 = @min(tl.rubber_start.x, tl.rubber_end.x);
                                const x1 = @max(tl.rubber_start.x, tl.rubber_end.x);
                                const y0 = @min(tl.rubber_start.y, tl.rubber_end.y);
                                const y1 = @max(tl.rubber_start.y, tl.rubber_end.y);
                                if (@abs(x1 - x0) > 3 or @abs(y1 - y0) > 3) {
                                    for (app.seq.tracks, 0..) |track, ti| {
                                        const cy = tl.ruler_height + (@as(f32, @floatFromInt(ti)) + 0.5) * tl.row_height;
                                        if (cy < y0 or cy > y1) continue;
                                        for (track.items) |kf| {
                                            const kx = xAtTime(app, kf.time);
                                            if (kx >= x0 and kx <= x1) {
                                                if (!tl.isSelected(kf.id)) tl.selected.append(app.gpa, kf.id) catch {};
                                            }
                                        }
                                    }
                                }
                            }
                        } else if ((me.button == .right or me.button == .middle) and tl.panning) {
                            tl.panning = false;
                            dvui.captureMouse(null, e.num);
                            dvui.dragEnd(me.button);
                            e.handle(@src(), canvas.data());
                        }
                    },
                    .motion => {
                        if (tl.dragging) {
                            e.handle(@src(), canvas.data());
                            const mtime = timeAtX(app, mx);
                            const delta = mtime - tl.drag_start_time;
                            const single = tl.drag_origins.items.len == 1;
                            for (tl.drag_origins.items) |origin| {
                                const found = findById(app, origin.id) orelse continue;
                                var new_time = @max(0, origin.time + delta);
                                if (single and !me.mod.control() and !me.mod.alt()) {
                                    new_time = @max(0, snapTime(app, new_time, origin.track, now));
                                }
                                found.kf.time = new_time;
                            }
                            app.seq.sortAll();
                            app.seq.markChanged(now);
                        } else if (tl.rubber_active) {
                            e.handle(@src(), canvas.data());
                            tl.rubber_end = .{ .x = mx, .y = my };
                        } else if (tl.panning) {
                            e.handle(@src(), canvas.data());
                            const dx = mx - tl.pan_start_x;
                            tl.view_start = @max(0, tl.pan_start_view - @as(f64, dx) / tl.zoom);
                        }
                    },
                    .wheel_y => |ticks| {
                        if (me.mod.control()) {
                            e.handle(@src(), canvas.data());
                            const mx_nat = mx;
                            const anchor_time = timeAtX(app, mx_nat);
                            const factor = std.math.pow(f64, 1.1, @as(f64, ticks));
                            const new_zoom = std.math.clamp(tl.zoom * factor, 1.0, 500.0);
                            tl.zoom = new_zoom;
                            tl.view_start = @max(0, anchor_time - (@as(f64, mx_nat) - @as(f64, tl.header_width)) / tl.zoom);
                        } else if (me.mod.shift()) {
                            e.handle(@src(), canvas.data());
                            tl.view_start = @max(0, tl.view_start - @as(f64, ticks) * 30.0 / tl.zoom);
                        }
                        // Without modifiers, let the enclosing vertical scroll area scroll the track list.
                    },
                    .wheel_x => |ticks| {
                        e.handle(@src(), canvas.data());
                        tl.view_start = @max(0, tl.view_start - @as(f64, ticks) * 30.0 / tl.zoom);
                    },
                    .position => {
                        if (hitKeyframe(app, mx, my)) |h| {
                            app.tl.hovered_info = .{ .track = h.track, .id = h.id };
                        } else {
                            app.tl.hovered_info = null;
                        }
                    },
                    else => {},
                }
            },
            else => {},
        }
    }

    // --- Draw ---
    const bg = dvui.Color{ .r = 28, .g = 28, .b = 30 };
    const header_bg = dvui.Color{ .r = 26, .g = 27, .b = 54 };
    const ruler_bg = dvui.Color{ .r = 42, .g = 42, .b = 46 };
    const row_alt = dvui.Color{ .r = 36, .g = 36, .b = 39 };
    const line_col = dvui.Color{ .r = 62, .g = 62, .b = 68 };
    const text_col = dvui.Color{ .r = 205, .g = 205, .b = 205 };

    const full_rect = dvui.Rect.Physical{ .x = rs.r.x, .y = rs.r.y, .w = rs.r.w, .h = rs.r.h };
    full_rect.fill(.round(0), .{ .color = .{ .color = bg }, .fade = 0 });

    // Ruler background.
    const ruler_phys = rs.rectToPhysical(.{ .x = 0, .y = 0, .w = width_nat, .h = tl.ruler_height });
    ruler_phys.fill(.round(0), .{ .color = .{ .color = ruler_bg }, .fade = 0 });
    const header_phys = rs.rectToPhysical(.{ .x = 0, .y = 0, .w = tl.header_width, .h = height_nat });
    header_phys.fill(.round(0), .{ .color = .{ .color = header_bg }, .fade = 0 });

    // Track rows backgrounds.
    for (0..sequence.track_count) |i| {
        const y = tl.ruler_height + @as(f32, @floatFromInt(i)) * tl.row_height;
        if (i % 2 == 1) {
            const r = rs.rectToPhysical(.{ .x = tl.header_width, .y = y, .w = width_nat - tl.header_width, .h = tl.row_height });
            r.fill(.round(0), .{ .color = .{ .color = row_alt }, .fade = 0 });
        }
        const sep_y = rs.pointToPhysical(.{ .x = 0, .y = y });
        const sep_rect = dvui.Rect.Physical{ .x = rs.r.x, .y = sep_y.y, .w = rs.r.w, .h = @max(1.0 * rs.s, 1.0) };
        sep_rect.fill(.round(0), .{ .color = .{ .color = line_col }, .fade = 0 });
    }

    // Grid and ruler labels.
    const steps = [_]f64{ 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600 };
    var step: f64 = 600;
    for (steps) |s| {
        if (s * tl.zoom >= 70) {
            step = s;
            break;
        }
    }
    const view_end = tl.view_start + @as(f64, width_nat - tl.header_width) / tl.zoom;
    var t = @floor(tl.view_start / step) * step;
    while (t <= view_end + step) : (t += step) {
        if (t < 0) continue;
        const x = xAtTime(app, t);
        if (x < tl.header_width - 0.5) continue;
        const p = rs.pointToPhysical(.{ .x = x, .y = tl.ruler_height });
        const grid_rect = dvui.Rect.Physical{ .x = p.x, .y = p.y, .w = @max(1.0, rs.s), .h = (height_nat - tl.ruler_height) * rs.s };
        grid_rect.fill(.round(0), .{ .color = .{ .color = line_col }, .fade = 0 });
        const tb = copyTimeString(t);
        drawTextAt(rs, std.mem.sliceTo(&tb, 0), x + 3, 2, text_col);
    }

    // Track headers (labels + plus buttons).
    const body_font = dvui.Font.theme(.body);
    for (0..sequence.track_count) |i| {
        const name: TrackName = @fromBackingInt(@intCast(i));
        const label = i18n.tr(sequence.trackLabel(name));
        const y = tl.ruler_height + @as(f32, @floatFromInt(i)) * tl.row_height;
        const tw = body_font.textSize(label).w;
        const lx = tl.header_width - tw - 24;
        drawTextAt(rs, label, @max(2, lx), y + 3, text_col);
        // plus button
        drawTextAt(rs, "+", tl.header_width - 16, y + 1, dvui.Color{ .r = 130, .g = 200, .b = 255 });
    }

    // Playback cursor line.
    const cursor_x = xAtTime(app, cur_time);
    if (cursor_x >= tl.header_width and cursor_x <= width_nat) {
        const p = rs.pointToPhysical(.{ .x = cursor_x, .y = 0 });
        const cur_rect = dvui.Rect.Physical{ .x = p.x, .y = rs.r.y, .w = @max(1.0, rs.s), .h = rs.r.h };
        cur_rect.fill(.round(0), .{ .color = .{ .color = .{ .r = 110, .g = 165, .b = 255 } }, .fade = 0 });
    }

    // Keyframes.
    for (app.seq.tracks, 0..) |track, ti| {
        const cy = tl.ruler_height + (@as(f32, @floatFromInt(ti)) + 0.5) * tl.row_height;
        var prev_x: ?f32 = null;
        for (track.items) |kf| {
            const kx = xAtTime(app, kf.time);
            if (kx < tl.header_width - 4 or kx > width_nat + 4) {
                prev_x = kx;
                continue;
            }
            const overlapping = if (prev_x) |px| @abs(kx - px) < 6 else false;
            const selected = tl.isSelected(kf.id);
            const col = if (selected)
                dvui.Color{ .r = 255, .g = 220, .b = 70 }
            else if (overlapping)
                dvui.Color{ .r = 255, .g = 120, .b = 90 }
            else
                dvui.Color{ .r = 80, .g = 195, .b = 245 };
            if (selected) drawDiamond(rs, kx, cy, 7.0, dvui.Color{ .r = 20, .g = 20, .b = 20 });
            drawDiamond(rs, kx, cy, if (selected) 5.5 else 5.0, col);
            prev_x = kx;
        }
    }

    // Rubber band rectangle.
    if (tl.rubber_active) {
        const x0 = @min(tl.rubber_start.x, tl.rubber_end.x);
        const y0 = @min(tl.rubber_start.y, tl.rubber_end.y);
        const w = @abs(tl.rubber_end.x - tl.rubber_start.x);
        const h = @abs(tl.rubber_end.y - tl.rubber_start.y);
        const pr = rs.rectToPhysical(.{ .x = x0, .y = y0, .w = w, .h = h });
        pr.fill(.round(0), .{ .color = .{ .color = .{ .r = 110, .g = 160, .b = 255, .a = 50 } }, .fade = 0 });
        pr.stroke(.round(0), .{ .thickness = 1.0 * rs.s, .color = .{ .color = .{ .r = 130, .g = 180, .b = 255 } }, .closed = true });
    }
}

fn drawSelectedEditor(app: *state.App, now: i128) void {
    const count = selectedCount(app);
    if (count == 0) {
        i18n.label(@src(), "click_or_drag_select_keyframes_in_the_timeline_to_edit", .{}, .{ .margin = .all(4), .color_text = .{ .color = .{ .r = 160, .g = 160, .b = 160 } } });
        return;
    }

    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(4), .margin = .{ .y = 4 }, .background = true, .color_fill = .{ .color = .{ .r = 40, .g = 40, .b = 44 } } });
    defer box.deinit();

    i18n.label(@src(), "selected_d_keyframe_s", .{count}, .{ .font = .theme(.heading), .margin = .{ .y = 2 } });

    // Gather first selected keyframe data and homogeneity.
    var first_time: f64 = 0;
    var have_first = false;
    var same_kind = true;
    var same_blend = true;
    var kind: sequence.ValueKind = .float;
    var first_blend: u8 = 0;
    var first_value: SeqValue = .{ .float = 0 };
    for (app.seq.tracks) |track| {
        for (track.items) |kf| {
            if (!app.tl.isSelected(kf.id)) continue;
            if (!have_first) {
                have_first = true;
                first_time = kf.time;
                first_blend = kf.blend;
                kind = @as(sequence.ValueKind, kf.value);
                first_value = kf.value;
            } else {
                if (@as(sequence.ValueKind, kf.value) != kind) same_kind = false;
                if (kf.blend != first_blend) same_blend = false;
            }
        }
    }
    if (!have_first) return;

    // Time editor.
    {
        var r = widgets.row(70, "time");
        defer r.deinit();
        var tv = first_time;
        if (widgets.floatInput(&tv, 0, null, 70, 140)) {
            app.seq.pushUndo();
            for (&app.seq.tracks) |*track| {
                for (track.items) |*kf| {
                    if (app.tl.isSelected(kf.id)) kf.time = @max(tv, 0);
                }
            }
            app.seq.sortAll();
            app.seq.markChanged(now);
        }
    }

    // Blend editor.
    {
        var r = widgets.row(71, "blend");
        defer r.deinit();
        const entries: []const []const u8 = &sequence.blend_options;
        var choice: usize = if (same_blend) first_blend else 0;
        if (dvui.dropdown(@src(), entries, .{ .choice = &choice }, .{ .placeholder = i18n.tr("blend_mode") }, .{ .expand = .horizontal, .id_extra = 71 })) {
            app.seq.pushUndo();
            for (&app.seq.tracks) |*track| {
                for (track.items) |*kf| {
                    if (app.tl.isSelected(kf.id)) kf.blend = @intCast(choice);
                }
            }
            app.seq.markChanged(now);
        }
    }

    // Value editor.
    {
        var r = widgets.row(72, "value");
        defer r.deinit();
        if (same_kind) {
            switch (kind) {
                .float => {
                    var v = first_value.float;
                    if (widgets.floatInput(&v, null, null, 72, 140)) {
                        app.seq.pushUndo();
                        for (&app.seq.tracks) |*track| {
                            for (track.items) |*kf| {
                                if (app.tl.isSelected(kf.id)) kf.value = .{ .float = v };
                            }
                        }
                        app.seq.markChanged(now);
                    }
                },
                .boolean => {
                    var v = first_value.boolean;
                    if (dvui.checkbox(@src(), &v, null, .{ .id_extra = 72 })) {
                        app.seq.pushUndo();
                        for (&app.seq.tracks) |*track| {
                            for (track.items) |*kf| {
                                if (app.tl.isSelected(kf.id)) kf.value = .{ .boolean = v };
                            }
                        }
                        app.seq.markChanged(now);
                    }
                },
                .vector => {
                    var v = first_value.vector;
                    if (widgets.vectorInput(&v, .{ null, null, null }, .{ null, null, null }, 72)) {
                        app.seq.pushUndo();
                        for (&app.seq.tracks) |*track| {
                            for (track.items) |*kf| {
                                if (app.tl.isSelected(kf.id)) kf.value = .{ .vector = v };
                            }
                        }
                        app.seq.markChanged(now);
                    }
                },
                .color => {
                    var v = first_value.color;
                    if (widgets.colorInput(&v, 72)) {
                        app.seq.pushUndo();
                        for (&app.seq.tracks) |*track| {
                            for (track.items) |*kf| {
                                if (app.tl.isSelected(kf.id)) kf.value = .{ .color = v };
                            }
                        }
                        app.seq.markChanged(now);
                    }
                },
            }
        } else {
            i18n.label(@src(), "multiple_types_selected", .{}, .{ .gravity_y = 0.5 });
        }
    }
}
