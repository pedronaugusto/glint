//! Runs one rule's check alone over sources a test writes, as a project rule of the id below: what
//! the unit tests of the rules that have a file each stand on. In a run those rules are glint's
//! own (`Rule.zig`, run from `Builtins.check`).
const std = @import("std");
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const Report = @import("Report.zig");
const Places = @import("Places.zig");
const rules = @import("Rule.zig");

pub const SameOperands = @import("SameOperands.zig");
pub const LostUpdate = @import("LostUpdate.zig");
pub const UniterableDir = @import("UniterableDir.zig");
pub const FixedDescriptor = @import("FixedDescriptor.zig");
pub const Redundant = @import("Redundant.zig");
pub const WriteOnlyHandle = @import("WriteOnlyHandle.zig");
pub const RepeatedCondition = @import("RepeatedCondition.zig");
pub const NarrowWidened = @import("NarrowWidened.zig");
pub const LargeStackArray = @import("LargeStackArray.zig");
pub const FixedComparison = @import("FixedComparison.zig");
pub const ExpectComparison = @import("ExpectComparison.zig");
pub const DiscardedCount = @import("DiscardedCount.zig");
pub const ExpectEqualOrder = @import("ExpectEqualOrder.zig");
pub const ElseOverEnum = @import("ElseOverEnum.zig");
pub const NeverFails = @import("NeverFails.zig");
pub const SelfRead = @import("SelfRead.zig");
pub const NeverLoops = @import("NeverLoops.zig");
pub const SelfRecursion = @import("SelfRecursion.zig");
pub const DocComment = @import("DocComment.zig");
pub const FieldNaming = @import("FieldNaming.zig");
pub const UnwrapTrap = @import("UnwrapTrap.zig");
pub const UndefinedReason = @import("UndefinedReason.zig");
pub const LeftoverDebugging = @import("LeftoverDebugging.zig");
pub const ConstantCondition = @import("ConstantCondition.zig");
pub const InexactFloat = @import("InexactFloat.zig");
pub const NanComparison = @import("NanComparison.zig");
pub const NarrowCounter = @import("NarrowCounter.zig");
pub const UndefinedConst = @import("UndefinedConst.zig");
pub const DeadErrdefer = @import("DeadErrdefer.zig");
pub const BuildOption = @import("BuildOption.zig");
pub const PublicAnytype = @import("PublicAnytype.zig");
pub const FunctionShape = @import("FunctionShape.zig");
pub const EmptyBranch = @import("EmptyBranch.zig");
pub const ImportOrder = @import("ImportOrder.zig");
pub const FieldOrder = @import("FieldOrder.zig");
pub const CommentedCode = @import("CommentedCode.zig");
pub const OpenTask = @import("OpenTask.zig");
pub const InferredErrors = @import("InferredErrors.zig");
pub const PositionalStream = @import("PositionalStream.zig");
pub const OwnedElements = @import("OwnedElements.zig");
pub const HandleMaps = @import("HandleMaps.zig");

/// A rule's check, as each rule's file exports it.
pub const Check = fn (*Context, Rule) Context.Error!void;

/// The id a check runs under as a project rule.
pub const test_id: Rule = @fromBackingInt(2001); // safe: an extension id this file owns, validated by glint.

/// `check` as a project rule under `test_id`.
pub fn projectRule(comptime check: Check) Context.Rule {
    const wrapped = struct {
        fn run(c: *Context) Context.Error!void {
            return check(c, test_id);
        }
    };
    return .{ .definition = .{ .id = test_id, .name = "ONE_RULE", .group = .zig_style, .purpose = "the rule under test" }, .check = wrapped.run };
}

