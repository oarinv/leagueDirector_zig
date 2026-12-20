const std = @import("std");
const i18n = @import("i18n.zig");
const dvui = @import("dvui");
const model = @import("model.zig");
const state = @import("state.zig");
const widgets = @import("widgets.zig");
const binding = @import("binding.zig");
const settings = @import("settings.zig");
const sequence = @import("sequence.zig");

fn editFloatRow(app: *state.App, id: usize, label: []const u8, comptime field: []const u8, min: ?f64, max: ?f64) void {
    var r = widgets.row(id, label);
    defer r.deinit();
    if (widgets.floatInput(&@field(app.render, field), min, max, id, 130)) {
        app.shared.setRender(field, @field(app.render, field));
    }
}

fn editBoolRow(app: *state.App, id: usize, label: []const u8, comptime field: []const u8) void {
    var r = widgets.row(id, label);
    defer r.deinit();
    if (widgets.checkboxInput(&@field(app.render, field), null, id)) {
        app.shared.setRender(field, @field(app.render, field));
    }
}

fn editVecRow(app: *state.App, id: usize, label: []const u8, comptime field: []const u8, mins: [3]?f64, maxs: [3]?f64) void {
    var r = widgets.row(id, label);
    defer r.deinit();
    if (widgets.vectorInput(&@field(app.render, field), mins, maxs, id)) {
        app.shared.setRender(field, @field(app.render, field));
    }
}

fn editColorRow(app: *state.App, id: usize, label: []const u8, comptime field: []const u8) void {
    {
        var r = widgets.row(id, label);
        defer r.deinit();
        if (widgets.colorInput(&@field(app.render, field), id)) {
            app.shared.setRender(field, @field(app.render, field));
        }
        if (i18n.button(@src(), "choose_color", .{}, .{ .id_extra = id + 400 })) {
            app.color_picker_open = true;
            app.color_picker_target = id;
        }
    }
    if (app.color_picker_open and app.color_picker_target == id) {
        if (dvui.popup(@src(), .{ .open_flag = &app.color_picker_open }, .{ .min_size_content = .{ .w = 320, .h = 230 }, .id_extra = id + 500 })) |pop| {
            defer pop.deinit();
            const cur = &@field(app.render, field);
            const dc = dvui.Color{
                .r = @intFromFloat(std.math.clamp(cur.r, 0, 1) * 255.0),
                .g = @intFromFloat(std.math.clamp(cur.g, 0, 1) * 255.0),
                .b = @intFromFloat(std.math.clamp(cur.b, 0, 1) * 255.0),
                .a = @intFromFloat(std.math.clamp(cur.a, 0, 1) * 255.0),
            };
            var hsv = dvui.Color.HSV.fromColor(dc);
            if (dvui.colorPicker(@src(), .{ .hsv = &hsv, .sliders = .rgb, .alpha = true }, .{ .expand = .both, .id_extra = id + 501 })) {
                const nc = hsv.toColor();
                cur.r = @as(f64, nc.r) / 255.0;
                cur.g = @as(f64, nc.g) / 255.0;
                cur.b = @as(f64, nc.b) / 255.0;
                cur.a = @as(f64, nc.a) / 255.0;
                app.shared.setRender(field, cur.*);
            }
        }
    }
}

fn closestChoice(values: []const f64, current: f64) usize {
    var best: usize = 0;
    var best_diff: f64 = std.math.inf(f64);
    for (values, 0..) |v, i| {
        const d = @abs(v - current);
        if (d < best_diff) {
            best_diff = d;
            best = i;
        }
    }
    return best;
}

