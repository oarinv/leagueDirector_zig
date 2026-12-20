const std = @import("std");
const dvui = @import("dvui");

pub const Binding = struct {
    key: ?dvui.enums.Key = null,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    command: bool = false,

    pub fn clear(self: *Binding) void {
        self.* = .{};
    }

    pub fn format(self: Binding, buf: []u8) []const u8 {
        const key = self.key orelse return "";
        var fbs = std.Io.Writer.fixed(buf);
        if (self.ctrl) fbs.writeAll("Ctrl+") catch return "";
        if (self.alt) fbs.writeAll("Alt+") catch return "";
        if (self.command) fbs.writeAll("Cmd+") catch return "";
        if (self.shift and key != .plus) fbs.writeAll("Shift+") catch return "";
        fbs.writeAll(keyName(key)) catch return "";
        return fbs.buffered();
    }

    pub fn parse(text_in: []const u8) Binding {
        const text = std.mem.trim(u8, text_in, " \t\r\n");
        if (text.len == 0) return .{};
        var rest = text;
        var result: Binding = .{};
        while (true) {
            if (std.ascii.startsWithIgnoreCase(rest, "ctrl+") and rest.len > 5) {
                result.ctrl = true;
                rest = rest[5..];
            } else if (std.ascii.startsWithIgnoreCase(rest, "shift+") and rest.len > 6) {
                result.shift = true;
                rest = rest[6..];
            } else if (std.ascii.startsWithIgnoreCase(rest, "alt+") and rest.len > 4) {
                result.alt = true;
                rest = rest[4..];
            } else if (std.ascii.startsWithIgnoreCase(rest, "cmd+") and rest.len > 4) {
                result.command = true;
                rest = rest[4..];
            } else if (std.ascii.startsWithIgnoreCase(rest, "command+") and rest.len > 8) {
                result.command = true;
                rest = rest[8..];
            } else break;
        }
        if (rest.len == 0) return .{};
        // Special: "Ctrl++" parses to plus key.
        if (std.mem.eql(u8, rest, "+") or std.mem.eql(u8, rest, "plus")) {
            result.key = .plus;
            return result;
        }
        if (keyFromName(rest)) |k| {
            result.key = k;
            return result;
        }
        return .{};
    }

    fn matches(self: Binding, code: dvui.enums.Key, ctrl: bool, shift: bool, alt: bool, command: bool) bool {
        const bkey = self.key orelse return false;
        if (bkey != code) {
            // Shift+= produces the '+' key on many keyboard layouts.
            if (!(bkey == .plus and code == .equal and shift)) return false;
        }
        if (self.ctrl != ctrl) return false;
        if (self.alt != alt) return false;
        if (self.command != command) return false;
        if (bkey != .plus and self.shift != shift) return false;
        return true;
    }

    pub fn matchesEvent(self: Binding, ke: dvui.Event.Key) bool {
        return self.matches(ke.code, ke.mod.control(), ke.mod.shift(), ke.mod.alt(), ke.mod.command());
    }

    pub fn matchesVk(self: Binding, vk: u32, ctrl: bool, shift: bool, alt: bool, command: bool) bool {
        const code = keyFromVk(vk, shift) orelse return false;
        return self.matches(code, ctrl, shift, alt, command);
    }

    pub fn fromEvent(ke: dvui.Event.Key) ?Binding {
        if (ke.code.isModifier() or ke.code == .unknown) return null;
        var b: Binding = .{
            .key = ke.code,
            .ctrl = ke.mod.control(),
            .shift = ke.mod.shift(),
            .alt = ke.mod.alt(),
            .command = ke.mod.command(),
        };
        if (ke.code == .equal and ke.mod.shift()) {
            b.key = .plus;
            b.shift = false;
        }
        return b;
    }
};

