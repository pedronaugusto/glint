//! What glint reads from the syntax alone, of any file: a builtin's name and arguments, the
//! parentheses around a value, a call's written form, the form each syntax tag stands in, where a
//! `break` goes and the expressions a value may come from. Nothing here binds a name or types one.
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("Model.zig");
const Unknown = @import("binding.zig").Unknown;

/// What closes `token` where a fix writes more after it on its line: a newline after a multiline
/// string's line, which holds everything up to its end; nothing after any other token.
pub fn lineClose(token: std.zig.Token.Tag) []const u8 {
    return if (token == .multiline_string_literal_line) "\n" else "";
}

/// Whether `node` is written as a call: `f(a)` or `@call`. By its form alone.
pub fn written(tree: *const Ast, node: Ast.Node.Index) bool {
    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, node) != null) return true;
    return switch (tree.nodeTag(node)) {
        .builtin_call, .builtin_call_comma => std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "@call"),
        else => false,
    };
}

pub fn builtinArgs(tree: *const Ast, node: Ast.Node.Index, buffer: *[2]Ast.Node.Index) []const Ast.Node.Index {
    return tree.builtinCallParams(buffer, node) orelse &.{};
}
/// `node` through the parentheses around it, which give the value they hold.
pub fn ungrouped(tree: *const Ast, node: Ast.Node.Index) Ast.Node.Index {
    var at = node;
    while (tree.nodeTag(at) == .grouped_expression) at = tree.nodeData(at).node_and_token[0];
    return at;
}
/// The builtin `node` calls (`@field`), by the name Zig gives it, which no declaration can take;
/// null where it calls none.
pub fn builtinName(tree: *const Ast, node: Ast.Node.Index) ?[]const u8 {
    return switch (tree.nodeTag(node)) {
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => tree.tokenSlice(tree.nodeMainToken(node)),
        else => null,
    };
}
/// Whether `node` calls the builtin `name` (`builtinName`).
pub fn isBuiltin(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    return std.mem.eql(u8, builtinName(tree, node) orelse return false, name);
}
/// The values each `break` that leaves `node` gives: a labeled block, a loop or a labeled
/// `switch`, as `breakTarget` reads where a `break` goes (its label's, or with none the
/// loop whose body holds it: one in a loop's condition or `else` leaves an outer one). A `break`
/// with no value gives none.
pub fn breaksOut(gpa: std.mem.Allocator, t: *const Ast, model: *const Model, node: Ast.Node.Index) error{OutOfMemory}![]const Ast.Node.Index {
    // A block or a `switch` with no label: no `break` leaves it (one with none leaves a loop).
    const labeled = switch (t.nodeTag(node)) {
        .block, .block_semicolon, .block_two, .block_two_semicolon, .@"switch", .switch_comma => blk: {
            // The brace or `switch`, after its label where it has one.
            const start = t.nodeMainToken(node);
            break :blk start >= 2 and t.tokenTag(start - 1) == .colon and t.tokenTag(start - 2) == .identifier;
        },
        else => true,
    };
    if (!labeled) return &.{};
    var found: std.ArrayList(Ast.Node.Index) = .empty;
    const first = t.firstToken(node);
    const last = t.lastToken(node);
    for (t.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .@"break") continue;
        const jump: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const at = t.nodeMainToken(jump);
        if (at < first or at > last or breakTarget(t, model, jump) != node) continue;
        try found.append(gpa, t.nodeData(jump).opt_token_and_opt_node[1].unwrap() orelse continue);
    }
    return found.items;
}
/// The pointer casts that keep what a pointer points at: Zig changes only its alignment,
/// qualifiers or address space, as the result type gives them.
pub const pointee_keeping = [_][]const u8{ "@alignCast", "@constCast", "@volatileCast", "@addrSpaceCast" };

