//! Declarations a rule governs, named by a path from a module as programs import it (`std`'s
//! `posix.fdatasync`), from a project input, or as an external symbol, and the sites that reach
//! them. A reference is governed when it resolves to one: an identifier or member access
//! through aliases, a member of every alternative of a per-build choice, `@field` with a written
//! name. Any reference to a declaration spells its name, and an alias spells it where it is
//! made, so only sites spelling a governed name are resolved; one that does not resolve is
//! the caller's to judge, never passed. P006 reads a project's policy through it, and P005 and a
//! package's `.replaces` the declarations they name.
const std = @import("std");
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig").Rule;
const samePath = @import("Rule.zig").samePath;
const Ast = std.zig.Ast;

/// A declaration as a rule names it. Null `source` names an external function by its symbol:
/// every `extern fn` of that symbol, std's or the program's own, is the one the linker binds.
pub const Target = struct {
    source: ?[]const u8 = null,
    declaration: []const u8,
    /// Test code (tests and test blocks) is not governed.
    production: bool = false,
};

/// One target as this run reads it.
pub const Governed = struct {
    target: Target,
    /// The target's index in what the caller gave.
    index: usize,
    /// The last name of its path, or its symbol: what every reference to it spells.
    name: []const u8,
    decls: []const binding.Decl,
    symbol: ?[]const u8,
};

/// A reference that reaches a governed declaration.
pub const Site = struct {
    token: Ast.TokenIndex,
    node: Ast.Node.Index,
    /// The target's index in what the caller gave.
    index: usize,
    decl: binding.Decl,
    /// Reached through an alias the program declares: the alias is a site where it is made.
    through_alias: bool,
    /// The alias is a container's declaration, evaluated as the program compiles: it is no
    /// site where the program runs, so a rule on what runs reads this use as the site.
    alias_declared: bool = false,
};

/// Each target's declarations in this project. A source nothing names, or a path that does not
/// resolve, stops the run (`RuleContext.refuse`): a policy that cannot be read is not a policy
/// that passed. A module no file imports is one nothing here can reach.
pub fn resolve(self: *Context, rule: Rule, targets: []const Target, indexes: []const usize) Context.Error![]const Governed {
    var kept: std.ArrayList(Governed) = .empty;
    for (targets, indexes) |target, index| {
        const g = try kept.addOne(self.allocator);
        const last = if (std.mem.findScalarLast(u8, target.declaration, '.')) |dot| target.declaration[dot + 1 ..] else target.declaration;
        g.* = .{ .target = target, .index = index, .name = last, .decls = &.{}, .symbol = null };
        const source = target.source orelse {
            g.symbol = target.declaration;
            continue;
        };
        // As `@import` reads its operand: a path ending in `.zig` is a file, anything else a module.
        const module = !std.mem.endsWith(u8, source, ".zig");
        var roots: std.ArrayList(Project.FileId) = .empty;
        if (module) try roots.appendSlice(self.allocator, try moduleRoots(self, source));
        if (!module) for (self.project.sources) |*each| if (samePath(each.input.name, source)) {
            try roots.append(self.allocator, each.id);
        };
        if (roots.items.len == 0) {
            if (!module) try self.refuse(try self.allocator.print("{s}: a declaration the configuration names in `{s}`, which is no input of the run", .{ @tagName(rule), source }));
            continue;
        }
        g.decls = switch (try walk(self, roots.items, target.declaration, module)) {
            .decls => |decls| decls,
            .none, .unknown => {
                try self.refuse(try self.allocator.print("{s}: `{s}.{s}`, which the configuration names, does not resolve", .{ @tagName(rule), source, target.declaration }));
                continue;
            },
        };
        for (g.decls) |decl| if (externSymbol(self.project, decl)) |symbol| {
            g.symbol = symbol;
        };
    }
    return kept.items;
}

/// What `declarations` finds: the declarations, none (no root imports the module, or the path
/// names nothing), or unknown (the fact budget ran out on the walk, which may have missed one).
pub const Declared = union(enum) {
    decls: []const binding.Decl,
    none,
    unknown: binding.Unknown,
};

/// The declarations `path` names from module `source`, without reporting. For facts that
/// recognize a declaration and leave its absence to the rules that read them. The answer is the
/// project's, read once per run for each source and path: a fact asks it at every place it
/// reads, every round.
pub fn declarations(self: *Context, source: []const u8, path: []const u8) Context.Error!Declared {
    // What it keeps in its memo stays for the run.
    const rule_memory = self.keep();
    defer self.allocator = rule_memory;
    const memo = try self.memo(Lookups);
    memo.asked += 1;
    if (memo.found.getPtr(source)) |paths| if (paths.get(path)) |known| return known;
    const answer = try lookup(self, source, path);
    const paths = try memo.found.getOrPut(self.allocator, source);
    if (!paths.found_existing) {
        paths.key_ptr.* = try self.allocator.dupe(u8, source);
        paths.value_ptr.* = .empty;
    }
    try paths.value_ptr.put(self.allocator, try self.allocator.dupe(u8, path), answer);
    return answer;
}

/// Each `declarations` answer by its source, then its path, and how many times one was asked.
pub const Lookups = struct {
    found: std.StringHashMapUnmanaged(std.StringHashMapUnmanaged(Declared)) = .empty,
    asked: usize = 0,
};

fn lookup(self: *Context, source: []const u8, path: []const u8) Context.Error!Declared {
    const roots = try moduleRoots(self, source);
    if (roots.len == 0) return .none;
    return walk(self, roots, path, true);
}

/// The files the program's imports of module `source` reach. A governed declaration is a
/// library's, and a library's modules are the program's: a build script's import of the same
/// name is that dependency's build script, as the build runner names it. A module the run was not given
/// (`Project.Input.unseen`) declares nothing here: what is read of it stays unknown where it is read.
fn moduleRoots(self: *Context, source: []const u8) Context.Error![]const Project.FileId {
    var roots: std.ArrayList(Project.FileId) = .empty;
    for (self.project.imports) |mapping| {
        if (!std.mem.eql(u8, mapping.spelling, source) or !mapping.in.inProgram() or self.project.at(mapping.target).input.unseen) continue;
        if (std.mem.findScalar(Project.FileId, roots.items, mapping.target) == null) try roots.append(self.allocator, mapping.target);
    }
    return roots.items;
}

/// A reference spelling a governed name that does not resolve, and why.
pub const Unread = struct { node: Ast.Node.Index, why: binding.Unknown };