pub fn renderPanel(app: *state.App) void {
    {
        var r = widgets.row(1, "camera_mode");
        defer r.deinit();
        const arena = dvui.currentWindow().arena();
        const current = app.render.cameraMode.slice();
        var entries: std.ArrayList([]const u8) = .empty;
        entries.append(arena, "top") catch {};
        entries.append(arena, "fps") catch {};
        var selected: usize = 0;
        if (std.ascii.eqlIgnoreCase(current, "fps")) {
            selected = 1;
        } else if (current.len > 0 and !std.ascii.eqlIgnoreCase(current, "top")) {
            entries.append(arena, current) catch {};
            selected = entries.items.len - 1;
        }
        var choice = selected;
        if (dvui.dropdown(@src(), entries.items, .{ .choice = &choice }, .{ .placeholder = i18n.tr("camera_mode") }, .{ .expand = .horizontal, .id_extra = 1 })) {
            if (choice < entries.items.len) {
                app.render.cameraMode.set(entries.items[choice]);
                app.shared.setRender("cameraMode", app.render.cameraMode);
            }
        }
    }
    {
        var r = widgets.row(2, "lock_axes");
        defer r.deinit();
        var changed = false;
        if (widgets.checkboxInput(&app.render.cameraLockX, "X", 21)) changed = true;
        if (widgets.checkboxInput(&app.render.cameraLockY, "Y", 22)) changed = true;
        if (widgets.checkboxInput(&app.render.cameraLockZ, "Z", 23)) changed = true;
        if (changed) {
            app.shared.setRender("cameraLockX", app.render.cameraLockX);
            app.shared.setRender("cameraLockY", app.render.cameraLockY);
            app.shared.setRender("cameraLockZ", app.render.cameraLockZ);
        }
    }
    {
        var r = widgets.row(3, "move_camera_back_to");
        defer r.deinit();
        const labels = [_][]const u8{ "X", "Y", "Z" };
        const vals = [_]?f64{ app.move_back.x, app.move_back.y, app.move_back.z };
        inline for (0..3) |i| {
            var buf: [32]u8 = undefined;
            const lab = if (vals[i]) |v| std.fmt.bufPrint(&buf, "{s} {d:.1}", .{ labels[i], v }) catch labels[i] else labels[i];
            var checked = vals[i] != null;
            if (dvui.checkbox(@src(), &checked, lab, .{ .id_extra = i + 30, .gravity_y = 0.5 })) {
                app.triggerMoveBack(@intCast(i));
            }
        }
    }
    editVecRow(app, 4, "camera_position", "cameraPosition", .{ null, null, null }, .{ null, null, null });
    {
        var r = widgets.row(5, "camera_rotation");
        defer r.deinit();
        if (widgets.vectorInput(&app.render.cameraRotation, .{ 0, -90, -90 }, .{ 360, 90, 90 }, 5)) {
            // Rotation only takes effect in fps camera mode.
            if (!std.ascii.eqlIgnoreCase(app.render.cameraMode.slice(), "fps")) {
                app.render.cameraMode.set("fps");
                app.shared.setRender("cameraMode", app.render.cameraMode);
            }
            app.shared.setRender("cameraRotation", app.render.cameraRotation);
        }
    }
    {
        var r = widgets.row(6, "attach_camera");
        defer r.deinit();
        var val = app.render.cameraAttached;
        if (widgets.checkboxInput(&val, null, 6)) {
            if (val) {
                if (!std.ascii.eqlIgnoreCase(app.render.cameraMode.slice(), "fps")) {
                    app.render.cameraMode.set("fps");
                    app.shared.setRender("cameraMode", app.render.cameraMode);
                }
                app.render.cameraAttached = true;
                app.shared.setRender("cameraAttached", true);
                app.setStatus("attach_camera_requires_selecting_a_champion_unit_in_replay_f", .{});
            } else {
                app.render.cameraAttached = false;
                app.shared.setRender("cameraAttached", false);
            }
        }
        i18n.label(@src(), "select_a_champion_unit_in_replay_first", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 8 }, .color_text = .{ .color = .{ .r = 170, .g = 170, .b = 170 } } });
    }
    editFloatRow(app, 7, "camera_move_speed", "cameraMoveSpeed", 0, 5000);
    editFloatRow(app, 8, "camera_look_speed", "cameraLookSpeed", 0.01, 5);
    editFloatRow(app, 9, "field_of_view_fov", "fieldOfView", 0, 180);
    editFloatRow(app, 10, "near_clip", "nearClip", null, null);
    editFloatRow(app, 11, "far_clip", "farClip", null, null);
    editFloatRow(app, 12, "nav_grid_offset", "navGridOffset", -100, 100);
    editBoolRow(app, 13, "simulate_off_screen_particles", "simulateAllParticlesWhileOffScreen");

    widgets.separator(1);

    // Skybox dropdown
    {
        var r = widgets.row(14, "skybox");
        defer r.deinit();
        const arena = dvui.currentWindow().arena();
        var entries: std.ArrayList([]const u8) = .empty;
        entries.append(arena, i18n.tr("none")) catch {};
        var selected: usize = 0;
        const current = app.render.skyboxPath.slice();
        const current_is_real = current.len > 0 and current[0] != '<';
        for (app.skyboxes.items, 0..) |s, i| {
            entries.append(arena, s.name) catch {};
            if (current_is_real and std.mem.eql(u8, current, s.path)) selected = i + 1;
        }
        if (selected == 0 and current_is_real) {
            entries.append(arena, current) catch {};
            selected = entries.items.len - 1;
        }
        var choice = selected;
        if (dvui.dropdown(@src(), entries.items, .{ .choice = &choice }, .{ .placeholder = i18n.tr("select_skybox") }, .{ .expand = .horizontal, .id_extra = 14 })) {
            if (choice == 0) {
                app.render.skyboxPath.set("");
            } else if (choice < entries.items.len) {
                if (choice <= app.skyboxes.items.len) {
                    app.render.skyboxPath.set(app.skyboxes.items[choice - 1].path);
                } else {
                    app.render.skyboxPath.set(entries.items[choice]);
                }
            }
            app.shared.setRender("skyboxPath", app.render.skyboxPath);
        }
    }
    editFloatRow(app, 15, "skybox_rotation", "skyboxRotation", -180, 180);
    {
        const radius = app.render.skyboxRadius;
        editFloatRow(app, 16, "skybox_offset", "skyboxOffset", if (radius > 0) -radius else -10000000, if (radius > 0) radius else 10000000);
    }
    editFloatRow(app, 17, "skybox_radius", "skyboxRadius", 0, 10000000);
    editVecRow(app, 18, "sun_direction", "sunDirection", .{ null, null, null }, .{ null, null, null });

    widgets.separator(2);
    editBoolRow(app, 19, "depth_fog_enabled", "depthFogEnabled");
    editFloatRow(app, 20, "depth_fog_start", "depthFogStart", 0, 100000);
    editFloatRow(app, 21, "depth_fog_end", "depthFogEnd", 0, 100000);
    editFloatRow(app, 22, "depth_fog_intensity", "depthFogIntensity", 0, 1);
    editColorRow(app, 23, "depth_fog_color", "depthFogColor");

    widgets.separator(3);
    editBoolRow(app, 24, "height_fog_enabled", "heightFogEnabled");
    editFloatRow(app, 25, "height_fog_start", "heightFogStart", -100000, 100000);
    editFloatRow(app, 26, "height_fog_end", "heightFogEnd", -100000, 100000);
    editFloatRow(app, 27, "height_fog_intensity", "heightFogIntensity", 0, 1);
    editColorRow(app, 28, "height_fog_color", "heightFogColor");

    widgets.separator(4);
    editBoolRow(app, 29, "dof_enabled", "depthOfFieldEnabled");
    editBoolRow(app, 30, "dof_debug", "depthOfFieldDebug");
    editFloatRow(app, 31, "dof_circle", "depthOfFieldCircle", 0, 300);
    editFloatRow(app, 32, "dof_width", "depthOfFieldWidth", 0, 100000);
    editFloatRow(app, 33, "dof_near", "depthOfFieldNear", 0, 100000);
    editFloatRow(app, 34, "dof_mid", "depthOfFieldMid", 0, 100000);
    editFloatRow(app, 35, "dof_far", "depthOfFieldFar", 0, 100000);
}