/// Whether `node` is a literal that holds no memory and names no type, whatever type its
/// use gives it: an enum, number or character literal, or `{}`.
pub fn inert(tree: *const Ast, node: Ast.Node.Index) bool {
    return switch (tree.nodeTag(node)) {
        .enum_literal, .number_literal, .char_literal => true,
        .block_two => tree.nodeData(node).opt_node_and_opt_node[0] == .none,
        else => false,
    };
}
/// The forms an expression stands in, one for each syntax tag that may hold it: every tag
/// Zig has is named in `formOf`, with no default, so a tag a new Zig adds fails to build
/// until it is placed.
pub const Form = enum {
    /// Statements or members: a file, a test, a block, a container's declarations.
    body,
    deferred,
    variable,
    field_declaration,
    assign,
    compound_assign,
    destructure,
    member,
    unwrap_optional,
    tried,
    @"catch",
    @"orelse",
    comparison,
    operator,
    /// `and`, `or`, `!`: a condition's parts (`conditionOf`).
    logic,
    concatenation,
    address_of,
    slice,
    deref,
    array_access,
    array_literal,
    struct_literal,
    call,
    builtin,
    @"switch",
    prong,
    prong_range,
    @"while",
    @"for",
    for_range,
    @"if",
    @"continue",
    @"break",
    @"return",
    /// Types, each holding a type or what only a type reads (a length, an alignment): `?T`,
    /// an array's, a pointer's, `anyframe->T`, `E!T`, `A || B`, a function's prototype.
    optional_type,
    array_type,
    pointer_type,
    anyframe_type,
    error_union,
    merged_errors,
    prototype,
    grouped,
    @"comptime",
    @"nosuspend",
    /// `suspend` and `resume`: async frames, which glint does not read.
    frame,
    @"asm",
    fn_decl,
    /// A form that holds no expression: a name, a literal.
    leaf,
};
/// The form of a syntax tag, for each tag Zig has.
pub fn formOf(tag: Ast.Node.Tag) Form {
    return switch (tag) {
        .root, .test_decl, .block_two, .block_two_semicolon, .block, .block_semicolon => .body,
        .container_decl, .container_decl_trailing, .container_decl_two, .container_decl_two_trailing, .container_decl_arg, .container_decl_arg_trailing => .body,
        .tagged_union, .tagged_union_trailing, .tagged_union_two, .tagged_union_two_trailing, .tagged_union_enum_tag, .tagged_union_enum_tag_trailing => .body,
        .@"defer", .@"errdefer" => .deferred,
        .global_var_decl, .local_var_decl, .simple_var_decl, .aligned_var_decl => .variable,
        .container_field_init, .container_field_align, .container_field => .field_declaration,
        .assign => .assign,
        .assign_mul, .assign_div, .assign_mod, .assign_add, .assign_sub, .assign_shl, .assign_shl_sat, .assign_shr, .assign_bit_and, .assign_bit_xor, .assign_bit_or, .assign_mul_wrap, .assign_add_wrap, .assign_sub_wrap, .assign_mul_sat, .assign_add_sat, .assign_sub_sat => .compound_assign,
        .assign_destructure => .destructure,
        .field_access => .member,
        .unwrap_optional => .unwrap_optional,
        .@"try" => .tried,
        .@"catch" => .@"catch",
        .@"orelse" => .@"orelse",
        .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal => .comparison,
        .mul, .div, .mod, .mul_wrap, .mul_sat, .add, .sub, .add_wrap, .sub_wrap, .add_sat, .sub_sat, .shl, .shl_sat, .shr, .bit_and, .bit_xor, .bit_or, .negation, .bit_not, .negation_wrap => .operator,
        .bool_and, .bool_or, .bool_not => .logic,
        .array_cat => .concatenation,
        .address_of => .address_of,
        .slice_open, .slice, .slice_sentinel => .slice,
        .deref => .deref,
        .array_access => .array_access,
        .array_init_one, .array_init_one_comma, .array_init_dot_two, .array_init_dot_two_comma, .array_init_dot, .array_init_dot_comma, .array_init, .array_init_comma => .array_literal,
        .struct_init_one, .struct_init_one_comma, .struct_init_dot_two, .struct_init_dot_two_comma, .struct_init_dot, .struct_init_dot_comma, .struct_init, .struct_init_comma => .struct_literal,
        .call_one, .call_one_comma, .call, .call_comma => .call,
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => .builtin,
        .@"switch", .switch_comma => .@"switch",
        .switch_case_one, .switch_case_inline_one, .switch_case, .switch_case_inline => .prong,
        .switch_range => .prong_range,
        .while_simple, .while_cont, .@"while" => .@"while",
        .for_simple, .@"for" => .@"for",
        .for_range => .for_range,
        .if_simple, .@"if" => .@"if",
        .@"continue" => .@"continue",
        .@"break" => .@"break",
        .@"return" => .@"return",
        .optional_type => .optional_type,
        .array_type, .array_type_sentinel => .array_type,
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => .pointer_type,
        .anyframe_type => .anyframe_type,
        .error_union => .error_union,
        .merge_error_sets => .merged_errors,
        .fn_proto_simple, .fn_proto_multi, .fn_proto_one, .fn_proto => .prototype,
        .grouped_expression => .grouped,
        .@"comptime" => .@"comptime",
        .@"nosuspend" => .@"nosuspend",
        .@"suspend", .@"resume" => .frame,
        .asm_simple, .@"asm", .asm_output, .asm_input => .@"asm",
        .fn_decl => .fn_decl,
        .anyframe_literal, .char_literal, .number_literal, .unreachable_literal, .identifier, .enum_literal, .string_literal, .multiline_string_literal, .error_value, .error_set_decl => .leaf,
    };
}
/// What the `break` `jump` leaves: the block, loop or switch its label names, or without
/// one the innermost loop whose body holds it. Null past the function, or a label not found.
pub fn breakTarget(tree: *const Ast, model: *const Model, jump: Ast.Node.Index) ?Ast.Node.Index {
    const label = tree.nodeData(jump).opt_token_and_opt_node[0].unwrap();
    var at = jump;
    while (model.parentOf(at)) |up| : (at = up) {
        const own: ?Ast.TokenIndex, const body: bool = switch (formOf(tree.nodeTag(up))) {
            .fn_decl => return null,
            .body => blk: {
                const brace = tree.nodeMainToken(up);
                if (tree.tokenTag(brace) != .l_brace or brace < 2 or tree.tokenTag(brace - 1) != .colon) continue;
                break :blk .{ brace - 2, false };
            },
            .@"while" => blk: {
                const loop = tree.fullWhile(up).?; // unreachable: the form is a while's
                break :blk .{ loop.label_token, loop.ast.then_expr == at or loop.ast.cont_expr.unwrap() == at };
            },
            .@"for" => blk: {
                const loop = tree.fullFor(up).?; // unreachable: the form is a for's
                break :blk .{ loop.label_token, loop.ast.then_expr == at };
            },
            .@"switch" => .{ tree.fullSwitch(up).?.label_token, false }, // unreachable: the form is a switch's
            else => continue,
        };
        if (label) |wanted| {
            if (own) |token| if (std.mem.eql(u8, tree.tokenSlice(token), tree.tokenSlice(wanted))) return up;
        } else if (body) return up;
    }
    return null;
}
/// The expressions a value comes from: what `node` gives, through parentheses, `try`, `.?`,
/// `@as`, `comptime`, `nosuspend`, both sides of `orelse` and `catch`, an `if`'s and a
/// `switch`'s results, the `break`s a labelled block or `switch` gives, and a loop's `break`s and its
/// `else` (`breaksOut`); each one is an expression of none of those forms (a literal, a
/// name, a call). An exit (`return`, `unreachable`, a `break` or `continue` elsewhere), a
/// block with no label and an `if` with no `else` (each `void`) give none. Unknown where a
/// form is not read here, never part of a list.
pub const Values = union(enum) { leaves: []const Ast.Node.Index, unknown: Unknown };

