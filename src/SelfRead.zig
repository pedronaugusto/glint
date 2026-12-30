//! Correctness: an assignment whose untyped literal reads the place it is assigned to, after that
//! place has changed. Zig builds `.{ ... }` where it goes, field by field, in the order written:
//! - an optional or an error union is marked as holding a value, and a tagged union takes its new
//!   tag, before the first field is worked out, so a test of it there sees the new state
//!   (`e.o = .{ .n = if (e.o) |p| p.n + 1 else 0 }` never takes the `else`);
//! - a field or an element is in place before the next is worked out, so the next reads the new one
//!   (`p.* = .{ .x = p.y, .y = p.x }` leaves both the same; `a, b = .{ b, a }` too).
//! The literal is built in place where it is the value assigned, or one an `if`, a `switch`, an
//! `orelse` or `catch`, a labeled block or a loop gives, and each untyped literal inside one that
//! is. Not in place, so read before the store and right: a literal with its type written
//! (`P{ ... }`), one inside `@as`, `@unionInit` or a call's arguments, and the operand of the `if`
//! or `switch` around it.
//! A read is the path the source writes from the same declaration, member by member; `.*` and `.?`
//! on the way to a member are the member's own. A call in the literal reads what the one function
//! it calls reads of the parameter handed the place, or a place that holds it, in a statement of
//! the body's own that every run reaches; a parameter it may write through is read at its first use
//! alone.
//! Not reported, as it reads what was there: a field that reads itself or a later one, a field
//! written with its own value, a `.?` or a test whose other side is `unreachable` (the code says the
//! optional is set), a union's payload under the tag it takes, an address (`&p.x`) and an array's
//! `.len`. Not read, so the silence claims nothing: an alias, a capture by pointer, an index that is
//! no literal beside an element written, a value that assigns to a name the target uses, and a
//! call's callee that calls another.
const std = @import("std");
const Ast = std.zig.Ast;
const Node = Ast.Node.Index;
const Context = @import("RuleContext.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig").Rule;
const Typed = @import("Typed.zig");
const Written = @import("Written.zig");
const binding = @import("binding.zig");
const syntax = @import("syntax.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (0..tree.nodes.len) |i| {
        const node: Node = @fromBackingInt(@intCast(i)); // safe: a tree's nodes are counted in u32
        if (tree.nodeTag(node) == .assign_destructure) {
            try destructured(c, rule, node);
            continue;
        }
        const assigned = syntax.assignment(tree, node) orelse continue;
        if (assigned.operator != null or !holdsLiteral(tree, assigned.value)) continue;
        const target = (try pathTo(c, c.file, assigned.target)) orelse continue;
        var walk = (try Walk.of(c, rule, &.{assigned.target}, assigned.value)) orelse continue;
        try walk.place(assigned.value, target);
    }
}

/// `a, b = .{ b, a }`: each element goes to its own target, in order.
fn destructured(c: *Context, rule: Rule, node: Node) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const whole = tree.assignDestructure(node);
    var buffer: [2]Node = undefined;
    const literal = tree.fullArrayInit(&buffer, syntax.ungrouped(tree, whole.ast.value_expr)) orelse return;
    if (literal.ast.type_expr != .none or literal.ast.elements.len != whole.ast.variables.len) return;
    var walk = (try Walk.of(c, rule, whole.ast.variables, whole.ast.value_expr)) orelse return;
    for (literal.ast.elements, whole.ast.variables) |element, variable| {
        // A `const` or `var` among the targets is new here: nothing before could be read of it.
        const target = (if (tree.fullVarDecl(variable) == null) try pathTo(c, c.file, variable) else null) orelse {
            try walk.evaluated(element, &.{});
            continue;
        };
        try walk.place(element, target);
        try walk.wrote(element, target);
    }
}

/// Whether an untyped literal is written in `value`: a `.` before a brace.
fn holdsLiteral(tree: *const Ast, value: Node) bool {
    for (tree.firstToken(value)..tree.lastToken(value)) |i| {
        const token: Ast.TokenIndex = @intCast(i);
        if (tree.tokenTag(token) == .period and tree.tokenTag(token + 1) == .l_brace) return true;
    }
    return false;
}

/// One step from a place to a part of it.
const Step = union(enum) {
    member: []const u8,
    /// An element whose index is a literal.
    element: u64,
    /// An element at any other index, as its file writes it.
    index: struct { tree: *const Ast, node: Node },
    deref,
    unwrap,

    fn same(a: Step, b: Step) bool {
        return switch (a) {
            .member => |name| b == .member and std.mem.eql(u8, name, b.member),
            .element => |n| b == .element and n == b.element,
            .index => |at| b == .index and at.tree == b.index.tree and Written.sameTokens(at.tree, at.node, b.index.node),
            .deref, .unwrap => std.meta.activeTag(a) == std.meta.activeTag(b),
        };
    }
};

