//! The rules a package declares to read `.replaces` (PackageRules, vocabulary version 2): a
//! reference that resolves into an entry's target (a declaration, a container's functions, a
//! field), a builtin it names, an `extern` bound to its symbol, or, for an entry held by value
//! (`.held = .field`), a struct field of its type, outside the declaring package and outside a
//! seam the project declares. The declaring package may use its target only inside the entry's
//! `.door` where it names one, anywhere in its own files where it does not. A ban reports what
//! it cannot resolve where the reference spells a target's name; a hygiene rule reports only
//! what it resolves.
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
const Report = @import("Report.zig");
const Rule = @import("Rule.zig");
const Spelling = @import("Spelling.zig");

/// One entry as the run reads it, with the package that declares it.
pub const Entry = struct { replacement: PackageRules.Replacement, package: PackageRules.Identity };

/// Every `.replaces` entry of the run's packages, each once, for the run.
const Entries = struct { built: bool = false, all: std.ArrayList(Entry) = .empty };

/// The entries naming `rule`, by its id.
pub fn entries(c: *Context, rule: []const u8) Context.Error![]const Entry {
    const rule_memory = c.keep();
    defer c.allocator = rule_memory;
    const found = try c.memo(Entries);
    if (!found.built) {
        found.built = true;
        for (c.project.sources) |*source| {
            if (source.input.kind == .zon) continue;
            if (c.member(c.rootOf(source.id), "lint_rules") == null) continue;
            const rules = try c.packageRules(source.id);
            for (rules.replacements) |replacement| {
                const same = for (found.all.items) |known| {
                    if (known.replacement.file == replacement.file and known.replacement.node == replacement.node) break true;
                } else false;
                if (!same) try found.all.append(c.runAllocator(), .{ .replacement = replacement, .package = rules.package });
            }
        }
    }
    var named: std.ArrayList(Entry) = .empty;
    for (found.all.items) |entry| if (std.mem.eql(u8, entry.replacement.rule, rule)) try named.append(c.allocator, entry);
    return named.items;
}

pub fn check(c: *Context, definition: Rule.Definition) Context.Error!void {
    const declared = definition.declared orelse return;
    const all = try entries(c, definition.name);
    if (all.len == 0) return;
    const here = PackageRules.Identity.of(c.project, c.file);
    // The entries that govern this file: the declaring package's own only where a door narrows them.
    var governed: std.ArrayList(Governed.Governed) = .empty;
    var held: std.ArrayList(usize) = .empty;
    var builtins: std.ArrayList(usize) = .empty;
    for (all, 0..) |entry, i| {
        const replacement = entry.replacement;
        if (entry.package.eql(here) and replacement.door == null) continue;
        if (replacement.held) {
            try held.append(c.allocator, i);
            continue;
        }
        switch (replacement.target) {
            .decl, .members, .field => for (replacement.declarations()) |decl| try governed.append(c.allocator, .{
                .target = .{ .declaration = declName(c.project, decl), .production = true },
                .index = i,
                .name = declName(c.project, decl),
                .decls = try c.allocator.dupe(binding.Decl, &.{decl}),
                .symbol = null,
            }),
            .symbol => |symbol| try governed.append(c.allocator, .{ .target = .{ .declaration = symbol, .production = true }, .index = i, .name = symbol, .decls = &.{}, .symbol = symbol }),
            .builtin => try builtins.append(c.allocator, i),
            // A target the declaring package's own run refuses (`PackageRules` problems): under a
            // ban, its sites here are unread, so this run is incomplete too.
            .unresolved => if (declared.kind == .ban) try c.refuse(try c.allocator.print("{s}: an entry of {s}'s lint_rules names a target glint does not resolve, so its sites here are unread", .{ definition.name, entry.package.name })),
        }
    }
    var sites: std.ArrayList(Governed.Site) = .empty;
    var unread: std.ArrayList(Governed.Unread) = .empty;
    try Governed.sitesLeaving(c, governed.items, &sites, &unread);
    const Found = struct { site: Governed.Site, entry: Entry, fix: []const Report.Edit };
    var found: std.ArrayList(Found) = .empty;
    for (sites.items) |site| {
        const entry = all[site.index];
        // A use through an alias the run reports is no second site: the alias is, where it
        // spells the target (review 8, m8).
        if (site.through_alias) continue;
        // The ban means a value of the target is held only through the entry's answer: the
        // target as an argument of that answer (`Secret(T)`) is the answer, and an operand of a
        // comparison of types (`T != U`) makes no value. Neither is a site; a parameter, field,
        // local, result type or call naming the target is.
        // An argument of a call whose callee the run does not resolve (a `var` owner no
        // compilation types: `owner.make(T.generate, args)`) may be the answer's: counted under
        // a ban, never a finding.
        switch (try answerArgument(c, entry, site.node)) {
            .yes => continue,
            .unknown => |why| {
                if (declared.kind == .ban) try c.unknownAt(definition.id, site.token, why);
                continue;
            },
            .no => {},
        }
        if (try typeComparison(c, site.node)) continue;
        // A field's name as a union's tag tested (`op == .net_read`, a prong `.net_read =>`)
        // asks what the union holds and makes no value of the field: not a site.
        if (entry.replacement.target == .field and tagTest(c, site.node)) continue;
        // std's assert evaluated as the program compiles (a `comptime` block, or a `comptime`
        // call) fails as a compile error, never as undefined behaviour in a fast build: what
        // A013 replaces it for. Not a site (visor's layout checks, 8i).
        if (try replacesAssert(c, entry) and atComptime(c, site.node)) continue;
        if (!try applies(c, entry, site.node)) continue;
        const fix = if (entry.replacement.drop_in) |drop_in| try dropInFix(c, entry, drop_in, site, sites.items) else &.{};
        try found.append(c.allocator, .{ .site = site, .entry = entry, .fix = fix });
    }
    // An import whose every use the fixes rewrite goes with them, made once however many carry it.
    var rewritten: std.ArrayList(Report.Edit) = .empty;
    for (found.items) |each| try rewritten.appendSlice(c.allocator, each.fix);
    const unused = try importsLeftUnused(c, rewritten.items);
    for (found.items) |each| {
        const fix = if (each.fix.len == 0 or unused.len == 0) each.fix else try std.mem.concat(c.allocator, Report.Edit, &.{ each.fix, unused });
        try c.atDefinitionFixed(definition.id, each.site.token, try message(c, each.entry), each.site.decl, fix);
    }
    // Under a ban, a reference spelling a target's name that does not resolve is no pass
    // (`Context.unknownAt`). A hygiene rule reports only what it resolves.
    if (declared.kind == .ban) for (unread.items) |missed| {
        const tree = &c.project.at(c.file).file.tree;
        try c.unknownAt(definition.id, tree.firstToken(missed.node), missed.why);
    };
    try builtinSites(c, definition, all, builtins.items);
    try heldSites(c, definition, declared.kind == .ban, all, held.items);
    try viewReleases(c, definition, all, held.items);
}

