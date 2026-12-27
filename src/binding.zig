//! What the source binds by its spelling alone, with no types: a name to its declaration (Model's
//! lexical scopes), an `@import` to the file the run maps it to, an alias (`const x = a.b`) to the
//! declaration it names, and a member of a namespace (a file, or a container written in place)
//! to that container's declaration. A member of anything else (a local, a parameter, a call's
//! result, a type a function makes) is the compiler's to answer (`compiled/Answers.zig`): this
//! file says `typed` there and never guesses.
const std = @import("std");
const Ast = std.zig.Ast;
const Model = @import("Model.zig");
const Project = @import("Project.zig");

/// A declaration of the run: its file and its index in that file's Model.
pub const Decl = struct { file: Project.FileId, index: Model.Declaration.Id };

/// A file's own container or one written in it: a scope whose declarations are members.
pub const Namespace = struct { file: Project.FileId, scope: Model.Scope.Id };

/// Why something is unknown. `absent`: a module the build does not have for the file
/// (Project.Input.absent), so the code that needs it is not compiled in this build. `generic`: it
/// depends on what a caller binds. `zig_own`: Zig's own per-build file (`builtin`, or the `root`
/// std reads). `erased_callee`: a call through a function value a field, a parameter or a `var`
/// holds. `external`: a module whose bytes exist only after a build step runs
/// (Project.Input.external), and every member read through it. `unseen`: a module only the package's
/// build maps, which this run was not given (Project.Input.unseen). `not_reached`: code no compiled
/// root holds, so the compiler established nothing of it.
pub const Unknown = enum {
    invalid_front_end,
    unresolved,
    missing_mapping,
    computed_import,
    comptime_dependent,
    cycle,
    budget,
    unsupported,
    absent,
    generic,
    zig_own,
    erased_callee,
    external,
    unseen,
    /// Code no compiled root holds: a function no root's build reaches, or one only another
    /// target's build compiles, so the compiler established nothing of it.
    not_reached,
    /// A type the compiler fixes where its compilation gives none for the site: an expression's
    /// own type (DWARF types declarations, not expressions), a value fixed at compile time, a
    /// result location's type. Glint infers none.
    untyped,

    /// Why what an input with no bytes holds is unknown.
    pub fn bodiless(why: Project.Input.Bodiless) Unknown {
        return switch (why) {
            .external => .external,
            .unseen => .unseen,
        };
    }

    /// What an unknown means to a ban (`RuleContext.unknownAt`). `failure`: glint's own, on code
    /// the run holds whole (a file it cannot parse, an import no mapping names, a reference it
    /// does not resolve, a cycle, a budget spent, a construct it does not read): the run is
    /// incomplete, by name. `outside`: outside every ban's language by its definition: a value
    /// only an instantiation or the build decides (`generic`, `comptime_dependent`, `zig_own`), a
    /// name computed as it compiles (`computed_import`), code this build does not compile
    /// (`absent`), bytes a build step makes (`external`), a module a run without the build leaves out
    /// and names (`unseen`), a function value a field, a parameter
    /// or a var holds (`erased_callee`), code no compiled root holds (`not_reached`), a type the
    /// compilation gives no site (`untyped`). Counted per
    /// rule, never a verdict.
    pub fn meaning(self: Unknown) enum { failure, outside } {
        return switch (self) {
            .invalid_front_end, .unresolved, .missing_mapping, .cycle, .budget, .unsupported => .failure,
            .generic, .comptime_dependent, .zig_own, .computed_import, .absent, .external, .unseen, .erased_callee, .not_reached, .untyped => .outside,
        };
    }
};

/// Whether something is so: yes, no, or unknown and why.
pub const Is = union(enum) { yes, no, unknown: Unknown };

/// The declaration an expression names: one known, none (no reference at all: a literal, a
/// call, a member its holder does not declare, a primitive), or unknown and why. Unknown is
/// never none: a rule reads it as undecided.
pub const Named = union(enum) {
    decl: Decl,
    none,
    unknown: Unknown,

    pub fn of(found: ?Decl) Named {
        return if (found) |decl| .{ .decl = decl } else .none;
    }
};

/// The declarations a name or a member access names: one, or each a choice of holders may give.
pub const Definitions = union(enum) { decls: []const Decl, unknown: Unknown };

pub const Error = Model.InitError;

/// What an expression holds as a namespace: a file's or a written container's declarations; a
/// value or a type the source does not write in place (`typed`: the compiler's to answer); the
/// language's own, of which no declaration is a member (a primitive, a literal); or unknown.
pub const Holder = union(enum) {
    namespace: Namespace,
    /// One of several the source writes, each a build's (a `switch` or an `if` on the target):
    /// each part's holder, none of them a choice.
    choice: []const Holder,
    typed,
    none,
    unknown: Unknown,
};

