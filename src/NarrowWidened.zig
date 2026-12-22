//! Hygiene: arithmetic done at a narrow width and only then widened, so it overflows before the
//! wide type is reached: `@as(u64, a * b)`, `@as(u64, a << n)`, `const x: u64 = a * b;` where `a`
//! and `b` are names whose declarations write integer types narrower than the destination. Zig
//! computes `a * b` at the operands' peer type: a safe build panics on the overflow, a fast one
//! wraps, and `<<` drops the high bits in every build. Widen an operand first
//! (`@as(u64, a) * b`).
//! Read: `*` and `<<` (the operations whose result outgrows their operands the most); the
//! destination's type and each operand's type as written, `uN` / `iN` only (a `usize` is as wide
//! as the target makes it); an integer literal operand, which takes the other's type. An operand
//! whose type is not written leaves the site unread, as does a product of two operands known as
//! the program compiles (`const a: u32 = 1000;`, a `comptime` parameter or variable), which the
//! compiler computes and checks. A shift it computes drops the high bits all the same, so one is
//! left unread only where both operands are written constants.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const syntax = @import("syntax.zig");
const Written = @import("Written.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        // The destination's written type and the value it is given.
        const destination: Ast.Node.Index, const value: Ast.Node.Index = if (syntax.isBuiltin(tree, node, "@as")) blk: {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, node, &buffer);
            if (args.len != 2) continue;
            break :blk .{ args[0], args[1] };
        } else switch (tag) {
            .simple_var_decl, .local_var_decl, .global_var_decl, .aligned_var_decl => blk: {
                const declared = tree.fullVarDecl(node) orelse continue;
                break :blk .{ declared.ast.type_node.unwrap() orelse continue, declared.ast.init_node.unwrap() orelse continue };
            },
            else => continue,
        };
        const wide = switch (Written.primitive(tree, destination) orelse continue) {
            .sized => |sized| sized.bits,
            else => continue,
        };
        const operation = Written.ungrouped(tree, value);
        switch (tree.nodeTag(operation)) {
            .mul, .shl => {},
            else => continue,
        }
        const lhs, const rhs = tree.nodeData(operation).node_and_node;
        // Operands the program states as it compiles: the compiler computes the result, and
        // refuses an overflow, as it compiles (review 8, M13).
        if (Written.constantInteger(tree, model, lhs) != null and Written.constantInteger(tree, model, rhs) != null) continue;
        if (tree.nodeTag(operation) == .mul) {
            if (Written.comptimeKnown(tree, model, lhs) and Written.comptimeKnown(tree, model, rhs)) continue;
            if (Written.atCompileTime(tree, model, operation)) continue;
        }
        const narrow = if (tree.nodeTag(operation) == .shl)
            narrowWidth(tree, model, lhs, false)
        else
            joined(narrowWidth(tree, model, lhs, true), narrowWidth(tree, model, rhs, true));
        const bits = switch (narrow orelse continue) {
            .bits => |known| known,
            .literal => continue,
        };
        if (bits >= wide) continue;
        try c.at(rule, tree.nodeMainToken(operation), try c.allocator.print("`{s}` is computed at {d} bits and widened to {d} only after: it overflows first; widen an operand before the operation", .{ tree.tokenSlice(tree.nodeMainToken(operation)), bits, wide }));
    }
}

/// What an operand says of the operation's width: its written `uN`/`iN` width; `literal` (it takes
/// the other's) where `literal_ok` and it is an integer literal; null where it says nothing known.
const Width = union(enum) { bits: u16, literal };

fn narrowWidth(tree: *const Ast, model: *const @import("Model.zig"), operand: Ast.Node.Index, literal_ok: bool) ?Width {
    if (literal_ok and Written.literalInteger(tree, operand) != null) return .literal;
    const written = Written.typeOf(tree, model, operand) orelse return null;
    return switch (Written.primitive(tree, written) orelse return null) {
        .sized => |sized| .{ .bits = sized.bits },
        else => null,
    };
}