/// `Values` of `node`, read from the syntax alone.
pub fn valuesOf(gpa: std.mem.Allocator, tree: *const Ast, model: *const Model, node: Ast.Node.Index) error{OutOfMemory}!Values {
    return valuesRead(gpa, tree, model, node);
}

fn valuesRead(gpa: std.mem.Allocator, tree: *const Ast, model: *const Model, node: Ast.Node.Index) error{OutOfMemory}!Values {
    if (givesItself(tree, node)) return .{ .leaves = try gpa.dupe(Ast.Node.Index, &.{node}) };
    const lists = std.heap.smp_allocator;
    var leaves: std.ArrayList(Ast.Node.Index) = .empty;
    defer leaves.deinit(lists);
    var work: std.ArrayList(Ast.Node.Index) = .empty;
    defer work.deinit(lists);
    try work.append(lists, node);
    var steps: usize = 0;
    while (work.pop()) |at| {
        steps += 1;
        if (steps > 4096) return .{ .unknown = .budget };
        if (givesItself(tree, at)) {
            try leaves.append(lists, at);
            continue;
        }
        switch (formOf(tree.nodeTag(at))) {
            .grouped, .unwrap_optional => try work.append(lists, tree.nodeData(at).node_and_token[0]),
            .tried, .@"comptime", .@"nosuspend" => try work.append(lists, tree.nodeData(at).node),
            .@"catch", .@"orelse" => try work.appendSlice(lists, &tree.nodeData(at).node_and_node),
            .@"if" => {
                const branch = tree.fullIf(at).?; // unreachable: the form is an if's
                // One with no `else` gives `void`.
                const otherwise = branch.ast.else_expr.unwrap() orelse continue;
                try work.append(lists, branch.ast.then_expr);
                try work.append(lists, otherwise);
            },
            // A switch gives each prong's result, and a labeled one each `break` out of it.
            .@"switch" => {
                for (tree.fullSwitch(at).?.ast.cases) |case| try work.append(lists, tree.fullSwitchCase(case).?.ast.target_expr); // unreachable: the form is a switch's, its cases are prongs
                try work.appendSlice(lists, try breaksOut(gpa, tree, model, at));
            },
            .builtin => {
                if (!isBuiltin(tree, at, "@as")) {
                    try leaves.append(lists, at);
                    continue;
                }
                var buffer: [2]Ast.Node.Index = undefined;
                const args = builtinArgs(tree, at, &buffer);
                if (args.len != 2) return .{ .unknown = .invalid_front_end };
                try work.append(lists, args[1]);
            },
            .body => {
                // A container's declaration is a type, given whole.
                var container_buffer: [2]Ast.Node.Index = undefined;
                if (tree.fullContainerDecl(&container_buffer, at) != null) {
                    try leaves.append(lists, at);
                    continue;
                }
                // A labelled block gives what each `break` that leaves it gives; one with no
                // label gives `void`.
                try work.appendSlice(lists, try breaksOut(gpa, tree, model, at));
            },
            .@"return", .@"continue", .@"break" => {},
            // `unreachable` gives none.
            .leaf => {},
            // A loop gives what each `break` out of it gives, and its `else`.
            .@"while", .@"for" => {
                try work.appendSlice(lists, try breaksOut(gpa, tree, model, at));
                const otherwise = if (tree.fullFor(at)) |loop| loop.ast.else_expr else tree.fullWhile(at).?.ast.else_expr; // unreachable: the form is a loop's
                if (otherwise.unwrap()) |value| try work.append(lists, value);
            },
            .deferred, .variable, .field_declaration, .assign, .compound_assign, .destructure, .prong, .prong_range, .for_range, .fn_decl, .frame, .@"asm" => return .{ .unknown = .unsupported },
            .member, .comparison, .operator, .logic, .concatenation, .address_of, .slice, .deref, .array_access, .array_literal, .struct_literal, .call, .optional_type, .array_type, .pointer_type, .anyframe_type, .error_union, .merged_errors, .prototype => unreachable, // `givesItself`
        }
    }
    return .{ .leaves = try gpa.dupe(Ast.Node.Index, leaves.items) };
}
/// Whether `node` is of no form that chooses or carries a value: its own one value.
fn givesItself(tree: *const Ast, node: Ast.Node.Index) bool {
    return switch (formOf(tree.nodeTag(node))) {
        .leaf => tree.nodeTag(node) != .unreachable_literal,
        .member, .comparison, .operator, .logic, .concatenation, .address_of, .slice, .deref, .array_access, .array_literal, .struct_literal, .call, .optional_type, .array_type, .pointer_type, .anyframe_type, .error_union, .merged_errors, .prototype => true,
        else => false,
    };
}
/// Whether a store's target is `_`, which takes nothing.
pub fn discard(tree: *const Ast, node: Ast.Node.Index) bool {
    return tree.nodeTag(node) == .identifier and std.zig.isUnderscore(tree.tokenSlice(tree.nodeMainToken(node)));
}