/// What a name or a member access names, by binding alone: a declaration, none, the compiler's
/// to answer (`typed`: a member of a value), or unknown.
pub const Bound = union(enum) {
    decl: Decl,
    none,
    typed,
    unknown: Unknown,
};

/// How many aliases and holders one binding follows: more is uncertain, as a cycle is.
pub const depth_limit = 64;

/// One question, as it is answered: each holder it reads is read once, so what an answer costs
/// grows with the source it names and never with the ways its choices lead there.
const Question = struct {
    gpa: std.mem.Allocator,
    project: *const Project,
    /// Holds what the question remembers, all let go with it (`end`).
    storage: std.heap.BufferFirstAllocator,
    buffer: [1024]u8,
    /// What each expression a member is read of holds, by where it is written; `cycle` while it
    /// is read, as one that is read again to answer itself is.
    holders: std.AutoHashMapUnmanaged(struct { Project.FileId, Ast.Node.Index }, Holder),

    /// Begins the question in place: its storage is within it.
    fn begin(question: *Question, gpa: std.mem.Allocator, project: *const Project) void {
        question.gpa = gpa;
        question.project = project;
        question.storage = .init(&question.buffer, gpa);
        question.holders = .empty;
    }

    fn end(question: *Question) void {
        question.holders.deinit(question.storage.allocator());
    }
};

/// The declarations one holder is read through: `open` while its own value is read, then `read`.
/// One already here gives that holder nothing it does not have.
const Seen = std.AutoHashMapUnmanaged(Decl, enum { open, read });

/// What gives a holder nothing more than it has (`Seen`): a choice of no part.
const nothing: Holder = .{ .choice = &.{} };

fn givesNothing(held: Holder) bool {
    return held == .choice and held.choice.len == 0;
}

/// `held` as an answer: what only names itself is the compiler's to answer.
fn answered(held: Holder) Holder {
    return if (givesNothing(held)) .typed else held;
}

/// A file's own container: the struct the file is.
pub fn rootOf(project: *const Project, file: Project.FileId) Namespace {
    return .{ .file = file, .scope = project.at(file).model.root() };
}

/// The declaration `name` in `of`'s own scope, a field among them; null where it declares none.
pub fn member(project: *const Project, of: Namespace, name: []const u8) ?Decl {
    const model = &project.at(of.file).model;
    if (model.scopes[@backingInt(of.scope)].names.get(name)) |decl| return .{ .file = of.file, .index = decl };
    for (model.declarations, 0..) |decl, i| if (decl.kind == .field and decl.scope == of.scope and std.mem.eql(u8, decl.name, name)) return .{ .file = of.file, .index = @fromBackingInt(@intCast(i)) };
    return null;
}

/// The name a member token spells, `@"..."` read as the identifier it quotes.
pub fn memberName(gpa: std.mem.Allocator, raw: []const u8) Error![]const u8 {
    return Model.identifier(gpa, raw);
}

/// What the identifier or member access at `node` names by binding alone.
pub fn definition(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, node: Ast.Node.Index) Error!Bound {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    return definitionAt(&question, file, node, 0);
}