/// The width two operands make: the wider of two written widths; a written one beside a literal;
/// none where either says nothing, or both are literals (comptime arithmetic, checked as it
/// compiles).
fn joined(a: ?Width, b: ?Width) ?Width {
    const x = a orelse return null;
    const y = b orelse return null;
    return switch (x) {
        .literal => switch (y) {
            .literal => null,
            .bits => y,
        },
        .bits => |m| switch (y) {
            .literal => x,
            .bits => |n| .{ .bits = @max(m, n) },
        },
    };
}

const breadth = @import("breadth_test.zig");

test "breadth: narrow widened: a product and a shift widened after, reported; widened first or as wide, not" {
    try breadth.expectFindings(check, "pub fn f(a: u32, b: u32) u64 { return @as(u64, a * b); }", 1);
    try breadth.expectFindings(check, "pub fn f(a: u32) u64 { return @as(u64, a * 1000); }", 1);
    try breadth.expectFindings(check, "pub fn f(a: u32, n: u5) u64 { return @as(u64, a << n); }", 1);
    try breadth.expectFindings(check, "pub fn f(a: u16, b: u16) u64 { const x: u64 = a * b; return x; }", 1);
    try breadth.expectFindings(check, "pub fn f(a: u32, b: u32) u64 { return @as(u64, a) * b; }", 0);
    try breadth.expectFindings(check, "pub fn f(a: u64, b: u32) u64 { return @as(u64, a * b); }", 0);
    try breadth.expectFindings(check, "pub fn f(a: u32, b: u32) u32 { return @as(u32, a * b); }", 0);
    // A width the target decides, or a type not written, is not read.
    try breadth.expectFindings(check, "pub fn f(a: usize, b: usize) u64 { return @as(u64, a * b); }", 0);
    try breadth.expectFindings(check, "pub fn f(a: anytype, b: u32) u64 { return @as(u64, a * b); }", 0);
    try breadth.expectFindings(check, "pub fn f(a: u32, b: u32) u64 { return @as(u64, a + b); }", 0);
    // Constants: computed, and checked, as the program compiles.
    try breadth.expectFindings(check, "const a: u32 = 1000; const b: u32 = 1000; pub const product: u64 = a * b;", 0);
    try breadth.expectFindings(check, "pub fn f() u64 { const a: u32 = 7; return @as(u64, a * 1000); }", 0);
    try breadth.expectFindings(check, "pub fn f(b: u32) u64 { const a: u32 = 7; return @as(u64, a * b); }", 1);
}

test "breadth: narrow widened: a product the compiler computes, not reported; one with an operand known as the program runs, or a shift, is" {
    try breadth.expectFindings(check, "pub fn G(comptime a: u32, comptime b: u32) type { return struct { pub const n: u64 = a * b; }; }", 0);
    try breadth.expectFindings(check, "pub fn G(comptime a: u32, comptime b: u32) type { return struct { pub fn n() u64 { return @as(u64, a * b); } }; }", 0);
    try breadth.expectFindings(check, "pub fn G(comptime a: u32) type { return struct { pub fn n(b: u32) u64 { return @as(u64, a * b); } }; }", 1);
    try breadth.expectFindings(check, "pub fn f() u64 { comptime var a: u32 = 2; a += 1; return @as(u64, a * a); }", 0);
    try breadth.expectFindings(check, "pub fn f() u64 { var a: u32 = 2; a += 1; return @as(u64, a * a); }", 1);
    try breadth.expectFindings(check, "fn size() u32 { return 3; } const a: u32 = size(); const b: u32 = size(); pub fn f() u64 { return @as(u64, a * b); }", 0);
    try breadth.expectFindings(check, "pub fn f() u64 { return comptime blk: { var a: u32 = 2; a += 1; break :blk @as(u64, a * a); }; }", 0);
    try breadth.expectFindings(check, "extern const a: u32; pub fn f() u64 { return @as(u64, a * a); }", 1);
    try breadth.expectFindings(check, "pub fn G(comptime a: u32, comptime n: u5) type { return struct { pub const x: u64 = a << n; }; }", 1);
}