/// Every reference in the checked file that reaches a governed declaration, into `out`; a
/// reference spelling a governed name that does not resolve (a member access, a decl literal, a
/// literal's field, a builtin's field name) into `unread`, with why, for the caller to judge:
/// under a ban no pass (`Context.unknownAt`), under hygiene undecided (`Context.undecidedAt`).
pub fn sitesLeaving(self: *Context, governed: []const Governed, out: *std.ArrayList(Site), unread: *std.ArrayList(Unread)) Context.Error!void {
    if (governed.len == 0) return;
    // What each target is also called, by an alias whose own site this run does not report.
    const renamed = try self.allocator.alloc(*const Names, governed.len);
    for (governed, renamed) |g, *names| names.* = try aliasNames(self, .unreported, g.decls, g.symbol);
    const tree = &self.project.at(self.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const site: Ast.TokenIndex, const spelled: []const u8 = switch (tag) {
            .identifier => blk: {
                // An enum's or a union's tag written with no type names itself.
                if (self.project.at(self.file).model.tagName(tree, node)) continue;
                break :blk .{ tree.nodeMainToken(node), try Model.identifier(self.allocator, tree.tokenSlice(tree.nodeMainToken(node))) };
            },
            .field_access => blk: {
                const member = tree.nodeData(node).node_and_token[1];
                break :blk .{ member, try Model.identifier(self.allocator, tree.tokenSlice(member)) };
            },
            .builtin_call_two, .builtin_call_two_comma => blk: {
                // Every builtin that names a field by a string (`fieldBuiltin`) is a member
                // reference to it.
                const by = fieldBuiltin(tree, node) orelse continue;
                const named = try self.fieldName(self.file, by.name);
                switch (named) {
                    // `@field(h, "f")`, `@offsetOf(T, "f")`: the member its holder has, as a
                    // member access reaches it (`reach`).
                    .name => |name| if (by.holder != null) break :blk .{ tree.nodeMainToken(node), name },
                    .each_of, .names, .computed => {},
                }
                // A name it ranges over or computes, or a holder only its result names
                // (`@fieldParentPtr`): each governed name it may be.
                try fieldSites(self, governed, renamed, node, by, named, out, unread);
                continue;
            },
            // A decl literal (`.fromMilliseconds(ms)`, `.zero`): a member of the type its place
            // gives it.
            .enum_literal => .{ tree.nodeMainToken(node), try Model.identifier(self.allocator, tree.tokenSlice(tree.nodeMainToken(node))) },
            else => {
                // A literal's field (`.{ .nanoseconds = x }`): the member of the type it makes.
                var buffer: [2]Ast.Node.Index = undefined;
                if (tree.fullStructInit(&buffer, node)) |literal| for (literal.ast.fields) |value| {
                    const label = Model.initName(tree, value) orelse continue;
                    try literalSite(self, governed, renamed, node, value, label, out, unread);
                };
                continue;
            },
        };
        var applies = false;
        const testing = self.inTest(site);
        for (governed, renamed) |g, names| if (spells(g, names, spelled) and !(testing and g.target.production)) {
            applies = true;
        };
        if (!applies) continue;
        const reached = try reach(self, node, tag, spelled, governed);
        const decls = switch (reached) {
            .unknown => |why| {
                // A method called on a value whose type a generic's binding gives
                // (`s.context.eql(a, b)` in `Interner(T, Context)`) is that type's. Where every
                // governed declaration of that name is a free function, no type has it as a
                // method of its own: the binding reaches one only through an alias its type
                // declares, which is that alias's site.
                if (why == .generic and tag == .field_access and methodCall(self, node) and free(self, governed, spelled)) continue;
                // An enum or decl literal whose place glint does not read (`@prefetch`'s
                // `.{ .rw = .write }`) spells nothing under a ban (docs/design.md).
                if (tag == .enum_literal) continue;
                try unread.append(self.allocator, .{ .node = node, .why = why });
                continue;
            },
            .decls => |decls| decls,
        };
        // `reach` gives a definition first and its origin second.
        try append(self, governed, renamed, site, node, spelled, decls, out);
    }
}

/// A reference that does not resolve, for the caller to judge.
fn leave(self: *Context, unread: *std.ArrayList(Unread), node: Ast.Node.Index, why: binding.Unknown) Context.Error!void {
    return unread.append(self.allocator, .{ .node = node, .why = why });
}

/// A literal field's name spelling a governed member: a site where the literal's type has it.
fn literalSite(self: *Context, governed: []const Governed, renamed: []const *const Names, literal: Ast.Node.Index, value: Ast.Node.Index, label: Ast.TokenIndex, out: *std.ArrayList(Site), unread: *std.ArrayList(Unread)) Context.Error!void {
    const tree = &self.project.at(self.file).file.tree;
    const spelled = try Model.identifier(self.allocator, tree.tokenSlice(label));
    if (!spelledAny(self, governed, renamed, spelled, label)) return;
    switch (try self.literalDeclarations(self.file, literal, spelled)) {
        .unknown => |why| try leave(self, unread, value, why),
        // One per part of a place a build picks, each with its origin: one site at most.
        .decls => |found| {
            var pairs: std.ArrayList(binding.Decl) = .empty;
            for (found) |decl| switch (try paired(self, decl)) {
                .pair => |pair| try pairs.appendSlice(self.allocator, &pair),
                .unknown => |why| return leave(self, unread, value, why),
            };
            try append(self, governed, renamed, label, value, spelled, pairs.items, out);
        },
    }
}

/// A builtin that names a field by a string: `@field(holder, name)`, `@offsetOf(T, name)`,
/// `@bitOffsetOf(T, name)`, and `@fieldParentPtr(name, field)`, whose holder is the type its
/// result points at (null `holder`). `@hasField` and `@FieldType` name one too, but read no
/// value and make none: they answer of the type alone.
pub const FieldBuiltin = struct { name: Ast.Node.Index, holder: ?Ast.Node.Index };
pub fn fieldBuiltin(tree: *const Ast, node: Ast.Node.Index) ?FieldBuiltin {
    const builtin = syntax.builtinName(tree, node) orelse return null;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 2) return null;
    for ([_][]const u8{ "@field", "@offsetOf", "@bitOffsetOf" }) |each| if (std.mem.eql(u8, builtin, each)) return .{ .name = args[1], .holder = args[0] };
    if (std.mem.eql(u8, builtin, "@fieldParentPtr")) return .{ .name = args[0], .holder = null };
    return null;
}

/// What a field builtin's holder is: its holder's value, or for `@fieldParentPtr` what the
/// pointer its place gives it points at (`Typed.castType`).
pub fn fieldHolder(self: *Context, node: Ast.Node.Index, by: FieldBuiltin) Context.Error!Typed.Value {
    if (by.holder) |holder| return self.resolveIn(self.file, holder);
    const made = try self.castType(self.file, node);
    return if (made == .pointer) made.pointer.child.* else made;
}

/// A field builtin by a name it ranges over or computes, or by any name where only its result
/// names its holder: each governed member its holder has that the name may be is a site; a
/// holder that does not resolve is the caller's to judge where a governed name may be named.
fn fieldSites(self: *Context, governed: []const Governed, renamed: []const *const Names, node: Ast.Node.Index, by: FieldBuiltin, named: Typed.FieldName, out: *std.ArrayList(Site), unread: *std.ArrayList(Unread)) Context.Error!void {
    // A computed name spells nothing. Reflection over a governed type's own fields is the
    // governed ban's own site (`GovernedState`), one finding whatever the name; but a holder
    // that declares a governed declaration (`@field(std.Io, name)`, `std.Io` declaring `Mutex`)
    // may hand it out under any name it computes: a site the run cannot decide.
    if (named == .computed) return computedSite(self, governed, renamed, node, by, unread);
    // A name of the fields or tags of the very type the holder is, or holds, is a field's or a
    // tag's: Zig forbids a declaration of one name with them in a container, so it reaches no
    // declaration, but it does reach a governed field among them.
    const own = if (by.holder) |holder| try self.fieldNameOwn(self.file, holder, by.name) else false;
    if (own) for (governed) |g| {
        if (isField(self, g)) break;
    } else return;
    const tree = &self.project.at(self.file).file.tree;
    const site = tree.nodeMainToken(node);
    const value = try fieldHolder(self, node, by);
    for (governed, renamed) |g, names| {
        if (own and !isField(self, g)) continue;
        // An alias names a declaration, never a field.
        const aliases: []const []const u8 = if (own) &.{} else names.keys();
        for ([_][]const []const u8{ &.{g.name}, aliases }) |list| for (list) |name| {
            if (!self.mayName(named, name) or (self.inTest(site) and g.target.production)) continue;
            if (value == .unknown) return leave(self, unread, node, value.unknown);
            var options: std.ArrayList(Typed.Container) = .empty;
            try containers(self, value, &options);
            for (options.items) |container| {
                const decl = self.member(container, name) orelse continue;
                switch (try paired(self, decl)) {
                    .pair => |pair| try append(self, governed, renamed, site, node, name, &pair, out),
                    .unknown => |why| return leave(self, unread, node, why),
                }
            }
        };
    }
}

/// A field builtin whose name is computed: unread (`comptime_dependent`) where its holder
/// declares a governed declaration that is no field, or an alias of one, under that name; none
/// where it declares none, as the builtin reaches only its holder's own members.
fn computedSite(self: *Context, governed: []const Governed, renamed: []const *const Names, node: Ast.Node.Index, by: FieldBuiltin, unread: *std.ArrayList(Unread)) Context.Error!void {
    if (by.holder == null) return;
    const tree = &self.project.at(self.file).file.tree;
    const site = tree.nodeMainToken(node);
    var any = false;
    for (governed) |g| any = any or (!isField(self, g) and !(self.inTest(site) and g.target.production));
    if (!any) return;
    const value = try fieldHolder(self, node, by);
    if (value == .unknown) return leave(self, unread, node, value.unknown);
    var options: std.ArrayList(Typed.Container) = .empty;
    try containers(self, value, &options);
    for (governed, renamed) |g, names| {
        if (isField(self, g) or (self.inTest(site) and g.target.production)) continue;
        for (options.items) |container| for ([_][]const []const u8{ &.{g.name}, names.keys() }) |list| for (list) |name| {
            if (self.member(container, name) != null) return leave(self, unread, node, .comptime_dependent);
        };
    }
}