fn definitionAt(question: *Question, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Bound {
    const gpa = question.gpa;
    const project = question.project;
    const tree = &project.at(file).file.tree;
    switch (tree.nodeTag(node)) {
        .identifier, .test_decl => {
            const ref = project.at(file).model.reference(node) orelse return .none;
            if (ref.declaration) |decl| return .{ .decl = .{ .file = file, .index = decl } };
            return switch (ref.unknown orelse .unresolved) {
                // `u8`, `true`, `null`: the language's, no declaration.
                .primitive => .none,
                .invalid_lowering => .{ .unknown = .invalid_front_end },
                .unresolved, .before_declaration, .literal_context => .{ .unknown = .unresolved },
            };
        },
        .field_access => {
            const data = tree.nodeData(node).node_and_token;
            return switch (try heldAt(question, file, data[0], depth + 1)) {
                .namespace => |of| if (member(project, of, try memberName(gpa, tree.tokenSlice(data[1])))) |decl| .{ .decl = decl } else .none,
                // Parts naming different declarations name one each build takes, which one name
                // does not say.
                .choice => |parts| memberOfChoice(project, parts, try memberName(gpa, tree.tokenSlice(data[1]))),
                .typed => .typed,
                .none => .none,
                .unknown => |why| .{ .unknown = why },
            };
        },
        else => return .none,
    }
}

/// The declarations a member access through a per-build choice names, one per part that
/// declares it (`std.posix.system.fcntl`: libc's in one build, Linux's in another), each once;
/// null where `node` is no member access of a choice, or a part is not read.
pub fn choiceMembers(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, node: Ast.Node.Index) Error!?[]const Decl {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    return choiceMembersAt(&question, file, node, 0);
}

fn choiceMembersAt(question: *Question, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!?[]const Decl {
    const gpa = question.gpa;
    const project = question.project;
    const tree = &project.at(file).file.tree;
    if (tree.nodeTag(node) != .field_access) return null;
    const data = tree.nodeData(node).node_and_token;
    const parts = switch (try heldAt(question, file, data[0], depth)) {
        .choice => |parts| parts,
        else => return null,
    };
    const name = try memberName(gpa, tree.tokenSlice(data[1]));
    var found: std.ArrayList(Decl) = .empty;
    for (parts) |part| switch (part) {
        .namespace => |of| if (member(project, of, name)) |decl| {
            for (found.items) |seen| {
                if (std.meta.eql(seen, decl)) break;
            } else try found.append(gpa, decl);
        },
        .none => {},
        .typed, .unknown => return null,
        .choice => unreachable, // unreachable: a choice's parts are never choices (`choiceOf`)
    };
    return found.items;
}

/// The declaration every part of a choice that declares `name` names; unknown where they differ
/// or a part is not read, none where no part declares it.
fn memberOfChoice(project: *const Project, parts: []const Holder, name: []const u8) Bound {
    var found: ?Decl = null;
    for (parts) |part| switch (part) {
        .namespace => |of| if (member(project, of, name)) |decl| {
            if (found) |earlier| if (!std.meta.eql(earlier, decl)) return .{ .unknown = .unsupported };
            found = decl;
        },
        .none => {},
        .typed => return .typed,
        .unknown => |why| return .{ .unknown = why },
        .choice => unreachable, // unreachable: a choice's parts are never choices (`choiceOf`)
    };
    return if (found) |decl| .{ .decl = decl } else .none;
}

/// The declaration an alias chain from `start` ends at: each `const` whose value is a name or a
/// member access is followed to what that names. A member of a value ends the chain unknown:
/// what the compiler gives it is not read here.
pub fn origin(gpa: std.mem.Allocator, project: *const Project, start: Decl) Error!Named {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    return originAt(&question, start, 0);
}

fn originAt(question: *Question, start: Decl, depth: usize) Error!Named {
    var current = start;
    var steps = depth;
    while (true) : (steps += 1) {
        // More aliases than are followed: uncertain, as a cycle is (Zig refuses a cycle).
        if (steps >= depth_limit) return .{ .unknown = .cycle };
        const expr = aliased(question.project, current) orelse return .{ .decl = current };
        current = switch (try definitionAt(question, current.file, expr, steps)) {
            .decl => |next| next,
            // An alias of a primitive (`const Int = u8`) is its own origin.
            .none => return .{ .decl = current },
            .typed => return .{ .unknown = .unsupported },
            .unknown => |why| return .{ .unknown = why },
        };
    }
}

/// The declarations an alias chain from `start` may end at: `origin`'s one, or where a step is a
/// member of a per-build choice whose parts name different declarations (`pub const errno =
/// system.errno;`), each part's chain's end, each once. Unknown where a step is not read.
pub fn originChoices(gpa: std.mem.Allocator, project: *const Project, start: Decl) Error!Definitions {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    var seen: Seen = .empty;
    defer seen.deinit(question.storage.allocator());
    var found: std.ArrayList(Decl) = .empty;
    if (try originChoicesAt(&question, &seen, start, 0, &found)) |why| return .{ .unknown = why };
    return .{ .decls = found.items };
}

fn originChoicesAt(question: *Question, seen: *Seen, start: Decl, depth: usize, found: *std.ArrayList(Decl)) Error!?Unknown {
    const gpa = question.gpa;
    const scratch = question.storage.allocator();
    const known = try seen.getOrPut(scratch, start);
    if (known.found_existing) return switch (known.value_ptr.*) {
        .open => .cycle,
        // Its ends are found already.
        .read => null,
    };
    known.value_ptr.* = .open;
    var current = start;
    var steps = depth;
    while (true) : (steps += 1) {
        if (steps >= depth_limit) return .cycle;
        const expr = aliased(question.project, current) orelse break;
        current = switch (try definitionAt(question, current.file, expr, steps)) {
            .decl => |next| next,
            .none => break,
            .typed => return .unsupported,
            .unknown => |why| {
                if (why != .unsupported) return why;
                const parts = (try choiceMembersAt(question, current.file, expr, steps)) orelse return why;
                for (parts) |part| if (try originChoicesAt(question, seen, part, steps + 1, found)) |inner| return inner;
                try seen.put(scratch, start, .read);
                return null;
            },
        };
    }
    try seen.put(scratch, start, .read);
    for (found.items) |end| {
        if (std.meta.eql(end, current)) return null;
    }
    try found.append(gpa, current);
    return null;
}

/// The name or member access a `const` aliases; null for any other declaration.
fn aliased(project: *const Project, decl: Decl) ?Ast.Node.Index {
    const source = project.at(decl.file);
    const record = source.model.declarations[@backingInt(decl.index)];
    if (record.kind != .variable) return null;
    const tree = &source.file.tree;
    const variable = tree.fullVarDecl(record.node) orelse return null;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
    const expr = variable.ast.init_node.unwrap() orelse return null;
    return switch (tree.nodeTag(expr)) {
        .identifier, .field_access => expr,
        else => null,
    };
}

/// What the expression at `node` holds as a namespace.
pub fn holder(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, node: Ast.Node.Index) Error!Holder {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    return heldAt(&question, file, node, 0);
}

/// What the expression at `node`, which a member is read of, holds as a namespace: read once in
/// a question.
fn heldAt(question: *Question, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Holder {
    const scratch = question.storage.allocator();
    const known = try question.holders.getOrPut(scratch, .{ file, node });
    if (known.found_existing) return known.value_ptr.*;
    known.value_ptr.* = .{ .unknown = .cycle };
    var seen: Seen = .empty;
    defer seen.deinit(scratch);
    const held = answered(try holderAt(question, &seen, file, node, depth));
    try question.holders.put(scratch, .{ file, node }, held);
    return held;
}

/// What the expression at `node` holds, beside what `seen` has given the same holder.
fn holderAt(question: *Question, seen: *Seen, file: Project.FileId, node: Ast.Node.Index, depth: usize) Error!Holder {
    if (depth >= depth_limit) return .{ .unknown = .cycle };
    const gpa = question.gpa;
    const project = question.project;
    const source = project.at(file);
    const tree = &source.file.tree;
    switch (tree.nodeTag(node)) {
        .grouped_expression => return holderAt(question, seen, file, tree.nodeData(node).node_and_token[0], depth + 1),
        // A pointer to a namespace gives its members, as `debug.print` and as `debug.*.print`
        // (`const debug = &std.debug;`).
        .address_of, .deref => return holderAt(question, seen, file, tree.nodeData(node).node, depth + 1),
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = tree.builtinCallParams(&buffer, node).?;
            const name = tree.tokenSlice(tree.nodeMainToken(node));
            if (std.mem.eql(u8, name, "@import")) return importHolder(gpa, project, file, args);
            if (std.mem.eql(u8, name, "@This") and args.len == 0) return .{ .namespace = .{ .file = file, .scope = enclosingContainer(&source.model, tree.firstToken(node)) } };
            return .typed;
        },
        .container_decl, .container_decl_trailing, .container_decl_two, .container_decl_two_trailing, .container_decl_arg, .container_decl_arg_trailing, .tagged_union, .tagged_union_trailing, .tagged_union_two, .tagged_union_two_trailing, .tagged_union_enum_tag, .tagged_union_enum_tag_trailing => {
            for (source.model.scopes) |scope| if (scope.kind == .container and scope.node == node) return .{ .namespace = .{ .file = file, .scope = scope.id } };
            return .{ .unknown = .invalid_front_end };
        },
        .identifier, .field_access => return switch (try definitionAt(question, file, node, depth + 1)) {
            .decl => |decl| declHolder(question, seen, decl, depth + 1),
            .none => .none,
            .typed => .typed,
            .unknown => |why| .{ .unknown = why },
        },
        .number_literal, .char_literal, .string_literal, .multiline_string_literal, .enum_literal => return .none,
        .@"switch", .switch_comma => {
            const full = tree.fullSwitch(node).?;
            var parts: std.ArrayList(Ast.Node.Index) = .empty;
            for (full.ast.cases) |case| try parts.append(gpa, tree.fullSwitchCase(case).?.ast.target_expr);
            return choiceOf(question, seen, file, parts.items, depth);
        },
        // `impl: { break :impl @import("aes/soft.zig"); }`: a block whose one statement breaks
        // out of it with a value holds that value.
        .block_two, .block_two_semicolon, .block, .block_semicolon => {
            var buffer: [2]Ast.Node.Index = undefined;
            const statements = tree.blockStatements(&buffer, node) orelse return .typed;
            if (statements.len != 1 or tree.nodeTag(statements[0]) != .@"break") return .typed;
            const label, const value = tree.nodeData(statements[0]).opt_token_and_opt_node;
            const broke = label.unwrap() orelse return .typed;
            const lbrace = tree.nodeMainToken(node);
            if (lbrace < 2 or tree.tokenTag(lbrace - 1) != .colon or !std.mem.eql(u8, tree.tokenSlice(lbrace - 2), tree.tokenSlice(broke))) return .typed;
            return holderAt(question, seen, file, value.unwrap() orelse return .typed, depth + 1);
        },
        .@"if", .if_simple => {
            const full = tree.fullIf(node).?;
            const otherwise = full.ast.else_expr.unwrap() orelse return .typed;
            return choiceOf(question, seen, file, &.{ full.ast.then_expr, otherwise }, depth);
        },
        // A call of a type function the source names (one written to return `type`): what its
        // returns give, its containers (`return Owner(T, f)`), whatever arguments it is given,
        // so a second call of it gives nothing the first does not.
        // Any other function's result is a value, the compiler's to type.
        .call_one, .call_one_comma, .call, .call_comma => {
            var buffer: [1]Ast.Node.Index = undefined;
            const callee = tree.fullCall(&buffer, node).?.ast.fn_expr;
            const function = switch (try definitionAt(question, file, callee, depth + 1)) {
                .decl => |decl| decl,
                .none, .typed => return .typed,
                .unknown => |why| return .{ .unknown = why },
            };
            const ends = switch (try originAt(question, function, depth + 1)) {
                .decl => |decl| decl,
                .none => return .typed,
                .unknown => |why| return .{ .unknown = why },
            };
            if (!typeFunction(project, ends)) return .typed;
            const made = try returnedAt(question, seen, ends, depth + 1);
            if (made.len == 1) return made[0];
            var parts: std.ArrayList(Holder) = .empty;
            for (made) |one| try addParts(gpa, &parts, one);
            return choiceAmong(parts.items);
        },
        else => return .typed,
    }
}

/// Whether `function` is a function written to return `type`.
pub fn typeFunction(project: *const Project, function: Decl) bool {
    const source = project.at(function.file);
    const record = source.model.declarations[@backingInt(function.index)];
    if (record.kind != .function) return false;
    const tree = &source.file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const proto = tree.fullFnProto(&buffer, record.node) orelse return false;
    const result = proto.ast.return_type.unwrap() orelse return false;
    return tree.nodeTag(result) == .identifier and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(result)), "type");
}

