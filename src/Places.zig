//! The inputs a configuration's seams and test inputs name, its patterns compiled once. Every
//! pattern is matched against an input's whole path from the configuration's directory, by sweep:
//! `*` and `?` stay within a part, `**/` stands for whole parts, `[` opens a class, `\` escapes.
const std = @import("std");
const sweep = @import("sweep");
const rules = @import("Rule.zig");
const Config = rules.Config;
const slashed = rules.slashed;
const Places = @This();

config: Config,
/// One for each of `config.seams`, then one for each of `config.test_inputs`.
places: []Place,

const Place = union(enum) {
    pattern: sweep.Pattern,
    /// Every input under it: owned, with no `./`, `..` or closing `/`, and `.` for them all.
    directory: []const u8,

    fn holds(place: *const Place, path: []const u8) bool {
        switch (place.*) {
            .pattern => |*pattern| return pattern.matches(path),
            .directory => |dir| return std.mem.eql(u8, dir, ".") or (path.len > dir.len and std.mem.startsWith(u8, path, dir) and path[dir.len] == '/'),
        }
    }
};

/// A pattern sweep refuses: its text, and what is wrong with it from which byte on.
pub const Refused = struct { pattern: []const u8, problem: sweep.Diagnostics };

/// The places `config`, which `Config.validate` took, names. It borrows the configuration. Where a
/// pattern is refused, `refused` says which.
pub fn init(gpa: std.mem.Allocator, config: Config, refused: ?*Refused) sweep.CompileError!Places {
    const places = try gpa.alloc(Place, config.seams.len + config.test_inputs.len);
    errdefer gpa.free(places);
    var made: usize = 0;
    errdefer for (places[0..made]) |*place| release(gpa, place);
    for (config.seams) |seam| {
        places[made] = try placeOf(gpa, seam.file, seam.module, refused);
        made += 1;
    }
    for (config.test_inputs) |entry| {
        places[made] = try placeOf(gpa, entry.path, entry.module, refused);
        made += 1;
    }
    return .{ .config = config, .places = places };
}

pub fn deinit(places: *Places, gpa: std.mem.Allocator) void {
    for (places.places) |*place| release(gpa, place);
    gpa.free(places.places);
    places.* = undefined;
}

fn release(gpa: std.mem.Allocator, place: *Place) void {
    switch (place.*) {
        .pattern => |*pattern| pattern.deinit(),
        .directory => |dir| gpa.free(dir),
    }
}

fn placeOf(gpa: std.mem.Allocator, file: ?[]const u8, module: ?[]const u8, refused: ?*Refused) sweep.CompileError!Place {
    const text = file orelse {
        const path = try slashed(gpa, module.?);
        defer gpa.free(path);
        return .{ .directory = try std.Io.Dir.path.resolveAllocPosix(gpa, &.{path}) };
    };
    // A path from the configuration's directory may say so (`./src/*.zig`).
    var rest = text;
    while (std.mem.startsWith(u8, rest, "./")) rest = rest[2..];
    var problem: sweep.Diagnostics = .{};
    const pattern = sweep.Pattern.compile(gpa, rest, .{ .diagnostics = &problem }) catch |err| {
        if (err != error.OutOfMemory) if (refused) |out| {
            problem.offset += text.len - rest.len;
            out.* = .{ .pattern = text, .problem = problem };
        };
        return err;
    };
    return .{ .pattern = pattern };
}

/// Whether these are `config`'s places: it names the same entries from the same directories. The
/// settings of a run's files mostly share them.
pub fn of(places: *const Places, config: Config) bool {
    return places.config.seams.ptr == config.seams.ptr and places.config.seams.len == config.seams.len and
        places.config.test_inputs.ptr == config.test_inputs.ptr and places.config.test_inputs.len == config.test_inputs.len and
        same(places.config.paths_from, config.paths_from) and same(places.config.names_from, config.names_from);
}