pub fn keyName(key: dvui.enums.Key) []const u8 {
    return switch (key) {
        .space => "Space",
        .delete => "Del",
        .backspace => "Backspace",
        .escape => "Esc",
        .enter => "Enter",
        .kp_enter => "Enter",
        .tab => "Tab",
        .left => "Left",
        .right => "Right",
        .up => "Up",
        .down => "Down",
        .home => "Home",
        .end => "End",
        .page_up => "PgUp",
        .page_down => "PgDown",
        .insert => "Ins",
        .plus => "+",
        .minus => "-",
        .equal => "=",
        .comma => ",",
        .period => ".",
        .slash => "/",
        .backslash => "\\",
        .semicolon => ";",
        .apostrophe => "'",
        .left_bracket => "[",
        .right_bracket => "]",
        .grave => "`",
        .zero => "0",
        .one => "1",
        .two => "2",
        .three => "3",
        .four => "4",
        .five => "5",
        .six => "6",
        .seven => "7",
        .eight => "8",
        .nine => "9",
        .a => "A",
        .b => "B",
        .c => "C",
        .d => "D",
        .e => "E",
        .f => "F",
        .g => "G",
        .h => "H",
        .i => "I",
        .j => "J",
        .k => "K",
        .l => "L",
        .m => "M",
        .n => "N",
        .o => "O",
        .p => "P",
        .q => "Q",
        .r => "R",
        .s => "S",
        .t => "T",
        .u => "U",
        .v => "V",
        .w => "W",
        .x => "X",
        .y => "Y",
        .z => "Z",
        .f1 => "F1",
        .f2 => "F2",
        .f3 => "F3",
        .f4 => "F4",
        .f5 => "F5",
        .f6 => "F6",
        .f7 => "F7",
        .f8 => "F8",
        .f9 => "F9",
        .f10 => "F10",
        .f11 => "F11",
        .f12 => "F12",
        .kp_0 => "Num0",
        .kp_1 => "Num1",
        .kp_2 => "Num2",
        .kp_3 => "Num3",
        .kp_4 => "Num4",
        .kp_5 => "Num5",
        .kp_6 => "Num6",
        .kp_7 => "Num7",
        .kp_8 => "Num8",
        .kp_9 => "Num9",
        .kp_add => "Num+",
        .kp_subtract => "Num-",
        .kp_multiply => "Num*",
        .kp_divide => "Num/",
        .kp_decimal => "Num.",
        else => @tagName(key),
    };
}

pub fn keyFromName(name: []const u8) ?dvui.enums.Key {
    const Key = dvui.enums.Key;
    if (name.len == 1) {
        const c = std.ascii.toLower(name[0]);
        return switch (c) {
            'a'...'z' => blk: {
                const lc = [_]u8{c};
                break :blk std.meta.stringToEnum(Key, &lc);
            },
            '0'...'9' => switch (c) {
                '0' => .zero,
                '1' => .one,
                '2' => .two,
                '3' => .three,
                '4' => .four,
                '5' => .five,
                '6' => .six,
                '7' => .seven,
                '8' => .eight,
                '9' => .nine,
                else => null,
            },
            '+' => .plus,
            '-' => .minus,
            '=' => .equal,
            ',' => .comma,
            '.' => .period,
            '/' => .slash,
            '\\' => .backslash,
            ';' => .semicolon,
            '\'' => .apostrophe,
            '[' => .left_bracket,
            ']' => .right_bracket,
            '`' => .grave,
            else => null,
        };
    }
    // Common aliases, case-insensitive.
    const aliases = [_]struct { name: []const u8, key: Key }{
        .{ .name = "space", .key = .space },
        .{ .name = "del", .key = .delete },
        .{ .name = "delete", .key = .delete },
        .{ .name = "backspace", .key = .backspace },
        .{ .name = "esc", .key = .escape },
        .{ .name = "escape", .key = .escape },
        .{ .name = "enter", .key = .enter },
        .{ .name = "return", .key = .enter },
        .{ .name = "tab", .key = .tab },
        .{ .name = "left", .key = .left },
        .{ .name = "right", .key = .right },
        .{ .name = "up", .key = .up },
        .{ .name = "down", .key = .down },
        .{ .name = "home", .key = .home },
        .{ .name = "end", .key = .end },
        .{ .name = "pgup", .key = .page_up },
        .{ .name = "pageup", .key = .page_up },
        .{ .name = "pgdown", .key = .page_down },
        .{ .name = "pagedown", .key = .page_down },
        .{ .name = "ins", .key = .insert },
        .{ .name = "insert", .key = .insert },
        .{ .name = "plus", .key = .plus },
    };
    for (aliases) |a| {
        if (std.ascii.eqlIgnoreCase(name, a.name)) return a.key;
    }
    const lower = name;
    if ((lower[0] == 'f' or lower[0] == 'F') and lower.len <= 3) {
        inline for (@typeInfo(Key).@"enum".field_names) |field_name| {
            if (comptime (field_name.len == 2 or field_name.len == 3) and field_name[0] == 'f' and field_name[1] >= '0' and field_name[1] <= '9') {
                if (std.ascii.eqlIgnoreCase(name, field_name)) return @field(Key, field_name);
            }
        }
    }
    // Round-trip names produced by keyName(), e.g. "Num+", "Num0", "F5", lowercase letters.
    inline for (@typeInfo(Key).@"enum".field_names) |field_name| {
        const k = @field(Key, field_name);
        if (std.ascii.eqlIgnoreCase(name, keyName(k))) return k;
    }
    var lower_buf: [64]u8 = undefined;
    if (name.len <= lower_buf.len) {
        const l = std.ascii.lowerString(&lower_buf, name);
        if (std.meta.stringToEnum(Key, l)) |k| return k;
    }
    return null;
}