/// The choice of the holders the branches give, a branch's own choice spread into it.
fn choiceOf(question: *Question, seen: *Seen, file: Project.FileId, branches: []const Ast.Node.Index, depth: usize) Error!Holder {
    var parts: std.ArrayList(Holder) = .empty;
    for (branches) |branch| try addParts(question.gpa, &parts, try holderAt(question, seen, file, branch, depth + 1));
    return choiceAmong(parts.items);
}

/// Adds `held` to a choice's `parts`, its own parts where it is a choice, each once.
fn addParts(gpa: std.mem.Allocator, parts: *std.ArrayList(Holder), held: Holder) Error!void {
    const one = [_]Holder{held};
    const each: []const Holder = if (held == .choice) held.choice else &one;
    for (each) |part| {
        for (parts.items) |known| {
            if (std.meta.eql(known, part)) break;
        } else try parts.append(gpa, part);
    }
}

/// The choice of `parts`, or the one namespace whichever is taken gives.
fn choiceAmong(parts: []const Holder) Holder {
    return if (parts.len == 1 and parts[0] == .namespace) parts[0] else .{ .choice = parts };
}

/// What `decl` holds as a namespace: a `const` the source writes as one (an import, a container,
/// an alias of either, a choice of them); `typed` for any other declaration.
pub fn declared(gpa: std.mem.Allocator, project: *const Project, decl: Decl) Error!Holder {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    var seen: Seen = .empty;
    defer seen.deinit(question.storage.allocator());
    return answered(try declHolder(&question, &seen, decl, 0));
}

