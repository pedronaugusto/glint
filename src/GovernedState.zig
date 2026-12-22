//! The rules a package declares to read `.governed` and `.exits` (PackageRules, vocabulary version
//! 2), outside the declaring package and outside a seam the project declares.
//!
//! A rule that reads `.governed` is a ban on a governed type's own state: a touch of an internal
//! field (a read, a write, a struct literal naming it, `@field` and the other field builtins), a
//! cast that makes the type from another or reinterprets it (`@enumFromInt`, `@intFromEnum`,
//! `@backingInt`, `@fromBackingInt`, `@bitCast`, `@ptrCast` and the pointer casts), reflection
//! over it (`@typeInfo`, `@field`, `@hasField`, `@FieldType`, the offsets), and a library's
//! reflective function given it (`std.mem.zeroes`, `asBytes`, `bytesToValue`, `std.meta.fields`).
//! `@sizeOf` and `@alignOf` read no state. A reference spelling an internal field's name that
//! does not resolve cannot be shown to be another field: a finding. A cast or reflection whose
//! operand does not resolve spells no governed name and is silent.
//!
//! A rule that reads `.exits` is hygiene: an exit's result (`raw()`) given straight to arithmetic, a
//! comparison or a narrowing cast (into a type that cannot hold every value of the exit's, both
//! widths known) loses the type's checks. Only a call that resolves to an exit
//! is read, and only that certain shape: straight, or through a const local it initializes and the
//! const locals that alias it; a var or a call's argument takes the value out of the reading.
const std = @import("std");
const binding = @import("binding.zig");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const PackageRules = @import("PackageRules.zig");
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig");

/// One `.governed` entry as the run reads it, with the package that declares it.
pub const Entry = struct {
    governance: PackageRules.Governance,
    package: PackageRules.Identity,
    /// The roots whose `lint_rules` hold it.
    from: std.ArrayList(Project.FileId),
};

/// Every `.governed` entry of the run's packages, each once, for the run.
const Entries = struct { built: bool = false, all: std.ArrayList(Entry) = .empty };

/// The entries `definition`'s package declares, of the revisions `definition` names.
pub fn entries(c: *Context, definition: Rule.Definition, package: []const u8) Context.Error![]const Entry {
    const rule_memory = c.keep();
    defer c.allocator = rule_memory;
    const found = try c.memo(Entries);
    if (!found.built) {
        found.built = true;
        for (c.project.sources) |*source| {
            if (source.input.kind == .zon) continue;
            if (c.member(c.rootOf(source.id), "lint_rules") == null) continue;
            const rules = try c.packageRules(source.id);
            for (rules.governance) |governance| {
                const known = for (found.all.items) |*known| {
                    if (known.governance.file == governance.file and known.governance.node == governance.node) break known;
                } else known: {
                    try found.all.append(c.runAllocator(), .{ .governance = governance, .package = rules.package, .from = .empty });
                    break :known &found.all.items[found.all.items.len - 1];
                };
                try known.from.append(c.runAllocator(), source.id);
            }
        }
    }
    var named: std.ArrayList(Entry) = .empty;
    for (found.all.items) |entry| {
        if (!std.mem.eql(u8, entry.package.name, package)) continue;
        if (try c.packageRank(entry.from.items, definition) != null) try named.append(c.allocator, entry);
    }
    return named.items;
}