/// A place: the declaration its text starts at, and the steps from it.
const Path = struct {
    root: Model.Declaration.Id,
    steps: []const Step,

    /// Whether `inner` is `path` or a part of it.
    fn holds(path: Path, inner: Path) bool {
        if (path.root != inner.root or path.steps.len > inner.steps.len) return false;
        for (path.steps, inner.steps[0..path.steps.len]) |a, b| if (!a.same(b)) return false;
        return true;
    }

    fn eql(a: Path, b: Path) bool {
        return a.steps.len == b.steps.len and a.holds(b);
    }

    /// `path` and then `more`. A `.*` or `.?` a member or an element follows is no step of its own:
    /// `p.*.x`, `p.?.x` and `p.x` are one place.
    fn then(path: Path, c: *Context, more: []const Step) Context.Error!Path {
        var steps: std.ArrayList(Step) = .empty;
        try steps.appendSlice(c.allocator, path.steps);
        for (more) |step| {
            if (step != .deref and step != .unwrap) while (steps.last()) |last| {
                if (last != .deref and last != .unwrap) break;
                _ = steps.pop();
            };
            try steps.append(c.allocator, step);
        }
        return .{ .root = path.root, .steps = steps.items };
    }
};

/// The place `node` names, or null where it is not a name and steps from it that run no code.
fn pathTo(c: *Context, file: Project.FileId, node: Node) Context.Error!?Path {
    const tree = &c.project.at(file).file.tree;
    const model = &c.project.at(file).model;
    var back: std.ArrayList(Step) = .empty;
    var at = syntax.ungrouped(tree, node);
    const root = while (true) {
        switch (tree.nodeTag(at)) {
            .identifier => break (model.reference(at) orelse return null).declaration orelse return null,
            .field_access => {
                const holder, const name = tree.nodeData(at).node_and_token;
                try back.append(c.allocator, .{ .member = try Model.identifier(c.allocator, tree.tokenSlice(name)) });
                at = holder;
            },
            .array_access => {
                const holder, const index = tree.nodeData(at).node_and_node;
                if (Written.mayRun(tree, index)) return null;
                const literal = Written.literalInteger(tree, index);
                try back.append(c.allocator, if (literal != null and literal.? <= std.math.maxInt(u64)) .{ .element = @intCast(literal.?) } else .{ .index = .{ .tree = tree, .node = index } });
                at = holder;
            },
            .deref => {
                try back.append(c.allocator, .deref);
                at = tree.nodeData(at).node;
            },
            .unwrap_optional => {
                try back.append(c.allocator, .unwrap);
                at = tree.nodeData(at).node_and_token[0];
            },
            else => return null,
        }
        at = syntax.ungrouped(tree, at);
    };
    std.mem.reverse(Step, back.items);
    return try (Path{ .root = root, .steps = &.{} }).then(c, back.items);
}

/// The whole path expression the name `node` starts: past the members, elements, `.*`, `.?` and
/// parentheses around it.
fn wholePath(tree: *const Ast, model: *const Model, node: Node) Node {
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) switch (tree.nodeTag(parent)) {
        .field_access, .deref, .unwrap_optional, .grouped_expression => {},
        .array_access => if (tree.nodeData(parent).node_and_node[0] != at) return at,
        else => return at,
    };
    return at;
}

/// What an assignment has changed before the expression now evaluated.
const State = struct {
    /// The places a literal being built has marked: an optional, an error union or a tagged union
    /// is set there already. `takes` is the one field that literal gives, a union's new tag.
    marked: std.ArrayList(Marked) = .empty,
    /// The fields and elements already in place.
    stored: std.ArrayList(Path) = .empty,

    const Marked = struct { path: Path, takes: ?[]const u8 };
};

/// How a read sees the new state.
const Seen = enum {
    set,
    other_payload,
    stored,

    fn text(seen: Seen) []const u8 {
        return switch (seen) {
            .set => "the literal has already marked it as set",
            .other_payload => "the literal has already given its union another tag",
            .stored => "the literal has already written it",
        };
    }
};