/// The operator an arithmetic or bit operation applies, its own or a compound assignment's.
pub const Operator = enum { add, sub, mul, div, mod, add_wrap, sub_wrap, mul_wrap, add_sat, sub_sat, mul_sat, shl, shl_sat, shr, bit_and, bit_or, bit_xor };

/// An assignment statement as written: `target = value`, or `target op= value` with its operator.
pub const Assignment = struct { target: Ast.Node.Index, value: Ast.Node.Index, operator: ?Operator };

/// The assignment `node` is (`formOf`'s `.assign` and `.compound_assign`); null for any other.
pub fn assignment(tree: *const Ast, node: Ast.Node.Index) ?Assignment {
    const operator: ?Operator = switch (tree.nodeTag(node)) {
        .assign => null,
        .assign_add => .add,
        .assign_sub => .sub,
        .assign_mul => .mul,
        .assign_div => .div,
        .assign_mod => .mod,
        .assign_add_wrap => .add_wrap,
        .assign_sub_wrap => .sub_wrap,
        .assign_mul_wrap => .mul_wrap,
        .assign_add_sat => .add_sat,
        .assign_sub_sat => .sub_sat,
        .assign_mul_sat => .mul_sat,
        .assign_shl => .shl,
        .assign_shl_sat => .shl_sat,
        .assign_shr => .shr,
        .assign_bit_and => .bit_and,
        .assign_bit_or => .bit_or,
        .assign_bit_xor => .bit_xor,
        else => return null,
    };
    const target, const value = tree.nodeData(node).node_and_node;
    return .{ .target = target, .value = value, .operator = operator };
}

