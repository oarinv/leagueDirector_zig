const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dvui_dep = b.dependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .sdl2,
    });

    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dvui", .module = dvui_dep.module("dvui_sdl2") },
            .{ .name = "sdl-backend", .module = dvui_dep.module("sdl2") },
        },
    });
    if (target.result.os.tag == .windows) {
        mod.linkSystemLibrary("ws2_32", .{});
        // Embed the icon resource into the Windows executable so Explorer shows the app icon.
        mod.addWin32ResourceFile(.{
            .file = b.path("resources/icon.rc"),
            .include_paths = &.{b.path("resources")},
        });
    }

    const exe = b.addExecutable(.{
        .name = "league-director",
        .root_module = mod,
    });
    if (target.result.os.tag == .windows) {
        // GUI subsystem: do not open a console window on startup.
        exe.subsystem = .windows;
    }
    b.installArtifact(exe);
    b.installDirectory(.{
        .source_dir = b.path("resources"),
        .install_dir = .bin,
        .install_subdir = "resources",
    });

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    const run_step = b.step("run", "Run League Director");
    run_step.dependOn(&run_cmd.step);
}
