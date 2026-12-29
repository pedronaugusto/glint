//! The run's types: what the compiler gave the program (`compiled/Answers.zig`, read from the
//! DWARF of its compiled roots) at what the source binds by spelling (`binding.zig`). Glint infers
//! no type. A name is bound by the AST; a local's, a parameter's, a field's, a global's or a
//! result's type is the compilation's; anything else is unknown and why: `untyped` where the
//! compilation gives no type for the site (an expression's own type, a value fixed at compile
//! time), `not_reached` where no compiled root holds it or none is given. A ban counts an unknown,
//! hygiene says nothing of it. The run owns one, for every file it checks.
const std = @import("std");
const Ast = std.zig.Ast;
const Project = @import("Project.zig");
const Model = @import("Model.zig");
const Compiled = @import("Compiled.zig");
const answers = @import("compiled/Answers.zig");
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");
const Decl = binding.Decl;
const Unknown = binding.Unknown;
const Named = binding.Named;
const Is = binding.Is;
const Typed = @This();

project: *const Project,
/// The run's allocator: what it answers, and what a `memo` holds, lives until the run ends.
gpa: std.mem.Allocator,
/// The program's compiled roots; none: no type is the compiler's, and each is not reached.
compiled: []const *const Compiled = &.{},
memos: std.AutoHashMapUnmanaged(u64, *anyopaque) = .empty,
/// The `const`s whose value is being followed (`declarationAt`): one reached again while its
/// own value is read is a cycle, answered unknown, as every query that restarts at depth 0 (a
/// literal's place, a call's callee) would otherwise follow it again without end.
following: std.AutoHashMapUnmanaged(Decl, void) = .empty,
/// The handle a rule's context holds (`RuleContext.hold`).
door: Door = .{},
/// Where a declaration's type comes from (`Types`). A rule's run is always `compiled`.
types: Types = .compiled,
/// How many declarations took their written type (`Types.compiled_or_written`): what a query
/// answered from one says so (`definitionSourced`).
written_reads: usize = 0,

pub const Error = binding.Error;
/// Where a declaration's type comes from. `compiled`: the compilation alone, as every rule reads
/// it (`RuleContext.hold` refuses any other run), so no finding rests on a type the compiler did
/// not establish. `compiled_or_written`: the compilation's first; a parameter, a field or a
/// variable the compilation gives no type (code no compiled root holds yet: an unsaved edit, a
/// file never compiled) takes the container type its source writes, as an editor's reader
/// wants. A generic or `anytype` parameter writes none, and stays unknown. Only this reader reads
/// a file AstGen refuses (`File.Status.invalid_lowering`: text being written, with an unused
/// local or a parameter not yet used), from its tree, by binding and written types alone: no
/// compilation was built from that text (`rootsOf`).
pub const Types = enum { compiled, compiled_or_written };
/// The handle a rule's context holds: the run is reached from it only by the context, which gets
/// it back from the field (`@fieldParentPtr`); it carries nothing a rule can read.
pub const Door = struct { mark: u8 = 0 };

/// A container: a file's own structure or one the source writes. `made`: a type function's
/// instance, the compilation's entry for it, whose fields' and methods' types carry the
/// arguments it was made with. Identity is `file` and `scope`.
pub const Container = struct {
    file: Project.FileId,
    scope: Model.Scope.Id,
    made: ?answers.Instance = null,
};
pub const Size = std.lang.Type.Pointer.Size;
/// A pointer to a value of `child`'s type, of the size its type gives.
pub const Pointer = struct { child: *const Value, size: Size };

/// What an expression is: a type (`container`, or a `primitive` named), a value of one (an
/// `instance` of a container, a `primitive`'s, a `pointer`, an `array`, an `optional` or an
/// `error_union`), a function, one of several the compiled instances give (`alternatives`,
/// never nested, never holding an unknown), or unknown.
pub const Value = union(enum) {
    unknown: Unknown,
    primitive: []const u8,
    container: Container,
    instance: Container,
    function: Decl,
    pointer: Pointer,
    /// An array of the element: `[N]T`.
    array: *const Value,
    /// An optional of its payload: `?T`.
    optional: *const Value,
    /// An error union, by its payload: `E!T` (its error set is not read).
    error_union: *const Value,
    /// An error of an error set, by the set's compiled name (`Answers.Type.error_set`).
    error_set: []const u8,
    alternatives: []const Value,

    pub fn known(self: Value) bool {
        return self != .unknown;
    }
};

pub fn deinit(self: *Typed) void {
    self.memos.deinit(self.gpa);
    self.following.deinit(self.gpa);
    self.* = undefined;
}

/// The run's one `T`, made empty the first time it is asked: what a rule keeps across files.
pub fn memo(self: *Typed, comptime T: type) Error!*T {
    const key = comptime std.hash.Wyhash.hash(0, @typeName(T));
    const entry = try self.memos.getOrPut(self.gpa, key);
    if (!entry.found_existing) {
        const made = try self.gpa.create(T);
        made.* = .{};
        entry.value_ptr.* = made;
    }
    return @ptrCast(@alignCast(entry.value_ptr.*));
}

/// What the compilation leaves unanswered at a site it should type: `not_reached` without
/// roots, `untyped` with them.
fn missing(self: *const Typed) Value {
    return .{ .unknown = if (self.compiled.len == 0) .not_reached else .untyped };
}

/// What a member read is that Zig refuses on the one type its holder has (`refuses`): in code the
/// roots leave out, since they compiled: another system's prong, a branch a condition fixed at
/// compile time does not take. Without roots nothing says the sources compile, and the read is
/// one glint does not resolve.
fn refusal(self: *const Typed) Unknown {
    return if (self.compiled.len == 0) .unresolved else .not_reached;
}

fn boxed(self: *Typed, value: Value) Error!*const Value {
    const held = try self.gpa.create(Value);
    held.* = value;
    return held;
}

/// One of `parts`: the one where all are the same, unknown where one is, a choice otherwise.
fn choose(self: *Typed, parts: []const Value) Error!Value {
    var found: std.ArrayList(Value) = .empty;
    for (parts) |part| {
        for (valueParts(&part)) |one| {
            if (one == .unknown) return one;
            for (found.items) |seen| {
                if (same(seen, one)) break;
            } else try found.append(self.gpa, one);
        }
    }
    return switch (found.items.len) {
        0 => self.missing(),
        1 => found.items[0],
        else => .{ .alternatives = found.items },
    };
}

/// Whether two values are one: the same container, primitive, function, or pointer to one.
pub fn same(a: Value, b: Value) bool {
    return switch (a) {
        .unknown => false,
        .primitive => |name| b == .primitive and std.mem.eql(u8, name, b.primitive),
        .container => |c| b == .container and c.file == b.container.file and c.scope == b.container.scope and sameMade(c, b.container),
        .instance => |c| b == .instance and c.file == b.instance.file and c.scope == b.instance.scope and sameMade(c, b.instance),
        .function => |d| b == .function and std.meta.eql(d, b.function),
        .pointer => |p| b == .pointer and p.size == b.pointer.size and same(p.child.*, b.pointer.child.*),
        .array => |inner| b == .array and same(inner.*, b.array.*),
        .optional => |inner| b == .optional and same(inner.*, b.optional.*),
        .error_union => |inner| b == .error_union and same(inner.*, b.error_union.*),
        .error_set => |name| b == .error_set and std.mem.eql(u8, name, b.error_set),
        .alternatives => false,
    };
}

fn sameMade(a: Container, b: Container) bool {
    const x = a.made orelse return b.made == null;
    const y = b.made orelse return false;
    return x.compiled == y.compiled and x.entry == y.entry;
}

/// The value of a type the compilation gives: a value of it.
fn valueOf(self: *Typed, t: answers.Type) Error!Value {
    return switch (t) {
        .primitive => |name| .{ .primitive = name },
        .pointer => |p| .{ .pointer = .{ .child = try self.boxed(try self.valueOf(p.child.*)), .size = p.size } },
        .array => |inner| .{ .array = try self.boxed(try self.valueOf(inner.*)) },
        .optional => |inner| .{ .optional = try self.boxed(try self.valueOf(inner.*)) },
        .error_union => |inner| .{ .error_union = try self.boxed(try self.valueOf(inner.*)) },
        .error_set => |name| .{ .error_set = name },
        .container => |c| .{ .instance = .{ .file = c.file, .scope = c.scope } },
        .instance => |i| .{ .instance = .{ .file = i.file, .scope = i.scope, .made = i } },
    };
}

fn comptimeNumber(name: []const u8) bool {
    return std.mem.eql(u8, name, "comptime_int");
}

/// An element of `holder`: an array's, a many-item pointer's or slice's, or the one of an
/// array a single pointer points at.
fn elementOf(self: *Typed, holder: Value) Error!Value {
    return switch (holder) {
        .array => |inner| inner.*,
        .pointer => |p| if (p.size != .one) p.child.* else self.arrayElement(p.child.*),
        .unknown => holder,
        .alternatives => |parts| self.eachOf(parts, elementOf),
        else => .{ .unknown = .untyped },
    };
}

/// The element of the array a single pointer points at.
fn arrayElement(self: *Typed, child: Value) Error!Value {
    return switch (child) {
        .array => |inner| inner.*,
        .unknown => child,
        .alternatives => |parts| self.eachOf(parts, arrayElement),
        else => .{ .unknown = .untyped },
    };
}

/// `read` of each part of a choice, chosen as one: a choice of what each build's part gives.
fn eachOf(self: *Typed, parts: []const Value, comptime read: fn (*Typed, Value) Error!Value) Error!Value {
    var found: std.ArrayList(Value) = .empty;
    for (parts) |part| try found.append(self.gpa, try read(self, part));
    return self.choose(found.items);
}

/// What a pointer points at, dereferenced (`p.*`): a single or C pointer's child.
fn derefOf(self: *Typed, operand: Value) Error!Value {
    return switch (operand) {
        .pointer => |p| if (p.size == .one or p.size == .c) p.child.* else .{ .unknown = .untyped },
        .unknown => operand,
        .alternatives => |parts| self.eachOf(parts, derefOf),
        else => .{ .unknown = .untyped },
    };
}

/// The payload an `if`'s or `while`'s capture takes: an optional's or an error union's.
fn capturedPayload(self: *Typed, operand: Value) Error!Value {
    return switch (operand) {
        .optional, .error_union => |inner| inner.*,
        .unknown => operand,
        .alternatives => |parts| self.eachOf(parts, capturedPayload),
        else => .{ .unknown = .untyped },
    };
}

/// The peer type of `moved + other` (`moved - other`), each one part: a pointer moved by a
/// number is a pointer of its type; two numbers are one where the language fixes it: one
/// integer type twice, or one with a comptime number.
fn sumOf(moved: Value, other: Value) Value {
    return switch (moved) {
        .pointer => |p| if (p.size == .many or p.size == .c) moved else .{ .unknown = .untyped },
        .unknown => moved,
        .primitive => |l| {
            if (other != .primitive) return if (other == .unknown) other else .{ .unknown = .untyped };
            const r = other.primitive;
            if (std.mem.eql(u8, l, r)) return moved;
            if (comptimeNumber(r) and integerType(moved, 64) == .int) return moved;
            if (comptimeNumber(l) and integerType(other, 64) == .int) return other;
            return .{ .unknown = .untyped };
        },
        .alternatives => unreachable, // unreachable: a sum reads each part (valueParts)
        else => .{ .unknown = .untyped },
    };
}

/// `x[a..b]`: a slice of `x`'s elements, or a pointer to an array of them where Zig knows its
/// length at compile time (both bounds fixed then, or no end on an array).
fn sliceOf(self: *Typed, file: Project.FileId, at: Ast.Node.Index, depth: usize) Error!Value {
    const tree = &self.project.at(file).file.tree;
    const full = tree.fullSlice(at).?; // unreachable: the caller's tag is a slice's
    const holder = try self.resolveAt(file, full.ast.sliced, depth);
    const fixed_start = (try self.comptimeValueAt(file, full.ast.start, depth)) != null;
    const fixed_end: ?bool = if (full.ast.end.unwrap()) |end| (try self.comptimeValueAt(file, end, depth)) != null else null;
    var found: std.ArrayList(Value) = .empty;
    // Each build's holder sliced: a choice of what each gives.
    for (valueParts(&holder)) |part| {
        const element = try self.elementOf(part);
        if (element == .unknown) return element;
        const sized = part == .array or (part == .pointer and part.pointer.size == .one);
        const child = try self.boxed(element);
        try found.append(self.gpa, if (fixed_start and (fixed_end orelse sized))
            .{ .pointer = .{ .child = try self.boxed(.{ .array = child }), .size = .one } }
        else
            .{ .pointer = .{ .child = child, .size = .slice } });
    }
    return self.choose(found.items);
}

/// The payload of `wrapped`, an optional or an error union as `kind` says.
fn payloadOf(wrapped: Value, comptime kind: std.meta.Tag(Value)) Value {
    if (wrapped == .unknown) return wrapped;
    if (wrapped == kind) return @field(wrapped, @tagName(kind)).*;
    return .{ .unknown = .untyped };
}

/// Whether a node of `file` is in code a compiled root holds, or there are none.
pub fn reached(self: *const Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const roots = self.rootsOf(file);
    if (roots.len == 0) return true;
    const tree = &self.project.at(file).file.tree;
    const reach = try answers.site(self.gpa, self.project, roots, file, tree.firstToken(node)) orelse return true;
    return reach != .not_reached;
}

/// Whether a compiled root holds code for the call at `node` of `file` itself, not its function
/// alone (`answers.call`); false in a run without roots.
pub fn callCompiled(self: *const Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const tree = &self.project.at(file).file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const full = tree.fullCall(&buffer, node) orelse return false;
    return try answers.call(self.project, self.rootsOf(file), file, full.ast.lparen) == .held;
}

