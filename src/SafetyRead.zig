//! What follows a read of std's deprecated `debug.runtime_safety` (Z011). It is std's own runtime
//! safety, which the root module's mode sets, so in a build of mixed modes it is not the reading
//! module's: `@import("builtin").optimize.runtimeSafety()` is, and nothing a package reads says std's.
//! The rewrite is the same question in two places, and only there is it a fix:
//!
//! - in a `test`, which runs only in the root module, so both are one mode;
//! - where the file's reads gate its own checks and nothing else: each is the condition of an `if`, or
//!   a part of one joined by `and`, read there or through a private constant; what it gates, off,
//!   leaves nothing behind (no `else` but `void` or `{}`, no jump out); and an assertion (std's, one
//!   a package declares in its place, `@panic` or `unreachable`) is among it. A file's reads are
//!   judged together: a field one read shapes is what another reads.
//!
//! Any other read may ask what std does (whether `Allocator.free` fills what it frees), and the
//! finding says so in place of a fix.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Model = @import("Model.zig");
const Replaced = @import("Replaced.zig");
const Report = @import("Report.zig");
const syntax = @import("syntax.zig");

/// The declaration's path from std's root.
pub const path = "debug.runtime_safety";
const name = "runtime_safety";

/// What a read with no fix is told.
pub const message = "std.debug.runtime_safety is std's runtime safety, set by the root module's mode: a check of this module's own reads `@import(\"builtin\").optimize.runtimeSafety()`; nothing replaces a question about what std does";

/// The fix of `node`, a read of std's declaration in the checked file; none where the rewrite may
/// answer another question.
pub fn fix(c: *Context, node: Ast.Node.Index) Context.Error![]const Report.Edit {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    const model = &source.model;
    const own = try c.allocator.print("{s}.optimize.runtimeSafety()", .{try builtinName(c)});
    const edit = struct {
        fn of(a: std.mem.Allocator, t: *const Ast, at: Ast.Node.Index, text: []const u8) error{OutOfMemory}![]const Report.Edit {
            return a.dupe(Report.Edit, &.{.{ .start = t.tokenStart(t.firstToken(at)), .end = t.tokenToSpan(t.lastToken(at)).end, .text = text }});
        }
    }.of;
    const tested = inTest(tree, model, node);
    if (!tested) {
        if (!try gatesOwnChecks(c)) return &.{};
        if (privateConstant(tree, model, node) != null) return edit(c.allocator, tree, node, own);
    }
    const condition = conditionOf(tree, model, node) orelse return &.{};
    return switch (placeOf(tree, model, condition.branch)) {
        // Evaluated as the file is compiled: `comptime` there is refused as redundant.
        .container => edit(c.allocator, tree, node, own),
        // The call is a run-time one unless `comptime` says not, and what the read gated was not
        // analyzed where it was off. `comptime` takes the whole expression after it.
        .function => edit(c.allocator, tree, node, if (condition.evaluated) own else try c.allocator.print("{s}comptime {s}{s}", if (condition.whole) .{ "", own, "" } else .{ "(", own, ")" })),
        .unknown => &.{},
    };
}

/// How the checked file names `@import("builtin")`: by its file-level constant, else written out.
fn builtinName(c: *Context) Context.Error![]const u8 {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    const model = &source.model;
    for (model.declarations) |record| {
        if (record.kind != .variable or record.scope != model.root()) continue;
        const variable = tree.fullVarDecl(record.node) orelse continue;
        const init = variable.ast.init_node.unwrap() orelse continue;
        const named = Model.builtinImport(c.allocator, tree, model, init) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidIdentifier => false,
        };
        if (named) return tree.tokenSlice(record.token);
    }
    return "@import(\"builtin\")";
}

/// Whether the file's reads outside its tests gate its own checks and nothing else. A read is found
/// by its name, so a declaration of another's that shares it is judged too, and can only turn the
/// fix away.
fn gatesOwnChecks(c: *Context) Context.Error!bool {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    const model = &source.model;
    var asserted = false;
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        const token = switch (tag) {
            .identifier => tree.nodeMainToken(node),
            .field_access => tree.nodeData(node).node_and_token[1],
            else => continue,
        };
        if (!std.mem.eql(u8, tree.tokenSlice(token), name) or inTest(tree, model, node)) continue;
        const constant = privateConstant(tree, model, node) orelse {
            if (!try gates(c, node, &asserted)) return false;
            continue;
        };
        const held = model.declarations[@backingInt(constant)].name;
        for (model.references) |reference| {
            if (reference.declaration != constant or inTest(tree, model, reference.node)) continue;
            if (!try gates(c, reference.node, &asserted)) return false;
        }
        // Read as a member (`@This().checked`), which no lexical reference shows.
        for (tree.nodes.items(.tag), 0..) |other, m| {
            if (other != .field_access) continue;
            const member: Ast.Node.Index = @fromBackingInt(@intCast(m));
            if (std.mem.eql(u8, tree.tokenSlice(tree.nodeData(member).node_and_token[1]), held)) return false;
        }
    }
    return asserted;
}

