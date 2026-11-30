//! Correctness: a file opened write-only, then stat or read through the same handle in the same
//! function. A read fails on every system, and Windows refuses the stat as well: a handle opened
//! without read access lacks FILE_READ_ATTRIBUTES there, where POSIX's fstat needs none.
//! The handle is opened write-only where std's `Io.Dir.createFile` or `createFileAbsolute` is
//! given a literal options struct whose `read` is false (by default or fixed at compile time), or
//! `Io.Dir.openFile` or `openFileAbsolute` a literal whose `mode` is fixed at compile time as
//! `.write_only`; each callee, field and tag is read by what it resolves to, std's declaration.
//! The handle is held in a `const` local the call initializes, past `try` and `catch`. Through
//! that local, std's `stat` and reads (`readStreaming`, `readPositional`, `readPositionalAll`,
//! `reader`, `readerStreaming`) are reported; `length`, `setLength`, `sync`, `setTimestamps`,
//! `setPermissions` and the writes need no read access and are not. Not read: options that are
//! no literal (a name, a call's result), a `read` or `mode` not fixed at compile time, a callee,
//! field or tag that does not resolve to std's (a plain run's, whose receivers no compilation
//! types), a `var` (the function may assign it another file), and a handle that leaves the local
//! (handed to a call, stored in a field, returned): what is done with it there is not this
//! function's to read. Hygiene: what it does not read is silent, so its silence claims nothing.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;
const Written = @import("Written.zig");
const binding = @import("binding.zig");

/// How a write-only handle came to be, which says how to open it for reading.
const Opened = enum { created, opened };

const openers = [_]struct { []const u8, Opened }{
    .{ "Io.Dir.createFile", .created },
    .{ "Io.Dir.createFileAbsolute", .created },
    .{ "Io.Dir.openFile", .opened },
    .{ "Io.Dir.openFileAbsolute", .opened },
};

/// std's options a write-only open is read from.
const create_read = "Io.Dir.CreateFileOptions.read";
const open_mode = "Io.Dir.OpenFileOptions.mode";
const write_only = "Io.Dir.OpenFileOptions.Mode.write_only";

/// The handle's methods that need read access: `stat` (Windows alone, first), and the reads.
const reads = [_][]const u8{ "Io.File.stat", "Io.File.readStreaming", "Io.File.readPositional", "Io.File.readPositionalAll", "Io.File.reader", "Io.File.readerStreaming" };

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (try c.callsIn(c.file)) |made| {
        const node = made.node;
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, node) orelse continue;
        if (call.ast.params.len == 0) continue;
        // Cheap first: a literal that opens write-only, then whether the callee is std's.
        const opened = (try writeOnly(c, call.ast.params[call.ast.params.len - 1])) orelse continue;
        const kind = for (openers) |opener| {
            if (opened.kind != opener[1]) continue;
            if (try Governed.stdCall(c, node, opener[0]) == .yes) break opener[1];
        } else continue;
        const local = handle(tree, model, node) orelse continue;
        for (model.references) |reference| {
            if (reference.declaration != local) continue;
            const method = (try readThrough(c, model, reference.node)) orelse continue;
            const name = model.declarations[@backingInt(local)].name;
            const how, const fix = switch (kind) {
                .created => .{ "created without `.read = true`", "create it with `.read = true`" },
                .opened => .{ "opened `.mode = .write_only`", "open it `.mode = .read_write`" },
            };
            const message = if (method.stat)
                try c.allocator.print("`{s}.stat` on a file {s}: Windows refuses it, as the handle lacks read-attributes access (FILE_READ_ATTRIBUTES); {s}, or take its size with `length()`", .{ name, how, fix })
            else
                try c.allocator.print("`{s}.{s}` reads a file {s}: the handle has no read access on any system; {s}", .{ name, tree.tokenSlice(method.token), how, fix });
            try c.at(rule, method.token, message);
        }
    }
}