/// The value a discard statement drops (`_ = value`); null for any other statement.
pub fn discarded(tree: *const Ast, node: Ast.Node.Index) ?Ast.Node.Index {
    const assigned = assignment(tree, node) orelse return null;
    if (assigned.operator != null or !discard(tree, assigned.target)) return null;
    return assigned.value;
}

/// An arithmetic or bit operation as written, a compound assignment's too: its operator and its
/// left operand (what it moves or what it assigns); `negation` (`-x`) is `sub` with none.
pub const Arithmetic = struct { operator: Operator, left: ?Ast.Node.Index, assigns: bool };

/// The arithmetic `node` is: a binary operator's, a compound assignment's or `-x`; null for any
/// other form.
pub fn arithmetic(tree: *const Ast, node: Ast.Node.Index) ?Arithmetic {
    if (assignment(tree, node)) |assigned| {
        const operator = assigned.operator orelse return null;
        return .{ .operator = operator, .left = assigned.target, .assigns = true };
    }
    const operator: Operator = switch (tree.nodeTag(node)) {
        .negation => return .{ .operator = .sub, .left = null, .assigns = false },
        .add => .add,
        .sub => .sub,
        .mul => .mul,
        .div => .div,
        .mod => .mod,
        .add_wrap => .add_wrap,
        .sub_wrap => .sub_wrap,
        .mul_wrap => .mul_wrap,
        .add_sat => .add_sat,
        .sub_sat => .sub_sat,
        .mul_sat => .mul_sat,
        .shl => .shl,
        .shl_sat => .shl_sat,
        .shr => .shr,
        .bit_and => .bit_and,
        .bit_or => .bit_or,
        .bit_xor => .bit_xor,
        else => return null,
    };
    return .{ .operator = operator, .left = tree.nodeData(node).node_and_node[0], .assigns = false };
}

/// Whether Zig checks an operator for overflow or a zero divisor in a safe build: `+ - * / %`
/// and `-x`, not the wrapping, saturating, shifting or bit ones.
pub fn checked(operator: Operator) bool {
    return switch (operator) {
        .add, .sub, .mul, .div, .mod => true,
        else => false,
    };
}

/// The text a string literal writes, its escapes decoded (`"na\x6de"` is `name`); null for any
/// other form, a multiline literal, or one that does not decode.
pub fn stringText(gpa: std.mem.Allocator, tree: *const Ast, node: Ast.Node.Index) error{OutOfMemory}!?[]u8 {
    if (tree.nodeTag(node) != .string_literal) return null;
    return std.zig.string_literal.parseAlloc(gpa, tree.tokenSlice(tree.nodeMainToken(node))) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
}
