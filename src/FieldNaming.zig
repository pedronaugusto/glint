//! Hygiene, opt-in: a container field or an enum tag not named as Zig's style guide names it (the
//! langref's "Names": a callable is camelCase, everything else snake_case). A field whose written
//! type is a function or a pointer to one, written there or behind a constant's name, is camelCase (a
//! one-word name is both); any other field or tag, snake_case. A camelCase field of a type not known
//! is undecided. Not read: a tuple's fields (no names), a field of type `type` (the guide
//! makes it TitleCase, std's own are snake_case), a name written `@"..."`, a non-exhaustive enum's
//! `_`, a field of an `extern` or `packed` container (laid out by a foreign contract, which names
//! it), and error names (the guide states no case for them).
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const binding = @import("binding.zig");
const names = @import("names.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        var members_buffer: [2]Ast.Node.Index = undefined;
        const container = tree.fullContainerDecl(&members_buffer, node) orelse continue;
        if (container.layout_token) |layout| switch (tree.tokenTag(layout)) {
            .keyword_extern, .keyword_packed => continue,
            else => {},
        };
        for (container.ast.members) |member| {
            // An enum's or a union's tag with no type is a name (Model.containerField); a
            // tuple's fields have none: its main token is the field's type.
            const field = c.project.at(c.file).model.containerField(tree, member) orelse continue;
            if (field.ast.tuple_like) continue;
            const token = field.ast.main_token;
            if (tree.tokenTag(token) != .identifier) continue;
            const name = tree.tokenSlice(token);
            if (name[0] == '@' or std.mem.eql(u8, name, "_")) continue;
            const wanted: enum { callable, snake } = if (field.ast.type_expr.unwrap()) |written| kind: {
                // The guide makes a type TitleCase, but std's own type fields are snake_case
                // (`std.builtin.Type.Pointer.child`): a field of type `type` is not read.
                if (isType(tree, written)) continue;
                if (callable(tree, written)) break :kind .callable;
                break :kind .snake;
            } else .snake;
            // A function a field holds is camelCase by the guide; a one-word name is both.
            const ok = switch (wanted) {
                .callable => names.isValidFunctionName(name) or names.isSnakeCase(name),
                .snake => names.isSnakeCase(name),
            };
            if (ok) continue;
            // A name in camelCase whose type is a name may hold a function: `onEvent: Callback`.
            if (wanted == .snake and names.isValidFunctionName(name)) if (field.ast.type_expr.unwrap()) |written| switch (try holdsFunction(c, c.file, written, 0)) {
                .yes => continue,
                .no => {},
                .unknown => |why| {
                    try c.undecidedAt(rule, token, why);
                    continue;
                },
            };
            try c.at(rule, token, try c.allocator.print("field '{s}' should be {s}", .{ name, switch (wanted) {
                .callable => "camelCase: it holds a function",
                .snake => "snake_case",
            } }));
        }
    }
}

/// Whether the type written at `node` of `file` is a function's, a pointer's to one or an optional
/// one's, through the constants that name it.
fn holdsFunction(c: *Context, file: Project.FileId, node: Ast.Node.Index, depth: u8) Context.Error!binding.Is {
    if (depth == 16) return .{ .unknown = .cycle };
    const tree = &c.project.at(file).file.tree;
    const at = Written.ungrouped(tree, node);
    if (callable(tree, at)) return .yes;
    if (tree.fullPtrType(at)) |pointer| return if (pointer.size == .one) holdsFunction(c, file, pointer.ast.child_type, depth + 1) else .no;
    if (tree.nodeTag(at) == .optional_type) return holdsFunction(c, file, tree.nodeData(at).node, depth + 1);
    // Any other type written in place is no function's: `[4]u8`, `E!T`, `struct { ... }`.
    var members: [2]Ast.Node.Index = undefined;
    if (tree.fullArrayType(at) != null or tree.nodeTag(at) == .error_union or tree.fullContainerDecl(&members, at) != null) return .no;
    const named = try c.spelled(file, at);
    var each: Typed.Join = .{};
    for (Typed.valueParts(&named)) |part| each.add(part, switch (part) {
        .primitive, .container => false,
        .instance, .pointer, .array, .optional, .error_union, .error_set, .function, .unknown, .alternatives => null,
    });
    if (each.any() == false) return .no;
    return switch (try Written.typeNamed(c, file, at)) {
        .at => |named_at| holdsFunction(c, named_at.file, named_at.node, depth + 1),
        .unknown => |why| .{ .unknown = why },
    };
}

fn isType(tree: *const Ast, node: Ast.Node.Index) bool {
    return tree.nodeTag(node) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "type");
}

/// Whether a written type is a function type or a pointer (optional or not) to one.
fn callable(tree: *const Ast, node: Ast.Node.Index) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullFnProto(&buffer, node) != null) return true;
    if (tree.fullPtrType(node)) |pointer| return callable(tree, pointer.ast.child_type);
    if (tree.nodeTag(node) == .optional_type) return callable(tree, tree.nodeData(node).node);
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "field naming: a camel field, a snake type field and an upper tag reported; the guide's forms, extern and quoted not" {
    try one_rule.expectFindings(check, "pub const S = struct { someField: u32 };", 1);
    try one_rule.expectFindings(check, "pub const S = struct { some_field: u32, Kind: type, kind: type, drawFrame: *const fn () void, draw_frame: *const fn () void };", 0);
    try one_rule.expectFindings(check, "pub const S = struct { DrawFrame: *const fn () void };", 1);
    try one_rule.expectFindings(check, "const Kind = enum { a }; pub const T = struct { []const u8, Kind };", 0);
    try one_rule.expectFindings(check, "pub const E = enum { ok, Bad, _ };", 1);
    try one_rule.expectFindings(check, "pub const C = extern struct { someField: u32 };", 0);
    try one_rule.expectFindings(check, "pub const S = struct { @\"Quoted\": u32 };", 0);
}

test "field naming: a function behind a name is a function" {
    try one_rule.expectFindings(check, "const Callback = *const fn (u8) void; pub const S = struct { onEvent: Callback, onEnd: ?Callback };", 0);
    try one_rule.expectFindings(check, "const Handler = fn (u8) void; const Callback = *const Handler; pub const S = struct { onEvent: Callback };", 0);
    // What the name holds is not known: a type parameter's.
    try one_rule.expectFindings(check, "pub fn Of(comptime Callback: type) type { return struct { onEvent: Callback }; }", 0);
    try one_rule.expectFindings(check, "const Count = u32; pub const S = struct { eventCount: Count, lastOne: ?Count };", 2);
    try one_rule.expectFindings(check, "const Inner = struct { n: u8 }; pub const S = struct { innerPart: Inner };", 1);
}
