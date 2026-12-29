//! What the rules that have a file each read of the syntax: the type a name's declaration writes,
//! the primitive a type's spelling names, whether two expressions are written alike, whether one
//! may read volatile memory, and what the syntax shows Zig computes as it compiles. Nothing here
//! follows a value: a name with no written type, or a spelling that names no primitive, is null,
//! and a rule reading it reports nothing there.
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Typed = @import("Typed.zig");
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const binding = @import("binding.zig");

/// The type expression the declaration a bare name refers to writes: a parameter's type, or a
/// variable's `: T`. Null for any other expression, a name that does not resolve, a declaration
/// of another kind, or one whose type is not written.
pub fn typeOf(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?Ast.Node.Index {
    const named = ungrouped(tree, node);
    if (tree.nodeTag(named) != .identifier) return null;
    const reference = model.reference(named) orelse return null;
    const d = reference.declaration orelse return null;
    const record = model.declarations[@backingInt(d)];
    var buffer: [1]Ast.Node.Index = undefined;
    return switch (record.kind) {
        // A parameter with no type expression (`anytype`) records its prototype instead.
        .parameter => if (tree.fullFnProto(&buffer, record.node) == null) record.node else null,
        .variable => (tree.fullVarDecl(record.node) orelse return null).ast.type_node.unwrap(),
        .function, .capture, .field => null,
    };
}

/// A type expression where it is written, or why it is not known.
pub const TypeAt = union(enum) { at: struct { file: Project.FileId, node: Ast.Node.Index }, unknown: binding.Unknown };

/// The type expression the constant that `node` of `file` names is written with (`Buffer`, of
/// `const Buffer = [16]u8;`): one name's, so a caller that meets another name asks again. Unknown
/// for a type parameter, a `var`, and any expression that is no name.
pub fn typeNamed(c: *Context, file: Project.FileId, node: Ast.Node.Index) Context.Error!TypeAt {
    const tree = &c.project.at(file).file.tree;
    switch (tree.nodeTag(node)) {
        .identifier, .field_access => {},
        else => return .{ .unknown = .untyped },
    }
    const decl = switch (try c.definition(file, node)) {
        .decl => |decl| decl,
        .none => return .{ .unknown = .untyped },
        .unknown => |why| return .{ .unknown = why },
    };
    const source = c.project.at(decl.file);
    const constant = source.file.tree.fullVarDecl(source.model.declarations[@backingInt(decl.index)].node) orelse return .{ .unknown = .untyped };
    if (source.file.tree.tokenTag(constant.ast.mut_token) != .keyword_const) return .{ .unknown = .untyped };
    return .{ .at = .{ .file = decl.file, .node = constant.ast.init_node.unwrap() orelse return .{ .unknown = .untyped } } };
}

/// A primitive type by its spelling. Zig refuses a declaration that shadows a primitive's name,
/// so the spelling is the type. `sized` is an integer of a width the spelling states (`u32`,
/// `i7`); `integer` one whose width depends on the target or the C ABI (`usize`, `c_int`) or is
/// none (`comptime_int`).
pub const Primitive = union(enum) {
    sized: struct { signed: bool, bits: u16 },
    integer: struct { signed: bool },
    float,
    boolean,
};

/// The primitive the type expression `node` names by its spelling, parentheses aside; null for
/// any other type.
pub fn primitive(tree: *const Ast, node: Ast.Node.Index) ?Primitive {
    const named = ungrouped(tree, node);
    if (tree.nodeTag(named) != .identifier) return null;
    const name = tree.tokenSlice(tree.nodeMainToken(named));
    if (name.len >= 2 and (name[0] == 'u' or name[0] == 'i')) sized: {
        for (name[1..]) |c| if (!std.ascii.isDigit(c)) break :sized;
        if (name.len > 2 and name[1] == '0') break :sized;
        // Zig's widest integer is 65535 bits: five digits at most.
        if (name.len > 6) break :sized;
        var bits: u32 = 0;
        for (name[1..]) |c| bits = bits * 10 + (c - '0');
        if (bits > std.math.maxInt(u16)) break :sized;
        return .{ .sized = .{ .signed = name[0] == 'i', .bits = @intCast(bits) } };
    }
    const unsigned = [_][]const u8{ "usize", "c_uint", "c_ulong", "c_ulonglong", "c_ushort" };
    const signed = [_][]const u8{ "isize", "c_int", "c_long", "c_longlong", "c_short", "c_char", "comptime_int" };
    const floats = [_][]const u8{ "f16", "f32", "f64", "f80", "f128", "c_longdouble", "comptime_float" };
    for (unsigned) |each| if (std.mem.eql(u8, name, each)) return .{ .integer = .{ .signed = false } };
    for (signed) |each| if (std.mem.eql(u8, name, each)) return .{ .integer = .{ .signed = true } };
    for (floats) |each| if (std.mem.eql(u8, name, each)) return .float;
    if (std.mem.eql(u8, name, "bool")) return .boolean;
    return null;
}

/// Whether a written type is one no error union can be.
pub fn neverError(tree: *const Ast, node: Ast.Node.Index) bool {
    const at = ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .optional_type, .array_type, .array_type_sentinel => return true,
        .identifier => {
            if (primitive(tree, at) != null) return true;
            const name = tree.tokenSlice(tree.nodeMainToken(at));
            for ([_][]const u8{ "void", "noreturn", "type", "anyopaque" }) |each| if (std.mem.eql(u8, name, each)) return true;
            return false;
        },
        else => return tree.fullPtrType(at) != null,
    }
}