/// Maps a Windows virtual-key code to the dvui key used by stored bindings.
pub fn keyFromVk(vk: u32, shift: bool) ?dvui.enums.Key {
    const Key = dvui.enums.Key;
    const letters = [_]Key{ .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z };
    const digits = [_]Key{ .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine };
    const numpad = [_]Key{ .kp_0, .kp_1, .kp_2, .kp_3, .kp_4, .kp_5, .kp_6, .kp_7, .kp_8, .kp_9 };
    const funcs = [_]Key{ .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12 };
    if (vk >= 0x41 and vk <= 0x5A) return letters[vk - 0x41];
    if (vk >= 0x30 and vk <= 0x39) return digits[vk - 0x30];
    if (vk >= 0x60 and vk <= 0x69) return numpad[vk - 0x60];
    if (vk >= 0x70 and vk <= 0x7B) return funcs[vk - 0x70];
    return switch (vk) {
        0x08 => .backspace,
        0x09 => .tab,
        0x0D => .enter,
        0x1B => .escape,
        0x20 => .space,
        0x21 => .page_up,
        0x22 => .page_down,
        0x23 => .end,
        0x24 => .home,
        0x25 => .left,
        0x26 => .up,
        0x27 => .right,
        0x28 => .down,
        0x2D => .insert,
        0x2E => .delete,
        0x6A => .kp_multiply,
        0x6B => .kp_add,
        0x6D => .kp_subtract,
        0x6E => .kp_decimal,
        0x6F => .kp_divide,
        0xBA => .semicolon,
        0xBB => if (shift) .plus else .equal,
        0xBC => .comma,
        0xBD => .minus,
        0xBE => .period,
        0xBF => .slash,
        0xC0 => .grave,
        0xDB => .left_bracket,
        0xDC => .backslash,
        0xDD => .right_bracket,
        0xDE => .apostrophe,
        else => null,
    };
}

pub const ActionDef = struct {
    name: []const u8,
    label: []const u8,
    default: []const u8,
};