/// Each release of an entry's target through a std view's own handle (`w.file.close(io)`, `w`
/// one of `stdViews`): the view held the handle's owner, which nothing checks. A view borrows
/// its handle only where something else releases it.
fn viewReleases(c: *Context, definition: Rule.Definition, all: []const Entry, indexes: []const usize) Context.Error!void {
    if (indexes.len == 0) return;
    const views = try stdViews(c);
    if (views.len == 0) return;
    const tree = &c.project.at(c.file).file.tree;
    for (try c.callsIn(c.file)) |call| {
        const holder = switch (call.receiver) {
            .bound => |node| syntax.ungrouped(tree, node),
            .none, .unknown => continue,
        };
        const callee = switch (call.callee) {
            .function => |function| function,
            .choice, .any => continue,
        };
        if (tree.nodeTag(holder) != .field_access) continue;
        if (!isView(try c.resolveIn(c.file, tree.nodeData(holder).node_and_token[0]), views)) continue;
        const record = c.project.at(callee.file).model.declarations[@backingInt(callee.index)];
        if (!std.mem.eql(u8, record.name, "close")) continue;
        const token = tree.lastToken(call.callee_expr);
        if (c.inTest(token)) continue;
        for (indexes) |index| {
            const entry = all[index];
            if (!try applies(c, entry, call.node)) continue;
            for (entry.replacement.declarations()) |target| switch (try c.declaration(target)) {
                .container, .instance => |made| if (made.file == callee.file and made.scope == record.scope) {
                    try c.at(definition.id, token, try message(c, entry));
                },
                else => {},
            };
        }
    }
}

/// Whether `value` is one of `views`, or a single pointer to one.
fn isView(value: Typed.Value, views: []const Typed.Container) bool {
    const inner = if (value == .pointer and value.pointer.size == .one) value.pointer.child.* else value;
    const made = switch (inner) {
        .container, .instance => |made| made,
        else => return false,
    };
    for (views) |view| if (view.file == made.file and view.scope == made.scope) return true;
    return false;
}

/// Whether `entry` governs the site at `node`: anywhere outside its package; inside it, only
/// outside the door's functions, and never in the `lint_rules` that declares it.
fn applies(c: *Context, entry: Entry, node: Ast.Node.Index) Context.Error!bool {
    if (!entry.package.eql(PackageRules.Identity.of(c.project, c.file))) return true;
    const holder = holderOf(c, node) orelse return true;
    // The package's own `lint_rules`, as PackageRules reads it from the file.
    if ((try c.packageRules(c.file)).declared) |declared| if (std.meta.eql(declared, holder)) return false;
    for (entry.replacement.door orelse return false) |door| {
        const decl = door.declaration() orelse continue;
        if (std.meta.eql(decl, holder)) return false;
    }
    return true;
}