/// What `node` of `file` is (`Value`).
pub fn resolve(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Value {
    return self.resolveAt(file, node, 0);
}

/// Whether this reader reads `file`: one that lowers, or under `compiled_or_written` one AstGen
/// refuses, read from its tree (`Types`). A rule's reader (`compiled`) reads only what lowers.
fn reads(self: *const Typed, file: Project.FileId) bool {
    return switch (self.project.at(file).file.status) {
        .parsed => true,
        .invalid_lowering => self.types == .compiled_or_written,
        .invalid_syntax, .budget_exhausted => false,
    };
}

/// The compiled roots that may hold `file`'s code: none for a file AstGen refuses, as no
/// compilation was built from its text.
pub fn rootsOf(self: *const Typed, file: Project.FileId) []const *const Compiled {
    return if (self.project.at(file).file.status == .parsed) self.compiled else &.{};
}

fn resolveAt(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    if (depth >= binding.depth_limit) return .{ .unknown = .cycle };
    const source = self.project.at(file);
    if (!self.reads(file)) return .{ .unknown = .invalid_front_end };
    const tree = &source.file.tree;
    const at = syntax.ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .identifier, .field_access => return switch (try binding.definition(self.gpa, self.project, file, at)) {
            .decl => |decl| self.declarationAt(decl, depth + 1),
            .none => blk: {
                const name = tree.tokenSlice(tree.nodeMainToken(at));
                // A member of a holder with no declarations of its own (a literal, a value):
                // read on the holder's value.
                if (tree.nodeTag(at) != .identifier) break :blk try self.memberOfValue(file, at, depth + 1);
                // The language's own values: `true` and `false` are a `bool`'s; `null` and
                // `undefined` take their type from where they are written.
                if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "false")) break :blk .{ .primitive = "bool" };
                if (std.mem.eql(u8, name, "null") or std.mem.eql(u8, name, "undefined")) break :blk .{ .unknown = .untyped };
                break :blk if (std.zig.primitives.isPrimitive(name)) .{ .primitive = name } else .{ .unknown = .unresolved };
            },
            .typed => self.memberOfValue(file, at, depth + 1),
            // A member the choice of holders a build makes names differently in each part:
            // each build's, read on the holder's value.
            .unknown => |why| if (why == .unsupported and tree.nodeTag(at) == .field_access) self.memberOfValue(file, at, depth + 1) else .{ .unknown = why },
        },
        .address_of => {
            const operand = try self.resolveAt(file, tree.nodeData(at).node, depth + 1);
            if (operand == .unknown) return operand;
            return .{ .pointer = .{ .child = try self.boxed(operand), .size = .one } };
        },
        .deref => {
            return self.derefOf(try self.resolveAt(file, tree.nodeData(at).node, depth + 1));
        },
        .array_access => {
            const holder = try self.resolveAt(file, tree.nodeData(at).node_and_node[0], depth + 1);
            return self.elementOf(holder);
        },
        .slice_open, .slice, .slice_sentinel => return self.sliceOf(file, at, depth + 1),
        // `x.?` and `x orelse y` are `x`'s payload (`y` coerces to it or leaves); `try x` and
        // `x catch y` are its error union's.
        .unwrap_optional => return payloadOf(try self.resolveAt(file, tree.nodeData(at).node_and_token[0], depth + 1), .optional),
        .@"orelse" => return payloadOf(try self.resolveAt(file, tree.nodeData(at).node_and_node[0], depth + 1), .optional),
        .@"try" => return payloadOf(try self.resolveAt(file, tree.nodeData(at).node, depth + 1), .error_union),
        .@"catch" => return payloadOf(try self.resolveAt(file, tree.nodeData(at).node_and_node[0], depth + 1), .error_union),
        // `p + n`, `a - b`: their peer type (sumOf), each build's part with each.
        .add, .sub => {
            const left, const right = tree.nodeData(at).node_and_node;
            const moved = try self.resolveAt(file, left, depth + 1);
            if (moved == .unknown) return moved;
            const other = try self.resolveAt(file, right, depth + 1);
            var found: std.ArrayList(Value) = .empty;
            for (valueParts(&moved)) |l| for (valueParts(&other)) |r| try found.append(self.gpa, sumOf(l, r));
            return self.choose(found.items);
        },
        .call_one, .call_one_comma, .call, .call_comma => return self.resultOf(file, at, depth + 1),
        // A number or character literal: the language's own comptime number.
        .number_literal => return .{ .primitive = switch (std.zig.parseNumberLiteral(tree.tokenSlice(tree.nodeMainToken(at)))) {
            .float => "comptime_float",
            else => "comptime_int",
        } },
        .char_literal => return .{ .primitive = "comptime_int" },
        // A string literal: the language's own `*const [N:0]u8`.
        .string_literal, .multiline_string_literal => return .{ .pointer = .{ .size = .one, .child = try self.boxed(.{ .array = try self.boxed(.{ .primitive = "u8" }) }) } },
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => return self.builtinValue(file, at, depth + 1),
        .container_decl, .container_decl_trailing, .container_decl_two, .container_decl_two_trailing, .container_decl_arg, .container_decl_arg_trailing, .tagged_union, .tagged_union_trailing, .tagged_union_two, .tagged_union_two_trailing, .tagged_union_enum_tag, .tagged_union_enum_tag_trailing => {
            return switch (try binding.holder(self.gpa, self.project, file, at)) {
                .namespace => |ns| .{ .container = .{ .file = ns.file, .scope = ns.scope } },
                .unknown => |why| .{ .unknown = why },
                else => .{ .unknown = .unsupported },
            };
        },
        // A pointer type written in place: the type, held as a pointer to its child's values.
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => return self.typeValue(file, at, depth + 1),
        .@"switch", .switch_comma => {
            var parts: std.ArrayList(Value) = .empty;
            for (tree.fullSwitch(at).?.ast.cases) |case_node| { // unreachable: the tag is a switch's
                const target = tree.fullSwitchCase(case_node).?.ast.target_expr; // unreachable: a switch's cases are prongs
                if (try self.noValue(file, target)) continue;
                try parts.append(self.gpa, try self.resolveAt(file, target, depth + 1));
            }
            return self.choose(parts.items);
        },
        .@"if", .if_simple => {
            const branch = tree.fullIf(at).?; // unreachable: the tag is an if's
            const otherwise = branch.ast.else_expr.unwrap() orelse return .{ .unknown = .untyped };
            var parts: std.ArrayList(Value) = .empty;
            for ([_]Ast.Node.Index{ branch.ast.then_expr, otherwise }) |target| {
                if (try self.noValue(file, target)) continue;
                try parts.append(self.gpa, try self.resolveAt(file, target, depth + 1));
            }
            return self.choose(parts.items);
        },
        else => return .{ .unknown = .untyped },
    }
}

/// Whether a branch gives no value, which no build that takes another branch reads:
/// `@compileError`, `unreachable`, or a member a namespace whose every declaration glint knows
/// declares none of (std's `.windows => ws2_32.POLL` where `ws2_32` has no `POLL`): no build
/// that takes it compiles. Known only for a container the source writes in a file that parsed
/// and lowered whole; a type built at compile time or a value's is the compiler's to answer,
/// and a file that did not lower (`usingnamespace`, which 0.17 does not parse) may declare
/// what its model lacks: the branch is read, as any other.
fn noValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const tree = &self.project.at(file).file.tree;
    const at = syntax.ungrouped(tree, node);
    if (tree.nodeTag(at) == .unreachable_literal or syntax.isBuiltin(tree, at, "@compileError")) return true;
    if (tree.nodeTag(at) != .field_access) return false;
    const lhs, const name_token = tree.nodeData(at).node_and_token;
    return switch (try binding.holder(self.gpa, self.project, file, lhs)) {
        .namespace => |of| self.project.at(of.file).file.status == .parsed and
            binding.member(self.project, of, try binding.memberName(self.gpa, tree.tokenSlice(name_token))) == null,
        .choice, .typed, .none, .unknown => false,
    };
}

/// What a builtin call gives: an import's root, the container `@This()` is in, a cast's type
/// where `@as` writes it; any other's result is untyped.
fn builtinValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    const tree = &self.project.at(file).file.tree;
    const name = syntax.builtinName(tree, node) orelse return .{ .unknown = .untyped };
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (std.mem.eql(u8, name, "@import") and args.len == 1 and tree.nodeTag(args[0]) == .string_literal) {
        // A name two compilations map apart: each one's root.
        const spelling = std.zig.string_literal.parseAlloc(self.gpa, tree.tokenSlice(tree.nodeMainToken(args[0]))) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidLiteral => return .{ .unknown = .computed_import },
        };
        const targets = try self.project.importedAll(self.gpa, file, spelling);
        if (targets.len > 1) {
            var parts: std.ArrayList(Value) = .empty;
            for (targets) |target| {
                if (self.project.at(target).input.bodiless()) |why| return .{ .unknown = .bodiless(why) };
                if (self.project.at(target).file.tree.mode != .zig) return .{ .unknown = .untyped };
                try parts.append(self.gpa, .{ .container = self.rootOf(target) });
            }
            return self.choose(parts.items);
        }
    }
    if (std.mem.eql(u8, name, "@import") or std.mem.eql(u8, name, "@This")) {
        return switch (try binding.holder(self.gpa, self.project, file, node)) {
            .namespace => |ns| .{ .container = .{ .file = ns.file, .scope = ns.scope } },
            .unknown => |why| .{ .unknown = why },
            .typed => .{ .unknown = .untyped },
            else => .{ .unknown = .unsupported },
        };
    }
    if (std.mem.eql(u8, name, "@as") and args.len == 2) {
        // `@as(type, T)` is `T` itself; any other `@as(T, x)` a value of `T`.
        const target = syntax.ungrouped(tree, args[0]);
        if (tree.nodeTag(target) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(target)), "type")) return self.resolveAt(file, args[1], depth + 1);
        return self.typeValue(file, args[0], depth);
    }
    if (std.mem.eql(u8, name, "@field") and args.len == 2) {
        return switch (try self.reflected(file, node)) {
            .decl => |decl| self.declarationAt(decl, depth),
            .none => .{ .unknown = .unresolved },
            .unknown => |why| .{ .unknown = why },
        };
    }
    return .{ .unknown = .untyped };
}

/// The value a type written at `node` gives values of: a container's instance, a primitive's,
/// a pointer to one. Bound by spelling: the type is the one the source writes in place.
pub fn typeValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    if (depth >= binding.depth_limit) return .{ .unknown = .cycle };
    const tree = &self.project.at(file).file.tree;
    const at = syntax.ungrouped(tree, node);
    if (tree.fullPtrType(at)) |ptr| {
        const child = try self.typeValue(file, ptr.ast.child_type, depth + 1);
        if (child == .unknown) return child;
        return .{ .pointer = .{ .child = try self.boxed(child), .size = ptr.size } };
    }
    const written = try self.resolveAt(file, at, depth + 1);
    return switch (written) {
        .container => |c| .{ .instance = c },
        .primitive => written,
        .unknown => written,
        .alternatives => |each| blk: {
            var parts: std.ArrayList(Value) = .empty;
            for (each) |one| try parts.append(self.gpa, switch (one) {
                .container => |c| .{ .instance = c },
                .primitive => one,
                .alternatives => unreachable, // unreachable: choose flattens a choice into its parts
                else => break :blk .{ .unknown = .untyped },
            });
            break :blk self.choose(parts.items);
        },
        else => .{ .unknown = .untyped },
    };
}

/// What the declaration `decl` gives (`Value`).
pub fn declaration(self: *Typed, decl: Decl) Error!Value {
    return self.declarationAt(decl, 0);
}

fn declarationAt(self: *Typed, decl: Decl, depth: usize) Error!Value {
    if (depth >= binding.depth_limit) return .{ .unknown = .cycle };
    const source = self.project.at(decl.file);
    const model = &source.model;
    const record = model.declarations[@backingInt(decl.index)];
    switch (record.kind) {
        .function => return .{ .function = decl },
        .parameter => return self.orWritten(try self.local(decl), decl, depth),
        .capture => {
            const compiled = try self.local(decl);
            if (compiled != .unknown or compiled.unknown != .untyped) return compiled;
            return self.captured(decl, depth);
        },
        .field => {
            const container: Container = .{ .file = decl.file, .scope = record.scope };
            if (self.kindOf(container) == .keyword_enum) return .{ .instance = container };
            return self.orWritten(try self.declaredType(container, record.name, .field), decl, depth);
        },
        .variable => {
            const tree = &source.file.tree;
            const variable = tree.fullVarDecl(record.node) orelse return .{ .unknown = .invalid_front_end };
            const in_function = switch (model.scopes[@backingInt(record.scope)].kind) {
                .file, .container => false,
                else => true,
            };
            if (tree.tokenTag(variable.ast.mut_token) == .keyword_const) {
                // A function's `const` the compilation holds as a local: the type it gives it.
                // One it holds none for is an alias, a type or a value fixed at compile time.
                if (in_function) {
                    const compiled = try self.local(decl);
                    if (compiled != .unknown) return compiled;
                }
                const followed = try self.following.getOrPut(self.gpa, decl);
                if (followed.found_existing) return .{ .unknown = .cycle };
                defer _ = self.following.remove(decl);
                // An alias (`const assert = std.debug.assert;`): what its chain ends at.
                switch (try binding.origin(self.gpa, self.project, decl)) {
                    .decl => |end| if (!std.meta.eql(end, decl)) return self.declarationAt(end, depth + 1),
                    .none, .unknown => {},
                }
                switch (try binding.declared(self.gpa, self.project, decl)) {
                    .namespace => |ns| return .{ .container = .{ .file = ns.file, .scope = ns.scope } },
                    // A per-target choice: each branch's.
                    .choice => if (variable.ast.init_node.unwrap()) |init| return self.resolveAt(decl.file, init, depth + 1),
                    // A member of a choice its parts name differently: the value's.
                    .unknown => |why| {
                        const init = variable.ast.init_node.unwrap() orelse return .{ .unknown = why };
                        if (why != .unsupported) return .{ .unknown = why };
                        if (tree.nodeTag(syntax.ungrouped(tree, init)) == .field_access) return self.resolveAt(decl.file, init, depth + 1);
                        // A value through what the binder does not read (`linux.syscall3(...)`, a
                        // member of a build's choice): its type is the compilation's, below.
                    },
                    .none => if (variable.ast.init_node.unwrap()) |init| {
                        const at = syntax.ungrouped(tree, init);
                        if (tree.nodeTag(at) == .identifier and std.zig.primitives.isPrimitive(tree.tokenSlice(tree.nodeMainToken(at)))) return .{ .primitive = tree.tokenSlice(tree.nodeMainToken(at)) };
                        // A literal with no type written: the language's own type for it.
                        if (variable.ast.type_node == .none) switch (tree.nodeTag(at)) {
                            .number_literal, .char_literal, .string_literal, .multiline_string_literal => return self.resolveAt(decl.file, at, depth + 1),
                            else => {},
                        };
                    },
                    .typed => {},
                }
            }
            const compiled = switch (model.scopes[@backingInt(record.scope)].kind) {
                .file, .container => try self.declaredType(.{ .file = decl.file, .scope = record.scope }, record.name, .global),
                else => try self.local(decl),
            };
            return self.orWritten(compiled, decl, depth);
        },
    }
}

/// `compiled`, or under `compiled_or_written`, where the compilation gives `decl` no type, a
/// value of the container type its source writes for it (through a single pointer). Any other
/// written type (a primitive, a slice, an optional, a type a generic parameter names) leaves the
/// compilation's answer: a member read through one is not a container's.
fn orWritten(self: *Typed, compiled: Value, decl: Decl, depth: usize) Error!Value {
    if (self.types != .compiled_or_written or compiled != .unknown) return compiled;
    switch (compiled.unknown) {
        .not_reached, .untyped => {},
        else => return compiled,
    }
    const node = writtenType(self.project, decl) orelse return compiled;
    const value = try self.typeValue(decl.file, node, depth + 1);
    const held = switch (value) {
        .pointer => |p| if (p.size == .one) p.child.* else return compiled,
        else => value,
    };
    if (held != .instance) return compiled;
    self.written_reads += 1;
    return value;
}