/// What each `return` in `function`'s own body gives as a namespace: a type function's
/// containers (`fn Box(comptime T: type) type { return struct { ... }; }`). A call of the
/// function itself, returned (`return Aligned(T, null);`) or in a branch of what is, through the
/// functions it calls or not, gives one of the containers its other returns give, and is not
/// counted; nor is a return that gives only what those before it do. Empty where it returns no
/// value or is no function.
pub fn returned(gpa: std.mem.Allocator, project: *const Project, function: Decl) Error![]const Holder {
    var question: Question = undefined;
    question.begin(gpa, project);
    defer question.end();
    var seen: Seen = .empty;
    defer seen.deinit(question.storage.allocator());
    return returnedAt(&question, &seen, function, 0);
}

/// The one written container the function `function` returns; null where it is no function,
/// or returns other than one written container.
pub fn returnedContainer(gpa: std.mem.Allocator, project: *const Project, function: Decl) error{OutOfMemory}!?Namespace {
    if (project.at(function.file).model.declarations[@backingInt(function.index)].kind != .function) return null;
    const made = returned(gpa, project, function) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidIdentifier => return null,
    };
    if (made.len != 1 or made[0] != .namespace) return null;
    return made[0].namespace;
}

/// What each return of `function` gives beside what `seen` has given: empty where the function is
/// among it.
fn returnedAt(question: *Question, seen: *Seen, function: Decl, depth: usize) Error![]const Holder {
    const gpa = question.gpa;
    if (depth >= depth_limit) return gpa.dupe(Holder, &.{.{ .unknown = .cycle }});
    const source = question.project.at(function.file);
    const record = source.model.declarations[@backingInt(function.index)];
    if (record.kind != .function) return &.{};
    const known = try seen.getOrPut(question.storage.allocator(), function);
    if (known.found_existing) return &.{};
    known.value_ptr.* = .read;
    const tree = &source.file.tree;
    var found: std.ArrayList(Holder) = .empty;
    // A function's declaration names its prototype; one with a body is the `fn_decl` around it.
    const whole = source.model.parentOf(record.node) orelse return &.{};
    for (source.model.returnsOf(whole)) |each| {
        const operand = tree.nodeData(each.node).opt_node.unwrap() orelse continue;
        const held = try holderAt(question, seen, function.file, operand, depth + 1);
        if (!givesNothing(held)) try found.append(gpa, held);
    }
    return found.toOwnedSlice(gpa);
}