/// Whether `node` is an argument of a call of one of `entry`'s answers (`Secret(T)`), or names
/// a member of the target that is one (`owner.makeOrError(T.generate, args)`: the target's maker,
/// handed to the answer that makes it in place). Unknown where it is an argument of a call whose
/// callee the run does not resolve.
fn answerArgument(c: *Context, entry: Entry, node: Ast.Node.Index) Context.Error!binding.Is {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var at = node;
    var parent = model.parentOf(at) orelse return .no;
    if (tree.nodeTag(parent) == .field_access and tree.nodeData(parent).node_and_token[0] == at) {
        at = parent;
        parent = model.parentOf(at) orelse return .no;
    }
    // A branch of a choice the argument is (`Secret(if (seeded) [n]u8 else T)`): the type handed
    // to the answer either way. The operand `@as` converts (`Secret(@as(type, T))`) is the type
    // handed to it too.
    while (tree.nodeTag(parent) == .grouped_expression or isBranchOf(tree, parent, at) or isConverted(tree, parent, at)) {
        at = parent;
        parent = model.parentOf(at) orelse return .no;
    }
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, parent) orelse return .no;
    if (std.mem.findScalar(Ast.Node.Index, call.ast.params, at) == null) return .no;
    const callees: []const binding.Decl = switch ((try c.callAt(c.file, parent) orelse return .no).callee) {
        .function => |one| &.{one},
        .choice => |each| each,
        .any => |why| return .{ .unknown = why },
    };
    for (callees) |callee| if (!isAnswer(entry, callee)) return .no;
    return if (callees.len != 0) .yes else .no;
}

/// Whether `decl` is one of `entry`'s answers.
fn isAnswer(entry: Entry, decl: binding.Decl) bool {
    for (entry.replacement.with) |answer| for (answer.declarations()) |each| {
        if (std.meta.eql(each, decl)) return true;
    };
    return false;
}

/// Whether `child` is the then or else result of the `if` at `parent`, never its condition.
fn isBranchOf(tree: *const Ast, parent: Ast.Node.Index, child: Ast.Node.Index) bool {
    const branch = tree.fullIf(parent) orelse return false;
    return branch.ast.then_expr == child or branch.ast.else_expr.unwrap() == child;
}

/// Whether `child` is the operand the `@as` at `parent` converts, never the type it names.
fn isConverted(tree: *const Ast, parent: Ast.Node.Index, child: Ast.Node.Index) bool {
    if (!syntax.isBuiltin(tree, parent, "@as")) return false;
    var buffer: [2]Ast.Node.Index = undefined;
    const arguments = tree.builtinCallParams(&buffer, parent) orelse return false;
    return arguments.len == 2 and arguments[1] == child;
}

/// Whether `node`, a type, is an operand of `==` or `!=`: a comparison of types, which holds no
/// value of either.
fn typeComparison(c: *Context, node: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var at = node;
    var parent = model.parentOf(at) orelse return false;
    while (tree.nodeTag(parent) == .grouped_expression) {
        at = parent;
        parent = model.parentOf(at) orelse return false;
    }
    switch (tree.nodeTag(parent)) {
        .equal_equal, .bang_equal => {},
        else => return false,
    }
    // Zig compares a type only with a type: one operand that is one makes the comparison one of
    // types, the other a type too, where it does not resolve (`K.SecretKey` of a comptime `K`).
    const lhs, const rhs = tree.nodeData(parent).node_and_node;
    for ([_]Ast.Node.Index{ lhs, rhs }) |operand| {
        const value = try c.resolveIn(c.file, operand);
        // A type in any build's part makes it a comparison of types.
        for (Typed.valueParts(&value)) |part| switch (part) {
            .container => return true,
            .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
            else => {},
        };
    }
    return false;
}

/// Whether `node`, an enum literal, is a tag tested: an operand of `==` or `!=`, or an item of a
/// switch prong.
fn tagTest(c: *Context, node: Ast.Node.Index) bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    if (tree.nodeTag(node) != .enum_literal) return false;
    var at = node;
    var parent = model.parentOf(at) orelse return false;
    while (tree.nodeTag(parent) == .grouped_expression) {
        at = parent;
        parent = model.parentOf(at) orelse return false;
    }
    return switch (tree.nodeTag(parent)) {
        .equal_equal, .bang_equal => true,
        .switch_case_one, .switch_case_inline_one, .switch_case, .switch_case_inline => for (tree.fullSwitchCase(parent).?.ast.values) |item| {
            if (item == at) break true;
        } else false,
        else => false,
    };
}

/// Whether `entry` replaces std's `debug.assert`.
fn replacesAssert(c: *Context, entry: Entry) Context.Error!bool {
    for (entry.replacement.declarations()) |decl| if (try Governed.isStd(c, decl, "debug.assert") == .yes) return true;
    return false;
}

/// Whether `node` is evaluated only as the program compiles: inside a `comptime` block or
/// expression, within its function if it has one.
fn atComptime(c: *Context, node: Ast.Node.Index) bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var up = model.parentOf(node);
    while (up) |parent| : (up = model.parentOf(parent)) switch (tree.nodeTag(parent)) {
        .@"comptime" => return true,
        .fn_decl => return false,
        else => {},
    };
    return false;
}