/// The type a parameter, a field or a variable writes for itself; null where it writes none (an
/// `anytype` parameter, a variable typed by its value).
pub fn writtenType(project: *const Project, decl: Decl) ?Ast.Node.Index {
    const source = project.at(decl.file);
    const tree = &source.file.tree;
    const record = source.model.declarations[@backingInt(decl.index)];
    return switch (record.kind) {
        // A parameter's node is its type, or its function's prototype where it writes none.
        .parameter => blk: {
            var buffer: [1]Ast.Node.Index = undefined;
            break :blk if (tree.fullFnProto(&buffer, record.node) == null) record.node else null;
        },
        .field => (tree.fullContainerField(record.node) orelse return null).ast.type_expr.unwrap(),
        .variable => (tree.fullVarDecl(record.node) orelse return null).ast.type_node.unwrap(),
        .function, .capture => null,
    };
}

/// A capture the compilation emits no local for (one only switched on or handed along), by
/// the operand it captures from: `catch |err|`'s and `else |err|`'s error, of the error set the
/// called function's result holds; `if (x) |v|`'s and `while (x) |v|`'s payload, of the optional
/// or error union `x` is (`|*v|` a pointer to it); `for (x) |v|`'s element of its input (a
/// range's index a `usize`). Untyped for any other capture.
fn captured(self: *Typed, decl: Decl, depth: usize) Error!Value {
    const source = self.project.at(decl.file);
    const tree = &source.file.tree;
    const record = source.model.declarations[@backingInt(decl.index)];
    const at = record.node;
    if (tree.nodeTag(at) == .@"catch") return self.errorsOf(decl.file, tree.nodeData(at).node_and_node[0], depth);
    if (tree.fullFor(at)) |loop| {
        const position = Model.capturePosition(tree, loop, record.token) orelse return .{ .unknown = .untyped };
        if (position >= loop.ast.inputs.len) return .{ .unknown = .untyped };
        const input = loop.ast.inputs[position];
        // A range's capture is its index.
        if (tree.nodeTag(input) == .for_range) return .{ .primitive = "usize" };
        const element = try self.elementOf(try self.resolveAt(decl.file, input, depth + 1));
        if (element == .unknown) return element;
        return if (tree.tokenTag(record.token - 1) == .asterisk) .{ .pointer = .{ .child = try self.boxed(element), .size = .one } } else element;
    }
    const condition, const payload, const error_token = if (tree.fullIf(at)) |branch|
        .{ branch.ast.cond_expr, branch.payload_token, branch.error_token }
    else if (tree.fullWhile(at)) |loop|
        .{ loop.ast.cond_expr, loop.payload_token, loop.error_token }
    else
        return .{ .unknown = .untyped };
    if (error_token == record.token) return self.errorsOf(decl.file, condition, depth);
    const first = payload orelse return .{ .unknown = .untyped };
    const by_pointer = tree.tokenTag(first) == .asterisk;
    if ((if (by_pointer) first + 1 else first) != record.token) return .{ .unknown = .untyped };
    const inner = try self.capturedPayload(try self.resolveAt(decl.file, condition, depth + 1));
    if (inner == .unknown) return inner;
    return if (by_pointer) .{ .pointer = .{ .child = try self.boxed(inner), .size = .one } } else inner;
}

/// An error of the error set the error union at `node` holds: one a call returns.
fn errorsOf(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    const tree = &self.project.at(file).file.tree;
    const at = syntax.ungrouped(tree, node);
    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, at) == null) return .{ .unknown = .untyped };
    return self.callAnswer(file, at, depth + 1, .result_errors);
}

/// Whether a compiled instance of a type function's container holds its declaration `decl` as a
/// value (`Answers.realizedValue`).
pub fn realizedValue(self: *const Typed, decl: Decl) Error!bool {
    return answers.realizedValue(self.project, self.rootsOf(decl.file), decl.file, decl.index);
}

/// Whether the container `holder`, a field's type, holds `want` by value in its members as the
/// compilation gives them (`answers.containerHolds`), in any compiled root that emits it; the
/// containers `stops` hold it as they mean to and are not read into. Unknown where no root
/// emits it, or a member is read no further.
pub fn containerHolds(self: *Typed, holder: Container, want: Container, stops: []const Container) Error!binding.Is {
    const wanted: answers.Want = .{ .file = want.file, .scope = want.scope };
    var stopped: std.ArrayList(answers.Want) = .empty;
    for (stops) |stop| try stopped.append(self.gpa, .{ .file = stop.file, .scope = stop.scope });
    if (holder.made) |made| return isOf(try answers.containerHolds(self.gpa, self.project, made.compiled, made.entry, wanted, stopped.items, 0));
    var held: answers.Held = .no;
    var emitted = false;
    for (self.compiled) |c| {
        const entry = (try answers.entryOf(self.gpa, self.project, c, holder.file, holder.scope)) orelse continue;
        emitted = true;
        switch (try answers.containerHolds(self.gpa, self.project, c, entry, wanted, stopped.items, 0)) {
            .yes => return .yes,
            .no => {},
            .unknown => held = .unknown,
        }
    }
    return if (emitted) isOf(held) else .{ .unknown = .untyped };
}

/// What each member of the type `scope`'s declaration `name` names holds of `want` by value
/// (`answers.typeHolds`), where a compiled root emits a structure or union for it with no
/// container the source writes (`const Log = @Struct(...)`): by member, in declared order,
/// `.yes` where any root's does, unknown where any root's is read no further. Null where no root
/// emits one.
pub fn builtHolds(self: *Typed, file: Project.FileId, scope: Model.Scope.Id, name: []const u8, want: Container, stops: []const Container) Error!?[]const binding.Is {
    const wanted: answers.Want = .{ .file = want.file, .scope = want.scope };
    var stopped: std.ArrayList(answers.Want) = .empty;
    for (stops) |stop| try stopped.append(self.gpa, .{ .file = stop.file, .scope = stop.scope });
    var members: std.ArrayList(answers.Held) = .empty;
    var emitted = false;
    for (self.compiled) |c| {
        const entry = (try answers.declaredContainer(self.gpa, self.project, c, file, scope, name)) orelse continue;
        emitted = true;
        for (answers.memberTypes(c, entry), 0..) |types, i| {
            const held: answers.Held = if (types.items.len == 0) .unknown else try answers.typeHolds(self.gpa, self.project, c, types.items[0], wanted, stopped.items, 0);
            if (i == members.items.len) try members.append(self.gpa, .no);
            const at = &members.items[i];
            if (held == .yes or at.* == .yes) {
                at.* = .yes;
            } else if (held == .unknown) at.* = .unknown;
        }
    }
    if (!emitted) return null;
    const out = try self.gpa.alloc(binding.Is, members.items.len);
    for (members.items, out) |held, *is| is.* = isOf(held);
    return out;
}

fn isOf(held: answers.Held) binding.Is {
    return switch (held) {
        .yes => .yes,
        .no => .no,
        .unknown => .{ .unknown = .untyped },
    };
}

/// The type the compiled roots give a local, a parameter or a capture: a value of each type
/// their instances give it.
fn local(self: *Typed, decl: Decl) Error!Value {
    const answer = (try answers.local(self.gpa, self.project, self.rootsOf(decl.file), decl.file, decl.index)) orelse return self.missing();
    const types = switch (answer) {
        .not_reached => return .{ .unknown = .not_reached },
        .types => |types| types,
    };
    var values: std.ArrayList(Value) = .empty;
    for (types) |t| try values.append(self.gpa, try self.valueOf(t));
    return self.choose(values.items);
}

/// A value of the type the compiled roots give `container`'s declaration `name` (`Answers.Of`).
fn declaredType(self: *Typed, container: Container, name: []const u8, of: answers.Of) Error!Value {
    if (container.made) |made| {
        const t = switch (of) {
            .field => try answers.member(self.gpa, self.project, made, name),
            .result => try answers.result(self.gpa, self.project, made, name),
            .result_errors => try answers.resultErrors(self.gpa, self.project, made, name),
            .global => null,
        };
        return if (t) |found| self.valueOf(found) else self.missing();
    }
    const types = (try answers.declaredType(self.gpa, self.project, self.rootsOf(container.file), container.file, container.scope, name, of)) orelse return self.missing();
    var values: std.ArrayList(Value) = .empty;
    for (types) |t| try values.append(self.gpa, try self.valueOf(t));
    return self.choose(values.items);
}

/// What `x.name` is where `x` is a value (`binding.Bound.typed`).
fn memberOfValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    const tree = &self.project.at(file).file.tree;
    const lhs, const name_token = tree.nodeData(node).node_and_token;
    const name = try binding.memberName(self.gpa, tree.tokenSlice(name_token));
    return self.memberOf(try self.resolveAt(file, lhs, depth + 1), name, depth + 1);
}

/// What the member `name` of `holder` is.
pub fn memberOf(self: *Typed, holder: Value, name: []const u8, depth: usize) Error!Value {
    if (depth >= binding.depth_limit) return .{ .unknown = .cycle };
    return switch (holder) {
        .unknown => holder,
        .pointer => |p| switch (p.size) {
            .one => self.memberThrough(p.child, name, depth + 1),
            .slice => if (std.mem.eql(u8, name, "len"))
                .{ .primitive = "usize" }
            else if (std.mem.eql(u8, name, "ptr"))
                .{ .pointer = .{ .child = p.child, .size = .many } }
            else
                .{ .unknown = self.refusal() },
            else => .{ .unknown = .untyped },
        },
        .instance => |c| self.fieldOf(c, name, depth + 1),
        .container => |c| if (binding.member(self.project, .{ .file = c.file, .scope = c.scope }, name)) |decl| self.declarationAt(decl, depth + 1) else .{ .unknown = self.refusal() },
        // Each build's: a part Zig would refuse the read on (`refuses`) is a build that never
        // analyzes it.
        .alternatives => |each| blk: {
            var parts: std.ArrayList(Value) = .empty;
            for (each) |one| {
                if (try self.refuses(one, name, false)) continue;
                try parts.append(self.gpa, try self.memberOf(one, name, depth + 1));
            }
            if (parts.items.len == 0) break :blk .{ .unknown = self.refusal() };
            break :blk self.choose(parts.items);
        },
        // An array's own `len`; an optional or error union has no members until unwrapped.
        .array => if (std.mem.eql(u8, name, "len")) .{ .primitive = "usize" } else .{ .unknown = .untyped },
        .primitive, .function, .optional, .error_union, .error_set => .{ .unknown = .untyped },
    };
}

/// What the member `name` of what a single pointer points at is: an array's `ptr` is the
/// language's there, a many-item pointer to its elements, where an array's own value has none.
fn memberThrough(self: *Typed, child: *const Value, name: []const u8, depth: usize) Error!Value {
    return switch (child.*) {
        .array => |element| if (std.mem.eql(u8, name, "ptr"))
            .{ .pointer = .{ .child = element, .size = .many } }
        else
            self.memberOf(child.*, name, depth),
        .alternatives => |each| blk: {
            var parts: std.ArrayList(Value) = .empty;
            for (each) |*one| {
                if (try self.refuses(one.*, name, true)) continue;
                try parts.append(self.gpa, try self.memberThrough(one, name, depth));
            }
            if (parts.items.len == 0) break :blk .{ .unknown = self.refusal() };
            break :blk self.choose(parts.items);
        },
        else => self.memberOf(child.*, name, depth),
    };
}

/// Whether Zig refuses the read of the member `name` of `holder`, `through` a single pointer or
/// not: a container, or a value of one, that declares no such member (nor, a type function's
/// instance, computes one), a slice's member but `len` and `ptr`, an array's but `len`, and its
/// `ptr` through a pointer. False where the read may be one Zig analyzes, or `holder` is not
/// known.
fn refuses(self: *Typed, holder: Value, name: []const u8, through: bool) Error!bool {
    return switch (holder) {
        .container => |c| binding.member(self.project, .{ .file = c.file, .scope = c.scope }, name) == null,
        .instance => |c| {
            if (binding.member(self.project, .{ .file = c.file, .scope = c.scope }, name) != null) return false;
            const made = c.made orelse return true;
            return try answers.member(self.gpa, self.project, made, name) == null;
        },
        .pointer => |p| switch (p.size) {
            .one => self.refuses(p.child.*, name, true),
            .slice => !std.mem.eql(u8, name, "len") and !std.mem.eql(u8, name, "ptr"),
            else => false,
        },
        .array => !std.mem.eql(u8, name, "len") and !(through and std.mem.eql(u8, name, "ptr")),
        else => false,
    };
}

/// What `name` of a value of `c` is: its field's type, its method, or its container's own
/// declaration.
fn fieldOf(self: *Typed, c: Container, name: []const u8, depth: usize) Error!Value {
    const decl = binding.member(self.project, .{ .file = c.file, .scope = c.scope }, name) orelse {
        // A type function's instance may hold a field its written container computes.
        if (c.made != null) return self.declaredType(c, name, .field);
        return .{ .unknown = self.refusal() };
    };
    const record = self.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    return switch (record.kind) {
        .function => .{ .function = decl },
        .field => self.orWritten(try self.declaredType(c, name, .field), decl, depth),
        else => self.declarationAt(decl, depth + 1),
    };
}

/// What a call at `node` gives: the compiled result of the function it calls, where it is a
/// written container's or an instance's.
fn resultOf(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    return self.callAnswer(file, node, depth, .result);
}

/// What a call at `node` answers as `of` asks (`result`, or `result_errors`: an error of the
/// error set its result's error union holds): the compiled answer for the function it calls.
fn callAnswer(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize, comptime of: answers.Of) Error!Value {
    const call = (try calls.at(self, file, node)) orelse return .{ .unknown = .untyped };
    const function = switch (call.callee) {
        .function => |decl| decl,
        .choice => return .{ .unknown = .untyped },
        .any => |why| return .{ .unknown = why },
    };
    _ = depth;
    const record = self.project.at(function.file).model.declarations[@backingInt(function.index)];
    // A type function's call: the container it returns, as the source writes it.
    const returned = if (of == .result and binding.typeFunction(self.project, function)) try binding.returned(self.gpa, self.project, function) else &.{};
    if (returned.len > 0) {
        var parts: std.ArrayList(Value) = .empty;
        var all_namespaces = true;
        for (returned) |one| switch (one) {
            .namespace => |ns| try parts.append(self.gpa, .{ .container = .{ .file = ns.file, .scope = ns.scope } }),
            else => all_namespaces = false,
        };
        if (all_namespaces) return self.choose(parts.items);
    }
    // A method of an instance: its result with the instance's arguments.
    var container: Container = .{ .file = function.file, .scope = record.scope };
    if (call.receiver_value) |holder| {
        const inner = if (holder == .pointer and holder.pointer.size == .one) holder.pointer.child.* else holder;
        if (inner == .instance) container = inner.instance;
        // A receiver each compiled root or build gives its own instance (`.alternatives`: a type
        // function's instance in the program's and its tests' compilations): each one's answer.
        if (inner == .alternatives) if (try instancesOf(self.gpa, inner.alternatives)) |instances| {
            var parts: std.ArrayList(Value) = .empty;
            for (instances) |instance| try parts.append(self.gpa, try self.declaredType(instance, record.name, of));
            const each = try self.choose(parts.items);
            if (each != .unknown or each.unknown != .untyped) return each;
        };
    }
    const answer = try self.declaredType(container, record.name, of);
    if (answer != .unknown or answer.unknown != .untyped) return answer;
    // A generic function, which the compilation answers per instance: the instances the call
    // may be, those its compile-time arguments pick where it names them by enum literal
    // (`items(.kind)`).
    const literals = try self.enumLiterals(file, call) orelse return answer;
    const picked = (try answers.resultPicked(self.gpa, self.project, self.rootsOf(function.file), function, container.made, literals, of == .result_errors)) orelse return answer;
    return self.valueOf(picked);
}