/// Whether two expressions are written with the same tokens, each the same kind and spelling.
pub fn sameTokens(tree: *const Ast, a: Ast.Node.Index, b: Ast.Node.Index) bool {
    const a_first = tree.firstToken(a);
    const a_last = tree.lastToken(a);
    const b_first = tree.firstToken(b);
    const b_last = tree.lastToken(b);
    if (a_last - a_first != b_last - b_first) return false;
    for (0..a_last - a_first + 1) |i| {
        const x: Ast.TokenIndex = @intCast(a_first + i);
        const y: Ast.TokenIndex = @intCast(b_first + i);
        if (tree.tokenTag(x) != tree.tokenTag(y)) return false;
        if (!std.mem.eql(u8, tree.tokenSlice(x), tree.tokenSlice(y))) return false;
    }
    return true;
}

/// Whether an expression may run code when it is evaluated: a parenthesis that opens a call
/// (after a name, a builtin, a closing parenthesis or bracket, `.?`, or a keyword such as `fn`),
/// assembly (`asm volatile (...)`), or a dereference, which may read volatile memory (one a member or an element read makes is
/// `steady`'s to tell). A grouping parenthesis after an operator is none.
/// Two such expressions written alike may still differ, so a rule reads neither.
pub fn mayRun(tree: *const Ast, node: Ast.Node.Index) bool {
    const first = tree.firstToken(node);
    const last = tree.lastToken(node);
    var token = first;
    while (token <= last) : (token += 1) {
        switch (tree.tokenTag(token)) {
            .period_asterisk, .keyword_asm => return true,
            .l_paren => if (token > first) switch (tree.tokenTag(token - 1)) {
                .identifier, .builtin, .r_paren, .r_bracket, .r_brace, .keyword_fn, .question_mark => return true,
                else => {},
            },
            else => {},
        }
    }
    return false;
}

/// Whether `operand`, which runs no code (`mayRun`), gives one value each time it is evaluated:
/// what it reads is not volatile. One the run cannot tell of is a site of `rule` at `token` left
/// undecided.
pub fn steady(c: *Context, rule: Rule, token: Ast.TokenIndex, operand: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const first = tree.firstToken(operand);
    const last = tree.lastToken(operand);
    var undecided: ?binding.Unknown = null;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        // A member and an element are read through what holds them, a pointer among them.
        const holder = switch (tag) {
            .field_access => tree.nodeData(node).node_and_token[0],
            .array_access => tree.nodeData(node).node_and_node[0],
            else => continue,
        };
        if (tree.firstToken(node) < first or tree.lastToken(node) > last) continue;
        switch (try pointsAtVolatile(c, holder)) {
            .yes => return false,
            .no => {},
            .unknown => |why| undecided = why,
        }
    }
    const why = undecided orelse return true;
    try c.undecidedAt(rule, token, why);
    return false;
}

/// Whether `node`, in the checked file, is a pointer to volatile memory, by the type its
/// declaration writes: no compiled type says it. Read in every file, reached or not, as the words
/// are. Unknown for a pointer whose type is not written.
fn pointsAtVolatile(c: *Context, node: Ast.Node.Index) Context.Error!binding.Is {
    if (try writtenAt(c, node)) |written| {
        const tree = &c.project.at(written.file).file.tree;
        const named = ungrouped(tree, written.node);
        if (tree.fullPtrType(named)) |pointer| return if (pointer.volatile_token != null) .yes else .no;
        if (tree.fullArrayType(named) != null) return .no;
        return noPointer(try c.spelled(written.file, named));
    }
    if (try namesBuild(c, node)) return .no;
    return noPointer(try c.spelled(c.file, node));
}

