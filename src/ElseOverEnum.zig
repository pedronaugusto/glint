//! Hygiene, a style a project may choose: an `else` in a `switch` over an enum of the checked
//! files, where a tag added later takes that prong and no compiler error says so. The finding
//! names the tags the `else` covers today, which are the prongs to write in its place.
//! It is for a package that wants every case named. Most `else` are meant (`else => false`), and
//! they are reported too: no profile turns it on.
//! The enum is the type of the switched value: one declared in a file this run checks, as the
//! package can write a prong for each tag of its own and learns of a new one by the compiler; one
//! of std or of another package grows by an update. Not reported: an enum with `_`, whose switch
//! needs an `else`; an `else` that takes a capture or is `inline`, which reads the tag itself; one
//! that is a compile error, which says so; test code; and a tagged union's or an error set's
//! switch. A switched value whose type is not known is left undecided.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i)); // safe: a tree's nodes are counted in u32
        const whole = tree.fullSwitch(node) orelse continue;
        const otherwise = covering(tree, whole) orelse continue;
        const token = tree.firstToken(otherwise);
        if (c.inTest(token)) continue;
        if (!namesTags(tree, whole)) continue;
        const operand = try c.resolveIn(c.file, syntax.ungrouped(tree, whole.ast.condition));
        const of = switch (operand) {
            .instance => |of| of,
            .unknown => |why| {
                try c.undecidedAt(rule, token, why);
                continue;
            },
            else => continue,
        };
        const covered = (try uncovered(c, whole, of)) orelse continue;
        if (covered.len == 0) continue;
        try c.at(rule, token, try message(c.allocator, covered));
    }
}

/// The `else` prong of `whole`, where it takes no capture, is not `inline` and is no compile
/// error; null for any other.
fn covering(tree: *const Ast, whole: Ast.full.Switch) ?Ast.Node.Index {
    for (whole.ast.cases) |node| {
        const case = tree.fullSwitchCase(node).?; // unreachable: a switch's cases are prongs
        if (case.ast.values.len != 0) continue;
        if (case.payload_token != null or case.inline_token != null) return null;
        return if (syntax.isBuiltin(tree, syntax.ungrouped(tree, case.ast.target_expr), "@compileError")) null else node;
    }
    return null;
}

/// Whether each prong but the `else` names what may be tags (`.a`, `Kind.a`), one at least: a
/// switch on numbers, ranges, types or errors asks for no type.
fn namesTags(tree: *const Ast, whole: Ast.full.Switch) bool {
    var any = false;
    for (whole.ast.cases) |node| for (tree.fullSwitchCase(node).?.ast.values) |item| { // unreachable: as `covering`
        if (tagNamed(tree, item) == null) return false;
        any = true;
    };
    return any;
}

/// The tag a prong's item names; null for any other expression.
fn tagNamed(tree: *const Ast, item: Ast.Node.Index) ?[]const u8 {
    const at = syntax.ungrouped(tree, item);
    return switch (tree.nodeTag(at)) {
        .enum_literal => tree.tokenSlice(tree.nodeMainToken(at)),
        .field_access => tree.tokenSlice(tree.nodeData(at).node_and_token[1]),
        else => null,
    };
}

/// The tags of the enum `of` that no prong of `whole` names; null where it is no enum a checked
/// file declares, or one with `_`.
fn uncovered(c: *Context, whole: Ast.full.Switch, of: Typed.Container) Context.Error!?[]const []const u8 {
    const source = c.project.at(of.file);
    if (!source.input.selected) return null;
    const theirs = &source.file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const container = theirs.fullContainerDecl(&buffer, source.model.scopes[@backingInt(of.scope)].node) orelse return null;
    if (theirs.tokenTag(container.ast.main_token) != .keyword_enum) return null;
    const tree = &c.project.at(c.file).file.tree;
    var found: std.ArrayList([]const u8) = .empty;
    for (container.ast.members) |member| {
        const field = source.model.containerField(theirs, member) orelse continue;
        const name = theirs.tokenSlice(field.ast.main_token);
        if (std.mem.eql(u8, name, "_")) return null;
        const named = for (whole.ast.cases) |node| {
            const items = tree.fullSwitchCase(node).?.ast.values; // unreachable: as `covering`
            const here = for (items) |item| {
                if (std.mem.eql(u8, tagNamed(tree, item) orelse continue, name)) break true;
            } else false;
            if (here) break true;
        } else false;
        if (!named) try found.append(c.allocator, name);
    }
    return found.items;
}

/// The most tags a message names.
const most = 4;

fn message(a: std.mem.Allocator, covered: []const []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "a tag added to this enum takes the `else` unseen, which covers ");
    for (covered[0..@min(covered.len, most)], 0..) |name, i| try out.print(a, "{s}`{s}`", .{ if (i == 0) "" else ", ", name });
    if (covered.len > most) try out.print(a, " and {d} more", .{covered.len - most});
    try out.appendSlice(a, " today: name them");
    return out.items;
}

const one_rule = @import("one_rule_test.zig");

test "else over an enum: a form that is no such switch asks for no type" {
    inline for ([_][]const u8{
        "pub fn f(k: Kind) u8 { return switch (k) { .a => 1, .b, .c => 2 }; }",
        "pub fn f(n: u8) u8 { return switch (n) { 1 => 1, 2...4 => 2, else => 3 }; }",
        "pub fn f(k: Kind) []const u8 { return switch (k) { .a => \"a\", else => |other| @tagName(other) }; }",
        "pub fn f(k: Kind) []const u8 { return switch (k) { .a => \"a\", inline else => |other| @tagName(other) }; }",
        "pub fn f(comptime k: Kind) u8 { return switch (k) { .a => 1, else => @compileError(\"a alone\") }; }",
        "pub fn f(comptime T: type) u8 { return switch (T) { u8 => 1, else => 2 }; }",
        "test { const k: Kind = .a; _ = switch (k) { .a => 1, else => 2 }; }",
    }) |source| try one_rule.expectNotReached(check, "const Kind = enum { a, b, c };\n" ++ source, 0);
}

test "else over an enum: a switch no compiled code types is counted, not judged" {
    try one_rule.expectNotReached(check, "const Kind = enum { a, b, c }; pub fn f(k: Kind) u8 { return switch (k) { .a => 1, else => 2 }; }", 1);
}

test "else over an enum: the message names the tags covered, four of them at most" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("a tag added to this enum takes the `else` unseen, which covers `a` today: name them", try message(arena.allocator(), &.{"a"}));
    try std.testing.expectEqualStrings("a tag added to this enum takes the `else` unseen, which covers `a`, `b`, `c`, `d` and 1 more today: name them", try message(arena.allocator(), &.{ "a", "b", "c", "d", "e" }));
}