/// The type of the parameter at `position` of the method `function` a call binds a receiver to,
/// whose value is `holder`, where the receiver is an instance the compilation made (each one's,
/// where each root or build makes its own): null where it is none, or one does not answer.
fn instanceParameter(self: *Typed, holder: Value, function: Decl, position: usize) Error!?Value {
    const inner = if (holder == .pointer and holder.pointer.size == .one) holder.pointer.child.* else holder;
    const one = [_]Value{inner};
    const instances = (try instancesOf(self.gpa, if (inner == .alternatives) inner.alternatives else &one)) orelse return null;
    const name = self.project.at(function.file).model.declarations[@backingInt(function.index)].name;
    var parts: std.ArrayList(Value) = .empty;
    for (instances) |instance| {
        const made = instance.made orelse return null;
        const t = (try answers.parameterOf(self.gpa, self.project, made, name, position)) orelse return null;
        try parts.append(self.gpa, try self.valueOf(t));
    }
    return try self.choose(parts.items);
}

/// The instance each part of a choice is, a single pointer's child read through; null where a
/// part is anything else.
fn instancesOf(gpa: std.mem.Allocator, parts: []const Value) Error!?[]const Container {
    var found: std.ArrayList(Container) = .empty;
    for (parts) |part| {
        const inner = if (part == .pointer and part.pointer.size == .one) part.pointer.child.* else part;
        if (inner != .instance) return null;
        try found.append(gpa, inner.instance);
    }
    return found.items;
}

/// A call's arguments written as enum literals, by parameter position (a bound receiver first):
/// each literal's name, null for any other argument; null where its arguments are not known.
fn enumLiterals(self: *Typed, file: Project.FileId, call: calls.Call) Error!?[]const ?[]const u8 {
    const args = switch (call.args) {
        .known => |args| args,
        .unknown => return null,
    };
    const tree = &self.project.at(file).file.tree;
    const literals = try self.gpa.alloc(?[]const u8, args.len);
    for (args, literals) |arg, *literal| {
        const at = syntax.ungrouped(tree, arg);
        literal.* = if (tree.nodeTag(at) == .enum_literal) try binding.memberName(self.gpa, tree.tokenSlice(tree.nodeMainToken(at))) else null;
    }
    return literals;
}