const visible_options = [_]struct { field: []const u8, label: []const u8 }{
    .{ .field = "fogOfWar", .label = "show_fog_of_war" },
    .{ .field = "outlineSelect", .label = "show_selected_outline" },
    .{ .field = "outlineHover", .label = "show_hover_outline" },
    .{ .field = "floatingText", .label = "show_floating_text" },
    .{ .field = "interfaceAll", .label = "show_interface" },
    .{ .field = "interfaceReplay", .label = "show_replay_interface" },
    .{ .field = "interfaceScore", .label = "show_score" },
    .{ .field = "interfaceScoreboard", .label = "show_scoreboard" },
    .{ .field = "interfaceFrames", .label = "show_fps" },
    .{ .field = "interfaceMinimap", .label = "show_minimap" },
    .{ .field = "interfaceTimeline", .label = "show_timeline" },
    .{ .field = "interfaceChat", .label = "show_chat" },
    .{ .field = "interfaceTarget", .label = "show_target" },
    .{ .field = "interfaceQuests", .label = "show_quests" },
    .{ .field = "interfaceAnnounce", .label = "show_announcements" },
    .{ .field = "interfaceKillCallouts", .label = "show_kill_callouts" },
    .{ .field = "interfaceNeutralTimers", .label = "show_objective_timers" },
    .{ .field = "healthBarChampions", .label = "show_champion_health_bars" },
    .{ .field = "healthBarStructures", .label = "show_structure_health_bars" },
    .{ .field = "healthBarWards", .label = "show_ward_health_bars" },
    .{ .field = "healthBarPets", .label = "show_pet_health_bars" },
    .{ .field = "healthBarMinions", .label = "show_minion_health_bars" },
    .{ .field = "environment", .label = "show_environment" },
    .{ .field = "characters", .label = "show_characters" },
    .{ .field = "champions", .label = "show_champions" },
    .{ .field = "minions", .label = "show_minions" },
    .{ .field = "particles", .label = "show_particles" },
    .{ .field = "banners", .label = "show_banners" },
};