fn same(x: ?[]const u8, y: ?[]const u8) bool {
    return if (x) |a| (if (y) |b| std.mem.eql(u8, a, b) else false) else y == null;
}

/// The first seam that holds the input at `name` (`Project.Input.place`) for the rule named `rule`.
pub fn seamOf(places: *const Places, name: []const u8, rule: []const u8) ?usize {
    var buffer: [path_buffer]u8 = undefined;
    const path = places.fromRoot(&buffer, name) orelse return null;
    for (places.config.seams, places.places[0..places.config.seams.len], 0..) |seam, *place, i| {
        if (!place.holds(path)) continue;
        for (seam.rules) |each| if (std.mem.eql(u8, each, rule)) return i;
    }
    return null;
}

/// The first test input entry that holds the input at `name`.
pub fn testInput(places: *const Places, name: []const u8) ?usize {
    var buffer: [path_buffer]u8 = undefined;
    const path = places.fromRoot(&buffer, name) orelse return null;
    for (places.places[places.config.seams.len..], 0..) |*place, i| if (place.holds(path)) return i;
    return null;
}

/// The path from the configuration's directory of the input at `name`, on `a`; null where it is outside.
pub fn pathOf(places: *const Places, a: std.mem.Allocator, name: []const u8) error{OutOfMemory}!?[]const u8 {
    var buffer: [path_buffer]u8 = undefined;
    return try a.dupe(u8, places.fromRoot(&buffer, name) orelse return null);
}

const path_buffer = 5 * std.Io.Dir.max_path_bytes;

/// `name`'s path from `paths_from`, a relative name resolved against `names_from` first,
/// in `buffer`; null where it lies outside that directory, so no entry holds it. With no
/// directory, as given (`./` aside). Every path is read with `/` between its parts, as the
/// entries are written: on Windows a `\` is one too (`D:\a\pkg` is `D:/a/pkg`).
fn fromRoot(places: *const Places, buffer: []u8, name: []const u8) ?[]const u8 {
    var fixed: std.heap.FixedBufferAllocator = .init(buffer);
    const a = fixed.allocator();
    // A path longer than any file system holds names no input.
    var relative = slashed(a, name) catch return null;
    while (std.mem.startsWith(u8, relative, "./")) relative = relative[2..];
    const root = slashed(a, places.config.paths_from orelse return relative) catch return null;
    if (absolute(relative)) return under(root, std.Io.Dir.path.resolveAllocPosix(a, &.{relative}) catch return null);
    const cwd = slashed(a, places.config.names_from orelse return relative) catch return null;
    const resolved = std.Io.Dir.path.resolveAllocPosix(a, &.{ cwd, relative }) catch return null;
    return under(root, resolved);
}
/// Whether `path`, `/` between its parts, starts at a root: `/`, or a drive (`D:/`).
fn absolute(path: []const u8) bool {
    if (std.mem.startsWith(u8, path, "/")) return true;
    return path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and path[2] == '/';
}
/// `name`'s path from `root`, where it lies under it.
fn under(root_raw: []const u8, name: []const u8) ?[]const u8 {
    const root = std.mem.trimEnd(u8, root_raw, "/");
    if (name.len > root.len and std.mem.startsWith(u8, name, root) and name[root.len] == '/') return name[root.len + 1 ..];
    return null;
}

/// What `config`'s places say of one name, for the tests.
fn seamIn(config: Config, name: []const u8, rule: []const u8) !?usize {
    var places: Places = try .init(std.testing.allocator, config, null);
    defer places.deinit(std.testing.allocator);
    return places.seamOf(name, rule);
}
fn testIn(config: Config, name: []const u8) !?usize {
    var places: Places = try .init(std.testing.allocator, config, null);
    defer places.deinit(std.testing.allocator);
    return places.testInput(name);
}
fn holds(pattern: []const u8, name: []const u8) !bool {
    return try testIn(.{ .test_inputs = &.{.{ .path = pattern }} }, name) != null;
}