/// The keyword a container is declared with; a file is a struct.
pub fn kindOf(self: *const Typed, container: Container) ?std.zig.Token.Tag {
    const node = self.project.at(container.file).model.scopes[@backingInt(container.scope)].node;
    if (node == .root) return .keyword_struct;
    const tree = &self.project.at(container.file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const decl = tree.fullContainerDecl(&buffer, node) orelse return null;
    return tree.tokenTag(decl.ast.main_token);
}

/// The containers whose members a value has: its own, or those of what a pointer to one (or C's
/// pointer) points at, in each part of a choice. A slice, a many-item pointer and an array hold
/// containers and have no member of theirs: empty, as for any value that is none.
pub fn containersOf(self: *Typed, value: Value, out: *std.ArrayList(Container)) Error!void {
    switch (value) {
        .container, .instance => |c| try out.append(self.gpa, c),
        .pointer => |p| if (p.size == .one or p.size == .c) try self.containersOf(p.child.*, out),
        .alternatives => |each| for (each) |one| try self.containersOf(one, out),
        else => {},
    }
}

/// The declaration a name or member access at `node` refers to: bound by spelling, or a member
/// of the value's compiled type.
pub fn definition(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Named {
    return switch (try binding.definition(self.gpa, self.project, file, node)) {
        .decl => |decl| .{ .decl = decl },
        .none => .none,
        .unknown => |why| .{ .unknown = why },
        .typed => blk: {
            const tree = &self.project.at(file).file.tree;
            const lhs, const name_token = tree.nodeData(node).node_and_token;
            const name = try binding.memberName(self.gpa, tree.tokenSlice(name_token));
            break :blk self.memberDecl(try self.resolve(file, lhs), name);
        },
    };
}

/// A definition and whether a type its source writes, not the compilation's, gave it
/// (`Types.compiled_or_written`): an editor says so beside the answer.
pub const Sourced = struct { named: Named, written: bool };

/// `definition`, with where the types it read came from.
pub fn definitionSourced(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Sourced {
    const before = self.written_reads;
    const named = try self.definition(file, node);
    return .{ .named = named, .written = self.written_reads != before };
}

/// Whether `name` is a member the language gives `holder`, which no declaration is: a slice's
/// `len` or `ptr`, an array's `len`, or such a thing's through a pointer to one, which has an
/// array's `ptr` too (`through`). Null where the parts of a choice differ.
fn languageMember(holder: Value, name: []const u8, through: bool) ?bool {
    return switch (holder) {
        .array => std.mem.eql(u8, name, "len") or (through and std.mem.eql(u8, name, "ptr")),
        .pointer => |p| switch (p.size) {
            .one => languageMember(p.child.*, name, true),
            .slice => std.mem.eql(u8, name, "len") or std.mem.eql(u8, name, "ptr"),
            .many, .c => false,
        },
        .alternatives => |parts| blk: {
            var all: ?bool = null;
            for (parts) |part| {
                const one = languageMember(part, name, through) orelse return null;
                if (all) |seen| if (seen != one) return null;
                all = one;
            }
            break :blk all orelse false;
        },
        else => false,
    };
}

/// The one declaration `name` names on what `holder` is or points at.
fn memberDecl(self: *Typed, holder: Value, name: []const u8) Error!Named {
    if (holder == .unknown) return .{ .unknown = holder.unknown };
    // A choice's parts may differ: the slice of one build, the container of another.
    if (languageMember(holder, name, false) orelse return .{ .unknown = .unsupported }) return .none;
    var found: std.ArrayList(Container) = .empty;
    try self.containersOf(holder, &found);
    // No container: a primitive has no member, in every build.
    if (found.items.len == 0) return switch (holder) {
        .primitive => .none,
        .alternatives => |parts| for (parts) |part| {
            if (part != .primitive) break .{ .unknown = .untyped };
        } else .none,
        else => .{ .unknown = .untyped },
    };
    var one: ?Decl = null;
    for (found.items) |c| {
        const decl = self.member(c, name) orelse {
            if (try self.refuses(.{ .instance = c }, name, false)) continue;
            return .{ .unknown = .unresolved };
        };
        if (one) |seen| {
            if (!std.meta.eql(seen, decl)) return .{ .unknown = .unsupported };
        } else one = decl;
    }
    return if (one) |decl| .{ .decl = decl } else .{ .unknown = self.refusal() };
}

/// The declaration a reflective builtin at `node` names: `@field(x, "name")` on a container or
/// a value of one.
pub fn reflected(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Named {
    const tree = &self.project.at(file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 2) return .none;
    const name = switch (try self.fieldName(file, args[1])) {
        .name => |name| name,
        .each_of, .names, .computed => return .{ .unknown = .comptime_dependent },
    };
    return self.memberDecl(try self.resolve(file, args[0]), name);
}

/// The declarations a literal's `name` (`.init`, or a field `.{ .name = x }` sets) may be, by the
/// type a struct literal writes before its braces (`T{ .name = x }`), else by the compiled type of
/// the place it is written to (`placeType`).
pub fn literalDeclarations(self: *Typed, file: Project.FileId, node: Ast.Node.Index, name: []const u8) Error!binding.Definitions {
    const model = &self.project.at(file).model;
    const tree = &self.project.at(file).file.tree;
    var at = node;
    // `.init(...)`: the call is what the place holds.
    if (model.parentOf(at)) |parent| {
        var buffer: [1]Ast.Node.Index = undefined;
        if (tree.fullCall(&buffer, parent)) |call| if (call.ast.fn_expr == at) {
            at = parent;
        };
    }
    var init_buffer: [2]Ast.Node.Index = undefined;
    const written = if (tree.fullStructInit(&init_buffer, at)) |literal| literal.ast.type_expr.unwrap() else null;
    // Zig looks a literal up in the place's type through an optional and an error union.
    var value = if (written) |type_expr| try self.typeValue(file, type_expr, 0) else try self.placeType(file, at);
    while (value == .optional or value == .error_union) value = if (value == .optional) value.optional.* else value.error_union.*;
    if (value == .unknown) return .{ .unknown = value.unknown };
    var found: std.ArrayList(Container) = .empty;
    try self.containersOf(value, &found);
    if (found.items.len == 0) return .{ .unknown = .untyped };
    var decls: std.ArrayList(Decl) = .empty;
    for (found.items) |c| if (binding.member(self.project, .{ .file = c.file, .scope = c.scope }, name)) |one| try decls.append(self.gpa, one);
    return .{ .decls = decls.items };
}

/// Whether `place` writes its operand `at`'s value where its own goes: parentheses, `try`, a
/// branch of an `if` or a `switch` (not its condition), the fallback of `orelse` or `catch`.
fn passesPlace(tree: *const Ast, place: Ast.Node.Index, at: Ast.Node.Index) bool {
    switch (tree.nodeTag(place)) {
        .grouped_expression, .@"try" => return true,
        .@"orelse", .@"catch" => return tree.nodeData(place).node_and_node[1] == at,
        else => {},
    }
    if (tree.fullIf(place)) |branch| return branch.ast.then_expr == at or branch.ast.else_expr.unwrap() == at;
    if (tree.fullSwitchCase(place)) |case| return case.ast.target_expr == at;
    if (tree.fullSwitch(place)) |whole| return whole.ast.condition != at;
    return false;
}

/// The parameter `index` of the function `function`, in its declared order; null where it has no
/// name (`_`) or the function no prototype.
fn parameterOf(self: *const Typed, function: Decl, index: usize) ?Decl {
    const model = &self.project.at(function.file).model;
    const tree = &self.project.at(function.file).file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, model.declarations[@backingInt(function.index)].node) orelse return null;
    var it = proto.iterate(tree);
    var i: usize = 0;
    const token = while (it.next()) |param| : (i += 1) {
        if (i == index) break param.name_token orelse return null;
    } else return null;
    for (model.declarations, 0..) |record, n| {
        if (record.kind == .parameter and record.token == token) return .{ .file = function.file, .index = @fromBackingInt(@intCast(n)) };
    }
    return null;
}

/// The type the compilation gives the variable `decl`: a function's local's, or a global's.
/// Never its value: where a place's type is asked of the declaration a value initializes, that
/// value is the one being typed (`const d: Span = switch (c) { .a => .fromRaw(0), ... }`).
fn compiledType(self: *Typed, decl: Decl) Error!Value {
    const model = &self.project.at(decl.file).model;
    const record = model.declarations[@backingInt(decl.index)];
    return switch (model.scopes[@backingInt(record.scope)].kind) {
        .file, .container => self.declaredType(.{ .file = decl.file, .scope = record.scope }, record.name, .global),
        else => self.local(decl),
    };
}

fn declarationOfVar(model: *const Model, file: Project.FileId, node: Ast.Node.Index) ?Decl {
    for (model.declarations, 0..) |record, i| {
        if (record.kind == .variable and record.node == node) return .{ .file = file, .index = @fromBackingInt(@intCast(i)) };
    }
    return null;
}

/// The type a cast at `node` makes: the compiled type of its place (`placeType`).
pub fn castType(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Value {
    return self.placeType(file, node);
}

/// The compiled type of the place a value at `node` is written to: the declaration it
/// initializes, the place an assignment writes, the result of the function it is returned from,
/// the parameter of the one function a call passes it to, the field of a struct literal it
/// initializes, or the type `@as` writes around it; through parentheses, `try`, a branch of an
/// `if` or a `switch`, and the fallback of `orelse` or `catch`, each of which writes its value
/// where the whole expression's goes. Untyped at any other place: its result location's, which
/// the compilation does not name at the site. Under `compiled_or_written`, a variable the
/// compilation gives no type takes the container type its declaration writes, as a parameter's
/// and a field's place already do through `declaration`.
pub fn placeType(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Value {
    return self.placeTypeAt(file, node, 0);
}

fn placeTypeAt(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Value {
    if (depth >= binding.depth_limit) return .{ .unknown = .cycle };
    const model = &self.project.at(file).model;
    const tree = &self.project.at(file).file.tree;
    var at = node;
    var place = model.parentOf(at) orelse return .{ .unknown = .untyped };
    while (passesPlace(tree, place, at)) {
        at = place;
        place = model.parentOf(at) orelse return .{ .unknown = .untyped };
    }
    if (tree.nodeTag(place) == .assign and tree.nodeData(place).node_and_node[1] == at) return self.resolve(file, tree.nodeData(place).node_and_node[0]);
    var struct_buffer: [2]Ast.Node.Index = undefined;
    if (tree.fullStructInit(&struct_buffer, place)) |literal| if (std.mem.findScalar(Ast.Node.Index, literal.ast.fields, at) != null) {
        // `.{ .name = at }`: its name is the token two before the value.
        const name = try binding.memberName(self.gpa, tree.tokenSlice(tree.firstToken(at) - 2));
        const whole = if (literal.ast.type_expr.unwrap()) |written| try self.typeValue(file, written, 0) else try self.placeTypeAt(file, place, depth + 1);
        if (whole == .unknown) return whole;
        var found: std.ArrayList(Container) = .empty;
        try self.containersOf(whole, &found);
        if (found.items.len == 0) return .{ .unknown = .untyped };
        var parts: std.ArrayList(Value) = .empty;
        for (found.items) |c| try parts.append(self.gpa, try self.declaredType(c, name, .field));
        return self.choose(parts.items);
    };
    var call_buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&call_buffer, place)) |full| if (full.ast.fn_expr != at) {
        const call = (try calls.at(self, file, place)) orelse return .{ .unknown = .untyped };
        const function = switch (call.callee) {
            .function => |function| function,
            .choice => return .{ .unknown = .untyped },
            .any => |why| return .{ .unknown = why },
        };
        const args = switch (call.args) {
            .known => |args| args,
            .unknown => |why| return .{ .unknown = why },
        };
        const index = std.mem.findScalar(Ast.Node.Index, args, at) orelse return .{ .unknown = .untyped };
        const parameter = self.parameterOf(function, index) orelse return .{ .unknown = .untyped };
        // A method of an instance: its parameter as the receiver's instance declares it, never
        // every instance's (`Atomic(Detection).store` takes a `Detection`, whatever other
        // instances store).
        if (call.receiver_value) |holder| if (try self.instanceParameter(holder, function, index)) |answer| return answer;
        return self.declaration(parameter);
    };
    if (tree.fullVarDecl(place)) |variable| {
        if (variable.ast.init_node.unwrap() != at) return .{ .unknown = .untyped };
        const decl = declarationOfVar(model, file, place) orelse return .{ .unknown = .untyped };
        return self.orWritten(try self.compiledType(decl), decl, depth);
    }
    if (tree.nodeTag(place) == .@"return") {
        const function = self.functionHolding(file, place) orelse return .{ .unknown = .untyped };
        const record = model.declarations[@backingInt(function.index)];
        return self.declaredType(.{ .file = file, .scope = record.scope }, record.name, .result);
    }
    if (syntax.isBuiltin(tree, place, "@as")) {
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, place, &buffer);
        if (args.len == 2 and args[1] == at) return self.typeValue(file, args[0], 0);
    }
    return .{ .unknown = .untyped };
}

/// A value fixed at compile time, as written in place: a `bool`, an integer, an enum literal.
pub const Comptime = union(enum) {
    boolean: bool,
    integer: i128,
    tag: struct { name: []const u8, of: ?Container },
};

/// The value `node` writes where it is one fixed at compile time: in place, an enum's field it
/// names (`std.builtin.FloatMode.strict`), or what a `const` it names is written as (through
/// its aliases); null for any other, which only the compilation fixes.
pub fn comptimeValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!?Comptime {
    return self.comptimeValueAt(file, node, 0);
}

fn comptimeValueAt(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!?Comptime {
    if (depth >= binding.depth_limit) return null;
    const tree = &self.project.at(file).file.tree;
    const at = syntax.ungrouped(tree, node);
    const token = tree.nodeMainToken(at);
    return switch (tree.nodeTag(at)) {
        .identifier, .field_access => {
            if (tree.nodeTag(at) == .identifier) {
                if (std.mem.eql(u8, tree.tokenSlice(token), "true")) return .{ .boolean = true };
                if (std.mem.eql(u8, tree.tokenSlice(token), "false")) return .{ .boolean = false };
            }
            const named = switch (try binding.definition(self.gpa, self.project, file, at)) {
                .decl => |decl| decl,
                .none, .typed, .unknown => return null,
            };
            const decl = switch (try binding.origin(self.gpa, self.project, named)) {
                .decl => |decl| decl,
                .none, .unknown => return null,
            };
            const source = self.project.at(decl.file);
            const record = source.model.declarations[@backingInt(decl.index)];
            switch (record.kind) {
                .field => {
                    const container: Container = .{ .file = decl.file, .scope = record.scope };
                    if (self.kindOf(container) != .keyword_enum) return null;
                    return .{ .tag = .{ .name = record.name, .of = container } };
                },
                .variable => {
                    const variable = source.file.tree.fullVarDecl(record.node) orelse return null;
                    if (source.file.tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
                    return self.comptimeValueAt(decl.file, variable.ast.init_node.unwrap() orelse return null, depth + 1);
                },
                else => return null,
            }
        },
        .number_literal => switch (std.zig.parseNumberLiteral(tree.tokenSlice(token))) {
            .int => |n| .{ .integer = n },
            .big_int => null,
            else => null,
        },
        .enum_literal => .{ .tag = .{ .name = try binding.memberName(self.gpa, tree.tokenSlice(token)), .of = null } },
        else => null,
    };
}

/// Whether `node` is in the branch an `if (@hasDecl(H, "name"))` takes where no part of `H`
/// declares `name`: Zig declares nothing conditionally, so that branch is compiled in no build.
pub fn guardedOut(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const source = self.project.at(file);
    const tree = &source.file.tree;
    var at = node;
    while (source.model.parentOf(at)) |parent| : (at = parent) {
        const full = tree.fullIf(parent) orelse continue;
        if (full.ast.then_expr != at) continue;
        const cond = syntax.ungrouped(tree, full.ast.cond_expr);
        if (!syntax.isBuiltin(tree, cond, "@hasDecl")) continue;
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, cond, &buffer);
        if (args.len != 2) continue;
        const name = switch (try self.fieldName(file, args[1])) {
            .name => |one| one,
            else => continue,
        };
        const declares = switch (try binding.holder(self.gpa, self.project, file, args[0])) {
            .namespace => |ns| binding.member(self.project, ns, name) != null,
            .choice => |parts| for (parts) |part| switch (part) {
                .namespace => |ns| if (binding.member(self.project, ns, name) != null) break true,
                else => break true,
            } else false,
            else => true,
        };
        if (!declares) return true;
    }
    return false;
}

/// The field name a builtin's argument spells: a string or enum literal written in place, or the
/// one a `const` it names is written as (through its aliases); any other is one the program
/// computes.
pub const FieldName = union(enum) { name: []const u8, each_of: Container, names: []const []const u8, computed };

pub fn fieldName(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!FieldName {
    if (try self.nameIn(file, node, 0)) |name| return .{ .name = name };
    if (try self.rangedNames(file, node)) |names| return .{ .names = names };
    return .computed;
}

/// The name `node` spells as written: a string or enum literal, literals joined by `++`, a
/// literal tag's `@tagName`, or the one a `const` it names is written as (through its aliases);
/// null for any other.
fn nameIn(self: *Typed, file: Project.FileId, node: Ast.Node.Index, depth: u8) Error!?[]const u8 {
    if (depth == 8) return null;
    const tree = &self.project.at(file).file.tree;
    const at = syntax.ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .string_literal => return std.zig.string_literal.parseAlloc(self.gpa, tree.tokenSlice(tree.nodeMainToken(at))) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidLiteral => return null,
        },
        .enum_literal => return try binding.memberName(self.gpa, tree.tokenSlice(tree.nodeMainToken(at))),
        .@"comptime" => return self.nameIn(file, tree.nodeData(at).node, depth + 1),
        // Two names joined as the program compiles (`"pr" ++ "int"`).
        .array_cat => {
            const lhs, const rhs = tree.nodeData(at).node_and_node;
            const left = (try self.nameIn(file, lhs, depth + 1)) orelse return null;
            const right = (try self.nameIn(file, rhs, depth + 1)) orelse return null;
            return try std.mem.concat(self.gpa, u8, &.{ left, right });
        },
        // The name of a tag written in place (`@tagName(.print)`).
        .builtin_call_two, .builtin_call_two_comma => {
            if (!syntax.isBuiltin(tree, at, "@tagName")) return null;
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, at, &buffer);
            if (args.len != 1) return null;
            return self.nameIn(file, args[0], depth + 1);
        },
        .identifier, .field_access => {
            const held_file, const init = (try self.constInit(file, at)) orelse return null;
            return self.nameIn(held_file, init, depth + 1);
        },
        else => return null,
    }
}

/// The file and expression of the `const` a name refers to (through its aliases); null for
/// anything else.
fn constInit(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!?struct { Project.FileId, Ast.Node.Index } {
    const named = switch (try binding.definition(self.gpa, self.project, file, node)) {
        .decl => |decl| decl,
        .none, .typed, .unknown => return null,
    };
    const decl = switch (try binding.origin(self.gpa, self.project, named)) {
        .decl => |decl| decl,
        .none, .unknown => return null,
    };
    const source = self.project.at(decl.file);
    const record = source.model.declarations[@backingInt(decl.index)];
    if (record.kind != .variable) return null;
    const variable = source.file.tree.fullVarDecl(record.node) orelse return null;
    if (source.file.tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
    return .{ decl.file, variable.ast.init_node.unwrap() orelse return null };
}

/// The names a capture takes from a list written in place (or a `const` holding one) that a
/// `for` ranges over, each element one name spells (`nameIn`); null where one does not.
fn rangedNames(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!?[]const []const u8 {
    const tree = &self.project.at(file).file.tree;
    const model = &self.project.at(file).model;
    if (tree.nodeTag(node) != .identifier) return null;
    const decl = (model.reference(node) orelse return null).declaration orelse return null;
    const record = model.declarations[@backingInt(decl)];
    if (record.kind != .capture) return null;
    var at = record.node;
    const loop = while (true) {
        if (tree.fullFor(at)) |found| break found;
        at = model.parentOf(at) orelse return null;
    };
    const position = Model.capturePosition(tree, loop, record.token) orelse return null;
    if (position >= loop.ast.inputs.len) return null;
    var buffer: [2]Ast.Node.Index = undefined;
    var list_file = file;
    var input = syntax.ungrouped(tree, loop.ast.inputs[position]);
    const list = for (0..4) |_| {
        const list_tree = &self.project.at(list_file).file.tree;
        if (list_tree.fullArrayInit(&buffer, input)) |found| break found;
        if (list_tree.nodeTag(input) == .address_of) {
            input = syntax.ungrouped(list_tree, list_tree.nodeData(input).node);
            continue;
        }
        list_file, input = (try self.constInit(list_file, input)) orelse return null;
        input = syntax.ungrouped(&self.project.at(list_file).file.tree, input);
    } else return null;
    var names: std.ArrayList([]const u8) = .empty;
    for (list.ast.elements) |item| try names.append(self.gpa, (try self.nameIn(list_file, item, 0)) orelse return null);
    return names.items;
}

/// Whether `name` is a field `holder`'s container declares, read on its own type.
pub fn fieldNameOwn(self: *Typed, file: Project.FileId, holder: Ast.Node.Index, name: Ast.Node.Index) Error!bool {
    const spelled = switch (try self.fieldName(file, name)) {
        .name => |one| one,
        else => return false,
    };
    var found: std.ArrayList(Container) = .empty;
    try self.containersOf(try self.resolve(file, holder), &found);
    if (found.items.len == 0) return false;
    for (found.items) |c| if (!self.hasField(c, spelled)) return false;
    return true;
}

fn hasField(self: *const Typed, c: Container, name: []const u8) bool {
    const model = &self.project.at(c.file).model;
    for (model.declarations) |decl| if (decl.kind == .field and decl.scope == c.scope and std.mem.eql(u8, decl.name, name)) return true;
    return false;
}

/// Whether a field name may be `name`.
pub fn mayName(self: *const Typed, field_name: FieldName, name: []const u8) bool {
    return switch (field_name) {
        .name => |spelled| std.mem.eql(u8, spelled, name),
        .each_of => |container| self.hasField(container, name),
        .names => |each| for (each) |one| {
            if (std.mem.eql(u8, one, name)) break true;
        } else false,
        .computed => true,
    };
}

/// Whether `node` is a value, never a type: an address, a dereference, a slice or a literal; a
/// `var`; a parameter neither `comptime` nor `anytype`; a name whose compiled type is a value's.
pub fn isValue(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const tree = &self.project.at(file).file.tree;
    const model = &self.project.at(file).model;
    const at = syntax.ungrouped(tree, node);
    switch (tree.nodeTag(at)) {
        .address_of, .deref, .slice, .slice_open, .slice_sentinel, .string_literal, .multiline_string_literal, .number_literal, .char_literal => return true,
        .array_init_dot, .array_init_dot_comma, .array_init_dot_two, .array_init_dot_two_comma, .struct_init_dot, .struct_init_dot_comma, .struct_init_dot_two, .struct_init_dot_two_comma => return true,
        .identifier => {
            const index = (model.reference(at) orelse return false).declaration orelse return false;
            const record = model.declarations[@backingInt(index)];
            switch (record.kind) {
                .parameter => {
                    if (record.token > 0 and tree.tokenTag(record.token - 1) == .keyword_comptime) return false;
                    const value = try self.declaration(.{ .file = file, .index = index });
                    return value == .instance or value == .pointer or (value == .primitive and !std.mem.eql(u8, value.primitive, "type"));
                },
                .variable => {
                    const variable = tree.fullVarDecl(record.node) orelse return false;
                    if (tree.tokenTag(variable.ast.mut_token) == .keyword_var) return true;
                },
                else => {},
            }
            const value = try self.declaration(.{ .file = file, .index = index });
            return value == .instance or value == .pointer;
        },
        else => {
            const value = try self.resolve(file, at);
            return value == .instance or value == .pointer;
        },
    }
}

/// Whether the type written at `node` is `type`.
pub fn typeIsType(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!bool {
    const value = try self.resolve(file, node);
    return value == .primitive and std.mem.eql(u8, value.primitive, "type");
}

/// Whether `node` names a `comptime` parameter.
pub fn comptimeParameter(self: *const Typed, file: Project.FileId, node: Ast.Node.Index) bool {
    const t = &self.project.at(file).file.tree;
    if (t.nodeTag(node) != .identifier) return false;
    const model = &self.project.at(file).model;
    const index = (model.reference(node) orelse return false).declaration orelse return false;
    const record = model.declarations[@backingInt(index)];
    return record.kind == .parameter and record.token > 0 and t.tokenTag(record.token - 1) == .keyword_comptime;
}

/// The function whose body holds `node`.
pub fn functionHolding(self: *const Typed, file: Project.FileId, node: Ast.Node.Index) ?Decl {
    const model = &self.project.at(file).model;
    const tree = &self.project.at(file).file.tree;
    var at = model.parentOf(node);
    while (at) |parent| : (at = model.parentOf(parent)) {
        if (tree.nodeTag(parent) != .fn_decl) continue;
        for (model.declarations, 0..) |decl, i| {
            if (decl.kind != .function) continue;
            if (decl.node == parent or model.parentOf(decl.node) == parent) return .{ .file = file, .index = @fromBackingInt(@intCast(i)) };
        }
        return null;
    }
    return null;
}

/// The declaration an alias chain from `decl` ends at (`binding.origin`).
pub fn origin(self: *Typed, decl: Decl) Error!Named {
    return binding.origin(self.gpa, self.project, decl);
}

/// The declarations an alias chain from `decl` may end at: the one it ends at, or each build's
/// where a step is a member of a per-build choice (`binding.originChoices`).
pub fn origins(self: *Typed, decl: Decl) Error!binding.Definitions {
    return switch (try self.origin(decl)) {
        .decl => |one| .{ .decls = try self.gpa.dupe(Decl, &.{one}) },
        .none => .{ .decls = &.{} },
        .unknown => |why| if (why == .unsupported) binding.originChoices(self.gpa, self.project, decl) else .{ .unknown = why },
    };
}

/// What a type function returns, as the source writes it: the container, or the choice of
/// containers; null where it returns anything else.
pub fn template(self: *Typed, decl: Decl) Error!?Value {
    if (!binding.typeFunction(self.project, decl)) return null;
    const returned = try binding.returned(self.gpa, self.project, decl);
    if (returned.len == 0) return null;
    var parts: std.ArrayList(Value) = .empty;
    for (returned) |one| switch (one) {
        .namespace => |ns| try parts.append(self.gpa, .{ .container = .{ .file = ns.file, .scope = ns.scope } }),
        .choice => |each| for (each) |inner| switch (inner) {
            .namespace => |ns| try parts.append(self.gpa, .{ .container = .{ .file = ns.file, .scope = ns.scope } }),
            else => return null,
        },
        else => return null,
    };
    return try self.choose(parts.items);
}

/// The node a function's scope is recorded at: its declaration with a body, else its prototype.
fn scopeNode(self: *const Typed, function: Decl) Ast.Node.Index {
    const model = &self.project.at(function.file).model;
    const proto = model.declarations[@backingInt(function.index)].node;
    const tree = &self.project.at(function.file).file.tree;
    if (model.parentOf(proto)) |parent| if (tree.nodeTag(parent) == .fn_decl) return parent;
    return proto;
}

/// What each `return` of `function`'s own body gives (not a function's declared inside it);
/// null where it has no body glint reads (an `extern`, a prototype).
pub fn returnedValues(self: *Typed, function: Decl) Error!?[]const Ast.Node.Index {
    const tree = &self.project.at(function.file).file.tree;
    const whole = self.scopeNode(function);
    if (tree.nodeTag(whole) != .fn_decl) return null;
    var found: std.ArrayList(Ast.Node.Index) = .empty;
    for (self.project.at(function.file).model.returnsOf(whole)) |each| {
        try found.append(self.gpa, tree.nodeData(each.node).opt_node.unwrap() orelse continue);
    }
    return found.items;
}

/// The member `name` of a container (`binding.member`).
pub fn member(self: *const Typed, container: Container, name: []const u8) ?Decl {
    return binding.member(self.project, .{ .file = container.file, .scope = container.scope }, name);
}

/// A file's own container.
pub fn rootOf(self: *const Typed, file: Project.FileId) Container {
    return .{ .file = file, .scope = self.project.at(file).model.root() };
}

const Outside = struct { built: bool = false, std_files: binding.FileSet = .empty };

fn outside(self: *Typed) Error!*const Outside {
    const found = try self.memo(Outside);
    if (found.built) return found;
    found.built = true;
    found.std_files = try binding.stdFiles(self.gpa, self.project);
    return found;
}

/// Whether `file` is one of std's: a file std's import reaches.
pub fn standard(self: *Typed, file: Project.FileId) Error!bool {
    return (try self.outside()).std_files.contains(@backingInt(file));
}

/// Whether `file` is the program's: every loaded file but std's.
pub fn program(self: *Typed, file: Project.FileId) Error!bool {
    return !try self.standard(file);
}

/// Whether a caller outside the file can name what is declared in `scope`, as Z012 reads the
/// package's surface: `Model.surfaceReachable`, or a container a private declaration holds that
/// a public constant the surface reaches names (`pub const Api = Impl;`). Nothing a test block
/// declares is.
pub fn onSurface(self: *Typed, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    const model = &self.project.at(file).model;
    const tree = &self.project.at(file).file.tree;
    var inner: ?Model.Scope.Id = null;
    var at: ?Model.Scope.Id = scope;
    while (at) |s| : (at = model.scopes[@backingInt(s)].parent) switch (model.scopes[@backingInt(s)].kind) {
        .container => {
            if (inner == null) inner = s;
            const holder = model.containerHolder(model.scopes[@backingInt(s)].node) orelse continue;
            const decl = model.declarations[@backingInt(holder)];
            if (decl.public or decl.exported) continue;
            return self.aliasedOnSurface(file, s);
        },
        // A container a function makes is the function's: off the surface where the function
        // is private, but where a public constant holds it.
        .function => {
            const decl = functionOfScope(model, tree, model.scopes[@backingInt(s)].node) orelse continue;
            if (decl.public or decl.exported) continue;
            return if (inner) |container| self.aliasedOnSurface(file, container) else false;
        },
        // What a test block declares no caller names: a test is no signature, whatever its
        // file exports (shakedown 5987f8b's Clock.zig, a case table's struct written in a test).
        .@"test" => return false,
        else => {},
    };
    return true;
}

fn functionOfScope(model: *const Model, tree: *const Ast, node: Ast.Node.Index) ?Model.Declaration {
    var at = node;
    while (tree.nodeTag(at) != .fn_decl) at = model.parentOf(at) orelse return null;
    const proto = tree.nodeData(at).node_and_node[0];
    for (model.declarations) |decl| if (decl.kind == .function and decl.node == proto) return decl;
    return null;
}

/// The container a public constant declares by spelling, if it declares one.
fn heldContainer(self: *Typed, decl: Decl) Error!?Container {
    return switch (try binding.declared(self.gpa, self.project, decl)) {
        .namespace => |ns| .{ .file = ns.file, .scope = ns.scope },
        else => null,
    };
}

/// Whether a declaration in `scope` of `file` is on the package's public surface for a
/// consumer: on the surface as written, and in a file the exported roots reach through `pub`
/// declarations, or in a container a public alias in one of those files holds. With no root
/// stated nothing is known to be a consumer's: false.
pub fn exportedSurface(self: *Typed, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    if (!try self.onSurface(file, scope)) return false;
    const exported = try self.exportedReach();
    if (exported.files.contains(@backingInt(file))) return true;
    const model = &self.project.at(file).model;
    var at: ?Model.Scope.Id = scope;
    while (at) |s| : (at = model.scopes[@backingInt(s)].parent) {
        if (model.scopes[@backingInt(s)].kind == .container and exported.containers.contains(.{ @backingInt(file), @backingInt(s) })) return true;
    }
    return false;
}

const Exported = struct {
    built: bool = false,
    files: std.AutoHashMapUnmanaged(u32, void) = .empty,
    containers: std.AutoHashMapUnmanaged(struct { u32, u32 }, void) = .empty,
};

fn exportedReach(self: *Typed) Error!*const Exported {
    const exported = try self.memo(Exported);
    if (exported.built) return exported;
    exported.built = true;
    var queue: std.ArrayList(Project.FileId) = .empty;
    for (self.project.sources) |*source| if (source.input.exported) {
        if ((try exported.files.getOrPut(self.gpa, @backingInt(source.id))).found_existing) continue;
        try queue.append(self.gpa, source.id);
    };
    var next: usize = 0;
    while (next < queue.items.len) : (next += 1) {
        const file = queue.items[next];
        const model = &self.project.at(file).model;
        for (model.declarations, 0..) |decl, i| {
            if (decl.kind != .variable or !decl.public or !model.surfaceReachable(decl.scope)) continue;
            const held = (try self.heldContainer(.{ .file = file, .index = @fromBackingInt(@intCast(i)) })) orelse continue;
            if (self.project.at(held.file).model.scopes[@backingInt(held.scope)].kind == .file) {
                if ((try exported.files.getOrPut(self.gpa, @backingInt(held.file))).found_existing) continue;
                try queue.append(self.gpa, held.file);
            } else try exported.containers.put(self.gpa, .{ @backingInt(held.file), @backingInt(held.scope) }, {});
        }
    }
    return exported;
}

/// Whether a public constant the surface reaches holds the container whose scope is `scope`.
pub fn aliasedOnSurface(self: *Typed, file: Project.FileId, scope: Model.Scope.Id) Error!bool {
    const model = &self.project.at(file).model;
    for (model.declarations, 0..) |alias, i| {
        if (!alias.public or alias.kind != .variable or !model.surfaceReachable(alias.scope)) continue;
        const held = (try self.heldContainer(.{ .file = file, .index = @fromBackingInt(@intCast(i)) })) orelse continue;
        if (held.file == file and held.scope == scope) return true;
    }
    return false;
}

/// The parts of a value: each of a choice, or the value itself.
pub fn valueParts(value: *const Value) []const Value {
    if (value.* != .alternatives) return value[0..1];
    return value.alternatives;
}

fn anyOf(a: ?bool, b: ?bool) ?bool {
    if (a == true or b == true) return true;
    if (a == false and b == false) return false;
    return null;
}

fn bothOf(a: ?bool, b: ?bool) ?bool {
    if (a == false or b == false) return false;
    if (a == true and b == true) return true;
    return null;
}

/// The answers a reader gives each part of a value (`valueParts`), joined as one: whether any
/// part is so (`any`), every part (`all`), or what every part agrees on (`agreed`). An unknown
/// part and a part the reader cannot decide (null) decide neither yes nor no.
pub const Join = struct {
    some: ?bool = false,
    every: ?bool = true,
    parts: usize = 0,

    pub fn add(self: *Join, part: Value, answer: ?bool) void {
        const given: ?bool = if (part == .unknown or part == .alternatives) null else answer;
        self.some = anyOf(self.some, given);
        self.every = bothOf(self.every, given);
        self.parts += 1;
    }

    /// Yes where a part is so, no where every part is not, null otherwise.
    pub fn any(self: Join) ?bool {
        return if (self.parts == 0) null else self.some;
    }

    /// No where a part is not so, yes where every part is, null otherwise.
    pub fn all(self: Join) ?bool {
        return if (self.parts == 0) null else self.every;
    }

    /// Yes where every part is so, no where none is, null where they differ or one is unknown.
    pub fn agreed(self: Join) ?bool {
        if (self.all() == true) return true;
        if (self.any() == false) return false;
        return null;
    }
};

/// An integer type's width and sign across the targets of one pointer width.
pub const IntegerType = union(enum) {
    int: struct { bits: u16, signed: bool, wide: ?u16 = null, either: bool = false },
    literal,
    unknown,
};

/// The integer type `value` is, at pointer width `pointer`: `uN`, `iN`, `usize`, `isize`, and
/// C's integers as Zig's C ABI gives them. Where `wide` is set the width is the target's.
pub fn integerType(value: Value, pointer: u16) IntegerType {
    switch (value) {
        .optional, .error_union => |inner| return integerType(inner.*, pointer),
        .primitive => |name| {
            const C = enum { c_char, c_short, c_ushort, c_int, c_uint, c_long, c_ulong, c_longlong, c_ulonglong, comptime_int, usize, isize };
            const named = std.StaticStringMap(C).initComptime(.{
                .{ "c_char", .c_char },             .{ "c_short", .c_short },       .{ "c_ushort", .c_ushort },
                .{ "c_int", .c_int },               .{ "c_uint", .c_uint },         .{ "c_long", .c_long },
                .{ "c_ulong", .c_ulong },           .{ "c_longlong", .c_longlong }, .{ "c_ulonglong", .c_ulonglong },
                .{ "comptime_int", .comptime_int }, .{ "usize", .usize },           .{ "isize", .isize },
            });
            if (named.get(name)) |known| return switch (known) {
                .comptime_int => .literal,
                .usize => .{ .int = .{ .bits = pointer, .signed = false } },
                .isize => .{ .int = .{ .bits = pointer, .signed = true } },
                .c_char => .{ .int = .{ .bits = 8, .signed = true, .either = true } },
                .c_short, .c_ushort => .{ .int = .{ .bits = 16, .signed = known == .c_short } },
                .c_int, .c_uint => .{ .int = .{ .bits = if (pointer == 16) 16 else 32, .signed = known == .c_int } },
                .c_long, .c_ulong => .{ .int = .{ .bits = 32, .signed = known == .c_long, .wide = @max(pointer, 32) } },
                .c_longlong, .c_ulonglong => .{ .int = .{ .bits = 64, .signed = known == .c_longlong } },
            };
            if (name.len < 2 or (name[0] != 'u' and name[0] != 'i')) return .unknown;
            const bits = std.fmt.parseUnsigned(u16, name[1..], 10) catch return .unknown;
            return .{ .int = .{ .bits = bits, .signed = name[0] == 'i' } };
        },
        // One integer type where every build's is the same one.
        .alternatives => |parts| {
            var one: ?IntegerType = null;
            for (parts) |part| {
                const each = integerType(part, pointer);
                if (each == .unknown) return .unknown;
                if (one) |seen| {
                    if (!std.meta.eql(seen, each)) return .unknown;
                } else one = each;
            }
            return one orelse .unknown;
        },
        else => return .unknown,
    }
}

/// The calls a file makes, each by its written form, with its callee bound by spelling or
/// through the receiver's compiled type.
pub const calls = struct {
    pub const Callee = union(enum) {
        function: Decl,
        /// One of these, each known: a method of each container a receiver's compiled
        /// instances give it.
        choice: []const Decl,
        /// It may call any function: why its callee is not known.
        any: Unknown,
    };
    /// Whether a call binds a value as its callee's first parameter.
    pub const Receiver = union(enum) {
        /// It binds none: `f(a)`, `T.f(a)`, `@call`, a call through a function-pointer field.
        none,
        /// `x` of `x.f(a)`, bound as the first parameter.
        bound: Ast.Node.Index,
        /// It may bind one or not: why the holder or its member is not known.
        unknown: Unknown,
    };
    /// What a call passes.
    pub const Args = union(enum) {
        /// In the callee's parameter order, a bound receiver first.
        known: []const Ast.Node.Index,
        /// Why which argument a parameter takes is not known.
        unknown: Unknown,
    };
    pub const Call = struct {
        file: Project.FileId,
        /// The call: `f(a)`'s node, or `@call`'s.
        node: Ast.Node.Index,
        /// What it calls, as written: `f(a)`'s `f`, `@call`'s second argument.
        callee_expr: Ast.Node.Index,
        receiver: Receiver = .none,
        /// What a bound receiver is, as its method was found on it: read once, since a receiver
        /// may be a call of its own (`x.a().b().c()`). Null where the call binds none.
        receiver_value: ?Value = null,
        args: Args,
        /// The arguments as the call writes them, a bound receiver none of them: known whatever
        /// the callee is. Null for an `@call` whose tuple is no literal.
        written: ?[]const Ast.Node.Index,
        /// `@call`'s modifier.
        modifier: ?Ast.Node.Index = null,
        callee: Callee,
    };

    const Bound = struct { receiver: Receiver, value: ?Value = null, callee: Callee };

    /// The call `node` makes, or null where it makes none.
    pub fn at(typed: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!?Call {
        const tree = &typed.project.at(file).file.tree;
        var call_buffer: [1]Ast.Node.Index = undefined;
        if (tree.fullCall(&call_buffer, node)) |call| {
            const fn_expr = call.ast.fn_expr;
            const found = try bind(typed, file, fn_expr);
            const written = try typed.gpa.dupe(Ast.Node.Index, call.ast.params);
            const args: Args = switch (found.receiver) {
                .none => .{ .known = written },
                .bound => |holder| .{ .known = try std.mem.concat(typed.gpa, Ast.Node.Index, &.{ &.{holder}, call.ast.params }) },
                .unknown => |why| .{ .unknown = why },
            };
            return .{ .file = file, .node = node, .callee_expr = fn_expr, .receiver = found.receiver, .receiver_value = found.value, .args = args, .written = written, .callee = found.callee };
        }
        if (!syntax.isBuiltin(tree, node, "@call")) return null;
        var buffer: [2]Ast.Node.Index = undefined;
        const operands = syntax.builtinArgs(tree, node, &buffer);
        if (operands.len != 3) return null;
        // `@call` binds no receiver: a method is named through its type, the value in the tuple.
        const found = try bind(typed, file, operands[1]);
        const callee: Callee = if (found.receiver == .none) found.callee else .{ .any = .unsupported };
        const args = try tupleArgs(typed, tree, operands[2]);
        return .{ .file = file, .node = node, .callee_expr = operands[1], .args = args, .written = if (args == .known) args.known else null, .modifier = operands[0], .callee = callee };
    }

    /// What a tuple handed as a call's arguments passes: a literal's elements, in order.
    fn tupleArgs(typed: *Typed, tree: *const Ast, node: Ast.Node.Index) Error!Args {
        var buffer: [2]Ast.Node.Index = undefined;
        if (tree.fullArrayInit(&buffer, node)) |literal|
            return if (literal.ast.type_expr == .none) .{ .known = try typed.gpa.dupe(Ast.Node.Index, literal.ast.elements) } else .{ .unknown = .unsupported };
        // `.{}` parses as a struct literal: an empty tuple.
        if (tree.fullStructInit(&buffer, node)) |empty|
            return if (empty.ast.type_expr == .none and empty.ast.fields.len == 0) .{ .known = &.{} } else .{ .unknown = .unsupported };
        return .{ .unknown = .unsupported };
    }

    const State = struct { files: std.AutoHashMapUnmanaged(Project.FileId, []const Call) = .empty };

    /// Every call `file` makes, as `at` reads each. Found once.
    pub fn in(typed: *Typed, file: Project.FileId) Error![]const Call {
        const state = try typed.memo(State);
        if (state.files.get(file)) |kept| return kept;
        var found: std.ArrayList(Call) = .empty;
        const tree = &typed.project.at(file).file.tree;
        for (0..tree.nodes.len) |i| {
            if (try at(typed, file, @fromBackingInt(@intCast(i)))) |call| try found.append(typed.gpa, call);
        }
        try state.files.put(typed.gpa, file, found.items);
        return found.items;
    }

    /// The receiver and callee of what `fn_expr` names.
    fn bind(typed: *Typed, file: Project.FileId, fn_expr: Ast.Node.Index) Error!Bound {
        const tree = &typed.project.at(file).file.tree;
        const callee_node = syntax.ungrouped(tree, fn_expr);
        switch (tree.nodeTag(callee_node)) {
            .identifier, .field_access => {},
            // `@field(H, "name")`: the declaration the name spells in `H`, as `H.name` names it;
            // a declaration `@field` reads is never bound to a receiver.
            .builtin_call_two, .builtin_call_two_comma => if (syntax.isBuiltin(tree, callee_node, "@field")) return switch (try typed.reflected(file, callee_node)) {
                .decl => |decl| .{ .receiver = .none, .callee = try calleeOf(typed, decl) },
                .none => .{ .receiver = .none, .callee = .{ .any = .unresolved } },
                .unknown => |why| .{ .receiver = .none, .callee = .{ .any = why } },
            } else return .{ .receiver = .none, .callee = .{ .any = .untyped } },
            // `.init(a)`: the declaration the literal names in the type of the place the call's
            // value is written to (`literalDeclarations`), as `T.init(a)` names it: no receiver.
            .enum_literal => {
                const name = try binding.memberName(typed.gpa, tree.tokenSlice(tree.nodeMainToken(callee_node)));
                const decls = switch (try typed.literalDeclarations(file, callee_node, name)) {
                    .decls => |decls| decls,
                    .unknown => |why| return .{ .receiver = .none, .callee = .{ .any = why } },
                };
                var functions: std.ArrayList(Decl) = .empty;
                if (try calleesOf(typed, decls, &functions)) |why| return .{ .receiver = .none, .callee = .{ .any = why } };
                return .{ .receiver = .none, .callee = switch (functions.items.len) {
                    0 => .{ .any = .unresolved },
                    1 => .{ .function = functions.items[0] },
                    else => .{ .choice = functions.items },
                } };
            },
            else => return .{ .receiver = .none, .callee = .{ .any = .untyped } },
        }
        switch (try binding.definition(typed.gpa, typed.project, file, callee_node)) {
            .decl => |decl| return .{ .receiver = .none, .callee = try calleeOf(typed, decl) },
            .none => return .{ .receiver = .none, .callee = .{ .any = .unresolved } },
            // `std.posix.system.fcntl`: one function in each build's part, a choice of them.
            .unknown => |why| {
                if (why == .unsupported) if (try binding.choiceMembers(typed.gpa, typed.project, file, callee_node)) |each| {
                    var functions: std.ArrayList(Decl) = .empty;
                    if (try calleesOf(typed, each, &functions)) |other| return .{ .receiver = .none, .callee = .{ .any = other } };
                    return .{ .receiver = .none, .callee = switch (functions.items.len) {
                        0 => .{ .any = .unresolved },
                        1 => .{ .function = functions.items[0] },
                        else => .{ .choice = functions.items },
                    } };
                };
                // A member of a value a choice holds (`c.basePoint.mul`, `c` one curve per
                // build): a method of the value's compiled type, as `.typed` reads it.
                if (why != .unsupported) return .{ .receiver = .{ .unknown = why }, .callee = .{ .any = why } };
            },
            .typed => {},
        }
        // `x.f`: a method of `x`'s compiled type, or a function value its field holds.
        const lhs, const name_token = tree.nodeData(callee_node).node_and_token;
        const name = try binding.memberName(typed.gpa, tree.tokenSlice(name_token));
        const holder = try typed.resolve(file, lhs);
        if (holder == .unknown) return .{ .receiver = .{ .unknown = holder.unknown }, .callee = .{ .any = holder.unknown } };
        var containers: std.ArrayList(Container) = .empty;
        try typed.containersOf(holder, &containers);
        if (containers.items.len == 0) return .{ .receiver = .{ .unknown = .untyped }, .callee = .{ .any = .untyped } };
        var methods: std.ArrayList(Decl) = .empty;
        var fields = false;
        for (containers.items) |c| {
            const decl = typed.member(c, name) orelse {
                if (try typed.refuses(.{ .instance = c }, name, false)) continue;
                return .{ .receiver = .{ .unknown = .unresolved }, .callee = .{ .any = .unresolved } };
            };
            const record = typed.project.at(decl.file).model.declarations[@backingInt(decl.index)];
            if (record.kind == .function) {
                for (methods.items) |seen| {
                    if (std.meta.eql(seen, decl)) break;
                } else try methods.append(typed.gpa, decl);
            } else fields = true;
        }
        if (!fields and methods.items.len == 0) return .{ .receiver = .{ .unknown = typed.refusal() }, .callee = .{ .any = typed.refusal() } };
        if (fields and methods.items.len > 0) return .{ .receiver = .{ .unknown = .unsupported }, .callee = .{ .any = .unsupported } };
        // A function value a field holds: called with no receiver, its callee erased.
        if (fields) return .{ .receiver = .none, .callee = .{ .any = .erased_callee } };
        if (methods.items.len == 1) return .{ .receiver = .{ .bound = lhs }, .value = holder, .callee = .{ .function = methods.items[0] } };
        return .{ .receiver = .{ .bound = lhs }, .value = holder, .callee = .{ .choice = methods.items } };
    }

    /// What calling the declaration `decl` calls: the function an alias chain ends at, or the
    /// choice of each build's where a step is a member of a per-build choice (`pub const errno =
    /// system.errno;`); a function value a `var`, a parameter, a capture or a field holds is
    /// erased.
    fn calleeOf(typed: *Typed, decl: Decl) Error!Callee {
        const ends = switch (try typed.origins(decl)) {
            .decls => |decls| decls,
            .unknown => |why| return .{ .any = why },
        };
        if (ends.len == 0) return .{ .any = .unresolved };
        for (ends) |end| switch (typed.project.at(end.file).model.declarations[@backingInt(end.index)].kind) {
            .function => {},
            .variable, .parameter, .capture, .field => return .{ .any = .erased_callee },
        };
        return if (ends.len == 1) .{ .function = ends[0] } else .{ .choice = ends };
    }

    /// The functions `decls` call, each once, into `functions`; the first unknown, where one is.
    fn calleesOf(typed: *Typed, decls: []const Decl, functions: *std.ArrayList(Decl)) Error!?Unknown {
        for (decls) |decl| {
            const each: []const Decl = switch (try calleeOf(typed, decl)) {
                .function => |function| &.{function},
                .choice => |choice| choice,
                .any => |why| return why,
            };
            for (each) |function| {
                for (functions.items) |seen| {
                    if (std.meta.eql(seen, function)) break;
                } else try functions.append(typed.gpa, function);
            }
        }
        return null;
    }
};

/// One step of a place's path (`pathOf`), from the place in toward its root.
pub const Step = struct {
    node: Ast.Node.Index,
    kind: enum { field, index, slice, unwrap, deref, root },
    /// A member's holder's value (`field`).
    holder: ?Value = null,
    /// A member's holder, the expression it is read on (`field`).
    receiver: ?Ast.Node.Index = null,
    /// A member's name (`field`); null for `@field` with a name it computes.
    name: ?[]const u8 = null,
    /// The index an element is read at (`index`).
    index: ?Ast.Node.Index = null,
    /// Whether reaching this step's place from the one below crosses a pointer.
    crosses: bool = false,
};

/// The places a place expression names, from itself in to the root it starts at.
pub const Path = struct {
    /// The place first, the root last (`.root`).
    steps: []const Step,
    /// The declaration the root names; none where the path starts at a value of its own.
    root: Named,
};

fn pointing(value: Value) bool {
    return switch (value) {
        .pointer => true,
        .instance, .container, .primitive, .function, .array, .optional, .error_union, .error_set => false,
        .unknown, .alternatives => true,
    };
}

/// Whether `name` on a pointer `value` is a slice's own `len` or `ptr`.
fn header(name: []const u8, value: Value) bool {
    if (!std.mem.eql(u8, name, "len") and !std.mem.eql(u8, name, "ptr")) return false;
    return value == .pointer and value.pointer.size == .slice;
}

/// The member read `node` is: `x.f`, or `@field(x, name)`. Null for any other node.
pub fn memberRead(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!?Step {
    const tree = &self.project.at(file).file.tree;
    if (tree.nodeTag(node) == .field_access) {
        const holder = tree.nodeData(node).node_and_token[0];
        const value = try self.resolve(file, holder);
        const name = try binding.memberName(self.gpa, tree.tokenSlice(tree.nodeData(node).node_and_token[1]));
        return .{ .node = node, .kind = .field, .holder = value, .receiver = holder, .name = name, .crosses = pointing(value) and !header(name, value) };
    }
    if (!syntax.isBuiltin(tree, node, "@field")) return null;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 2) return null;
    const value = try self.resolve(file, args[0]);
    const name: ?[]const u8 = switch (try self.fieldName(file, args[1])) {
        .name => |spelled| spelled,
        .each_of, .names, .computed => null,
    };
    return .{ .node = node, .kind = .field, .holder = value, .receiver = args[0], .name = name, .crosses = pointing(value) and !header(name orelse "", value) };
}

/// The path of the place `node` names, through parentheses, member reads, `@field`, elements,
/// slices, `.?` and `.*`, to the expression it starts at.
pub fn pathOf(self: *Typed, file: Project.FileId, node: Ast.Node.Index) Error!Path {
    const tree = &self.project.at(file).file.tree;
    var steps: std.ArrayList(Step) = .empty;
    var at = node;
    while (true) switch (tree.nodeTag(at)) {
        .grouped_expression => at = tree.nodeData(at).node_and_token[0],
        .array_access => {
            const holder, const index = tree.nodeData(at).node_and_node;
            try steps.append(self.gpa, .{ .node = at, .kind = .index, .index = index, .crosses = pointing(try self.resolve(file, holder)) });
            at = holder;
        },
        .slice_open, .slice, .slice_sentinel => {
            const holder = tree.fullSlice(at).?.ast.sliced; // unreachable: the tag is a slice's
            try steps.append(self.gpa, .{ .node = at, .kind = .slice, .crosses = pointing(try self.resolve(file, holder)) });
            at = holder;
        },
        .unwrap_optional => {
            try steps.append(self.gpa, .{ .node = at, .kind = .unwrap });
            at = tree.nodeData(at).node_and_token[0];
        },
        .deref => {
            try steps.append(self.gpa, .{ .node = at, .kind = .deref, .crosses = true });
            at = tree.nodeData(at).node;
        },
        else => {
            if (try self.memberRead(file, at)) |step| {
                try steps.append(self.gpa, step);
                at = step.receiver.?; // unreachable: a member's step has its holder
                continue;
            }
            try steps.append(self.gpa, .{ .node = at, .kind = .root });
            const root: Named = if (tree.nodeTag(at) == .identifier and syntax.discard(tree, at)) .none else switch (tree.nodeTag(at)) {
                .identifier => try self.definition(file, at),
                else => .none,
            };
            return .{ .steps = steps.items, .root = root };
        },
    };
}

/// Whether two members of `holder` with different names lie apart in memory: a slice's two words
/// and a struct's two fields do, a union's fields share theirs. Null where `holder` is not known
/// to be one of these.
fn apart(self: *Typed, holder: Value, x: []const u8, y: []const u8) Error!?bool {
    if (languageMember(holder, x, false) == true and languageMember(holder, y, false) == true) return true;
    var held: std.ArrayList(Container) = .empty;
    try self.containersOf(holder, &held);
    if (held.items.len != 1) return null;
    return self.kindOf(held.items[0]) == .keyword_struct;
}

/// Whether `a` and `b` name the same place: one root declaration, and step by step the same
/// field name (on one path from one declaration, one field of one type), the same index (one
/// literal's value, or one name that does not change), `.?` and `.*` alike. What is not shown
/// either way is unknown.
pub fn samePlace(self: *Typed, file: Project.FileId, a: Ast.Node.Index, b: Ast.Node.Index) Error!Is {
    const left = try self.pathOf(file, a);
    const right = try self.pathOf(file, b);
    var crosses = false;
    for (left.steps) |step| crosses = crosses or step.crosses;
    for (right.steps) |step| crosses = crosses or step.crosses;
    const differ: Is = if (crosses) .{ .unknown = .unsupported } else .no;
    const left_root = switch (left.root) {
        .decl => |d| d,
        .none => return .{ .unknown = .unsupported },
        .unknown => |why| return .{ .unknown = why },
    };
    const right_root = switch (right.root) {
        .decl => |d| d,
        .none => return .{ .unknown = .unsupported },
        .unknown => |why| return .{ .unknown = why },
    };
    if (!std.meta.eql(left_root, right_root)) return differ;
    if (left.steps.len != right.steps.len) return differ;
    var verdict: Is = .yes;
    var k = left.steps.len - 1;
    while (k > 0) {
        k -= 1;
        const x = left.steps[k];
        const y = right.steps[k];
        if (x.kind != y.kind) return differ;
        switch (x.kind) {
            .root, .unwrap, .deref => {},
            .slice => verdict = .{ .unknown = .unsupported },
            .field => {
                const x_name = x.name orelse return .{ .unknown = .unsupported };
                const y_name = y.name orelse return .{ .unknown = .unsupported };
                // One field name on the same path from one declaration: one field of one type,
                // whatever that type is.
                if (std.mem.eql(u8, x_name, y_name)) continue;
                if (!(try self.apart(x.holder.?, x_name, y_name) orelse return .{ .unknown = .unresolved })) return .{ .unknown = .unsupported };
                if (crosses) return differ;
                return .no;
            },
            .index => switch (try self.sameIndex(file, x.index.?, y.index.?)) {
                .yes => {},
                .no => return differ,
                .unknown => |why| verdict = .{ .unknown = why },
            },
        }
    }
    return verdict;
}

/// Whether two indexes are one value: two integer literals' values, or one parameter or
/// constant named by both; unknown otherwise.
fn sameIndex(self: *Typed, file: Project.FileId, a: Ast.Node.Index, b: Ast.Node.Index) Error!Is {
    const tree = &self.project.at(file).file.tree;
    const x = syntax.ungrouped(tree, a);
    const y = syntax.ungrouped(tree, b);
    if (tree.nodeTag(x) == .number_literal and tree.nodeTag(y) == .number_literal) {
        const left = std.zig.parseNumberLiteral(tree.tokenSlice(tree.nodeMainToken(x)));
        const right = std.zig.parseNumberLiteral(tree.tokenSlice(tree.nodeMainToken(y)));
        if (left == .int and right == .int) return if (left.int == right.int) .yes else .no;
        return .{ .unknown = .unsupported };
    }
    const left = switch (try self.definition(file, x)) {
        .decl => |d| d,
        .none => return .{ .unknown = .unsupported },
        .unknown => |why| return .{ .unknown = why },
    };
    const right = switch (try self.definition(file, y)) {
        .decl => |d| d,
        .none => return .{ .unknown = .unsupported },
        .unknown => |why| return .{ .unknown = why },
    };
    if (!std.meta.eql(left, right)) return .{ .unknown = .unsupported };
    const record = self.project.at(left.file).model.declarations[@backingInt(left.index)];
    return switch (record.kind) {
        .parameter => .yes,
        .variable => blk: {
            const declaring = &self.project.at(left.file).file.tree;
            const variable = declaring.fullVarDecl(record.node) orelse break :blk .{ .unknown = .unsupported };
            break :blk if (declaring.tokenTag(variable.ast.mut_token) == .keyword_const) .yes else .{ .unknown = .unsupported };
        },
        else => .{ .unknown = .unsupported },
    };
}

const testing = std.testing;

/// The node of the member access `text` spells in `file`, the first one.
fn accessNode(project: *const Project, file: Project.FileId, text: []const u8) Ast.Node.Index {
    const tree = &project.at(file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .field_access) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const span = tree.nodeToSpan(node);
        if (std.mem.eql(u8, tree.source[span.start..span.end], text)) return node;
    }
    unreachable; // unreachable: each test names an access its source writes
}

fn declName(project: *const Project, decl: Decl) []const u8 {
    return project.at(decl.file).model.declarations[@backingInt(decl.index)].name;
}

test "with written types, a member of a parameter, a field or a variable the compilation never typed names the written container's declaration; compiled alone it is not reached" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes =
        \\const Inner = @import("inner.zig");
        \\const sized = Inner.size;
        \\const Box = struct {
        \\    n: u32,
        \\    inner: Inner,
        \\    fn get(self: *const Box) u32 {
        \\        return self.n;
        \\    }
        \\    fn total(self: *Box, other: anytype, items: []Inner) u32 {
        \\        const made: Inner = .{};
        \\        _ = other.size;
        \\        _ = items.len;
        \\        return self.inner.size() + self.get() + made.size();
        \\    }
        \\};
        \\
        },
        .{ .name = "inner.zig", .bytes = "pub fn size(_: @This()) u32 {\n    return 1;\n}\n" },
    }, &.{.{ .from = 0, .spelling = "inner.zig", .target = 1 }}, .{});
    defer project.deinit();
    const root = project.sources[0].id;

    var compiled_only: Typed = .{ .project = &project, .gpa = a };
    defer compiled_only.deinit();
    try testing.expectEqual(Unknown.not_reached, (try compiled_only.definition(root, accessNode(&project, root, "self.get"))).unknown);

    var written: Typed = .{ .project = &project, .gpa = a, .types = .compiled_or_written };
    defer written.deinit();
    const get = try written.definitionSourced(root, accessNode(&project, root, "self.get"));
    try testing.expect(get.written);
    try testing.expectEqualStrings("get", declName(&project, get.named.decl));
    try testing.expectEqualStrings("n", declName(&project, (try written.definition(root, accessNode(&project, root, "self.n"))).decl));
    // Through a field's written type, a file's own container.
    const size = (try written.definition(root, accessNode(&project, root, "self.inner.size"))).decl;
    try testing.expectEqualStrings("size", declName(&project, size));
    try testing.expectEqual(project.sources[1].id, size.file);
    try testing.expectEqualStrings("size", declName(&project, (try written.definition(root, accessNode(&project, root, "made.size"))).decl));
    // `anytype` writes no type, and a slice holds no container: never a guess.
    try testing.expect((try written.definition(root, accessNode(&project, root, "other.size"))) == .unknown);
    try testing.expect((try written.definition(root, accessNode(&project, root, "items.len"))) != .decl);
    // A name bound by spelling reads no type.
    try testing.expect(!(try written.definitionSourced(root, accessNode(&project, root, "Inner.size"))).written);
}
test "a slice's len and ptr and an array's len are the language's, whatever the element declares; a pointer to one reads its member" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{.{ .name = "root.zig", .bytes =
        \\const Item = struct {
        \\    len: u32,
        \\    ptr: u32,
        \\};
        \\const Either = union {
        \\    len: u32,
        \\    ptr: u32,
        \\};
        \\const both = .{ Item, Either };
        \\
    }}, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    var typed: Typed = .{ .project = &project, .gpa = a };
    defer typed.deinit();
    const item: Value = .{ .instance = (try typed.resolve(root, identifierNode(&project, root, "Item"))).container };
    const either: Value = .{ .instance = (try typed.resolve(root, identifierNode(&project, root, "Either"))).container };
    const slice: Value = .{ .pointer = .{ .child = &item, .size = .slice } };
    const array: Value = .{ .array = &item };

    // The language's: no declaration, also through a pointer to one.
    for ([_]Value{ slice, .{ .pointer = .{ .child = &slice, .size = .one } }, array, .{ .pointer = .{ .child = &array, .size = .one } } }) |holder| {
        try testing.expect(try typed.memberDecl(holder, "len") == .none);
    }
    try testing.expect(try typed.memberDecl(slice, "ptr") == .none);
    // A pointer to an array has its `ptr`, a many-item pointer to its elements, whichever of
    // several arrays a build points it at.
    const wide: Value = .{ .primitive = "u32" };
    const wides: Value = .{ .array = &wide };
    const arrays: Value = .{ .alternatives = &.{ array, wides } };
    try testing.expect(try typed.memberDecl(.{ .pointer = .{ .child = &array, .size = .one } }, "ptr") == .none);
    const start = try typed.memberOf(.{ .pointer = .{ .child = &array, .size = .one } }, "ptr", 0);
    try testing.expect(same(start, .{ .pointer = .{ .child = &item, .size = .many } }));
    const starts = try typed.memberOf(.{ .pointer = .{ .child = &arrays, .size = .one } }, "ptr", 0);
    try testing.expectEqual(2, valueParts(&starts).len);
    for (valueParts(&starts)) |part| try testing.expectEqual(Size.many, part.pointer.size);
    try testing.expect(try typed.memberOf(array, "ptr", 0) == .unknown);
    // Zig refuses these: no declaration is named.
    try testing.expect(try typed.memberDecl(array, "ptr") == .unknown);
    try testing.expect(try typed.memberDecl(.{ .pointer = .{ .child = &item, .size = .many } }, "len") == .unknown);
    // The container's own, by value and through a pointer to one or C's.
    for ([_]Value{ item, .{ .pointer = .{ .child = &item, .size = .one } }, .{ .pointer = .{ .child = &item, .size = .c } } }) |holder| {
        try testing.expectEqualStrings("len", declName(&project, (try typed.memberDecl(holder, "len")).decl));
    }
    // A choice is what each of its parts is, and unknown where they differ.
    try testing.expect(try typed.memberDecl(.{ .alternatives = &.{ slice, array } }, "len") == .none);
    try testing.expect(try typed.memberDecl(.{ .alternatives = &.{ slice, item } }, "len") == .unknown);

    // A slice's two words are apart, as a struct's two fields are; a union's share its memory.
    try testing.expectEqual(true, try typed.apart(slice, "len", "ptr"));
    try testing.expectEqual(true, try typed.apart(item, "len", "ptr"));
    try testing.expectEqual(false, try typed.apart(either, "len", "ptr"));
    try testing.expectEqual(null, try typed.apart(.{ .alternatives = &.{ item, either } }, "len", "ptr"));
}

test "an editor's reader reads a file AstGen refuses from its tree: a member through a written type resolves beside an unused local; a rule's reader refuses the file" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{.{ .name = "root.zig", .bytes =
        \\const Box = struct {
        \\    n: u32,
        \\    fn get(self: *const Box) u32 {
        \\        const unused = 1;
        \\        return self.n;
        \\    }
        \\};
        \\
    }}, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    // `unused` is AstGen's error: text an editor holds while it is written.
    try testing.expectEqual(.invalid_lowering, project.at(root).file.status);

    var rule_reader: Typed = .{ .project = &project, .gpa = a };
    defer rule_reader.deinit();
    try testing.expectEqual(Unknown.invalid_front_end, (try rule_reader.definition(root, accessNode(&project, root, "self.n"))).unknown);

    var editor: Typed = .{ .project = &project, .gpa = a, .types = .compiled_or_written };
    defer editor.deinit();
    const n = try editor.definitionSourced(root, accessNode(&project, root, "self.n"));
    try testing.expect(n.written);
    try testing.expectEqualStrings("n", declName(&project, n.named.decl));
}

