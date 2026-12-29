//! Correctness: a directory opened without `.iterate = true`, then iterated. std says such a handle
//! cannot be: on Linux and FreeBSD it is an `O_PATH` descriptor, whose first read fails (EBADF,
//! std's `error.Unexpected`), and on Windows it lacks FILE_LIST_DIRECTORY. macOS and the other
//! systems read it, which hides the fault from a test there: a use is reported on the systems that
//! refuse it (`refuses`) and hold code for it, so one compiled for macOS alone is not, nor one in a
//! branch the others' builds leave out (`if (builtin.os.tag == .macos)`).
//! The open is std's `Io.Dir.openDir` or `openDirAbsolute` given a literal options struct whose
//! `iterate` is false (by default or fixed at compile time), or `Io.Dir.createDirPathOpen` one
//! whose `open_options` is (by default or such a literal); each callee and field is read by what it
//! resolves to, std's declaration. The handle is held in a local nothing else writes
//! (LocalHandle.zig). Reported, each at its use of that local: std's `iterate`,
//! `iterateAssumeFirstIteration`, `walk`, `walkSelectively`, `setPermissions` and `setOwner`, which
//! std's documentation asks `.iterate` for; and a call handed the local whose callee is one
//! function, which makes one of those calls through that parameter wherever it returns no error
//! first: in the body's own statements, after no `return`. Not read: options that are no literal, an
//! `iterate` not fixed at compile time, a callee that does not resolve, a walk the callee makes
//! under a condition or hands on, a handle stored in a field or returned, and a use the code
//! expects to fail (`LocalHandle.expected`). Hygiene: what it does
//! not read is silent, so its silence claims nothing.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const LocalHandle = @import("LocalHandle.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const binding = @import("binding.zig");

const openers = [_][]const u8{ "Io.Dir.openDir", "Io.Dir.openDirAbsolute" };
const path_opener = "Io.Dir.createDirPathOpen";

/// std's options an open is read from.
const iterate = "Io.Dir.OpenOptions.iterate";
const open_options = "Io.Dir.CreateDirPathOpenOptions.open_options";

/// The directory's methods std's documentation asks `.iterate` for: those that read its entries,
/// and those that change the directory itself.
const reads = [_][]const u8{ "Io.Dir.iterate", "Io.Dir.iterateAssumeFirstIteration", "Io.Dir.walk", "Io.Dir.walkSelectively" };
const changes = [_][]const u8{ "Io.Dir.setPermissions", "Io.Dir.setOwner" };

/// Those of `reads` and `changes` that `system` refuses through a handle opened without
/// `.iterate`: Linux and FreeBSD open it `O_PATH` and refuse all, Windows leaves out the right to
/// list and refuses the reads; any other opens it as with `.iterate`, and refuses none. Roots that
/// name no system are Linux's.
fn refuses(system: ?std.Target.Os.Tag) []const []const u8 {
    return switch (system orelse .linux) {
        .linux, .freebsd => &(reads ++ changes),
        .windows => &reads,
        else => &.{},
    };
}

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    if (refuses(c.system()).len == 0) return;
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const calls = try c.callsIn(c.file);
    for (calls) |made| {
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, made.node) orelse continue;
        if (call.ast.params.len == 0) continue;
        // Cheap first: a literal, then whether the callee is std's, then what its fields are.
        const options = Written.ungrouped(tree, call.ast.params[call.ast.params.len - 1]);
        if (!isLiteral(tree, options)) continue;
        const nested = try Governed.callsStd(c, rule, made.node, path_opener);
        if (!nested and !for (openers) |opener| {
            if (try Governed.callsStd(c, rule, made.node, opener)) break true;
        } else false) continue;
        if (!try opensUniterable(c, rule, options, nested)) continue;
        const local = LocalHandle.of(tree, model, made.node) orelse continue;
        const name = model.declarations[@backingInt(local)].name;
        const fix = if (nested) "`.open_options = .{ .iterate = true }`" else "`.iterate = true`";
        for (calls) |used| {
            const at, const how = (try usedBy(c, rule, used, local)) orelse continue;
            if (!try c.callCompiled(c.file, used.node)) {
                try c.undecidedAt(rule, at, .not_reached);
                continue;
            }
            if (try LocalHandle.expected(c, rule, used.node, .{ .statement = &.{ "Unexpected", "AccessDenied" } })) continue;
            try c.at(rule, at, try c.allocator.print("`{s}` was opened without {s}, and {s}: its handle cannot be read as a directory on Linux (O_PATH), FreeBSD or Windows, though macOS allows it", .{ name, fix, how }));
        }
    }
}

/// Where the call `used` iterates `local`'s directory, and how the finding says so: through a
/// method of std's, or by the one function it hands the directory to.
fn usedBy(c: *Context, rule: Rule, used: Typed.calls.Call, local: Model.Declaration.Id) Context.Error!?struct { Ast.TokenIndex, []const u8 } {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const args = switch (used.args) {
        .known => |known| known,
        .unknown => return null,
    };
    const index = for (args, 0..) |argument, i| {
        if (names(model, Written.ungrouped(tree, argument), local)) break i;
    } else return null;
    const callee = switch (used.callee) {
        .function => |function| function,
        .choice => return null,
        // Only a method spelled as one of std's that needs it: another function's is its own.
        .any => {
            if (index == 0) for (refuses(c.system())) |path| if (try Governed.callsStd(c, rule, used.node, path)) break;
            return null;
        },
    };
    const token = tree.lastToken(used.callee_expr);
    const spelled = tree.tokenSlice(token);
    if (index == 0 and try needsIterate(c, callee)) return .{ token, try c.allocator.print("`{s}` needs it", .{spelled}) };
    const walked = (try walks(c, callee, index)) orelse return null;
    return .{ token, try c.allocator.print("`{s}` calls `{s}` on it", .{ spelled, walked }) };
}