/// The function, or else the container-level declaration, that holds `node`.
fn holderOf(c: *Context, node: Ast.Node.Index) ?binding.Decl {
    if (c.functionHolding(c.file, node)) |function| return function;
    const model = &c.project.at(c.file).model;
    var at: ?Ast.Node.Index = node;
    while (at) |each| : (at = model.parentOf(each)) {
        for (model.declarations, 0..) |decl, i| {
            if (decl.node != each or (decl.kind != .variable and decl.kind != .function)) continue;
            return .{ .file = c.file, .index = @fromBackingInt(@intCast(i)) };
        }
    }
    return null;
}

/// Each call of a builtin an entry names.
fn builtinSites(c: *Context, definition: Rule.Definition, all: []const Entry, indexes: []const usize) Context.Error!void {
    if (indexes.len == 0) return;
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |_, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const name = syntax.builtinName(tree, node) orelse continue;
        for (indexes) |index| {
            const entry = all[index];
            if (!std.mem.eql(u8, entry.replacement.target.builtin, name)) continue;
            if (c.inTest(tree.nodeMainToken(node)) or !try applies(c, entry, node)) continue;
            try c.at(definition.id, tree.nodeMainToken(node), try message(c, entry));
        }
    }
}

/// Each struct field whose type is an entry's target held by value (`.held = .field`): the
/// type itself, or an optional, an array or an error union of it, each holding one or more by
/// value, never a pointer, slice or optional pointer to it; or a container no selected file
/// declares (std's `EnumArray(E, File)`, another package's) whose compiled members hold it so,
/// read through such containers alone, never into the entry's answers. Every field written in
/// the file is read, a tuple's too (`struct { std.Io.File, u8 }`), which has no name and so no
/// declaration: its site is its type's first token. A type a declaration builds with `@Struct`,
/// `@Union` or `@Tuple` has no field written: its compiled members are read the same way, each
/// at the element of a field-types argument written in place (`&.{ ... }`, `&[_]type{ ... }`,
/// `&@splat(T)`), else at the builtin; one no compiled root emits is counted.
fn heldSites(c: *Context, definition: Rule.Definition, ban: bool, all: []const Entry, indexes: []const usize) Context.Error!void {
    if (indexes.len == 0) return;
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var stops: std.ArrayList([]const Typed.Container) = .empty;
    const views = try stdViews(c);
    for (indexes) |index| try stops.append(c.allocator, try std.mem.concat(c.allocator, Typed.Container, &.{ try answerContainers(c, all[index]), views }));
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        if (builtType(tree, node)) |types_at| {
            try builtSites(c, definition, ban, all, indexes, stops.items, node, types_at);
            continue;
        }
        // An enum's tag (`ltr`) and a union's untyped one (`none`) write no type; a tuple's
        // field writes no name, its main token its type.
        const field = model.containerField(tree, node) orelse continue;
        const written = field.ast.type_expr.unwrap() orelse continue;
        const token = if (field.ast.tuple_like) tree.firstToken(written) else field.ast.main_token;
        const value = try c.resolveIn(c.file, written);
        var compiled: ?Typed.Value = null;
        for (indexes, stops.items) |index, answers| {
            const entry = all[index];
            for (entry.replacement.declarations()) |target| {
                var held = try heldBy(c, value, target, answers);
                // A type the source does not read whole (`?std.Io.File`, a type function's
                // instance, `std.EnumArray(E, File)`) is the compilation's type of the field.
                if (held == .unknown and !field.ast.tuple_like) {
                    if (compiled == null) compiled = if (fieldDeclaration(c.file, model, node)) |decl| try c.declaration(decl) else .{ .unknown = held.unknown };
                    const again = try heldBy(c, compiled.?, target, answers);
                    if (again != .unknown) held = again;
                }
                if (held == .no or c.inTest(token) or !try applies(c, entry, node)) continue;
                // Under a ban, a field whose type is unknown is no pass (`Context.unknownAt`).
                if (held == .unknown) {
                    if (ban) try c.unknownAt(definition.id, token, held.unknown);
                    continue;
                }
                try c.at(definition.id, token, try message(c, entry));
            }
        }
    }
}

/// The declaration of the named field at `node` of `file`.
fn fieldDeclaration(file: Project.FileId, model: *const Model, node: Ast.Node.Index) ?binding.Decl {
    for (model.declarations, 0..) |record, i| {
        if (record.kind == .field and record.node == node) return .{ .file = file, .index = @fromBackingInt(@intCast(i)) }; // safe: declarations are counted in u32
    }
    return null;
}

/// The argument position of the field types a builtin that builds a type takes (`@Struct`,
/// `@Union`: the fourth; `@Tuple`: the one); null for any other node.
fn builtType(tree: *const Ast, node: Ast.Node.Index) ?usize {
    switch (tree.nodeTag(node)) {
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {},
        else => return null,
    }
    const name = tree.tokenSlice(tree.nodeMainToken(node));
    if (std.mem.eql(u8, name, "@Struct") or std.mem.eql(u8, name, "@Union")) return 3;
    if (std.mem.eql(u8, name, "@Tuple")) return 0;
    return null;
}