pub fn visiblePanel(app: *state.App) void {
    inline for (visible_options, 0..) |opt, i| {
        var r = widgets.row(i, opt.label);
        defer r.deinit();
        var val = @field(app.render, opt.field);
        if (widgets.checkboxInput(&val, null, i)) {
            @field(app.render, opt.field) = val;
            app.shared.setRender(opt.field, val);
            app.config.visibility[model.Render.fieldIndex(opt.field)] = val;
            app.markConfigDirty();
        }
    }
}

pub fn particlesPanel(app: *state.App) void {
    {
        var search_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 4, .y = 4 } });
        defer search_box.deinit();
        _ = widgets.textEntryString(&app.particle_search_buf, "search_particles", 1, true);
    }
    const search = std.mem.sliceTo(&app.particle_search_buf, 0);

    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .vertical_bar = .auto, .horizontal = .auto, .horizontal_bar = .auto }, .{ .expand = .both, .min_size_content = .{ .w = 100, .h = 100 } });
    defer scroll.deinit();

    var any = false;
    for (app.particles.items, 0..) |*p, i| {
        if (search.len > 0 and std.ascii.findIgnoreCase(p.name, search) == null) continue;
        any = true;
        const row_width: f32 = @as(f32, @floatFromInt(p.name.len)) * 6.5 + 44.0;
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = i, .min_size_content = .{ .w = row_width, .h = 0 }, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
        defer row_box.deinit();
        var enabled = p.enabled;
        if (dvui.checkbox(@src(), &enabled, p.name, .{ .id_extra = i })) {
            p.enabled = enabled;
            app.shared.setParticle(p.name, enabled);
        }
    }
    if (!any) {
        i18n.label(@src(), "no_particle_effects_found", .{}, .{ .margin = .all(8) });
    }
}