/// The walk over one assignment's value, in the order Zig evaluates it. It ends at its first
/// finding: what follows reads the same changed place.
const Walk = struct {
    c: *Context,
    rule: Rule,
    /// Each name in the value of a declaration a target starts at.
    names: []const Node,
    /// The calls in the value.
    calls: []const Typed.calls.Call,
    state: State = .{},
    done: bool = false,

    /// Null where the value reads no name a target starts at, or assigns to a name a target uses.
    fn of(c: *Context, rule: Rule, targets: []const Node, value: Node) Context.Error!?Walk {
        const tree = &c.project.at(c.file).file.tree;
        const model = &c.project.at(c.file).model;
        // What the targets name: true for one a target starts at.
        var used: std.AutoHashMapUnmanaged(Model.Declaration.Id, bool) = .empty;
        for (model.references) |reference| {
            const to = reference.declaration orelse continue;
            for (targets) |target| {
                if (!within(tree, target, reference.token)) continue;
                const entry = try used.getOrPutValue(c.allocator, to, false);
                if (reference.token == tree.firstToken(target)) entry.value_ptr.* = true;
            }
        }
        var names: std.ArrayList(Node) = .empty;
        for (model.references) |reference| {
            if (!within(tree, value, reference.token)) continue;
            const starts = used.get(reference.declaration orelse continue) orelse continue;
            const path = wholePath(tree, model, reference.node);
            if (model.parentOf(path)) |parent| if (syntax.assignment(tree, parent)) |inner| if (inner.target == path) return null;
            if (starts) try names.append(c.allocator, reference.node);
        }
        if (names.items.len == 0) return null;
        var calls: std.ArrayList(Typed.calls.Call) = .empty;
        for (try c.callsIn(c.file)) |call| if (within(tree, value, tree.firstToken(call.node))) try calls.append(c.allocator, call);
        return .{ .c = c, .rule = rule, .names = names.items, .calls = calls.items };
    }

    /// Walks `node`, whose value Zig builds at `at`.
    fn place(w: *Walk, node: Node, at: Path) Context.Error!void {
        if (w.done) return;
        const c = w.c;
        const tree = &c.project.at(c.file).file.tree;
        const model = &c.project.at(c.file).model;
        const value = syntax.ungrouped(tree, node);
        var buffer: [2]Node = undefined;
        if (tree.fullStructInit(&buffer, value)) |literal| {
            if (literal.ast.type_expr != .none or literal.ast.fields.len == 0) return w.evaluated(value, &.{});
            const fields = try c.allocator.dupe(Node, literal.ast.fields);
            const parts = try c.allocator.alloc(Step, fields.len);
            for (fields, parts) |field, *part| part.* = .{ .member = try Model.identifier(c.allocator, tree.tokenSlice(tree.firstToken(field) - 2)) };
            return w.built(fields, parts, at);
        }
        if (tree.fullArrayInit(&buffer, value)) |literal| {
            if (literal.ast.type_expr != .none) return w.evaluated(value, &.{});
            const elements = try c.allocator.dupe(Node, literal.ast.elements);
            const parts = try c.allocator.alloc(Step, elements.len);
            for (parts, 0..) |*part, i| part.* = .{ .element = i };
            return w.built(elements, parts, at);
        }
        if (tree.fullIf(value)) |branch| {
            const otherwise = branch.ast.else_expr.unwrap() orelse return w.evaluated(value, &.{});
            try w.evaluated(branch.ast.cond_expr, &.{});
            try w.place(branch.ast.then_expr, at);
            return w.place(otherwise, at);
        }
        switch (tree.nodeTag(value)) {
            .@"orelse", .@"catch" => {
                const first, const otherwise = tree.nodeData(value).node_and_node;
                try w.evaluated(first, &.{});
                return w.place(otherwise, at);
            },
            .@"comptime", .@"nosuspend" => return w.place(tree.nodeData(value).node, at),
            else => {},
        }
        // What a switch's prongs, a labeled block's or a loop's `break`s and a loop's `else` give.
        var given: std.ArrayList(Node) = .empty;
        if (tree.fullSwitch(value)) |choice| {
            for (choice.ast.cases) |case| try given.append(c.allocator, tree.fullSwitchCase(case).?.ast.target_expr); // unreachable: a switch's cases are prongs
        }
        const otherwise = if (tree.fullWhile(value)) |loop| loop.ast.else_expr else if (tree.fullFor(value)) |loop| loop.ast.else_expr else .none;
        if (otherwise.unwrap()) |last| try given.append(c.allocator, last);
        if (given.items.len != 0 or isBlock(tree, value)) try given.appendSlice(c.allocator, try syntax.breaksOut(c.allocator, tree, model, value));
        try w.evaluated(value, given.items);
        for (given.items) |each| try w.place(each, at);
    }

    /// Walks the fields or elements an untyped literal builds at `at`, each at its part of it.
    fn built(w: *Walk, values: []const Node, parts: []const Step, at: Path) Context.Error!void {
        const c = w.c;
        const stored = w.state.stored.items.len;
        const takes: ?[]const u8 = if (parts.len == 1 and parts[0] == .member) parts[0].member else null;
        try w.state.marked.append(c.allocator, .{ .path = at, .takes = takes });
        for (values, parts) |value, part| {
            const to = try at.then(c, &.{part});
            try w.place(value, to);
            try w.wrote(value, to);
        }
        w.state.stored.shrinkRetainingCapacity(stored);
        _ = w.state.marked.pop();
    }

    /// `value` is in place at `to`, a change unless it is what was there.
    fn wrote(w: *Walk, value: Node, to: Path) Context.Error!void {
        if (try pathTo(w.c, w.c.file, value)) |own| if (own.eql(to)) return;
        try w.state.stored.append(w.c.allocator, to);
    }

    /// Reports the first read in `node`, but in what `apart` holds, that sees the new state.
    fn evaluated(w: *Walk, node: Node, apart: []const Node) Context.Error!void {
        if (w.state.marked.items.len == 0 and w.state.stored.items.len == 0) return;
        const c = w.c;
        const tree = &c.project.at(c.file).file.tree;
        const model = &c.project.at(c.file).model;
        for (w.names) |name| {
            if (w.done) return;
            const token = tree.nodeMainToken(name);
            if (!counts(tree, node, apart, token) or !runs(tree, model, name, node)) continue;
            const read = wholePath(tree, model, name);
            const path = (try pathTo(c, c.file, read)) orelse continue;
            const seen = switch (try w.sees(c.file, read, path)) {
                .no => continue,
                .unknown => |why| {
                    try c.undecidedAt(w.rule, token, why);
                    continue;
                },
                .yes => |seen| seen,
            };
            w.done = true;
            try c.at(w.rule, token, try c.allocator.print("{s} when `{s}` is read here: `.{{ ... }}` is built in the place it is assigned to; read it in a statement before, or write the literal's type", .{ seen.text(), tree.getNodeSource(read) }));
        }
        for (w.calls) |call| {
            if (w.done) return;
            const token = tree.firstToken(call.node);
            if (!counts(tree, node, apart, token) or !runs(tree, model, call.node, node)) continue;
            try w.called(call);
        }
    }

    /// Reports `call` where the function it calls reads the new state through what it is handed.
    fn called(w: *Walk, call: Typed.calls.Call) Context.Error!void {
        const c = w.c;
        const tree = &c.project.at(c.file).file.tree;
        const function = switch (call.callee) {
            .function => |function| function,
            .choice, .any => return,
        };
        const args = switch (call.args) {
            .known => |known| known,
            .unknown => return,
        };
        for (args, 0..) |argument, position| {
            const given = syntax.ungrouped(tree, argument);
            const by_address = tree.nodeTag(given) == .address_of;
            const handed = (try pathTo(c, c.file, if (by_address) tree.nodeData(given).node else given)) orelse continue;
            if (!for (w.names) |name| {
                if (within(tree, given, tree.nodeMainToken(name))) break true;
            } else false) continue;
            const read, const seen = (try w.readBy(function, position, handed, by_address)) orelse continue;
            w.done = true;
            const token = tree.lastToken(call.callee_expr);
            return c.at(w.rule, token, try c.allocator.print("`{s}` reads `{s}`, and {s}: `.{{ ... }}` is built in the place it is assigned to; make the call in a statement before, or write the literal's type", .{ tree.tokenSlice(token), c.project.at(function.file).file.tree.getNodeSource(read), seen.text() }));
        }
    }

    /// The first read of the new state `function` makes through its parameter `position`, handed
    /// `handed` or its address, in every run of its body.
    fn readBy(w: *Walk, function: binding.Decl, position: usize, handed: Path, by_address: bool) Context.Error!?struct { Node, Seen } {
        const c = w.c;
        const source = c.project.at(function.file);
        const tree = &source.file.tree;
        const model = &source.model;
        const proto = model.declarations[@backingInt(function.index)].node;
        // A function is declared at its prototype, whose parent holds the body; an extern one has none.
        const holder = model.parentOf(proto) orelse return null;
        if (tree.nodeTag(holder) != .fn_decl) return null;
        const body = tree.nodeData(holder).node_and_node[1];
        const parameter, const reads_only = parameterAt(tree, model, proto, position) orelse return null;
        var first = true;
        for (model.references) |reference| {
            if (reference.declaration != parameter or !within(tree, body, reference.token)) continue;
            // What a parameter that may be written through holds is known at its first use alone.
            if (!reads_only and !first) return null;
            first = false;
            if (!straight(tree, model, holder, reference.node, body)) continue;
            const read = wholePath(tree, model, reference.node);
            var steps = ((try pathTo(c, function.file, read)) orelse continue).steps;
            if (by_address) {
                // The address itself reads nothing; its `.*` is the place handed.
                if (steps.len == 0) continue;
                if (steps[0] == .deref) steps = steps[1..];
            }
            switch (try w.sees(function.file, read, try handed.then(c, steps))) {
                .yes => |seen| return .{ read, seen },
                .no, .unknown => {},
            }
        }
        return null;
    }

    const Sees = union(enum) { yes: Seen, no, unknown: binding.Unknown };

    /// Whether the expression `read` of `file`, which names the place `path`, reads what the
    /// assignment has changed.
    fn sees(w: *Walk, file: Project.FileId, read: Node, path: Path) Context.Error!Sees {
        const c = w.c;
        const tree = &c.project.at(file).file.tree;
        const model = &c.project.at(file).model;
        const parent = model.parentOf(read) orelse return .no;
        if (tree.nodeTag(parent) == .address_of) return .no;
        if (syntax.assignment(tree, parent)) |inner| if (inner.target == read and inner.operator == null) return .no;
        if (tree.nodeTag(parent) == .assign_destructure and tree.assignDestructure(parent).ast.value_expr != read) return .no;
        if (tree.fullSlice(parent)) |slice| if (slice.ast.sliced == read) switch (try c.resolveIn(file, read)) {
            // Slicing an array takes its address; slicing a pointer reads it.
            .pointer => {},
            .unknown => |why| return if (w.touches(path)) .{ .unknown = why } else .no,
            .primitive, .container, .instance, .function, .array, .optional, .error_union, .error_set, .alternatives => return .no,
        };
        var buffer: [1]Node = undefined;
        // A method or a function held in a field: what the call hands on is `called`'s.
        if (tree.fullCall(&buffer, parent)) |call| if (call.ast.fn_expr == read) return .no;
        for (w.state.marked.items) |marked| {
            if (marked.path.eql(path)) switch (tested(tree, model, read)) {
                .yes => return .{ .yes = .set },
                .settled => return .no,
                .no => switch (try marks(c, try c.resolveIn(file, read))) {
                    .yes => return .{ .yes = .set },
                    .no => {},
                    .unknown => |why| return .{ .unknown = why },
                },
            };
            const takes = marked.takes orelse continue;
            if (!marked.path.holds(path) or path.steps.len == marked.path.steps.len) continue;
            const part = path.steps[marked.path.steps.len];
            if (part != .member or std.mem.eql(u8, part.member, takes)) continue;
            if (try w.payload(file, read, path.steps[marked.path.steps.len..], part.member)) return .{ .yes = .other_payload };
        }
        for (w.state.stored.items) |stored| {
            if (!stored.holds(path)) continue;
            // An array's length is its type's; a slice's is a word of it, written with it.
            if (path.steps.len > stored.steps.len and path.steps[path.steps.len - 1] == .member and std.mem.eql(u8, path.steps[path.steps.len - 1].member, "len")) {
                const length = syntax.ungrouped(tree, read);
                // A length handed on is a value of its own.
                if (tree.nodeTag(length) != .field_access) return .no;
                switch (try c.resolveIn(file, tree.nodeData(length).node_and_token[0])) {
                    .pointer => |pointer| if (pointer.size != .slice) return .no,
                    .unknown => |why| return .{ .unknown = why },
                    .array => return .no,
                    .primitive, .container, .instance, .function, .optional, .error_union, .error_set, .alternatives => {},
                }
            }
            return .{ .yes = .stored };
        }
        return .no;
    }

    fn touches(w: *const Walk, path: Path) bool {
        return for (w.state.stored.items) |stored| {
            if (stored.holds(path)) break true;
        } else false;
    }

    /// Whether `name` is a payload of a tagged union: of the place `read` reaches `past` steps from.
    fn payload(w: *Walk, file: Project.FileId, read: Node, past: []const Step, name: []const u8) Context.Error!bool {
        const c = w.c;
        const tree = &c.project.at(file).file.tree;
        var at = syntax.ungrouped(tree, read);
        var left: usize = 0;
        for (past) |step| left += @intFromBool(step != .deref and step != .unwrap);
        while (left > 0) : (at = syntax.ungrouped(tree, at)) switch (tree.nodeTag(at)) {
            .field_access => {
                at = tree.nodeData(at).node_and_token[0];
                left -= 1;
            },
            .array_access => {
                at = tree.nodeData(at).node_and_node[0];
                left -= 1;
            },
            .deref => at = tree.nodeData(at).node,
            .unwrap_optional => at = tree.nodeData(at).node_and_token[0],
            else => return false,
        };
        const holder = switch (try c.resolveIn(file, at)) {
            .instance => |container| container,
            .pointer => |pointer| if (pointer.child.* == .instance) pointer.child.instance else return false,
            .unknown, .primitive, .container, .function, .array, .optional, .error_union, .error_set, .alternatives => return false,
        };
        return tagged(c, holder) and fieldNamed(c, holder, name);
    }
};