/// The sites of a type the builtin at `node` builds: the declaration it is the value of
/// (`const Log = @Struct(...)`), its compiled members read by `Context.builtHolds`.
fn builtSites(c: *Context, definition: Rule.Definition, ban: bool, all: []const Entry, indexes: []const usize, stops: []const []const Typed.Container, node: Ast.Node.Index, types_at: usize) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const builtin_token = tree.nodeMainToken(node);
    if (c.inTest(builtin_token)) return;
    var params_buffer: [2]Ast.Node.Index = undefined;
    const params = tree.builtinCallParams(&params_buffer, node) orelse return;
    var elements_buffer: [2]Ast.Node.Index = undefined;
    const elements = writtenTypes(tree, &elements_buffer, if (types_at < params.len) params[types_at] else null);
    const decl = builtDeclaration(tree, model, node);
    for (indexes, stops) |index, answers| {
        const entry = all[index];
        if (!try applies(c, entry, node)) continue;
        for (entry.replacement.declarations()) |target| {
            const want = switch (try c.declaration(target)) {
                .container, .instance => |made| made,
                else => continue,
            };
            const members = if (decl) |record| try c.builtHolds(c.file, record.scope, record.name, want, answers) else null;
            // A type no compiled root emits as a declaration's is the compilation's to decide.
            const held = members orelse {
                if (ban) try c.unknownAt(definition.id, builtin_token, .comptime_dependent);
                continue;
            };
            for (held, 0..) |is, member| {
                if (is == .no) continue;
                const token = switch (elements) {
                    .each => |each| if (member < each.len) tree.firstToken(each[member]) else builtin_token,
                    .all => |one| tree.firstToken(one),
                    .none => builtin_token,
                };
                if (is == .unknown) {
                    if (ban) try c.unknownAt(definition.id, token, is.unknown);
                    continue;
                }
                try c.at(definition.id, token, try message(c, entry));
            }
        }
    }
}

/// A field-types argument as written: its elements in place (`&.{ A, B }`, `&[_]type{ A, B }`),
/// the one type every field takes (`&@splat(T)`), or none written in place. A short literal's
/// elements are held in `buffer`, which the caller keeps while it reads them.
const Written = union(enum) { each: []const Ast.Node.Index, all: Ast.Node.Index, none };
fn writtenTypes(tree: *const Ast, buffer: *[2]Ast.Node.Index, argument: ?Ast.Node.Index) Written {
    const at = syntax.ungrouped(tree, argument orelse return .none);
    if (tree.nodeTag(at) != .address_of) return .none;
    const operand = syntax.ungrouped(tree, tree.nodeData(at).node);
    if (tree.fullArrayInit(buffer, operand)) |literal| return .{ .each = literal.ast.elements };
    var params_buffer: [2]Ast.Node.Index = undefined;
    const params = tree.builtinCallParams(&params_buffer, operand) orelse return .none;
    if (params.len != 1 or !std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(operand)), "@splat")) return .none;
    return .{ .all = params[0] };
}

