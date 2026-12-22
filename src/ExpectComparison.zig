//! Hygiene: `std.testing.expect(a == b)`, where `expectEqual` says the same and prints
//! both values when it fails; `expect` prints nothing. Read: a call whose every callee is std's
//! `testing.expect` (`Governed.stdCall`, through aliases), its argument written `==`
//! through parentheses, with a side written as a value literal: a number, a character, a string,
//! `null`, `true` or `false`. Such a side makes the other a type `expectEqual` compares as `==`
//! does, but `null`: `expectEqual` compiles the payload's comparison too, and refuses a union with
//! no tag, so beside `null` the other side's payload is read, by the compilation's type of it or
//! the type its declaration writes, and one that may hold such a union is left. An enum literal
//! does not either: `u == .tag` reads a tagged union's tag, where
//! `expectEqual(.tag, u)` would make `.tag` a union and does not compile when its payload is not
//! void; with no literal side either may be such a union. Those, `!=` and other comparisons are
//! left. Its fix (`rewrite`) writes `expectEqual(literal, other)` where exactly one side is a
//! literal. A callee that does not resolve is silent.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Report = @import("Report.zig");
const Rule = @import("Rule.zig").Rule;
const Governed = @import("Governed.zig");
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const syntax = @import("syntax.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (try c.callsIn(c.file)) |call| {
        const written = call.written orelse continue;
        if (written.len != 1) continue;
        const operator = tree.nodeTag(Written.ungrouped(tree, written[0]));
        if (operator != .equal_equal) continue;
        const lhs, const rhs = tree.nodeData(Written.ungrouped(tree, written[0])).node_and_node;
        if (!literal(tree, lhs) and !literal(tree, rhs)) continue;
        if (!try Governed.callsStd(c, rule, call.node, "testing.expect")) continue;
        if (isNull(tree, lhs) and !literal(tree, rhs) and !try nullable(c, rule, tree, call.node, rhs)) continue;
        if (isNull(tree, rhs) and !literal(tree, lhs) and !try nullable(c, rule, tree, call.node, lhs)) continue;
        const message = "std.testing.expect of `a == b`: expectEqual(expected, actual) says the same and prints both values when it fails";
        var edits: std.ArrayList(Report.Edit) = .empty;
        if (try rewrite(c, tree, call.callee_expr, written[0], &edits))
            try c.fixedAt(rule, tree.nodeMainToken(call.node), message, edits.items)
        else
            try c.at(rule, tree.nodeMainToken(call.node), message);
    }
}

/// Whether `node` is `null`, through parentheses.
fn isNull(tree: *const Ast, node: Ast.Node.Index) bool {
    return std.mem.eql(u8, tree.getNodeSource(Written.ungrouped(tree, node)), "null");
}

/// Whether `other`, compared with `null` in the call at `site`, is an optional whose payload
/// `expectEqual` compares: by the compilation's type of it in every build, or, where it gives
/// none, a declaration that writes `?T` of a primitive or a pointer. Where neither says, the
/// call is undecided.
fn nullable(c: *Context, rule: Rule, tree: *const Ast, site: Ast.Node.Index, other: Ast.Node.Index) Context.Error!bool {
    const at = Written.ungrouped(tree, other);
    const value = try c.resolveIn(c.file, at);
    if (value != .unknown) {
        for (Typed.valueParts(&value)) |part| if (part != .optional) return false;
        var read: Read = .empty;
        return comparable(c, value, &read);
    }
    const written = Written.typeOf(tree, &c.project.at(c.file).model, at) orelse {
        try c.undecidedAt(rule, tree.nodeMainToken(site), value.unknown);
        return false;
    };
    const optional = Written.ungrouped(tree, written);
    if (tree.nodeTag(optional) != .optional_type) return false;
    const payload = Written.ungrouped(tree, tree.nodeData(optional).node);
    return Written.primitive(tree, payload) != null or tree.fullPtrType(payload) != null;
}

/// The containers `comparable` has read, each once: what a field's type is in any instance is
/// read with it.
const Read = std.AutoHashMapUnmanaged(struct { Project.FileId, Model.Scope.Id }, void);