/// Whether a governed target is a field of its container.
fn isField(self: *Context, g: Governed) bool {
    for (g.decls) |decl| if (self.project.at(decl.file).model.declarations[@backingInt(decl.index)].kind == .field) return true;
    return false;
}

/// Whether the call at `node` is to one of std's declarations named below (`readers`,
/// `makers`) and names a governed type or value among its arguments as written (a value of one
/// of `types`, or a pointer to one, through optionals and error unions; a tuple or struct
/// written in place there, `.{ secret }`, by its elements). A row that takes the type it reads
/// first (`mem.eql(u8, a, b)`, `mem.zeroes(T)`) is decided by that type alone: its other
/// arguments are values or bytes of it. A print row reads a literal format's placeholders: an
/// argument of the tuple after it printed only by `{f}` (its type's own `format`) or `{*}` (its
/// address) is read by none of std's code. Any other std call is none: an allocator's `free`, a
/// list's `append`, `ArrayList(T)`. Nothing in the callee's body is read. The callee is given;
/// unknown where such a call is handed an argument whose type is unknown, or a governed one
/// while its callee is not known.
pub const Reflected = union(enum) { no, yes: binding.Decl, unknown: binding.Unknown };
pub fn namedStd(self: *Context, node: Ast.Node.Index, types: []const Typed.Container) Context.Error!Reflected {
    if (types.len == 0) return .no;
    const tree = &self.project.at(self.file).file.tree;
    var call_buffer: [1]Ast.Node.Index = undefined;
    const full = tree.fullCall(&call_buffer, node) orelse return .no;
    // What every argument names, what the first does, and what a print reads past `{f}`.
    var all: Seen = .{};
    var first: Seen = .{};
    var printed: Seen = .{};
    const format = try Format.of(self, tree, full.ast.params);
    const callers = if (format == null) try Callers.of(self, tree, full.ast.params) else null;
    for (full.ast.params, 0..) |arg, at| {
        var buffer: [2]Ast.Node.Index = undefined;
        const written = syntax.ungrouped(tree, arg);
        const one = [_]Ast.Node.Index{arg};
        const parts: []const Ast.Node.Index = if (tree.fullStructInit(&buffer, written)) |literal|
            (if (literal.ast.type_expr == .none) literal.ast.fields else &one)
        else if (tree.fullArrayInit(&buffer, written)) |literal|
            (if (literal.ast.type_expr == .none) literal.ast.elements else &one)
        else
            &one;
        const tuple = parts.ptr != &one and tree.fullStructInit(&buffer, written) == null;
        for (parts, 0..) |part, element| {
            const value = try self.resolveIn(self.file, part);
            const seen: Seen = .{ .governed = madeType(value, types) != null, .unknown = unknownIn(value) };
            all.join(seen);
            if (at == 0) first.join(seen);
            if (callers) |c| if (tuple and at == c.args) {
                // Each call's format, with the value it passes where the element is one of the
                // function's parameters.
                for (c.sites) |site| {
                    const each: Seen = if (try c.passed(self, tree, site, part)) |passed| blk: {
                        const given = try self.resolveIn(self.file, passed);
                        break :blk .{ .governed = madeType(given, types) != null, .unknown = unknownIn(given) };
                    } else seen;
                    if (!site.format.ownFormat(element)) printed.join(each);
                }
                continue;
            };
            const own = if (format) |f| tuple and at == f.args and f.ownFormat(element) else false;
            if (!own) printed.join(seen);
        }
    }
    if (!all.governed and all.unknown == null) return .no;
    const call = (try self.callAt(self.file, node)) orelse return .no;
    const callee = switch (call.callee) {
        .function => |function| function,
        .choice => |each| if (each.len != 0) each[0] else return .no,
        // A callee not known may be one of std's readers: a governed argument handed to it is
        // counted, never passed; an argument whose type is unknown is counted for its own.
        .any => |why| return .{ .unknown = if (all.governed) why else all.unknown.? }, // unreachable: not governed, so an argument is unknown (above)
    };
    for ([_][]const Named{ &readers, &makers }) |table| for (table) |entry| switch (try mayCallStd(self, node, entry[0])) {
        .yes => {
            const seen = switch (entry[1]) {
                .type => first,
                .values => all,
                .print => printed,
            };
            if (seen.governed) return .{ .yes = callee };
            return if (seen.unknown) |why| .{ .unknown = why } else .no;
        },
        .no => {},
        .unknown => |why| return .{ .unknown = why },
    };
    return .no;
}

/// A std declaration by its path under `std`, what of its arguments it reads (`.type`: the type
/// named first, the others its values or bytes; `.values`: every argument), and why A001 names
/// it.
const Named = struct { []const u8, enum { values, type, print }, []const u8 };

/// A print's literal format string: the placeholders it writes, each with the argument it
/// prints (null where named, `{[name]}`) and its specifier.
const Format = struct {
    /// Which parameter is the tuple of arguments: the one after the format.
    args: usize,
    placeholders: []const Placeholder,
    const Placeholder = struct { argument: ?usize, specifier: []const u8 };

    /// The last parameter written as a string literal, read as a format (`testing.expectFmt`
    /// takes the text it expects before it); null where none is.
    fn of(self: *Context, tree: *const Ast, params: []const Ast.Node.Index) Context.Error!?Format {
        var at = params.len;
        while (at > 0) {
            at -= 1;
            if (tree.nodeTag(syntax.ungrouped(tree, params[at])) == .string_literal) break;
        } else return null;
        const text = std.zig.string_literal.parseAlloc(self.allocator, tree.tokenSlice(tree.nodeMainToken(syntax.ungrouped(tree, params[at])))) catch return null;
        var placeholders: std.ArrayList(Placeholder) = .empty;
        var next: usize = 0;
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            if (text[i] != '{') continue;
            if (i + 1 < text.len and text[i + 1] == '{') {
                i += 1;
                continue;
            }
            const close = std.mem.findScalarPos(u8, text, i, '}') orelse return null;
            const head = text[i + 1 .. std.mem.findScalarPos(u8, text[0..close], i, ':') orelse close];
            i = close;
            var digits: usize = 0;
            while (digits < head.len and std.ascii.isDigit(head[digits])) digits += 1;
            if (head.len != 0 and head[0] == '[') {
                try placeholders.append(self.allocator, .{ .argument = null, .specifier = "" });
            } else if (digits != 0) {
                const argument = std.fmt.parseInt(usize, head[0..digits], 10) catch return null;
                try placeholders.append(self.allocator, .{ .argument = argument, .specifier = head[digits..] });
            } else {
                try placeholders.append(self.allocator, .{ .argument = next, .specifier = head });
                next += 1;
            }
        }
        return .{ .args = at + 1, .placeholders = placeholders.items };
    }

    /// Whether the tuple's argument `element` is printed, and only by `{f}` or `{*}`. A named
    /// placeholder leaves no argument known.
    fn ownFormat(format: Format, element: usize) bool {
        var printed = false;
        for (format.placeholders) |placeholder| {
            const argument = placeholder.argument orelse return false;
            if (argument != element) continue;
            if (!std.mem.eql(u8, placeholder.specifier, "f") and !std.mem.eql(u8, placeholder.specifier, "*")) return false;
            printed = true;
        }
        return printed;
    }
};