pub const actions = [_]ActionDef{
    .{ .name = "play_pause", .label = "play_pause", .default = "Space" },
    .{ .name = "camera_up", .label = "camera_up", .default = "" },
    .{ .name = "camera_down", .label = "camera_down", .default = "" },
    .{ .name = "camera_yaw_left", .label = "camera_yaw_left", .default = "" },
    .{ .name = "camera_yaw_right", .label = "camera_yaw_right", .default = "" },
    .{ .name = "camera_pitch_up", .label = "camera_pitch_up", .default = "" },
    .{ .name = "camera_pitch_down", .label = "camera_pitch_down", .default = "" },
    .{ .name = "camera_roll_left", .label = "camera_roll_left", .default = "" },
    .{ .name = "camera_roll_right", .label = "camera_roll_right", .default = "" },
    .{ .name = "camera_move_speed_up", .label = "increase_camera_move_speed", .default = "Ctrl++" },
    .{ .name = "camera_move_speed_down", .label = "decrease_camera_move_speed", .default = "Ctrl+-" },
    .{ .name = "camera_look_speed_up", .label = "increase_camera_look_speed", .default = "" },
    .{ .name = "camera_look_speed_down", .label = "decrease_camera_look_speed", .default = "" },
    .{ .name = "camera_lock_x", .label = "lock_x_axis", .default = "" },
    .{ .name = "camera_lock_y", .label = "lock_y_axis", .default = "" },
    .{ .name = "camera_lock_z", .label = "lock_z_axis", .default = "" },
    .{ .name = "camera_move_back_x", .label = "toggle_move_back_x", .default = "" },
    .{ .name = "camera_move_back_y", .label = "toggle_move_back_y", .default = "" },
    .{ .name = "camera_move_back_z", .label = "toggle_move_back_z", .default = "" },
    .{ .name = "camera_attach", .label = "toggle_camera_attach", .default = "" },
    .{ .name = "camera_fov_up", .label = "increase_fov", .default = "" },
    .{ .name = "camera_fov_down", .label = "decrease_fov", .default = "" },
    .{ .name = "render_dof_near_up", .label = "increase_dof_near", .default = "" },
    .{ .name = "render_dof_near_down", .label = "decrease_dof_near", .default = "" },
    .{ .name = "render_dof_mid_up", .label = "increase_dof_mid", .default = "" },
    .{ .name = "render_dof_mid_down", .label = "decrease_dof_mid", .default = "" },
    .{ .name = "render_dof_far_up", .label = "increase_dof_far", .default = "" },
    .{ .name = "render_dof_far_down", .label = "decrease_dof_far", .default = "" },
    .{ .name = "show_fog_of_war", .label = "toggle_fog_of_war", .default = "" },
    .{ .name = "show_selected_outline", .label = "toggle_selected_outline", .default = "" },
    .{ .name = "show_hover_outline", .label = "toggle_hover_outline", .default = "" },
    .{ .name = "show_floating_text", .label = "toggle_floating_text", .default = "" },
    .{ .name = "show_interface_all", .label = "toggle_all_interface", .default = "" },
    .{ .name = "show_interface_replay", .label = "toggle_replay_interface", .default = "" },
    .{ .name = "show_interface_score", .label = "toggle_score_interface", .default = "" },
    .{ .name = "show_interface_scoreboard", .label = "toggle_scoreboard", .default = "" },
    .{ .name = "show_interface_frames", .label = "toggle_fps", .default = "" },
    .{ .name = "show_interface_minimap", .label = "toggle_minimap", .default = "" },
    .{ .name = "show_interface_timeline", .label = "toggle_timeline", .default = "" },
    .{ .name = "show_interface_chat", .label = "toggle_chat", .default = "" },
    .{ .name = "show_interface_target", .label = "toggle_target", .default = "" },
    .{ .name = "show_interface_quests", .label = "toggle_quests", .default = "" },
    .{ .name = "show_interface_announce", .label = "toggle_announcements", .default = "" },
    .{ .name = "show_interface_killcallouts", .label = "toggle_kill_callouts", .default = "" },
    .{ .name = "show_interface_neutraltimers", .label = "toggle_objective_timers", .default = "" },
    .{ .name = "show_healthbar_champions", .label = "toggle_champion_health_bars", .default = "" },
    .{ .name = "show_healthbar_structures", .label = "toggle_structure_health_bars", .default = "" },
    .{ .name = "show_healthbar_wards", .label = "toggle_ward_health_bars", .default = "" },
    .{ .name = "show_healthbar_pets", .label = "toggle_pet_health_bars", .default = "" },
    .{ .name = "show_healthbar_minions", .label = "toggle_minion_health_bars", .default = "" },
    .{ .name = "show_environment", .label = "toggle_environment", .default = "" },
    .{ .name = "show_characters", .label = "toggle_characters", .default = "" },
    .{ .name = "show_champions", .label = "toggle_champions", .default = "" },
    .{ .name = "show_minions", .label = "toggle_minions", .default = "" },
    .{ .name = "show_particles", .label = "toggle_particles", .default = "" },
    .{ .name = "show_banners", .label = "toggle_banners", .default = "" },
    .{ .name = "sequence_play", .label = "play_sequence", .default = "Ctrl+Space" },
    .{ .name = "sequence_apply", .label = "apply_sequence_2", .default = "\\" },
    .{ .name = "sequence_new", .label = "new_sequence", .default = "Ctrl+N" },
    .{ .name = "sequence_copy", .label = "copy_sequence", .default = "" },
    .{ .name = "sequence_clear", .label = "clear_sequence", .default = "" },
    .{ .name = "sequence_del_kf", .label = "delete_keyframe", .default = "Del" },
    .{ .name = "sequence_next_kf", .label = "select_next_keyframe", .default = "" },
    .{ .name = "sequence_prev_kf", .label = "select_previous_keyframe", .default = "" },
    .{ .name = "sequence_adj_kf", .label = "select_adjacent_keyframes", .default = "" },
    .{ .name = "sequence_all_kf", .label = "select_all_keyframes", .default = "Ctrl+A" },
    .{ .name = "sequence_seek_kf", .label = "jump_to_keyframe", .default = "" },
    .{ .name = "sequence_undo", .label = "undo_sequence", .default = "Ctrl+Z" },
    .{ .name = "sequence_redo", .label = "redo_sequence", .default = "Ctrl+Shift+Z" },
    .{ .name = "time_minus_120", .label = "time_120s", .default = "" },
    .{ .name = "time_minus_60", .label = "time_60s", .default = "" },
    .{ .name = "time_minus_30", .label = "time_30s", .default = "" },
    .{ .name = "time_minus_10", .label = "time_10s", .default = "" },
    .{ .name = "time_minus_5", .label = "time_5s", .default = "" },
    .{ .name = "time_plus_5", .label = "time_5s_2", .default = "" },
    .{ .name = "time_plus_10", .label = "time_10s_2", .default = "" },
    .{ .name = "time_plus_30", .label = "time_30s_2", .default = "" },
    .{ .name = "time_plus_60", .label = "time_60s_2", .default = "" },
    .{ .name = "time_plus_120", .label = "time_120s_2", .default = "" },
    .{ .name = "kf_position", .label = "keyframe_position", .default = "+" },
    .{ .name = "kf_rotation", .label = "keyframe_rotation", .default = "+" },
    .{ .name = "kf_speed", .label = "keyframe_speed", .default = "" },
    .{ .name = "kf_fov", .label = "keyframe_fov", .default = "" },
    .{ .name = "kf_near_clip", .label = "keyframe_near_clip", .default = "" },
    .{ .name = "kf_far_clip", .label = "keyframe_far_clip", .default = "" },
    .{ .name = "kf_nav_grid", .label = "keyframe_nav_grid_offset", .default = "" },
    .{ .name = "kf_sky_rotation", .label = "keyframe_sky_rotation", .default = "" },
    .{ .name = "kf_sky_radius", .label = "keyframe_sky_radius", .default = "" },
    .{ .name = "kf_sky_offset", .label = "keyframe_sky_offset", .default = "" },
    .{ .name = "kf_sun_direction", .label = "keyframe_sun_direction", .default = "" },
    .{ .name = "kf_depth_fog_enable", .label = "keyframe_depth_fog_toggle", .default = "" },
    .{ .name = "kf_depth_fog_start", .label = "keyframe_depth_fog_start", .default = "" },
    .{ .name = "kf_depth_fog_end", .label = "keyframe_depth_fog_end", .default = "" },
    .{ .name = "kf_depth_fog_intensity", .label = "keyframe_depth_fog_intensity", .default = "" },
    .{ .name = "kf_depth_fog_color", .label = "keyframe_depth_fog_color", .default = "" },
    .{ .name = "kf_height_fog_enable", .label = "keyframe_height_fog_toggle", .default = "" },
    .{ .name = "kf_height_fog_start", .label = "keyframe_height_fog_start", .default = "" },
    .{ .name = "kf_height_fog_end", .label = "keyframe_height_fog_end", .default = "" },
    .{ .name = "kf_height_fog_intensity", .label = "keyframe_height_fog_intensity", .default = "" },
    .{ .name = "kf_height_fog_color", .label = "keyframe_height_fog_color", .default = "" },
    .{ .name = "kf_dof_enabled", .label = "keyframe_dof_toggle", .default = "" },
    .{ .name = "kf_dof_circle", .label = "keyframe_dof_circle", .default = "" },
    .{ .name = "kf_dof_width", .label = "keyframe_dof_width", .default = "" },
    .{ .name = "kf_dof_near", .label = "keyframe_dof_near", .default = "" },
    .{ .name = "kf_dof_mid", .label = "keyframe_dof_mid", .default = "" },
    .{ .name = "kf_dof_far", .label = "keyframe_dof_far", .default = "" },
};