test "a method call's receiver is read once, for its result and for a parameter's place, so a chain of calls costs each link once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{.{ .name = "root.zig", .bytes =
        \\const Mode = enum { slow, fast };
        \\const Box = struct {
        \\    fn get(self: *const Box) u32 {
        \\        _ = self;
        \\        return 1;
        \\    }
        \\    fn put(self: *const Box, mode: Mode) void {
        \\        _ = self;
        \\        _ = mode;
        \\    }
        \\};
        \\fn use(box: *const Box) u32 {
        \\    box.put(.slow);
        \\    return box.get();
        \\}
        \\
    }}, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    // `box` takes the type its parameter writes, counted each time it is read.
    var result: Typed = .{ .project = &project, .gpa = a, .types = .compiled_or_written };
    defer result.deinit();
    _ = try result.resolve(root, nodeSpelled(&project, root, .call_one, "box.get()"));
    try testing.expectEqual(@as(usize, 1), result.written_reads);
    // The place `.slow` is written to: `box`, then `mode`.
    var place: Typed = .{ .project = &project, .gpa = a, .types = .compiled_or_written };
    defer place.deinit();
    const mode = try place.placeType(root, nodeSpelled(&project, root, .enum_literal, ".slow"));
    try testing.expectEqual(@as(?std.zig.Token.Tag, .keyword_enum), place.kindOf(mode.instance));
    try testing.expectEqual(@as(usize, 2), place.written_reads);
}