/// Whether `expectEqual` compares two values of `value`'s type, whatever they hold: every type held
/// in it by value is known, and none is a union with no tag.
fn comparable(c: *Context, value: Typed.Value, read: *Read) Context.Error!bool {
    for (Typed.valueParts(&value)) |part| switch (part) {
        .primitive, .pointer, .error_set => {},
        .array, .optional, .error_union => |held| if (!try comparable(c, held.*, read)) return false,
        .instance => |container| if (!try fieldsComparable(c, container, read)) return false,
        .unknown, .container, .function, .alternatives => return false,
    };
    return true;
}

/// `comparable` of each field of `container`: a struct's, or the payloads of a union with a tag.
fn fieldsComparable(c: *Context, container: Typed.Container, read: *Read) Context.Error!bool {
    if ((try read.getOrPut(c.allocator, .{ container.file, container.scope })).found_existing) return true;
    const source = c.project.at(container.file);
    const tree = &source.file.tree;
    const node = source.model.scopes[@backingInt(container.scope)].node;
    if (node != .root) {
        var buffer: [2]Ast.Node.Index = undefined;
        const declared = tree.fullContainerDecl(&buffer, node) orelse return false;
        switch (tree.tokenTag(declared.ast.main_token)) {
            .keyword_enum => return true,
            .keyword_struct => {},
            .keyword_union => if (declared.layout_token != null or (declared.ast.enum_token == null and declared.ast.arg == .none)) return false,
            else => return false,
        }
    }
    for (source.model.declarations, 0..) |record, i| {
        if (record.kind != .field or record.scope != container.scope) continue;
        // A union's tag with no type holds nothing.
        const field = source.model.containerField(tree, record.node) orelse return false;
        if (field.ast.type_expr == .none) continue;
        const held = try c.declaration(.{ .file = container.file, .index = @fromBackingInt(@intCast(i)) });
        if (!try comparable(c, held, read)) return false;
    }
    return true;
}

/// The fix: `expect(a == b)` written through a member named `expect` (`std.testing.expect`)
/// becomes `expectEqual(literal, other)` where exactly one side is a literal (it is the expected
/// value, so Z042 has nothing to say of the result). Through an alias, or with no literal side or
/// two, there is no fix.
fn rewrite(c: *Context, tree: *const Ast, callee: Ast.Node.Index, argument: Ast.Node.Index, edits: *std.ArrayList(Report.Edit)) Context.Error!bool {
    if (tree.nodeTag(callee) != .field_access) return false;
    const name = tree.nodeData(callee).node_and_token[1];
    // The member names std's `expect` itself, not an alias of it: the fix renames what is written.
    const named = switch (try c.definition(c.file, callee)) {
        .decl => |decl| decl,
        else => return false,
    };
    if (try Governed.isStd(c, named, "testing.expect") != .yes) return false;
    const lhs, const rhs = tree.nodeData(Written.ungrouped(tree, argument)).node_and_node;
    const left = literal(tree, lhs);
    if (left == literal(tree, rhs)) return false;
    const expected, const actual = if (left) .{ lhs, rhs } else .{ rhs, lhs };
    const span = tree.tokenToSpan(name);
    try edits.append(c.allocator, .{ .start = span.start, .end = span.end, .text = "expectEqual" });
    // The whole argument, the parentheses around the comparison with it.
    const start = tree.tokenStart(tree.firstToken(argument));
    const end = tree.tokenToSpan(tree.lastToken(argument)).end;
    const expected_close = syntax.lineClose(tree.tokenTag(tree.lastToken(expected)));
    const actual_close = syntax.lineClose(tree.tokenTag(tree.lastToken(actual)));
    const text = try c.allocator.print("{s}{s}, {s}{s}", .{ tree.getNodeSource(expected), expected_close, tree.getNodeSource(actual), actual_close });
    try edits.append(c.allocator, .{ .start = start, .end = end, .text = text });
    return true;
}

