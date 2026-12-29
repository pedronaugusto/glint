//! What the compilation (`Compiled.zig`) answers, in glint's own terms: the types the compiler
//! gave a function's locals and parameters, in each instance of it it compiled. The AST binds
//! the name (Model); the compilation types it. A local of a function no compiled root holds is
//! not reached. The run reads these answers as its types (`Typed.zig`); nothing here names it.
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("../Model.zig");
const Project = @import("../Project.zig");
const Compiled = @import("../Compiled.zig");
const File = @import("../File.zig");
const binding = @import("../binding.zig");
const syntax = @import("../syntax.zig");

/// A type as the compilation gives it: a primitive, a pointer to one of these, an array, an
/// optional or an error union of one (by its payload: an error union's error set is not read),
/// or a container the program declares (a file's own structure, or one declared on its line).
pub const Type = union(enum) {
    primitive: []const u8,
    pointer: struct { size: std.lang.Type.Pointer.Size, child: *const Type },
    array: *const Type,
    optional: *const Type,
    error_union: *const Type,
    /// An error set, by the name the compilation gives it: `anyerror`, or `error{A,B}` with its
    /// errors in Zig's own order, one name for one set whatever declaration names it. An inferred
    /// set the compilation left as `anyerror` has its function's name for it (`@typeInfo(...)`):
    /// which errors it holds is not known.
    error_set: []const u8,
    container: struct { file: Project.FileId, scope: Model.Scope.Id },
    /// A type function's instance (`Checked(u32)`): the container its function returns, which
    /// alone would lose the arguments it was made with, and the compilation's own entry for it,
    /// whose members' and methods' types `member` and `result` answer with those arguments.
    instance: Instance,
};

pub const Instance = struct {
    file: Project.FileId,
    scope: Model.Scope.Id,
    compiled: *const Compiled,
    entry: u32,
};

/// The type the compilation gives `of`'s field `name`, read with its arguments, a container the
/// field writes in place among them (`written`); null where it has no such field or its type is
/// not read from the compilation yet.
pub fn member(gpa: std.mem.Allocator, project: *const Project, of: Instance, name: []const u8) error{OutOfMemory}!?Type {
    const t = of.compiled.member(of.entry, name) orelse return null;
    return declarationType(gpa, project, of, name, .field, t);
}

/// The type `of`'s function `name` returns, as the compilation gives it, read with its
/// arguments; null where it has no such function or its result's type is not read yet.
pub fn result(gpa: std.mem.Allocator, project: *const Project, of: Instance, name: []const u8) error{OutOfMemory}!?Type {
    const t = of.compiled.result(of.entry, name) orelse return null;
    return declarationType(gpa, project, of, name, .result, t);
}

/// The type `t` the compilation gives `of`'s declaration `name`, read through the type expression
/// the source writes for it, where it writes one.
fn declarationType(gpa: std.mem.Allocator, project: *const Project, of: Instance, name: []const u8, as: Of, t: u32) error{OutOfMemory}!?Type {
    const node = writtenNode(project, of.file, of.scope, name, as) orelse return typeOf(gpa, project, of.compiled, t, 0);
    return written(gpa, project, of.compiled, t, of.file, node, 0);
}

/// The type of the parameter at `position` (a bound receiver first) of `of`'s function `name`,
/// read with the instance's arguments; null where it declares none or its type is not read yet.
pub fn parameterOf(gpa: std.mem.Allocator, project: *const Project, of: Instance, name: []const u8, position: usize) error{OutOfMemory}!?Type {
    const t = of.compiled.parameterType(of.entry, name, position) orelse return null;
    return typeOf(gpa, project, of.compiled, t, 0);
}

/// The result of the generic function `function` a call makes (`errors`: the error set of its
/// error union), by the instances the compilation made of it that the call may be: those of
/// the instance `made`, where the call binds one as the receiver (its first parameter `made` or
/// a pointer to it), whose compile-time parameters hold the enumerators the call names by enum
/// literal (`literals`, by parameter position, a bound receiver first; null where an argument is
/// no literal). A reached call's instance is among them. The type every root and every such
/// instance gives; null where none is, two differ, or one is not read yet.
pub fn resultPicked(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, function: binding.Decl, made: ?Instance, literals: []const ?[]const u8, errors: bool) error{OutOfMemory}!?Type {
    if (!answerable(project, compiled)) return null;
    const source = project.at(function.file);
    const tree = &source.file.tree;
    const record = source.model.declarations[@backingInt(function.index)];
    const line = lineOf(source.file, tree.firstToken(record.node));
    var found: ?Type = null;
    for (compiled) |c| {
        if (made) |instance| if (instance.compiled != c) continue;
        const compiled_file = (try compiledFile(project, c, source.id)) orelse continue;
        if (c.unsure.contains(.{ .file = compiled_file, .line = line })) return null;
        const held = c.functions.getPtr(.{ .file = compiled_file, .line = line }) orelse continue;
        const e = c.dwarf.entries.slice();
        instances: for (held.origins.items) |instance| {
            if (e.items(.kind)[instance] != .subprogram) continue;
            if (made) |receiver| {
                const self_parameter = c.parameterAt(instance, 0) orelse continue :instances;
                const self_type = c.entry(e.items(.type)[self_parameter]) orelse continue :instances;
                if (c.strip(self_type, true) != receiver.entry) continue :instances;
            }
            for (literals, 0..) |literal, position| {
                const spelled = literal orelse continue;
                const parameter = c.parameterAt(instance, position) orelse continue :instances;
                if (!e.items(.comptime_known)[parameter]) continue :instances;
                const value = e.items(.const_value)[parameter] orelse continue :instances;
                const ty = c.entry(e.items(.type)[parameter]) orelse continue :instances;
                const wanted = c.enumeratorValue(ty, spelled) orelse continue :instances;
                if (wanted != value) continue :instances;
            }
            // The generic function's own entry, no instance: no code, and its result Zig's
            // `anytype`, which no instance returns.
            const generic = !e.items(.code)[instance];
            const returned = c.entry(e.items(.type)[instance]) orelse if (generic) continue else return null;
            if (generic and e.items(.kind)[returned] == .base and std.mem.eql(u8, e.items(.name)[returned], "anytype")) continue;
            const answered = (try typeOf(gpa, project, c, if (errors) errorsOf(c, returned) orelse return null else returned, 0)) orelse return null;
            if (found) |seen| {
                if (!same(seen, answered)) return null;
            } else found = answered;
        }
    }
    return found;
}

/// The error set of the error union `of`'s function `name` returns, read with its arguments;
/// null where it returns none or its type is not read yet.
pub fn resultErrors(gpa: std.mem.Allocator, project: *const Project, of: Instance, name: []const u8) error{OutOfMemory}!?Type {
    const t = errorsOf(of.compiled, of.compiled.result(of.entry, name) orelse return null) orelse return null;
    return typeOf(gpa, project, of.compiled, t, 0);
}

/// The error set member of the error union `ty`; null where `ty` is none.
fn errorsOf(c: *const Compiled, ty: u32) ?u32 {
    const union_type = c.strip(ty, false);
    if (c.dwarf.entries.items(.kind)[union_type] == .enumeration) return null;
    return c.member(union_type, "error");
}

/// What the compilation gives a declaration of a written container (not a type function's,
/// whose every instance has its own: `member`, `result`): a field's type, a function's result,
/// a `const` or `var`'s type, or the error set of the error union a function returns.
pub const Of = enum { field, result, global, result_errors };

/// The types the compiled roots give the declaration `name` of the container `scope` of `file`,
/// as `of` asks: the one every root that answers it gives, or each root's instance of one type
/// function's container (the program's and its tests' compilations each make their own entry of
/// `Atomic(u32)`), each once. Null where no root is given, none answers, or two give different
/// types.
pub fn declaredType(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, file: Project.FileId, scope: Model.Scope.Id, name: []const u8, of: Of) error{OutOfMemory}!?[]const Type {
    if (!answerable(project, compiled)) return null;
    var found: std.ArrayList(Type) = .empty;
    for (compiled) |c| {
        const container = (try entryOf(gpa, project, c, file, scope)) orelse continue;
        const t = switch (of) {
            .field => c.member(container, name),
            .result => c.result(container, name),
            // The error set of the error union the function returns.
            .result_errors => errorsOf(c, c.result(container, name) orelse continue),
            .global => global: {
                const decl = c.declaration(container, name) orelse break :global null;
                const e = c.dwarf.entries.slice();
                switch (e.items(.kind)[decl]) {
                    .variable, .constant => {},
                    else => break :global null,
                }
                break :global c.dwarf.at(e.items(.type)[decl]);
            },
        } orelse continue;
        const answered = (if (writtenNode(project, file, scope, name, of)) |node| try written(gpa, project, c, t, file, node, 0) else try typeOf(gpa, project, c, t, 0)) orelse return null;
        for (found.items) |seen| {
            if (same(seen, answered)) break;
            if (!kin(seen, answered)) return null;
        } else try found.append(gpa, answered);
    }
    return if (found.items.len == 0) null else found.items;
}