/// A small std the rules' tests resolve `@import("std")` to: what they read of it.
pub const fixture_std =
    \\pub const testing = struct {
    \\    pub fn expect(ok: bool) !void { if (!ok) return error.TestUnexpectedResult; }
    \\    pub fn expectEqual(expected: anytype, actual: anytype) !void { _ = expected; _ = actual; }
    \\};
    \\pub const math = struct {
    \\    pub inline fn nan(comptime T: type) T { return 0; }
    \\    pub fn isNan(x: anytype) bool { return x != x; }
    \\};
    \\pub const Build = struct {
    \\    pub const Module = struct { pub const CreateOptions = struct { target: ?u8 = null, optimize: ?enum { Debug, ReleaseSafe, ReleaseFast, ReleaseSmall } = null }; };
    \\    pub fn standardOptimizeOption(b: *Build, options: struct {}) @FieldType(Module.CreateOptions, "optimize") { _ = b; _ = options; return null; }
    \\    pub fn standardTargetOptions(b: *Build, options: struct {}) u8 { _ = b; _ = options; return 0; }
    \\    pub fn resolveTargetQuery(b: *Build, query: struct {}) u8 { _ = b; _ = query; return 0; }
    \\    pub fn createModule(b: *Build, options: Module.CreateOptions) *Module { _ = b; _ = options; return undefined; }
    \\    pub fn addModule(b: *Build, name: []const u8, options: Module.CreateOptions) *Module { _ = b; _ = name; _ = options; return undefined; }
    \\};
    \\pub const posix = struct {
    \\    pub fn read(fd: i32, buf: []u8) !usize { _ = fd; return buf.len; }
    \\};
    \\pub const debug = struct {
    \\    pub fn panic(comptime format: []const u8, args: anytype) noreturn { _ = format; _ = args; unreachable; }
    \\};
    \\pub const Io = struct {
    \\    pub const Writer = struct {
    \\        end: usize = 0,
    \\        pub fn write(w: *Writer, bytes: []const u8) !usize { _ = w; return bytes.len; }
    \\        pub fn writeAll(w: *Writer, bytes: []const u8) !void { _ = w; _ = bytes; }
    \\    };
    \\    pub const Reader = struct {
    \\        seek: usize = 0,
    \\        pub fn readSliceShort(r: *Reader, buffer: []u8) !usize { _ = r; return buffer.len; }
    \\        pub fn readSliceAll(r: *Reader, buffer: []u8) !void { _ = r; _ = buffer; }
    \\    };
    \\    pub const File = struct {
    \\        handle: i32,
    \\        pub fn stdout() File { return .{ .handle = 1 }; }
    \\        pub fn stderr() File { return .{ .handle = 2 }; }
    \\        pub fn writer(file: File, io: Io, buffer: []u8) Writer { _ = file; _ = io; _ = buffer; return .{}; }
    \\        pub fn writerStreaming(file: File, io: Io, buffer: []u8) Writer { _ = file; _ = io; _ = buffer; return .{}; }
    \\        pub const Stat = struct { size: u64 };
    \\        pub fn stat(file: File, io: Io) !Stat { _ = file; _ = io; return .{ .size = 0 }; }
    \\        pub fn length(file: File, io: Io) !u64 { _ = file; _ = io; return 0; }
    \\        pub fn setLength(file: File, io: Io, n: u64) !void { _ = file; _ = io; _ = n; }
    \\        pub fn sync(file: File, io: Io) !void { _ = file; _ = io; }
    \\        pub fn close(file: File, io: Io) void { _ = file; _ = io; }
    \\        pub fn readPositional(file: File, io: Io, buffers: []const []u8, offset: u64) !usize { _ = file; _ = io; _ = offset; return buffers.len; }
    \\    };
    \\    pub const Dir = struct {
    \\        handle: i32,
    \\        pub const OpenFileOptions = struct { mode: enum { read_only, write_only, read_write } = .read_only };
    \\        pub const CreateFileOptions = struct { read: bool = false, truncate: bool = true };
    \\        pub fn openFile(dir: Dir, io: Io, path: []const u8, options: OpenFileOptions) !File { _ = dir; _ = io; _ = path; _ = options; return .{ .handle = 3 }; }
    \\        pub fn createFile(dir: Dir, io: Io, path: []const u8, options: CreateFileOptions) !File { _ = dir; _ = io; _ = path; _ = options; return .{ .handle = 3 }; }
    \\        pub fn openFileAbsolute(io: Io, path: []const u8, options: OpenFileOptions) !File { _ = io; _ = path; _ = options; return .{ .handle = 3 }; }
    \\        pub fn createFileAbsolute(io: Io, path: []const u8, options: CreateFileOptions) !File { _ = io; _ = path; _ = options; return .{ .handle = 3 }; }
    \\    };
    \\};
;

/// What a run of one rule over one file found (`run`): its findings' messages and any
/// run error it raised.
pub const Found = struct {
    messages: std.ArrayList([]const u8) = .empty,
    refused: usize = 0,
    /// Sites the rule found outside its language (`Context.unknownAt`).
    outside: usize = 0,
    /// Sites the rule read in code no compiled root holds, every site that needs a type in a run
    /// without roots.
    not_reached: usize = 0,
    fixes: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *Found, gpa: std.mem.Allocator) void {
        for (self.messages.items) |m| gpa.free(m);
        for (self.fixes.items) |f| gpa.free(f);
        self.messages.deinit(gpa);
        self.fixes.deinit(gpa);
    }
};

