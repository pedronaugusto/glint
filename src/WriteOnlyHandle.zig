//! Correctness: a file opened write-only, then read through the same handle in the same function:
//! the handle has no read access, and the read fails on every system.
//! The handle is opened write-only where std's `Io.Dir.createFile` or `createFileAbsolute` is
//! given a literal options struct whose `read` is false (by default or fixed at compile time), or
//! `Io.Dir.openFile` or `openFileAbsolute` a literal whose `mode` is fixed at compile time as
//! `.write_only`; each callee, field and tag is read by what it resolves to, std's declaration.
//! The handle is held in a local the call initializes and nothing else writes (LocalHandle.zig). Through
//! that local, std's reads (`readStreaming`, `readPositional`, `readPositionalAll`, `reader`,
//! `readerStreaming`) are reported; `length`, `setLength`, `sync`, `setTimestamps`,
//! `setPermissions` and the writes need no read access and are not. Nor is `stat`: Windows alone
//! refuses it, and whether the call reaches Windows or an `Io` of the program's own that answers
//! it (a simulated disk) is not in the types. Not read: options that are
//! no literal (a name, a call's result), a `read` or `mode` not fixed at compile time, a callee,
//! field or tag that does not resolve to std's (a plain run's, whose receivers no compilation
//! types), a `var` written again or whose address is taken, and a handle that leaves the local
//! (handed to a call, stored in a field, returned): what is done with it there is not this
//! function's to read. Nor is a read the code expects to fail (`LocalHandle.expected`): a test that the handle
//! refuses it is right as it stands. Hygiene: what it does not read is silent, so its silence
//! claims nothing.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const LocalHandle = @import("LocalHandle.zig");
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

/// The handle's methods that need read access on every system.
const reads = [_][]const u8{ "Io.File.readStreaming", "Io.File.readPositional", "Io.File.readPositionalAll", "Io.File.reader", "Io.File.readerStreaming" };

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (try c.callsIn(c.file)) |made| {
        const node = made.node;
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, node) orelse continue;
        if (call.ast.params.len == 0) continue;
        // Cheap first: a literal that opens write-only, then whether the callee is std's.
        const opened = switch (try writeOnly(c, call.ast.params[call.ast.params.len - 1])) {
            .no => continue,
            .opened => |opened| opened,
            // Which options these are is the callee's to say: undecided where it may be an opener.
            .unknown => |why| {
                for (openers) |opener| if (try Governed.callsStd(c, rule, node, opener[0])) {
                    try c.undecidedAt(rule, tree.nodeMainToken(node), why);
                    break;
                };
                continue;
            },
        };
        const kind = for (openers) |opener| {
            if (opened != opener[1]) continue;
            if (try Governed.callsStd(c, rule, node, opener[0])) break opener[1];
        } else continue;
        const local = LocalHandle.of(tree, model, node) orelse continue;
        for (model.references) |reference| {
            if (reference.declaration != local) continue;
            const method = (try readThrough(c, rule, model, reference.node)) orelse continue;
            if (try LocalHandle.expected(c, rule, method.call, .{ .function = "NotOpenForReading", .statement = &.{"AccessDenied"} })) continue;
            const name = model.declarations[@backingInt(local)].name;
            const how, const fix = switch (kind) {
                .created => .{ "created without `.read = true`", "create it with `.read = true`" },
                .opened => .{ "opened `.mode = .write_only`", "open it `.mode = .read_write`" },
            };
            const message = try c.allocator.print("`{s}.{s}` reads a file {s}: the handle has no read access on any system; {s}", .{ name, tree.tokenSlice(method.token), how, fix });
            try c.at(rule, method.token, message);
        }
    }
}

