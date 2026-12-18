const std = @import("std");
const model = @import("model.zig");
const binding = @import("binding.zig");
const state = @import("state.zig");
const timeline = @import("timeline.zig");

fn moveCamera(app: *state.App, dx: f64, dy: f64, dz: f64) void {
    app.shared.mutex.lock();
    defer app.shared.mutex.unlock();
    app.shared.render.cameraPosition.x += dx;
    app.shared.render.cameraPosition.y += dy;
    app.shared.render.cameraPosition.z += dz;
    const idx = model.Render.fieldIndex("cameraPosition");
    app.shared.render_dirty[idx] = true;
    app.shared.render_version += 1;
}

fn rotateCamera(app: *state.App, dx: f64, dy: f64, dz: f64) void {
    app.shared.mutex.lock();
    defer app.shared.mutex.unlock();
    app.shared.render.cameraRotation.x += dx;
    app.shared.render.cameraRotation.y += dy;
    app.shared.render.cameraRotation.z += dz;
    const idx = model.Render.fieldIndex("cameraRotation");
    app.shared.render_dirty[idx] = true;
    app.shared.render_version += 1;
}

fn scaleRender(app: *state.App, comptime name: []const u8, factor: f64) void {
    app.shared.mutex.lock();
    defer app.shared.mutex.unlock();
    @field(app.shared.render, name) *= factor;
    app.shared.render_dirty[model.Render.fieldIndex(name)] = true;
    app.shared.render_version += 1;
}

fn toggleRender(app: *state.App, comptime name: []const u8) void {
    app.shared.mutex.lock();
    defer app.shared.mutex.unlock();
    @field(app.shared.render, name) = !@field(app.shared.render, name);
    app.shared.render_dirty[model.Render.fieldIndex(name)] = true;
    app.shared.render_version += 1;
}

pub fn trigger(app: *state.App, name: []const u8) void {
    if (std.mem.eql(u8, name, "play_pause")) {
        app.shared.togglePlay();
    } else if (std.mem.eql(u8, name, "camera_up")) {
        moveCamera(app, 0, 7, 0);
    } else if (std.mem.eql(u8, name, "camera_down")) {
        moveCamera(app, 0, -7, 0);
    } else if (std.mem.eql(u8, name, "camera_move_speed_up")) {
        scaleRender(app, "cameraMoveSpeed", 1.2);
    } else if (std.mem.eql(u8, name, "camera_move_speed_down")) {
        scaleRender(app, "cameraMoveSpeed", 0.8);
    } else if (std.mem.eql(u8, name, "camera_look_speed_up")) {
        scaleRender(app, "cameraLookSpeed", 1.1);
    } else if (std.mem.eql(u8, name, "camera_look_speed_down")) {
        scaleRender(app, "cameraLookSpeed", 0.9);
    } else if (std.mem.eql(u8, name, "camera_yaw_left")) {
        rotateCamera(app, -1, 0, 0);
    } else if (std.mem.eql(u8, name, "camera_yaw_right")) {
        rotateCamera(app, 1, 0, 0);
    } else if (std.mem.eql(u8, name, "camera_pitch_up")) {
        rotateCamera(app, 0, -1, 0);
    } else if (std.mem.eql(u8, name, "camera_pitch_down")) {
        rotateCamera(app, 0, 1, 0);
    } else if (std.mem.eql(u8, name, "camera_roll_left")) {
        rotateCamera(app, 0, 0, 1);
    } else if (std.mem.eql(u8, name, "camera_roll_right")) {
        rotateCamera(app, 0, 0, -1);
    } else if (std.mem.eql(u8, name, "camera_move_back_x")) {
        app.triggerMoveBack(0);
    } else if (std.mem.eql(u8, name, "camera_move_back_y")) {
        app.triggerMoveBack(1);
    } else if (std.mem.eql(u8, name, "camera_move_back_z")) {
        app.triggerMoveBack(2);
    } else if (std.mem.eql(u8, name, "camera_lock_x")) {
        toggleRender(app, "cameraLockX");
    } else if (std.mem.eql(u8, name, "camera_lock_y")) {
        toggleRender(app, "cameraLockY");
    } else if (std.mem.eql(u8, name, "camera_lock_z")) {
        toggleRender(app, "cameraLockZ");
    } else if (std.mem.eql(u8, name, "camera_attach")) {
        toggleRender(app, "cameraAttached");
    } else if (std.mem.eql(u8, name, "camera_fov_up")) {
        scaleRender(app, "fieldOfView", 1.05);
    } else if (std.mem.eql(u8, name, "camera_fov_down")) {
        scaleRender(app, "fieldOfView", 0.95);
    } else if (std.mem.eql(u8, name, "render_dof_near_up")) {
        scaleRender(app, "depthOfFieldNear", 1.05);
    } else if (std.mem.eql(u8, name, "render_dof_near_down")) {
        scaleRender(app, "depthOfFieldNear", 0.95);
    } else if (std.mem.eql(u8, name, "render_dof_mid_up")) {
        scaleRender(app, "depthOfFieldMid", 1.05);
    } else if (std.mem.eql(u8, name, "render_dof_mid_down")) {
        scaleRender(app, "depthOfFieldMid", 0.95);
    } else if (std.mem.eql(u8, name, "render_dof_far_up")) {
        scaleRender(app, "depthOfFieldFar", 1.05);
    } else if (std.mem.eql(u8, name, "render_dof_far_down")) {
        scaleRender(app, "depthOfFieldFar", 0.95);
    } else if (std.mem.eql(u8, name, "time_minus_120")) {
        app.shared.adjustTime(-120);
    } else if (std.mem.eql(u8, name, "time_minus_60")) {
        app.shared.adjustTime(-60);
    } else if (std.mem.eql(u8, name, "time_minus_30")) {
        app.shared.adjustTime(-30);
    } else if (std.mem.eql(u8, name, "time_minus_10")) {
        app.shared.adjustTime(-10);
    } else if (std.mem.eql(u8, name, "time_minus_5")) {
        app.shared.adjustTime(-5);
    } else if (std.mem.eql(u8, name, "time_plus_5")) {
        app.shared.adjustTime(5);
    } else if (std.mem.eql(u8, name, "time_plus_10")) {
        app.shared.adjustTime(10);
    } else if (std.mem.eql(u8, name, "time_plus_30")) {
        app.shared.adjustTime(30);
    } else if (std.mem.eql(u8, name, "time_plus_60")) {
        app.shared.adjustTime(60);
    } else if (std.mem.eql(u8, name, "time_plus_120")) {
        app.shared.adjustTime(120);
    } else if (binding.renderFieldForVisibilityAction(name)) |field_name| {
        app.shared.toggleVisibilityAction(field_name);
    } else {
        timeline.handleAction(app, name);
    }
}