/// Files by their ids' numbers.
pub const FileSet = std.AutoHashMapUnmanaged(u32, void);

/// The files std's import reaches: the std module's roots and every file their imports reach.
pub fn stdFiles(gpa: std.mem.Allocator, project: *const Project) Error!FileSet {
    var files: FileSet = .empty;
    errdefer files.deinit(gpa);
    var pending: std.ArrayList(Project.FileId) = .empty;
    defer pending.deinit(gpa);
    for (project.imports) |mapping| if (std.mem.eql(u8, mapping.spelling, Project.std_module)) try pending.append(gpa, mapping.target);
    while (pending.pop()) |file| {
        if ((try files.getOrPut(gpa, @backingInt(file))).found_existing) continue;
        for (project.importsOf(file)) |mapping| try pending.append(gpa, mapping.target);
    }
    return files;
}

/// What a declaration holds as a namespace: a `const`'s value where the source writes it as one;
/// any other declaration (a `var`, a parameter, a capture, a field, a function) holds a value.
fn declHolder(question: *Question, seen: *Seen, decl: Decl, depth: usize) Error!Holder {
    const source = question.project.at(decl.file);
    const record = source.model.declarations[@backingInt(decl.index)];
    if (record.kind != .variable) return .typed;
    const tree = &source.file.tree;
    const variable = tree.fullVarDecl(record.node) orelse return .typed;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return .typed;
    const expr = variable.ast.init_node.unwrap() orelse return .typed;
    const scratch = question.storage.allocator();
    const known = try seen.getOrPut(scratch, decl);
    if (known.found_existing) return switch (known.value_ptr.*) {
        // Its value names it: Zig refuses the cycle.
        .open => .{ .unknown = .cycle },
        .read => nothing,
    };
    known.value_ptr.* = .open;
    const held = try holderAt(question, seen, decl.file, expr, depth + 1);
    try seen.put(scratch, decl, .read);
    return held;
}

/// What `@import(args)` in `file` holds: the mapped Zig file's root, or unknown where the name
/// is computed, no mapping gives it, or a build step makes it. A ZON file holds a value.
fn importHolder(gpa: std.mem.Allocator, project: *const Project, file: Project.FileId, args: []const Ast.Node.Index) Error!Holder {
    const tree = &project.at(file).file.tree;
    if (args.len != 1 or tree.nodeTag(args[0]) != .string_literal) return .{ .unknown = .computed_import };
    const spelling = std.zig.string_literal.parseAlloc(gpa, tree.tokenSlice(tree.nodeMainToken(args[0]))) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidLiteral => return .{ .unknown = .computed_import },
    };
    const targets = try project.importedAll(gpa, file, spelling);
    for (targets) |target| if (project.at(target).input.bodiless()) |why| return .{ .unknown = .bodiless(why) };
    if (targets.len == 0) {
        if (project.absent(file, spelling)) return .{ .unknown = .absent };
        if (std.mem.eql(u8, spelling, "builtin") or std.mem.eql(u8, spelling, "root")) return .{ .unknown = .zig_own };
        return .{ .unknown = .missing_mapping };
    }
    // A file two compilations compile, each binding the name apart: each one's root.
    if (targets.len > 1) {
        const each = try gpa.alloc(Holder, targets.len);
        for (targets, each) |target, *one| one.* = switch (project.at(target).file.tree.mode) {
            .zig => .{ .namespace = rootOf(project, target) },
            .zon => .typed,
        };
        return .{ .choice = each };
    }
    return switch (project.at(targets[0]).file.tree.mode) {
        .zig => .{ .namespace = rootOf(project, targets[0]) },
        .zon => .typed,
    };
}