/// Runs `check` over the first file of `project` under `test_id`, as the runner runs a project
/// rule: its own run's types, the file's context, a sink that keeps each finding's message.
pub fn run(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, comptime check: Check) !Found {
    return runWith(gpa, project, file, check, .none());
}

/// As `run`, under `base`'s options (its limits) with the rule selected.
pub fn runWith(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, comptime check: Check, base: rules.Config) !Found {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var typed: Typed = .{ .project = project, .gpa = a };
    defer typed.deinit();
    var sink: Context.Sink = .{ .diagnostic = Collect.diagnostic, .refuse = Collect.refuse, .config = Collect.configOf, .outside = Collect.outside, .not_reached = Collect.notReached };
    var collector: Collect = .{ .gpa = gpa, .config = selected(base) };
    var places: Places = try .init(gpa, collector.config, null);
    defer places.deinit(gpa);
    const before = collecting;
    collecting = &collector;
    defer collecting = before;
    const definitions = [_]rules.Definition{projectRule(check).definition};
    var context: Context = .{ .allocator = a, .backing = gpa, .project = project, .file = file, .config = collector.config, .test_input = places.testInput(project.at(file).input.place()) != null, .held = Context.hold(&typed), .definitions = &definitions, .sink = &sink };
    try check(&context, test_id);
    return collector.found;
}

/// The collector the sink of the run in progress on this thread hands each finding to: a sink's
/// callbacks are given the sink alone.
threadlocal var collecting: ?*Collect = null;

const Collect = struct {
    found: Found = .{},
    gpa: std.mem.Allocator,
    config: rules.Config,

    fn diagnostic(_: *Context.Sink, _: Rule, _: u32, _: u32, message: []const u8, _: []const Report.Span, fix: []const Report.Edit) Context.Error!void {
        const self = collecting orelse return;
        try self.found.messages.append(self.gpa, try self.gpa.dupe(u8, message));
        for (fix) |edit| try self.found.fixes.append(self.gpa, try self.gpa.dupe(u8, edit.text));
    }
    fn refuse(_: *Context.Sink, _: []const u8) Context.Error!void {
        const self = collecting orelse return;
        self.found.refused += 1;
    }
    fn outside(_: *Context.Sink, _: Rule, _: u32) Context.Error!void {
        const self = collecting orelse return;
        self.found.outside += 1;
    }
    fn notReached(_: *Context.Sink, _: Rule, _: u32) Context.Error!void {
        const self = collecting orelse return;
        self.found.not_reached += 1;
    }
    fn configOf(_: *Context.Sink, _: Project.FileId) rules.Config {
        const self = collecting orelse return selected(.none());
        return self.config;
    }
};

fn selected(base: rules.Config) rules.Config {
    var config = base;
    config.selections = &.{.{ .rule = test_id, .level = .report }};
    return config;
}

/// Runs `check` over `source` (with `fixture_std` as std) and expects `expected` findings and
/// no run error.
pub fn expectFindings(comptime check: Check, source: []const u8, expected: usize) !void {
    return expectFindingsNamed(check, "fixture", source, expected);
}

/// As `expectFindings`, the file named `name` (`build.zig`).
pub fn expectFindingsNamed(comptime check: Check, name: []const u8, source: []const u8, expected: usize) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = name, .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{});
    defer project.deinit();
    var found = try run(gpa, &project, project.sources[0].id, check);
    defer found.deinit(gpa);
    try std.testing.expectEqual(expected, found.messages.items.len);
    try std.testing.expectEqual(@as(usize, 0), found.refused);
}

/// Runs `check` over `source` and expects `findings` findings, `refused` run errors (a ban's
/// unknown that is glint's own failure) and `outside` sites outside the rule's language.
pub fn expectUnknowns(comptime check: Check, source: []const u8, findings: usize, refused: usize, outside: usize) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{});
    defer project.deinit();
    var found = try run(gpa, &project, project.sources[0].id, check);
    defer found.deinit(gpa);
    try std.testing.expectEqual(findings, found.messages.items.len);
    try std.testing.expectEqual(refused, found.refused);
    try std.testing.expectEqual(outside, found.outside);
}

/// Runs `check` over `source` with no compiled root and expects no finding and `expected` sites
/// counted not reached.
pub fn expectNotReached(comptime check: Check, source: []const u8, expected: usize) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{});
    defer project.deinit();
    var found = try run(gpa, &project, project.sources[0].id, check);
    defer found.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 0), found.messages.items.len);
    try std.testing.expectEqual(expected, found.not_reached);
}