/// Whether `token` is one of `node`'s.
fn within(tree: *const Ast, node: Node, token: Ast.TokenIndex) bool {
    return tree.firstToken(node) <= token and token <= tree.lastToken(node);
}

/// Whether `token` is in `node` and in nothing `apart` holds.
fn counts(tree: *const Ast, node: Node, apart: []const Node, token: Ast.TokenIndex) bool {
    if (!within(tree, node, token)) return false;
    for (apart) |each| if (within(tree, each, token)) return false;
    return true;
}

fn isBlock(tree: *const Ast, node: Node) bool {
    var buffer: [2]Node = undefined;
    return tree.blockStatements(&buffer, node) != null;
}

/// Whether the name or call `node`, a part of `value`, is evaluated as the program runs: in no
/// `@TypeOf`, and in no function declared there.
fn runs(tree: *const Ast, model: *const Model, node: Node, value: Node) bool {
    var at = node;
    while (at != value) : (at = model.parentOf(at) orelse return true) {
        if (syntax.isBuiltin(tree, at, "@TypeOf") or tree.nodeTag(at) == .fn_decl) return false;
    }
    return !syntax.isBuiltin(tree, value, "@TypeOf");
}

/// Whether `read` stands where only whether it is set, or which tag it has, is asked. `settled`
/// where the other answer is `unreachable`: the code says which it is.
fn tested(tree: *const Ast, model: *const Model, read: Node) enum { yes, settled, no } {
    const parent = model.parentOf(read) orelse return .no;
    if (tree.fullIf(parent)) |branch| {
        if (branch.ast.cond_expr != read) return .no;
        const otherwise = branch.ast.else_expr.unwrap() orelse return .yes;
        return if (never(tree, otherwise)) .settled else .yes;
    }
    if (tree.fullWhile(parent)) |loop| return if (loop.ast.cond_expr == read) .yes else .no;
    if (tree.fullSwitch(parent)) |choice| return if (choice.ast.condition == read) .yes else .no;
    switch (tree.nodeTag(parent)) {
        .@"orelse", .@"catch" => {
            const first, const otherwise = tree.nodeData(parent).node_and_node;
            if (first != read) return .no;
            return if (never(tree, otherwise)) .settled else .yes;
        },
        .equal_equal, .bang_equal => {
            const left, const right = tree.nodeData(parent).node_and_node;
            const other = syntax.ungrouped(tree, if (left == read) right else left);
            if (tree.nodeTag(other) == .enum_literal) return .yes;
            return if (tree.nodeTag(other) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(other)), "null")) .yes else .no;
        },
        else => return .no,
    }
}