/// The type `ty` read through the type expression `node` the source writes for it, where
/// `typeOf` places none: a container written in place (`kind: enum { a, b }`, a result's
/// `Error!union(enum) { ... }`), which Zig names (`Holder__enum_N`) with a file and no line, is
/// the container written at `node` with the compilation's entry, through an optional, an error
/// union (an inferred error set writes none) and an array written around it. Null where `node`
/// writes no such container.
fn written(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, file: Project.FileId, node: Ast.Node.Index, depth: u8) error{OutOfMemory}!?Type {
    if (depth > 16) return null;
    if (try typeOf(gpa, project, c, ty, depth)) |t| return t;
    const source = project.at(file);
    const tree = &source.file.tree;
    const at = syntax.ungrouped(tree, node);
    const stripped = c.strip(ty, false);
    const e = c.dwarf.entries.slice();
    switch (e.items(.kind)[stripped]) {
        .structure, .@"union", .enumeration => {},
        // `[N]T`: its element read through the element type written.
        .array => {
            const array = tree.fullArrayType(at) orelse return null;
            const element = c.entry(e.items(.type)[stripped]) orelse return null;
            const t = (try written(gpa, project, c, element, file, array.ast.elem_type, depth + 1)) orelse return null;
            return .{ .array = try boxed(gpa, t) };
        },
        else => return null,
    }
    const name = e.items(.name)[stripped];
    if (std.mem.startsWith(u8, name, "?")) {
        if (tree.nodeTag(at) != .optional_type) return null;
        const inner = c.member(stripped, "?") orelse return null;
        const t = (try written(gpa, project, c, inner, file, tree.nodeData(at).node, depth + 1)) orelse return null;
        return .{ .optional = try boxed(gpa, t) };
    }
    // An error union is a union named `E!T`; an error set an enumeration.
    if (e.items(.kind)[stripped] != .enumeration and namesErrorUnion(name)) {
        const inner = c.member(stripped, "value") orelse return null;
        const payload = if (tree.nodeTag(at) == .error_union) tree.nodeData(at).node_and_node[1] else at;
        const t = (try written(gpa, project, c, inner, file, payload, depth + 1)) orelse return null;
        return .{ .error_union = try boxed(gpa, t) };
    }
    if (c.placeOf(stripped) != null) return null;
    // The written container, with the compilation's entry for it (`Type.instance`): placed
    // nowhere, its members are read from that entry.
    for (source.model.scopes, 0..) |s, i| {
        if (s.kind == .container and s.node == at) return .{ .instance = .{ .file = file, .scope = @fromBackingInt(@intCast(i)), .compiled = c, .entry = stripped } }; // safe: scopes are counted in u32
    }
    // One of the containers written in a choice (`state: if (windows) struct { ... } else struct { ... }`).
    if (try branchOf(gpa, project, c, stripped, file, at, .may_be_this)) |scope| return .{ .instance = .{ .file = file, .scope = scope, .compiled = c, .entry = stripped } };
    // A name the source binds to a declaration of a container (a function's own `const Major =
    // enum { ... }`, which Zig names `File.function.Major` with a file and no line).
    switch (tree.nodeTag(at)) {
        .identifier, .field_access => {},
        else => return null,
    }
    const bound = binding.definition(gpa, project, file, at) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidIdentifier => return null,
    };
    const decl = switch (bound) {
        .decl => |decl| decl,
        .none, .unknown, .typed => return null,
    };
    const held = binding.declared(gpa, project, decl) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidIdentifier => return null,
    };
    if (held != .namespace) return null;
    if (project.at(held.namespace.file).model.scopes[@backingInt(held.namespace.scope)].kind != .container) return null;
    return .{ .instance = .{ .file = held.namespace.file, .scope = held.namespace.scope, .compiled = c, .entry = stripped } };
}

/// The type expression the source writes for `scope`'s declaration `name` as `of` reads it: a
/// field's type, a function's result; null for a global's or where none is written.
fn writtenNode(project: *const Project, file: Project.FileId, scope: Model.Scope.Id, name: []const u8, of: Of) ?Ast.Node.Index {
    const decl = binding.member(project, .{ .file = file, .scope = scope }, name) orelse return null;
    const source = project.at(file);
    const record = source.model.declarations[@backingInt(decl.index)];
    switch (of) {
        .field => {
            if (record.kind != .field) return null;
            const field = source.model.containerField(&source.file.tree, record.node) orelse return null;
            return field.ast.type_expr.unwrap();
        },
        .result => {
            if (record.kind != .function) return null;
            var buffer: [1]Ast.Node.Index = undefined;
            const proto = source.file.tree.fullFnProto(&buffer, record.node) orelse return null;
            return proto.ast.return_type.unwrap();
        },
        .global, .result_errors => return null,
    }
}

/// The type expression the source writes for a local or a parameter: a parameter's type, a
/// variable's written type; null for a capture, `anytype`, or a variable that writes none.
fn writtenLocal(source: *const Project.Source, record: Model.Declaration) ?Ast.Node.Index {
    const tree = &source.file.tree;
    switch (record.kind) {
        .parameter => {
            var buffer: [1]Ast.Node.Index = undefined;
            // A parameter with no type expression is declared at its function's node.
            if (tree.fullFnProto(&buffer, record.node) != null) return null;
            return record.node;
        },
        .variable => return (tree.fullVarDecl(record.node) orelse return null).ast.type_node.unwrap(),
        else => return null,
    }
}

/// A container a value is held of: by its file and scope, any instance of it.
pub const Want = struct { file: Project.FileId, scope: Model.Scope.Id };
pub const Held = enum { yes, no, unknown };

/// The entry of the container `scope` of `file` in `c`; null where `c` emits none.
pub fn entryOf(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, file: Project.FileId, scope: Model.Scope.Id) error{OutOfMemory}!?u32 {
    return switch (try containerEntry(gpa, project, c, file, scope, 0)) {
        .entry => |entry| entry,
        .not_taken, .unknown => null,
    };
}

/// The entry of the type the declaration `name` of the container `scope` names, where it is a
/// structure or a union `c` emits (`const Log = @Struct(...)`, which Zig places at the
/// declaration with no container the source writes); null where it emits none.
pub fn declaredContainer(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, file: Project.FileId, scope: Model.Scope.Id, name: []const u8) error{OutOfMemory}!?u32 {
    const container = (try entryOf(gpa, project, c, file, scope)) orelse return null;
    const decl = c.declaration(container, name) orelse return null;
    const e = c.dwarf.entries.slice();
    // A tuple is no declaration's own: the declaration imports it (`const Log = @Tuple(...)`).
    const t = if (e.items(.kind)[decl] == .imported) c.entry(e.items(.type)[decl]) orelse return null else decl;
    return switch (e.items(.kind)[t]) {
        .structure, .@"union" => t,
        else => null,
    };
}

/// The types the compilation gives the members of the structure or union `container`, in
/// their declared order (a tuple's by its index, a union's by its variant), each list's first.
pub fn memberTypes(c: *const Compiled, container: u32) []const std.ArrayList(u32) {
    const names = c.members.getPtr(container) orelse return &.{};
    return names.values();
}

/// Whether the type `ty` of `c` holds `want` by value, as the compilation gives it: the type
/// itself, through optionals, arrays and error unions, or held by value in the members of a
/// structure or union no selected file declares (std's, another package's, or one built by
/// `@Struct`, `@Union` or `@Tuple`), read the same way, member by member. Such a container holds
/// it as an owner only where its holder is the owner: a built type, a type function's instance
/// (the caller chose its members' types, as `std.EnumArray(E, File)`), or a container that closes
/// what it holds (`closesHeld`: `std.testing.TmpDir.cleanup`). One that never closes it holds a
/// borrow (`std.process.Child.Cwd`, `Io.File.Reader`), as a pointer does. Never through a
/// pointer or a slice. A container a selected file declares is no holder here: its own fields
/// are sites where it is declared, and so is one of `stops` (the rule's answers, which hold
/// the value as the ban means it held). Unknown where the reading goes deeper than it reads.
pub fn typeHolds(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, want: Want, stops: []const Want, depth: u8) error{OutOfMemory}!Held {
    if (depth > 16) return .unknown;
    const e = c.dwarf.entries.slice();
    const t = c.strip(ty, false);
    const name = e.items(.name)[t];
    switch (e.items(.kind)[t]) {
        .array => return typeHolds(gpa, project, c, c.entry(e.items(.type)[t]) orelse return .unknown, want, stops, depth + 1),
        .structure, .@"union" => {},
        else => return .no,
    }
    // A slice holds its elements through a pointer; an optional its payload as the variant
    // `?`, an error union as `value`.
    if (namesSlice(name)) return .no;
    if (std.mem.startsWith(u8, name, "?")) return typeHolds(gpa, project, c, c.member(t, "?") orelse return .unknown, want, stops, depth + 1);
    if (namesErrorUnion(name)) return typeHolds(gpa, project, c, c.member(t, "value") orelse return .unknown, want, stops, depth + 1);
    if (try typeOf(gpa, project, c, t, 0)) |named| {
        const found: ?Want = switch (named) {
            .container => |at| .{ .file = at.file, .scope = at.scope },
            .instance => |at| .{ .file = at.file, .scope = at.scope },
            else => null,
        };
        if (found) |at| {
            if (at.file == want.file and at.scope == want.scope) return .yes;
            if (project.at(at.file).input.selected) return .no;
            for (stops) |stop| if (at.file == stop.file and at.scope == stop.scope) return .no;
            if (named == .container and !closesHeld(project, at.file, at.scope)) return .no;
        }
    }
    return containerHolds(gpa, project, c, t, want, stops, depth + 1);
}

/// Whether the container `scope` of `file` holds its handles as their owner: it is a type
/// function's result (a scope inside a function: `std.EnumArray(E, File)`, whose caller chose
/// its members' types), or its own code calls a `close` (`std.testing.TmpDir.cleanup`'s
/// `self.dir.close(io)`). One that does neither holds them as a borrow, which its holder's owner
/// closes (`std.process.Child.Cwd`, `Io.File.Reader`), and is no holder (`typeHolds`).
pub fn closesHeld(project: *const Project, file: Project.FileId, scope: Model.Scope.Id) bool {
    const source = project.at(file);
    const scopes = source.model.scopes;
    var up = scopes[@backingInt(scope)].parent;
    while (up) |id| : (up = scopes[@backingInt(id)].parent) {
        if (scopes[@backingInt(id)].kind == .function) return true;
    }
    const tree = &source.file.tree;
    const at = scopes[@backingInt(scope)];
    var token = at.first;
    while (token + 2 <= at.last) : (token += 1) {
        if (tree.tokenTag(token) == .period and tree.tokenTag(token + 1) == .identifier and
            tree.tokenTag(token + 2) == .l_paren and std.mem.eql(u8, tree.tokenSlice(token + 1), "close")) return true;
    }
    return false;
}