/// The method of std's `function` calls on its parameter `index` in every run that returns no
/// error first; null where none is certain.
fn walks(c: *Context, function: binding.Decl, index: usize) Context.Error!?[]const u8 {
    const source = c.project.at(function.file);
    const tree = &source.file.tree;
    const model = &source.model;
    // A function is declared at its prototype, whose parent holds the body; an extern one has none.
    const proto = model.declarations[@backingInt(function.index)].node;
    const whole = model.parentOf(proto) orelse return null;
    if (tree.nodeTag(whole) != .fn_decl) return null;
    const body = tree.nodeData(whole).node_and_node[1];
    const parameter = parameterAt(tree, model, proto, index) orelse return null;
    for (try c.callsIn(function.file)) |inner| {
        if (tree.firstToken(inner.node) < tree.firstToken(body) or tree.lastToken(inner.node) > tree.lastToken(body)) continue;
        const holder = switch (inner.receiver) {
            .bound => |holder| Written.ungrouped(tree, holder),
            .none, .unknown => continue,
        };
        if (!names(model, holder, parameter) or !straight(tree, model, inner.node, body)) continue;
        const callee = switch (inner.callee) {
            .function => |found| found,
            .choice, .any => continue,
        };
        if (try needsIterate(c, callee) and try c.callCompiled(function.file, inner.node)) return tree.tokenSlice(tree.lastToken(inner.callee_expr));
    }
    return null;
}

/// Whether `function` is one of std's methods the system judged refuses on a directory opened
/// without `.iterate`.
fn needsIterate(c: *Context, function: binding.Decl) Context.Error!bool {
    for (refuses(c.system())) |path| if (try Governed.isStd(c, function, path) == .yes) return true;
    return false;
}

/// Whether `node` is a name of `declaration`.
fn names(model: *const Model, node: Ast.Node.Index, declaration: Model.Declaration.Id) bool {
    const reference = model.reference(node) orelse return false;
    return reference.declaration == declaration;
}

/// The declaration of the function's parameter `index`; null for one with no name.
fn parameterAt(tree: *const Ast, model: *const Model, function: Ast.Node.Index, index: usize) ?Model.Declaration.Id {
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, function) orelse return null;
    var it = proto.iterate(tree);
    var at: usize = 0;
    while (it.next()) |parameter| : (at += 1) {
        if (at != index) continue;
        const token = parameter.name_token orelse return null;
        for (model.declarations, 0..) |each, i| if (each.token == token) return @fromBackingInt(@intCast(i));
        return null;
    }
    return null;
}

/// Whether `node` is evaluated in every run of `body` that returns no error before it: part of one
/// of the body's own statements, past `try`, a `catch`'s left and a declaration, after no `return`.
fn straight(tree: *const Ast, model: *const Model, node: Ast.Node.Index, body: Ast.Node.Index) bool {
    for (tree.firstToken(body)..tree.firstToken(node)) |token| if (tree.tokenTag(@intCast(token)) == .keyword_return) return false;
    var child = node;
    while (model.parentOf(child)) |parent| : (child = parent) {
        if (parent == body) return true;
        switch (tree.nodeTag(parent)) {
            .grouped_expression, .@"try", .simple_var_decl, .local_var_decl, .field_access, .call_one, .call_one_comma, .call, .call_comma => {},
            .assign => {},
            .@"catch" => if (tree.nodeData(parent).node_and_node[0] != child) return false,
            else => return false,
        }
    }
    return false;
}

fn isLiteral(tree: *const Ast, node: Ast.Node.Index) bool {
    var buffer: [2]Ast.Node.Index = undefined;
    const literal = tree.fullStructInit(&buffer, node) orelse return false;
    return literal.ast.type_expr == .none;
}

/// Whether the options literal opens a directory that cannot be iterated: its `iterate` unset or
/// fixed as false, in its `open_options` for a path's open (`nested`). A field that does not
/// resolve is undecided, and a value not fixed is no.
fn opensUniterable(c: *Context, rule: Rule, options: Ast.Node.Index, nested: bool) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const literal = tree.fullStructInit(&buffer, options) orelse return false;
    if (literal.ast.type_expr != .none) return false;
    for (literal.ast.fields) |field| {
        const decls = switch (try c.literalDeclarations(c.file, options, tree.tokenSlice(tree.firstToken(field) - 2))) {
            .decls => |decls| decls,
            .unknown => |why| {
                try c.undecidedAt(rule, tree.firstToken(field), why);
                return false;
            },
        };
        for (decls) |decl| {
            if (nested) {
                if (try Governed.isStd(c, decl, open_options) == .yes) return opensUniterable(c, rule, Written.ungrouped(tree, field), false);
            } else if (try Governed.isStd(c, decl, iterate) == .yes) {
                switch (try c.comptimeValue(c.file, field)) {
                    .value => |value| return value == .boolean and !value.boolean,
                    .open => return false,
                    .not_reached => {
                        try c.undecidedAt(rule, tree.firstToken(field), .not_reached);
                        return false;
                    },
                }
            }
        }
    }
    return true;
}

test "uniterable directory: Linux and FreeBSD refuse every use, Windows the reads, macOS none, and roots that name no system are Linux's" {
    try std.testing.expectEqual(6, refuses(.linux).len);
    try std.testing.expectEqual(6, refuses(.freebsd).len);
    try std.testing.expectEqual(6, refuses(null).len);
    try std.testing.expectEqualSlices([]const u8, &reads, refuses(.windows));
    for ([_]std.Target.Os.Tag{ .macos, .ios, .netbsd, .openbsd }) |system| try std.testing.expectEqual(0, refuses(system).len);
}
