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
        // 将图标资源编译进 Windows 可执行文件，使资源管理器显示程序图标。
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
        // GUI 子系统：启动时不创建控制台窗口。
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