/// Whether the read at `node` gates code that, where it is off, leaves nothing behind; `asserted`
/// is set where that code makes an assertion.
fn gates(c: *Context, node: Ast.Node.Index, asserted: *bool) Context.Error!bool {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    const model = &source.model;
    const condition = conditionOf(tree, model, node) orelse return false;
    if (!condition.joined or placeOf(tree, model, condition.branch) == .unknown) return false;
    const branch = tree.fullIf(condition.branch) orelse return false;
    if (branch.ast.else_expr.unwrap()) |other| if (!nothing(tree, other)) return false;
    const first = tree.firstToken(branch.ast.then_expr);
    const last = tree.lastToken(branch.ast.then_expr);
    for (first..last + 1) |token| switch (tree.tokenTag(@intCast(token))) {
        .keyword_return, .keyword_break, .keyword_continue, .keyword_try, .keyword_suspend, .keyword_resume => return false,
        else => {},
    };
    if (!asserted.*) asserted.* = try asserts(c, first, last);
    return true;
}

/// Whether an assertion is written between `first` and `last`: `@panic`, `unreachable`, or a call
/// of std's `debug.assert` or of a declaration a package names in its place (`Replaced.assertions`).
fn asserts(c: *Context, first: Ast.TokenIndex, last: Ast.TokenIndex) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const replacements = try Replaced.assertions(c);
    for (tree.nodes.items(.tag), tree.nodes.items(.main_token), 0..) |tag, main, n| {
        if (main < first or main > last) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        if (tag == .unreachable_literal or syntax.isBuiltin(tree, node, "@panic")) return true;
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, node) orelse continue;
        const callee = try c.spelled(c.file, call.ast.fn_expr);
        if (callee != .function) continue;
        for (replacements) |decl| if (std.meta.eql(decl, callee.function)) return true;
        if (try Governed.isStd(c, callee.function, "debug.assert") == .yes) return true;
    }
    return false;
}

/// The private file or container constant whose value `node` is, whole.
fn privateConstant(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?Model.Declaration.Id {
    for (model.declarations, 0..) |record, i| {
        if (record.kind != .variable or record.public or record.exported) continue;
        switch (model.scopes[@backingInt(record.scope)].kind) {
            .file, .container => {},
            else => continue,
        }
        const variable = tree.fullVarDecl(record.node) orelse continue;
        if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) continue;
        const init = variable.ast.init_node.unwrap() orelse continue;
        if (init == node) return @fromBackingInt(@intCast(i)); // safe: declarations are counted in u32, as their ids are
    }
    return null;
}

/// The `if` whose condition `node` is a part of.
const Condition = struct {
    branch: Ast.Node.Index,
    /// The condition is `node` alone.
    whole: bool = true,
    /// The condition holds only where `node` does: `and` joins it, never `or` or `!`.
    joined: bool = true,
    /// Written under `comptime` already.
    evaluated: bool = false,
};

fn conditionOf(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?Condition {
    var found: Condition = .{ .branch = node };
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) switch (tree.nodeTag(parent)) {
        .grouped_expression => {},
        .@"comptime" => found.evaluated = true,
        .bool_and => found.whole = false,
        .bool_or, .bool_not => {
            found.whole = false;
            found.joined = false;
        },
        .if_simple, .@"if" => {
            const branch = tree.fullIf(parent).?;
            if (branch.ast.cond_expr != at or branch.payload_token != null) return null;
            found.branch = parent;
            return found;
        },
        else => return null,
    };
    return null;
}

/// Where `branch` is evaluated: in a container's declaration or field, as the file is compiled; in a
/// function's or test's body, at run time; or a place neither shows (a type written in a body, an
/// argument, a body under `comptime`).
fn placeOf(tree: *const Ast, model: *const Model, branch: Ast.Node.Index) enum { container, function, unknown } {
    var buffer: [2]Ast.Node.Index = undefined;
    var runs = true;
    var at = branch;
    while (model.parentOf(at)) |parent| : (at = parent) {
        if (parent == .root or tree.fullContainerDecl(&buffer, parent) != null) return .container;
        switch (tree.nodeTag(parent)) {
            .fn_decl, .test_decl => return if (runs) .function else .unknown,
            .block, .block_semicolon, .block_two, .block_two_semicolon, .@"defer", .@"errdefer", .@"return", .grouped_expression => {},
            .if_simple, .@"if" => if (tree.fullIf(parent).?.ast.cond_expr == at) {
                runs = false;
            },
            .while_simple, .while_cont, .@"while" => if (tree.fullWhile(parent).?.ast.then_expr != at) {
                runs = false;
            },
            .for_simple, .@"for" => if (tree.fullFor(parent).?.ast.then_expr != at) {
                runs = false;
            },
            .assign => if (tree.nodeData(parent).node_and_node[1] != at) {
                runs = false;
            },
            .simple_var_decl => {
                const variable = tree.fullVarDecl(parent).?;
                if (variable.comptime_token != null or variable.ast.init_node.unwrap() != at) runs = false;
            },
            else => {
                const literal = tree.fullStructInit(&buffer, parent);
                if (literal == null or literal.?.ast.type_expr.unwrap() == at) runs = false;
            },
        }
    }
    return .container;
}

fn inTest(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    var at = model.parentOf(node);
    while (at) |parent| : (at = model.parentOf(parent)) if (tree.nodeTag(parent) == .test_decl) return true;
    return false;
}

/// Whether an `else` gives nothing: `void`, or `{}`.
fn nothing(tree: *const Ast, node: Ast.Node.Index) bool {
    if (tree.nodeTag(node) == .identifier) return std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "void");
    const first = tree.firstToken(node);
    return tree.tokenTag(first) == .l_brace and tree.lastToken(node) == first + 1;
}