/// The declaration whose value the builtin at `node` is (`const Log = @Struct(...)`, through
/// parentheses); null where it is no declaration's value.
fn builtDeclaration(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?Model.Declaration {
    var at = node;
    var parent = model.parentOf(at) orelse return null;
    while (tree.nodeTag(parent) == .grouped_expression) {
        at = parent;
        parent = model.parentOf(at) orelse return null;
    }
    const variable = tree.fullVarDecl(parent) orelse return null;
    if (variable.ast.init_node.unwrap() != at) return null;
    for (model.declarations) |record| if (record.kind == .variable and record.node == parent) return record;
    return null;
}

/// The containers an entry's answers make (`own.OwnedIo`'s, `own.Unowned`): a value held in one
/// is held as the ban means it to be.
fn answerContainers(c: *Context, entry: Entry) Context.Error![]const Typed.Container {
    var out: std.ArrayList(Typed.Container) = .empty;
    for (entry.replacement.with) |answer| for (answer.declarations()) |decl| {
        var value = try c.declaration(decl);
        if (value == .function) value = (try c.template(decl)) orelse continue;
        switch (value) {
            .container, .instance => |made| try out.append(c.allocator, made),
            else => {},
        }
    };
    return out.items;
}

/// std's readers and writers over a handle: each holds its handle by value and never closes it,
/// by std's design, so a field holding one borrows the handle, as `*std.Io.File` does. The
/// handle's owner, wherever it lives, is the one a ban on holding the handle checks.
const std_views = [_][]const u8{ "Io.File.Reader", "Io.File.Writer", "Io.net.Stream.Reader", "Io.net.Stream.Writer" };

/// The containers `std_views` name in the run's std: a value held in one is borrowed.
fn stdViews(c: *Context) Context.Error![]const Typed.Container {
    var out: std.ArrayList(Typed.Container) = .empty;
    for (std_views) |path| switch (try Governed.declarations(c, "std", path)) {
        .decls => |decls| for (decls) |decl| switch (try c.declaration(decl)) {
            .container, .instance => |made| try out.append(c.allocator, made),
            .alternatives => |parts| for (parts) |part| switch (part) {
                .container, .instance => |made| try out.append(c.allocator, made),
                else => {},
            },
            else => {},
        },
        .none, .unknown => {},
    };
    return out.items;
}

/// Whether a field's type `value` holds `target`'s type by value, as the compilation types it,
/// through optionals, arrays and error unions, and the members of containers no selected file
/// declares but `answers`.
fn heldBy(c: *Context, value: Typed.Value, target: binding.Decl, answers: []const Typed.Container) Context.Error!binding.Is {
    const made = try c.declaration(target);
    // Held where it holds any build's type of the target.
    if (made == .alternatives) {
        var unknown: ?binding.Unknown = null;
        for (made.alternatives) |part| switch (try heldByType(c, value, part, answers)) {
            .yes => return .yes,
            .no => {},
            .unknown => |why| unknown = why,
        };
        return if (unknown) |why| .{ .unknown = why } else .no;
    }
    return heldByType(c, value, made, answers);
}

/// Whether a field's type `value` holds `made`, one build's type of the target, by value.
fn heldByType(c: *Context, value: Typed.Value, made: Typed.Value, answers: []const Typed.Container) Context.Error!binding.Is {
    const want = switch (made) {
        .container, .instance => |container| container,
        .alternatives => unreachable, // unreachable: heldBy reads a choice part by part
        else => return .no,
    };
    switch (value) {
        .optional, .array, .error_union => |inner| return heldByType(c, inner.*, made, answers),
        .container, .instance => |container| {
            if (container.file == want.file and container.scope == want.scope) return .yes;
            // A container a selected file declares has its own fields' sites; an answer holds
            // the value as the ban means, and a std view (`stdViews`) borrows it.
            if (c.project.at(container.file).input.selected) return .no;
            for (answers) |answer| if (answer.file == container.file and answer.scope == container.scope) return .no;
            return c.containerHolds(container, want, answers);
        },
        .alternatives => |parts| {
            for (parts) |part| if (try heldByType(c, part, made, answers) == .yes) return .yes;
            return .no;
        },
        .unknown => |why| return .{ .unknown = why },
        else => return .no,
    }
}

/// What a site of `entry` says: who replaces it, why, and with what.
fn message(c: *Context, entry: Entry) Context.Error![]const u8 {
    var answers: std.ArrayList(u8) = .empty;
    for (entry.replacement.with, 0..) |answer, i| {
        if (i != 0) try answers.appendSlice(c.allocator, ", ");
        const decl = answer.declaration() orelse continue;
        try answers.appendSlice(c.allocator, declName(c.project, decl));
    }
    return c.allocator.print("replaced by {s}: {s}; use {s}", .{ entry.package.name, entry.replacement.why, answers.items });
}

/// The fix of a site of an entry with a `.drop_in`: the call written with the answer, and the
/// message argument where the answer takes one, the call's arguments as written. A private
/// container alias of the target (`const assert = std.debug.assert;`), the one site of its
/// uses, is fixed with every call through it, the alias spelling the answer: a use that is no
/// call leaves it unfixed. Where the file reaches the
/// declaring package through no import, the fix adds the one the package's other files make.
/// No fix where the answer cannot be spelled from the file: the declaring package's own code,
/// a file a build script compiles, or a package its module reaches under no one name.
fn dropInFix(c: *Context, entry: Entry, drop_in: PackageRules.Replacement.DropIn, site: Governed.Site, sites: []const Governed.Site) Context.Error![]const Report.Edit {
    if (entry.package.eql(PackageRules.Identity.of(c.project, c.file))) return &.{};
    if (c.project.at(c.file).input.compilations != .program) return &.{};
    const spelled = (try answerSpelling(c, entry, drop_in.answer)) orelse return &.{};
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var edits: std.ArrayList(Report.Edit) = .empty;
    if (spelled.import) |import| try edits.append(c.allocator, import);
    if (aliasOf(c, site, sites)) |alias| {
        try edits.append(c.allocator, replacing(tree, alias.init, spelled.path));
        const record = model.declarations[@backingInt(alias.decl)];
        for (model.references) |reference| {
            if (reference.declaration != alias.decl or reference.node == record.node) continue;
            const call = callOf(tree, model, reference.node) orelse return &.{};
            if (drop_in.message) try edits.append(c.allocator, (try messageArgument(c, tree, call)) orelse return &.{});
        }
        return edits.items;
    }
    const call = callOf(tree, model, site.node) orelse return &.{};
    try edits.append(c.allocator, replacing(tree, site.node, spelled.path));
    if (drop_in.message) try edits.append(c.allocator, (try messageArgument(c, tree, call)) orelse return &.{});
    return edits.items;
}

/// The removal of each private container-level `@import` declaration of the checked file that
/// is used, and only inside what `edits` replace: the fixes rewrite its last use, and Zig refuses
/// an unused one. Its whole line goes where it holds the declaration alone.
fn importsLeftUnused(c: *Context, edits: []const Report.Edit) Context.Error![]const Report.Edit {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const root = c.rootOf(c.file);
    var out: std.ArrayList(Report.Edit) = .empty;
    for (model.declarations, 0..) |record, i| {
        if (record.kind != .variable or record.scope != root.scope or record.public) continue;
        if (Spelling.importSpelling(c, tree, record.node) == null) continue;
        const id: Model.Declaration.Id = @fromBackingInt(@intCast(i));
        var used = false;
        const kept = for (model.references) |reference| {
            if (reference.declaration != id or reference.node == record.node) continue;
            used = true;
            const at = tree.tokenToSpan(tree.firstToken(reference.node)).start;
            const inside = for (edits) |edit| {
                if (edit.start < edit.end and edit.start <= at and at < edit.end) break true;
            } else false;
            if (!inside) break true;
        } else false;
        if (kept or !used) continue;
        try out.append(c.allocator, wholeLine(tree, record.node));
    }
    return out.items;
}

/// The edit removing a container-level declaration: its line, newline included, where the line
/// holds nothing else; else the declaration's own tokens.
fn wholeLine(tree: *const Ast, node: Ast.Node.Index) Report.Edit {
    const bytes = tree.source;
    var start = tree.tokenToSpan(tree.firstToken(node)).start;
    // The `;` after a variable declaration is its last token's next.
    var end = tree.tokenToSpan(tree.lastToken(node) + 1).end;
    var line_start = start;
    while (line_start > 0 and (bytes[line_start - 1] == ' ' or bytes[line_start - 1] == '\t')) line_start -= 1;
    var line_end = end;
    while (line_end < bytes.len and (bytes[line_end] == ' ' or bytes[line_end] == '\t')) line_end += 1;
    if ((line_start == 0 or bytes[line_start - 1] == '\n') and (line_end == bytes.len or bytes[line_end] == '\n')) {
        start = line_start;
        end = if (line_end < bytes.len) line_end + 1 else line_end;
    }
    return .{ .start = start, .end = end, .text = "" };
}

/// How the checked file spells an answer: a path from an import of the declaring package, and
/// the import the fix adds where the file makes none.
const Spelled = struct { path: []const u8, import: ?Report.Edit };

fn answerSpelling(c: *Context, entry: Entry, answer: binding.Decl) Context.Error!?Spelled {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const root = c.rootOf(c.file);
    // An import the file makes, of a file of the package the answer is reached from.
    if (try Spelling.throughImports(c, entry.package, answer)) |path| return .{ .path = path, .import = null };
    // The one module name the package's other files of this program import it by.
    const here = PackageRules.Identity.of(c.project, c.file);
    var found: ?struct { spelling: []const u8, path: []const u8 } = null;
    for (c.project.imports) |edge| {
        if (!edge.in.inProgram() or std.mem.endsWith(u8, edge.spelling, ".zig") or std.mem.endsWith(u8, edge.spelling, ".zon")) continue;
        if (!here.eql(PackageRules.Identity.of(c.project, edge.from)) or !entry.package.eql(PackageRules.Identity.of(c.project, edge.target))) continue;
        const inner = (try Spelling.pathTo(c, c.rootOf(edge.target), answer, 0)) orelse continue;
        if (found) |known| {
            if (!std.mem.eql(u8, known.spelling, edge.spelling)) return null;
        } else found = .{ .spelling = edge.spelling, .path = inner };
    }
    const chosen = found orelse return null;
    if (!std.zig.isValidId(chosen.spelling)) return null;
    // A name the file declares anywhere would shadow, or be shadowed by, the import.
    for (model.declarations) |record| if (std.mem.eql(u8, record.name, chosen.spelling)) return null;
    return .{
        .path = try c.allocator.print("{s}.{s}", .{ chosen.spelling, chosen.path }),
        .import = .{ .start = importOffset(c, tree, model, root), .end = importOffset(c, tree, model, root), .text = try c.allocator.print("const {s} = @import(\"{s}\");\n", .{ chosen.spelling, chosen.spelling }) },
    };
}

/// Where an added import goes: the line after the file's last container-level import, or
/// after its leading `//!` comment lines where it makes none.
fn importOffset(c: *Context, tree: *const Ast, model: *const Model, root: Typed.Container) u32 {
    var after: ?u32 = null;
    for (model.declarations) |record| {
        if (record.kind != .variable or record.scope != root.scope) continue;
        if (Spelling.importSpelling(c, tree, record.node) == null) continue;
        const end = tree.tokenToSpan(tree.lastToken(record.node) + 1).end;
        if (after == null or end > after.?) after = end;
    }
    const bytes = tree.source;
    var at: usize = after orelse 0;
    if (after == null) {
        while (std.mem.startsWith(u8, bytes[at..], "//!")) at = if (std.mem.findScalarPos(u8, bytes, at, '\n')) |newline| newline + 1 else bytes.len;
        return @intCast(at);
    }
    return @intCast(if (std.mem.findScalarPos(u8, bytes, at, '\n')) |newline| newline + 1 else bytes.len);
}

/// The container alias of the target whose value a site is. Only a private one, so every use
/// of it is in this file.
const Alias = struct { decl: Model.Declaration.Id, init: Ast.Node.Index };

fn aliasOf(c: *Context, site: Governed.Site, sites: []const Governed.Site) ?Alias {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const decl: Model.Declaration.Id = found: {
        const parent = model.parentOf(site.node) orelse return null;
        for (model.declarations, 0..) |record, i| if (record.node == parent and record.kind == .variable) break :found @fromBackingInt(@intCast(i));
        return null;
    };
    const record = model.declarations[@backingInt(decl)];
    if (record.kind != .variable or record.public or record.exported) return null;
    const variable = tree.fullVarDecl(record.node) orelse return null;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
    if (c.functionHolding(c.file, record.node) != null) return null;
    const init = variable.ast.init_node.unwrap() orelse return null;
    for (sites) |each| if (each.node == init and !each.through_alias and each.index == site.index) return .{ .decl = decl, .init = init };
    return null;
}

/// The call whose callee is `node`.
fn callOf(tree: *const Ast, model: *const Model, node: Ast.Node.Index) ?Ast.Node.Index {
    const parent = model.parentOf(node) orelse return null;
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, parent) orelse return null;
    return if (call.ast.fn_expr == node) parent else null;
}