test "a site that needs a type, in a run without compiled roots, is counted not reached by the rule that cannot read it; one the source decides is not" {
    const prelude = "const std = @import(\"std\"); ";
    try expectNotReached(DiscardedCount.check, prelude ++ "pub fn f(w: *std.Io.Writer, b: []const u8) !void { _ = try w.write(b); }", 1);
    try expectNotReached(DiscardedCount.check, prelude ++ "pub fn f(w: *std.Io.Writer, b: []const u8) !void { _ = try w.other(b); try w.writeAll(b); }", 0);
    try expectNotReached(ExpectComparison.check, prelude ++ "const T = struct { a: u8 }; pub fn f(t: T) !void { const a: u32 = 1; try t.expect(a == 1); }", 1);
    try expectNotReached(ExpectComparison.check, prelude ++ "const T = struct { a: u8 }; pub fn f(t: T) !void { const a: u32 = 1; try t.expect(a < 1); try t.check(a == 1); }", 0);
    try expectNotReached(ExpectEqualOrder.check, prelude ++ "const T = struct { a: u8 }; pub fn f(t: T) !void { const a: u32 = 1; try t.expectEqual(a, 1); try t.expectEqual(1, a); }", 1);
    try expectNotReached(FixedComparison.check, "pub fn f(s: []const u8) bool { return s.len < 0; }", 1);
    try expectNotReached(FixedComparison.check, "pub fn f(s: []const u8, x: i32) bool { return s.len > 0 or x < 0; }", 0);
    try expectNotReached(PositionalStream.check, prelude ++ "pub fn f(io: std.Io, file: std.Io.File, b: []u8) void { _ = file.writer(io, b); _ = file.writerStreaming(io, b); }", 1);
    try expectNotReached(WriteOnlyHandle.check, prelude ++ "pub fn f(io: std.Io, dir: std.Io.Dir) !void { const file = try dir.createFile(io, \"x\", .{}); _ = file.reader(io, &.{}); }", 1);
}

test "an enum literal spelled like a constant in its scope is no read of it" {
    const kind = "const Kind = enum { x, y }; ";
    try expectFindings(UndefinedConst.check, kind ++ "pub fn f(k: Kind) bool { const x: u32 = undefined; _ = @TypeOf(x); return k == .x; }", 0);
    try expectFindings(UndefinedConst.check, kind ++ "pub fn f(k: Kind) bool { const x: u32 = undefined; return k == .x and x == 1; }", 1);
}

/// As `expectFindings`, under `base`'s options (its limits).
pub fn expectFindingsWith(comptime check: Check, base: rules.Config, source: []const u8, expected: usize) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{});
    defer project.deinit();
    var found = try runWith(gpa, &project, project.sources[0].id, check, base);
    defer found.deinit(gpa);
    try std.testing.expectEqual(expected, found.messages.items.len);
    try std.testing.expectEqual(@as(usize, 0), found.refused);
}

/// As `expectFindings`, and the fix edits' texts, in order, are `fixes`.
pub fn expectFixes(comptime check: Check, source: []const u8, expected: usize, fixes: []const []const u8) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{});
    defer project.deinit();
    var found = try run(gpa, &project, project.sources[0].id, check);
    defer found.deinit(gpa);
    try std.testing.expectEqual(expected, found.messages.items.len);
    try std.testing.expectEqual(fixes.len, found.fixes.items.len);
    for (fixes, found.fixes.items) |want, got| try std.testing.expectEqualStrings(want, got);
}

test {
    _ = SameOperands;
    _ = LostUpdate;
    _ = UniterableDir;
    _ = FixedDescriptor;
    _ = Redundant;
    _ = WriteOnlyHandle;
    _ = RepeatedCondition;
    _ = NarrowWidened;
    _ = LargeStackArray;
    _ = FixedComparison;
    _ = ExpectComparison;
    _ = DiscardedCount;
    _ = ExpectEqualOrder;
    _ = ElseOverEnum;
    _ = NeverFails;
    _ = SelfRead;
    _ = NeverLoops;
    _ = SelfRecursion;
    _ = DocComment;
    _ = FieldNaming;
    _ = UnwrapTrap;
    _ = UndefinedReason;
    _ = LeftoverDebugging;
    _ = ConstantCondition;
    _ = InexactFloat;
    _ = NanComparison;
    _ = NarrowCounter;
    _ = UndefinedConst;
    _ = DeadErrdefer;
    _ = BuildOption;
    _ = PublicAnytype;
    _ = FunctionShape;
    _ = EmptyBranch;
    _ = ImportOrder;
    _ = FieldOrder;
    _ = CommentedCode;
    _ = OpenTask;
    _ = InferredErrors;
    _ = PositionalStream;
    _ = OwnedElements;
    _ = HandleMaps;
}