/// A print whose format is a `comptime` parameter of a private function no other code refers to
/// but its calls, each in the function's file, each passing a string literal there: each call's
/// format, with the arguments it passes, so a tuple element that is one of the function's
/// parameters is read as the value that call passes (`counted("{f}", v)` and
/// `counted("{d}", raw)`, each instance its own pair). Null where the format is no such parameter
/// or a call passes no literal: no format is read.
const Callers = struct {
    /// Which parameter of the print is the tuple of arguments: the one after the format.
    args: usize,
    /// The function's parameters' name tokens, in order.
    params: []const Ast.TokenIndex,
    sites: []const Caller,
    const Caller = struct { format: Format, args: []const Ast.Node.Index };

    fn of(self: *Context, tree: *const Ast, params: []const Ast.Node.Index) Context.Error!?Callers {
        const model = &self.project.at(self.file).model;
        // The first name of a `comptime` parameter: a print's buffer or allocator comes before it.
        const at, const record = for (params, 0..) |param, i| {
            const written = syntax.ungrouped(tree, param);
            if (tree.nodeTag(written) != .identifier) continue;
            const decl = switch (try self.definition(self.file, written)) {
                .decl => |decl| decl,
                else => continue,
            };
            if (decl.file != self.file) continue;
            const record = model.declarations[@backingInt(decl.index)];
            if (record.kind != .parameter or record.token == 0 or tree.tokenTag(record.token - 1) != .keyword_comptime) continue;
            break .{ i, record };
        } else return null;
        var proto_buffer: [1]Ast.Node.Index = undefined;
        const proto = tree.fullFnProto(&proto_buffer, model.scopes[@backingInt(record.scope)].node) orelse return null;
        if (proto.visib_token != null or proto.extern_export_inline_token != null) return null;
        const name = proto.name_token orelse return null;
        var names: std.ArrayList(Ast.TokenIndex) = .empty;
        var format_param: ?usize = null;
        var it = proto.iterate(tree);
        while (it.next()) |param| {
            const token = param.name_token orelse return null;
            if (token == record.token) format_param = names.items.len;
            try names.append(self.allocator, token);
        }
        const index = format_param orelse return null;
        // The function, referred to by its calls alone.
        const function = for (model.declarations, 0..) |d, i| {
            if (d.kind == .function and d.token == name) break i;
        } else return null;
        var sites: std.ArrayList(Caller) = .empty;
        for (try self.callsIn(self.file)) |call| {
            const callee = switch (call.callee) {
                .function => |f| f,
                else => continue,
            };
            if (callee.file != self.file or @backingInt(callee.index) != function) continue;
            const args = switch (call.args) {
                .known => |args| args,
                .unknown => return null,
            };
            if (args.len != names.items.len) return null;
            const written = syntax.ungrouped(tree, args[index]);
            if (tree.nodeTag(written) != .string_literal) return null;
            const format = (try Format.of(self, tree, &.{written})) orelse return null;
            try sites.append(self.allocator, .{ .format = format, .args = args });
        }
        if (sites.items.len == 0 or sites.items.len != model.declarations[function].references) return null;
        return .{ .args = at + 1, .params = names.items, .sites = sites.items };
    }

    /// The argument `site` passes for the function's parameter `element` names, where it names
    /// one; null where it is no parameter of the function.
    fn passed(callers: Callers, self: *Context, tree: *const Ast, site: Caller, element: Ast.Node.Index) Context.Error!?Ast.Node.Index {
        const written = syntax.ungrouped(tree, element);
        if (tree.nodeTag(written) != .identifier) return null;
        const decl = switch (try self.definition(self.file, written)) {
            .decl => |decl| decl,
            else => return null,
        };
        if (decl.file != self.file) return null;
        const token = self.project.at(self.file).model.declarations[@backingInt(decl.index)].token;
        for (callers.params, 0..) |param, i| if (param == token) return site.args[i];
        return null;
    }
};

/// Whether arguments name a governed value or type, or one whose type is unknown.
const Seen = struct {
    governed: bool = false,
    unknown: ?binding.Unknown = null,
    fn join(seen: *Seen, other: Seen) void {
        seen.governed = seen.governed or other.governed;
        if (other.unknown) |why| seen.unknown = why;
    }
};

/// std's declarations that read a value's fields or bytes: a governed value given to one is a
/// finding. Each function of std's that takes a format and its arguments is a row, but for those of
/// `std.zig`, the compiler's own parts. A deprecated one is a row beside the one it forwards to, so
/// Z011's fix of the call leaves the finding where it was. The tests at the end of this file hold
/// the rows to the std glint is built with.
const readers = [_]Named{
    .{ "mem.print", .print, "formats each argument by its type's fields" },
    .{ "mem.printSentinel", .print, "formats each argument by its type's fields" },
    .{ "mem.Allocator.print", .print, "formats each argument by its type's fields" },
    .{ "mem.Allocator.printSentinel", .print, "formats each argument by its type's fields" },
    .{ "ArrayList.print", .print, "formats each argument by its type's fields" },
    .{ "ArrayList.printAssumeCapacity", .print, "formats each argument by its type's fields" },
    .{ "ArrayList.printBounded", .print, "formats each argument by its type's fields" },
    .{ "array_list.AlignedManaged.print", .print, "formats each argument by its type's fields" },
    .{ "fmt.allocPrint", .print, "formats each argument by its type's fields" },
    .{ "fmt.allocPrintSentinel", .print, "formats each argument by its type's fields" },
    .{ "fmt.bufPrint", .print, "formats each argument by its type's fields" },
    .{ "fmt.bufPrintSentinel", .print, "formats each argument by its type's fields" },
    .{ "fmt.count", .print, "formats each argument by its type's fields" },
    .{ "fmt.comptimePrint", .print, "formats each argument by its type's fields" },
    .{ "Build.fmt", .print, "formats each argument by its type's fields" },
    .{ "Target.DynamicLinker.initFmt", .print, "formats each argument by its type's fields" },
    .{ "Target.DynamicLinker.setFmt", .print, "formats each argument by its type's fields" },
    .{ "debug.print", .print, "formats each argument by its type's fields" },
    .{ "debug.panic", .print, "formats each argument by its type's fields" },
    .{ "debug.panicExtra", .print, "formats each argument by its type's fields" },
    .{ "process.fatal", .print, "formats each argument by its type's fields" },
    .{ "Progress.Node.startFmt", .print, "formats each argument by its type's fields" },
    .{ "testing.failPrint", .print, "formats each argument by its type's fields" },
    .{ "testing.expectFmt", .print, "formats each argument by its type's fields" },
    .{ "Io.Writer.print", .print, "formats each argument by its type's fields" },
    .{ "Io.Writer.printValue", .values, "formats the value by its type's fields" },
    .{ "Io.Writer.printArray", .values, "formats each element by its type's fields" },
    // std.log's functions are its default scope's: every scope's are one declaration each.
    .{ "log.err", .print, "formats each argument by its type's fields" },
    .{ "log.warn", .print, "formats each argument by its type's fields" },
    .{ "log.info", .print, "formats each argument by its type's fields" },
    .{ "log.debug", .print, "formats each argument by its type's fields" },
    .{ "log.scoped.err", .print, "formats each argument by its type's fields" },
    .{ "log.scoped.warn", .print, "formats each argument by its type's fields" },
    .{ "log.scoped.info", .print, "formats each argument by its type's fields" },
    .{ "log.scoped.debug", .print, "formats each argument by its type's fields" },
    .{ "log.defaultLog", .print, "formats each argument by its type's fields" },
    .{ "log.defaultLogFileTerminal", .print, "formats each argument by its type's fields" },
    .{ "json.fmt", .values, "writes the value field by field" },
    .{ "json.Stringify.value", .values, "writes the value field by field" },
    .{ "json.Stringify.valueAlloc", .values, "writes the value field by field" },
    .{ "json.Stringify.write", .values, "writes the value field by field" },
    .{ "json.Stringify.print", .print, "formats each argument by its type's fields" },
    .{ "zon.stringify.serialize", .values, "writes the value field by field" },
    .{ "zon.stringify.serializeMaxDepth", .values, "writes the value field by field" },
    .{ "zon.stringify.serializeArbitraryDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.value", .values, "writes the value field by field" },
    .{ "zon.Serializer.valueMaxDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.valueArbitraryDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.tuple", .values, "writes the value field by field" },
    .{ "zon.Serializer.tupleMaxDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.tupleArbitraryDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.Struct.field", .values, "writes the value field by field" },
    .{ "zon.Serializer.Struct.fieldMaxDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.Struct.fieldArbitraryDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.Tuple.field", .values, "writes the value field by field" },
    .{ "zon.Serializer.Tuple.fieldMaxDepth", .values, "writes the value field by field" },
    .{ "zon.Serializer.Tuple.fieldArbitraryDepth", .values, "writes the value field by field" },
    .{ "hash.autoHash", .values, "hashes the value's fields" },
    .{ "hash.autoHashStrat", .values, "hashes the value's fields" },
    .{ "testing.expectEqual", .values, "compares the values field by field" },
    .{ "testing.expectEqualDeep", .values, "compares the values field by field" },
    .{ "testing.expectEqualSlices", .type, "compares two slices of the type named first, element by element" },
    .{ "mem.eql", .type, "compares two slices of the type named first, element by element" },
    .{ "mem.asBytes", .values, "the value's own bytes" },
    .{ "mem.sliceAsBytes", .values, "the values' own bytes" },
    .{ "mem.toBytes", .values, "the value's own bytes" },
    .{ "meta.eql", .values, "compares the values field by field" },
};