/// A rule that reads `.governed`.
pub fn check(c: *Context, definition: Rule.Definition) Context.Error!void {
    const declared = definition.declared orelse return;
    const all = try entries(c, definition, declared.package);
    if (all.len == 0) return;
    // The declaring package's own files are its types' internals.
    if (all[0].package.eql(PackageRules.Identity.of(c.project, c.file))) return;
    const tree = &c.project.at(c.file).file.tree;
    var reported: std.AutoHashMapUnmanaged(Ast.TokenIndex, void) = .empty;

    // Internal fields: each field's declaration, read where a reference reaches it.
    var fields: std.ArrayList(Governed.Governed) = .empty;
    var types: std.ArrayList(Typed.Container) = .empty;
    for (all, 0..) |entry, i| {
        for (entry.governance.containers) |one| try types.append(c.allocator, .{ .file = one.file, .scope = one.scope });
        for (entry.governance.internal) |decl| try fields.append(c.allocator, .{
            .target = .{ .declaration = declName(c.project, decl), .production = true },
            .index = i,
            .name = declName(c.project, decl),
            .decls = try c.allocator.dupe(binding.Decl, &.{decl}),
            .symbol = null,
        });
    }
    var sites: std.ArrayList(Governed.Site) = .empty;
    var unread: std.ArrayList(Governed.Unread) = .empty;
    try Governed.sitesLeaving(c, fields.items, &sites, &unread);
    for (sites.items) |site| {
        if ((try reported.getOrPut(c.allocator, site.token)).found_existing) continue;
        const entry = all[site.index];
        try c.atDefinition(definition.id, site.token, try c.allocator.print("internal field '{s}' of {s}: {s}'s alone; use the type's own API", .{ declName(c.project, site.decl), typeName(c, entry), entry.package.name }), site.decl);
    }
    // Under a ban, a reference spelling an internal field that does not resolve is no pass
    // (`Context.unknownAt`), and under hygiene undecided.
    const ban = declared.kind == .ban;
    for (unread.items) |missed| {
        const token = tree.firstToken(missed.node);
        try leaveUnread(c, definition, ban, &reported, token, missed.why);
    }

    // Casts and reflection over a governed type.
    for (tree.nodes.items(.tag), 0..) |_, raw| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(raw));
        const name = syntax.builtinName(tree, node) orelse continue;
        const token = tree.nodeMainToken(node);
        if (c.inTest(token)) continue;
        const kind: enum { cast, reflection } = if (among(&casts, name)) .cast else if (among(&reflection, name)) .reflection else continue;
        // A cast written inside another (`@ptrCast(@alignCast(p))`) is one conversion: the
        // outermost reads it, from the innermost operand to the outermost's place.
        if (kind == .cast and enclosingCast(c, tree, node) != null) continue;
        // `@field` with a name it spells (`@field(S, "expose")`, a `const` holding one) is a
        // member reference, read as one above (an internal field's is that finding); only a name
        // it computes is reflection.
        if (std.mem.eql(u8, name, "@field") and try writtenName(c, tree, node)) continue;
        const found = switch (try governedIn(c, node, name, kind == .cast, types.items)) {
            .found => |found| found,
            .none => continue,
            .unknown => |why| {
                try leaveUnread(c, definition, ban, &reported, token, why);
                continue;
            },
        };
        if ((try reported.getOrPut(c.allocator, token)).found_existing) continue;
        const entry = ofContainer(all, found) orelse all[0];
        try c.at(definition.id, token, try c.allocator.print("{s} over {s}: its state is {s}'s alone; use the type's own makers and API", .{ name, typeName(c, entry), entry.package.name }));
    }
    // A governed type or value named to one of std's readers or makers of a value (fmt, json, zon,
    // hash, testing, mem, meta: `Governed.namedStd`, one table each).
    // of its own `comptime T: type`): fmt, json, hash, mem, testing (`Governed.handedToStd`).
    for (try c.callsIn(c.file)) |made| {
        const node = made.node;
        const token = tree.nodeMainToken(node);
        if (c.inTest(token)) continue;
        const at = tree.firstToken(node);
        const callee = switch (try Governed.namedStd(c, node, types.items)) {
            .yes => |callee| callee,
            .no => continue,
            .unknown => |why| {
                try leaveUnread(c, definition, ban, &reported, at, why);
                continue;
            },
        };
        if ((try reported.getOrPut(c.allocator, at)).found_existing) continue;
        const named = c.project.at(callee.file).model.declarations[@backingInt(callee.index)].name;
        try c.at(definition.id, at, try c.allocator.print("{s} reads or makes a governed value by its type: its state is {s}'s alone; hand it the type's exposed value or use its exits", .{ named, all[0].package.name }));
    }
}