fn never(tree: *const Ast, node: Node) bool {
    const at = syntax.ungrouped(tree, node);
    return tree.nodeTag(at) == .unreachable_literal or syntax.isBuiltin(tree, at, "@panic");
}

/// Whether a value of `value`'s type holds a mark a literal sets before its fields: whether it is
/// there, or which tag it has.
fn marks(c: *Context, value: Typed.Value) Context.Error!binding.Is {
    return switch (value) {
        .unknown => |why| .{ .unknown = why },
        .optional, .error_union => .yes,
        .instance => |of| if (tagged(c, of)) .yes else .no,
        .alternatives => |each| for (each) |one| {
            const is = try marks(c, one);
            if (is != .yes) break is;
        } else .yes,
        .primitive, .container, .function, .pointer, .array, .error_set => .no,
    };
}

/// Whether `of` is a union that keeps its tag: `union(enum)` or `union(Kind)`.
fn tagged(c: *Context, of: Typed.Container) bool {
    const source = c.project.at(of.file);
    var buffer: [2]Node = undefined;
    const container = source.file.tree.fullContainerDecl(&buffer, source.model.scopes[@backingInt(of.scope)].node) orelse return false;
    return source.file.tree.tokenTag(container.ast.main_token) == .keyword_union and (container.ast.enum_token != null or container.ast.arg != .none) and container.layout_token == null;
}