pub fn recordingPanel(app: *state.App) void {
    if (app.recording.recording) {
        var b = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(8) });
        defer b.deinit();
        i18n.label(@src(), "rendering_video", .{}, .{ .font = .theme(.heading) });
        const start = app.recording.startTime;
        const end = app.recording.endTime;
        const cur = app.recording.currentTime;
        const span = end - start;
        const pct: f32 = if (span > 0) @floatCast(std.math.clamp((cur - start) / span, 0, 1)) else 0;
        dvui.progress(@src(), .{ .percent = pct }, .{ .expand = .horizontal, .min_size_content = .{ .w = 200, .h = 18 }, .margin = .{ .y = 6 } });
        i18n.label(@src(), "{s} / {s}", .{ std.mem.sliceTo(&model.formatTime(cur), 0), std.mem.sliceTo(&model.formatTime(end), 0) }, .{});
        if (i18n.button(@src(), "cancel_recording", .{}, .{ .margin = .{ .y = 6 } })) {
            app.shared.stopRecording();
        }
        return;
    }

    var form = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(4) });
    defer form.deinit();

    {
        var r = widgets.row(1, "codec");
        defer r.deinit();
        i18n.label(@src(), "webm", .{}, .{ .gravity_y = 0.5, .id_extra = 1 });
    }
    {
        var r = widgets.row(4, "frame_rate_fps");
        defer r.deinit();
        const fps_options = [_][]const u8{ "60", "30" };
        var choice: usize = if (app.rec_fps == 30) 1 else 0;
        if (dvui.dropdown(@src(), &fps_options, .{ .choice = &choice }, .{ .placeholder = i18n.tr("frame_rate_fps") }, .{ .id_extra = 4 })) {
            app.rec_fps = if (choice == 1) 30 else 60;
        }
    }
    {
        var r = widgets.row(5, "lossless_encoding");
        defer r.deinit();
        _ = widgets.checkboxInput(&app.rec_lossless, null, 5);
    }
    {
        var r = widgets.row(2, "output_directory");
        defer r.deinit();
        if (i18n.button(@src(), "choose_folder", .{}, .{ .id_extra = 2 })) {
            if (dvui.dialogNativeFolderSelect(app.gpa, .{ .title = i18n.tr("choose_output_directory"), .path = app.rec_output_dir }) catch null) |p| {
                defer app.gpa.free(p);
                app.setRecordingOutput(p);
            }
        }
        i18n.label(@src(), "{s}", .{app.rec_output_dir}, .{ .gravity_y = 0.5, .id_extra = 21, .expand = .horizontal });
    }
    {
        var b = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .y = 4 } });
        defer b.deinit();
        if (i18n.button(@src(), "start_recording", .{}, .{ .min_size_content = .{ .w = 120, .h = 0 } })) {
            const now_ns = std.Io.Clock.real.now(app.io).nanoseconds;
            const cur_time = app.playback.currentTime(now_ns);
            const length = app.playback.length;
            app.rec_start_time = if (length > 0) std.math.clamp(cur_time, 0, length) else @max(cur_time, 0);
            app.rec_end_time = if (length > 0) length else app.rec_start_time;
            var path_buf: [1024]u8 = undefined;
            const rec_path = app.buildRecordingPath(&path_buf);
            if (rec_path.len == 0) {
                app.setStatus("failed_to_generate_recording_filename", .{});
            } else {
                app.shared.play(null);
                app.shared.startRecording("webm", app.rec_start_time, app.rec_end_time, app.rec_fps, app.rec_lossless, rec_path);
            }
        }
        if (i18n.button(@src(), "record_sequence", .{}, .{ .min_size_content = .{ .w = 120, .h = 0 }, .id_extra = 3 })) {
            app.setSequencing(true);
            if (app.seq.startTime()) |st| app.rec_start_time = st;
            if (app.seq.endTime()) |en| app.rec_end_time = en;
            var path_buf: [1024]u8 = undefined;
            const rec_path = app.buildRecordingPath(&path_buf);
            if (rec_path.len == 0) {
                app.setStatus("failed_to_generate_recording_filename", .{});
            } else {
                app.shared.play(null);
                app.shared.startRecording("webm", app.rec_start_time, app.rec_end_time, app.rec_fps, app.rec_lossless, rec_path);
            }
        }
    }

    widgets.separator(5);
    i18n.label(@src(), "recorded_files_click_to_open", .{}, .{ .font = .theme(.heading) });
    if (app.recorded_paths.items.len == 0) {
        i18n.label(@src(), "no_recordings_yet", .{}, .{ .margin = .all(4) });
    } else {
        for (app.recorded_paths.items, 0..) |p, i| {
            var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i });
            defer row_box.deinit();
            if (i18n.button(@src(), p, .{}, .{ .id_extra = i, .expand = .horizontal })) {
                openPath(app, p);
            }
        }
    }
}

