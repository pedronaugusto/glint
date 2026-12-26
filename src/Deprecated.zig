//! Z011, the migration off what a declaration's own doc comment deprecates (`/// Deprecated: use
//! x.`, std's form): each reference to a deprecated declaration by meaning, and a fix where the
//! deprecation's answer follows from the declaration alone: an alias's target, or the call a
//! function that only forwards to its named replacement makes (Forward.zig); and what a Zig
//! release deprecates that no source says how to follow (Migrations.zig), std's runtime safety
//! among it where the read gates the module's own checks (SafetyRead.zig). What a release
//! deprecates ahead of a replacement that does its job is not reported (`Migrations.unready`). A name resolves
//! through the checked file's aliases and the holder's type (`list.getLastOrNull()`,
//! `std.fs.path.join`); a call the names do not show (a method through a value, `@call`, a callee
//! `@field` names, a choice of callees) counts by its callee. A literal's field (`.{ .old = x }`,
//! `.old`) resolves by the type it is written as or its place gives it. A reference by a
//! deprecated name that does not resolve is undecided (`Context.undecidedAt`), never a finding: in
//! code no compiled root holds, it is counted not reached.
const std = @import("std");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const PackageRules = @import("PackageRules.zig");
const Report = @import("Report.zig");
const SafetyRead = @import("SafetyRead.zig");
const Forward = @import("Forward.zig");
const Governed = @import("Governed.zig");
const Migrations = @import("Migrations.zig");
const Model = @import("Model.zig");
const Spelling = @import("Spelling.zig");
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");

const message = "uses a deprecated declaration";

pub fn check(c: *Context) Context.Error!void {
    if (!c.config.has(.Z011)) return;
    const tree = &c.project.at(c.file).file.tree;
    const names = try deprecatedNames(c);
    var reported: std.AutoHashMapUnmanaged(Ast.TokenIndex, void) = .empty;
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        const token = switch (tag) {
            .identifier => tree.nodeMainToken(node),
            .field_access => tree.nodeData(node).node_and_token[1],
            else => continue,
        };
        const name = try binding.memberName(c.allocator, tree.tokenSlice(token));
        // A member of the compiler's `@import("builtin")`, which no run reads: by the release's
        // renames (Migrations.zig).
        if (tag == .field_access) if (Migrations.builtinRenamed(name)) |new| {
            const holder = tree.nodeData(node).node_and_token[0];
            const model = &c.project.at(c.file).model;
            const builtin_member = Model.builtinImport(c.allocator, tree, model, holder) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidIdentifier => false,
            };
            if (builtin_member) {
                try reported.put(c.allocator, token, {});
                const span = tree.tokenToSpan(token);
                try c.fixedAt(.Z011, token, message, try c.allocator.dupe(Report.Edit, &.{.{ .start = span.start, .end = span.end, .text = new }}));
                continue;
            }
        };
        // Only a name some declaration deprecates is resolved.
        if (!names.set.contains(name)) continue;
        const decl = switch (try c.definition(c.file, node)) {
            .decl => |decl| decl,
            .none => continue,
            .unknown => |why| {
                try c.undecidedAt(.Z011, token, why);
                continue;
            },
        };
        if (!try followable(c, decl)) continue;
        try reported.put(c.allocator, token, {});
        // std's own runtime safety, which a module's own replaces only where its checks are gated.
        if (try Governed.isStd(c, decl, SafetyRead.path) == .yes) {
            const own = try SafetyRead.fix(c, node);
            try c.atDefinitionFixed(.Z011, token, if (own.len == 0) SafetyRead.message else message, decl, own);
            continue;
        }
        try c.atDefinitionFixed(.Z011, token, message, decl, try fixOf(c, node, decl));
    }
    // A literal's field, by the type it is written as or its place gives it: a struct literal's
    // `.{ .name = x }` and an enum literal `.name`, which no name resolves.
    for (tree.nodes.items(.tag), 0..) |tag, n| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(n));
        if (tag == .enum_literal) try literalField(c, names, &reported, node, tree.nodeMainToken(node));
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = tree.fullStructInit(&buffer, node) orelse continue;
        for (literal.ast.fields) |field| try literalField(c, names, &reported, node, tree.firstToken(field) - 2);
    }
    for (try c.callsIn(c.file)) |call| {
        const token = if (tree.nodeTag(call.callee_expr) == .field_access) tree.nodeData(call.callee_expr).node_and_token[1] else tree.nodeMainToken(call.callee_expr);
        if (reported.contains(token)) continue;
        // A callee a name shows was judged at that name, and an alias's value where it is written.
        switch (try c.definition(c.file, call.callee_expr)) {
            .decl => continue,
            .none, .unknown => {},
        }
        const callee: ?binding.Decl = switch (call.callee) {
            .function => |function| if (try followable(c, function)) function else null,
            // A choice counts only when every callee is deprecated.
            .choice => |each| if (each.len != 0 and for (each) |function| {
                if (!try followable(c, function)) break false;
            } else true) each[0] else null,
            .any => null,
        };
        if (callee) |function| {
            try reported.put(c.allocator, token, {});
            try c.atDefinition(.Z011, token, message, function);
        }
    }
}