fn fieldNamed(c: *Context, of: Typed.Container, name: []const u8) bool {
    const source = c.project.at(of.file);
    const tree = &source.file.tree;
    var buffer: [2]Node = undefined;
    const container = tree.fullContainerDecl(&buffer, source.model.scopes[@backingInt(of.scope)].node) orelse return false;
    for (container.ast.members) |member| {
        const field = source.model.containerField(tree, member) orelse continue;
        if (std.mem.eql(u8, tree.tokenSlice(field.ast.main_token), name)) return true;
    }
    return false;
}

/// The function's parameter `index`, and whether its written type is a pointer to a constant, which
/// the function writes nothing through. Null for one with no name.
fn parameterAt(tree: *const Ast, model: *const Model, function: Node, index: usize) ?struct { Model.Declaration.Id, bool } {
    var buffer: [1]Node = undefined;
    const proto = tree.fullFnProto(&buffer, function) orelse return null;
    var it = proto.iterate(tree);
    var at: usize = 0;
    while (it.next()) |parameter| : (at += 1) {
        if (at != index) continue;
        const token = parameter.name_token orelse return null;
        const reads_only = if (parameter.type_expr) |written| if (tree.fullPtrType(syntax.ungrouped(tree, written))) |pointer| pointer.const_token != null else false else false;
        for (model.declarations, 0..) |each, i| if (each.token == token) return .{ @fromBackingInt(@intCast(i)), reads_only };
        return null;
    }
    return null;
}

/// Whether every run of `body` that returns no error first evaluates `node`: after no `return` it
/// is not part of, no `break` or `continue`, and in no branch, loop or `defer`.
fn straight(tree: *const Ast, model: *const Model, function: Node, node: Node, body: Node) bool {
    const token = tree.firstToken(node);
    for (model.returnsOf(function)) |each| if (tree.lastToken(each.node) < token) return false;
    for (tree.firstToken(body)..token) |i| switch (tree.tokenTag(@intCast(i))) {
        .keyword_break, .keyword_continue => return false,
        else => {},
    };
    var child = node;
    while (model.parentOf(child)) |parent| : (child = parent) {
        if (parent == body) return true;
        if (tree.fullIf(parent)) |branch| if (branch.ast.cond_expr != child) return false;
        if (tree.fullWhile(parent)) |loop| if (loop.ast.cond_expr != child) return false;
        if (tree.fullFor(parent)) |loop| if (!for (loop.ast.inputs) |input| {
            if (input == child) break true;
        } else false) return false;
        if (syntax.isBuiltin(tree, parent, "@TypeOf")) return false;
        switch (tree.nodeTag(parent)) {
            .@"orelse", .@"catch", .bool_and, .bool_or => if (tree.nodeData(parent).node_and_node[0] != child) return false,
            .switch_case_one, .switch_case_inline_one, .switch_case, .switch_case_inline, .@"defer", .@"errdefer", .fn_decl => return false,
            else => {},
        }
    }
    return false;
}

const one_rule = @import("one_rule_test.zig");

/// What the tests' sources declare.
const declared = "const P = struct { x: u32, y: u32 }; const E = struct { o: ?P = null, r: error{Bad}!P = error.Bad }; const U = union(enum) { a: u32, b: u32 }; const H = struct { u: U }; const S = struct { f: P, o: ?P = null, n: u32 = 0 }; fn same(p: P) P { return p; }\n";

