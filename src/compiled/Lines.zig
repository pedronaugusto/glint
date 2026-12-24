//! Where the declarations of an incremental build are now. Zig's incremental linker writes a
//! declaration's line when it writes the declaration, and not again when only its line moves: a
//! line added above a function leaves the function, its rows and its calls where they were, and a
//! function an update took out keeps its entry. Their names hold: a declaration is the one of
//! its name in its container. `follow` finds each in the sources, by name from its file's own
//! structure down, and gives it the line it has there. One its names do not lead to (in a
//! function, a `comptime` block, or a type beside another like it) has moved as the declarations
//! around it have, if the sources hold one of its kind and name there. Any other loses its line,
//! and what the sources have of its name is unsure (`Compiled.unsure`). Glint reads no line of
//! such a build before this.
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("../Model.zig");
const Project = @import("../Project.zig");
const Compiled = @import("../Compiled.zig");
const binding = @import("../binding.zig");

const none = Compiled.none;

/// Gives each line `c` states of a file of `project` the one `project`'s source has now, and
/// indexes `c` by them. The lines of a file the project does not hold stay. A build that is not
/// incremental states its sources' own lines, and nothing is read. What an incremental build
/// holds of a function nothing calls any more is of the source it was last compiled from: the
/// binary does not say so.
pub fn follow(c: *Compiled, project: *const Project) error{OutOfMemory}!void {
    if (c.current(project.identity)) return;
    const gpa = c.gpa;
    const stated = c.dwarf.entries.items(.line);
    const calls = c.dwarf.entries.items(.call_line);
    if (c.written.lines.len == 0) {
        const lines_written = try gpa.dupe(u32, stated);
        errdefer gpa.free(lines_written);
        // Both made before either is stored: a literal's fields are stored one by one.
        const calls_written = try gpa.dupe(u32, calls);
        c.written = .{ .lines = lines_written, .calls = calls_written };
    }
    // From here the entries state no one project's lines, until they state this one's.
    c.followed = null;
    @memcpy(stated, c.written.lines);
    @memcpy(calls, c.written.calls);
    // An earlier call that ran out of memory may have left the index unmade.
    if (!c.whole) try c.reindex();
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const e = c.dwarf.entries.slice();
    _ = try c.bound(project.identity, project.sources);
    var lines: Lines = .{ .a = a, .c = c, .project = project, .containers = try a.alloc(Found, e.len), .instances = .empty };
    @memset(lines.containers, .unread);
    // A generic function's container has no name: each instance of it has the function's.
    for (e.items(.specification), e.items(.kind), e.items(.name), 0..) |of, kind, name, i| switch (kind) {
        .structure, .@"union", .enumeration => if (name.len != 0) if (c.entry(of)) |generic| {
            _ = try lines.instances.getOrPutValue(a, generic, @intCast(i)); // safe: entries are counted in u32
        },
        else => {},
    };
    const now = try a.dupe(u32, e.items(.line));
    var declared: std.AutoHashMapUnmanaged(binding.Decl, u32) = .empty;
    var twins: std.ArrayList(u32) = .empty;
    var lost: std.ArrayList(u32) = .empty;
    var moves: Moves = .{ .a = a };
    for (now, 0..) |*line, i_usize| {
        if (line.* == 0) continue;
        const i: u32 = @intCast(i_usize); // safe: entries are counted in u32
        const was = line.*;
        switch (try lines.place(i)) {
            .unread, .elsewhere => continue,
            .gone => {
                try lost.append(a, i);
                continue;
            },
            .container => |at| line.* = lines.lineOf(at.file, lines.model(at.file).scopes[@backingInt(at.scope)].first),
            .decl => |decl| {
                const source = project.at(decl.file);
                line.* = lines.lineOf(decl.file, source.file.tree.firstToken(source.model.declarations[@backingInt(decl.index)].node));
                // Two entries of one name: the source's, and one an update took out before it
                // came back. Nothing says which is which.
                if (instanceMark(e.items(.name)[i]) == null and (try declared.getOrPutValue(a, decl, i)).value_ptr.* != i) try twins.append(a, i);
            },
            .@"test" => |at| line.* = lines.lineOf(at.file, project.at(at.file).file.tree.firstToken(at.node)),
        }
        if (lines.sourceOf(i)) |file| try moves.add(file, was, line.*);
    }
    moves.sort();
    var unsure: std.ArrayList(Compiled.Place) = .empty;
    for (lost.items) |i| {
        const file = lines.sourceOf(i) orelse continue;
        const was = now[i];
        now[i] = moves.settle(file, was, i, &lines);
        if (now[i] != 0) continue;
        const name = e.items(.name)[i];
        const bare = name[0 .. instanceMark(name) orelse name.len];
        for (lines.model(file).declarations) |record| if (std.mem.eql(u8, record.name, bare)) {
            try unsure.append(a, .{ .file = @backingInt(file), .line = lines.lineOf(file, project.at(file).file.tree.firstToken(record.node)) });
        };
    }
    // A call's line counts from the function it is inlined into.
    for (calls, 0..) |*call, i| {
        if (call.* == 0) continue;
        const function = c.dwarf.callerOf(@intCast(i)) orelse continue; // safe: entries are counted in u32
        call.* = if (now[function] == 0) 0 else call.* -| stated[function] +| now[function];
    }
    @memcpy(stated, now);
    try c.reindex();
    c.unsure.clearRetainingCapacity();
    for (twins.items) |i| if (c.placeOf(i)) |place| try c.unsure.put(gpa, place, {});
    const table = try c.bound(project.identity, project.sources);
    for (unsure.items) |place| if (table.files[place.file] != none) try c.unsure.put(gpa, .{ .file = table.files[place.file], .line = place.line }, {});
    c.followed = project.identity;
}

