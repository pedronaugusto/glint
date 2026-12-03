//! Family policy, reported: a container whose teardown frees each element on its own, read where
//! the teardown is written. An array of owned pointers or slices (`for (list.items) |item|
//! gpa.destroy(item)`, `|name| gpa.free(name)`) is an allocation per element that one pool or an
//! array of values would hold in one, each element a pointer to chase; a map that owns a copy of
//! each key (`while (it.next()) |entry| gpa.free(entry.key_ptr.*)`, or `|key| gpa.free(key.*)`
//! from a `keyIterator`) is a copy per key that an interned table, keyed by id, makes once. Both
//! are layouts aegis has an answer for (`handle.SlotPool`, `handle.RunPool`, `handle.DenseSlotMap`),
//! which is a design decision: the rule reports, it does not gate, and it binds only in a file that can
//! import aegis, which has the answer. Purely syntactic: the loop's
//! own capture freed, or destroyed, by a call in its body.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;

const Element = enum { array, keys };

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    // The rule points at aegis's containers: it binds where the file can import aegis.
    if (c.project.imported(c.file, "aegis") == null) return;
    const tree = &c.project.at(c.file).file.tree;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        if (tree.fullFor(node)) |loop| {
            const capture = captured(tree, loop.payload_token) orelse continue;
            if (freesEach(tree, loop.ast.then_expr, capture, .array)) try c.at(rule, tree.nodeMainToken(node), "each element freed on its own: an array of owned pointers or slices; one pool (aegis handle.SlotPool, handle.RunPool) or an array of values holds them in one allocation");
        } else if (tree.fullWhile(node)) |loop| {
            const capture = captured(tree, loop.payload_token orelse continue) orelse continue;
            const keys = keyIterated(tree, loop.ast.cond_expr);
            if (freesEach(tree, loop.ast.then_expr, capture, if (keys) .array else .keys)) try c.at(rule, tree.nodeMainToken(node), "each key freed on its own: a map that owns a copy of every key; intern the strings once and key the map by id (aegis handle.DenseSlotMap)");
        }
    }
}

/// The capture's name, or null for a pointer capture (`|*item|`), whose element the loop does
/// not hold by value.
fn captured(tree: *const Ast, token: Ast.TokenIndex) ?[]const u8 {
    if (tree.tokenTag(token) != .identifier) return null;
    return tree.tokenSlice(token);
}

/// Whether the loop condition is `X.next()` on an iterator made by `.keyIterator()`, in the
/// condition itself or bound to a local the function made from one.
fn keyIterated(tree: *const Ast, condition: Ast.Node.Index) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, condition) orelse return false;
    if (!fieldNamed(tree, call.ast.fn_expr, "next")) return false;
    const receiver = tree.nodeData(call.ast.fn_expr).node_and_token[0];
    if (madeBy(tree, receiver, "keyIterator")) return true;
    if (tree.nodeTag(receiver) != .identifier) return false;
    const name = tree.tokenSlice(tree.nodeMainToken(receiver));
    // A local of the same name made from a keyIterator before the loop.
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const declaration = tree.fullVarDecl(node) orelse continue;
        if (tree.firstToken(node) > tree.firstToken(condition)) continue;
        if (!std.mem.eql(u8, tree.tokenSlice(declaration.ast.mut_token + 1), name)) continue;
        if (madeBy(tree, declaration.ast.init_node.unwrap() orelse continue, "keyIterator")) return true;
    }
    return false;
}

fn madeBy(tree: *const Ast, node: Ast.Node.Index, method: []const u8) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, node) orelse return false;
    return fieldNamed(tree, call.ast.fn_expr, method);
}

fn fieldNamed(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    if (tree.nodeTag(node) != .field_access) return false;
    return std.mem.eql(u8, tree.tokenSlice(tree.nodeData(node).node_and_token[1]), name);
}

