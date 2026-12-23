//! What a `build.zig.zon` says of its package: the one reader for the command line, a gate and an
//! editor.
const std = @import("std");
const Package = @This();

/// The name; empty where the manifest writes none.
name: []const u8 = "",
/// With the name, the package's identity: glint knows a package's declared rules by both.
fingerprint: ?u64 = null,
/// `.paths`: what a consumer fetches, as written. Empty where the manifest writes none.
paths: []const []const u8 = &.{},

/// Reads `manifest`; what is returned is on `a`. `InvalidManifest`: it is no ZON of a struct.
pub fn read(a: std.mem.Allocator, manifest: []const u8) error{ InvalidManifest, OutOfMemory }!Package {
    if (!std.unicode.utf8ValidateSlice(manifest)) return error.InvalidManifest;
    const ast = try std.zig.Ast.parse(a, try a.dupeSentinel(u8, manifest, 0), .{ .mode = .zon });
    if (ast.errors.len != 0) return error.InvalidManifest;
    const zoir = try std.zig.ZonGen.generate(a, ast, .{});
    if (zoir.hasCompileErrors()) return error.InvalidManifest;
    const root = std.zig.Zoir.Node.Index.root.get(&zoir);
    if (root != .struct_literal) return error.InvalidManifest;
    var package: Package = .{};
    for (root.struct_literal.names, 0..) |each, i| {
        const value = root.struct_literal.vals.at(@intCast(i)).get(&zoir);
        const key = each.get(&zoir);
        if (std.mem.eql(u8, key, "name")) switch (value) {
            .enum_literal => |name| package.name = try a.dupe(u8, name.get(&zoir)),
            .string_literal => |name| package.name = try a.dupe(u8, name),
            else => {},
        } else if (std.mem.eql(u8, key, "fingerprint")) switch (value) {
            .int_literal => |literal| package.fingerprint = switch (literal) {
                .small => |small| std.math.cast(u64, small),
                .big => |big| big.toInt(u64) catch null,
            },
            else => {},
        };
    }
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    package.paths = shipped(a, manifest, &diagnostics) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => &.{},
    };
    return package;
}

/// `.paths` alone, required, as Zig requires it: `diagnostics` says what is wrong and where.
pub fn shipped(a: std.mem.Allocator, manifest: []const u8, diagnostics: *std.zon.parse.Diagnostics) error{ ParseZon, OutOfMemory }![]const []const u8 {
    const parsed = try std.zon.parse.fromSlice(struct { paths: []const []const u8 }, .{
        .gpa = a,
        .arena = a,
        .source = try a.dupeSentinel(u8, manifest, 0),
        .diagnostics = diagnostics,
        .ignore_unknown_fields = true,
    });
    return parsed.paths;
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