/// The builtins that make a value of one type from another's bits, or reinterpret a pointer.
const casts = [_][]const u8{ "@enumFromInt", "@intFromEnum", "@backingInt", "@fromBackingInt", "@bitCast", "@addrSpaceCast", "@ptrCast", "@alignCast", "@constCast", "@volatileCast", "@ptrFromInt", "@errorFromInt", "@intFromError" };
/// The builtins that read a type's fields or layout by name.
const reflection = [_][]const u8{ "@typeInfo", "@field", "@hasField", "@FieldType", "@offsetOf", "@bitOffsetOf", "@fieldParentPtr" };

/// Whether a `@field`'s name is one it spells (`Typed.fieldName`'s `.name`).
fn writtenName(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error!bool {
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 2) return false;
    return switch (try c.fieldName(c.file, args[1])) {
        .name => true,
        .each_of, .names, .computed => false,
    };
}

fn among(names: []const []const u8, name: []const u8) bool {
    for (names) |each| if (std.mem.eql(u8, each, name)) return true;
    return false;
}

/// The governed type a cast's operand or result is, or a reflective builtin reads: found, none,
/// or unknown where what it reads is unknown and none it reads is governed.
const In = union(enum) { found: Typed.Container, none, unknown: binding.Unknown };
fn governedIn(c: *Context, node: Ast.Node.Index, name: []const u8, cast: bool, types: []const Typed.Container) Context.Error!In {
    const tree = &c.project.at(c.file).file.tree;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len == 0) return .none;
    // `@fieldParentPtr`'s holder is the type its result points at; every other one reads its
    // first operand (`@field(h, n)`, `@typeInfo(T)`, `@offsetOf(T, n)`), a cast its last.
    const operand = if (std.mem.eql(u8, name, "@fieldParentPtr")) null else if (cast) innermost(tree, args[args.len - 1]) else args[0];
    var unknown: ?binding.Unknown = null;
    // An operand written as an integer-making builtin (`@fromBackingInt(@intCast(word))`) is a
    // number, never one of `types`, whatever width its place gives it.
    if (operand) |each| if (!among(&to_number, syntax.builtinName(tree, syntax.ungrouped(tree, each)) orelse "")) {
        const value = try c.resolveIn(c.file, each);
        if (madeType(value, types)) |found| return .{ .found = found };
        unknown = Governed.unknownIn(value);
    };
    if (!cast and operand != null) return if (unknown) |why| .{ .unknown = why } else .none;
    // A cast to an integer makes a number, never one of `types`: its operand alone is read.
    if (among(&to_integer, name)) return if (unknown) |why| .{ .unknown = why } else .none;
    const result = try c.castType(c.file, outermost(c, tree, node));
    if (madeType(result, types)) |found| return .{ .found = found };
    if (unknown orelse Governed.unknownIn(result)) |why| return .{ .unknown = why };
    return .none;
}

/// The cast `node` is written inside, past parentheses, if one.
fn enclosingCast(c: *Context, tree: *const Ast, node: Ast.Node.Index) ?Ast.Node.Index {
    const model = &c.project.at(c.file).model;
    var parent = model.parentOf(node) orelse return null;
    while (tree.nodeTag(parent) == .grouped_expression) parent = model.parentOf(parent) orelse return null;
    return if (among(&casts, syntax.builtinName(tree, parent) orelse return null)) parent else null;
}

/// The casts whose result is an integer by what they are, whatever their place.
const to_integer = [_][]const u8{ "@intFromEnum", "@backingInt", "@intFromError", "@intFromPtr" };

/// The builtins whose result is an integer by what they are, its width their place's.
const to_number = [_][]const u8{ "@intCast", "@truncate", "@intFromFloat", "@intFromBool" };

/// The casts that keep what a pointer points at: an inner one's result is its outer one's.
const keeping = [_][]const u8{ "@alignCast", "@constCast", "@volatileCast", "@addrSpaceCast" };