/// The options literal's verdict: write-only (and how), or null where it opens for reading or is
/// not read. Each field is the options type's declaration it names, std's or not.
fn writeOnly(c: *Context, options: Ast.Node.Index) Context.Error!?struct { kind: Opened } {
    const tree = &c.project.at(c.file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const literal_node = Written.ungrouped(tree, options);
    const literal = tree.fullStructInit(&buffer, literal_node) orelse return null;
    if (literal.ast.type_expr != .none) return null;
    var read: ?bool = false;
    // Whether `.mode` is set, and to write-only (null where not fixed at compile time).
    var mode: ?bool = false;
    var has_mode = false;
    for (literal.ast.fields) |field| {
        const decls = switch (try c.literalDeclarations(c.file, literal_node, tree.tokenSlice(tree.firstToken(field) - 2))) {
            .decls => |decls| decls,
            .unknown => return null,
        };
        if (try isAny(c, decls, create_read)) {
            const value = try c.comptimeValue(c.file, field);
            read = if (value != null and value.? == .boolean) value.?.boolean else null;
        } else if (try isAny(c, decls, open_mode)) {
            has_mode = true;
            mode = try modeIsWriteOnly(c, field);
        }
    }
    // `.mode` belongs to openFile's options, `.read` to createFile's: the literal says which.
    if (has_mode) return if (mode == true) .{ .kind = .opened } else null;
    return if (read == false) .{ .kind = .created } else null;
}

/// Whether the `mode` a field sets is std's `write_only`, fixed at compile time; null where it is
/// not fixed or its tag does not resolve.
fn modeIsWriteOnly(c: *Context, value: Ast.Node.Index) Context.Error!?bool {
    const fixed = (try c.comptimeValue(c.file, value)) orelse return null;
    if (fixed != .tag) return null;
    if (fixed.tag.of) |of| {
        const decl = c.member(of, fixed.tag.name) orelse return null;
        return try isAny(c, &[_]binding.Decl{decl}, write_only);
    }
    return switch (try c.literalDeclarations(c.file, value, fixed.tag.name)) {
        .decls => |decls| try isAny(c, decls, write_only),
        .unknown => null,
    };
}

/// Whether any of `decls` is std's declaration at `path`.
fn isAny(c: *Context, decls: []const binding.Decl, path: []const u8) Context.Error!bool {
    for (decls) |decl| if (try Governed.isStd(c, decl, path) == .yes) return true;
    return false;
}

/// The `const` local of a function the call's result initializes, past parentheses, `try` and
/// the left of a `catch`: `const f = try dir.createFile(...)`; null for any other place.
fn handle(tree: *const Ast, model: *const Model, call: Ast.Node.Index) ?Model.Declaration.Id {
    var child = call;
    var parent = model.parentOf(call) orelse return null;
    while (true) {
        switch (tree.nodeTag(parent)) {
            .grouped_expression, .@"try" => {},
            .@"catch" => if (tree.nodeData(parent).node_and_node[0] != child) return null,
            else => break,
        }
        child = parent;
        parent = model.parentOf(parent) orelse return null;
    }
    const declaration = tree.fullVarDecl(parent) orelse return null;
    if (declaration.ast.init_node.unwrap() != child) return null;
    if (tree.tokenTag(declaration.ast.mut_token) != .keyword_const) return null;
    for (model.declarations, 0..) |each, index| {
        if (each.kind != .variable or each.node != parent) continue;
        return switch (model.scopes[@backingInt(each.scope)].kind) {
            .file, .container => null,
            else => @fromBackingInt(@intCast(index)),
        };
    }
    return null;
}

/// The method needing read access a reference of the handle calls (`f.stat(io)`), by what the
/// call resolves to: whether it is `stat`, and the token its name is written at; null for any
/// other use.
fn readThrough(c: *Context, model: *const Model, reference: Ast.Node.Index) Context.Error!?struct { stat: bool, token: Ast.TokenIndex } {
    const tree = &c.project.at(c.file).file.tree;
    const access = model.parentOf(reference) orelse return null;
    if (tree.nodeTag(access) != .field_access) return null;
    const receiver, const name_token = tree.nodeData(access).node_and_token;
    if (receiver != reference) return null;
    const call_node = model.parentOf(access) orelse return null;
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, call_node) orelse return null;
    if (call.ast.fn_expr != access) return null;
    for (reads, 0..) |path, index| {
        if (try Governed.stdCall(c, call_node, path) == .yes) return .{ .stat = index == 0, .token = name_token };
    }
    return null;
}

const breadth = @import("breadth_test.zig");

test "breadth: write-only stat: silent in a plain run, where `dir.createFile`'s receiver is typed by no compilation; .read = true, .read_write, length and non-literal options not" {
    const prelude =
        \\const std = @import("std");
        \\
    ;
    // A plain run: `dir`'s type is the compilation's, so which `createFile` and `openFile` the
    // calls reach is not known, and hygiene says nothing.
    try breadth.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io) !u64 {
        \\    const file = try dir.createFile(io, "out", .{});
        \\    defer file.close(io);
        \\    return (try file.stat(io)).size;
        \\}
    , 0);
    try breadth.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
        \\    const file = dir.openFile(io, "in", .{ .mode = .write_only }) catch |err| return err;
        \\    defer file.close(io);
        \\    _ = try file.stat(io);
        \\    return file.readPositional(io, &.{buffer}, 0);
        \\}
    , 0);
    try breadth.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io) !u64 {
        \\    const file = try dir.createFile(io, "out", .{ .read = true, .truncate = false });
        \\    defer file.close(io);
        \\    const opened = try dir.openFile(io, "in", .{ .mode = .read_write });
        \\    defer opened.close(io);
        \\    _ = try opened.stat(io);
        \\    return (try file.stat(io)).size;
        \\}
    , 0);
    try breadth.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, options: std.Io.Dir.CreateFileOptions) !u64 {
        \\    const file = try dir.createFile(io, "out", .{});
        \\    defer file.close(io);
        \\    try file.setLength(io, 0);
        \\    try file.sync(io);
        \\    const other = try dir.createFile(io, "other", options);
        \\    defer other.close(io);
        \\    _ = try other.stat(io);
        \\    return file.length(io);
        \\}
    , 0);
}