/// The container scope around `token`: the nearest container or the file's own.
fn enclosingContainer(model: *const Model, token: Ast.TokenIndex) Model.Scope.Id {
    var at: ?Model.Scope.Id = model.scopeOf(token);
    while (at) |id| : (at = model.scopes[@backingInt(id)].parent) {
        switch (model.scopes[@backingInt(id)].kind) {
            .file, .container => return id,
            else => {},
        }
    }
    return model.root();
}

const testing = std.testing;

fn initNode(project: *const Project, file: Project.FileId, name: []const u8) Ast.Node.Index {
    const source = project.at(file);
    const decl = source.model.scopes[@backingInt(source.model.root())].names.get(name).?;
    const record = source.model.declarations[@backingInt(decl)];
    return source.file.tree.fullVarDecl(record.node).?.ast.init_node.unwrap().?;
}

fn nameOf(project: *const Project, decl: Decl) []const u8 {
    return project.at(decl.file).model.declarations[@backingInt(decl.index)].name;
}

test "binding: an alias through an import and a written container ends at the declaration" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes = "const o = @import(\"o.zig\");\nconst print = o.Inner.print;\nconst Here = struct { const deep = @This(); fn f() void {} };\nconst back = Here.deep.f;\n" },
        .{ .name = "o.zig", .bytes = "pub const Inner = struct { pub fn print() void {} };\n" },
    }, &.{.{ .from = 0, .spelling = "o.zig", .target = 1 }}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    const print = try origin(a, &project, (try definition(a, &project, root, initNode(&project, root, "print"))).decl);
    try testing.expectEqualStrings("print", nameOf(&project, print.decl));
    try testing.expectEqual(project.sources[1].id, print.decl.file);
    const back = try definition(a, &project, root, initNode(&project, root, "back"));
    try testing.expectEqualStrings("f", nameOf(&project, back.decl));
}

test "binding: a member read through a pointer to a namespace is the namespace's, through one to a value the compiler's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes = "const o = @import(\"o.zig\");\nconst inner = &o.Inner;\nconst read = inner.*.print;\nconst reached = inner.print;\nvar state: struct { print: u8 } = .{ .print = 0 };\nconst held = &state;\nconst value = held.*.print;\n" },
        .{ .name = "o.zig", .bytes = "pub const Inner = struct { pub fn print() void {} };\n" },
    }, &.{.{ .from = 0, .spelling = "o.zig", .target = 1 }}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    for ([_][]const u8{ "read", "reached" }) |name| {
        const found = try definition(a, &project, root, initNode(&project, root, name));
        try testing.expectEqualStrings("print", nameOf(&project, found.decl));
        try testing.expectEqual(project.sources[1].id, found.decl.file);
    }
    try testing.expectEqual(Bound.typed, try definition(a, &project, root, initNode(&project, root, "value")));
}

test "binding: a member of a value is the compiler's, an unmapped import is unknown by why" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes = "var state: struct { x: u8 } = .{ .x = 0 };\nconst x = state.x;\nconst gone = @import(\"gone\").y;\nconst own = @import(\"builtin\").os;\nconst same = u8;\n" },
    }, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    try testing.expectEqual(Bound.typed, try definition(a, &project, root, initNode(&project, root, "x")));
    try testing.expectEqual(Unknown.missing_mapping, (try definition(a, &project, root, initNode(&project, root, "gone"))).unknown);
    try testing.expectEqual(Unknown.zig_own, (try definition(a, &project, root, initNode(&project, root, "own"))).unknown);
    try testing.expectEqual(Bound.none, try definition(a, &project, root, initNode(&project, root, "same")));
    const same = root_decl: {
        const source = project.at(root);
        break :root_decl Decl{ .file = root, .index = source.model.scopes[@backingInt(source.model.root())].names.get("same").? };
    };
    try testing.expectEqualStrings("same", nameOf(&project, (try origin(a, &project, same)).decl));
}