fn editBoolRowLocal(label: []const u8, id: usize, value: *bool) void {
    var r = widgets.row(id, label);
    defer r.deinit();
    _ = widgets.checkboxInput(value, null, id);
}

pub fn bindingsPanel(app: *state.App) void {
    {
        var top = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .all(4) });
        defer top.deinit();
        if (i18n.button(@src(), "restore_defaults", .{}, .{})) {
            inline for (binding.actions, 0..) |a, i| {
                app.config.bindings[i] = binding.Binding.parse(a.default);
            }
            app.saveConfigNow();
        }
        i18n.label(@src(), "click_et_then_press_a_new_shortcut_esc_cancels", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 8 } });
    }

    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both, .min_size_content = .{ .w = 100, .h = 100 } });
    defer scroll.deinit();

    inline for (binding.actions, 0..) |a, i| {
        var row_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
        defer row_box.deinit();
        i18n.label(@src(), "{s}", .{i18n.tr(a.label)}, .{ .min_size_content = .{ .w = 200, .h = 0 }, .gravity_y = 0.5, .id_extra = i });
        var buf: [128]u8 = undefined;
        const bstr = app.config.bindings[i].format(&buf);
        i18n.label(@src(), "{s}", .{if (bstr.len > 0) bstr else i18n.tr("not_set")}, .{ .min_size_content = .{ .w = 120, .h = 0 }, .gravity_y = 0.5, .id_extra = i + 1000 });
        if (i18n.button(@src(), "set", .{}, .{ .id_extra = i + 2000 })) {
            app.capture_binding = i;
        }
        if (i18n.button(@src(), "clear", .{}, .{ .id_extra = i + 3000 })) {
            app.config.bindings[i].clear();
            app.saveConfigNow();
        }
    }
}

pub fn captureBindingOverlay(app: *state.App) void {
    const idx = app.capture_binding orelse return;
    var fw = dvui.floatingWindow(@src(), .{ .modal = true }, .{ .min_size_content = .{ .w = 360, .h = 0 } });
    defer fw.deinit();
    i18n.label(@src(), "set_shortcut", .{}, .{ .font = .theme(.title), .gravity_x = 0.5 });
    i18n.label(@src(), "{s}", .{i18n.tr(binding.actions[idx].label)}, .{ .gravity_x = 0.5, .margin = .all(6) });
    i18n.label(@src(), "press_a_new_shortcut_esc_cancels_del_clears", .{}, .{ .gravity_x = 0.5 });
}

fn applyGameEnabled(app: *state.App, path: []const u8, enabled: bool) bool {
    if (settings.setGameEnabled(app.io, app.gpa, path, enabled)) return true;
    if (settings.setGameEnabledElevated(app.gpa, app.io, path, enabled)) return true;
    app.setStatus("failed_to_write_game_cfg_allow_admin_permission_uac_or_check", .{});
    return false;
}