/// How far the declarations found by name have moved, by file and the line each was written at.
const Moves = struct {
    a: std.mem.Allocator,
    all: std.ArrayList(Move) = .empty,

    const Move = struct {
        file: u32,
        was: u32,
        now: u32,

        fn before(_: void, x: Move, y: Move) bool {
            return if (x.file != y.file) x.file < y.file else x.was < y.was;
        }
        fn order(wanted: struct { u32, u32 }, m: Move) std.math.Order {
            return if (wanted[0] != m.file) std.math.order(wanted[0], m.file) else std.math.order(wanted[1], m.was);
        }
    };

    fn add(m: *Moves, file: Project.FileId, was: u32, now: u32) error{OutOfMemory}!void {
        try m.all.append(m.a, .{ .file = @backingInt(file), .was = was, .now = now });
    }

    fn sort(m: *Moves) void {
        std.mem.sort(Move, m.all.items, {}, Move.before);
    }

    /// The line the entry `i`, written at `was`, has in `file` now: moved as the declaration
    /// found before it or the one after it was, where the sources hold one of its kind and name.
    /// 0 where neither leads to one, or each to another.
    fn settle(m: *const Moves, file: Project.FileId, was: u32, i: u32, lines: *const Lines) u32 {
        const all = m.all.items;
        const after = std.sort.upperBound(Move, all, .{ @backingInt(file), was }, Move.order);
        var settled: u32 = 0;
        for ([_]?Move{ if (after > 0) all[after - 1] else null, if (after < all.len) all[after] else null }) |each| {
            const move = each orelse continue;
            if (move.file != @backingInt(file)) continue;
            const line = std.math.cast(u32, @as(i64, was) + move.now - move.was) orelse continue;
            if (line == 0 or line == settled or !lines.stands(file, line, i)) continue;
            if (settled != 0) return 0;
            settled = line;
        }
        return settled;
    }
};

/// What the sources hold for an entry: nothing yet asked; a file the project does not hold;
/// nothing, where they declare none such; or a container, a declaration or a test.
const Found = union(enum) {
    unread,
    elsewhere,
    gone,
    container: binding.Namespace,
    decl: binding.Decl,
    @"test": struct { file: Project.FileId, node: Ast.Node.Index },
};