/// Report the field a literal at `literal` names at `token` where its doc comment deprecates
/// every declaration it may be (`.{ .cwd_relative = path }` for a `std.Build.LazyPath`); a literal
/// its place does not type is silent.
fn literalField(c: *Context, names: *const Names, reported: *std.AutoHashMapUnmanaged(Ast.TokenIndex, void), literal: Ast.Node.Index, token: Ast.TokenIndex) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const name = try binding.memberName(c.allocator, tree.tokenSlice(token));
    if (!names.set.contains(name) or reported.contains(token)) return;
    const decls = switch (try c.literalDeclarations(c.file, literal, name)) {
        .decls => |decls| decls,
        .unknown => |why| return c.undecidedAt(.Z011, token, why),
    };
    if (decls.len == 0) return;
    for (decls) |decl| if (!try followable(c, decl)) return;
    try reported.put(c.allocator, token, {});
    try c.atDefinitionFixed(.Z011, token, message, decls[0], try literalFix(c, literal, token, decls));
}

/// The fix of a literal naming one of `decls` at `token`: an enum literal's alias (`.ReleaseSafe`)
/// becomes the name its value has in the same type (`.safe`), where every type the place may have
/// gives that one; a struct literal's field, a release's rewrite (`Migrations.cwdPathFix`).
fn literalFix(c: *Context, literal: Ast.Node.Index, token: Ast.TokenIndex, decls: []const binding.Decl) Context.Error![]const Report.Edit {
    const tree = &c.project.at(c.file).file.tree;
    if (tree.nodeTag(literal) != .enum_literal) return if (decls.len == 1) Migrations.cwdPathFix(c, literal, decls[0]) else &.{};
    var current: ?[]const u8 = null;
    for (decls) |alias| {
        const target = (try aliasTarget(c, alias)) orelse return &.{};
        const model = &c.project.at(alias.file).model;
        // Zig looks `.name` up in the place's type, which declares the alias.
        if (target.file != alias.file or model.declarations[@backingInt(target.index)].scope != model.declarations[@backingInt(alias.index)].scope) return &.{};
        const name = model.declarations[@backingInt(target.index)].name;
        if (!std.zig.isValidId(name)) return &.{};
        if (current) |one| if (!std.mem.eql(u8, one, name)) return &.{};
        current = name;
    }
    const span = tree.tokenToSpan(token);
    return c.allocator.dupe(Report.Edit, &.{.{ .start = span.start, .end = span.end, .text = current orelse return &.{} }});
}

/// The names of the run's deprecated declarations, each once: a reference by any other name is
/// none of theirs, so it is never resolved.
const Names = struct { built: bool = false, set: std.StringHashMapUnmanaged(void) = .empty };

fn deprecatedNames(c: *Context) Context.Error!*const Names {
    const found = try c.memo(Names);
    if (found.built) return found;
    found.built = true;
    const a = c.runAllocator();
    for (c.project.sources) |*source| {
        if (source.input.kind == .zon) continue;
        for (source.model.declarations, 0..) |record, i| {
            if (!deprecated(c, .{ .file = source.id, .index = @fromBackingInt(@intCast(i)) })) continue;
            try found.set.put(a, record.name, {});
        }
    }
    return found;
}

/// Whether a reference to `decl` is reported: its doc comment deprecates it and its replacement
/// does its job (not `Migrations.unready`).
fn followable(c: *Context, decl: binding.Decl) Context.Error!bool {
    return deprecated(c, decl) and !try Migrations.isUnready(c, decl);
}

