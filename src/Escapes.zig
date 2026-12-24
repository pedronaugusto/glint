//! P009 (0.8), hygiene: a pointer into a function's own frame carried out of the call, reported
//! only where the statement itself shows it. Nothing is followed through a copy, an alias or a
//! call: what a statement writes is what is read.
//!
//! A `var` declared in a function's body lives in the call's frame, which the return frees. Its
//! address (`&x`, `&x.field`, `&x[i]`), or a slice of it when it is an array (`x[a..b]`), is a
//! pointer into that frame. The cases:
//!
//! - `return` of such an address or slice (Zig refuses `return &x` itself, not a slice of a local
//!   array).
//! - a store of one, in the same statement, into a container's variable (`registered = &x`), into
//!   memory a parameter points at (`p.next = &x`, `p.* = &x`), or by `@atomicStore` there.
//!
//! A `const` of the body whose value is known only at run time lives in the frame as a `var` does
//! (`const pair = [_]u32{ n, n + 1 }; return &pair;`), and so does a literal of such values whose
//! address is taken (`&.{ term(a, n), term(b, n) }`, `&[_]u32{n}`, `&S{ .v = n }`): Zig accepts
//! each, and the pointer reads the next call's frame. A value is known only at run time where it
//! names a parameter that is not `comptime`, a `var` of the body, or such a `const`, outside a
//! type, a size and an array's `len`. A literal of known values is a constant the binary holds,
//! and a literal in an `inline fn` lives in its caller's frame: neither is reported. What the
//! statement carries is its value and each part of it a literal puts in an aggregate, or a choice
//! gives (`syntax.valuesOf`: an `if`'s or a `switch`'s results, the `break`s out of a labeled block,
//! both sides of `orelse` and `catch`): `return .{ .@"or" = &.{ ... } }`, `return switch (n) { ...,
//! else => &.{n} }`. A part under `comptime` is a constant, as the statement's own value is.
//!
//! A store the function undoes is none: a `defer` that runs after it and assigns the same place,
//! one that names the local (it may unlink the address), or a later statement, of the store's block
//! or one around it, that assigns the place with no way out before it (`current = &ctx; work();
//! current = previous;`). A local of the program's `main` lives as long as the program, so a store
//! there is none either. Nothing inside `comptime` or in a function returning `type` counts, where
//! frames are comptime memory, nor in a function the program calls only at compile time (`pub const
//! squares = table(16);`), whose constants the binary holds. Test code is read as any
//! other: a test's helper that returns its frame reads the next call's as production code does
//! (cloak's `records`, probe's `anyText`). A clean run never certifies lifetimes.
const std = @import("std");
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const binding = @import("binding.zig");
const Rule = @import("Rule.zig").Rule;
const syntax = @import("syntax.zig");
const Typed = @import("Typed.zig");
const Ast = std.zig.Ast;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const self: Walk = .{ .c = c, .rule = rule, .tree = tree, .model = model };
    var parts: std.ArrayList(Ast.Node.Index) = .empty;
    defer parts.deinit(c.allocator);
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        // What leaves the statement, and the place it is stored into (none for a return).
        const operand: Ast.Node.Index, const place: ?Ast.Node.Index = switch (tag) {
            .@"return" => .{ tree.nodeData(node).opt_node.unwrap() orelse continue, null },
            else => blk: {
                const store = self.stored(node) orelse continue;
                break :blk .{ store.value, store.place };
            },
        };
        const function = self.enclosing(node) orelse continue;
        if (place) |target| if (!self.outlives(target) or self.entry(function)) continue;
        parts.clearRetainingCapacity();
        try self.carried(operand, &parts);
        for (parts.items) |part| {
            // A part under `comptime` (`return comptime &.{f(2)}`) is a constant the binary holds.
            if (self.enclosing(part) != function) continue;
            const frame = (try self.frameAddress(part, function)) orelse continue;
            if (place) |target| {
                if (try self.restored(function, target, node, .@"defer") or try self.replaced(function, target, node)) continue;
                switch (frame) {
                    .local => |local| if (self.unlinked(function, node, local)) continue,
                    .literal => {},
                }
            }
            if (c.functionHolding(c.file, node)) |declared| if (try self.compileTimeOnly(declared, 0)) continue;
            const message = switch (frame) {
                .local => |local| blk: {
                    const name = model.declarations[@backingInt(local)].name;
                    break :blk if (place == null)
                        try c.allocator.print("returns a pointer into local '{s}', which the return frees", .{name})
                    else
                        try c.allocator.print("stores a pointer into local '{s}' where it outlives the call that frees it", .{name});
                },
                .literal => if (place == null)
                    try c.allocator.dupe(u8, "returns a pointer to a literal of run-time values, which the call's frame holds and the return frees")
                else
                    try c.allocator.dupe(u8, "stores a pointer to a literal of run-time values, which the call's frame holds, where it outlives the call"),
            };
            try c.at(rule, tree.nodeMainToken(part), message);
        }
    }
}