/// The edit writing `text` in place of `node`.
fn replacing(tree: *const Ast, node: Ast.Node.Index, text: []const u8) Report.Edit {
    return .{ .start = tree.tokenStart(tree.firstToken(node)), .end = tree.tokenToSpan(tree.lastToken(node)).end, .text = text };
}

/// The edit adding a call's arguments as written, as a string, as its last argument: after
/// the last argument, or on a line of its own where the arguments end with a comma.
fn messageArgument(c: *Context, tree: *const Ast, node: Ast.Node.Index) Context.Error!?Report.Edit {
    var buffer: [1]Ast.Node.Index = undefined;
    const arguments = (tree.fullCall(&buffer, node) orelse return null).ast.params;
    if (arguments.len == 0) return null;
    const first = tree.tokenStart(tree.firstToken(arguments[0]));
    const last_token = tree.lastToken(arguments[arguments.len - 1]);
    const written = tree.source[first..tree.tokenToSpan(last_token).end];
    var text: std.ArrayList(u8) = .empty;
    var spaced = false;
    for (written) |byte| {
        if (std.ascii.isWhitespace(byte)) {
            spaced = true;
            continue;
        }
        if (spaced and text.items.len != 0) try text.append(c.allocator, ' ');
        spaced = false;
        switch (byte) {
            '\\', '"' => try text.appendSlice(c.allocator, &.{ '\\', byte }),
            0...0x1f, 0x7f => try text.print(c.allocator, "\\x{x:0>2}", .{byte}),
            else => try text.append(c.allocator, byte),
        }
    }
    if (tree.tokenTag(last_token + 1) == .comma) {
        const comma_end = tree.tokenToSpan(last_token + 1).end;
        const line_start = if (std.mem.findScalarLast(u8, tree.source[0..first], '\n')) |newline| newline + 1 else 0;
        var indent_end = line_start;
        while (indent_end < first and (tree.source[indent_end] == ' ' or tree.source[indent_end] == '\t')) indent_end += 1;
        return .{ .start = comma_end, .end = comma_end, .text = try c.allocator.print("\n{s}\"{s}\",", .{ tree.source[line_start..indent_end], text.items }) };
    }
    const end = tree.tokenToSpan(last_token).end;
    return .{ .start = end, .end = end, .text = try c.allocator.print(", \"{s}\"", .{text.items}) };
}