/// The first node tagged `tag` whose source is `text`.
fn nodeSpelled(project: *const Project, file: Project.FileId, tag: Ast.Node.Tag, text: []const u8) Ast.Node.Index {
    const tree = &project.at(file).file.tree;
    for (tree.nodes.items(.tag), 0..) |each, i| {
        if (each != tag) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const span = tree.nodeToSpan(node);
        if (std.mem.eql(u8, tree.source[span.start..span.end], text)) return node;
    }
    unreachable; // unreachable: each test names a node its source writes
}

test "with written types, a literal initializing a variable the compilation never typed is of the type the variable writes; compiled alone it is untyped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{.{ .name = "root.zig", .bytes =
        \\const Mode = enum { slow, fast };
        \\const Point = struct { x: u32, y: u32 };
        \\fn use() void {
        \\    const m: Mode = .slow;
        \\    var p: Point = .{ .x = 1, .y = 2 };
        \\    const inferred = .fast;
        \\    _ = .{ m, &p, inferred };
        \\}
        \\
    }}, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    const slow = nodeSpelled(&project, root, .enum_literal, ".slow");
    const point = nodeSpelled(&project, root, .struct_init_dot_two, ".{ .x = 1, .y = 2 }");

    // A rule's reader: no compilation typed `m` or `p`, so their places are not typed.
    var compiled_only: Typed = .{ .project = &project, .gpa = a };
    defer compiled_only.deinit();
    try testing.expect((try compiled_only.placeType(root, slow)) == .unknown);
    try testing.expect((try compiled_only.placeType(root, point)) == .unknown);

    var written: Typed = .{ .project = &project, .gpa = a, .types = .compiled_or_written };
    defer written.deinit();
    const mode = try written.placeType(root, slow);
    try testing.expect(mode == .instance);
    try testing.expectEqual(@as(?std.zig.Token.Tag, .keyword_enum), written.kindOf(mode.instance));
    const point_type = try written.placeType(root, point);
    try testing.expect(point_type == .instance);
    const held = point_type.instance;
    const tree = &project.at(root).file.tree;
    const span = tree.nodeToSpan(project.at(root).model.scopes[@backingInt(held.scope)].node);
    try testing.expectEqualStrings("struct { x: u32, y: u32 }", tree.source[span.start..span.end]);
    try testing.expectEqual(@as(usize, 2), written.written_reads);
    // A variable that writes no type has none to take.
    try testing.expect((try written.placeType(root, nodeSpelled(&project, root, .enum_literal, ".fast"))) == .unknown);
}