fn expectEach(found: usize, bodies: []const []const u8) !void {
    for (bodies) |body| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ declared, body });
        defer std.testing.allocator.free(source);
        try one_rule.expectFindings(check, source, found);
    }
}

test "self read: a test of the optional, error union or union the literal has marked" {
    try expectEach(1, &.{
        "pub fn f(e: *E) void { e.o = .{ .x = if (e.o) |p| p.x + 1 else 0, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = (e.o orelse P{ .x = 5, .y = 0 }).x, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = 1, .y = if (null != e.o) 5 else 6 }; }",
        "pub fn f(e: *E) void { e.r = .{ .x = if (e.r) |p| p.x else |_| 5, .y = 1 }; }",
        "pub fn f(o: *?P) void { o.* = .{ .x = if (o.* == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: *E) void { e.*.o = .{ .x = if ((e.o) == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: []E, i: usize) void { e[i].o = .{ .x = if (e[i].o == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = @max(1, if (e.o) |p| p.x else 5), .y = 1 }; }",
        "pub fn f(h: *H) void { h.u = .{ .b = if (h.u == .a) 5 else 6 }; }",
        "pub fn f(h: *H) void { h.u = .{ .b = switch (h.u) { .a => |v| v + 1, .b => |v| v } }; }",
        // One finding for a statement, however many reads.
        "pub fn f(e: *E) void { e.o = .{ .x = if (e.o == null) 5 else 6, .y = if (e.o == null) 5 else 6 }; }",
    });
}

test "self read: the literal a branch, a block or a loop gives is built in place" {
    try expectEach(1, &.{
        "pub fn f(e: *E) void { e.o = (.{ .x = if (e.o == null) 5 else 6, .y = 1 }); }",
        "pub fn f(e: *E, c: bool) void { e.o = if (c) .{ .x = if (e.o == null) 5 else 6, .y = 1 } else null; }",
        "pub fn f(e: *E, n: u32) void { e.o = switch (n) { 1 => .{ .x = if (e.o == null) 5 else 6, .y = 1 }, else => null }; }",
        "pub fn f(e: *E, m: ?P) void { e.o = m orelse .{ .x = if (e.o == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: *E, m: error{Bad}!P) void { e.o = m catch .{ .x = if (e.o == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = b: { break :b .{ .x = if (e.o == null) 5 else 6, .y = 1 }; }; }",
        "pub fn f(e: *E) void { e.o = while (true) { break .{ .x = if (e.o == null) 5 else 6, .y = 1 }; } else null; }",
        "pub fn f(e: *E, n: []const u32) void { e.o = for (n) |_| { break .{ .x = if (e.o == null) 5 else 6, .y = 1 }; } else null; }",
        "pub fn f(s: *S) void { s.* = .{ .f = .{ .x = 1, .y = 2 }, .o = .{ .x = if (s.o == null) 5 else 6, .y = 1 } }; }",
    });
}

test "self read: what is built apart, or read before the literal is begun, is right" {
    try expectEach(0, &.{
        "pub fn f(e: *E) void { e.o = P{ .x = if (e.o) |p| p.x + 1 else 5, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = @as(?P, .{ .x = if (e.o == null) 5 else 6, .y = 1 }); }",
        "pub fn f(e: *E) void { e.o = same(.{ .x = if (e.o == null) 5 else 6, .y = 1 }); }",
        "pub fn f(h: *H) void { h.u = @unionInit(U, \"b\", if (h.u == .a) 5 else 6); }",
        "pub fn f(e: *E) void { e.o = if (e.o) |p| .{ .x = p.x + 1, .y = 1 } else .{ .x = 5, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = b: { const n: u32 = if (e.o == null) 5 else 6; break :b .{ .x = n, .y = 1 }; }; }",
        "pub fn f(e: *E) void { const was = e.o; e.o = .{ .x = if (was == null) 5 else 6, .y = 1 }; }",
        // Another place, and another value of the same name.
        "pub fn f(e: *E, d: *E) void { e.o = .{ .x = if (d.o == null) 5 else 6, .y = 1 }; }",
        "pub fn f(e: []E, i: usize, j: usize) void { e[i].o = .{ .x = if (e[j].o == null) 5 else 6, .y = 1 }; }",
        // The code says the optional is set.
        "pub fn f(e: *E) void { e.o = .{ .x = e.o.?.x + 1, .y = e.o.?.y }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = (e.o orelse unreachable).x + 1, .y = 1 }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = if (e.o) |p| p.x else unreachable, .y = 1 }; }",
    });
}

