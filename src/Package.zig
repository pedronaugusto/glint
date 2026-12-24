//! What a `build.zig.zon` says of its package: the one reader for the command line, a gate and an
//! editor.
const std = @import("std");
const manifests = @import("manifest.zig");
const Tree = manifests.Tree;
const Package = @This();

/// The name; empty where the manifest writes none.
name: []const u8 = "",
/// With the name, the package's identity: glint knows a package's declared rules by both.
fingerprint: ?u64 = null,
/// `.paths`: what a consumer fetches, as written. Empty where the manifest writes none.
paths: []const []const u8 = &.{},

/// Reads `manifest`; what is returned is on `a`. `InvalidManifest`: it is no manifest Zig's parser
/// reads as a struct (`Tree`).
pub fn read(a: std.mem.Allocator, manifest: []const u8) error{ InvalidManifest, OutOfMemory }!Package {
    var said: []const u8 = "";
    const tree: Tree = try .init(a, manifest, &said);
    const all = try tree.fields(tree.root()) orelse return error.InvalidManifest;
    var package: Package = .{};
    if (try tree.field(all, "name")) |value| package.name = try tree.enumLiteral(value) orelse try tree.string(value) orelse "";
    if (try tree.field(all, "fingerprint")) |value| package.fingerprint = tree.unsigned(value);
    if (try tree.field(all, "paths")) |value| package.paths = try tree.strings(value) orelse &.{};
    return package;
}

test "a manifest gives the package's name, fingerprint and paths, each where it is written" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const whole = try read(a, ".{ .name = .glint, .version = \"0.1.0\", .fingerprint = 0x77d01758a12937de, .paths = .{ \"build.zig\", \"src\" } }");
    try std.testing.expectEqualStrings("glint", whole.name);
    try std.testing.expectEqual(@as(?u64, 0x77d01758a12937de), whole.fingerprint);
    try std.testing.expectEqualDeep(@as([]const []const u8, &.{ "build.zig", "src" }), whole.paths);
    const old = try read(a, ".{ .name = \"old\", .version = \"0.1.0\" }");
    try std.testing.expectEqualStrings("old", old.name);
    try std.testing.expectEqual(null, old.fingerprint);
    try std.testing.expectEqual(@as(usize, 0), old.paths.len);
    for ([_][]const u8{ "", ".{ .name = ", "\"text\"", ".{ .name = .a\xff }" }) |bad| try std.testing.expectError(error.InvalidManifest, read(a, bad));
}

/// The manifest `head` with a field `.x` of `times` of `open`, each closed by `close`.
fn nested(a: std.mem.Allocator, head: []const u8, open: []const u8, times: usize, close: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(a, "{s}.x = ", .{head});
    for (0..times) |_| try text.appendSlice(a, open);
    if (close.len == 0) try text.append(a, '1');
    for (0..times) |_| try text.appendSlice(a, close);
    try text.appendSlice(a, " }");
    return text.items;
}

test "a manifest is read as Zig reads it: what Package does not read is parsed and no more" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = ".{ .name = .p, .paths = .{\"src\"}, ";
    for ([_]struct { []const u8, bool }{
        // A number is not read where its field is not: std's float reader takes neither of these.
        .{ head ++ ".x = 0x.P0 }", true },
        .{ head ++ ".x = 0.0_05e94 }", true },
        .{ head ++ ".x = '\xc3' }", false },
        .{ try nested(a, head, ".{", 127, "}"), true },
        .{ try nested(a, head, ".{", 128, "}"), false },
        .{ try nested(a, head, "~", 128, ""), false },
        .{ head ++ ".paths = .{\"src\"} }", false },
        .{ head ++ ".x = 1, .x = 2 }", true },
        .{ ".{ .@\"n\\x61me\" = .p, .paths = .{\"s\\x72c\"} }", true },
        .{ ".{ .@\"n\\q\" = .p, .paths = .{\"src\"} }", false },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var said: []const u8 = "";
        if (case[1]) {
            const package = try read(a, case[0]);
            try std.testing.expectEqualStrings("p", package.name);
            try std.testing.expectEqualDeep(@as([]const []const u8, &.{"src"}), package.paths);
            try std.testing.expectEqualDeep(package.paths, try manifests.shipped(a, case[0], &said));
        } else {
            try std.testing.expectError(error.InvalidManifest, read(a, case[0]));
            try std.testing.expectError(error.InvalidManifest, manifests.shipped(a, case[0], &said));
            try std.testing.expect(said.len != 0);
        }
    }
    // A fingerprint is a whole number: a float is none, whatever its value.
    try std.testing.expectEqual(null, (try read(a, ".{ .fingerprint = 0x.P0 }")).fingerprint);
}