/// Whether `definition`'s doc comment deprecates it: a line starting `Deprecated` (then the
/// line's end, `:`, `;`, `,`, `.` or a word `saysWhy` takes), or std's older `This function is deprecated`. The words are in any case
/// where the line opens the comment or a paragraph of it; a line that goes on with a paragraph
/// starts a sentence by its capital alone (a wrapped `deprecated spelling of a flag` is prose).
pub fn deprecated(c: *const Context, definition: binding.Decl) bool {
    const tree = &c.project.at(definition.file).file.tree;
    const decl = c.project.at(definition.file).model.declarations[@backingInt(definition.index)];
    var token = tree.firstToken(decl.node);
    while (token > 0) {
        token -= 1;
        if (tree.tokenTag(token) == .keyword_pub) continue;
        if (tree.tokenTag(token) != .doc_comment) break;
        const line = docLine(tree, token);
        const opens = token == 0 or tree.tokenTag(token - 1) != .doc_comment or docLine(tree, token - 1).len == 0;
        if (!opens and (line.len == 0 or !std.ascii.isUpper(line[0]))) continue;
        if (std.ascii.startsWithIgnoreCase(line, "this function is deprecated")) return true;
        if (!std.ascii.startsWithIgnoreCase(line, "deprecated")) continue;
        if (line.len == 10 or std.mem.findScalar(u8, ":;,.", line[10]) != null) return true;
        if (line[10] == ' ' and saysWhy(line[11..])) return true;
    }
    return false;
}

/// Whether what follows `Deprecated ` goes on to say why, since when or what instead (`in favor of
/// ...`): any other word may be what it describes (`Deprecated names a file still spells`).
fn saysWhy(rest: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, rest, " \t,;:.");
    const word = words.next() orelse return true;
    for ([_][]const u8{ "in", "since", "as", "by", "from", "after", "because", "due", "use", "see", "please", "now" }) |each| {
        if (std.ascii.eqlIgnoreCase(word, each)) return true;
    }
    return false;
}

/// The text of the doc comment line `token`, its spaces trimmed.
fn docLine(tree: *const Ast, token: Ast.TokenIndex) []const u8 {
    return std.mem.trim(u8, tree.tokenSlice(token)[3..], " \t\r");
}

/// The fix of a reference to a deprecated declaration: an alias's target (`aliasFix`), a
/// release's rewrite its source does not give (`Migrations`), or the call a function that only
/// forwards to the declaration its doc comment names makes (`Forward.fix`).
fn fixOf(c: *Context, node: Ast.Node.Index, decl: binding.Decl) Context.Error![]const Report.Edit {
    const alias = try aliasFix(c, node, decl);
    if (alias.len != 0) return alias;
    const copy = try Migrations.memmoveFix(c, node, decl);
    if (copy.len != 0) return copy;
    const replacement = (try docNamed(c, decl)) orelse return &.{};
    if (deprecated(c, replacement)) return &.{};
    return Forward.fix(c, node, decl, replacement);
}

/// The fix of a reference to a deprecated alias (`pub const old = new;`) whose value names a
/// declaration that is not deprecated: a member read of the alias's container reads the target
/// by its name where the target is that container's (`l.getLastOrNull` -> `l.last`); else the
/// reference is the target spelled through an import the file makes of its package
/// (`std.fs.max_path_bytes` -> `std.Io.Dir.max_path_bytes`). No fix for a bare name, which a
/// local could shadow, or where the target is spelled from nowhere the file reaches.
fn aliasFix(c: *Context, node: Ast.Node.Index, alias: binding.Decl) Context.Error![]const Report.Edit {
    const tree = &c.project.at(c.file).file.tree;
    if (tree.nodeTag(node) != .field_access) return &.{};
    const target = (try aliasTarget(c, alias)) orelse return &.{};
    const model = &c.project.at(alias.file).model;
    const alias_record = model.declarations[@backingInt(alias.index)];
    const target_record = c.project.at(target.file).model.declarations[@backingInt(target.index)];
    if (target.file == alias.file and target_record.scope == alias_record.scope) {
        if (!std.zig.isValidId(target_record.name)) return &.{};
        const name = tree.nodeData(node).node_and_token[1];
        const span = tree.tokenToSpan(name);
        return c.allocator.dupe(Report.Edit, &.{.{ .start = span.start, .end = span.end, .text = target_record.name }});
    }
    const path = (try Spelling.throughImports(c, PackageRules.Identity.of(c.project, target.file), target)) orelse return &.{};
    return c.allocator.dupe(Report.Edit, &.{.{ .start = tree.tokenStart(tree.firstToken(node)), .end = tree.tokenToSpan(tree.lastToken(node)).end, .text = path }});
}