test "a pattern is matched against the whole path, a `**/` standing for whole parts" {
    for ([_][]const u8{ "src/c.zig", "src/a/c.zig", "src/a/b/c.zig" }) |name| try std.testing.expect(try holds("src/**/c.zig", name));
    for ([_][]const u8{ "src/sync.zig", "src/arc.zig", "src/net/async.zig", "src/c.zig/d.zig", "c.zig" }) |name| try std.testing.expect(!try holds("src/**/c.zig", name));
    // A name with no `/` is the file at the root alone; `**/` asks for one at any depth.
    try std.testing.expect(try holds("build.zig", "build.zig") and !try holds("build.zig", "example/build.zig"));
    try std.testing.expect(try holds("*_test.zig", "a_test.zig") and !try holds("*_test.zig", "src/a_test.zig"));
    try std.testing.expect(try holds("**/build.zig", "build.zig") and try holds("**/build.zig", "a/b/build.zig"));
    try std.testing.expect(try holds("**/net/**/c.zig", "src/net/tls/c.zig") and !try holds("**/net/**/c.zig", "src/subnet/c.zig"));
    try std.testing.expect(try holds("src/**/*_test.zig", "src/a_test.zig") and try holds("src/**/?.zig", "src/a/b.zig") and !try holds("src/**/?.zig", "src/ab.zig"));
    // A `**` that is no part of its own stays within one, as a `*` does.
    try std.testing.expect(try holds("src/**", "src/a/b.zig") and try holds("src/a**/c.zig", "src/ab/c.zig") and !try holds("src/a**/c.zig", "src/ab/d/c.zig"));
    // A class, and a character meant as itself.
    try std.testing.expect(try holds("src/v[12].zig", "src/v2.zig") and !try holds("src/v[12].zig", "src/v3.zig") and try holds("src/\\[a\\].zig", "src/[a].zig"));
}

test "a directory and a pattern may be written from `./`, and `.` is the configuration's whole directory" {
    for ([_][]const u8{ "fixtures", "./fixtures", "fixtures/", "./a/../fixtures//" }) |module| {
        const config: Config = .{ .test_inputs = &.{.{ .module = module }}, .paths_from = "/pkg" };
        try std.testing.expectEqual(@as(?usize, 0), try testIn(config, "/pkg/fixtures/a.zig"));
        try std.testing.expectEqual(@as(?usize, null), try testIn(config, "/pkg/fixtures.zig"));
    }
    try std.testing.expectEqual(@as(?usize, 0), try testIn(.{ .test_inputs = &.{.{ .module = "./" }} }, "src/a.zig"));
    try std.testing.expect(try holds("./src/*.zig", "src/a.zig") and !try holds("./src/*.zig", "src/b/a.zig"));
}

test "a pattern sweep refuses is said, with where" {
    const config: Config = .{ .seams = &.{.{ .file = "src/a.zig", .rules = &.{"P007"}, .reason = "r" }}, .test_inputs = &.{.{ .path = "src/[ab" }} };
    var refused: Refused = undefined;
    try std.testing.expectError(error.InvalidPattern, init(std.testing.allocator, config, &refused));
    try std.testing.expectEqualStrings("src/[ab", refused.pattern);
    try std.testing.expectEqual(.unclosed_bracket, refused.problem.reason);
}

test "a file's setting shares the places of the configuration it was made from" {
    const config: Config = .{ .test_inputs = &.{.{ .path = "**/*_test.zig" }}, .paths_from = "/work" };
    var places: Places = try .init(std.testing.allocator, config, null);
    defer places.deinit(std.testing.allocator);
    var setting = config;
    setting.max_line_length = 80;
    try std.testing.expect(places.of(setting));
    setting.paths_from = "/other";
    try std.testing.expect(!places.of(setting));
    setting = config;
    setting.test_inputs = &.{};
    try std.testing.expect(!places.of(setting));
}