/// std's declarations that forge or reflect a value from the type they are named:
/// a governed type, or a value of it, among their arguments is a finding.
const makers = [_]Named{
    .{ "mem.zeroes", .type, "a value of zeroed bytes, made by none of the type's code" },
    .{ "mem.zeroInit", .type, "a value built field by field from a literal" },
    .{ "mem.bytesToValue", .type, "a value copied out of bytes" },
    .{ "mem.bytesAsValue", .type, "bytes read in place as a value" },
    .{ "mem.bytesAsSlice", .type, "bytes read in place as values" },
    .{ "meta.fieldTypes", .type, "the fields' types by reflection" },
    .{ "meta.fieldInfo", .type, "one field's information by reflection" },
    .{ "meta.FieldEnum", .type, "an enum of the field names" },
    .{ "meta.fieldNames", .type, "the field names" },
    .{ "meta.tags", .type, "the tags by reflection" },
    .{ "meta.Tag", .type, "the tag type by reflection" },
};

/// The one of `types` a value is, or points at, through optionals and error unions; of a
/// choice, the first a part of it is (the build that takes that part makes it).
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
        .alternatives => return null, // unreachable: a choice is read above
        else => return null,
    };
    for (types) |t| if (t.file == found.file and t.scope == found.scope) return t;
    return null;
}

/// Why a value is unknown, read through pointers, optionals and error unions as `madeType` reads
/// it, in any build's part of a choice: null where every part is known.
pub fn unknownIn(value: Typed.Value) ?binding.Unknown {
    var at = value;
    while (true) at = switch (at) {
        .pointer => |inner| inner.child.*,
        .optional, .error_union => |inner| inner.*,
        .unknown => |why| return why,
        .alternatives => |parts| {
            for (parts) |part| if (unknownIn(part)) |why| return why;
            return null;
        },
        else => return null,
    };
}

/// Whether a governed declaration is spelled `spelled` where `site` is.
fn spelledAny(self: *Context, governed: []const Governed, renamed: []const *const Names, spelled: []const u8, site: Ast.TokenIndex) bool {
    const testing = self.inTest(site);
    for (governed, renamed) |g, names| if (spells(g, names, spelled) and !(testing and g.target.production)) return true;
    return false;
}

/// The site at `site` for the first governed declaration among `decls`, a definition and its
/// origin in pairs (`reach`).
fn append(self: *Context, governed: []const Governed, renamed: []const *const Names, site: Ast.TokenIndex, node: Ast.Node.Index, spelled: []const u8, decls: []const binding.Decl, out: *std.ArrayList(Site)) Context.Error!void {
    const testing = self.inTest(site);
    for (decls, 0..) |decl, d| for (governed, renamed) |g, names| {
        if (!spells(g, names, spelled) or (testing and g.target.production) or !matches(self, g, decl)) continue;
        // A match on the origin of a different declaration came through the program's alias.
        const alias = d % 2 == 1 and !std.meta.eql(decls[d - 1], decl) and self.project.at(decls[d - 1].file).input.selected;
        const declared = alias and switch (self.project.at(decls[d - 1].file).model.scopes[@backingInt(self.project.at(decls[d - 1].file).model.declarations[@backingInt(decls[d - 1].index)].scope)].kind) {
            .file, .container => true,
            else => false,
        };
        try out.append(self.allocator, .{ .token = site, .node = node, .index = g.index, .decl = decl, .through_alias = alias, .alias_declared = declared });
        return;
    };
}

/// Whether `spelled` names `g`: its own name, or one of `names`, its aliases'.
fn spells(g: Governed, names: *const Names, spelled: []const u8) bool {
    return std.mem.eql(u8, g.name, spelled) or names.contains(spelled);
}

/// Which aliases `aliasNames` gives: those in the program's files the run does not select, whose
/// own site this run does not report (`.unreported`: a rule that reports what a reference
/// reaches reports an alias where it spells the declaration, so a use of it is no second site),
/// or every alias in the program (`.program`: what a call may reach, whatever reports it).
pub const AliasScope = enum { unreported, program };

/// Names, each once, in the order found.
pub const Names = std.array_hash_map.String(void);

/// The names the program's files (those `among` names) give `decls` (or a function of the
/// extern `symbol`) under another name: `pub const zero = std.crypto.secureZero;`. A use that
/// spells one reaches the declaration. Each alias is found once, by the declaration its value reaches. One
/// whose value does not resolve reaches what the name it spells last may (`h.sync`, `T.sync`):
/// it is also called so where that name is a declaration's or its aliases' (a use of it is
/// then unknown, `paired`); a name `@field` computes may be any. The answer is the run's, read
/// once for each question: a rule asks it at every call whose callee does not resolve. It is read
/// again only where a file of std's was read since, whose aliases may be more of them.
pub fn aliasNames(self: *Context, comptime among: AliasScope, decls: []const binding.Decl, symbol: ?[]const u8) Context.Error!*const Names {
    // The memo and every answer stay for the run.
    const rule_memory = self.keep();
    defer self.allocator = rule_memory;
    const found = try self.memo(Aliases(among));
    if (!found.built) {
        found.built = true;
        for (self.project.sources) |*source| {
            if (source.file.status != .parsed or !try self.program(source.id)) continue;
            if (among == .unreported and source.input.selected) continue;
            try aliasesIn(self, among, found, source);
        }
    }
    const question: Question = .{ .decls = decls, .symbol = symbol };
    if (found.answers.get(question)) |answer| if (answer.std_files == found.std_files.count()) return answer.names;
    // std's own aliases of a std target (`ArrayListUnmanaged = ArrayList`, `ArrayListAligned =
    // array_list.Aligned`): in the target's file, or a std file that imports it, each once.
    for (decls) |decl| {
        if (!try self.standard(decl.file)) continue;
        try stdAliasesIn(self, among, found, decl.file);
        for (self.project.importersOf(decl.file)) |edge| if (try self.standard(edge.from)) try stdAliasesIn(self, among, found, edge.from);
    }
    const names = try self.allocator.create(Names);
    names.* = .empty;
    for (decls) |decl| if (found.by_origin.get(decl)) |each| for (each.items) |name| try names.put(self.allocator, name, {});
    if (symbol) |wanted| {
        var each = found.by_origin.iterator();
        while (each.next()) |entry| if (externSymbol(self.project, entry.key_ptr.*)) |own| if (std.mem.eql(u8, own, wanted)) {
            for (entry.value_ptr.items) |name| try names.put(self.allocator, name, {});
        };
    }
    // The aliases whose value does not resolve that spell one of these names, or of theirs.
    var spelled: std.StringHashMapUnmanaged(void) = .empty;
    for (decls) |decl| try spelled.put(self.allocator, self.project.at(decl.file).model.declarations[@backingInt(decl.index)].name, {});
    if (symbol) |wanted| try spelled.put(self.allocator, wanted, {});
    for (names.keys()) |name| try spelled.put(self.allocator, name, {});
    var grew = true;
    while (grew) {
        grew = false;
        found.compared += found.unknown.items.len;
        for (found.unknown.items) |alias| {
            if (alias.spells) |last| if (!spelled.contains(last)) continue;
            if ((try spelled.getOrPut(self.allocator, alias.name)).found_existing) continue;
            try names.put(self.allocator, alias.name, {});
            grew = true;
        }
    }
    const answer = try found.answers.getOrPut(self.allocator, question);
    if (!answer.found_existing) answer.key_ptr.* = .{
        .decls = try self.allocator.dupe(binding.Decl, decls),
        .symbol = if (symbol) |wanted| try self.allocator.dupe(u8, wanted) else null,
    };
    answer.value_ptr.* = .{ .names = names, .std_files = found.std_files.count() };
    return names;
}

/// What `aliasNames` is asked: the declarations, or the extern symbol, whose other names it gives.
const Question = struct {
    decls: []const binding.Decl,
    symbol: ?[]const u8,

    const By = struct {
        pub fn hash(_: By, question: Question) u64 {
            var hasher: std.hash.Wyhash = .init(0);
            for (question.decls) |decl| std.hash.autoHash(&hasher, decl);
            if (question.symbol) |symbol| hasher.update(symbol);
            return hasher.final();
        }
        pub fn eql(_: By, a: Question, b: Question) bool {
            if (a.decls.len != b.decls.len or (a.symbol == null) != (b.symbol == null)) return false;
            for (a.decls, b.decls) |one, other| if (!std.meta.eql(one, other)) return false;
            return a.symbol == null or std.mem.eql(u8, a.symbol.?, b.symbol.?);
        }
    };
};

