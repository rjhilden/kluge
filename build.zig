const std = @import("std");

pub fn build(b: *std.Build) !void {
    const gpa = b.allocator;
    var io_threaded = std.Io.Threaded.init(gpa, .{});
    defer io_threaded.deinit();
    const io = io_threaded.io();

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const parsing_module = b.addModule("parsing", .{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/parsing/parsing.zig"),
    });

    const typechecking_module = b.addModule("typechecking", .{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/typechecking/typechecking.zig"),

        .imports = &.{
            .{ .name = "parsing", .module = parsing_module },
        },
    });

    const main_module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/main.zig"),

        .imports = &.{
            .{ .name = "parsing", .module = parsing_module },
            .{ .name = "typechecking", .module = typechecking_module },
        },
    });

    const main_exe = b.addExecutable(.{
        .name = "kluge",
        .root_module = main_module,
    });
    b.installArtifact(main_exe);

    const run_exe = b.addRunArtifact(main_exe);
    const run_step = b.step("run", "Run the program");
    run_step.dependOn(&run_exe.step);

    const test_step = b.step("test", "Run the tests");

    const src_dir = try std.Io.Dir.cwd().openDir(io, "src", .{ .iterate = true });
    defer src_dir.close(io);

    var src_walker = try src_dir.walk(gpa);
    while (try src_walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, "tests.zig")) continue;

        const tests = b.addRunArtifact(b.addTest(.{
            .root_module = b.createModule(.{
                .target = target,
                .optimize = optimize,
                .root_source_file = b.path(b.pathJoin(&.{ "src", entry.path })),
            }),
        }));
        test_step.dependOn(&tests.step);
    }

    const check_exe = b.addExecutable(.{
        .name = "kluge",
        .root_module = main_module,
    });

    const check_step = b.step("check", "Check for compile errors");
    check_step.dependOn(&check_exe.step);
}