test "self read: a field or an element read after it is in place" {
    try expectEach(1, &.{
        "pub fn f(p: *P) void { p.* = .{ .x = p.y, .y = p.x }; }",
        "pub fn f(p: *P) void { p.* = .{ .y = p.x, .x = p.*.y }; }",
        "pub fn f(e: *E) void { e.o = .{ .x = e.o.?.y, .y = e.o.?.x }; }",
        "pub fn f(s: *S) void { s.* = .{ .f = .{ .x = s.f.y, .y = s.f.x }, .n = 3 }; }",
        "pub fn f(s: *S) void { s.* = .{ .n = s.f.x, .f = .{ .x = 1, .y = s.n } }; }",
        "pub fn f(a: *[2]u32) void { a.* = .{ a[1], a[0] }; }",
        "pub fn f(p: []P, i: usize) void { p[i] = .{ .x = p[i].y, .y = p[i].x }; }",
        "pub fn f(n: u32) u32 { var a: u32 = n; var b: u32 = 1; a, b = .{ b, a }; return a + b; }",
        "pub fn f(p: *P) void { p.x, p.y = .{ p.y, p.x }; }",
    });
    try expectEach(0, &.{
        "pub fn f(p: *P) void { p.* = .{ .x = p.x + 1, .y = p.y + 1 }; }",
        "pub fn f(p: *P) void { p.* = .{ .x = p.y, .y = 9 }; }",
        "pub fn f(p: *P) void { p.* = .{ .x = p.x, .y = p.x }; }",
        "pub fn f(a: *[4]u8, b: u8) void { a.* = .{ a[1], a[2], a[3], b }; }",
        "pub fn f(a: *[2]u32, i: usize) void { a.* = .{ a[1], a[i] }; }",
        "pub fn f(p: *P) void { p.* = .{ .x = 1, .y = @sizeOf(@TypeOf(p.x)) }; }",
        "const Q = struct { x: u32, at: *const u32 }; pub fn f(q: *Q) void { q.* = .{ .x = 1, .at = &q.x }; }",
        "pub fn f(n: u32) u32 { var a: u32 = n; const b, a = .{ a, @as(u32, 9) }; return a + b; }",
        "pub fn f(n: u32) u32 { var a: u32 = n; var b: u32 = 1; a, b = .{ a + b, b }; return a + b; }",
    });
}

test "self read: a function called in the literal that reads the changed place through what it is handed" {
    const get = "fn get(e: *const E) u32 { const p = e.o orelse return 5; return p.x; }\n";
    try expectEach(1, &.{
        get ++ "pub fn f(e: *E) void { e.o = .{ .x = get(e), .y = 1 }; }",
        get ++ "pub fn f() u32 { var e: E = .{}; e.o = .{ .x = get(&e), .y = 1 }; return e.o.?.x; }",
        "fn get(o: *const ?P) u32 { return if (o.* == null) 5 else 6; } pub fn f(e: *E) void { e.o = .{ .x = get(&e.o), .y = 1 }; }",
        "fn get(e: E) u32 { return if (e.o == null) 5 else 6; } pub fn f(e: *E) void { e.o = .{ .x = get(e.*), .y = 1 }; }",
        "fn get(p: *const P) u32 { return p.x; } pub fn f(p: *P) void { p.* = .{ .x = 5, .y = get(p) }; }",
        "fn get(n: *const u32) u32 { return n.*; } pub fn f(p: *P) void { p.* = .{ .x = 5, .y = get(&p.x) }; }",
        "fn get(e: *E) u32 { return if (e.o == null) 5 else 6; } pub fn f(e: *E) void { e.o = .{ .x = get(e), .y = 1 }; }",
    });
    try expectEach(0, &.{
        // Another field, one not yet in place, and a value the function returns whole.
        "fn get(p: *const P) u32 { return p.y; } pub fn f(p: *P) void { p.* = .{ .x = 5, .y = get(p) }; }",
        "fn get(p: *const P) u32 { return p.x; } pub fn f(p: *P) void { p.* = .{ .x = get(p), .y = 1 }; }",
        "fn at(n: *const u32) usize { return @intFromPtr(n); } const Q = struct { x: u32, at: usize }; pub fn f(q: *Q) void { q.* = .{ .x = 5, .at = at(&q.x) }; }",
        "fn make(e: *const E) ?P { return .{ .x = if (e.o == null) 5 else 6, .y = 1 }; } pub fn f(e: *E) void { e.o = make(e); }",
        // A read some runs do not reach, and one after the function may have written there.
        "fn get(e: *const E, c: bool) u32 { if (c) return 1; return if (e.o == null) 5 else 6; } pub fn f(e: *E, c: bool) void { e.o = .{ .x = get(e, c), .y = 1 }; }",
        "fn get(e: *const E, c: bool) u32 { return if (c) (if (e.o == null) 5 else 6) else 1; } pub fn f(e: *E, c: bool) void { e.o = .{ .x = get(e, c), .y = 1 }; }",
        "fn get(e: *E) u32 { e.o = null; return if (e.o == null) 5 else 6; } pub fn f(e: *E) void { e.o = .{ .x = get(e), .y = 1 }; }",
    });
}

test "self read: a value that assigns to a name of the target, and a target that runs code, are not read" {
    try expectEach(0, &.{
        "pub fn f(e: []E, n: usize) void { var i = n; e[i].o = b: { i += 1; break :b .{ .x = if (e[i].o == null) 5 else 6, .y = 1 }; }; }",
        "fn at() usize { return 0; } pub fn f(e: []E) void { e[at()].o = .{ .x = if (e[at()].o == null) 5 else 6, .y = 1 }; }",
    });
}