/// The current declaration a deprecated alias stands for, as the checked file may name it: its
/// value's declaration, through every deprecated alias on the way (`std.DynamicBitSetUnmanaged` ->
/// `bit_set.Dynamic`); else, where the chain ends in no declaration (`pub const path =
/// @import("fs/path.zig");`) or in one private to its file, the one its doc comment names (`use
/// \`std.Io.Dir.path\``), where that is current and is the same container or function.
fn aliasTarget(c: *Context, alias: binding.Decl) Context.Error!?binding.Decl {
    var at = alias;
    for (0..8) |_| {
        const next = (try aliasValue(c, at)) orelse break;
        if (!deprecated(c, next)) {
            if (named(c, next)) return next;
            break;
        }
        at = next;
    }
    const said = (try docNamed(c, alias)) orelse return null;
    if (deprecated(c, said) or !named(c, said)) return null;
    // Two values of one type are not one value.
    const value = try c.declaration(alias);
    if ((value != .container and value != .function) or !Typed.same(value, try c.declaration(said))) return null;
    return said;
}

/// Whether the checked file may name `decl`: its own, a public one, or a container's field.
fn named(c: *const Context, decl: binding.Decl) bool {
    const record = c.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    return decl.file == c.file or record.public or record.kind == .field;
}

/// The declaration a `const` declaration's value names: a name, a member read of one, or an enum
/// literal, by the type the declaration is written with (`pub const ReleaseSafe: @This() = .safe;`).
/// Null for a name under a type of the alias's own (`pub const max: u8 = limit;`), which the
/// declaration it names is not known to have.
fn aliasValue(c: *Context, decl: binding.Decl) Context.Error!?binding.Decl {
    const tree = &c.project.at(decl.file).file.tree;
    const record = c.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    const variable = tree.fullVarDecl(record.node) orelse return null;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
    const init = variable.ast.init_node.unwrap() orelse return null;
    switch (tree.nodeTag(init)) {
        .identifier, .field_access => if (variable.ast.type_node.unwrap()) |written| {
            if (!try c.typeIsType(decl.file, written)) return null;
        },
        .enum_literal => {
            const written = variable.ast.type_node.unwrap() orelse return null;
            const holder: Typed.Container = if (syntax.isBuiltin(tree, written, "@This")) .{ .file = decl.file, .scope = record.scope } else switch (try c.definition(decl.file, written)) {
                .decl => |holding| switch (try c.declaration(holding)) {
                    .container => |container| container,
                    else => return null,
                },
                .none, .unknown => return null,
            };
            return c.member(holder, try binding.memberName(c.allocator, tree.tokenSlice(tree.nodeMainToken(init))));
        },
        else => return null,
    }
    return switch (try c.definition(decl.file, init)) {
        .decl => |found| found,
        .none, .unknown => null,
    };
}

/// The declaration a deprecation's doc comment names first in backticks (`use \`x.y\``), read
/// from the deprecated declaration's container: its first name a member of that container or
/// of the file's, each next one a member of the container the one before is.
fn docNamed(c: *Context, decl: binding.Decl) Context.Error!?binding.Decl {
    const tree = &c.project.at(decl.file).file.tree;
    const record = c.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    var token = tree.firstToken(record.node);
    var first: ?Ast.TokenIndex = null;
    while (token > 0) {
        token -= 1;
        if (tree.tokenTag(token) == .keyword_pub) continue;
        if (tree.tokenTag(token) != .doc_comment) break;
        first = token;
    }
    var line = first orelse return null;
    const path = while (tree.tokenTag(line) == .doc_comment) : (line += 1) {
        const text = tree.tokenSlice(line);
        const open = std.mem.findScalar(u8, text, '`') orelse continue;
        const close = std.mem.findScalarPos(u8, text, open + 1, '`') orelse continue;
        break text[open + 1 .. close];
    } else return null;
    var names = std.mem.splitScalar(u8, path, '.');
    const head = names.first();
    if (!std.zig.isValidId(head)) return null;
    var found = c.member(.{ .file = decl.file, .scope = record.scope }, head) orelse c.member(c.rootOf(decl.file), head) orelse return null;
    while (names.next()) |name| {
        if (!std.zig.isValidId(name)) return null;
        const holder = switch (try c.declaration(found)) {
            .container => |container| container,
            else => return null,
        };
        found = c.member(holder, name) orelse return null;
    }
    return found;
}
