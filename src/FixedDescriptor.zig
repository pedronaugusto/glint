//! Correctness: a descriptor duplicated onto a number the source fixes (`dup2(socket, 200)`).
//! `dup2` and `dup3` close what the process holds at the number they are given, and say nothing:
//! the owner of what was there later reads, writes or closes another file. No number above 2 is
//! known free where the program is written, so the process asks for one: `fcntl` with
//! `F.DUPFD_CLOEXEC` takes the lowest free number from the one it is given.
//! The call is std's `c.dup2`, `c.dup3`, `os.linux.dup2`, `os.linux.dup3` or `Io.Threaded.dup2`
//! (`posix.system`'s is one of them in each build), or an `extern` function the program declares
//! by either name; the number is a literal, a `const` written as one, or either inside `@as`.
//! Silent on 0, 1 and 2, the standard streams, whose numbers are what the caller means to replace,
//! and in a function or test that itself calls a `fork` or an `exec`: a child lays its descriptors
//! out by number for the program it becomes; one that does so in a function of its own, which neither
//! forks nor execs, is reported. Not read: a number computed, or given by a caller.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Model = @import("Model.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const syntax = @import("syntax.zig");

const duplicators = [_][]const u8{ "c.dup2", "c.dup3", "os.linux.dup2", "os.linux.dup3", "Io.Threaded.dup2" };

/// The last standard stream's number.
const last_stream = 2;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (try c.callsIn(c.file)) |made| {
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, made.node) orelse continue;
        if (call.ast.params.len < 2) continue;
        // Cheap first: the number, then whose function it is.
        const number = (try fixedNumber(c, call.ast.params[1])) orelse continue;
        if (number.value <= last_stream or !try duplicates(c, rule, made)) continue;
        if (try becomesAnother(c, made.node)) continue;
        const token = tree.lastToken(made.callee_expr);
        if (!number.reached) {
            try c.undecidedAt(rule, token, .not_reached);
            continue;
        }
        try c.at(rule, token, try c.allocator.print("`{s}` onto descriptor {d} closes whatever the process holds there: take the lowest free number from {d} with `fcntl` and `F.DUPFD_CLOEXEC`", .{ tree.tokenSlice(token), number.value, number.value }));
    }
}

/// The number `node` is where the source fixes it. One the file itself writes or names is syntax,
/// read in every file; `reached` is false for one only another file names, asked in code no
/// compiled root holds.
fn fixedNumber(c: *Context, node: Ast.Node.Index) Context.Error!?struct { value: i128, reached: bool } {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    var at = Written.ungrouped(tree, node);
    if (syntax.isBuiltin(tree, at, "@as")) {
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, at, &buffer);
        if (args.len != 2) return null;
        at = args[1];
    }
    if (Written.constantInteger(tree, &source.model, at)) |number| return .{ .value = std.math.cast(i128, number) orelse return null, .reached = true };
    const fixed = try c.comptimeValue(c.file, at);
    const value = switch (fixed) {
        .value => |value| value,
        .open => return null,
        .not_reached => |written| written orelse return null,
    };
    return if (value == .integer) .{ .value = value.integer, .reached = fixed == .value } else null;
}

/// Whether the call is one of `duplicators`, in some build at least, or the program's own
/// `extern` of one.
fn duplicates(c: *Context, rule: Rule, made: Typed.calls.Call) Context.Error!bool {
    for (duplicators) |path| if (try Governed.mayBeStd(c, rule, made.node, path)) return true;
    const function = switch (made.callee) {
        .function => |function| function,
        .choice, .any => return false,
    };
    const symbol = Governed.externSymbol(c.project, function) orelse return false;
    return std.mem.eql(u8, symbol, "dup2") or std.mem.eql(u8, symbol, "dup3");
}

/// Whether the function or test holding `node` forks, or replaces the program, itself.
fn becomesAnother(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    const source = c.project.at(c.file);
    const tree = &source.file.tree;
    var holder = source.model.parentOf(node) orelse return false;
    while (tree.nodeTag(holder) != .fn_decl and tree.nodeTag(holder) != .test_decl) holder = source.model.parentOf(holder) orelse return false;
    for (try c.callsIn(c.file)) |other| {
        if (tree.firstToken(other.node) < tree.firstToken(holder) or tree.lastToken(other.node) > tree.lastToken(holder)) continue;
        const token = tree.lastToken(other.callee_expr);
        if (tree.tokenTag(token) != .identifier) continue;
        const name = try Model.identifier(c.allocator, tree.tokenSlice(token));
        if (std.mem.eql(u8, name, "fork") or std.mem.eql(u8, name, "vfork") or std.mem.startsWith(u8, name, "exec")) return true;
    }
    return false;
}