/// Whether an expression is written as a value literal: what Z042 reads as one but an enum
/// literal, which may stand for a tagged union's tag.
fn literal(tree: *const Ast, node: Ast.Node.Index) bool {
    const at = Written.ungrouped(tree, node);
    return switch (tree.nodeTag(at)) {
        .number_literal, .char_literal, .string_literal, .multiline_string_literal => true,
        .negation => literal(tree, tree.nodeData(at).node),
        .identifier => blk: {
            const spelled = tree.tokenSlice(tree.nodeMainToken(at));
            for ([_][]const u8{ "null", "true", "false" }) |each| {
                if (std.mem.eql(u8, spelled, each)) break :blk true;
            }
            break :blk false;
        },
        else => false,
    };
}

const breadth = @import("breadth_test.zig");

test "breadth: expect comparison: the fix writes expectEqual with the literal first, only with one literal side" {
    try breadth.expectFixes(check, "const std = @import(\"std\"); test { const a: u32 = 1; try std.testing.expect(a == 1); }", 1, &.{ "expectEqual", "1, a" });
    try breadth.expectFixes(check, "const std = @import(\"std\"); test { const a: ?u32 = 1; try std.testing.expect(null == a); }", 1, &.{ "expectEqual", "null, a" });
    // A multiline string's line ends before the other side.
    try breadth.expectFixes(check, "const std = @import(\"std\"); test { const a: [*:0]const u8 = \"x\"; try std.testing.expect(a ==\n    \\\\x\n); }", 1, &.{ "expectEqual", "\\\\x\n, a" });
    try breadth.expectFixes(check, "const std = @import(\"std\"); test { try std.testing.expect(1 == 1); }", 1, &.{});
    try breadth.expectFixes(check, "const std = @import(\"std\"); const expect = std.testing.expect; test { const a: u32 = 1; try expect(a == 1); }", 1, &.{});
}

test "breadth: expect comparison: an equality reported, through an alias too; another argument or callee not" {
    try breadth.expectFindings(check, "const std = @import(\"std\"); test { const a: u32 = 1; try std.testing.expect(a == 1); try std.testing.expect((a == 2)); try std.testing.expect(a != 2); }", 2);
    try breadth.expectFindings(check, "const std = @import(\"std\"); const expect = std.testing.expect; test { const a: u32 = 1; try expect(a == 1); }", 1);
    try breadth.expectFindings(check, "const std = @import(\"std\"); test { const a: u32 = 1; try std.testing.expect(a < 2); try std.testing.expectEqual(1, a); }", 0);
    try breadth.expectFindings(check, "fn expect(ok: bool) !void { _ = ok; } test { const a: u32 = 1; try expect(a == 1); }", 0);
}

test "breadth: expect comparison: an enum literal side, or no literal side, not reported: either may be a tagged union's tag" {
    try breadth.expectFindings(check, "const std = @import(\"std\"); const U = union(enum) { a: u32, b }; test { const u: U = .b; try std.testing.expect(u == .b); }", 0);
    try breadth.expectFindings(check, "const std = @import(\"std\"); const U = union(enum) { a: u32, b }; test { const u: U = .b; const t: std.meta.Tag(U) = .b; try std.testing.expect(u == t); }", 0);
}

test "breadth: expect comparison: beside null, a payload expectEqual may refuse is not reported; a primitive's or a pointer's is" {
    try breadth.expectFindings(check, "const std = @import(\"std\"); const U = union { a: u32, b: f32 }; fn find() ?U { return null; } test { const u: ?U = find(); try std.testing.expect(u == null); try std.testing.expect((null) == u); }", 0);
    try breadth.expectFindings(check, "const std = @import(\"std\"); const U = union { a: u32, b: f32 }; fn find() ?*const U { return null; } fn next() ?u8 { return null; } test { const u: ?*const U = find(); const n: ?u8 = next(); try std.testing.expect(u == null); try std.testing.expect(n == null); }", 2);
    try breadth.expectNotReached(check, "const std = @import(\"std\"); fn next() ?u8 { return null; } test { try std.testing.expect(next() == null); }", 1);
}