/// Whether a member of the structure or union `container` of `c` holds `want` by value
/// (`typeHolds`, member by member).
pub fn containerHolds(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, container: u32, want: Want, stops: []const Want, depth: u8) error{OutOfMemory}!Held {
    var held: Held = .no;
    for (memberTypes(c, container)) |types| {
        if (types.items.len == 0) continue;
        switch (try typeHolds(gpa, project, c, types.items[0], want, stops, depth)) {
            .yes => return .yes,
            .no => {},
            .unknown => held = .unknown,
        }
    }
    return held;
}

/// Whether a compiled instance of a type function's container holds the declaration `index` of
/// `file` as a value: Zig states the container's declaration apart (`Role`, by its file and
/// line) and gives each instance its own entry of it, a typed variable where the instance's
/// `Role` is a value (`hole.Library(5).Role`, `const u8`), none where it is a type. One such
/// variable makes the declaration a value in that instance.
pub fn realizedValue(project: *const Project, compiled: []const *const Compiled, file: Project.FileId, index: Model.Declaration.Id) error{OutOfMemory}!bool {
    const source = project.at(file);
    const record = source.model.declarations[@backingInt(index)];
    if (record.kind != .variable) return false;
    const line = lineOf(source.file, record.token);
    for (compiled) |c| {
        const compiled_file = (try compiledFile(project, c, source.id)) orelse continue;
        const stated = c.declared.getPtr(.{ .file = compiled_file, .line = line }) orelse continue;
        const e = c.dwarf.entries.slice();
        for (stated.items) |d| {
            if (!std.mem.eql(u8, e.items(.name)[d], record.name)) continue;
            const realized = c.realized.getPtr(d) orelse continue;
            for (realized.items) |instance| if (c.entry(e.items(.type)[instance]) != null) return true;
        }
    }
    return false;
}

/// What the compiled roots give a local or parameter: not reached (roots are given and none
/// holds its function), or the types its function's compiled instances give it, each once.
pub const Local = union(enum) {
    not_reached,
    types: []const Type,
};

/// What the compiled roots give the local or parameter `index` of `file`. Null where no root is
/// given; where one holds its function without the name (a value fixed at compile time, which
/// the compiler does not emit); or where it gives it a type not yet read from the compilation.
pub fn local(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, file: Project.FileId, index: Model.Declaration.Id) error{OutOfMemory}!?Local {
    if (!answerable(project, compiled)) return null;
    const source = project.at(file);
    const model = &source.model;
    const tree = &source.file.tree;
    const record = model.declarations[@backingInt(index)];
    const owner = functionNode(model, tree, record.scope) orelse return null;
    const line = lineOf(source.file, tree.firstToken(owner));
    // The compilation names a local by its function and name alone. Where the function declares
    // the name more than once (two loops' `|entry|`), each compiled local is the declaration
    // whose region its scope's code is in: Zig refuses a name that shadows another, so the
    // regions, each from its declaration to its scope's end, are apart.
    var named: std.ArrayList(Model.Declaration.Id) = .empty;
    for (model.declarations, 0..) |other, j| {
        if (!std.mem.eql(u8, other.name, record.name)) continue;
        switch (other.kind) {
            .variable, .capture, .parameter => {},
            .function, .field => continue,
        }
        if ((functionNode(model, tree, other.scope) orelse continue) != owner) continue;
        try named.append(gpa, @fromBackingInt(@intCast(j))); // safe: declarations are counted in u32
    }
    var regions: std.ArrayList(Region) = .empty;
    if (named.items.len > 1) for (named.items) |each| try regions.append(gpa, regionOf(model, source.file, model.declarations[@backingInt(each)]));
    var types: std.ArrayList(Type) = .empty;
    var held = false;
    for (compiled) |c| {
        const compiled_file = (try compiledFile(project, c, source.id)) orelse continue;
        const place: Compiled.Place = .{ .file = compiled_file, .line = line };
        if (c.unsure.contains(place)) return null;
        if (!c.holds(place)) continue;
        held = true;
        for (try c.localEntries(gpa, place, record.name)) |each| {
            if (regions.items.len > 1) {
                const which = (try placed(gpa, c, each, compiled_file, regions.items)) orelse return null;
                if (named.items[which] != index) continue;
            }
            const t = c.localType(each) orelse continue;
            const answered = (if (writtenLocal(source, record)) |node| try written(gpa, project, c, t, file, node, 0) else try typeOf(gpa, project, c, t, 0)) orelse return null;
            for (types.items) |seen| {
                if (same(seen, answered)) break;
            } else try types.append(gpa, answered);
        }
    }
    if (!held) return .not_reached;
    if (types.items.len == 0) return null;
    return .{ .types = types.items };
}

/// Where a local's name is in scope: from its declaration to its scope's end, as source
/// positions (1-based lines and columns, as the line programs give them).
const Region = struct { first: Pos, last: Pos };
const Pos = struct { line: u32, column: u32 };

fn regionOf(model: *const Model, file: *const File, record: Model.Declaration) Region {
    const last_token = model.scopes[@backingInt(record.scope)].last;
    var last = posOf(file, last_token);
    // The scope's end is its last token's last byte.
    last.column = last.column - 1 + @as(u32, @intCast(file.tree.tokenSlice(last_token).len)); // safe: a token of a file, whose bytes are counted in u32
    return .{ .first = posOf(file, record.token), .last = last };
}

/// Where `token` starts, by the file's index of line starts, not by a read from its first byte.
fn posOf(file: *const File, token: Ast.TokenIndex) Pos {
    const start = file.tree.tokenStart(token);
    return .{ .line = file.line(start) + 1, .column = file.column(start) };
}

fn holdsPosition(region: Region, p: Compiled.Position) bool {
    const after_first = p.line > region.first.line or (p.line == region.first.line and p.column >= region.first.column);
    const before_last = p.line < region.last.line or (p.line == region.last.line and p.column <= region.last.column);
    return after_first and before_last;
}

/// The region, by index into `regions`, the code of the scope that declares the compiled local
/// `entry` is in: by its own code's positions in `file`, else by every position within its
/// scope (a scope whose code is all in nested ones). Null where none or two hold them.
fn placed(gpa: std.mem.Allocator, c: *const Compiled, entry: u32, file: u32, regions: []const Region) error{OutOfMemory}!?usize {
    var positions: std.ArrayList(Compiled.Position) = .empty;
    defer positions.deinit(gpa);
    for ([_]bool{ true, false }) |own| {
        positions.clearRetainingCapacity();
        try c.positionsOf(gpa, entry, file, own, &positions);
        var found: ?usize = null;
        for (positions.items) |p| for (regions, 0..) |region, i| {
            if (!holdsPosition(region, p)) continue;
            if (found) |seen| {
                if (seen != i) return null;
            } else found = i;
        };
        if (found) |i| return i;
    }
    return null;
}

/// Whether the compiled roots hold code for the call whose `(` is `paren`: not reached where none
/// does, as in a branch the build of each leaves out (`if (builtin.target.os.tag == .windows)`) of
/// a function it holds. Null where no root is given.
pub fn call(project: *const Project, compiled: []const *const Compiled, file: Project.FileId, paren: Ast.TokenIndex) error{OutOfMemory}!?Reach {
    if (!answerable(project, compiled)) return null;
    const source = project.at(file);
    const at = posOf(source.file, paren);
    for (compiled) |c| {
        const compiled_file = (try compiledFile(project, c, source.id)) orelse continue;
        if (c.codeAt(.{ .file = compiled_file, .line = at.line, .column = at.column })) return .held;
    }
    return .not_reached;
}

/// Whether the compiled roots analyzed a declaration of a container: Zig emits an entry for
/// every container declaration it analyzed, whatever its kind (a `constant` or `variable`, an
/// `imported_declaration` for an alias or import, a structure, union or enumeration, a
/// `subprogram`, even for a type function or one called only at compile time), under its
/// container (`ZIG_parent`), and none for one it never analyzed.
pub const Reach = enum { held, not_reached };

/// Whether the compiled roots analyzed the container declaration `index` of `file`: held where
/// one emits it; not reached where none does (none holding the file is none emitting it, as for
/// `local`). Null where no root is given, where the declaration is no container's, or where a
/// root's entry for its container is not found: a container inside a function (each instance
/// has its own) or one whose own declaration is emitted but whose entry is not read.
pub fn declared(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, file: Project.FileId, index: Model.Declaration.Id) error{OutOfMemory}!?Reach {
    if (!answerable(project, compiled)) return null;
    const source = project.at(file);
    const model = &source.model;
    const record = model.declarations[@backingInt(index)];
    if (record.kind != .variable and record.kind != .function) return null;
    switch (model.scopes[@backingInt(record.scope)].kind) {
        .file, .container => {},
        else => return null,
    }
    var unknown = false;
    for (compiled) |c| {
        const compiled_file = (try compiledFile(project, c, source.id)) orelse continue;
        const reach = (try reachIn(gpa, project, c, file, record.scope, record.name, 0)) orelse {
            unknown = true;
            continue;
        };
        if (reach == .held) return .held;
        if (c.unsure.contains(.{ .file = compiled_file, .line = lineOf(source.file, source.file.tree.firstToken(record.node)) })) unknown = true;
    }
    if (unknown) return null;
    return .not_reached;
}