/// The aliases one file declares, into the memo.
fn aliasesIn(self: *Context, comptime among: AliasScope, found: *Aliases(among), source: anytype) Context.Error!void {
    const tree = &source.file.tree;
    for (source.model.declarations, 0..) |d, i| {
        if (d.kind != .variable) continue;
        // A function's own constant is named only in its body: an alias another file
        // cannot spell, so one only where the run reads that file (shakedown's
        // `const call = @field(IoCall, name);` names nothing a `.call` elsewhere reaches).
        const scope = source.model.scopes[@backingInt(d.scope)].kind;
        if (scope != .file and scope != .container and !source.input.selected) continue;
        const variable = tree.fullVarDecl(d.node) orelse continue;
        const init = variable.ast.init_node.unwrap() orelse continue;
        // An alias is written as a declaration's path, or a comptime choice among them:
        // each value its initializer may give names a declaration (`std.debug.print`,
        // `@field(ns, "print")`, `if (debug) std.debug.print else quiet`). A call's result
        // or a literal is a value of its own, never an alias, and is not resolved here.
        const leaves = switch (try self.valuesOf(source.id, init)) {
            .leaves => |each| each,
            .unknown => continue,
        };
        if (leaves.len == 0) continue;
        const spelled = try self.allocator.alloc(?[]const u8, leaves.len);
        var named = true;
        for (leaves, spelled) |leaf, *name| {
            const path = try self.pathOf(source.id, leaf);
            named = path.root != .none;
            for (path.steps) |step| named = named and (step.kind == .field or step.kind == .root);
            if (!named) break;
            // The name it spells last (null: `@field`'s computed name, which may be any).
            const last = path.steps[0];
            name.* = if (last.kind == .field) last.name else try Model.identifier(self.allocator, tree.tokenSlice(tree.nodeMainToken(last.node)));
        }
        if (!named) continue;
        const decl: binding.Decl = .{ .file = source.id, .index = @fromBackingInt(@intCast(i)) };
        // A function the value is, or one a comptime choice may give in the build that
        // takes it, is what the alias calls; any other declaration it names (a type's, a
        // constant's) is reached by its origin.
        var unknown = false;
        switch (try self.declaration(decl)) {
            .function => |function| try aliasOf(self, found, function, decl, d.name),
            .alternatives => |each| for (each) |one| switch (one) {
                .function => |function| try aliasOf(self, found, function, decl, d.name),
                // A choice, which a choice never holds, is read as one not known.
                .unknown, .alternatives => unknown = true,
                else => {},
            },
            .unknown => unknown = true,
            // Each declaration it may name, through a choice of holders a build decides.
            else => switch (try self.origins(decl)) {
                .decls => |reached| for (reached) |each| try aliasOf(self, found, each, decl, d.name),
                .unknown => unknown = true,
            },
        }
        // A value that does not resolve may be what each name it spells last is.
        if (unknown) for (spelled) |name| try found.unknown.append(self.allocator, .{ .name = d.name, .spells = name });
    }
}

/// std's own aliases in `file`, once a run.
fn stdAliasesIn(self: *Context, comptime among: AliasScope, found: *Aliases(among), file: Project.FileId) Context.Error!void {
    const source = self.project.at(file);
    if (source.file.status != .parsed) return;
    if ((try found.std_files.getOrPut(self.runAllocator(), file)).found_existing) return;
    try aliasesIn(self, among, found, source);
}

/// `name`, an alias `decl` declares, as a name of `reached`.
fn aliasOf(self: *Context, found: anytype, reached: binding.Decl, decl: binding.Decl, name: []const u8) Context.Error!void {
    if (std.meta.eql(reached, decl)) return;
    const entry = try found.by_origin.getOrPut(self.allocator, reached);
    if (!entry.found_existing) entry.value_ptr.* = .empty;
    try entry.value_ptr.append(self.allocator, name);
}
fn Aliases(comptime among: AliasScope) type {
    return struct {
        /// Which files' aliases: one memo per scope.
        pub const scope = among;
        built: bool = false,
        by_origin: std.AutoHashMapUnmanaged(binding.Decl, std.ArrayList([]const u8)) = .empty,
        /// The aliases whose value does not resolve: each name, and the name its value spells
        /// last (null for `@field`'s, which may be any).
        unknown: std.ArrayList(struct { name: []const u8, spells: ?[]const u8 }) = .empty,
        /// The std files whose aliases are in it.
        std_files: std.AutoHashMapUnmanaged(Project.FileId, void) = .empty,
        /// Each answer `aliasNames` gave, and how many std files' aliases it was read from.
        answers: std.HashMapUnmanaged(Question, struct { names: *const Names, std_files: u32 }, Question.By, std.hash_map.default_max_load_percentage) = .empty,
        /// How many unresolved aliases the answers were read from, over the run: the work, for a test.
        compared: usize = 0,
    };
}

/// Whether every governed declaration named `name` is a function of a namespace: a container
/// with no fields, so no value's method.
fn free(self: *Context, governed: []const Governed, name: []const u8) bool {
    for (governed) |g| {
        if (!std.mem.eql(u8, g.name, name)) continue;
        for (g.decls) |decl| {
            const model = &self.project.at(decl.file).model;
            const scope = model.declarations[@backingInt(decl.index)].scope;
            if (model.declarations[@backingInt(decl.index)].kind != .function) return false;
            for (model.declarations) |other| if (other.kind == .field and other.scope == scope) return false;
        }
    }
    return true;
}

/// Whether a member access is the callee of a call.
fn methodCall(self: *Context, member: Ast.Node.Index) bool {
    const tree = &self.project.at(self.file).file.tree;
    const parent = self.project.at(self.file).model.parentOf(member) orelse return false;
    var buffer: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, parent) orelse return false;
    return call.ast.fn_expr == member;
}

fn matches(self: *Context, g: Governed, decl: binding.Decl) bool {
    for (g.decls) |target| if (std.meta.eql(target, decl)) return true;
    const symbol = g.symbol orelse return false;
    const own = externSymbol(self.project, decl) orelse return false;
    return std.mem.eql(u8, own, symbol);
}

/// The declarations a path names from its roots: through every alternative of a per-build
/// choice (`c.F` is a different struct per target), public ones only from a module, each through
/// its aliases. None when no alternative has it; unknown where an alias on the way does not
/// resolve.
fn walk(self: *Context, roots: []const Project.FileId, path: []const u8, public_only: bool) Context.Error!Declared {
    var current: std.ArrayList(Typed.Container) = .empty;
    for (roots) |root| try current.append(self.allocator, self.rootOf(root));
    var found: std.ArrayList(binding.Decl) = .empty;
    var names = std.mem.splitScalar(u8, path, '.');
    while (names.next()) |name| {
        found.clearRetainingCapacity();
        for (current.items) |container| {
            const decl = self.member(container, name) orelse continue;
            // A field has no `pub`: every field of a container a program reaches is its to name.
            const record = self.project.at(decl.file).model.declarations[@backingInt(decl.index)];
            if (public_only and !record.public and record.kind != .field) continue;
            try found.append(self.allocator, switch (try self.origin(decl)) {
                .decl => |origin| origin,
                .none => decl,
                .unknown => |why| return .{ .unknown = why },
            });
        }
        if (found.items.len == 0) return .none;
        if (names.peek() == null) break;
        current.clearRetainingCapacity();
        for (found.items) |decl| try containers(self, try self.declaration(decl), &current);
    }
    return .{ .decls = try found.toOwnedSlice(self.allocator) };
}

/// The containers whose members a value has, each alternative of a choice its own
/// (`Typed.containersOf`), and those a type function makes.
fn containers(self: *Context, value: Typed.Value, out: *std.ArrayList(Typed.Container)) Context.Error!void {
    switch (value) {
        .container, .instance => |c| try out.append(self.allocator, c),
        .pointer => |p| if (p.size == .one or p.size == .c) try containers(self, p.child.*, out),
        .alternatives => |each| for (each) |one| try containers(self, one, out),
        .function => |decl| if (try self.template(decl)) |made| try containers(self, made, out),
        else => {},
    }
}

const Reached = union(enum) { decls: []const binding.Decl, unknown: binding.Unknown };