/// What a statement stores, and the place it stores it in.
const Store = struct { value: Ast.Node.Index, place: Ast.Node.Index };

/// What a statement carries out of the call that may point into its frame: a local of the body,
/// or a literal of run-time values whose address is taken.
const Frame = union(enum) { local: Model.Declaration.Id, literal };

const Walk = struct {
    c: *Context,
    rule: Rule,
    tree: *const Ast,
    model: *const Model,

    /// The function whose body holds `node`, or null outside one, inside `comptime`, or in a
    /// function returning `type`: all comptime frames.
    fn enclosing(self: Walk, node: Ast.Node.Index) ?Ast.Node.Index {
        var at = node;
        while (self.model.parentOf(at)) |parent| : (at = parent) {
            switch (self.tree.nodeTag(parent)) {
                .@"comptime" => return null,
                .fn_decl => {
                    var buffer: [1]Ast.Node.Index = undefined;
                    const proto = self.tree.fullFnProto(&buffer, self.tree.nodeData(parent).node_and_node[0]) orelse return null;
                    const result = proto.ast.return_type.unwrap() orelse return null;
                    if (self.tree.nodeTag(result) == .identifier and std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(result)), "type")) return null;
                    return parent;
                },
                else => {},
            }
        }
        return null;
    }

    /// The store `node` makes: an assignment, or an `@atomicStore` through a written address; null
    /// for any other statement.
    fn stored(self: Walk, node: Ast.Node.Index) ?Store {
        const tree = self.tree;
        if (tree.nodeTag(node) == .assign) {
            const place, const value = tree.nodeData(node).node_and_node;
            return .{ .value = value, .place = place };
        }
        if (!syntax.isBuiltin(tree, node, "@atomicStore")) return null;
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, node, &buffer);
        if (args.len < 3) return null;
        const pointer = syntax.ungrouped(tree, args[1]);
        if (tree.nodeTag(pointer) != .address_of) return null;
        return .{ .value = args[2], .place = tree.nodeData(pointer).node };
    }

    /// Whether `function` is a file's own `main`, the program's entry, which returns as the program
    /// ends.
    fn entry(self: Walk, function: Ast.Node.Index) bool {
        const declared = self.c.functionHolding(self.c.file, self.tree.nodeData(function).node_and_node[1]) orelse return false;
        const record = self.model.declarations[@backingInt(declared.index)];
        return record.scope == self.model.root() and std.mem.eql(u8, record.name, "main");
    }

    /// Whether the program calls `function` at compile time alone: each use of it the run reads,
    /// one at least, is a call in a container's declaration, under `comptime`, in a function
    /// returning `type`, or in another such function (three deep). Its frame is comptime memory
    /// then. A use that is no call may run it. A member of its name on a value of no known type shows
    /// no use, as a decl literal's does (`literalNames`).
    fn compileTimeOnly(self: Walk, function: binding.Decl, depth: u8) Context.Error!bool {
        const c = self.c;
        if (depth == 4) return false;
        const name = c.project.at(function.file).model.declarations[@backingInt(function.index)].name;
        const standard = try c.standard(function.file);
        var called = false;
        for (c.project.sources) |*source| {
            if (source.input.kind == .zon or source.input.external) continue;
            // Nothing of std names the program's functions.
            if (!standard and try c.standard(source.id)) continue;
            for (source.model.references) |reference| {
                if (reference.unknown == .literal_context) {
                    if (!try self.literalNames(source, reference.node, function, name)) continue;
                } else if (source.id != function.file or reference.declaration != function.index) continue;
                if (self.recursive(source, reference.node, function)) continue;
                if (!try self.calledAtCompileTime(source, reference.node, depth)) return false;
                called = true;
            }
            const tree = &source.file.tree;
            for (tree.nodes.items(.tag), 0..) |tag, i| {
                if (tag != .field_access) continue;
                const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
                if (!std.mem.eql(u8, try binding.memberName(c.allocator, tree.tokenSlice(tree.nodeData(node).node_and_token[1])), name)) continue;
                switch (try c.definition(source.id, node)) {
                    .decl => |decl| if (!std.meta.eql(decl, function)) continue,
                    .none, .unknown => continue,
                }
                if (self.recursive(source, node, function)) continue;
                if (!try self.calledAtCompileTime(source, node, depth)) return false;
                called = true;
            }
        }
        return called;
    }

    /// Whether the decl literal at `node` (`.init(n)`) names `function`, `name` its name: the type
    /// its place gives it declares it. One whose place has no known type shows no use.
    fn literalNames(self: Walk, source: *const Project.Source, node: Ast.Node.Index, function: binding.Decl, name: []const u8) Context.Error!bool {
        const c = self.c;
        const tree = &source.file.tree;
        if (!std.mem.eql(u8, try binding.memberName(c.allocator, tree.tokenSlice(tree.nodeMainToken(node))), name)) return false;
        const decls = switch (try c.literalDeclarations(source.id, node, name)) {
            .decls => |decls| decls,
            .unknown => return false,
        };
        for (decls) |decl| if (std.meta.eql(decl, function)) return true;
        return false;
    }

    /// Whether the use of `function` at `node` is its own body's: it runs where the function does.
    fn recursive(self: Walk, source: *const Project.Source, node: Ast.Node.Index, function: binding.Decl) bool {
        const holder = self.c.functionHolding(source.id, node) orelse return false;
        return std.meta.eql(holder, function);
    }

    /// Whether the use at `node` is the callee of a call evaluated at compile time.
    fn calledAtCompileTime(self: Walk, source: *const Project.Source, node: Ast.Node.Index, depth: u8) Context.Error!bool {
        const tree = &source.file.tree;
        var at = source.model.parentOf(node) orelse return false;
        var buffer: [1]Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, at) orelse return false;
        if (call.ast.fn_expr != node) return false;
        while (source.model.parentOf(at)) |parent| : (at = parent) {
            switch (tree.nodeTag(parent)) {
                .@"comptime" => return true,
                .test_decl => return false,
                .fn_decl => {
                    const holder = self.c.functionHolding(source.id, node) orelse return false;
                    return binding.typeFunction(self.c.project, holder) or try self.compileTimeOnly(holder, depth + 1);
                },
                else => {},
            }
            if (tree.fullVarDecl(parent)) |made| if (made.comptime_token != null) return true;
            var members: [2]Ast.Node.Index = undefined;
            if (tree.fullContainerDecl(&members, parent) != null) return true;
        }
        return true;
    }

    /// `written` and each part of it a literal puts in an aggregate or a choice gives, through
    /// parentheses: what the statement carries out whole. A choice's parts are its values as
    /// `syntax.valuesOf` reads them from the syntax alone (an `if`'s or a `switch`'s results, the
    /// `break`s out of a labeled block or loop, both sides of `orelse` and `catch`, through `try`
    /// and `comptime`); where it cannot, the choice is carried as itself.
    fn carried(self: Walk, written: Ast.Node.Index, out: *std.ArrayList(Ast.Node.Index)) Context.Error!void {
        const tree = self.tree;
        const node = syntax.ungrouped(tree, written);
        try out.append(self.c.allocator, node);
        var buffer: [2]Ast.Node.Index = undefined;
        if (tree.fullStructInit(&buffer, node)) |init| {
            for (init.ast.fields) |field| try self.carried(field, out);
        } else if (tree.fullArrayInit(&buffer, node)) |init| {
            for (init.ast.elements) |element| try self.carried(element, out);
        } else switch (try syntax.valuesOf(self.c.allocator, tree, self.model, node)) {
            // A value of no choosing form is its own one leaf, already carried.
            .leaves => |leaves| for (leaves) |leaf| if (leaf != node) try self.carried(leaf, out),
            .unknown => {},
        }
    }

    /// What of `function`'s own frame the written value is a pointer into: a local of its body
    /// (a `var`, or a `const` known only at run time; not `comptime`), by `&x`, by `&x.f` or `&x[i]`
    /// where `x` and each member on the way is held by value, or by a slice of an array `x`; or a
    /// literal of run-time values whose address is taken, outside an `inline fn`.
    fn frameAddress(self: Walk, written: Ast.Node.Index, function: Ast.Node.Index) Context.Error!?Frame {
        const tree = self.tree;
        const node = syntax.ungrouped(tree, written);
        switch (tree.nodeTag(node)) {
            .address_of => {
                var at = syntax.ungrouped(tree, tree.nodeData(node).node);
                var buffer: [2]Ast.Node.Index = undefined;
                if (tree.fullStructInit(&buffer, at) != null or tree.fullArrayInit(&buffer, at) != null) {
                    if (self.inlined(function) or !self.runTime(at, function, 0)) return null;
                    return .literal;
                }
                const place = at;
                while (self.holderOf(at)) |holder| at = holder;
                const d = self.variable(at, function) orelse return null;
                // Zig follows a pointer a holder on the path is, the local or a member of it, and
                // indexes through a slice: the part is in the frame where each holder is a value.
                at = place;
                while (self.holderOf(at)) |holder| : (at = holder) if (!try self.held(holder, false)) return null;
                return .{ .local = d };
            },
            .slice_open, .slice, .slice_sentinel => {
                const sliced = syntax.ungrouped(tree, (tree.fullSlice(node) orelse return null).ast.sliced);
                const d = self.variable(sliced, function) orelse return null;
                return if (try self.held(sliced, true)) .{ .local = d } else null;
            },
            else => return null,
        }
    }

    /// What the member or the element at `node` is read of; null for any other node.
    fn holderOf(self: Walk, node: Ast.Node.Index) ?Ast.Node.Index {
        return syntax.ungrouped(self.tree, switch (self.tree.nodeTag(node)) {
            .field_access => self.tree.nodeData(node).node_and_token[0],
            .array_access => self.tree.nodeData(node).node_and_node[0],
            else => return null,
        });
    }

    /// The local an identifier names, declared in `function`'s body, not `comptime`: a `var`, or a
    /// `const` whose value is known only at run time.
    fn variable(self: Walk, identifier: Ast.Node.Index, function: Ast.Node.Index) ?Model.Declaration.Id {
        if (self.tree.nodeTag(identifier) != .identifier) return null;
        const reference = self.model.reference(identifier) orelse return null;
        const d = reference.declaration orelse return null;
        const record = self.model.declarations[@backingInt(d)];
        if (record.kind != .variable or self.enclosing(record.node) != function) return null;
        const decl = self.tree.fullVarDecl(record.node) orelse return null;
        if (decl.comptime_token != null) return null;
        if (self.tree.tokenTag(decl.ast.mut_token) == .keyword_var) return d;
        const value = decl.ast.init_node.unwrap() orelse return null;
        return if (self.runTime(value, function, 0)) d else null;
    }

    /// Whether `function` is an `inline fn`, whose locals and literals live in its caller's frame.
    fn inlined(self: Walk, function: Ast.Node.Index) bool {
        var buffer: [1]Ast.Node.Index = undefined;
        const proto = self.tree.fullFnProto(&buffer, self.tree.nodeData(function).node_and_node[0]) orelse return false;
        const token = proto.extern_export_inline_token orelse return false;
        return self.tree.tokenTag(token) == .keyword_inline;
    }

    /// Whether the value of `node`, in `function`'s body, is known only at run time: it names, as
    /// a value, a parameter that is not `comptime` nor a type, a `var` of the body, or a `const` of
    /// the body whose own value is (four `const`s deep); or it calls a function of the file that
    /// is not `inline` and returns no type nor comptime number, a call outside `comptime` running
    /// at run time whatever its arguments. A name read only for its type, its size or an array's
    /// `len` is known at compile time whatever it names, as one under `comptime` is.
    fn runTime(self: Walk, node: Ast.Node.Index, function: Ast.Node.Index, depth: u8) bool {
        const tree = self.tree;
        const opens = tree.firstToken(node);
        const closes = tree.lastToken(node);
        for (tree.nodes.items(.tag), 0..) |tag, k| {
            const call = switch (tag) {
                .identifier => false,
                .call_one, .call_one_comma, .call, .call_comma => true,
                else => continue,
            };
            const found: Ast.Node.Index = @fromBackingInt(@intCast(k));
            const at = tree.nodeMainToken(found);
            if (at < opens or at > closes) continue;
            if (self.compileTime(found, node)) continue;
            if (call) {
                if (self.callsRunTime(found)) return true;
                continue;
            }
            const identifier = found;
            const reference = self.model.reference(identifier) orelse continue;
            const d = reference.declaration orelse continue;
            const record = self.model.declarations[@backingInt(d)];
            if (self.enclosing(record.node) != function) continue;
            switch (record.kind) {
                .parameter => {
                    if (record.token > 0 and tree.tokenTag(record.token - 1) == .keyword_comptime) continue;
                    if (tree.nodeTag(record.node) == .identifier) {
                        const named = tree.tokenSlice(tree.nodeMainToken(record.node));
                        if (std.mem.eql(u8, named, "type") or std.mem.eql(u8, named, "comptime_int") or std.mem.eql(u8, named, "comptime_float")) continue;
                    }
                    return true;
                },
                .variable => {
                    const decl = tree.fullVarDecl(record.node) orelse continue;
                    if (decl.comptime_token != null) continue;
                    if (tree.tokenTag(decl.ast.mut_token) == .keyword_var) return true;
                    if (depth >= 4) continue;
                    const value = decl.ast.init_node.unwrap() orelse continue;
                    if (self.runTime(value, function, depth + 1)) return true;
                },
                else => {},
            }
        }
        return false;
    }

    /// Whether `call` names a function of the file that runs at run time where it is called outside
    /// `comptime`: not `inline`, and returning neither a type nor a comptime number.
    fn callsRunTime(self: Walk, call: Ast.Node.Index) bool {
        const tree = self.tree;
        var buffer: [1]Ast.Node.Index = undefined;
        const callee = syntax.ungrouped(tree, (tree.fullCall(&buffer, call) orelse return false).ast.fn_expr);
        if (tree.nodeTag(callee) != .identifier) return false;
        const reference = self.model.reference(callee) orelse return false;
        const d = reference.declaration orelse return false;
        const record = self.model.declarations[@backingInt(d)];
        if (record.kind != .function) return false;
        var proto_buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&proto_buffer, record.node) orelse return false;
        if (proto.extern_export_inline_token) |token| if (tree.tokenTag(token) == .keyword_inline) return false;
        const result = proto.ast.return_type.unwrap() orelse return false;
        if (tree.nodeTag(result) != .identifier) return true;
        const named = tree.tokenSlice(tree.nodeMainToken(result));
        return !(std.mem.eql(u8, named, "type") or std.mem.eql(u8, named, "comptime_int") or std.mem.eql(u8, named, "comptime_float") or std.mem.eql(u8, named, "noreturn"));
    }

    /// Whether `identifier`, inside `root`, is read at compile time whatever it names: under
    /// `comptime`, a type, a builtin that reads a type or a size, or as an array's `len`.
    fn compileTime(self: Walk, identifier: Ast.Node.Index, root: Ast.Node.Index) bool {
        const tree = self.tree;
        var at = identifier;
        while (at != root) {
            const parent = self.model.parentOf(at) orelse return false;
            switch (tree.nodeTag(parent)) {
                .@"comptime", .array_type, .array_type_sentinel, .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range, .optional_type, .error_union => return true,
                .field_access => if (std.mem.eql(u8, tree.tokenSlice(tree.nodeData(parent).node_and_token[1]), "len")) return true,
                .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {
                    const name = syntax.builtinName(tree, parent) orelse "";
                    for ([_][]const u8{ "@TypeOf", "@sizeOf", "@alignOf", "@bitSizeOf", "@typeInfo", "@typeName", "@offsetOf", "@bitOffsetOf", "@hasField", "@hasDecl", "@FieldType" }) |reads| {
                        if (std.mem.eql(u8, name, reads)) return true;
                    }
                },
                else => {},
            }
            at = parent;
        }
        return false;
    }

    /// Whether the value of `holder`, a local or a part of one, is held in the local's own memory
    /// in every build: its type is known and no pointer (`array`, an array). One in code no
    /// compiled root holds is no pass: its site is counted not reached (`Context.unknownAt`).
    fn held(self: Walk, holder: Ast.Node.Index, array: bool) Context.Error!bool {
        const value = try self.c.resolveIn(self.c.file, holder);
        var each: Typed.Join = .{};
        for (Typed.valueParts(&value)) |part| each.add(part, switch (part) {
            .array => true,
            .instance, .primitive, .optional, .error_union => !array,
            .unknown => |why| blk: {
                if (why == .not_reached) try self.c.unknownAt(self.rule, self.tree.nodeMainToken(holder), why);
                break :blk null;
            },
            .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
            else => false,
        });
        return each.all() == true;
    }

    /// Whether an assignment's target outlives the call: a container's variable, or a place
    /// through a parameter (a pointer the caller holds; a parameter by value is not assignable).
    fn outlives(self: Walk, target: Ast.Node.Index) bool {
        var at = syntax.ungrouped(self.tree, target);
        var steps: usize = 0;
        while (true) : (steps += 1) switch (self.tree.nodeTag(at)) {
            .field_access, .unwrap_optional => at = syntax.ungrouped(self.tree, self.tree.nodeData(at).node_and_token[0]),
            .array_access => at = syntax.ungrouped(self.tree, self.tree.nodeData(at).node_and_node[0]),
            .deref => at = syntax.ungrouped(self.tree, self.tree.nodeData(at).node),
            else => break,
        };
        if (self.tree.nodeTag(at) != .identifier) return false;
        const reference = self.model.reference(at) orelse return false;
        const d = reference.declaration orelse return false;
        const decl = self.model.declarations[@backingInt(d)];
        return switch (decl.kind) {
            .parameter => steps != 0,
            .variable => switch (self.model.scopes[@backingInt(decl.scope)].kind) {
                .file, .container => true,
                else => false,
            },
            else => false,
        };
    }

    /// Whether a deferred statement of `function`, of the kind `deferred_by` (`defer`, which runs on
    /// every exit, or `errdefer`, on an error's), that runs after the store assigns the target
    /// again, as one of its own statements (never under a branch): a registration cleared there.
    fn restored(self: Walk, function: Ast.Node.Index, target: Ast.Node.Index, store: Ast.Node.Index, deferred_by: Ast.Node.Tag) Context.Error!bool {
        const tree = self.tree;
        const later = self.deferring(store);
        for (tree.nodes.items(.tag), 0..) |tag, i| {
            if (tag != deferred_by) continue;
            const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
            if (self.enclosing(node) != function) continue;
            if (later) |made| if (!self.runsAfter(node, made)) continue;
            const deferred = tree.nodeData(node).node;
            var buffer: [2]Ast.Node.Index = undefined;
            const statements = tree.blockStatements(&buffer, deferred) orelse &.{deferred};
            for (statements) |statement| {
                const again = self.stored(statement) orelse continue;
                if (try self.c.samePlace(self.c.file, again.place, target) == .yes) return true;
            }
        }
        return false;
    }

    /// Whether a later statement of a block that holds the store assigns the target again, and
    /// every way on from the store reaches it: between the two nothing returns, fails or jumps out
    /// of the block, but an error the function's `errdefer` clears the target on.
    fn replaced(self: Walk, function: Ast.Node.Index, target: Ast.Node.Index, store: Ast.Node.Index) Context.Error!bool {
        if (self.deferring(store) != null) return false;
        const tree = self.tree;
        const caught = try self.restored(function, target, store, .@"errdefer");
        for (0..tree.nodes.len) |i| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
            if (tree.nodeMainToken(node) <= tree.nodeMainToken(store)) continue;
            const again = self.stored(node) orelse continue;
            const block = self.model.parentOf(node) orelse continue;
            var buffer: [2]Ast.Node.Index = undefined;
            if (tree.blockStatements(&buffer, block) == null or !self.within(store, block) or self.enclosing(node) != function) continue;
            if (try self.c.samePlace(self.c.file, again.place, target) != .yes) continue;
            if (!self.leftBetween(function, block, store, node, caught)) return true;
        }
        return false;
    }

    /// Whether a `return`, a `try` (none where its error is `caught`) or a jump out of `block` is
    /// written between the statements `from` and `to`.
    fn leftBetween(self: Walk, function: Ast.Node.Index, block: Ast.Node.Index, from: Ast.Node.Index, to: Ast.Node.Index, caught: bool) bool {
        const tree = self.tree;
        for (tree.nodes.items(.tag), 0..) |tag, i| {
            const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
            const at = tree.nodeMainToken(node);
            if (at <= tree.nodeMainToken(from) or at > tree.lastToken(to)) continue;
            const out = switch (tag) {
                .@"return" => true,
                .@"try" => !caught,
                .@"break", .@"continue" => if (syntax.breakTarget(tree, self.model, node)) |left| !self.within(left, block) else true,
                else => continue,
            };
            if (out and self.enclosing(node) == function) return true;
        }
        return false;
    }

    /// Whether `node` is inside `block`, not `block` itself.
    fn within(self: Walk, node: Ast.Node.Index, block: Ast.Node.Index) bool {
        var at = node;
        while (self.model.parentOf(at)) |parent| : (at = parent) if (parent == block) return true;
        return false;
    }

    /// Whether a `defer` of `function` that runs after the store names the local: one that may
    /// unlink its address before the frame goes (`while (link.* != &waiter) ...; link.* =
    /// waiter.next;`, aegis Condition's waiter). Hygiene reports only what is certain.
    fn unlinked(self: Walk, function: Ast.Node.Index, store: Ast.Node.Index, local: Model.Declaration.Id) bool {
        const tree = self.tree;
        const later = self.deferring(store);
        for (tree.nodes.items(.tag), 0..) |tag, i| {
            if (tag != .@"defer") continue;
            const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
            if (self.enclosing(node) != function) continue;
            if (later) |made| if (!self.runsAfter(node, made)) continue;
            const deferred = tree.nodeData(node).node;
            const opens = tree.firstToken(deferred);
            const closes = tree.lastToken(deferred);
            for (tree.nodes.items(.tag), 0..) |named, k| {
                if (named != .identifier) continue;
                const identifier: Ast.Node.Index = @fromBackingInt(@intCast(k));
                const at = tree.nodeMainToken(identifier);
                if (at < opens or at > closes) continue;
                const reference = self.model.reference(identifier) orelse continue;
                if (reference.declaration == local) return true;
            }
        }
        return false;
    }

    /// The `defer` or `errdefer` that runs `node`, if one of its function does.
    fn deferring(self: Walk, node: Ast.Node.Index) ?Ast.Node.Index {
        var at = node;
        while (self.model.parentOf(at)) |parent| : (at = parent) switch (self.tree.nodeTag(parent)) {
            .@"defer", .@"errdefer" => return parent,
            .fn_decl => return null,
            else => {},
        };
        return null;
    }

    /// Whether the `defer` `node` runs after the defer `other` as their scopes exit: it is
    /// declared before it in a block that holds it.
    fn runsAfter(self: Walk, node: Ast.Node.Index, other: Ast.Node.Index) bool {
        if (node == other or self.tree.nodeMainToken(node) >= self.tree.nodeMainToken(other)) return false;
        const block = self.model.parentOf(node) orelse return false;
        var at = other;
        while (self.model.parentOf(at)) |parent| : (at = parent) if (parent == block) return true;
        return false;
    }
};