pub fn languageDropdown(app: *state.App, id_extra: usize, opts: dvui.Options) void {
    const entries = [_][]const u8{
        i18n.t("simplified_chinese"),
        i18n.t("english"),
        i18n.t("korean"),
        i18n.t("japanese"),
        i18n.t("traditional_chinese"),
    };
    var choice = i18n.langIndex(i18n.currentLang());
    var dd_opts = opts;
    dd_opts.id_extra = id_extra;
    if (dvui.dropdown(@src(), entries[0..], .{ .choice = &choice }, .{ .placeholder = i18n.t("simplified_chinese") }, dd_opts)) {
        const lang = i18n.langFromIndex(choice);
        if (lang != i18n.currentLang()) {
            i18n.setLang(lang);
            app.config.language = lang;
            app.saveConfigNow();
            dvui.currentWindow().title(i18n.t("league_director_zig_dvui"));
        }
    }
}

pub fn connectPanel(app: *state.App) void {
    var scroll = dvui.scrollArea(@src(), .{ .vertical = .auto, .horizontal = .none }, .{ .expand = .both });
    defer scroll.deinit();

    var content = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(16) });
    defer content.deinit();

    i18n.label(@src(), "welcome_to_league_director", .{}, .{ .font = .theme(.title) });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        if (i18n.button(@src(), "open_original_project", .{}, .{})) {
            _ = dvui.openURL(.{ .url = "https://github.com/riotgames/leaguedirector/" });
        }
        if (i18n.button(@src(), "view_replay_api_docs", .{}, .{ .id_extra = 2 })) {
            _ = dvui.openURL(.{ .url = "https://developer.riotgames.com/replay-apis.html" });
        }
        languageDropdown(app, 3, .{ .min_size_content = .{ .w = 110, .h = 0 } });
    }
    i18n.label(@src(), "first_make_sure_the_game_has_replay_api_enabled_using_the_ch", .{}, .{ .margin = .{ .y = 2 } });
    i18n.label(@src(), "after_enabling_start_a_replay_in_the_league_of_legends_clien", .{}, .{ .margin = .{ .y = 2 } });
    widgets.separator(6);

    i18n.label(@src(), "detected_game_configs_supports_cn_default_path_c_rogram_file", .{}, .{ .font = .theme(.heading), .margin = .{ .y = 4 } });
    if (app.game_configs.items.len == 0) {
        i18n.label(@src(), "no_league_of_legends_installation_detected_enter_the_game_cf", .{}, .{ .margin = .{ .y = 4 } });
    } else {
        for (app.game_configs.items, 0..) |*g, i| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i, .padding = .{ .y = 2 } });
            defer row.deinit();
            var enabled = g.enabled;
            if (dvui.checkbox(@src(), &enabled, null, .{ .id_extra = i })) {
                g.enabled = enabled;
                if (applyGameEnabled(app, g.path, enabled)) {
                    if (enabled) {
                        app.setStatus("replay_api_enabled_restart_the_game_to_apply", .{});
                    } else {
                        app.setStatus("replay_api_disabled", .{});
                    }
                } else {
                    g.enabled = settings.isGameEnabled(app.io, app.gpa, g.path);
                }
            }
            i18n.label(@src(), "{s}", .{g.path}, .{ .gravity_y = 0.5, .id_extra = i });
        }
        if (i18n.button(@src(), "enable_replay_api", .{}, .{ .id_extra = 88 })) {
            var any_fail = false;
            for (app.game_configs.items) |*g| {
                if (g.enabled) continue;
                if (applyGameEnabled(app, g.path, true)) {
                    g.enabled = true;
                } else {
                    any_fail = true;
                }
            }
            if (!any_fail) app.setStatus("replay_api_enabled_restart_the_game_to_apply", .{});
        }
    }
    widgets.separator(7);

    i18n.label(@src(), "manually_add_game_cfg_path", .{}, .{ .font = .theme(.heading), .margin = .{ .y = 4 } });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 90 });
        defer row.deinit();
        _ = widgets.textEntryString(&app.manual_path_buf, "e_g_c_ame_onfig_ame_cfg", 90, true);
        if (i18n.button(@src(), "add", .{}, .{ .id_extra = 91 })) {
            const path = std.mem.trim(u8, std.mem.sliceTo(&app.manual_path_buf, 0), " \t\r\n\"");
            if (path.len > 0) {
                if (settings.configFilePath(app.gpa, app.io, path)) |cfg| {
                    defer app.gpa.free(cfg);
                    app.config.addManualGameConfig(cfg);
                    app.markConfigDirty();
                    app.reloadGameConfigs();
                    @memset(&app.manual_path_buf, 0);
                } else {
                    app.setStatus("specified_game_cfg_not_found", .{});
                }
            }
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        defer row.deinit();
        if (i18n.button(@src(), "rescan", .{}, .{})) {
            app.reloadGameConfigs();
        }
        i18n.label(@src(), "waiting_for_connection_start_a_replay_in_the_league_of_legen", .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 12 } });
    }
}