/// What a site refers to: its declaration through aliases, or the member of each container its
/// receiver may be.
fn reach(self: *Context, node: Ast.Node.Index, tag: Ast.Node.Tag, spelled: []const u8, governed: []const Governed) Context.Error!Reached {
    if (tag == .enum_literal) switch (try self.literalDeclarations(self.file, node, spelled)) {
        .unknown => |why| return .{ .unknown = why },
        // One per part of a place a build picks, each with its origin.
        .decls => |found| {
            var decls: std.ArrayList(binding.Decl) = .empty;
            for (found) |decl| switch (try paired(self, decl)) {
                .pair => |pair| try decls.appendSlice(self.allocator, &pair),
                .unknown => |why| return .{ .unknown = why },
            };
            return .{ .decls = decls.items };
        },
    };
    const definition = if (tag == .identifier or tag == .field_access) try self.definition(self.file, node) else try self.reflected(self.file, node);
    switch (definition) {
        .decl => |decl| return switch (try paired(self, decl)) {
            .pair => |pair| .{ .decls = try self.allocator.dupe(binding.Decl, &pair) },
            .unknown => |why| .{ .unknown = why },
        },
        // Named by no declaration, or by one not known: read by the value and the receiver below.
        .none, .unknown => {},
    }
    if (tag == .identifier) {
        const value = try self.resolveIn(self.file, node);
        return if (value == .unknown) .{ .unknown = value.unknown } else .{ .decls = &.{} };
    }
    const tree = &self.project.at(self.file).file.tree;
    const receiver_node = if (tag == .field_access) tree.nodeData(node).node_and_token[0] else blk: {
        var buffer: [2]Ast.Node.Index = undefined;
        break :blk syntax.builtinArgs(tree, node, &buffer)[0];
    };
    const receiver = try self.resolveIn(self.file, receiver_node);
    if (receiver == .unknown) return if (try refuted(self, node, tag, spelled, governed)) .{ .decls = &.{} } else .{ .unknown = receiver.unknown };
    var options: std.ArrayList(Typed.Container) = .empty;
    try containers(self, receiver, &options);
    var decls: std.ArrayList(binding.Decl) = .empty;
    for (options.items) |container| {
        const decl = self.member(container, spelled) orelse continue;
        switch (try paired(self, decl)) {
            .pair => |pair| try decls.appendSlice(self.allocator, &pair),
            .unknown => |why| return .{ .unknown = why },
        }
    }
    return .{ .decls = decls.items };
}

/// A declaration and its origin, the pair `append` reads. An alias in a selected file whose
/// value does not resolve is its own site: its value is a site of its own where it is written.
/// One in a file the run does not check is unknown: what it names is checked nowhere.
fn paired(self: *Context, decl: binding.Decl) Context.Error!union(enum) { pair: [2]binding.Decl, unknown: binding.Unknown } {
    return switch (try self.origin(decl)) {
        .decl => |origin| .{ .pair = .{ decl, origin } },
        .none => .{ .pair = .{ decl, decl } },
        .unknown => |why| if (self.project.at(decl.file).input.selected) .{ .pair = .{ decl, decl } } else .{ .unknown = why },
    };
}

/// The symbol an `extern` function binds: its name.
pub fn externSymbol(project: *const Project, decl: binding.Decl) ?[]const u8 {
    const record = project.at(decl.file).model.declarations[@backingInt(decl.index)];
    if (record.kind != .function) return null;
    const tree = &project.at(decl.file).file.tree;
    var buffer: [1]Ast.Node.Index = undefined;
    const token = (tree.fullFnProto(&buffer, record.node) orelse return null).extern_export_inline_token orelse return null;
    if (tree.tokenTag(token) != .keyword_extern) return null;
    return record.name;
}

/// Whether no governed declaration spelled `spelled` can be what a member access with an
/// unresolved receiver reaches, by what Zig allows there. Called, every candidate's parameters
/// refuse the arguments, as a method (the receiver first) and as a namespace's function
/// (`RuleContext.accepts`). Not called, its value is a declaration's
/// that the file uses as a receiver of members, which no function and no number has. An
/// external symbol is a function whose parameters are unknown.
fn refuted(self: *Context, node: Ast.Node.Index, tag: Ast.Node.Tag, spelled: []const u8, governed: []const Governed) Context.Error!bool {
    if (tag != .field_access) return false;
    const model = &self.project.at(self.file).model;
    const tree = &self.project.at(self.file).file.tree;
    const parent = model.parentOf(node) orelse return false;
    var call_buffer: [1]Ast.Node.Index = undefined;
    const called: ?Ast.full.Call = if (tree.fullCall(&call_buffer, parent)) |call| (if (call.ast.fn_expr == node) call else null) else null;
    if (called == null and !try usedAsReceiver(self, parent, node)) return false;
    for (governed) |g| {
        if (!std.mem.eql(u8, g.name, spelled)) continue;
        if (g.symbol != null and g.decls.len == 0) {
            if (called != null) return false;
            continue;
        }
        for (g.decls) |decl| {
            const value = try self.declaration(decl);
            if (value != .function and value != .primitive) return false;
            const call = called orelse continue;
            if (value != .function) return false;
            if (try self.accepts(decl, call, 1) or try self.accepts(decl, call, 0)) return false;
        }
    }
    return true;
}

/// Whether `node` is the value of a declaration that the file uses as a receiver of a member.
fn usedAsReceiver(self: *Context, parent: Ast.Node.Index, node: Ast.Node.Index) Context.Error!bool {
    const model = &self.project.at(self.file).model;
    const tree = &self.project.at(self.file).file.tree;
    const variable = tree.fullVarDecl(parent) orelse return false;
    if (variable.ast.init_node.unwrap() != node) return false;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        if (tag != .field_access) continue;
        const access: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const receiver = tree.nodeData(access).node_and_token[0];
        if (tree.nodeTag(receiver) != .identifier) continue;
        const ref = model.reference(receiver) orelse continue;
        const index = ref.declaration orelse continue;
        if (model.declarations[@backingInt(index)].node == parent) return true;
    }
    return false;
}

/// Whether something is so: yes, no, or unknown and why (`binding.Is`).
pub const Is = binding.Is;

/// Whether `function` is std's declaration at `path` (`mem.Allocator.free`), through aliases.
pub fn isStd(c: *Context, function: binding.Decl, path: []const u8) Context.Error!Is {
    const decls = switch (try declarations(c, "std", path)) {
        .decls => |decls| decls,
        .none => return .no,
        .unknown => |why| return .{ .unknown = why },
    };
    for (decls) |decl| if (std.meta.eql(decl, function)) return .yes;
    return .no;
}

/// Whether `fixed`, the value `node` is fixed to at compile time (`Context.comptimeValue`), is
/// std's enum field at `path` (`builtin.FloatMode.optimized`): by the enum a full name names
/// (`FloatMode.optimized`), else by the type of the place an enum literal takes (`.optimized`,
/// `Context.literalDeclarations`). Where no place types it and `fixed_place` says the language
/// fixes the place to the enum `path` names (a builtin's argument), by that enum. No where it is
/// another value; null where its declaration does not resolve.
pub fn stdTag(c: *Context, node: Ast.Node.Index, fixed: Typed.Comptime, path: []const u8, fixed_place: bool) Context.Error!?bool {
    if (fixed != .tag) return false;
    const name = fixed.tag.name;
    if (fixed.tag.of) |of| {
        const decl = c.member(of, name) orelse return null;
        return try isStd(c, decl, path) == .yes;
    }
    switch (try c.literalDeclarations(c.file, node, name)) {
        .decls => |decls| {
            for (decls) |decl| if (try isStd(c, decl, path) == .yes) return true;
            return false;
        },
        .unknown => if (!fixed_place) return null,
    }
    const enum_path = path[0 .. std.mem.findScalarLast(u8, path, '.') orelse return null];
    const enums = switch (try declarations(c, "std", enum_path)) {
        .decls => |decls| decls,
        .none, .unknown => return null,
    };
    var found: std.ArrayList(Typed.Container) = .empty;
    for (enums) |decl| try containers(c, try c.declaration(decl), &found);
    if (found.items.len == 0) return null;
    for (found.items) |container| {
        const decl = c.member(container, name) orelse continue;
        if (try isStd(c, decl, path) == .yes) return true;
    }
    return false;
}

/// Whether the call at `node` calls std's declaration at `path` (`mem.asBytes`): yes where
/// every function it may call is that one, no where none is. A callee that does not resolve is
/// unknown, unless it cannot be that declaration by what Zig allows: its name (as written)
/// spells neither the declaration's nor an alias's of it, or its parameters refuse the
/// arguments.
pub fn stdCall(c: *Context, node: Ast.Node.Index, path: []const u8) Context.Error!Is {
    return switch (try stdCallees(c, node, path)) {
        .none => .no,
        .every => .yes,
        // One of them only: the call may be it or another.
        .some => .{ .unknown = .unsupported },
        .unknown => |why| .{ .unknown = why },
    };
}