test "binding: a type function's returned container and a per-target choice's member" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes = "fn Box(comptime T: type) type { const S = struct { item: T }; return S; }\nfn Boxed(comptime T: type) type { return Box(T); }\nconst On = struct { pub fn sync() void {} };\nconst Off = struct { pub fn sync() void {} };\nconst flag = true;\nconst state = if (flag) On else Off;\nconst sync = state.sync;\nconst Same = switch (flag) { true => On, false => On };\nconst one = Same.sync;\n" },
    }, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    const source = project.at(root);
    const box: Decl = .{ .file = root, .index = source.model.scopes[@backingInt(source.model.root())].names.get("Box").? };
    const made = try returned(a, &project, box);
    try testing.expectEqual(1, made.len);
    try testing.expect(member(&project, made[0].namespace, "item") != null);
    const boxed: Decl = .{ .file = root, .index = source.model.scopes[@backingInt(source.model.root())].names.get("Boxed").? };
    try testing.expectEqual(made[0].namespace, (try returned(a, &project, boxed))[0].namespace);
    try testing.expectEqual(Unknown.unsupported, (try definition(a, &project, root, initNode(&project, root, "sync"))).unknown);
    // An alias of a choice's member ends at each part's.
    const sync_decl: Decl = .{ .file = root, .index = source.model.scopes[@backingInt(source.model.root())].names.get("sync").? };
    try testing.expectEqual(2, (try originChoices(a, &project, sync_decl)).decls.len);
    try testing.expectEqual(1, (try originChoices(a, &project, box)).decls.len);
    // The member each build's part names, as a choice of them.
    const each = (try choiceMembers(a, &project, root, initNode(&project, root, "sync"))).?;
    try testing.expectEqual(2, each.len);
    try testing.expect(!std.meta.eql(each[0], each[1]));
    try testing.expectEqualStrings("sync", nameOf(&project, (try definition(a, &project, root, initNode(&project, root, "one"))).decl));
}

test "a type function that calls itself or another in the branches it returns gives each container once" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes =
        \\fn Node(comptime T: type) type {
        \\    return switch (@typeInfo(T)) {
        \\        .optional => |o| Node(o.child),
        \\        .pointer => |p| Node(p.child),
        \\        .array => |x| Node(x.child),
        \\        else => struct { pub fn init() void {} },
        \\    };
        \\}
        \\const N = Node(u8);
        \\const init = N.init;
        \\fn Even(comptime n: u32) type { return if (n % 3 == 0) Odd(n - 1) else if (n == 0) struct { pub const even = 0; } else Odd(n - 3); }
        \\fn Odd(comptime n: u32) type { return if (n % 3 == 0) Even(n - 1) else if (n == 1) struct { pub const odd = 1; } else Even(n - 3); }
        \\const even = Even(4).even;
        \\const Left = if (flag) Node(u8) else Node(u16);
        \\const Right = if (flag) Left else Left;
        \\const flag = true;
        \\const Loop = if (flag) Loop else Loop;
        \\
        },
    }, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    const names = project.at(root).model.scopes[@backingInt(project.at(root).model.root())].names;
    const node: Decl = .{ .file = root, .index = names.get("Node").? };
    const made = try returned(a, &project, node);
    try testing.expectEqual(1, made.len);
    try testing.expect(member(&project, made[0].namespace, "init") != null);
    try testing.expectEqual(made[0].namespace, (try returnedContainer(a, &project, node)).?);
    try testing.expectEqualStrings("init", nameOf(&project, (try definition(a, &project, root, initNode(&project, root, "init"))).decl));
    // Two that call each other: the containers of both, once each.
    const even = try returned(a, &project, .{ .file = root, .index = names.get("Even").? });
    try testing.expectEqual(1, even.len);
    try testing.expectEqual(2, even[0].choice.len);
    try testing.expectEqualStrings("even", nameOf(&project, (try definition(a, &project, root, initNode(&project, root, "even"))).decl));
    // A `const` several branches name.
    try testing.expectEqual(made[0].namespace, (try declared(a, &project, .{ .file = root, .index = names.get("Right").? })).namespace);
    // One whose value is only itself.
    const loop = try declared(a, &project, .{ .file = root, .index = names.get("Loop").? });
    try testing.expectEqual(1, loop.choice.len);
    try testing.expectEqual(Unknown.cycle, loop.choice[0].unknown);
}

test "a labeled block that only breaks out with a namespace holds it, a part of a build's choice" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // std's crypto/aes.zig: `const impl = if (...) impl: { break :impl @import(...); } else ...`.
    var project = try Project.init(testing.allocator, &.{
        .{ .name = "root.zig", .bytes = "const A = struct { pub fn f() void {} };\nconst B = struct { pub fn f() void {} };\nconst flag = true;\nconst impl = if (flag) impl: {\n    break :impl A;\n} else impl: {\n    break :impl B;\n};\nconst f = impl.f;\nconst other = if (flag) blk: {\n    const t = A;\n    break :blk t;\n} else B;\n" },
    }, &.{}, .{});
    defer project.deinit();
    const root = project.sources[0].id;
    const names = project.at(root).model.scopes[@backingInt(project.at(root).model.root())].names;
    try testing.expectEqual(2, (try originChoices(a, &project, .{ .file = root, .index = names.get("f").? })).decls.len);
    // A block with more than its break is not read as a holder.
    const other = try declared(a, &project, .{ .file = root, .index = names.get("other").? });
    try testing.expect(other.choice[0] == .typed);
}