/// The outermost of the pointee-keeping casts `node` is written inside (itself where none):
/// the place that types it (`@alignCast(@fieldParentPtr("f", p))` placed in `*T` makes a `*T`).
fn outermost(c: *Context, tree: *const Ast, node: Ast.Node.Index) Ast.Node.Index {
    var at = node;
    while (enclosingCast(c, tree, at)) |outer| {
        if (!among(&keeping, syntax.builtinName(tree, outer).?)) break; // safe: enclosingCast gives a builtin call
        at = outer;
    }
    return at;
}

/// The operand under every cast written inside one another (`@ptrCast(@alignCast(p))`'s `p`),
/// past parentheses.
fn innermost(tree: *const Ast, node: Ast.Node.Index) Ast.Node.Index {
    var at = node;
    while (true) {
        while (tree.nodeTag(at) == .grouped_expression) at = tree.nodeData(at).node_and_token[0];
        const name = syntax.builtinName(tree, at) orelse return at;
        if (!among(&casts, name)) return at;
        var buffer: [2]Ast.Node.Index = undefined;
        const args = syntax.builtinArgs(tree, at, &buffer);
        if (args.len == 0) return at;
        at = args[args.len - 1];
    }
}

/// The one of `types` a value is, holds by pointer, optional or error union, or names as a type.
fn madeType(value: Typed.Value, types: []const Typed.Container) ?Typed.Container {
    var at = value;
    while (true) at = switch (at) {
        .pointer => |inner| inner.child.*,
        .optional, .error_union => |inner| inner.*,
        .alternatives => |each| {
            for (each) |one| if (madeType(one, types)) |found| return found;
            return null;
        },
        else => break,
    };
    const found = switch (at) {
        .instance, .container => |found| found,
        .alternatives => unreachable, // unreachable: a choice is read part by part above
        else => return null,
    };
    for (types) |t| if (t.file == found.file and t.scope == found.scope) return t;
    return null;
}

/// A site at `token` that does not resolve: under a ban counted once and claimed, so no later
/// reading of it reports it again; under hygiene undecided, a later reading free to find it.
fn leaveUnread(c: *Context, definition: Rule.Definition, ban: bool, reported: *std.AutoHashMapUnmanaged(Ast.TokenIndex, void), token: Ast.TokenIndex, why: binding.Unknown) Context.Error!void {
    if (!ban) return if (reported.contains(token)) {} else c.undecidedAt(definition.id, token, why);
    if ((try reported.getOrPut(c.allocator, token)).found_existing) return;
    try c.unknownAt(definition.id, token, why);
}