const Lines = struct {
    a: std.mem.Allocator,
    c: *const Compiled,
    project: *const Project,
    /// Each entry's container in the sources, read once.
    containers: []Found,
    /// One instance of each generic function's container, by the container's entry.
    instances: std.AutoHashMapUnmanaged(u32, u32),

    /// What the sources hold where the entry `i` is declared.
    fn place(lines: *Lines, i: u32) error{OutOfMemory}!Found {
        const e = lines.c.dwarf.entries.slice();
        const name = e.items(.name)[i];
        if (name.len == 0 or writtenMark(name) != null) return lines.container(i, 0);
        // One in no container is another linker's (compiler_rt, linked in whole).
        if (e.items(.zig_parent)[i] == none) return .elsewhere;
        const holder = switch (try lines.container(lines.c.entry(e.items(.zig_parent)[i]) orelse return .gone, 0)) {
            .container => |at| at,
            else => |other| return other,
        };
        const function = e.items(.kind)[i] == .subprogram;
        if (function) if (try lines.testNamed(holder, name)) |found| return found;
        const found = lines.declaration(holder, name[0 .. instanceMark(name) orelse name.len]);
        // A value of that name may hold the function, or one of its own: another declaration.
        if (found == .decl and function != (lines.model(holder.file).declarations[@backingInt(found.decl.index)].kind == .function)) return .gone;
        return found;
    }

    /// The project's file the entry `i` is in; null where the project does not hold it.
    fn sourceOf(lines: *const Lines, i: u32) ?Project.FileId {
        const file = lines.c.fileOf(i);
        if (file == none) return null;
        const at = lines.c.sources.sources[file];
        return if (at == none) null else lines.project.sources[at].id;
    }

    /// Whether the sources hold one of the kind and the name of the entry `i` on `line` of `file`.
    fn stands(lines: *const Lines, file: Project.FileId, line: u32, i: u32) bool {
        const e = lines.c.dwarf.entries.slice();
        const at = lines.model(file);
        const source = lines.project.at(file).file;
        const name = e.items(.name)[i];
        const kind = e.items(.kind)[i];
        switch (kind) {
            .structure, .@"union", .enumeration => for (at.scopes) |scope| {
                if (scope.kind != .container or lines.lineOf(file, scope.first) != line) continue;
                if (lines.writtenAt(source, scope, e.items(.column)[i])) return true;
            },
            else => {
                const bare = name[0 .. instanceMark(name) orelse name.len];
                for (at.declarations) |record| {
                    if (!std.mem.eql(u8, record.name, bare) or (record.kind == .function) != (kind == .subprogram)) continue;
                    if (lines.lineOf(file, source.tree.firstToken(record.node)) == line) return true;
                }
            },
        }
        return false;
    }

    /// Whether the container `scope` of `source` is written at `column`, its own word's or that
    /// of the one before it (`extern struct`); one with no column stated may be any.
    fn writtenAt(_: *const Lines, source: *const @import("../File.zig"), scope: Model.Scope, column: u32) bool {
        const tree = &source.tree;
        return column == 0 or source.column(tree.tokenStart(scope.first)) == column or source.column(tree.tokenStart(tree.nodeMainToken(scope.node))) == column;
    }

    /// The container the entry `i` is, in the sources: a file's own, a generic function's (by an
    /// instance of it, or as one), or the one a declaration of its container's holds.
    fn container(lines: *Lines, i: u32, depth: usize) error{OutOfMemory}!Found {
        if (depth > 64) return .gone;
        if (lines.containers[i] == .unread) lines.containers[i] = try lines.containerOnce(i, depth);
        return lines.containers[i];
    }

    fn containerOnce(lines: *Lines, i: u32, depth: usize) error{OutOfMemory}!Found {
        const c = lines.c;
        const e = c.dwarf.entries.slice();
        if (c.files[i] != none) {
            if (c.file_structs.get(c.files[i]) != i) return .gone;
            const table = try c.bound(lines.project.identity, lines.project.sources);
            if (table.sources[c.files[i]] == none) return .elsewhere;
            return .{ .container = binding.rootOf(lines.project, lines.project.sources[table.sources[c.files[i]]].id) };
        }
        if (c.entry(e.items(.specification)[i])) |generic| return lines.container(generic, depth + 1);
        const named = if (e.items(.name)[i].len != 0) i else lines.instances.get(i) orelse return .gone;
        const holder = switch (try lines.container(c.entry(e.items(.zig_parent)[named]) orelse return .gone, depth + 1)) {
            .container => |at| at,
            else => |other| return other,
        };
        const name = e.items(.name)[named];
        const mark = if (named == i) writtenMark(name) orelse name.len else std.mem.findScalar(u8, name, '(') orelse return .gone;
        const decl = switch (lines.declaration(holder, name[0..mark])) {
            .decl => |decl| decl,
            else => return .gone,
        };
        if (named != i) return if (try binding.returnedContainer(lines.a, lines.project, decl)) |at| .{ .container = at } else .gone;
        if (mark != name.len) return lines.written(decl, e.items(.column)[i]);
        const held = binding.declared(lines.a, lines.project, decl) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidIdentifier => return .gone,
        };
        return if (held == .namespace) .{ .container = held.namespace } else .gone;
    }

    /// The container written in place in `decl`, at `column`: the one there, or none where more
    /// are, as the line Zig wrote for it may be an old one.
    fn written(lines: *const Lines, decl: binding.Decl, column: u32) Found {
        const source = lines.project.at(decl.file);
        const tree = &source.file.tree;
        const node = source.model.declarations[@backingInt(decl.index)].node;
        var found: Found = .gone;
        for (source.model.scopes) |scope| {
            if (scope.kind != .container or scope.first < tree.firstToken(node) or scope.last > tree.lastToken(node)) continue;
            if (!lines.writtenAt(source.file, scope, column)) continue;
            if (found != .gone) return .gone;
            found = .{ .container = .{ .file = decl.file, .scope = scope.id } };
        }
        return found;
    }

    fn declaration(lines: *const Lines, holder: binding.Namespace, name: []const u8) Found {
        const at = lines.model(holder.file);
        const index = at.scopes[@backingInt(holder.scope)].names.get(name) orelse return .gone;
        return .{ .decl = .{ .file = holder.file, .index = index } };
    }

    /// The test Zig names `name` in `holder`: `test.` and its name, `decltest.` and the
    /// declaration's it names, or `test_` and its place among those that have none. Null for a
    /// name no test has; `gone` for a test the sources have not.
    fn testNamed(lines: *const Lines, holder: binding.Namespace, name: []const u8) error{OutOfMemory}!?Found {
        const kinds = [_][]const u8{ "test.", "decltest.", "test_" };
        const kind = for (kinds, 0..) |prefix, k| {
            if (std.mem.startsWith(u8, name, prefix)) break k;
        } else return null;
        const wanted = name[kinds[kind].len..];
        const unnamed = std.fmt.parseInt(usize, wanted, 10) catch null;
        if (kind == 2 and unnamed == null) return null;
        const at = lines.model(holder.file);
        const tree = &lines.project.at(holder.file).file.tree;
        var seen: usize = 0;
        for (at.scopes) |scope| {
            if (scope.kind != .@"test" or scope.parent != holder.scope) continue;
            var node = scope.node;
            while (tree.nodeTag(node) != .test_decl) node = at.parentOf(node) orelse break;
            if (tree.nodeTag(node) != .test_decl) continue;
            const found: Found = .{ .@"test" = .{ .file = holder.file, .node = node } };
            const token = tree.nodeData(node).opt_token_and_node[0].unwrap() orelse {
                if (kind == 2 and seen == unnamed.?) return found;
                seen += 1;
                continue;
            };
            const text = tree.tokenSlice(token);
            const spelled = switch (tree.tokenTag(token)) {
                .string_literal => if (kind != 0) continue else std.zig.string_literal.parseAlloc(lines.a, text) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidLiteral => continue,
                },
                else => if (kind != 1) continue else Model.identifier(lines.a, text) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => continue,
                },
            };
            if (std.mem.eql(u8, spelled, wanted)) return found;
        }
        return if (kind == 2 and lines.declaration(holder, name) == .decl) null else .gone;
    }

    fn model(lines: *const Lines, file: Project.FileId) *const Model {
        return &lines.project.at(file).model;
    }

    fn lineOf(lines: *const Lines, file: Project.FileId, token: Ast.TokenIndex) u32 {
        const source = lines.project.at(file).file;
        return source.line(source.tree.tokenStart(token)) + 1;
    }
};