/// Whether the compiled roots compiled the code at `token` of `file`: held where a root holds
/// the function around it, or, outside every function, emits the container declaration around
/// it (`declared`); not reached where none does. A struct inside a function (a generic's) is
/// held as that function is, and a test as its block is. Null where no root is given or the
/// place is not read: a finding there stands.
pub fn site(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, file: Project.FileId, token: Ast.TokenIndex) error{OutOfMemory}!?Reach {
    if (!answerable(project, compiled)) return null;
    return reachOf(gpa, project, compiled, file, ownerOf(project, file, token) orelse return null);
}

/// What a root holds or does not, whole, with every site in it: a function or a test, by the line
/// it starts on, or a declaration of a file or a container.
pub const Owner = union(enum) { function: u32, declaration: Model.Declaration.Id };

/// The owner around `token` of `file`: the innermost function or test, or outside every one the
/// container declaration. Null for neither, a container's own field.
fn ownerOf(project: *const Project, file: Project.FileId, token: Ast.TokenIndex) ?Owner {
    const source = project.at(file);
    const model = &source.model;
    var at: ?Model.Scope.Id = model.scopeOf(token);
    while (at) |id| : (at = model.scopes[@backingInt(id)].parent) {
        switch (model.scopes[@backingInt(id)].kind) {
            .function, .@"test" => return functionOwner(source, id),
            .file => break,
            else => {},
        }
    }
    return .{ .declaration = model.containerDeclarationAt(token) orelse return null };
}
fn functionOwner(source: *const Project.Source, scope: Model.Scope.Id) ?Owner {
    const tree = &source.file.tree;
    const node = functionNode(&source.model, tree, scope) orelse return null;
    return .{ .function = lineOf(source.file, tree.firstToken(node)) };
}

/// The owner around the token at `offset` of `file` (`ownerOf`).
pub fn ownerAt(project: *const Project, file: Project.FileId, offset: u32) ?Owner {
    const tree = &project.at(file).file.tree;
    const Before = struct {
        fn holds(at: u32, start: u32) bool {
            return start < at;
        }
    };
    const token = std.sort.partitionPoint(u32, tree.tokens.items(.start), offset, Before.holds);
    return ownerOf(project, file, @intCast(@min(token, tree.tokens.len - 1))); // safe: tokens are counted in u32
}

/// Every owner `file` has.
pub fn owners(a: std.mem.Allocator, project: *const Project, file: Project.FileId) error{OutOfMemory}![]const Owner {
    const source = project.at(file);
    const model = &source.model;
    var found: std.ArrayList(Owner) = .empty;
    for (model.scopes, 0..) |scope, i| switch (scope.kind) {
        .function, .@"test" => if (functionOwner(source, @fromBackingInt(@intCast(i)))) |owner| try found.append(a, owner), // safe: scopes are counted in u32, as their ids are
        else => {},
    };
    for (model.placed) |each| try found.append(a, .{ .declaration = each.declaration });
    return found.items;
}

/// Whether the compiled roots compiled `owner` of `file` (`site`).
pub fn reachOf(gpa: std.mem.Allocator, project: *const Project, compiled: []const *const Compiled, file: Project.FileId, owner: Owner) error{OutOfMemory}!?Reach {
    if (!answerable(project, compiled)) return null;
    return switch (owner) {
        .function => |line| heldAt(project, compiled, file, line),
        .declaration => |index| declared(gpa, project, compiled, file, index),
    };
}

/// Whether a root holds the function declared on `line` of `file`.
fn heldAt(project: *const Project, compiled: []const *const Compiled, file: Project.FileId, line: u32) error{OutOfMemory}!?Reach {
    var unknown = false;
    for (compiled) |c| {
        const compiled_file = (try compiledFile(project, c, file)) orelse continue;
        const place: Compiled.Place = .{ .file = compiled_file, .line = line };
        if (c.unsure.contains(place)) unknown = true else if (c.holds(place)) return .held;
    }
    return if (unknown) null else .not_reached;
}

/// Whether root `c` emits the declaration `name` of container `scope`. A container with no
/// entry of its own is not compiled where its own declaration is not, nor where that declaration
/// is another branch of the choice it is written in.
fn reachIn(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, file: Project.FileId, scope: Model.Scope.Id, name: []const u8, depth: u8) error{OutOfMemory}!?Reach {
    if (depth > 32) return null;
    const model = &project.at(file).model;
    switch (try containerEntry(gpa, project, c, file, scope, depth)) {
        .entry => |container| return if (c.declaration(container, name) != null) .held else .not_reached,
        .not_taken => return .not_reached,
        .unknown => {},
    }
    const outer = containerDeclaration(model, &project.at(file).file.tree, scope) orelse return null;
    const record = model.declarations[@backingInt(outer)];
    return switch ((try reachIn(gpa, project, c, file, record.scope, record.name, depth + 1)) orelse return null) {
        .held => null,
        .not_reached => .not_reached,
    };
}

/// Root `c`'s entry for a container the source writes; that the root takes another branch of the
/// choice it is written in; or that no entry is found: it is not compiled, or is inside a function,
/// whose every instance has an entry of its own.
const ContainerEntry = union(enum) { entry: u32, not_taken, unknown };

/// Root `c`'s entry for container `scope` of `file`: the file's own structure, the container
/// declared on its line, or the one its declaration imports where it is a branch of a choice
/// (`chosen`).
fn containerEntry(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, file: Project.FileId, scope: Model.Scope.Id, depth: u8) error{OutOfMemory}!ContainerEntry {
    if (depth > 16) return .unknown;
    const source = project.at(file);
    const model = &source.model;
    const compiled_file = (try compiledFile(project, c, source.id)) orelse return .unknown;
    const s = model.scopes[@backingInt(scope)];
    if (s.kind == .file) return if (c.file_structs.get(compiled_file)) |entry| .{ .entry = entry } else .unknown;
    if (s.kind != .container) return .unknown;
    var at = s.parent;
    while (at) |id| : (at = model.scopes[@backingInt(id)].parent) {
        switch (model.scopes[@backingInt(id)].kind) {
            // A choice's branch or prong, and a labelled block it breaks out of, are scopes too.
            .file, .container, .branch, .block => {},
            .function, .loop, .@"test", .@"comptime" => return .unknown,
        }
    }
    if (c.containers.get(.{ .file = compiled_file, .line = lineOf(source.file, s.first) })) |entry| return .{ .entry = entry };
    const index = containerDeclaration(model, &source.file.tree, scope) orelse return .unknown;
    const record = model.declarations[@backingInt(index)];
    const outer = switch (try containerEntry(gpa, project, c, file, record.scope, depth + 1)) {
        .entry => |entry| entry,
        .not_taken => return .not_taken,
        .unknown => return .unknown,
    };
    const e = c.dwarf.entries.slice();
    const importer = c.declaration(outer, record.name) orelse return .unknown;
    if (e.items(.kind)[importer] != .imported) return .unknown;
    const entry = c.entry(e.items(.type)[importer]) orelse return .unknown;
    const taken = (try chosen(gpa, project, c, entry, 0)) orelse return .unknown;
    return if (taken.file == file and taken.scope == scope) .{ .entry = entry } else .not_taken;
}

/// The declaration whose value is the container `scope` (`const Inner = struct { ... }`), or a
/// choice it is a branch of, in the scope around it; null for any other container.
fn containerDeclaration(model: *const Model, tree: *const Ast, scope: Model.Scope.Id) ?Model.Declaration.Id {
    const s = model.scopes[@backingInt(scope)];
    if (s.kind != .container) return null;
    // A branch or a prong is a scope of its own, for its capture.
    var outer = s.parent orelse return null;
    while (switch (model.scopes[@backingInt(outer)].kind) {
        .file, .container, .function, .@"test" => false,
        else => true,
    }) outer = model.scopes[@backingInt(outer)].parent orelse return null;
    var holder = model.parentOf(s.node) orelse return null;
    while (switch (syntax.formOf(tree.nodeTag(holder))) {
        .@"if", .@"switch", .prong, .grouped => true,
        else => false,
    }) holder = model.parentOf(holder) orelse return null;
    var names = model.scopes[@backingInt(outer)].names.valueIterator();
    while (names.next()) |id| {
        const record = model.declarations[@backingInt(id.*)];
        if (record.kind == .variable and record.node == holder) return id.*;
    }
    return null;
}

/// Whether two types are one type function's container, through the same wrappings, whatever
/// instance each is: each compilation's entry of one type, or of one function with other
/// arguments, each read apart.
fn kin(a: Type, b: Type) bool {
    return switch (a) {
        .pointer => |pointer| b == .pointer and pointer.size == b.pointer.size and kin(pointer.child.*, b.pointer.child.*),
        .array => |inner| b == .array and kin(inner.*, b.array.*),
        .optional => |inner| b == .optional and kin(inner.*, b.optional.*),
        .error_union => |inner| b == .error_union and kin(inner.*, b.error_union.*),
        .instance => |inst| b == .instance and inst.file == b.instance.file and inst.scope == b.instance.scope,
        .primitive, .error_set, .container => same(a, b),
    };
}

fn same(a: Type, b: Type) bool {
    return switch (a) {
        .primitive => |name| b == .primitive and std.mem.eql(u8, name, b.primitive),
        .pointer => |pointer| b == .pointer and pointer.size == b.pointer.size and same(pointer.child.*, b.pointer.child.*),
        .array => |inner| b == .array and same(inner.*, b.array.*),
        .optional => |inner| b == .optional and same(inner.*, b.optional.*),
        .error_union => |inner| b == .error_union and same(inner.*, b.error_union.*),
        .error_set => |name| b == .error_set and std.mem.eql(u8, name, b.error_set),
        .container => |container| b == .container and container.file == b.container.file and container.scope == b.container.scope,
        // One instance is one entry of one compilation: Zig makes one type per function and arguments.
        .instance => |inst| b == .instance and inst.compiled == b.instance.compiled and inst.entry == b.instance.entry,
    };
}