/// No where every build's part of `value` is a type or a value that is no pointer; unknown for
/// one that is a pointer, or may hold one: whether it is to volatile memory is not said.
fn noPointer(value: Typed.Value) binding.Is {
    var unknown: ?binding.Unknown = null;
    for (Typed.valueParts(&value)) |part| switch (part) {
        .container, .instance, .primitive, .array => {},
        .unknown => |why| unknown = why,
        .pointer, .optional, .error_union, .error_set, .function => unknown = .untyped,
        .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
    };
    return if (unknown) |why| .{ .unknown = why } else .no;
}

/// Whether `node` is the compiler's `@import("builtin")`, by the name a file gives it, or a member
/// of it: constants of the build (`builtin.os.tag`), none of them memory.
fn namesBuild(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    const held = c.project.at(c.file);
    const tree = &held.file.tree;
    var at = ungrouped(tree, node);
    while (tree.nodeTag(at) == .field_access) at = ungrouped(tree, tree.nodeData(at).node_and_token[0]);
    return Model.builtinImport(c.allocator, tree, &held.model, at);
}

/// A type as `file` writes it at `node`.
const TypeNode = struct { file: Project.FileId, node: Ast.Node.Index };

/// The type written for `node`, in the checked file: the one a name's or a member's declaration
/// writes, or an element's in the one written for what holds it; null where none is.
fn writtenAt(c: *Context, node: Ast.Node.Index) Context.Error!?TypeNode {
    const tree = &c.project.at(c.file).file.tree;
    const at = ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .identifier => return .{ .file = c.file, .node = typeOf(tree, &c.project.at(c.file).model, at) orelse return null },
        .field_access => {
            const decl = switch (try c.definition(c.file, at)) {
                .decl => |decl| decl,
                .none, .unknown => return null,
            };
            return .{ .file = decl.file, .node = Typed.writtenType(c.project, decl) orelse return null };
        },
        .array_access => {
            const held = (try writtenAt(c, tree.nodeData(at).node_and_node[0])) orelse return null;
            const holding = &c.project.at(held.file).file.tree;
            var named = ungrouped(holding, held.node);
            if (holding.fullPtrType(named)) |pointer| {
                const child = ungrouped(holding, pointer.ast.child_type);
                if (pointer.size != .one) return .{ .file = held.file, .node = child };
                named = child;
            }
            const array = holding.fullArrayType(named) orelse return null;
            return .{ .file = held.file, .node = array.ast.elem_type };
        },
        else => return null,
    }
}

/// `node` with its parentheses taken off.
pub fn ungrouped(tree: *const Ast, node: Ast.Node.Index) Ast.Node.Index {
    var at = node;
    while (tree.nodeTag(at) == .grouped_expression) at = tree.nodeData(at).node_and_token[0];
    return at;
}

/// Whether `written` only traps: `unreachable`, a block that is only that, or a `switch` every
/// prong of which only traps (`catch |e| switch (e) { error.Empty => unreachable }`). Z026 reads
/// an error handler so, P010 an `orelse`'s answer.
pub fn traps(tree: *const Ast, written: Ast.Node.Index, depth: u8) bool {
    if (depth == 8) return false;
    const node = ungrouped(tree, written);
    if (tree.nodeTag(node) == .unreachable_literal) return true;
    var buffer: [2]Ast.Node.Index = undefined;
    if (tree.blockStatements(&buffer, node)) |statements| return statements.len == 1 and traps(tree, statements[0], depth + 1);
    const full = tree.fullSwitch(node) orelse return false;
    if (full.ast.cases.len == 0) return false;
    for (full.ast.cases) |case| if (!traps(tree, tree.fullSwitchCase(case).?.ast.target_expr, depth + 1)) return false;
    return true;
}

/// The value of an integer literal, or of `*`, `+`, `<<` over such literals; null for any other.
pub fn literalInteger(tree: *const Ast, node: Ast.Node.Index) ?u128 {
    const at = ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .number_literal => {
            return switch (std.zig.parseNumberLiteral(tree.tokenSlice(tree.nodeMainToken(at)))) {
                .int => |value| value,
                .big_int, .float, .failure => null,
            };
        },
        .mul, .add, .shl => {
            const lhs, const rhs = tree.nodeData(at).node_and_node;
            const a = literalInteger(tree, lhs) orelse return null;
            const b = literalInteger(tree, rhs) orelse return null;
            return switch (tree.nodeTag(at)) {
                .mul => std.math.mul(u128, a, b) catch null,
                .add => std.math.add(u128, a, b) catch null,
                .shl => if (b < 128) std.math.shlExact(u128, a, @intCast(b)) catch null else null,
                else => unreachable,
            };
        },
        else => return null,
    }
}