/// Whether the call at `node` may call std's declaration at `path` (`debug.print`): yes where
/// some function it may call is that one, as a per-build choice among them is in the build that
/// takes it; no where none is. A callee that does not resolve is read as `stdCall` reads it.
pub fn mayCallStd(c: *Context, node: Ast.Node.Index, path: []const u8) Context.Error!Is {
    return switch (try stdCallees(c, node, path)) {
        .none => .no,
        .every, .some => .yes,
        .unknown => |why| .{ .unknown = why },
    };
}

/// `stdCall` for a hygiene rule whose site the call at `node` is: no where it is unknown, the site
/// left undecided (`Context.undecidedAt`).
pub fn callsStd(c: *Context, rule: Rule, node: Ast.Node.Index, path: []const u8) Context.Error!bool {
    return decided(c, rule, node, try stdCall(c, node, path));
}
/// `mayCallStd`, as `callsStd` reads `stdCall`.
pub fn mayBeStd(c: *Context, rule: Rule, node: Ast.Node.Index, path: []const u8) Context.Error!bool {
    return decided(c, rule, node, try mayCallStd(c, node, path));
}
fn decided(c: *Context, rule: Rule, node: Ast.Node.Index, is: Is) Context.Error!bool {
    switch (is) {
        .yes => return true,
        .no => {},
        .unknown => |why| try c.undecidedAt(rule, c.project.at(c.file).file.tree.nodeMainToken(node), why),
    }
    return false;
}

/// Why a callee that does not resolve may still be a declaration of std where the run holds no
/// std to compare it with: no file of the program imports std, yet a caller outside the run can
/// hand it in (`spelled(std.mem, name)` for `g.eql`). Null for a callee that resolves, or where
/// std is imported and simply declares nothing at the path.
pub fn unseenCallee(c: *Context, callee: Typed.calls.Callee) Context.Error!?binding.Unknown {
    const why = switch (callee) {
        .any => |why| why,
        .function, .choice => return null,
    };
    return if ((try moduleRoots(c, Project.std_module)).len == 0) why else null;
}

/// How many of the functions the call at `node` may call are std's declaration at `path`.
const Callees = union(enum) { none, some, every, unknown: binding.Unknown };

fn stdCallees(c: *Context, node: Ast.Node.Index, path: []const u8) Context.Error!Callees {
    const call = (try c.callAt(c.file, node)) orelse return .none;
    const decls = switch (try declarations(c, "std", path)) {
        .decls => |decls| decls,
        .none => return if (try unseenCallee(c, call.callee)) |why| .{ .unknown = why } else .none,
        .unknown => |why| return .{ .unknown = why },
    };
    const callees: []const binding.Decl = switch (call.callee) {
        .function => |function| &.{function},
        .choice => |each| each,
        .any => |why| return if (try notCalled(c, call, decls, path)) .none else .{ .unknown = why },
    };
    var found: usize = 0;
    for (callees) |callee| for (decls) |decl| {
        if (std.meta.eql(decl, callee)) {
            found += 1;
            break;
        }
    };
    if (found == 0) return .none;
    return if (found == callees.len) .every else .some;
}

/// Whether a call whose callee does not resolve cannot call any of `decls`: none takes its
/// arguments, as a method or as a namespace's function; or it calls a member whose name spells
/// neither theirs (`path`'s last) nor an alias's in the program (`aliasNames`). A local's name
/// says nothing: it may hold any of them.
fn notCalled(c: *Context, call: Typed.calls.Call, decls: []const binding.Decl, path: []const u8) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    var full_buffer: [1]Ast.Node.Index = undefined;
    const full = tree.fullCall(&full_buffer, call.node) orelse return false;
    var takes = false;
    for (decls) |decl| takes = takes or try c.accepts(decl, full, 1) or try c.accepts(decl, full, 0);
    if (!takes) return true;
    if (tree.nodeTag(call.callee_expr) != .field_access) return false;
    const spelled = try Model.identifier(c.allocator, tree.tokenSlice(tree.nodeData(call.callee_expr).node_and_token[1]));
    const own = if (std.mem.findScalarLast(u8, path, '.')) |dot| path[dot + 1 ..] else path;
    return !std.mem.eql(u8, own, spelled) and !(try aliasNames(c, .program, decls, null)).contains(spelled);
}

/// Whether a table of A001's has a row for std's declaration at `path`.
fn hasRow(table: []const Named, path: []const u8) bool {
    for (table) |entry| if (std.mem.eql(u8, entry[0], path)) return true;
    return false;
}

test "each row of A001's std tables names a declaration of this compiler's std" {
    @setEvalBranchQuota(100_000);
    inline for (readers ++ makers) |entry| {
        comptime var holder: type = std;
        comptime var rest: []const u8 = entry[0];
        const declared = comptime while (std.mem.findScalar(u8, rest, '.')) |dot| {
            if (!@hasDecl(holder, rest[0..dot])) break false;
            const next = @field(holder, rest[0..dot]);
            // A type function's members are those of what a call of it makes.
            if (@TypeOf(next) != type) break true;
            holder = next;
            rest = rest[dot + 1 ..];
        } else @hasDecl(holder, rest);
        std.testing.expect(declared) catch |err| {
            std.debug.print("std declares no {s}\n", .{entry[0]});
            return err;
        };
    }
}

test "each function of std's that takes a format and its arguments is a row of A001's readers" {
    @setEvalBranchQuota(1_000_000);
    const holders = .{
        .{ "mem", std.mem },             .{ "mem.Allocator", std.mem.Allocator },               .{ "fmt", std.fmt },
        .{ "debug", std.debug },         .{ "process", std.process },                           .{ "testing", std.testing },
        .{ "Io.Writer", std.Io.Writer }, .{ "json.Stringify", std.json.Stringify },             .{ "Progress.Node", std.Progress.Node },
        .{ "log", std.log },             .{ "Target.DynamicLinker", std.Target.DynamicLinker },
    };
    var formats: usize = 0;
    inline for (holders) |holder| inline for (comptime std.meta.declarations(holder[1])) |name| {
        const path = holder[0] ++ "." ++ name;
        // It prints nothing: it is the compile error for a format that does not fit its argument.
        if (comptime std.mem.eql(u8, path, "Io.Writer.invalidFmtError")) continue;
        const takes_format = comptime switch (@typeInfo(@TypeOf(@field(holder[1], name)))) {
            .@"fn" => |function| for (function.param_types, 0..) |param, i| {
                if ((param orelse continue) != []const u8 or i + 1 == function.param_types.len) continue;
                if (function.param_types[i + 1] == null) break true;
            } else false,
            else => false,
        };
        if (!takes_format) continue;
        formats += 1;
        std.testing.expect(hasRow(&readers, path)) catch |err| {
            std.debug.print("no row for std.{s}\n", .{path});
            return err;
        };
    };
    try std.testing.expect(formats > 15);
}

const one_rule = @import("one_rule_test.zig");
const work_tests = struct {
    /// How many unresolved aliases the last run compared.
    threadlocal var compared: usize = 0;
    /// Asks of each call whether it is one of two functions of std's.
    fn check(c: *Context, _: Rule) Context.Error!void {
        for (try c.callsIn(c.file)) |call| for ([_][]const u8{ "testing.expect", "math.isNan" }) |path| {
            _ = try stdCall(c, call.node, path);
        };
        compared = (try c.memo(Aliases(.program))).compared;
    }
    /// How many aliases a run compares over a file of `calls` calls whose callee does not resolve.
    fn of(calls: usize) !usize {
        var source: std.ArrayList(u8) = .empty;
        defer source.deinit(std.testing.allocator);
        try source.appendSlice(std.testing.allocator, "const std = @import(\"std\"); pub fn f(h: anytype) void { const held = h.expect; const other = h.sink.write; _ = held; _ = other; ");
        for (0..calls) |_| try source.appendSlice(std.testing.allocator, "h.send(true); ");
        try source.append(std.testing.allocator, '}');
        try one_rule.expectFindings(check, source.items, 0);
        return compared;
    }
};
test "the aliases a declaration may have are read once a run, however many calls ask for them" {
    const few = try work_tests.of(2);
    try std.testing.expect(few != 0);
    try std.testing.expectEqual(few, try work_tests.of(64));
}