/// Where the mark Zig puts after the name of a generic function's instance starts
/// (`log__func_644`); null where the name has none.
fn instanceMark(name: []const u8) ?usize {
    return markAt(name, &.{"__func_"});
}

/// Where the mark Zig puts after the name of the declaration or container a container is written
/// in place in starts (`Permissions__enum_0`); null where the name has none.
fn writtenMark(name: []const u8) ?usize {
    return markAt(name, &.{ "__struct_", "__enum_", "__union_", "__opaque_" });
}

/// Where the last of `marks` in `name` starts, with a number after it to the end.
fn markAt(name: []const u8, marks: []const []const u8) ?usize {
    for (marks) |mark| {
        const at = std.mem.findLast(u8, name, mark) orelse continue;
        const digits = name[at + mark.len ..];
        if (at == 0 or digits.len == 0) continue;
        for (digits) |digit| {
            if (!std.ascii.isDigit(digit)) break;
        } else return at;
    }
    return null;
}

test "an incremental build's declarations are where the sources have them, for each project it is asked of" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.incrementalForTests(gpa);
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    const names = c.dwarf.entries.items(.name);
    // Written with `outer` on line 10, `mid` on 20 and `limit` on 30; each has moved since.
    var moved = try Project.init(gpa, &.{.{ .name = "src/m.zig", .bytes =
        \\//! What `incrementalCode` holds, as its source is now.
        \\fn Box(comptime T: type) type {
        \\    return struct { held: T };
        \\}
        \\fn outer() void {}
        \\
        \\fn mid() void {}
        \\const limit = 3;
        \\
    }}, &.{}, .{});
    defer moved.deinit();
    // The same file with no `mid`, which an update took out.
    var without = try Project.init(gpa, &.{.{ .name = "src/m.zig", .bytes = "fn outer() void {}\nconst limit = 3;\n" }}, &.{}, .{});
    defer without.deinit();
    try std.testing.expect(!c.current(moved.identity));
    for (0..2) |_| {
        try follow(&c, &moved);
        try std.testing.expect(c.current(moved.identity) and !c.current(without.identity));
        const m = (try c.fileId("src/m.zig")).?;
        const dep = (try c.fileId("/dep/dep.zig")).?;
        for ([_]u32{ 5, 7, 8 }) |line| try std.testing.expect(c.declared.contains(.{ .file = m, .line = line }) or c.holds(.{ .file = m, .line = line }));
        for ([_]u32{ 10, 20, 30 }) |line| try std.testing.expect(!c.declared.contains(.{ .file = m, .line = line }) and !c.holds(.{ .file = m, .line = line }));
        // A file the project does not hold has the lines it was written with.
        try std.testing.expect(c.functions.contains(.{ .file = dep, .line = 40 }));
        // A call keeps its distance from the function it is in.
        try std.testing.expectEqualStrings("mid", names[c.inlined.get(.{ .file = m, .line = 7, .column = 7 }).?]);
        try std.testing.expectEqualStrings("helper", names[c.inlined.get(.{ .file = m, .line = 10, .column = 9 }).?]);
        try std.testing.expectEqualStrings("helper", names[c.inlined.get(.{ .file = m, .line = 9, .column = 11 }).?]);
        try std.testing.expectEqual(0, c.unsure.count());

        // Asked of other sources, it is read from what was written, not from the last answer.
        try follow(&c, &without);
        const again = (try c.fileId("src/m.zig")).?;
        try std.testing.expect(c.functions.contains(.{ .file = again, .line = 1 }));
        try std.testing.expectEqualStrings("mid", names[c.inlined.get(.{ .file = again, .line = 3, .column = 7 }).?]);
        // What `mid` inlined is at no place: no line of these sources is its.
        var calls = c.inlined.keyIterator();
        while (calls.next()) |site| try std.testing.expect(site.column != 9);
    }
    // Two entries of one declaration: one is of a `mid` taken out and put back.
    const held = for (names, 0..) |name, i| {
        if (std.mem.eql(u8, name, "mid")) break i;
    } else return error.TestUnexpectedResult;
    names[held] = "outer";
    defer names[held] = "mid";
    try follow(&c, &moved);
    const m = (try c.fileId("src/m.zig")).?;
    try std.testing.expectEqual(1, c.unsure.count());
    try std.testing.expect(c.unsure.contains(.{ .file = m, .line = 5 }));
}