/// The options literal's verdict: write-only (and how), no where it opens for reading or is none
/// of these, or unknown where a field does not resolve. Each field is the options type's declaration it names, std's or not.
fn writeOnly(c: *Context, options: Ast.Node.Index) Context.Error!union(enum) { no, opened: Opened, unknown: binding.Unknown } {
    const tree = &c.project.at(c.file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const literal_node = Written.ungrouped(tree, options);
    const literal = tree.fullStructInit(&buffer, literal_node) orelse return .no;
    if (literal.ast.type_expr != .none) return .no;
    var read: ?bool = false;
    // Whether `.mode` is set, and to write-only (null where not fixed at compile time).
    var mode: ?bool = false;
    var has_mode = false;
    for (literal.ast.fields) |field| {
        const decls = switch (try c.literalDeclarations(c.file, literal_node, tree.tokenSlice(tree.firstToken(field) - 2))) {
            .decls => |decls| decls,
            .unknown => |why| return .{ .unknown = why },
        };
        if (try isAny(c, decls, create_read)) {
            read = switch (try c.comptimeValue(c.file, field)) {
                .value => |value| if (value == .boolean) value.boolean else null,
                .open => null,
                .not_reached => return .{ .unknown = .not_reached },
            };
        } else if (try isAny(c, decls, open_mode)) {
            has_mode = true;
            mode = switch (try c.comptimeValue(c.file, field)) {
                .value => |value| if (value == .tag) try Governed.stdTag(c, field, value, write_only, false) else null,
                .open => null,
                .not_reached => return .{ .unknown = .not_reached },
            };
        }
    }
    // `.mode` belongs to openFile's options, `.read` to createFile's: the literal says which.
    if (has_mode) return if (mode == true) .{ .opened = .opened } else .no;
    return if (read == false) .{ .opened = .created } else .no;
}

/// Whether any of `decls` is std's declaration at `path`.
fn isAny(c: *Context, decls: []const binding.Decl, path: []const u8) Context.Error!bool {
    for (decls) |decl| if (try Governed.isStd(c, decl, path) == .yes) return true;
    return false;
}

/// The method needing read access a reference of the handle calls (`f.stat(io)`), by what the
/// call resolves to: the call, and the token its name is written at; null for any other use.
fn readThrough(c: *Context, rule: Rule, model: *const Model, reference: Ast.Node.Index) Context.Error!?struct { token: Ast.TokenIndex, call: Ast.Node.Index } {
    const tree = &c.project.at(c.file).file.tree;
    const access = model.parentOf(reference) orelse return null;
    if (tree.nodeTag(access) != .field_access) return null;
    const receiver, const name_token = tree.nodeData(access).node_and_token;
    if (receiver != reference) return null;
    const call_node = model.parentOf(access) orelse return null;
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, call_node) orelse return null;
    if (call.ast.fn_expr != access) return null;
    for (reads) |path| {
        if (try Governed.callsStd(c, rule, call_node, path)) return .{ .token = name_token, .call = call_node };
    }
    return null;
}

const one_rule = @import("one_rule_test.zig");

test "write-only read: silent in a plain run, where `dir.createFile`'s receiver is typed by no compilation; .read = true, .read_write, length and non-literal options not" {
    const prelude =
        \\const std = @import("std");
        \\
    ;
    // A plain run: `dir`'s type is the compilation's, so which `createFile` and `openFile` the
    // calls reach is not known, and hygiene says nothing.
    try one_rule.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
        \\    const file = try dir.createFile(io, "out", .{});
        \\    defer file.close(io);
        \\    return file.readPositional(io, &.{buffer}, 0);
        \\}
    , 0);
    try one_rule.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
        \\    const file = dir.openFile(io, "in", .{ .mode = .write_only }) catch |err| return err;
        \\    defer file.close(io);
        \\    return file.readPositional(io, &.{buffer}, 0);
        \\}
    , 0);
    try one_rule.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, buffer: []u8) !usize {
        \\    const file = try dir.createFile(io, "out", .{ .read = true, .truncate = false });
        \\    defer file.close(io);
        \\    const opened = try dir.openFile(io, "in", .{ .mode = .read_write });
        \\    defer opened.close(io);
        \\    _ = try opened.readPositional(io, &.{buffer}, 0);
        \\    return file.readPositional(io, &.{buffer}, 0);
        \\}
    , 0);
    try one_rule.expectFindings(check, prelude ++
        \\pub fn f(dir: std.Io.Dir, io: std.Io, options: std.Io.Dir.CreateFileOptions, buffer: []u8) !u64 {
        \\    const file = try dir.createFile(io, "out", .{});
        \\    defer file.close(io);
        \\    try file.setLength(io, 0);
        \\    try file.sync(io);
        \\    const other = try dir.createFile(io, "other", options);
        \\    defer other.close(io);
        \\    _ = try other.readPositional(io, &.{buffer}, 0);
        \\    return file.length(io);
        \\}
    , 0);
}