pub fn promptOverlay(app: *state.App) void {
    const kind = app.prompt orelse return;
    const title = if (kind == .new_sequence) i18n.tr("create_new_sequence") else i18n.tr("copy_sequence");
    const desc = if (kind == .new_sequence) i18n.tr("enter_sequence_name") else i18n.tr("enter_new_sequence_name");

    var fw = dvui.floatingWindow(@src(), .{ .modal = true }, .{ .min_size_content = .{ .w = 380, .h = 0 } });
    defer fw.deinit();
    i18n.label(@src(), "{s}", .{title}, .{ .font = .theme(.title), .gravity_x = 0.5 });
    i18n.label(@src(), "{s}", .{desc}, .{ .margin = .{ .y = 6 } });
    _ = widgets.textEntryString(&app.prompt_buf, "sequence_name", 1, true);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .gravity_x = 0.5, .margin = .{ .y = 6 } });
    defer row.deinit();
    if (i18n.button(@src(), "ok", .{}, .{})) {
        confirmPrompt(app);
    }
    if (i18n.button(@src(), "cancel", .{}, .{ .id_extra = 2 })) {
        cancelPrompt(app);
    }
}

pub fn confirmPrompt(app: *state.App) void {
    const kind = app.prompt orelse return;
    const name = std.mem.trim(u8, std.mem.sliceTo(&app.prompt_buf, 0), " \t");
    if (name.len > 0) {
        if (kind == .new_sequence) {
            app.seq.createSequence(name);
        } else {
            app.seq.copySequence(name);
        }
    }
    cancelPrompt(app);
}

pub fn cancelPrompt(app: *state.App) void {
    app.prompt = null;
    @memset(&app.prompt_buf, 0);
}

pub fn openPath(app: *state.App, path: []const u8) void {
    const os = @import("builtin").os.tag;
    var argv_buf: [4][]const u8 = undefined;
    var argv: []const []const u8 = undefined;
    switch (os) {
        .windows => {
            argv_buf[0] = "cmd.exe";
            argv_buf[1] = "/c";
            argv_buf[2] = "start";
            argv_buf[3] = path;
            argv = argv_buf[0..4];
        },
        .macos => {
            argv_buf[0] = "open";
            argv_buf[1] = path;
            argv = argv_buf[0..2];
        },
        else => {
            argv_buf[0] = "xdg-open";
            argv_buf[1] = path;
            argv = argv_buf[0..2];
        },
    }
    const res = std.process.run(app.gpa, app.io, .{ .argv = argv }) catch return;
    app.gpa.free(res.stdout);
    app.gpa.free(res.stderr);
}