test "following a build that runs out of memory leaves it to be followed again and freed once" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.incrementalForTests(gpa);
    defer gpa.free(bytes);
    var project = try Project.init(gpa, &.{.{ .name = "src/m.zig", .bytes = "fn outer() void {}\nfn mid() void {}\nconst limit = 3;\n" }}, &.{}, .{});
    defer project.deinit();
    // Each allocation of `follow`'s failing in turn, until none does.
    var failures: usize = 0;
    while (true) : (failures += 1) {
        var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
        defer c.deinit();
        var failing: std.testing.FailingAllocator = .init(gpa, .{ .fail_index = failures });
        c.gpa = failing.allocator();
        const failed = if (follow(&c, &project)) |_| false else |err| err == error.OutOfMemory;
        c.gpa = gpa;
        if (!failed) break;
        try follow(&c, &project);
        try std.testing.expect(c.holds(.{ .file = (try c.fileId("src/m.zig")).?, .line = 2 }));
    }
    try std.testing.expect(failures > 2);
}

test "a declaration no name leads to moves as those around it did, where the sources have it there; else its name's places are unsure" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.incrementalForTests(gpa);
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    // `mid`, written ten lines after `outer`, is in a function's container here.
    const start = "fn outer() void {}\nconst limit = 3;\nfn holder() void {\n\n\n\n\n\n    const S = struct {\n";
    for ([_]struct { []const u8, u32, bool }{ .{ "\n", 11, true }, .{ "\n\n", 12, false } }) |case| {
        const source = try std.mem.concat(gpa, u8, &.{ start, case[0], "        fn mid() void {}\n    };\n    S.mid();\n}\n" });
        defer gpa.free(source);
        var project = try Project.init(gpa, &.{.{ .name = "src/m.zig", .bytes = source }}, &.{}, .{});
        defer project.deinit();
        try follow(&c, &project);
        const place: Compiled.Place = .{ .file = (try c.fileId("src/m.zig")).?, .line = case[1] };
        try std.testing.expectEqual(case[2], c.holds(place));
        try std.testing.expectEqual(!case[2], c.unsure.contains(place));
    }
}

test "the marks Zig puts after a name are told from a name's own end" {
    try std.testing.expectEqual(3, instanceMark("log__func_644"));
    try std.testing.expectEqual(null, instanceMark("log__func_"));
    try std.testing.expectEqual(null, instanceMark("log__func_6a"));
    try std.testing.expectEqual(null, instanceMark("__func_6"));
    try std.testing.expectEqual(11, writtenMark("Permissions__enum_0"));
    try std.testing.expectEqual(null, writtenMark("Permissions"));
}