fn declName(project: *const Project, decl: binding.Decl) []const u8 {
    return project.at(decl.file).model.declarations[@backingInt(decl.index)].name;
}

/// P005, glint's own replaced declaration: a reference outside test code that resolves to std's
/// `debug.print`, a hygiene rule, so one that does not resolve is silent. The program's output
/// or logging is the answer; a project names the file that is its output in a seam.
pub fn debugPrints(c: *Context) Context.Error!void {
    if (!c.config.has(.P005)) return;
    const found = try Governed.resolve(c, .P005, &.{.{ .source = "std", .declaration = "debug.print", .production = true }}, &.{0});
    var sites: std.ArrayList(Governed.Site) = .empty;
    var unread: std.ArrayList(Governed.Unread) = .empty;
    try Governed.sitesLeaving(c, found, &sites, &unread);
    for (sites.items) |site| try c.atDefinition(.P005, site.token, "production debug print; use the program's output or logging", site.decl);
}

/// Each declaration a package names in place of std's `debug.assert`: every `.with` of an entry,
/// under any rule, whose target is it. Assertion metrics count calls of them (Metrics.zig).
pub fn assertions(c: *Context) Context.Error![]const binding.Decl {
    _ = try entries(c, "");
    const all = try c.memo(Entries);
    var found: std.ArrayList(binding.Decl) = .empty;
    for (all.all.items) |entry| {
        const replaced = for (entry.replacement.declarations()) |decl| {
            if (try Governed.isStd(c, decl, "debug.assert") == .yes) break true;
        } else false;
        if (!replaced) continue;
        for (entry.replacement.with) |answer| if (answer.declaration()) |decl| try found.append(c.allocator, decl);
    }
    return found.items;
}