/// The value of an integer the program states as it compiles: a literal, a `const` whose value
/// is one (`const n: usize = 10;`), and `*`, `+`, `<<` over them; null for any other, a name
/// of a `var` or a parameter among them.
pub fn constantInteger(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?u128 {
    return constantAt(tree, model, node, 0);
}

fn constantAt(tree: *const Ast, model: *const Model, node: Ast.Node.Index, depth: u8) ?u128 {
    if (depth == 8) return null;
    const at = ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .identifier => {
            const d = (model.reference(at) orelse return null).declaration orelse return null;
            const record = model.declarations[@backingInt(d)];
            if (record.kind != .variable) return null;
            const declared = tree.fullVarDecl(record.node) orelse return null;
            if (tree.tokenTag(declared.ast.mut_token) != .keyword_const) return null;
            return constantAt(tree, model, declared.ast.init_node.unwrap() orelse return null, depth + 1);
        },
        .mul, .add, .shl => {
            const lhs, const rhs = tree.nodeData(at).node_and_node;
            const a = constantAt(tree, model, lhs, depth + 1) orelse return null;
            const b = constantAt(tree, model, rhs, depth + 1) orelse return null;
            return switch (tree.nodeTag(at)) {
                .mul => std.math.mul(u128, a, b) catch null,
                .add => std.math.add(u128, a, b) catch null,
                .shl => if (b < 128) std.math.shlExact(u128, a, @intCast(b)) catch null else null,
                else => unreachable,
            };
        },
        else => return literalInteger(tree, at),
    }
}

/// Whether the syntax shows the value of `node` is known as the program compiles: a literal, a
/// `comptime` parameter or variable, a `const` of a container or of such a value, a `comptime`
/// expression, and `*`, `+`, `-`, `<<` over them. False for any other, known or not.
pub fn comptimeKnown(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    return comptimeKnownAt(tree, model, node, 0);
}

fn comptimeKnownAt(tree: *const Ast, model: *const Model, node: Ast.Node.Index, depth: u8) bool {
    if (depth == 8) return false;
    const at = ungrouped(tree, node);
    if (literalInteger(tree, at) != null) return true;
    switch (tree.nodeTag(at)) {
        .@"comptime" => return true,
        .identifier => {
            const d = (model.reference(at) orelse return false).declaration orelse return false;
            const record = model.declarations[@backingInt(d)];
            switch (record.kind) {
                .parameter => return record.token > 0 and tree.tokenTag(record.token - 1) == .keyword_comptime,
                .variable => {},
                .function, .capture, .field => return false,
            }
            const declared = tree.fullVarDecl(record.node) orelse return false;
            if (declared.comptime_token != null) return true;
            if (tree.tokenTag(declared.ast.mut_token) != .keyword_const) return false;
            // An `extern const` has no value here: the linker gives it.
            const value = declared.ast.init_node.unwrap() orelse return false;
            return atCompileTime(tree, model, record.node) or comptimeKnownAt(tree, model, value, depth + 1);
        },
        .mul, .add, .sub, .shl => {
            const lhs, const rhs = tree.nodeData(at).node_and_node;
            return comptimeKnownAt(tree, model, lhs, depth + 1) and comptimeKnownAt(tree, model, rhs, depth + 1);
        },
        else => return false,
    }
}

/// Whether the code at `node` runs as the program compiles, wherever its function is called:
/// under `comptime`, in a `comptime` variable's value, in a function written to return `type`, or
/// in a container outside its functions and tests.
pub fn atCompileTime(tree: *const Ast, model: *const Model, node: Ast.Node.Index) bool {
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) {
        switch (tree.nodeTag(parent)) {
            .@"comptime" => return true,
            .test_decl => return false,
            .fn_decl => return returnsType(tree, parent),
            else => {},
        }
        if (tree.fullVarDecl(parent)) |declared| if (declared.comptime_token != null) return true;
        var members: [2]Ast.Node.Index = undefined;
        if (tree.fullContainerDecl(&members, parent) != null) return true;
    }
    return true;
}

/// Whether the function `declared` declares is written to return `type`: its body runs only as
/// the program compiles.
pub fn returnsType(tree: *const Ast, declared: Ast.Node.Index) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, declared) orelse return false;
    const result = ungrouped(tree, proto.ast.return_type.unwrap() orelse return false);
    return tree.nodeTag(result) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(result)), "type");
}
