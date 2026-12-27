//! Zig's own library, for std's imports, where the command line names none: found as Zig finds it, by
//! `ZIG_LIB_DIR`, else beside the `zig` that `PATH` gives. glint runs no program to ask it.
const std = @import("std");
const builtin = @import("builtin");
const path = std.Io.Dir.path;

/// The library's directory, the one that holds `std/std.zig`; null where `environ` leads to none, as
/// where the `zig` on `PATH` is a script that starts another.
pub fn find(a: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map) error{ OutOfMemory, Canceled }!?[]const u8 {
    if (environ.get("ZIG_LIB_DIR")) |given| if (given.len != 0) return if (try holdsStd(a, io, given)) given else null;
    var directories = std.mem.tokenizeScalar(u8, environ.get("PATH") orelse return null, path.delimiter);
    while (directories.next()) |directory| {
        const program = try path.join(a, &.{ directory, if (builtin.target.os.tag == .windows) "zig.exe" else "zig" });
        // A link leads to the installation: the library is beside what it leads to.
        const real = std.Io.Dir.cwd().realPathFileAlloc(io, program, a) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => |e| return e,
            else => continue,
        };
        var at = path.dirname(real);
        while (at) |here| : (at = path.dirname(here)) for ([_][]const u8{ "lib", "lib/zig" }) |name| {
            const library = try path.join(a, &.{ here, name });
            if (try holdsStd(a, io, library)) return library;
        };
        // The first `zig` on the path is the one that runs.
        return null;
    }
    return null;
}

fn holdsStd(a: std.mem.Allocator, io: std.Io, library: []const u8) error{ OutOfMemory, Canceled }!bool {
    std.Io.Dir.cwd().access(io, try path.join(a, &.{ library, "std", "std.zig" }), .{}) catch |err| switch (err) {
        error.Canceled => |e| return e,
        // Whatever keeps it from being read, std is not read there.
        else => return false,
    };
    return true;
}

test "package files: std is found beside the first zig on the path, or where ZIG_LIB_DIR says" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const program = if (builtin.target.os.tag == .windows) "zig.exe" else "zig";
    for ([_][]const u8{ "shim/bin", "zig-0.17/lib/std", "brew/bin", "brew/lib/zig/std", "empty" }) |directory| try tmp.dir.createDirPath(io, directory);
    for ([_][]const u8{ "shim/bin/" ++ program, "zig-0.17/" ++ program, "zig-0.17/lib/std/std.zig", "brew/bin/" ++ program, "brew/lib/zig/std/std.zig" }) |file| try tmp.dir.writeFile(io, .{ .sub_path = file, .data = "" });
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    var environ: std.process.Environ.Map = .init(a);
    try std.testing.expectEqual(null, try find(a, io, &environ));
    const lib = try path.join(a, &.{ root, "zig-0.17", "lib" });
    for ([_]struct { []const []const u8, ?[]const u8 }{
        .{ &.{ "empty", "zig-0.17" }, lib },
        .{ &.{"brew/bin"}, try path.join(a, &.{ root, "brew", "lib/zig" }) },
    }) |case| {
        var list: std.ArrayList(u8) = .empty;
        for (case[0]) |directory| try list.print(a, "{s}{c}", .{ try path.join(a, &.{ root, directory }), path.delimiter });
        try environ.put("PATH", list.items);
        try std.testing.expectEqualStrings(case[1].?, (try find(a, io, &environ)).?); // unreachable: each case has one
    }
    // What ZIG_LIB_DIR says stands, right or wrong.
    try environ.put("ZIG_LIB_DIR", lib);
    try std.testing.expectEqualStrings(lib, (try find(a, io, &environ)).?);
    try environ.put("ZIG_LIB_DIR", root);
    try std.testing.expectEqual(null, try find(a, io, &environ));
}