/// The node of the first identifier `name` that is no declaration's own name.
fn identifierNode(project: *const Project, file: Project.FileId, name: []const u8) Ast.Node.Index {
    const tree = &project.at(file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .identifier) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        if (std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), name)) return node;
    }
    unreachable; // unreachable: each test names an identifier its source writes
}

test "a file AstGen refuses reads no compiled type, though a root holds its function: no compilation was built from its text" {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var compiled = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer compiled.deinit();
    // The sample's lines: `first`, at 5, is held, its `n` a `usize`. The second text is the
    // first with an unused local after it, on the same lines.
    const lowers = "// s\nconst other = @import(\"o.zig\");\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; }\n    pub fn second() usize { return marker; }\n};\nconst marker: usize = 1;\n";
    const refused = "// s\nconst other = @import(\"o.zig\");\npub const List = struct {\n    len: usize,\n    pub fn first(n: usize) usize { return n + marker; }\n    pub fn second() usize { const unused = 1; return marker; }\n};\nconst marker: usize = 1;\n";
    for ([_][]const u8{ lowers, refused }) |text| {
        var project = try Project.init(gpa, &.{ .{ .name = "src/s.zig", .bytes = text }, .{ .name = "src/o.zig", .bytes = "// o\n" } }, &.{.{ .from = 0, .target = 1, .spelling = "o.zig" }}, .{});
        defer project.deinit();
        const file = project.sources[0].id;
        var editor: Typed = .{ .project = &project, .gpa = a, .compiled = &.{&compiled}, .types = .compiled_or_written };
        defer editor.deinit();
        const n = try editor.resolve(file, identifierNode(&project, file, "n"));
        if (text.ptr == lowers.ptr) {
            try testing.expectEqual(.parsed, project.at(file).file.status);
            try testing.expectEqualStrings("usize", n.primitive);
        } else {
            try testing.expectEqual(.invalid_lowering, project.at(file).file.status);
            try testing.expect(n == .unknown);
        }
    }
}