/// A rule that reads `.exits`: an exit's result given to arithmetic, a comparison or a narrowing
/// cast, straight or through a const local it initializes (and the const locals that alias it), at
/// each use of the local that is one. A var takes the value out of this reading, as a call's
/// argument does: what it is given to is no longer this function's expression. A call whose
/// callee does not resolve, or may be an exit or another function, in that same shape is a site
/// the rule cannot decide: silent, as hygiene is, but met by a suppression of the rule on its
/// line (`Context.undecidedAt`).
pub fn exits(c: *Context, definition: Rule.Definition) Context.Error!void {
    const declared = definition.declared orelse return;
    const all = try entries(c, definition, declared.package);
    if (all.len == 0) return;
    if (all[0].package.eql(PackageRules.Identity.of(c.project, c.file))) return;
    var any = false;
    for (all) |entry| any = any or entry.governance.exits.len != 0;
    if (!any) return;
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const names = try exitNames(c, all);
    for (try c.callsIn(c.file)) |made| {
        const node = made.node;
        const token = tree.nodeMainToken(node);
        if (c.inTest(token)) continue;
        const call = (try c.callAt(c.file, node)) orelse continue;
        // The exit's entry where the callee is one; null where the rule cannot decide whether it
        // is (no callee resolves, or the choice holds an exit and another function).
        const entry: ?Entry = switch (call.callee) {
            .function => |function| ofExit(all, function) orelse continue,
            .choice => |each| undecided: {
                var exit: ?Entry = null;
                var other = false;
                for (each) |function| {
                    if (ofExit(all, function)) |found| exit = found else other = true;
                }
                const found = exit orelse continue;
                break :undecided if (other) null else found;
            },
            // A member spelled as no exit is none, whatever its holder is.
            .any => if (spelledAmong(tree, made.callee_expr, names)) null else continue,
        };
        const why: binding.Unknown = if (call.callee == .any) call.callee.any else .unsupported;
        if (try bareUse(c, tree, model, node)) |use| {
            try bare(c, definition, entry, why, token, use);
            continue;
        }
        // The const local the result initializes, then each const local that aliases one.
        var held: [16]Model.Declaration.Id = undefined;
        var count: usize = 0;
        if (constLocal(tree, model, node)) |local| {
            held[0] = local;
            count = 1;
        }
        var next: usize = 0;
        while (next < count) : (next += 1) {
            for (model.references) |reference| {
                const declaration = reference.declaration orelse continue;
                if (declaration != held[next]) continue;
                if (try bareUse(c, tree, model, reference.node)) |use| {
                    try bare(c, definition, entry, why, reference.token, use);
                } else if (constLocal(tree, model, reference.node)) |alias| {
                    if (count < held.len and std.mem.findScalar(Model.Declaration.Id, held[0..count], alias) == null) {
                        held[count] = alias;
                        count += 1;
                    }
                }
            }
        }
    }
}

/// The name of each exit of `all`, and of each alias of one in the program.
fn exitNames(c: *Context, all: []const Entry) Context.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (all) |entry| {
        for (entry.governance.exits) |exit| try names.append(c.allocator, declName(c.project, exit));
        try Governed.aliasNames(c, .program, entry.governance.exits, null, &names);
    }
    return names.items;
}

/// Whether a call's callee may be a member named one of `names`: a member access spelling
/// another is none of them, and a plain name may hold any.
fn spelledAmong(tree: *const Ast, callee: Ast.Node.Index, names: []const []const u8) bool {
    const at = syntax.ungrouped(tree, callee);
    if (tree.nodeTag(at) != .field_access) return true;
    const spelled = tree.tokenSlice(tree.nodeData(at).node_and_token[1]);
    for (names) |name| if (std.mem.eql(u8, name, spelled)) return true;
    return false;
}

/// An exit's bare value given to `use` at `token`: a finding where the call is `entry`'s exit
/// and the use loses its checks, a site the rule cannot decide where either is unknown (the
/// callee for `why`).
fn bare(c: *Context, definition: Rule.Definition, entry: ?Entry, why: binding.Unknown, token: Ast.TokenIndex, use: Use) Context.Error!void {
    const exit = entry orelse return c.undecidedAt(definition.id, token, why);
    switch (use) {
        .loses => |shape| try reportBare(c, definition, exit, token, shape),
        .undecided => |unread| try c.undecidedAt(definition.id, token, unread),
    }
}

/// What a bare value is given to: a use that loses its checks (`loses`, its shape), or a cast
/// whose widths the run does not read (`undecided`, and why).
const Use = union(enum) { loses: []const u8, undecided: binding.Unknown };

fn reportBare(c: *Context, definition: Rule.Definition, entry: Entry, token: Ast.TokenIndex, shape: []const u8) Context.Error!void {
    try c.at(definition.id, token, try c.allocator.print("{s}'s bare value given to {s} loses its checks: use the type's own operation", .{ typeName(c, entry), shape }));
}