/// The function or test whose body holds `scope`, by its declaration's node.
fn functionNode(model: *const Model, tree: *const Ast, scope: Model.Scope.Id) ?Ast.Node.Index {
    var at: ?Model.Scope.Id = scope;
    while (at) |id| {
        const s = model.scopes[@backingInt(id)];
        switch (s.kind) {
            .function, .@"test" => {
                var node = s.node;
                while (true) {
                    switch (tree.nodeTag(node)) {
                        .fn_decl, .test_decl => return node,
                        else => node = model.parentOf(node) orelse return null,
                    }
                }
            },
            .container, .file => return null,
            else => at = s.parent,
        }
    }
    return null;
}

/// The 1-based line of `token` in `file`, by its index of line starts: a question asked of every
/// scope of a file reads no byte before the token.
fn lineOf(file: *const File, token: Ast.TokenIndex) u32 {
    return file.line(file.tree.tokenStart(token)) + 1;
}

/// What the compilation's type `ty` is: a container the program declares, a pointer to one, a
/// primitive. Null for a type not read from it yet.
fn typeOf(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, depth: u8) error{OutOfMemory}!?Type {
    if (depth > 16) return null;
    const e = c.dwarf.entries.slice();
    const name = e.items(.name)[ty];
    switch (e.items(.kind)[ty]) {
        .typedef, .@"const", .@"volatile" => {
            const answered = try typeOf(gpa, project, c, c.entry(e.items(.type)[ty]) orelse return null, depth + 1);
            // A function's inferred set is a name for the errors it was settled to, `anyerror` too
            // where it was not yet: that one keeps its own name, as nothing says what it holds.
            if (answered) |t| if (t == .error_set and std.mem.eql(u8, t.error_set, "anyerror") and std.mem.startsWith(u8, name, "@typeInfo(")) return .{ .error_set = name };
            return answered;
        },
        // A value of `type` is a type, and nothing here says which: `(&std.atomic).*` is std.atomic.
        .base => return if (Model.primitive(name) and !std.mem.eql(u8, name, "type")) .{ .primitive = name } else null,
        .pointer => {
            const size: std.lang.Type.Pointer.Size = if (std.mem.startsWith(u8, name, "[*c]")) .c else if (std.mem.startsWith(u8, name, "[*")) .many else if (std.mem.startsWith(u8, name, "*")) .one else return null;
            const child = (try typeOf(gpa, project, c, c.entry(e.items(.type)[ty]) orelse return null, depth + 1)) orelse return null;
            return try pointerTo(gpa, child, size);
        },
        .structure, .@"union", .enumeration => {
            if (e.items(.kind)[ty] == .enumeration and (std.mem.eql(u8, name, "anyerror") or std.mem.startsWith(u8, name, "error{"))) return .{ .error_set = name };
            if (namesSlice(name)) {
                // A slice: a pointer to its elements, as glint holds one.
                const ptr = c.member(ty, "ptr") orelse return null;
                const many = c.entry(e.items(.type)[c.strip(ptr, false)]) orelse return null;
                const child = (try typeOf(gpa, project, c, many, depth + 1)) orelse return null;
                return try pointerTo(gpa, child, .slice);
            }
            // An optional holds its payload as the variant `?`, an error union as `value`.
            if (std.mem.startsWith(u8, name, "?")) return try wrapped(gpa, project, c, ty, "?", .optional, depth);
            if (namesErrorUnion(name)) return try wrapped(gpa, project, c, ty, "value", .error_union, depth);
            // Tuples are not read from the compilation yet.
            if (std.mem.startsWith(u8, name, "struct {")) return null;
            return containerOf(gpa, project, c, ty);
        },
        .array => {
            const element = (try typeOf(gpa, project, c, c.entry(e.items(.type)[ty]) orelse return null, depth + 1)) orelse return null;
            return .{ .array = try boxed(gpa, element) };
        },
        else => return null,
    }
}

/// Whether `name`, a structure's, is a slice's: `[]T`, or `[:s]T` with its sentinel.
fn namesSlice(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "[]") or std.mem.startsWith(u8, name, "[:");
}

/// Whether `name`, a structure's or a union's, is an error union's (`E!T`): its `!` stands outside
/// every bracket and string. One within is an argument's, of a type function's instance
/// (`Cell(anyerror!u32)`).
fn namesErrorUnion(name: []const u8) bool {
    var open: usize = 0;
    var quoted = false;
    var i: usize = 0;
    while (i < name.len) : (i += 1) {
        const char = name[i];
        if (quoted) {
            // An escape is two bytes: the second closes nothing.
            if (char == '\\') i += 1;
            if (char == '"') quoted = false;
            continue;
        }
        switch (char) {
            '"' => quoted = true,
            '(', '[', '{' => open += 1,
            ')', ']', '}' => open -|= 1,
            '!' => if (open == 0) return true,
            else => {},
        }
    }
    return false;
}

/// The optional or error union `ty`, its payload its member `payload`'s type.
fn wrapped(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, payload: []const u8, comptime kind: std.meta.Tag(Type), depth: u8) error{OutOfMemory}!?Type {
    const inner = c.member(ty, payload) orelse return null;
    const t = (try typeOf(gpa, project, c, inner, depth + 1)) orelse return null;
    return @unionInit(Type, @tagName(kind), try boxed(gpa, t));
}

fn boxed(gpa: std.mem.Allocator, t: Type) error{OutOfMemory}!*const Type {
    const box = try gpa.create(Type);
    box.* = t;
    return box;
}

fn pointerTo(gpa: std.mem.Allocator, child: Type, size: std.lang.Type.Pointer.Size) error{OutOfMemory}!Type {
    const held = try gpa.create(Type);
    held.* = child;
    return .{ .pointer = .{ .size = size, .child = held } };
}

/// An offset of a file, as the scopes that start from it on are found.
const StartsBefore = struct {
    tree: *const Ast,
    offset: u32,

    fn holds(self: StartsBefore, scope: Model.Scope) bool {
        return self.tree.tokenStart(scope.first) < self.offset;
    }
};

/// The program's container the compilation's type `ty` is: the one declared on its line, or a
/// file's own. A type function's instance is named with its arguments, at the line its every
/// instance shares, the line of the container the function returns: it is that container with
/// the compilation's entry (`Type.instance`), whose members' types carry the arguments.
fn containerOf(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32) error{OutOfMemory}!?Type {
    const file = c.fileOf(ty);
    if (file == Compiled.none) return null;
    const project_file = (try projectFile(project, c, file)) orelse return null;
    const source = project.at(project_file);
    const model = &source.model;
    const tree = &source.file.tree;
    if (c.placeOf(ty)) |place| {
        if (c.files[c.origin(ty)] == Compiled.none or c.dwarf.entries.items(.line)[c.origin(ty)] != 0) {
            // The scopes are in the order of their first tokens, so those of a line are together.
            const lines = source.file.lines;
            const on: StartsBefore = .{ .tree = tree, .offset = if (place.line <= lines.len) lines[place.line - 1] else source.file.end };
            const after = if (place.line < lines.len) lines[place.line] else std.math.maxInt(u32);
            const from = std.sort.partitionPoint(Model.Scope, model.scopes, on, StartsBefore.holds);
            for (model.scopes[from..], from..) |s, i| {
                if (tree.tokenStart(s.first) >= after) break;
                if (s.kind != .container) continue;
                const scope: Model.Scope.Id = @fromBackingInt(@intCast(i)); // safe: scopes are counted in u32
                if (c.instance(ty)) return .{ .instance = .{ .file = project_file, .scope = scope, .compiled = c, .entry = ty } };
                return .{ .container = .{ .file = project_file, .scope = scope } };
            }
        }
    }
    // A file's own structure.
    if (c.file_structs.get(file)) |s| if (s == ty) return .{ .container = .{ .file = project_file, .scope = model.root() } };
    if (try chosen(gpa, project, c, ty, 0)) |at| return .{ .instance = .{ .file = at.file, .scope = at.scope, .compiled = c, .entry = ty } };
    if (c.instance(ty)) return instanceNamed(gpa, project, c, ty, project_file);
    return writtenInFunction(c, ty, project_file, model, tree);
}

/// The container `ty` is, where the source writes it in a choice a declaration names: `const Saved =
/// if (windows) struct { ... } else struct { ... };`, or a `switch`'s prongs. Zig names it
/// `Saved__struct_N`, with its file and no line, and imports it where `Saved` is declared: it is the
/// one branch what it holds does not refute (`refuted`). Null for any other container, and where
/// more than one branch may be it.
fn chosen(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, depth: u8) error{OutOfMemory}!?Want {
    if (depth > 16) return null;
    const e = c.dwarf.entries.slice();
    const owner = unnamedOwner(e.items(.name)[ty]) orelse return null;
    const importers = c.importers.getPtr(ty) orelse return null;
    for (importers.items) |importer| {
        // An alias of the declaration that writes it imports it too, by its own name.
        const name = e.items(.name)[importer];
        if (!std.mem.endsWith(u8, owner, name) or (owner.len > name.len and owner[owner.len - name.len - 1] != '.')) continue;
        const holder = c.dwarf.at(e.items(.zig_parent)[importer]) orelse continue;
        const outer: Want = switch ((try containerOf(gpa, project, c, holder)) orelse continue) {
            .container => |at| .{ .file = at.file, .scope = at.scope },
            .instance => |at| .{ .file = at.file, .scope = at.scope },
            else => continue,
        };
        const decl = binding.member(project, .{ .file = outer.file, .scope = outer.scope }, name) orelse continue;
        const source = project.at(decl.file);
        const record = source.model.declarations[@backingInt(decl.index)];
        if (record.kind != .variable) continue;
        const value = (source.file.tree.fullVarDecl(record.node) orelse continue).ast.init_node.unwrap() orelse continue;
        // What a branch only names has a name of its own, which is not this one's.
        if (try branchOf(gpa, project, c, ty, decl.file, value, .named_elsewhere)) |scope| return .{ .file = decl.file, .scope = scope };
    }
    return null;
}