test "a seam holds a file, the files a pattern matches or a directory for the rules it names, and a test input entry a pattern or a directory" {
    const config: Config = .{
        .seams = &.{
            .{ .file = "src/uring.zig", .rules = &.{ "A007", "P007" }, .reason = "kernel-shared ring words" },
            .{ .module = "src/backend/", .rules = &.{"A007"}, .reason = "the backends are the runtime's seam" },
        },
        .test_inputs = &.{ .{ .path = "src/**/*_test.zig" }, .{ .module = "src/testing" } },
    };
    try config.validate();
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(config, "src/uring.zig", "P007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(config, "src/uring.zig", "A009"));
    try std.testing.expectEqual(@as(?usize, 1), try seamIn(config, "src/backend/kqueue/poll.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(config, "src/backend.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 0), try testIn(config, "src/odb/pack_test.zig"));
    try std.testing.expectEqual(@as(?usize, 1), try testIn(config, "src/testing/server.zig"));
    try std.testing.expectEqual(@as(?usize, null), try testIn(config, "src/odb/pack.zig"));
    // An input named by its full path is matched by its path from the configuration's directory.
    var rooted = config;
    rooted.paths_from = "/work/pkg/";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(rooted, "/work/pkg/src/uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(rooted, "/elsewhere/src/uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(rooted, "/work/pkg/tools/../src/./uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(rooted, "/work/pkg/../src/uring.zig", "A007"));
    // A relative name, from a run in the configuration's directory, above it or below it:
    // resolved against the working directory, then matched from the configuration's.
    var above = rooted;
    above.names_from = "/work";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(above, "pkg/src/uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(above, "./pkg/src/uring.zig", "P007"));
    try std.testing.expectEqual(@as(?usize, 1), try testIn(above, "pkg/src/testing/server.zig"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(above, "src/uring.zig", "A007"));
    var below = rooted;
    below.names_from = "/work/pkg/src";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(below, "uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 1), try seamIn(below, "backend/kqueue/poll.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 1), try testIn(below, "testing/server.zig"));
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(below, "../src/uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(below, "../../other/src/uring.zig", "A007"));
    var at = rooted;
    at.names_from = "/work/pkg";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(at, "./src/uring.zig", "A007"));
    // A Windows path: a drive, and on Windows `\` between its parts as well as `/` (release run
    // 44177284014: every seam missed on Windows, its paths read as relative and unslashed).
    var drive = config;
    drive.paths_from = "D:/work/pkg/";
    drive.names_from = "D:/work/pkg/src";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(drive, "D:/work/pkg/src/uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 1), try seamIn(drive, "backend/kqueue/poll.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, null), try seamIn(drive, "E:/work/pkg/src/uring.zig", "A007"));
    // Read alike on every host: a name written with `\\` is the same path.
    drive.paths_from = "D:\\work\\pkg";
    drive.names_from = "D:\\work\\pkg\\src";
    try std.testing.expectEqual(@as(?usize, 0), try seamIn(drive, "D:\\work\\pkg\\src\\uring.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 1), try seamIn(drive, "backend\\kqueue\\poll.zig", "A007"));
    try std.testing.expectEqual(@as(?usize, 1), try testIn(drive, "..\\src\\testing\\server.zig"));
    // A seam with no reason, both a file and a directory, or no rule is refused.
    const bad = [_]Config.Seam{ .{ .file = "a.zig", .rules = &.{"A007"}, .reason = " " }, .{ .file = "a.zig", .module = "src", .rules = &.{"A007"}, .reason = "r" }, .{ .file = "a.zig", .rules = &.{}, .reason = "r" } };
    for (bad) |seam| try std.testing.expectError(error.InvalidSelection, (Config{ .seams = &.{seam} }).validate());
}