/// What `value`, an exit's bare result, is given to past parentheses, where that loses its checks:
/// checked arithmetic, a comparison or a narrowing cast; undecided for a cast either of whose
/// widths the run does not read; null for anything else.
fn bareUse(c: *Context, tree: *const Ast, model: *const Model, value: Ast.Node.Index) Context.Error!?Use {
    var parent = model.parentOf(value) orelse return null;
    while (tree.nodeTag(parent) == .grouped_expression) parent = model.parentOf(parent) orelse return null;
    // The arithmetic Zig checks. Bits, shifts and wrapping or saturating arithmetic check
    // nothing to lose, and a type has no operation of its own for them (a parity bit, a wheel's
    // slot of a raw instant).
    if (syntax.arithmetic(tree, parent)) |operation| return if (syntax.checked(operation.operator)) .{ .loses = "arithmetic" } else null;
    return switch (syntax.formOf(tree.nodeTag(parent))) {
        .comparison => .{ .loses = "a comparison" },
        else => {
            const builtin = syntax.builtinName(tree, parent) orelse return null;
            if (!std.mem.eql(u8, builtin, "@intCast") and !std.mem.eql(u8, builtin, "@truncate")) return null;
            // Only a cast into a type that cannot hold every value of the exit's: a widening
            // loses nothing, and a width either side's build decides is not read (hygiene).
            const given = try c.resolveIn(c.file, value);
            const from = intType(given) orelse return .{ .undecided = if (given == .unknown) given.unknown else .unsupported };
            const made = try c.castType(c.file, parent);
            const into = intType(made) orelse return .{ .undecided = if (made == .unknown) made.unknown else .unsupported };
            if (holdsAll(into, from)) return null;
            return .{ .loses = "a narrowing cast" };
        },
    };
}

/// The const local of a function `value` initializes, past parentheses (`const x = value;`); null
/// for a var, a container's declaration, a destructure or any other place.
fn constLocal(tree: *const Ast, model: *const Model, value: Ast.Node.Index) ?Model.Declaration.Id {
    var child = value;
    var parent = model.parentOf(value) orelse return null;
    while (tree.nodeTag(parent) == .grouped_expression) {
        child = parent;
        parent = model.parentOf(parent) orelse return null;
    }
    const declaration = tree.fullVarDecl(parent) orelse return null;
    if (tree.tokenTag(declaration.ast.mut_token) != .keyword_const) return null;
    if (declaration.ast.init_node.unwrap() != child) return null;
    for (model.declarations, 0..) |each, index| {
        if (each.kind != .variable or each.node != parent) continue;
        return switch (model.scopes[@backingInt(each.scope)].kind) {
            .file, .container => null,
            else => @fromBackingInt(@intCast(index)),
        };
    }
    return null;
}

/// An integer type of a width every build gives it (`u32`, `i7`), as a value's type names it.
const Int = struct { signed: bool, bits: u16 };

fn intType(value: Typed.Value) ?Int {
    const name = switch (value) {
        .primitive => |name| name,
        // A width a build chooses is not read: hygiene is silent where it does not know.
        .alternatives => return null,
        else => return null,
    };
    if (name.len < 2 or (name[0] != 'u' and name[0] != 'i')) return null;
    const bits = std.fmt.parseInt(u16, name[1..], 10) catch return null;
    return .{ .signed = name[0] == 'i', .bits = bits };
}

/// Whether every value of `from` is one of `into`.
fn holdsAll(into: Int, from: Int) bool {
    if (from.signed and !into.signed) return false;
    if (!from.signed and into.signed) return into.bits > from.bits;
    return into.bits >= from.bits;
}

/// The entry that governs `container`.
fn ofContainer(all: []const Entry, container: Typed.Container) ?Entry {
    for (all) |each| for (each.governance.containers) |one| if (one.file == container.file and one.scope == container.scope) return each;
    return null;
}

/// The entry `exit` is an exit of.
fn ofExit(all: []const Entry, exit: binding.Decl) ?Entry {
    for (all) |each| for (each.governance.exits) |one| if (std.meta.eql(one, exit)) return each;
    return null;
}

fn declName(project: *const Project, decl: binding.Decl) []const u8 {
    return project.at(decl.file).model.declarations[@backingInt(decl.index)].name;
}

/// The governed type as its entry writes it.
fn typeName(c: *Context, entry: Entry) []const u8 {
    const decl = entry.governance.type.declaration() orelse return "a governed type";
    return declName(c.project, decl);
}