/// What Zig named a container after that the source gives no name, `a.Saved` of `a.Saved__struct_1`;
/// null for any other name.
fn unnamedOwner(name: []const u8) ?[]const u8 {
    inline for (.{ "__struct_", "__union_", "__enum_" }) |mark| if (std.mem.findLast(u8, name, mark)) |at| {
        const number = name[at + mark.len ..];
        if (number.len != 0 and std.mem.findNone(u8, number, "0123456789") == null) return name[0..at];
    };
    return null;
}

/// The one container among those `node` may give (`syntax.valuesOf`) that nothing `ty` holds
/// refutes; null where none or more than one is left, or where a branch gives what may be `ty`
/// and is not read: a container a builtin makes, and with `may_be_this` one that is only named.
fn branchOf(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, file: Project.FileId, node: Ast.Node.Index, names: enum { named_elsewhere, may_be_this }) error{OutOfMemory}!?Model.Scope.Id {
    const source = project.at(file);
    const tree = &source.file.tree;
    const leaves = switch (try syntax.valuesOf(gpa, tree, &source.model, node)) {
        .leaves => |leaves| leaves,
        .unknown => return null,
    };
    var found: ?Model.Scope.Id = null;
    for (leaves) |leaf| {
        var buffer: [2]Ast.Node.Index = undefined;
        const container = tree.fullContainerDecl(&buffer, leaf) orelse {
            if (syntax.builtinName(tree, leaf)) |builtin| if (!std.mem.eql(u8, builtin, "@compileError")) return null;
            if (names == .may_be_this and !(tree.nodeTag(leaf) == .identifier and Model.primitive(tree.tokenSlice(tree.nodeMainToken(leaf))))) return null;
            continue;
        };
        const scope = for (source.model.scopes) |s| {
            if (s.kind == .container and s.node == leaf) break s.id;
        } else return null;
        if (try refuted(gpa, project, c, ty, .{ .file = file, .scope = scope }, container)) continue;
        if (found != null) return null;
        found = scope;
    }
    return found;
}

/// Whether the compiled container `ty` cannot be the one written at `at`: it is of another kind,
/// its fields are others, a field the source writes a primitive or a container for has one that is
/// not it, or it declares what `at` does not, or on a line outside it.
fn refuted(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, at: Want, container: Ast.full.ContainerDecl) error{OutOfMemory}!bool {
    const source = project.at(at.file);
    const tree = &source.file.tree;
    const e = c.dwarf.entries.slice();
    const kind = e.items(.kind)[ty];
    if (switch (tree.tokenTag(container.ast.main_token)) {
        .keyword_struct => kind != .structure,
        .keyword_enum => kind != .enumeration,
        .keyword_union => kind != .@"union",
        else => true,
    }) return true;
    if (c.decls.getPtr(ty)) |decls| for (decls.keys(), decls.values()) |name, entries| {
        if (binding.member(project, .{ .file = at.file, .scope = at.scope }, name) == null) return true;
        const first = lineOf(source.file, tree.firstToken(source.model.scopes[@backingInt(at.scope)].node));
        const last = lineOf(source.file, tree.lastToken(source.model.scopes[@backingInt(at.scope)].node));
        for (entries.items) |each| {
            const line = e.items(.line)[each];
            if (line != 0 and (line < first or line > last)) return true;
        }
    };
    // One whose fields no root asked for states none.
    if (e.items(.declaration)[ty]) return false;
    var fields: usize = 0;
    for (container.ast.members) |member_node| {
        const field = tree.fullContainerField(member_node) orelse continue;
        if (field.ast.tuple_like and kind != .enumeration) return true;
        // An enum's `_` is no enumerator.
        if (kind == .enumeration and std.mem.eql(u8, tree.tokenSlice(field.ast.main_token), "_")) continue;
        fields += 1;
        const name = Model.identifier(gpa, tree.tokenSlice(field.ast.main_token)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidIdentifier => return true,
        };
        if (kind == .enumeration) {
            if (c.enumeratorValue(ty, name) == null) return true;
            continue;
        }
        const held = c.member(ty, name) orelse return true;
        const written_type = field.ast.type_expr.unwrap() orelse continue;
        // A container written in place: one this field's cannot be is none of this branch's.
        var in_place: [2]Ast.Node.Index = undefined;
        if (tree.fullContainerDecl(&in_place, written_type)) |inner| {
            const inner_scope = for (source.model.scopes) |s| {
                if (s.kind == .container and s.node == written_type) break s.id;
            } else continue;
            if (try refuted(gpa, project, c, c.strip(held, false), .{ .file = at.file, .scope = inner_scope }, inner)) return true;
            continue;
        }
        if (tree.nodeTag(written_type) != .identifier) continue;
        const primitive = tree.tokenSlice(tree.nodeMainToken(written_type));
        if (Model.primitive(primitive) and e.items(.kind)[held] == .base and !std.mem.eql(u8, primitive, e.items(.name)[held])) return true;
    }
    return fields != heldFields(c, ty);
}

/// How many fields the compiled container `ty` has: a structure's or union's members, an
/// enumeration's enumerators.
fn heldFields(c: *const Compiled, ty: u32) usize {
    const e = c.dwarf.entries.slice();
    if (e.items(.kind)[ty] != .enumeration) return if (c.members.getPtr(ty)) |members| members.count() else 0;
    var count: usize = 0;
    var j = ty + 1;
    while (j < e.len and e.items(.parent)[j] != Compiled.none and e.items(.parent)[j] >= ty) : (j += 1) {
        if (e.items(.parent)[j] == ty and e.items(.kind)[j] == .enumerator) count += 1;
    }
    return count;
}

/// An enum written in place in a function's body (`std.meta.stringToEnum(enum { a, b }, s)`),
/// which Zig names `Holder.function__enum_N` with a file and no line: the one enum written in
/// that function whose fields are the compiled enumerators, in order, with the compilation's
/// entry. Null where none or more than one is.
fn writtenInFunction(c: *const Compiled, ty: u32, file: Project.FileId, model: *const Model, tree: *const Ast) ?Type {
    const e = c.dwarf.entries.slice();
    if (e.items(.kind)[ty] != .enumeration) return null;
    const name = e.items(.name)[ty];
    const mark = std.mem.find(u8, name, "__enum_") orelse return null;
    const function_name = name[(if (std.mem.findScalarLast(u8, name[0..mark], '.')) |dot| dot + 1 else 0)..mark];
    var found: ?Model.Scope.Id = null;
    scopes: for (model.scopes, 0..) |s, i| {
        if (s.kind != .container) continue;
        var buffer: [2]Ast.Node.Index = undefined;
        const decl = tree.fullContainerDecl(&buffer, s.node) orelse continue;
        if (tree.tokenTag(decl.ast.main_token) != .keyword_enum) continue;
        const function = functionNode(model, tree, s.parent orelse continue) orelse continue;
        if (tree.nodeTag(function) != .fn_decl) continue;
        var proto_buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&proto_buffer, function) orelse continue;
        const named = proto.name_token orelse continue;
        if (!std.mem.eql(u8, tree.tokenSlice(named), function_name)) continue;
        // Its fields against the enumerators, in order.
        var j = ty + 1;
        var field: usize = 0;
        for (decl.ast.members) |each| {
            const field_decl = tree.fullContainerField(each) orelse continue;
            while (j < e.len and e.items(.parent)[j] != Compiled.none and e.items(.parent)[j] >= ty and !(e.items(.parent)[j] == ty and e.items(.kind)[j] == .enumerator)) j += 1;
            if (j >= e.len or e.items(.parent)[j] != ty) continue :scopes;
            if (!std.mem.eql(u8, tree.tokenSlice(field_decl.ast.main_token), e.items(.name)[j])) continue :scopes;
            j += 1;
            field += 1;
        }
        while (j < e.len and e.items(.parent)[j] != Compiled.none and e.items(.parent)[j] >= ty) : (j += 1) {
            if (e.items(.parent)[j] == ty and e.items(.kind)[j] == .enumerator) continue :scopes;
        }
        if (field == 0) continue;
        if (found != null) return null;
        found = @fromBackingInt(@intCast(i)); // safe: scopes are counted in u32
    }
    const scope = found orelse return null;
    return .{ .instance = .{ .file = file, .scope = scope, .compiled = c, .entry = ty } };
}

/// An instance Zig names and places in its file but gives no line (one whose container's
/// declarations no root analyzed): the container its type function returns, the function named
/// by the instance's name before its arguments (`secret.inline.Secret(u32)`'s `Secret`) as the
/// file declares it, through the containers the name gives. A step of that path may itself be a
/// type function's instance (`Order.Order(&.{ ... }).Ordered(T,1)`, `Ordered` declared in the
/// container `Order` returns): it is the container its function returns, as written. Null where
/// the name binds no type function there, or a function on the path returns other than one
/// written container.
fn instanceNamed(gpa: std.mem.Allocator, project: *const Project, c: *const Compiled, ty: u32, file: Project.FileId) error{OutOfMemory}!?Type {
    const segments = (try nameSegments(gpa, c.dwarf.entries.items(.name)[ty])) orelse return null;
    if (segments.len == 0 or !segments[segments.len - 1].called) return null;
    // The function is the last segment; the module's path comes first: the shortest path from
    // the file's root that binds is the one.
    var take: usize = 1;
    while (take <= segments.len) : (take += 1) {
        const path = segments[segments.len - take ..];
        var at = binding.rootOf(project, file);
        var bound = true;
        for (path[0 .. path.len - 1]) |segment| {
            const decl = binding.member(project, at, segment.name) orelse {
                bound = false;
                break;
            };
            if (segment.called) {
                // A type function's instance on the way: the one container it returns.
                at = (try binding.returnedContainer(gpa, project, decl)) orelse {
                    bound = false;
                    break;
                };
                continue;
            }
            const held = binding.declared(gpa, project, decl) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidIdentifier => return null,
            };
            if (held != .namespace) {
                bound = false;
                break;
            }
            at = held.namespace;
        }
        if (!bound) continue;
        const function = binding.member(project, at, path[path.len - 1].name) orelse continue;
        if (project.at(function.file).model.declarations[@backingInt(function.index)].kind != .function) continue;
        const returned = (try binding.returnedContainer(gpa, project, function)) orelse return null;
        return .{ .instance = .{ .file = returned.file, .scope = returned.scope, .compiled = c, .entry = ty } };
    }
    return null;
}