/// Whether a call `X.destroy(e)` or `X.free(e)` in `body` frees the capture: `e` the capture itself
/// for an array (or a key iterator's `capture.*`), `capture.key_ptr.*` for a map's entries.
fn freesEach(tree: *const Ast, body: Ast.Node.Index, capture: []const u8, element: Element) bool {
    const first = tree.firstToken(body);
    const last = tree.lastToken(body);
    var buffer: [1]Ast.Node.Index = undefined;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const call = tree.fullCall(&buffer, node) orelse continue;
        if (tree.firstToken(node) < first or tree.lastToken(node) > last) continue;
        if (!fieldNamed(tree, call.ast.fn_expr, "destroy") and !fieldNamed(tree, call.ast.fn_expr, "free")) continue;
        if (call.ast.params.len != 1) continue;
        const argument = call.ast.params[0];
        switch (element) {
            .array => if (isName(tree, argument, capture) or isDerefOf(tree, argument, capture)) return true,
            .keys => if (isKeyOf(tree, argument, capture)) return true,
        }
    }
    return false;
}

fn isName(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    return tree.nodeTag(node) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), name);
}

fn isDerefOf(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    return tree.nodeTag(node) == .deref and isName(tree, tree.nodeData(node).node, name);
}

fn isKeyOf(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    if (tree.nodeTag(node) != .deref) return false;
    const pointer = tree.nodeData(node).node;
    return fieldNamed(tree, pointer, "key_ptr") and isName(tree, tree.nodeData(pointer).node_and_token[0], name);
}

const breadth = @import("breadth_test.zig");
const Project = @import("Project.zig");

/// The rule's findings in `source`, a file that can import aegis when `with_aegis`.
fn expectFindings(source: []const u8, with_aegis: bool, expected: usize) !void {
    const gpa = std.testing.allocator;
    const mappings: []const Project.Import = if (with_aegis)
        &.{ .{ .from = 0, .target = 1, .spelling = "std" }, .{ .from = 0, .target = 2, .spelling = "aegis" } }
    else
        &.{.{ .from = 0, .target = 1, .spelling = "std" }};
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = breadth.fixture_std, .selected = false },
        .{ .name = "aegis", .bytes = "pub const handle = struct {};\n", .selected = false },
    }, mappings, .{});
    defer project.deinit();
    var found = try breadth.run(gpa, &project, project.sources[0].id, check);
    defer found.deinit(gpa);
    try std.testing.expectEqual(expected, found.messages.items.len);
    try std.testing.expectEqual(@as(usize, 0), found.refused);
}

test "breadth: owned elements: an array of owned pointers or slices and a map owning its keys reported; a pool, values and borrowed keys not" {
    // An array of owned pointers, and of owned slices.
    try expectFindings("const T = struct { a: u8 }; pub fn f(gpa: anytype, list: []*T) void { for (list) |item| gpa.destroy(item); }", true, 1);
    try expectFindings("pub fn f(gpa: anytype, names: anytype) void { for (names.items) |name| { gpa.free(name); } }", true, 1);
    // A map's keys freed through its entries, and through a key iterator.
    try expectFindings("pub fn f(gpa: anytype, map: anytype) void { var it = map.iterator(); while (it.next()) |entry| gpa.free(entry.key_ptr.*); }", true, 1);
    try expectFindings("pub fn f(gpa: anytype, map: anytype) void { var it = map.keyIterator(); while (it.next()) |key| gpa.free(key.*); }", true, 1);
    // Values freed through entries, a pointer capture, another name freed, a loop that frees nothing.
    try expectFindings("pub fn f(gpa: anytype, map: anytype) void { var it = map.iterator(); while (it.next()) |entry| gpa.free(entry.value_ptr.*); }", true, 0);
    try expectFindings("pub fn f(gpa: anytype, list: anytype) void { for (list.items) |*item| gpa.destroy(item); }", true, 0);
    try expectFindings("pub fn f(gpa: anytype, list: anytype, other: anytype) void { for (list.items) |item| { _ = item; gpa.free(other); } }", true, 0);
    try expectFindings("pub fn f(list: anytype) u32 { var n: u32 = 0; for (list.items) |item| n += item; return n; }", true, 0);
}

test "breadth: owned elements: a file that cannot import aegis gets no finding" {
    try expectFindings("const T = struct { a: u8 }; pub fn f(gpa: anytype, list: []*T) void { for (list) |item| gpa.destroy(item); }", false, 0);
    try expectFindings("pub fn f(gpa: anytype, map: anytype) void { var it = map.iterator(); while (it.next()) |entry| gpa.free(entry.key_ptr.*); }", false, 0);
}