pub const action_count = actions.len;

/// Maps visibility actions to Render field names.
pub fn renderFieldForVisibilityAction(name: []const u8) ?[]const u8 {
    const map = [_]struct { a: []const u8, f: []const u8 }{
        .{ .a = "show_fog_of_war", .f = "fogOfWar" },
        .{ .a = "show_selected_outline", .f = "outlineSelect" },
        .{ .a = "show_hover_outline", .f = "outlineHover" },
        .{ .a = "show_floating_text", .f = "floatingText" },
        .{ .a = "show_interface_all", .f = "interfaceAll" },
        .{ .a = "show_interface_replay", .f = "interfaceReplay" },
        .{ .a = "show_interface_score", .f = "interfaceScore" },
        .{ .a = "show_interface_scoreboard", .f = "interfaceScoreboard" },
        .{ .a = "show_interface_frames", .f = "interfaceFrames" },
        .{ .a = "show_interface_minimap", .f = "interfaceMinimap" },
        .{ .a = "show_interface_timeline", .f = "interfaceTimeline" },
        .{ .a = "show_interface_chat", .f = "interfaceChat" },
        .{ .a = "show_interface_target", .f = "interfaceTarget" },
        .{ .a = "show_interface_quests", .f = "interfaceQuests" },
        .{ .a = "show_interface_announce", .f = "interfaceAnnounce" },
        .{ .a = "show_interface_killcallouts", .f = "interfaceKillCallouts" },
        .{ .a = "show_interface_neutraltimers", .f = "interfaceNeutralTimers" },
        .{ .a = "show_healthbar_champions", .f = "healthBarChampions" },
        .{ .a = "show_healthbar_structures", .f = "healthBarStructures" },
        .{ .a = "show_healthbar_wards", .f = "healthBarWards" },
        .{ .a = "show_healthbar_pets", .f = "healthBarPets" },
        .{ .a = "show_healthbar_minions", .f = "healthBarMinions" },
        .{ .a = "show_environment", .f = "environment" },
        .{ .a = "show_characters", .f = "characters" },
        .{ .a = "show_champions", .f = "champions" },
        .{ .a = "show_minions", .f = "minions" },
        .{ .a = "show_particles", .f = "particles" },
        .{ .a = "show_banners", .f = "banners" },
    };
    for (map) |m| {
        if (std.mem.eql(u8, m.a, name)) return m.f;
    }
    return null;
}