/// A step of a compiled type's name: a name, and whether arguments follow it (a type
/// function's instance, `Secret(u32)`).
const NameSegment = struct { name: []const u8, called: bool };

/// A compiled type's name split at its dots outside any arguments (`Order.Order(&.{ .{ ... } }[0..2]).Ordered(T,1)`
/// is `Order`, `Order(…)` and `Ordered(…)`), each segment's arguments dropped. Null where the
/// name's brackets do not close in order, or a segment is no name, or arguments are followed by
/// other than a dot.
fn nameSegments(gpa: std.mem.Allocator, name: []const u8) error{OutOfMemory}!?[]const NameSegment {
    var segments: std.ArrayList(NameSegment) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= name.len) {
        if (i == name.len or name[i] == '.') {
            if (i == start) return null;
            try segments.append(gpa, .{ .name = name[start..i], .called = false });
            i += 1;
            start = i;
            continue;
        }
        if (name[i] != '(') {
            i += 1;
            continue;
        }
        if (i == start) return null;
        const segment = name[start..i];
        // The arguments, to the parenthesis that closes them: brackets nested, a string's bytes
        // skipped.
        var stack: std.ArrayList(u8) = .empty;
        try stack.append(gpa, ')');
        i += 1;
        while (stack.items.len > 0) : (i += 1) {
            if (i >= name.len) return null;
            switch (name[i]) {
                '(' => try stack.append(gpa, ')'),
                '[' => try stack.append(gpa, ']'),
                '{' => try stack.append(gpa, '}'),
                ')', ']', '}' => if (stack.pop().? != name[i]) return null,
                '"', '\'' => |quote| {
                    i += 1;
                    while (i < name.len and name[i] != quote) : (i += 1) {
                        if (name[i] == '\\') i += 1;
                    }
                    if (i >= name.len) return null;
                },
                else => {},
            }
        }
        try segments.append(gpa, .{ .name = segment, .called = true });
        if (i == name.len) return segments.items;
        if (name[i] != '.') return null;
        i += 1;
        start = i;
    }
    return segments.items;
}

/// Whether the compiled roots answer for `project`: some are given, and each states its sources'
/// lines. Where one does not (`Compiled.current`), what the others hold is neither all there is
/// nor all that is missing.
fn answerable(project: *const Project, compiled: []const *const Compiled) bool {
    for (compiled) |c| if (!c.current(project.identity)) return false;
    return compiled.len != 0;
}

/// The project's file the compilation's file `file` is: the first input `Compiled.fileId` names
/// so, whether the input is named relative to the package's root or absolute, read from the table
/// `Compiled.bound` makes once for the project.
fn projectFile(project: *const Project, c: *const Compiled, file: u32) error{OutOfMemory}!?Project.FileId {
    if (!c.current(project.identity)) return null;
    const table = try c.bound(project.identity, project.sources);
    if (file >= table.sources.len or table.sources[file] == Compiled.none) return null;
    return project.sources[table.sources[file]].id;
}

/// The compilation's file the project's file `file` is (`Compiled.fileId` of its input's name), read
/// from the table `Compiled.bound` makes once for the project.
fn compiledFile(project: *const Project, c: *const Compiled, file: Project.FileId) error{OutOfMemory}!?u32 {
    if (!c.current(project.identity)) return null;
    const table = try c.bound(project.identity, project.sources);
    const compiled_file = table.files[@backingInt(file)];
    return if (compiled_file == Compiled.none) null else compiled_file;
}

test "a container declaration no compiled root emits is not reached; one it emits is held" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    // Lines as the sample declares them: List at 3, its method first at 5, Box(u32) at 9, width
    // at 10, Shape at 11; Gone, at 12, has no entry.
    const source =
        \\// s
        \\const std = @import("std");
        \\pub const List = struct {
        \\    len: usize,
        \\    pub fn first(n: usize) usize { return n; }
        \\    pub fn second() void {}
        \\};
        \\pub const unused: u32 = 1;
        \\fn Make(comptime T: type) type { return struct { pub const inside: T = 0; }; }
        \\pub const width: u32 = 7;
        \\pub const Shape = union(enum) { circle: usize, square: usize };
        \\pub const Gone = struct { pub const deep: u8 = 0; };
        \\pub const alias = List;
        \\
    ;
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = source }}, &.{}, .{});
    defer project.deinit();
    const file = try project.fileAt(0);
    const model = &project.at(file).model;
    const roots: []const *const Compiled = &.{&c};
    const Case = struct { []const u8, ?Reach };
    for ([_]Case{
        .{ "width", .held },
        .{ "alias", .held },
        .{ "first", .held },
        .{ "second", .not_reached },
        .{ "unused", .not_reached },
        .{ "std", .not_reached },
        // A container no root emits: what it declares is not reached either.
        .{ "deep", .not_reached },
        // A container a function returns: each instance has its own entry.
        .{ "inside", null },
        // A function's parameter is no container's declaration.
        .{ "n", null },
    }) |case| {
        const index = for (model.declarations, 0..) |record, i| {
            if (std.mem.eql(u8, record.name, case[0])) break @as(Model.Declaration.Id, @fromBackingInt(@intCast(i))); // safe: a test's few declarations
        } else return error.TestUnexpectedResult;
        std.testing.expectEqual(case[1], try declared(gpa, &project, roots, file, index)) catch |err| {
            std.debug.print("{s}\n", .{case[0]});
            return err;
        };
    }
    try std.testing.expectEqual(@as(?Reach, null), try declared(gpa, &project, &.{}, file, @fromBackingInt(0)));
}

test "a container written in a choice is the one branch its fields, their primitives, its declarations and their lines leave" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // Each branch on a line of its own, which the cases name it by.
    const source =
        \\const w = @import("builtin").os.tag == .windows;
        \\const Fields = if (w) struct { mode: u32, kind: u32 }
        \\    else struct { termios: u32 };
        \\const Kinds = if (w) struct { value: u64 }
        \\    else struct { value: i32 };
        \\const Lines = if (w) struct { value: u32, fn get() void {} }
        \\    else struct { value: u32, fn get() void {} };
        \\const Names = if (w) struct { value: Word, fn open() void {} }
        \\    else struct { value: Word, fn close() void {} };
        \\const Alike = if (w) struct { value: Word }
        \\    else struct { value: Word };
        \\const Built = if (w) struct { value: u32 }
        \\    else @Struct(.auto, null, &.{"value"}, &.{u32}, &.{.{}});
        \\const Refused = switch (w) { true => struct { value: u32 },
        \\    false => @compileError("none") };
        \\const Unions = switch (w) { true => extern union { a: u32, b: u32 },
        \\    false => extern union { a: u32, @"type": u32 } };
        \\const Enums = switch (w) { true => enum { a, b },
        \\    false => enum { a, b, c } };
        \\const Forms = if (w) struct { a: u32 }
        \\    else extern union { a: u32 };
        \\const Again = Fields;
        \\const Word = u32;
        \\
    ;
    const Case = struct { Compiled.Dwarf.Unnamed, ?u32 };
    const cases = [_]Case{
        .{ .{ .name = "s.Fields__struct_1", .fields = &.{.{ "termios", .u32 }}, .importers = &.{ "Again", "Fields" } }, 3 },
        .{ .{ .name = "s.Kinds__struct_2", .fields = &.{.{ "value", .i32 }}, .importers = &.{"Kinds"} }, 5 },
        .{ .{ .name = "s.Lines__struct_3", .fields = &.{.{ "value", .u32 }}, .function = .{ .name = "get", .line = 7 }, .importers = &.{"Lines"} }, 7 },
        .{ .{ .name = "s.Names__struct_4", .fields = &.{.{ "value", .u32 }}, .function = .{ .name = "open", .line = 8 }, .importers = &.{"Names"} }, 8 },
        // Nothing says which of two alike, or whether it is the one a builtin makes.
        .{ .{ .name = "s.Alike__struct_5", .fields = &.{.{ "value", .u32 }}, .importers = &.{"Alike"} }, null },
        .{ .{ .name = "s.Built__struct_6", .fields = &.{.{ "value", .u32 }}, .importers = &.{"Built"} }, null },
        .{ .{ .name = "s.Refused__struct_7", .fields = &.{.{ "value", .u32 }}, .importers = &.{"Refused"} }, 14 },
        .{ .{ .name = "s.Unions__union_8", .kind = .@"union", .fields = &.{ .{ "a", .u32 }, .{ "type", .u32 } }, .importers = &.{"Unions"} }, 17 },
        .{ .{ .name = "s.Enums__enum_9", .kind = .enumeration, .fields = &.{ .{ "a", .u32 }, .{ "b", .u32 } }, .importers = &.{"Enums"} }, 18 },
        .{ .{ .name = "s.Forms__union_10", .kind = .@"union", .fields = &.{.{ "a", .u32 }}, .importers = &.{"Forms"} }, 21 },
        // Named after another declaration than the one that imports it, and imported by none.
        .{ .{ .name = "s.Other__struct_11", .fields = &.{.{ "termios", .u32 }}, .importers = &.{"Fields"} }, null },
        .{ .{ .name = "s.Fields__struct_12", .fields = &.{.{ "termios", .u32 }}, .importers = &.{} }, null },
        // Fields neither branch writes.
        .{ .{ .name = "s.Fields__struct_13", .fields = &.{.{ "other", .u32 }}, .importers = &.{"Fields"} }, null },
    };
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = source }}, &.{}, .{});
    defer project.deinit();
    const file = project.at(try project.fileAt(0));
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0].name});
        const bytes = try Compiled.Dwarf.unnamedForTests(gpa, &.{case[0]});
        defer gpa.free(bytes);
        var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
        defer c.deinit();
        const entry = for (c.dwarf.entries.items(.name), 0..) |name, i| {
            if (std.mem.eql(u8, name, case[0].name)) break @as(u32, @intCast(i)); // safe: a test's few entries
        } else return error.TestUnexpectedResult;
        const got = try typeOf(a, &project, &c, entry, 0);
        try std.testing.expectEqual(case[1], if (got) |t| lineOf(file.file, file.model.scopes[@backingInt(t.instance.scope)].first) else null);
        const taken = (got orelse continue).instance;
        try std.testing.expectEqual(entry, taken.entry);
        // From the source to the entry: the branch taken has it, and no other branch is compiled.
        const importer = case[0].importers[case[0].importers.len - 1];
        for (file.model.scopes) |s| {
            if (s.kind != .container) continue;
            const outer = file.model.declarations[@backingInt(containerDeclaration(&file.model, &file.file.tree, s.id).?)];
            if (!std.mem.eql(u8, outer.name, importer)) continue;
            const held = try containerEntry(a, &project, &c, file.id, s.id, 0);
            try std.testing.expectEqual(if (s.id == taken.scope) ContainerEntry{ .entry = entry } else .not_taken, held);
            // So is what each declares: held where the entry has it, not reached elsewhere.
            const function = case[0].function orelse continue;
            const reach = try reachIn(a, &project, &c, file.id, s.id, function.name, 0);
            try std.testing.expectEqual(if (s.id == taken.scope) Reach.held else .not_reached, reach);
        }
    }
}

test "an inferred error set the compilation left as anyerror keeps its function's name; a settled or a written one has the set's" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const inferred = "@typeInfo(@typeInfo(@TypeOf(s.f)).@\"fn\".return_type.?).error_union.error_set";
    const bytes = try Compiled.Dwarf.unnamedForTests(gpa, &.{
        .{ .name = "anyerror", .kind = .enumeration, .importers = &.{}, .typedefs = &.{ inferred, "s.Any" } },
        .{ .name = "error{A,B}", .kind = .enumeration, .fields = &.{ .{ "A", .u32 }, .{ "B", .u32 } }, .importers = &.{}, .typedefs = &.{ "@typeInfo(s.g)", "s.Set" } },
    });
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = "" }}, &.{}, .{});
    defer project.deinit();
    for ([_][2][]const u8{ .{ inferred, inferred }, .{ "s.Any", "anyerror" }, .{ "anyerror", "anyerror" }, .{ "@typeInfo(s.g)", "error{A,B}" }, .{ "s.Set", "error{A,B}" } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const entry = for (c.dwarf.entries.items(.name), 0..) |name, i| {
            if (std.mem.eql(u8, name, case[0])) break @as(u32, @intCast(i)); // safe: a test's few entries
        } else return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(case[1], (try typeOf(arena.allocator(), &project, &c, entry, 0)).?.error_set);
    }
}

test "a structure is a slice by its own name, with a sentinel or without" {
    for ([_][]const u8{ "[]u8", "[]const u8", "[:0]const u8", "[:null]?*u8", "[]align(4) u8" }) |name| try std.testing.expect(namesSlice(name));
    for ([_][]const u8{ "[*]u8", "[*:0]const u8", "[4]u8", "?[]u8", "root.List([]u8)" }) |name| try std.testing.expect(!namesSlice(name));
}

test "an instance is an error union by its own name, never by its arguments'" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    // Lines as the sample declares them: List at 3, Cell(anyerror!u32) at 14, Queue(...) at 15.
    const source = "// s\n\npub const List = struct { len: usize };\n\n\n\n\n\n\n\n\n\n\n" ++
        "fn Cell(comptime T: type) type { return struct { value: T }; }\n" ++
        "fn Queue(comptime T: type) type { return struct { items: T }; }\n";
    var project = try Project.init(gpa, &.{.{ .name = "src/s.zig", .bytes = source }}, &.{}, .{});
    defer project.deinit();
    const file = try project.fileAt(0);
    const at = (try c.fileId("src/s.zig")).?;
    const cell = c.containers.get(.{ .file = at, .line = 14 }).?;
    const queue = c.containers.get(.{ .file = at, .line = 15 }).?;
    try std.testing.expectEqual(cell, (try typeOf(a, &project, &c, cell, 0)).?.instance.entry);
    try std.testing.expectEqual(queue, (try typeOf(a, &project, &c, queue, 0)).?.instance.entry);
    const held = for (c.dwarf.entries.items(.name), 0..) |name, i| {
        if (std.mem.eql(u8, name, "anyerror!s.Cell(anyerror!u32)")) break @as(u32, @intCast(i)); // safe: a test's few entries
    } else return error.TestUnexpectedResult;
    try std.testing.expectEqual(cell, (try typeOf(a, &project, &c, held, 0)).?.error_union.instance.entry);
    // What an instance holds is read from its own members, whichever its arguments are.
    const list = project.at(file).model.scopes[1];
    try std.testing.expectEqual(.container, list.kind);
    try std.testing.expectEqual(Held.no, try typeHolds(a, &project, &c, queue, .{ .file = file, .scope = list.id }, &.{}, 0));
    for ([_][]const u8{ "anyerror!u32", "error{A,B}!s.Cell(anyerror!u32)" }) |name| try std.testing.expect(namesErrorUnion(name));
    for ([_][]const u8{ "s.Cell(anyerror!u32)", "s.Named(\"a)!\\\"!\")", "s.Pair(s.Cell(anyerror!u8),[]const u8)", "s.List" }) |name| try std.testing.expect(!namesErrorUnion(name));
}

test "an incremental build that follows no sources, or whose place has two entries, answers nothing" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.incrementalForTests(gpa);
    defer gpa.free(bytes);
    var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    // `outer` on the line the build states it at, and a function it does not hold.
    const source = "//\n//\n//\n//\n//\n//\n//\n//\n//\nfn outer() void {}\nfn unheld() void {}\n";
    var project = try Project.init(gpa, &.{.{ .name = "src/m.zig", .bytes = source }}, &.{}, .{});
    defer project.deinit();
    const file = try project.fileAt(0);
    const roots: []const *const Compiled = &.{&c};
    const model = &project.at(file).model;
    const Ask = struct {
        fn of(p: *const Project, from: []const *const Compiled, in: Project.FileId, at: *const Model, name: []const u8) !?Reach {
            const index = at.scopes[0].names.get(name) orelse return error.TestUnexpectedResult;
            const body = p.at(in).file.tree.lastToken(at.declarations[@backingInt(index)].node);
            return site(std.testing.allocator, p, from, in, body);
        }
    };
    try std.testing.expectEqual(null, try Ask.of(&project, roots, file, model, "outer"));
    try std.testing.expectEqual(null, try Ask.of(&project, roots, file, model, "unheld"));
    c.followed = project.identity;
    try std.testing.expectEqual(.held, try Ask.of(&project, roots, file, model, "outer"));
    try std.testing.expectEqual(.not_reached, try Ask.of(&project, roots, file, model, "unheld"));
    try c.unsure.put(gpa, .{ .file = (try c.fileId("src/m.zig")).?, .line = 10 }, {});
    try std.testing.expectEqual(null, try Ask.of(&project, roots, file, model, "outer"));
}

test "a type question resolves no file name: a project's names are resolved once, one per source, however many questions and files" {
    const gpa = std.testing.allocator;
    const bytes = try Compiled.Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    const questions = 40;
    // The compiled file and the project's, from a project of the one compiled file and from one
    // with six more beside it: a fixed count of names, never one per question per file.
    for ([_]usize{ 0, 6 }) |extra| {
        var c = try Compiled.init(gpa, try Compiled.Dwarf.readBytesForTests(gpa, bytes), "/pkg");
        defer c.deinit();
        var inputs: std.ArrayList(Project.Input) = .empty;
        defer inputs.deinit(gpa);
        var names: std.ArrayList([]u8) = .empty;
        defer {
            for (names.items) |name| gpa.free(name);
            names.deinit(gpa);
        }
        try inputs.append(gpa, .{ .name = "src/s.zig", .bytes = "pub const List = struct { len: usize };\n" });
        for (0..extra) |i| {
            try names.append(gpa, try gpa.print("src/other{d}.zig", .{i}));
            try inputs.append(gpa, .{ .name = names.items[i], .bytes = "pub const x: u32 = 0;\n" });
        }
        var project = try Project.init(gpa, inputs.items, &.{}, .{});
        defer project.deinit();
        const file = try project.fileAt(0);
        const compiled_file = (try compiledFile(&project, &c, file)).?;
        for (0..questions) |_| {
            try std.testing.expectEqual(@as(?Project.FileId, file), try projectFile(&project, &c, compiled_file));
            try std.testing.expectEqual(@as(?u32, compiled_file), try compiledFile(&project, &c, file));
            if (extra != 0) try std.testing.expectEqual(@as(?u32, null), try compiledFile(&project, &c, try project.fileAt(extra)));
        }
        try std.testing.expectEqual(1 + extra, c.sources.resolutions);
    }
}
