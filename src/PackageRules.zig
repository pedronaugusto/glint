//! The rules a package declares in a module root (docs/design.md, "The package vocabulary"):
//! `pub const lint_rules = .{ .version = 3, ... }`, read once per root as the caller states the
//! root's package (its name and fingerprint), every reference through the one resolver. A rule
//! asks this reader; none reads a declaration's spelling to know what a package declares.
//!
//! Version 2 is the rules and what they read: `.rules` (each rule's id, name, kind, what it reads,
//! its default), `.governed` (a type, its internal fields, its exits) and `.replaces` (a
//! declaration, builtin or extern symbol a package's answer stands for). Version 3 adds `.layouts`
//! (a layout of data a package has an answer for), and nothing else: both are read.
const std = @import("std");
const binding = @import("binding.zig");
const Ast = std.zig.Ast;
const Project = @import("Project.zig");
const Inventory = @import("Rule.zig");

/// The vocabulary's newest version this reader knows, and the oldest. A root declaring one outside
/// them is read as no rules, with the version a problem: a finding in the declarer.
pub const version: u64 = 3;
pub const oldest_version: u64 = 2;

/// A rule a package declares (`.rules`): the id a selection and a suppression name, the name its
/// report gives, its kind, the entries it reads, whether a run selects it unasked, and its purpose.
pub const Declared = struct {
    id: []const u8,
    name: []const u8,
    kind: Kind,
    reads: Reads,
    default: bool,
    purpose: []const u8,
    file: Project.FileId,
    node: Ast.Node.Index,

    pub const Kind = Inventory.Kind;
    pub const Reads = Inventory.Reads;
};

/// A type only its package touches inside (`.governed`).
pub const Governance = struct {
    type: Reference,
    /// The containers the type is: itself, or each one a type function returns, which every
    /// instance is.
    containers: []const binding.Namespace,
    /// Each `.internal` field's declaration, in every container.
    internal: []const binding.Decl,
    /// Each `.exits` member's declaration, in every container: where a governed value's raw
    /// content leaves it.
    exits: []const binding.Decl,
    file: Project.FileId,
    node: Ast.Node.Index,
};

/// What a package's answer stands for (`.replaces`), under the rule it names.
pub const Replacement = struct {
    /// The id of the rule, one the package declares to read `replaces`.
    rule: []const u8,
    target: Form,
    /// `.held = .field`: the target counts only as a struct field's type held by value.
    held: bool = false,
    with: []const Reference = &.{},
    why: []const u8 = "",
    /// Where the declaring package itself may use the target; null for the whole package.
    door: ?[]const Reference = null,
    /// `.drop_in = D`: the answer, one of `.with`, that takes a call of the target one for one,
    /// so a site has a fix; null where the answer is a choice the author makes.
    drop_in: ?DropIn = null,
    file: Project.FileId,
    node: Ast.Node.Index,

    /// An answer that takes the target's place in a call: the target's parameters, as written,
    /// and then at most one `comptime` `[]const u8` one, which the fix fills with the call's
    /// arguments as written (`std.debug.assert(n < 9)` is `assert.invariant(n < 9, "n < 9")`).
    pub const DropIn = struct { answer: binding.Decl, message: bool };

    pub const Form = union(enum) {
        /// `.decl`: the declaration, or the name's declaration in each per-target holder.
        decl: []const binding.Decl,
        /// `.members = C, .except = .{...}`: each function declared directly in `C`, less those.
        members: []const binding.Decl,
        /// `.field = .{ .type = T, .name = .f }`: the field's declaration.
        field: binding.Decl,
        /// `.builtin = .@"@name"`, one of the language's builtins, written with its `@`.
        builtin: []const u8,
        /// `.symbol = "name"`: every `extern` bound to that link name.
        symbol: []const u8,
        /// It does not resolve: drift in the declarer, reported where it is written.
        unresolved,
    };

    /// The declarations a reference, call or field type may resolve into to be the target.
    pub fn declarations(self: *const Replacement) []const binding.Decl {
        return switch (self.target) {
            .decl, .members => |all| all,
            .field => |*one| @as(*const [1]binding.Decl, one),
            .builtin, .symbol, .unresolved => &.{},
        };
    }
};

/// A layout of data a package has an answer for (`.layouts`), under the rule it names.
pub const Layout = struct {
    /// The id of the rule, one the package declares to read `layouts`.
    rule: []const u8,
    form: Form,
    with: []const Reference,
    /// What the rule says of a site.
    why: []const u8,
    file: Project.FileId,
    node: Ast.Node.Index,

    pub const Form = union(enum) {
        /// `.freed_each`: a teardown that frees each element, or each key of a map, on its own
        /// (OwnedElements).
        freed_each,
        /// `.keyed_by`, `.keys = .{ D, ... }`: a std hash map whose key type is one of these
        /// declarations (HandleMaps).
        keyed_by: []const binding.Decl,
        /// `.issued_keys`: a std hash map keyed by ids its owner issues (HandleMaps).
        issued_keys,
    };
};

/// A package as the caller states one of its files to be: the name and fingerprint its
/// `build.zig.zon` gives, wherever its tree is (a fork's copy under bay's cache is the package).
/// A file the caller states nothing of is in the unnamed package, with every other such file.
pub const Identity = struct {
    name: []const u8,
    fingerprint: ?u64,

    pub fn of(project: *const Project, file: Project.FileId) Identity {
        const input = project.at(file).input;
        return .{ .name = input.package, .fingerprint = input.fingerprint };
    }

    pub fn eql(a: Identity, b: Identity) bool {
        return a.fingerprint == b.fingerprint and std.mem.eql(u8, a.name, b.name);
    }
};

/// A declaration an entry names.
pub const Reference = union(enum) {
    /// The declaration, a member of a type function's returned container included: a call
    /// matches it by declaration in any instantiation (`RuleContext.callsIn`), never by its name.
    decl: binding.Decl,
    /// It does not resolve: in a consumer a ban reports what spells its name; in the
    /// declaring package it is drift.
    unresolved,
    /// It resolves outside the declaring package (std's aside for `.std`): a package declares
    /// rules only for what it declares, so the declarer's own lint reports it.
    foreign: binding.Decl,
    /// A member of std's that each target declares in a holder of its own (`std.c.F.FULLFSYNC`,
    /// `c.F` a different struct per target): that name's declaration in each holder that has one.
    each_target: []const binding.Decl,

    pub fn declaration(self: Reference) ?binding.Decl {
        return if (self == .decl) self.decl else null;
    }

    /// Every declaration it names: the one, or each target's.
    pub fn declarations(self: *const Reference) []const binding.Decl {
        return switch (self.*) {
            .decl => |*one| @as(*const [1]binding.Decl, one),
            .each_target => |all| all,
            .unresolved, .foreign => &.{},
        };
    }
};

/// Why part of a root's rules could not be read, and where.
pub const Problem = struct {
    file: Project.FileId,
    node: Ast.Node.Index,
    why: Why,
    /// The part of the rules it is in.
    part: Part = .version,

    pub const Part = enum { version, rules, governed, replaces, layouts };

    pub const Why = enum {
        /// `.version` is not one this reader reads (`version`), or an `.include` is of another version
        /// than the root: the rules are not read.
        unknown_version,
        /// A replacement or a layout names a rule the package does not declare, or one declared to
        /// read something else.
        unknown_rule,
        /// A rule id the package declares twice.
        duplicate_rule,
        /// A `.builtin` the language does not have.
        unknown_builtin,
        /// A field the vocabulary does not have.
        unknown_field,
        /// A value not of the form the vocabulary gives it (a list, a string, an enum literal).
        malformed,
        /// A reference that does not resolve.
        unresolved,
        /// An `.internal` field not named for its package (`<package>_...`).
        internal_name,
        /// A reference to a declaration outside the declaring package.
        foreign,
    };
};

/// One root's rules, its `.include`s merged in, each declaration once.
pub const Rules = struct {
    package: Identity,
    root: Project.FileId,
    /// Null where the root declares no `lint_rules`.
    declared: ?binding.Decl = null,
    /// The vocabulary's version the root declares; 0 where it declares none this reader reads.
    version: u64 = 0,
    rule_table: []const Declared = &.{},
    governance: []const Governance = &.{},
    replacements: []const Replacement = &.{},
    layouts: []const Layout = &.{},
    problems: []const Problem = &.{},
};

/// What the reader keeps for the run: each root's rules, read once, and std's files, found once.
pub const Memo = struct {
    roots: std.AutoHashMapUnmanaged(Project.FileId, *const Rules) = .empty,
    std_files: ?binding.FileSet = null,
};

/// The rules `root`, a module's root file, declares: read once for the run, on `gpa`, which
/// keeps all it gives for the run.
pub fn of(gpa: std.mem.Allocator, project: *const Project, memo: *Memo, root: Project.FileId) binding.Error!*const Rules {
    if (memo.roots.get(root)) |known| return known;
    var reader: Reader = .{ .gpa = gpa, .project = project, .memo = memo, .package = .of(project, root) };
    const found = try gpa.create(Rules);
    found.* = .{ .package = reader.package, .root = root };
    if (binding.member(project, binding.rootOf(project, root), "lint_rules")) |decl| {
        found.declared = decl;
        try reader.declaration(decl);
        try reader.settleRules();
        found.version = reader.version;
        found.rule_table = try reader.rule_table.toOwnedSlice(gpa);
        found.governance = try reader.governance.toOwnedSlice(gpa);
        found.replacements = try reader.replacements.toOwnedSlice(gpa);
        found.layouts = try reader.layouts.toOwnedSlice(gpa);
        found.problems = try reader.problems.toOwnedSlice(gpa);
    }
    try memo.roots.put(gpa, root, found);
    return found;
}

/// The first id the run gives a package's rule: below it are glint's own (under 1000) and the
/// rules a caller compiles in.
pub const first_package_id: u16 = 2000;

/// The rules the run's packages declare (`.rules`), as the run's rule table holds them: each
/// root-level `lint_rules` in the project read once (`of`, its includes merged), a rule its
/// includes reach from two roots counted once, ordered by id and given ids from
/// `first_package_id`.
///
/// A program may hold several revisions of one package (its own, and the one a dependency pins),
/// and an id each declares is one rule: its name, kind, purpose and default are the revision's
/// nearest to the linted files, by the modules imported by name on the way (`modulesCrossed`), and
/// of two as near the first in the project's order. No input says which revision is the newer. The
/// others are `Declared.also`, and a file is held to the entries of the revisions it reaches
/// (`rank`).
///
/// One id two packages declare is `DuplicateRule` (`clash` says which): a run reads one rule under
/// a name; more rules than ids are left is `TooManyRules`.
pub fn table(gpa: std.mem.Allocator, project: *const Project, memo: *Memo) (binding.Error || error{ DuplicateRule, TooManyRules })![]const Inventory.Definition {
    const found = switch (try declaredOnce(gpa, project, memo)) {
        .rules => |found| found,
        .clash => return error.DuplicateRule,
    };
    if (found.len > std.math.maxInt(u16) - first_package_id) return error.TooManyRules;
    const definitions = try gpa.alloc(Inventory.Definition, found.len);
    for (found, definitions, 0..) |rule, *definition, i| {
        const declared = rule.items[0];
        const also = try gpa.alloc(Inventory.Definition.Declared.Revision, rule.items.len - 1);
        for (rule.items[1..], also) |other, *revision| revision.* = .{ .root = @backingInt(other.file), .reads = other.reads };
        definition.* = .{
            .id = @fromBackingInt(first_package_id + @as(u16, @intCast(i))),
            .name = declared.id,
            .group = .family_policy,
            .purpose = declared.purpose,
            .declared = .{ .package = project.at(declared.file).input.package, .kind = declared.kind, .reads = declared.reads, .default = declared.default, .root = @backingInt(declared.file), .also = also },
        };
    }
    return definitions;
}

/// One rule id two packages of a project declare, and the files that declare it.
pub const Clash = struct { id: []const u8, files: [2]Project.FileId };

/// The first rule id two of the project's packages declare, which `table` refuses; null where no
/// two do.
pub fn clash(gpa: std.mem.Allocator, project: *const Project, memo: *Memo) binding.Error!?Clash {
    return switch (try declaredOnce(gpa, project, memo)) {
        .rules => null,
        .clash => |found| found,
    };
}

/// Every rule the project's roots declare, ordered by id, each with its declarations: one, or
/// each revision's of its package, the nearest first. Or the first id two packages declare.
fn declaredOnce(gpa: std.mem.Allocator, project: *const Project, memo: *Memo) binding.Error!union(enum) { rules: []std.ArrayList(Declared), clash: Clash } {
    var found: std.ArrayList(std.ArrayList(Declared)) = .empty;
    var several = false;
    for (project.sources) |*source| {
        if (source.input.kind == .zon) continue;
        if (binding.member(project, binding.rootOf(project, source.id), "lint_rules") == null) continue;
        for ((try of(gpa, project, memo, source.id)).rule_table) |declared| {
            const known = for (found.items) |*rule| {
                if (std.mem.eql(u8, rule.items[0].id, declared.id)) break rule;
            } else {
                var rule: std.ArrayList(Declared) = .empty;
                try rule.append(gpa, declared);
                try found.append(gpa, rule);
                continue;
            };
            const same = for (known.items) |one| {
                if (one.file == declared.file and one.node == declared.node) break true;
            } else false;
            if (same) continue;
            const first = known.items[0].file;
            // Files of no stated package are not known to be one package's.
            const package: Identity = .of(project, first);
            if (package.name.len == 0 or !package.eql(.of(project, declared.file))) return .{ .clash = .{ .id = known.items[0].id, .files = .{ first, declared.file } } };
            try known.append(gpa, declared);
            several = true;
        }
    }
    if (several) {
        const crossed = try modulesCrossed(gpa, project);
        for (found.items) |rule| std.mem.sort(Declared, rule.items, crossed, nearer);
    }
    std.mem.sort(std.ArrayList(Declared), found.items, {}, idLess);
    return .{ .rules = found.items };
}
fn idLess(_: void, a: std.ArrayList(Declared), b: std.ArrayList(Declared)) bool {
    return std.mem.lessThan(u8, a.items[0].id, b.items[0].id);
}
fn nearer(crossed: []const u32, a: Declared, b: Declared) bool {
    return crossed[@backingInt(a.file)] < crossed[@backingInt(b.file)];
}

/// How many modules an import names on the way from a linted file to each file: none for a linted
/// file and what it reaches by paths, one for a module those name, and the greatest `u32` where no
/// linted file reaches it.
fn modulesCrossed(gpa: std.mem.Allocator, project: *const Project) error{OutOfMemory}![]const u32 {
    const crossed = try gpa.alloc(u32, project.count());
    @memset(crossed, std.math.maxInt(u32));
    var near: std.ArrayList(Project.FileId) = .empty;
    var far: std.ArrayList(Project.FileId) = .empty;
    for (project.sources) |*source| if (source.input.selected) {
        crossed[@backingInt(source.id)] = 0;
        try near.append(gpa, source.id);
    };
    for (0..project.count() + 1) |distance| {
        if (near.items.len == 0) break;
        while (near.pop()) |at| for (project.importsOf(at)) |edge| {
            const named = !std.mem.endsWith(u8, edge.spelling, ".zig") and !std.mem.endsWith(u8, edge.spelling, ".zon");
            const to: u32 = @intCast(distance + @intFromBool(named));
            const target = &crossed[@backingInt(edge.target)];
            if (target.* <= to) continue;
            target.* = to;
            try (if (named) &far else &near).append(gpa, edge.target);
        };
        std.mem.swap(std.ArrayList(Project.FileId), &near, &far);
    }
    return crossed;
}

/// Where an entry of a package's `lint_rules`, read from the roots `from`, stands under
/// `definition`: 0 with the revision at its `root`, 1 and on with those of its `also`, in order,
/// and null where only a revision `definition` does not name declares both. An entry no root
/// declares the rule beside is no revision's, and stands with the first.
pub fn rank(gpa: std.mem.Allocator, project: *const Project, memo: *Memo, from: []const Project.FileId, definition: Inventory.Definition) binding.Error!?usize {
    const named = definition.declared orelse return null;
    var beside = false;
    var least: ?usize = null;
    for (from) |root| for ((try of(gpa, project, memo, root)).rule_table) |rule| {
        if (!std.mem.eql(u8, rule.id, definition.name)) continue;
        beside = true;
        const file = @backingInt(rule.file);
        const at = if (file == named.root) 0 else for (named.also, 1..) |revision, i| {
            if (file == revision.root) break i;
        } else continue;
        least = @min(least orelse at, at);
    };
    return if (beside) least else 0;
}

/// The module roots the program imports by a module's name (not a file's path), each once.
pub fn roots(gpa: std.mem.Allocator, project: *const Project) binding.Error![]const Project.FileId {
    var found: std.ArrayList(Project.FileId) = .empty;
    for (project.imports) |mapping| {
        if (std.mem.endsWith(u8, mapping.spelling, ".zig") or std.mem.endsWith(u8, mapping.spelling, ".zon")) continue;
        if (std.mem.findScalar(Project.FileId, found.items, mapping.target) != null) continue;
        try found.append(gpa, mapping.target);
    }
    return found.toOwnedSlice(gpa);
}

const Reader = struct {
    gpa: std.mem.Allocator,
    project: *const Project,
    memo: *Memo,
    package: Identity,
    /// Each `lint_rules` read, so an `.include` cycle or repeat is read once.
    seen: std.AutoHashMapUnmanaged(binding.Decl, void) = .empty,
    /// The part of the rules being read, which a problem found there records.
    part: Problem.Part = .version,
    problems: std.ArrayList(Problem) = .empty,
    /// The root's version, which every `.include` shares; 0 until the root's is read.
    version: u64 = 0,
    rule_table: std.ArrayList(Declared) = .empty,
    governance: std.ArrayList(Governance) = .empty,
    replacements: std.ArrayList(Replacement) = .empty,
    layouts: std.ArrayList(Layout) = .empty,
    /// Where each replacement and layout names its rule, and which part it is in, settled once
    /// every `.rules` is read.
    named_rules: std.ArrayList(struct { file: Project.FileId, node: Ast.Node.Index, id: []const u8, part: enum { replaces, layouts } }) = .empty,

    const Error = binding.Error;

    fn tree(r: *const Reader, file: Project.FileId) *const Ast {
        return &r.project.at(file).file.tree;
    }

    fn problem(r: *Reader, file: Project.FileId, node: Ast.Node.Index, why: Problem.Why) Error!void {
        try r.problems.append(r.gpa, .{ .file = file, .node = node, .why = why, .part = r.part });
    }

    /// Reads one `lint_rules` declaration, once.
    fn declaration(r: *Reader, decl: binding.Decl) Error!void {
        if ((try r.seen.getOrPut(r.gpa, decl)).found_existing) return;
        const record = r.project.at(decl.file).model.declarations[@backingInt(decl.index)];
        const t = r.tree(decl.file);
        const init = (t.fullVarDecl(record.node) orelse return r.problem(decl.file, record.node, .malformed)).ast.init_node.unwrap() orelse
            return r.problem(decl.file, record.node, .malformed);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, init) orelse return r.problem(decl.file, init, .malformed);
        // The version first: a root of another version is not read at all, nor an include of
        // a version other than its root's.
        var declared: u64 = 0;
        for (literal.ast.fields) |field| if (std.mem.eql(u8, fieldName(t, field), "version")) {
            if (t.nodeTag(field) == .number_literal) declared = std.fmt.parseInt(u64, t.tokenSlice(t.nodeMainToken(field)), 10) catch 0;
        };
        if (declared < oldest_version or declared > version) return r.problem(decl.file, init, .unknown_version);
        if (r.version == 0) r.version = declared;
        if (r.version != declared) return r.problem(decl.file, init, .unknown_version);
        return r.fields(decl.file, literal.ast.fields);
    }

    fn fields(r: *Reader, file: Project.FileId, all: []const Ast.Node.Index) Error!void {
        for (all) |field| {
            const name = fieldName(r.tree(file), field);
            if (std.mem.eql(u8, name, "version")) continue;
            if (std.mem.eql(u8, name, "include")) {
                try r.includes(file, field);
                continue;
            }
            const part = std.meta.stringToEnum(enum { rules, governed, replaces, layouts }, name) orelse {
                try r.problem(file, field, .unknown_field);
                continue;
            };
            // Version 3's own: a reader of version 2 alone would refuse it, so this one does.
            if (part == .layouts and r.version < 3) {
                try r.problem(file, field, .unknown_field);
                continue;
            }
            r.part = switch (part) {
                .rules => .rules,
                .governed => .governed,
                .replaces => .replaces,
                .layouts => .layouts,
            };
            defer r.part = .version;
            for (try r.list(file, field) orelse continue) |entry| switch (part) {
                .rules => try r.declaredRule(file, entry),
                .governed => try r.governedType(file, entry),
                .replaces => try r.replacement(file, entry),
                .layouts => try r.layout(file, entry),
            };
        }
    }

    const RuleField = enum { id, name, kind, reads, default, purpose };

    /// `.{ .id = .A007, .name = "...", .kind = .ban, .reads = .replaces, .default = true,
    /// .purpose = "..." }`, every field once. An entry with a problem is not registered.
    fn declaredRule(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!void {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse return r.problem(file, node, .malformed);
        const before = r.problems.items.len;
        var entry: Declared = .{ .id = "", .name = "", .kind = .ban, .reads = .replaces, .default = false, .purpose = "", .file = file, .node = node };
        var given: std.EnumSet(RuleField) = .empty;
        for (literal.ast.fields) |field| {
            const which = std.meta.stringToEnum(RuleField, fieldName(t, field)) orelse {
                try r.problem(file, field, .unknown_field);
                continue;
            };
            if (given.contains(which)) {
                try r.problem(file, field, .malformed);
                continue;
            }
            given.insert(which);
            switch (which) {
                .id => entry.id = try r.enumLiteral(file, field),
                .name => entry.name = try r.string(file, field),
                .kind => entry.kind = (try r.choice(Declared.Kind, file, field)) orelse continue,
                .reads => entry.reads = (try r.choice(Declared.Reads, file, field)) orelse continue,
                .default => entry.default = (try r.boolean(file, field)) orelse continue,
                .purpose => entry.purpose = try r.string(file, field),
            }
        }
        if (given.count() != std.enums.values(RuleField).len) try r.problem(file, node, .malformed);
        if (r.problems.items.len != before) return;
        // Version 3's own, and hygiene alone: a layout is a choice its author makes, so a site
        // glint does not know is never held to it, as a ban's is.
        if (entry.reads == .layouts and (r.version < 3 or entry.kind != .hygiene)) return r.problem(file, node, .malformed);
        for (r.rule_table.items) |earlier| if (std.mem.eql(u8, earlier.id, entry.id)) return r.problem(file, node, .duplicate_rule);
        try r.rule_table.append(r.gpa, entry);
    }

    /// `.{ .type = T, .internal = .{ .field, ... }, .exits = .{ .member, ... } }`, both lists
    /// optional (a type alone is governed for the cast and reflection ban): each name a member of
    /// at least one container `T` is, governed on each that has it; never a spelling at a use site.
    fn governedType(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!void {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse return r.problem(file, node, .malformed);
        var entry: Governance = .{ .type = .unresolved, .containers = &.{}, .internal = &.{}, .exits = &.{}, .file = file, .node = node };
        var type_node: ?Ast.Node.Index = null;
        var internal: ?Ast.Node.Index = null;
        var exits: ?Ast.Node.Index = null;
        for (literal.ast.fields) |field| {
            const name = fieldName(t, field);
            if (std.mem.eql(u8, name, "type")) {
                type_node = field;
            } else if (std.mem.eql(u8, name, "internal")) {
                internal = field;
            } else if (std.mem.eql(u8, name, "exits")) {
                exits = field;
            } else try r.problem(file, field, .unknown_field);
        }
        const written = type_node orelse return r.problem(file, node, .malformed);
        entry.type = try r.resolved(file, written, .own);
        if (entry.type.declaration()) |decl| {
            entry.containers = try r.containersOf(decl);
            if (entry.containers.len == 0) try r.problem(file, written, .malformed);
        }
        entry.internal = try r.namedMembers(file, internal, entry.containers, .field);
        entry.exits = try r.namedMembers(file, exits, entry.containers, .function);
        try r.governance.append(r.gpa, entry);
    }

    /// Each enum literal of the list at `node` as a member of each of `containers` that has it, of
    /// the kind asked: a type function's forms differ (SlotPool's keyed form holds fields its
    /// indexed one does not), so a name is governed on every form that has it, unresolved where
    /// none does, and malformed where one has it as another kind.
    fn namedMembers(r: *Reader, file: Project.FileId, node: ?Ast.Node.Index, containers: []const binding.Namespace, kind: enum { field, function }) Error![]const binding.Decl {
        var found: std.ArrayList(binding.Decl) = .empty;
        for (try r.list(file, node orelse return &.{}) orelse return &.{}) |each| {
            const raw = try r.enumLiteral(file, each);
            if (raw.len == 0) continue;
            const name = try binding.memberName(r.gpa, raw);
            // An internal field is named for its package (`aegis_material`): reading B reports a
            // reference that does not resolve where it spells an internal field's name, and a
            // name only the package writes is one no other code spells by accident.
            if (kind == .field and r.package.name.len != 0 and !(std.mem.startsWith(u8, name, r.package.name) and name.len > r.package.name.len and name[r.package.name.len] == '_')) {
                try r.problem(file, each, .internal_name);
                continue;
            }
            // A type that resolved to no container is its own problem, reported where it is written.
            if (containers.len == 0) continue;
            const before = found.items.len;
            for (containers) |container| {
                const decl = binding.member(r.project, container, name) orelse continue;
                const record = r.project.at(decl.file).model.declarations[@backingInt(decl.index)];
                const fits = switch (kind) {
                    .field => record.kind == .field,
                    .function => record.kind == .function,
                };
                if (!fits) {
                    found.shrinkRetainingCapacity(before);
                    try r.problem(file, each, .malformed);
                    break;
                }
                try found.append(r.gpa, decl);
            } else if (found.items.len == before) try r.problem(file, each, .unresolved);
        }
        return found.toOwnedSlice(r.gpa);
    }

    /// The containers a type declaration is: the type itself, or each one a type function
    /// returns (`binding.returned`), every part of a choice included. Empty where any part is
    /// none of these.
    fn containersOf(r: *Reader, decl: binding.Decl) Error![]const binding.Namespace {
        var found: std.ArrayList(binding.Namespace) = .empty;
        for (try r.holders(decl)) |each| if (!try r.namespaces(each, &found)) return &.{};
        return found.toOwnedSlice(r.gpa);
    }

    /// What a type declaration holds as a namespace: a `const`'s value, or each value a type
    /// function returns.
    fn holders(r: *Reader, decl: binding.Decl) Error![]const binding.Holder {
        const record = r.project.at(decl.file).model.declarations[@backingInt(decl.index)];
        if (record.kind == .function) return binding.returned(r.gpa, r.project, decl);
        return r.gpa.dupe(binding.Holder, &.{try binding.declared(r.gpa, r.project, decl)});
    }

    /// Adds each namespace `holder` is, each part of a choice; false where a part is none.
    fn namespaces(r: *Reader, holder: binding.Holder, found: *std.ArrayList(binding.Namespace)) Error!bool {
        switch (holder) {
            .namespace => |one| try found.append(r.gpa, one),
            .choice => |parts| for (parts) |part| if (!try r.namespaces(part, found)) return false,
            .typed, .none, .unknown => return false,
        }
        return true;
    }

    /// `.{ .rule = .A0xx, <one target>, .held = .field, .with = D | .{ D, ... }, .why = "...",
    /// .door = .{ ... } }`; the target one of `.decl`, `.members` (with `.except`), `.field`,
    /// `.builtin` and `.symbol`.
    fn replacement(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!void {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse return r.problem(file, node, .malformed);
        var entry: Replacement = .{ .rule = "", .target = .unresolved, .file = file, .node = node };
        var rule_node: ?Ast.Node.Index = null;
        var targets: usize = 0;
        var members: ?Ast.Node.Index = null;
        var except: ?Ast.Node.Index = null;
        var held: ?Ast.Node.Index = null;
        var drop_in: ?Ast.Node.Index = null;
        for (literal.ast.fields) |field| {
            const name = fieldName(t, field);
            if (std.mem.eql(u8, name, "rule")) {
                entry.rule = try r.enumLiteral(file, field);
                rule_node = field;
            } else if (std.mem.eql(u8, name, "decl")) {
                targets += 1;
                entry.target = try r.declTarget(file, field);
            } else if (std.mem.eql(u8, name, "members")) {
                targets += 1;
                members = field;
            } else if (std.mem.eql(u8, name, "except")) {
                except = field;
            } else if (std.mem.eql(u8, name, "field")) {
                targets += 1;
                entry.target = try r.fieldTarget(file, field);
            } else if (std.mem.eql(u8, name, "builtin")) {
                targets += 1;
                entry.target = try r.builtinTarget(file, field);
            } else if (std.mem.eql(u8, name, "symbol")) {
                targets += 1;
                const symbol = try r.string(file, field);
                entry.target = if (symbol.len == 0) .unresolved else .{ .symbol = symbol };
            } else if (std.mem.eql(u8, name, "held")) {
                held = field;
            } else if (std.mem.eql(u8, name, "drop_in")) {
                drop_in = field;
            } else if (std.mem.eql(u8, name, "with")) {
                entry.with = try r.references(file, field);
            } else if (std.mem.eql(u8, name, "why")) {
                entry.why = try r.string(file, field);
            } else if (std.mem.eql(u8, name, "door")) {
                var doors: std.ArrayList(Reference) = .empty;
                for (try r.list(file, field) orelse continue) |each| try doors.append(r.gpa, try r.resolved(file, each, .own));
                entry.door = try doors.toOwnedSlice(r.gpa);
            } else try r.problem(file, field, .unknown_field);
        }
        // One target, the rule, an answer and why.
        if (targets != 1 or rule_node == null or entry.with.len == 0 or entry.why.len == 0) return r.problem(file, node, .malformed);
        if (members) |at| {
            entry.target = try r.membersTarget(file, at, except);
        } else if (except) |at| return r.problem(file, at, .malformed);
        if (held) |at| {
            const said = try r.enumLiteral(file, at);
            if (said.len == 0) return;
            if (!std.mem.eql(u8, said, "field") or entry.target != .decl) return r.problem(file, at, .malformed);
            entry.held = true;
        }
        if (drop_in) |at| entry.drop_in = try r.dropIn(file, at, entry);
        try r.named_rules.append(r.gpa, .{ .file = file, .node = rule_node.?, .id = entry.rule, .part = .replaces });
        try r.replacements.append(r.gpa, entry);
    }

    const LayoutField = enum { rule, layout, keys, with, why };

    /// `.{ .rule = .A0xx, .layout = .freed_each | .keyed_by | .issued_keys, .keys = .{ ... },
    /// .with = D | .{ D, ... }, .why = "..." }`, `.keys` with `.keyed_by` alone. An entry with a
    /// problem is not read.
    fn layout(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!void {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse return r.problem(file, node, .malformed);
        const before = r.problems.items.len;
        var entry: Layout = .{ .rule = "", .form = .freed_each, .with = &.{}, .why = "", .file = file, .node = node };
        var rule_node: ?Ast.Node.Index = null;
        var form: ?std.meta.Tag(Layout.Form) = null;
        var keys: ?Ast.Node.Index = null;
        for (literal.ast.fields) |field| {
            const which = std.meta.stringToEnum(LayoutField, fieldName(t, field)) orelse {
                try r.problem(file, field, .unknown_field);
                continue;
            };
            switch (which) {
                .rule => {
                    entry.rule = try r.enumLiteral(file, field);
                    rule_node = field;
                },
                .layout => form = try r.choice(std.meta.Tag(Layout.Form), file, field),
                .keys => keys = field,
                .with => entry.with = try r.references(file, field),
                .why => entry.why = try r.string(file, field),
            }
        }
        if (r.problems.items.len != before) return;
        // The rule, the layout, an answer and why; and the keys of a layout read by them.
        const named = rule_node orelse return r.problem(file, node, .malformed);
        const given = form orelse return r.problem(file, node, .malformed);
        if (entry.with.len == 0 or entry.why.len == 0) return r.problem(file, node, .malformed);
        if ((given == .keyed_by) != (keys != null)) return r.problem(file, keys orelse node, .malformed);
        entry.form = switch (given) {
            .freed_each => .freed_each,
            .issued_keys => .issued_keys,
            .keyed_by => .{ .keyed_by = try r.keyTypes(file, keys.?) },
        };
        if (r.problems.items.len != before) return;
        try r.named_rules.append(r.gpa, .{ .file = file, .node = named, .id = entry.rule, .part = .layouts });
        try r.layouts.append(r.gpa, entry);
    }

    /// `.keys = .{ D, .{ .generic = F, .member = .Key }, ... }`: the package's key types, each
    /// where its aliases end. A type function's forms may differ (a pool with a generation gives a
    /// key, one without gives none), so a member is that of every form that has it, as a governed
    /// name is (`namedMembers`).
    fn keyTypes(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error![]const binding.Decl {
        const all = (try r.list(file, node)) orelse return &.{};
        if (all.len == 0) try r.problem(file, node, .malformed);
        var found: std.ArrayList(binding.Decl) = .empty;
        for (all) |each| {
            const made = switch (try r.memberOf(file, each)) {
                .member => |made| made,
                .not => {
                    if ((try r.resolved(file, each, .own)).declaration()) |decl| try found.append(r.gpa, decl);
                    continue;
                },
                .unresolved => {
                    try r.problem(file, each, .unresolved);
                    continue;
                },
            };
            var forms: usize = 0;
            for (try r.containersOf(made.function)) |container| {
                const decl = binding.member(r.project, container, made.name) orelse continue;
                forms += 1;
                const end = (try r.originOf(file, each, decl)) orelse break;
                if (!try r.belongs(end, .own)) {
                    try r.problem(file, each, .foreign);
                    break;
                }
                try found.append(r.gpa, end);
            }
            if (forms == 0) try r.problem(file, each, .unresolved);
        }
        return found.toOwnedSlice(r.gpa);
    }

    /// Each replacement's and layout's rule, once every `.rules` the root includes is read: one
    /// the package declares, to read that part.
    fn settleRules(r: *Reader) Error!void {
        defer r.part = .version;
        for (r.named_rules.items) |named| {
            const reads: Declared.Reads = switch (named.part) {
                .replaces => .replaces,
                .layouts => .layouts,
            };
            for (r.rule_table.items) |declared| {
                if (std.mem.eql(u8, declared.id, named.id) and declared.reads == reads) break;
            } else {
                r.part = switch (named.part) {
                    .replaces => .replaces,
                    .layouts => .layouts,
                };
                try r.problem(named.file, named.node, .unknown_rule);
            }
        }
    }

    /// `.decl = D`: a declaration of std's or the package's own, through aliases; a std member
    /// each target declares in a holder of its own, in each holder.
    fn declTarget(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!Replacement.Form {
        const found = try r.resolved(file, node, .std_or_own);
        return switch (found) {
            .decl => |one| .{ .decl = try r.gpa.dupe(binding.Decl, &.{one}) },
            .each_target => |all| .{ .decl = all },
            .unresolved, .foreign => .unresolved,
        };
    }

    /// `.members = C, .except = .{ D, ... }`: each function declared directly in `C`, so one a
    /// later Zig adds is in it; an exception that is no such function is unresolved.
    fn membersTarget(r: *Reader, file: Project.FileId, node: Ast.Node.Index, except: ?Ast.Node.Index) Error!Replacement.Form {
        const decl = (try r.resolved(file, node, .std_or_own)).declaration() orelse return .unresolved;
        const container = (try r.containerOf(decl)) orelse {
            try r.problem(file, node, .malformed);
            return .unresolved;
        };
        var all: std.ArrayList(binding.Decl) = .empty;
        for (r.project.at(container.file).model.declarations, 0..) |one, i| {
            if (one.kind == .function and one.scope == container.scope) try all.append(r.gpa, .{ .file = container.file, .index = @fromBackingInt(@intCast(i)) });
        }
        for (try r.list(file, except orelse return .{ .members = all.items }) orelse &.{}) |each| {
            const left = (try r.resolved(file, each, .std_or_own)).declaration() orelse continue;
            for (all.items, 0..) |one, i| {
                if (std.meta.eql(one, left)) {
                    _ = all.orderedRemove(i);
                    break;
                }
            } else try r.problem(file, each, .unresolved);
        }
        return .{ .members = all.items };
    }

    /// `.field = .{ .type = T, .name = .f }`: the field `f` declares in `T`.
    fn fieldTarget(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!Replacement.Form {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse {
            try r.problem(file, node, .malformed);
            return .unresolved;
        };
        var holder: ?Ast.Node.Index = null;
        var name: ?Ast.Node.Index = null;
        for (literal.ast.fields) |field| {
            const given = fieldName(t, field);
            if (std.mem.eql(u8, given, "type")) {
                holder = field;
            } else if (std.mem.eql(u8, given, "name")) {
                name = field;
            } else try r.problem(file, field, .unknown_field);
        }
        if (holder == null or name == null) {
            try r.problem(file, node, .malformed);
            return .unresolved;
        }
        const raw = try r.enumLiteral(file, name.?);
        const decl = (try r.resolved(file, holder.?, .std_or_own)).declaration() orelse return .unresolved;
        if (raw.len == 0) return .unresolved;
        const container = (try r.containerOf(decl)) orelse {
            try r.problem(file, holder.?, .malformed);
            return .unresolved;
        };
        const found = binding.member(r.project, container, try binding.memberName(r.gpa, raw)) orelse {
            try r.problem(file, name.?, .unresolved);
            return .unresolved;
        };
        if (r.project.at(found.file).model.declarations[@backingInt(found.index)].kind != .field) {
            try r.problem(file, name.?, .malformed);
            return .unresolved;
        }
        return .{ .field = found };
    }

    /// `.builtin = .@"@name"`: one the language has (`std.zig.BuiltinFn.list`).
    fn builtinTarget(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!Replacement.Form {
        const raw = try r.enumLiteral(file, node);
        if (raw.len == 0) return .unresolved;
        const name = try binding.memberName(r.gpa, raw);
        if (!std.zig.BuiltinFn.list.has(name)) {
            try r.problem(file, node, .unknown_builtin);
            return .unresolved;
        }
        return .{ .builtin = name };
    }

    /// `.drop_in = D`: one of the entry's `.with`, a function whose parameters are its one
    /// target function's, each type as written, and then at most one `comptime` `[]const u8`.
    /// Anything else is malformed: no fix is made from a guess at how the answer is called.
    fn dropIn(r: *Reader, file: Project.FileId, node: Ast.Node.Index, entry: Replacement) Error!?Replacement.DropIn {
        const answer = (try r.resolved(file, node, .own)).declaration() orelse return null;
        const listed = for (entry.with) |each| {
            if (each.declaration()) |decl| if (std.meta.eql(decl, answer)) break true;
        } else false;
        const targets = if (entry.target == .decl and !entry.held) entry.target.decl else &.{};
        if (!listed or targets.len != 1) {
            try r.problem(file, node, .malformed);
            return null;
        }
        var target_buffer: [1]Ast.Node.Index = undefined;
        var answer_buffer: [1]Ast.Node.Index = undefined;
        const target = r.functionProto(targets[0], &target_buffer);
        const made = r.functionProto(answer, &answer_buffer);
        if (target == null or made == null) {
            try r.problem(file, node, .malformed);
            return null;
        }
        const target_tree = r.tree(targets[0].file);
        const answer_tree = r.tree(answer.file);
        var target_params = target.?.iterate(target_tree);
        var answer_params = made.?.iterate(answer_tree);
        while (target_params.next()) |want| {
            const have = answer_params.next() orelse break;
            if (!sameType(target_tree, want, answer_tree, have)) break;
        } else {
            const extra = answer_params.next() orelse return .{ .answer = answer, .message = false };
            const comptime_param = if (extra.comptime_noalias) |token| answer_tree.tokenTag(token) == .keyword_comptime else false;
            const written = if (extra.type_expr) |type_expr| answer_tree.getNodeSource(type_expr) else "";
            if (comptime_param and answer_params.next() == null and spelledAlike(written, "[]const u8")) return .{ .answer = answer, .message = true };
        }
        try r.problem(file, node, .malformed);
        return null;
    }

    /// The prototype of the function `decl` declares, or null where it declares none.
    fn functionProto(r: *const Reader, decl: binding.Decl, buffer: *[1]Ast.Node.Index) ?Ast.full.FnProto {
        const record = r.project.at(decl.file).model.declarations[@backingInt(decl.index)];
        if (record.kind != .function) return null;
        return r.tree(decl.file).fullFnProto(buffer, record.node);
    }

    /// Whether two parameters are alike as written: both `comptime` or neither, the same type.
    fn sameType(a_tree: *const Ast, a: Ast.full.FnProto.Param, b_tree: *const Ast, b: Ast.full.FnProto.Param) bool {
        const a_comptime = if (a.comptime_noalias) |token| a_tree.tokenTag(token) == .keyword_comptime else false;
        const b_comptime = if (b.comptime_noalias) |token| b_tree.tokenTag(token) == .keyword_comptime else false;
        if (a_comptime != b_comptime or (a.anytype_ellipsis3 == null) != (b.anytype_ellipsis3 == null)) return false;
        const a_type = if (a.type_expr) |t| a_tree.getNodeSource(t) else "";
        const b_type = if (b.type_expr) |t| b_tree.getNodeSource(t) else "";
        return spelledAlike(a_type, b_type);
    }

    /// Two spellings alike but for white space.
    fn spelledAlike(a: []const u8, b: []const u8) bool {
        var i: usize = 0;
        var j: usize = 0;
        while (true) {
            while (i < a.len and std.ascii.isWhitespace(a[i])) i += 1;
            while (j < b.len and std.ascii.isWhitespace(b[j])) j += 1;
            if (i == a.len or j == b.len) return i == a.len and j == b.len;
            if (a[i] != b[j]) return false;
            i += 1;
            j += 1;
        }
    }

    /// `.with = D` or `.with = .{ D, ... }`: the package's answers.
    fn references(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error![]const Reference {
        var buffer: [2]Ast.Node.Index = undefined;
        const array = r.tree(file).fullArrayInit(&buffer, node) orelse return r.gpa.dupe(Reference, &.{try r.resolved(file, node, .own)});
        var found: std.ArrayList(Reference) = .empty;
        for (array.ast.elements) |each| try found.append(r.gpa, try r.resolved(file, each, .own));
        return found.toOwnedSlice(r.gpa);
    }

    /// A reference (`reference`) through declaration aliases to the declaration it ends at
    /// (`binding.origin`): one a cycle or a computed alias leaves unknown is unresolved.
    fn resolved(r: *Reader, file: Project.FileId, node: Ast.Node.Index, whose: Whose) Error!Reference {
        const found = try r.reference(file, node, whose);
        switch (found) {
            .decl => |decl| return .{ .decl = (try r.originOf(file, node, decl)) orelse return .unresolved },
            .each_target => |all| {
                const ends = try r.gpa.alloc(binding.Decl, all.len);
                for (all, ends) |one, *end| end.* = (try r.originOf(file, node, one)) orelse return .unresolved;
                return .{ .each_target = ends };
            },
            .unresolved, .foreign => return found,
        }
    }

    fn originOf(r: *Reader, file: Project.FileId, node: Ast.Node.Index, decl: binding.Decl) Error!?binding.Decl {
        return switch (try binding.origin(r.gpa, r.project, decl)) {
            .decl => |end| end,
            .none, .unknown => {
                try r.problem(file, node, .unresolved);
                return null;
            },
        };
    }

    /// An enum literal naming one of `E`'s tags; null, a problem, for anything else.
    fn choice(r: *Reader, comptime E: type, file: Project.FileId, node: Ast.Node.Index) Error!?E {
        const name = try r.enumLiteral(file, node);
        if (name.len == 0) return null;
        return std.meta.stringToEnum(E, name) orelse {
            try r.problem(file, node, .malformed);
            return null;
        };
    }

    /// `true` or `false`; null, a problem, for anything else.
    fn boolean(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!?bool {
        const t = r.tree(file);
        if (t.nodeTag(node) == .identifier) {
            const name = t.tokenSlice(t.nodeMainToken(node));
            if (std.mem.eql(u8, name, "true")) return true;
            if (std.mem.eql(u8, name, "false")) return false;
        }
        try r.problem(file, node, .malformed);
        return null;
    }

    /// `.include = .{ sync.lint_rules, ... }`: each by its declaration.
    fn includes(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!void {
        for (try r.list(file, node) orelse return) |each| switch (try binding.definition(r.gpa, r.project, file, each)) {
            .decl => |decl| {
                const named = r.project.at(decl.file).model.declarations[@backingInt(decl.index)];
                if (!std.mem.eql(u8, named.name, "lint_rules")) {
                    try r.problem(file, each, .malformed);
                    continue;
                }
                if (!Identity.of(r.project, decl.file).eql(r.package)) {
                    try r.problem(file, each, .foreign);
                    continue;
                }
                try r.declaration(decl);
            },
            .none, .typed, .unknown => try r.problem(file, each, .unresolved),
        };
    }

    /// The container a type declaration names: the type itself, or the one a type function
    /// returns, where every part of a choice names that one. Null where it resolves to neither,
    /// or a choice names different ones.
    fn containerOf(r: *Reader, decl: binding.Decl) Error!?binding.Namespace {
        const all = try r.containersOf(decl);
        if (all.len == 0) return null;
        for (all[1..]) |one| if (!std.meta.eql(one, all[0])) return null;
        return all[0];
    }

    /// A reference: an expression naming a declaration, or `.{ .generic = F, .member = .m }`,
    /// the member `m` of the container the type function `F` returns, resolved there once.
    /// `.std` must name one of std's; any other, one of the declaring package's.
    fn reference(r: *Reader, file: Project.FileId, node: Ast.Node.Index, whose: Whose) Error!Reference {
        if (whose != .own) if (try r.targetMember(file, node, whose)) |each| return each;
        const found: binding.Decl = switch (try r.generic(file, node)) {
            .decl => |decl| decl,
            .unresolved => {
                try r.problem(file, node, .unresolved);
                return .unresolved;
            },
            .not => switch (try binding.definition(r.gpa, r.project, file, node)) {
                .decl => |decl| decl,
                .none, .typed, .unknown => {
                    try r.problem(file, node, .unresolved);
                    return .unresolved;
                },
            },
        };
        if (!try r.belongs(found, whose)) {
            try r.problem(file, node, .foreign);
            return .{ .foreign = found };
        }
        return .{ .decl = found };
    }

    /// Whose declarations a reference may name: std's, the declaring package's, or either.
    const Whose = enum { std, own, std_or_own };

    fn belongs(r: *Reader, decl: binding.Decl, whose: Whose) Error!bool {
        const own = Identity.of(r.project, decl.file).eql(r.package);
        return switch (whose) {
            .std => try r.standard(decl.file),
            .own => own,
            .std_or_own => own or try r.standard(decl.file),
        };
    }

    /// Whether `file` is one of std's: a file std's import reaches (`binding.stdFiles`).
    fn standard(r: *Reader, file: Project.FileId) Error!bool {
        if (r.memo.std_files == null) r.memo.std_files = try binding.stdFiles(r.gpa, r.project);
        return r.memo.std_files.?.contains(@backingInt(file));
    }

    /// What `node` names where it is a member of a choice of holders, as std's per-target
    /// constants are: the name's declaration in each part that declares it. A target whose
    /// holder has no such name (`void`, a struct without it) has nothing to replace; a part that
    /// does not resolve, or a name no part declares, leaves it unresolved. Null where `node` is
    /// no member of a choice.
    fn targetMember(r: *Reader, file: Project.FileId, node: Ast.Node.Index, whose: Whose) Error!?Reference {
        const t = r.tree(file);
        if (t.nodeTag(node) != .field_access) return null;
        const holder_node, const name_token = t.nodeData(node).node_and_token;
        const parts = switch (try binding.holder(r.gpa, r.project, file, holder_node)) {
            .choice => |parts| parts,
            else => return null,
        };
        const name = try binding.memberName(r.gpa, t.tokenSlice(name_token));
        var found: std.ArrayList(binding.Decl) = .empty;
        for (parts) |part| switch (part) {
            .namespace => |container| if (binding.member(r.project, container, name)) |decl| {
                if (!try r.belongs(decl, whose)) {
                    try r.problem(file, node, .foreign);
                    return .{ .foreign = decl };
                }
                for (found.items) |known| {
                    if (std.meta.eql(known, decl)) break;
                } else try found.append(r.gpa, decl);
            },
            .typed, .unknown => {
                try r.problem(file, node, .unresolved);
                return .unresolved;
            },
            .none => {},
            .choice => unreachable, // unreachable: a choice's parts are never choices
        };
        if (found.items.len == 0) {
            try r.problem(file, node, .unresolved);
            return .unresolved;
        }
        return .{ .each_target = found.items };
    }

    /// What a `.{ .generic = F, .member = .m }` names: the member `m` of the container the type
    /// function `F` returns; `.not` where `node` is no such literal.
    fn generic(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!union(enum) { not, decl: binding.Decl, unresolved } {
        const made = switch (try r.memberOf(file, node)) {
            .not => return .not,
            .unresolved => return .unresolved,
            .member => |made| made,
        };
        // A type function returning one container per build is no one container to read a
        // member of.
        const container = (try r.containerOf(made.function)) orelse return .unresolved;
        return if (binding.member(r.project, container, made.name)) |decl| .{ .decl = decl } else .unresolved;
    }

    /// The type function and the member's name a `.{ .generic = F, .member = .m }` is written
    /// with; `.not` where `node` is no such literal.
    fn memberOf(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!union(enum) { not, unresolved, member: struct { function: binding.Decl, name: []const u8 } } {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        const literal = t.fullStructInit(&buffer, node) orelse return .not;
        var function: ?Ast.Node.Index = null;
        var member: ?[]const u8 = null;
        for (literal.ast.fields) |field| {
            const name = fieldName(t, field);
            if (std.mem.eql(u8, name, "generic")) {
                function = field;
            } else if (std.mem.eql(u8, name, "member") and t.nodeTag(field) == .enum_literal) {
                member = t.tokenSlice(t.nodeMainToken(field));
            } else return .not;
        }
        const name = member orelse return .not;
        const named = switch (try binding.definition(r.gpa, r.project, file, function orelse return .not)) {
            .decl => |decl| decl,
            .none, .typed, .unknown => return .unresolved,
        };
        // Through aliases to the type function (`pub const Guarded = sync.Guarded;`).
        return switch (try binding.origin(r.gpa, r.project, named)) {
            .decl => |decl| .{ .member = .{ .function = decl, .name = name } },
            .none, .unknown => .unresolved,
        };
    }

    /// The elements of a list literal (`.{ a, b }`, `.{}`), or null, a problem, for anything else.
    fn list(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error!?[]const Ast.Node.Index {
        const t = r.tree(file);
        var buffer: [2]Ast.Node.Index = undefined;
        if (t.fullArrayInit(&buffer, node)) |array| return try r.gpa.dupe(Ast.Node.Index, array.ast.elements);
        if (t.fullStructInit(&buffer, node)) |empty| if (empty.ast.fields.len == 0) return &.{};
        try r.problem(file, node, .malformed);
        return null;
    }

    fn string(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error![]const u8 {
        const t = r.tree(file);
        if (t.nodeTag(node) != .string_literal) {
            try r.problem(file, node, .malformed);
            return "";
        }
        const quoted = t.tokenSlice(t.nodeMainToken(node));
        return quoted[1 .. quoted.len - 1];
    }

    fn enumLiteral(r: *Reader, file: Project.FileId, node: Ast.Node.Index) Error![]const u8 {
        const t = r.tree(file);
        if (t.nodeTag(node) != .enum_literal) {
            try r.problem(file, node, .malformed);
            return "";
        }
        return t.tokenSlice(t.nodeMainToken(node));
    }
};

/// The name a struct literal's field initializer is given: `.name = value`.
fn fieldName(t: *const Ast, init: Ast.Node.Index) []const u8 {
    return t.tokenSlice(t.firstToken(init) - 2);
}

const Fixture = struct {
    project: Project,
    arena: std.heap.ArenaAllocator,
    memo: Memo = .{},

    fn init(f: *Fixture, inputs: []const Project.Input, imports: []const Project.Import) !void {
        f.project = try Project.init(std.testing.allocator, inputs, imports, .{});
        f.arena = .init(std.testing.allocator);
        f.memo = .{};
    }

    fn deinit(f: *Fixture) void {
        f.arena.deinit();
        f.project.deinit();
    }

    fn name(f: *Fixture, reference: Reference) []const u8 {
        return f.declName(reference.declaration() orelse return "");
    }

    fn declName(f: *Fixture, decl: binding.Decl) []const u8 {
        return f.project.at(decl.file).model.declarations[@backingInt(decl.index)].name;
    }
};

const fake_std_v2 =
    \\pub const Io = struct {
    \\    pub const Mutex = struct { state: u32 };
    \\    pub const Reader = struct {
    \\        buffer: []u8,
    \\        pub fn fixed() void {}
    \\        pub fn take() void {}
    \\        pub fn peek() void {}
    \\    };
    \\};
    \\pub const debug = struct {
    \\    pub fn assert(ok: bool) void { _ = ok; }
    \\};
    \\
;

test "a version 2 root is read by declaration: its rules, a type function governed in its instances, and each replacement's target, answers and door, an include's entries first" {
    var f: Fixture = undefined;
    try f.init(&.{
        .{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .bytes =
        \\const std = @import("std");
        \\const own = @import("own.zig");
        \\pub fn Guarded(comptime T: type) type {
        \\    return struct {
        \\        pkg_value: T,
        \\        pub fn acquire(g: *@This()) void {
        \\            _ = g;
        \\        }
        \\        pub fn raw(g: *@This()) T {
        \\            return g.pkg_value;
        \\        }
        \\    };
        \\}
        \\pub const Atomic = struct { cell: u32 };
        \\pub fn syncFile() void {}
        \\pub const lint_rules = .{
        \\    .version = 2,
        \\    .include = .{own.lint_rules},
        \\    .rules = .{
        \\        .{ .id = .X001, .name = "governed", .kind = .ban, .reads = .governed, .default = true, .purpose = "internal fields" },
        \\        .{ .id = .X002, .name = "replaced", .kind = .ban, .reads = .replaces, .default = false, .purpose = "std's raw forms" },
        \\    },
        \\    .governed = .{.{ .type = Guarded, .internal = .{.pkg_value}, .exits = .{.raw} }},
        \\    .replaces = .{
        \\        .{ .rule = .X002, .decl = std.Io.Mutex, .held = .field, .with = .{ Atomic, .{ .generic = Guarded, .member = .acquire } }, .why = "a lock with its data" },
        \\        .{ .rule = .X002, .members = std.Io.Reader, .except = .{std.Io.Reader.fixed}, .with = own.readUntrusted, .why = "input", .door = .{syncFile} },
        \\        .{ .rule = .X002, .field = .{ .type = std.Io.Reader, .name = .buffer }, .with = own.readUntrusted, .why = "input" },
        \\        .{ .rule = .X002, .builtin = .@"@atomicLoad", .with = Atomic, .why = "one cell" },
        \\        .{ .rule = .X002, .symbol = "fsync", .with = syncFile, .why = "durable" },
        \\    },
        \\};
        },
        .{ .name = "pkg/own.zig", .package = "pkg", .fingerprint = 7, .bytes =
        \\pub fn readFile() void {}
        \\pub fn readUntrusted() void {}
        \\pub const lint_rules = .{ .version = 2, .replaces = .{.{ .rule = .X002, .decl = readFile, .with = readUntrusted, .why = "its result is input" }} };
        },
        .{ .name = "std", .bytes = fake_std_v2, .selected = false },
    }, &.{
        .{ .from = 0, .spelling = "std", .target = 2 },
        .{ .from = 0, .spelling = "own.zig", .target = 1 },
    });
    defer f.deinit();
    const rules = try of(f.arena.allocator(), &f.project, &f.memo, f.project.sources[0].id);
    try std.testing.expectEqual(@as(usize, 0), rules.problems.len);
    try std.testing.expectEqual(@as(u64, 2), rules.version);
    try std.testing.expectEqual(@as(usize, 2), rules.rule_table.len);
    try std.testing.expectEqualStrings("X001", rules.rule_table[0].id);
    try std.testing.expectEqual(Declared.Reads.governed, rules.rule_table[0].reads);
    try std.testing.expect(rules.rule_table[0].default and !rules.rule_table[1].default);
    // The type function's instances: the container it returns, its members found there.
    try std.testing.expectEqual(@as(usize, 1), rules.governance.len);
    try std.testing.expectEqual(@as(usize, 1), rules.governance[0].containers.len);
    try std.testing.expectEqualStrings("pkg_value", f.declName(rules.governance[0].internal[0]));
    try std.testing.expectEqualStrings("raw", f.declName(rules.governance[0].exits[0]));
    // The include's entry first, its rule declared by the root.
    try std.testing.expectEqual(@as(usize, 6), rules.replacements.len);
    try std.testing.expectEqualStrings("readFile", f.declName(rules.replacements[0].declarations()[0]));
    const mutex = rules.replacements[1];
    try std.testing.expectEqualStrings("Mutex", f.declName(mutex.declarations()[0]));
    try std.testing.expect(mutex.held and mutex.door == null);
    try std.testing.expectEqualStrings("acquire", f.name(mutex.with[1]));
    // Every function declared in the container, less the exception.
    const reads = rules.replacements[2].declarations();
    try std.testing.expectEqual(@as(usize, 2), reads.len);
    try std.testing.expectEqualStrings("take", f.declName(reads[0]));
    try std.testing.expectEqualStrings("peek", f.declName(reads[1]));
    try std.testing.expectEqualStrings("syncFile", f.name(rules.replacements[2].door.?[0]));
    try std.testing.expectEqualStrings("buffer", f.declName(rules.replacements[3].target.field));
    try std.testing.expectEqualStrings("@atomicLoad", rules.replacements[4].target.builtin);
    try std.testing.expectEqualStrings("fsync", rules.replacements[5].target.symbol);
}

test "what a version 2 root cannot name is a problem where it is written, one each" {
    const head =
        \\const std = @import("std");
        \\pub const T = struct {
        \\    f: u8,
        \\    pub fn m() void {}
        \\};
        \\pub fn answer() void {}
        \\pub fn sure(ok: bool, comptime m: []const u8) void { _ = ok; _ = m; }
        \\pub fn loose(ok: bool, m: []const u8) void { _ = ok; _ = m; }
        \\
    ;
    const replaced = ".{ .id = .X002, .name = \"r\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"p\" }";
    const governed = ".{ .id = .X001, .name = \"g\", .kind = .ban, .reads = .governed, .default = true, .purpose = \"p\" }";
    for ([_]struct { []const u8, Problem.Why }{
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X009, .decl = std.Io.Mutex, .with = answer, .why = \"w\" }}", .unknown_rule },
        .{ ".rules = .{ " ++ replaced ++ ", " ++ governed ++ " }, .replaces = .{.{ .rule = .X001, .decl = std.Io.Mutex, .with = answer, .why = \"w\" }}", .unknown_rule },
        .{ ".rules = .{ " ++ replaced ++ ", " ++ replaced ++ " }", .duplicate_rule },
        .{ ".rules = .{.{ .id = .X003, .name = \"r\", .kind = .proof, .reads = .replaces, .default = true, .purpose = \"p\" }}", .malformed },
        .{ ".rules = .{.{ .id = .X003, .name = \"r\", .kind = .ban, .reads = .replaces, .purpose = \"p\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .builtin = .@\"@notABuiltin\", .with = answer, .why = \"w\" }}", .unknown_builtin },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.Io.Mutex, .symbol = \"x\", .with = answer, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .members = std.Io.Reader, .except = .{std.Io.Mutex}, .with = answer, .why = \"w\" }}", .unresolved },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.Io.Mutex, .except = .{std.Io.Mutex}, .with = answer, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .builtin = .@\"@atomicLoad\", .held = .field, .with = answer, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.Io.Mutex, .with = answer }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .field = .{ .type = std.Io.Reader, .name = .take }, .with = answer, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = answer, .drop_in = sure, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = .{ answer, loose }, .drop_in = loose, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = answer, .drop_in = answer, .why = \"w\" }}", .malformed },
        .{ ".rules = .{" ++ replaced ++ "}, .replaces = .{.{ .rule = .X002, .decl = std.Io.Mutex, .with = sure, .drop_in = sure, .why = \"w\" }}", .malformed },
        .{ ".governed = .{.{ .type = T, .internal = .{.pkg_g} }}", .unresolved },
        .{ ".governed = .{.{ .type = T, .internal = .{.g} }}", .internal_name },
        .{ ".governed = .{.{ .type = T, .exits = .{.f} }}", .malformed },
        .{ ".governed = .{.{ .internal = .{.pkg_f} }}", .malformed },
        .{ ".governed = .{.{ .type = std.Io.Mutex, .internal = .{.pkg_state} }}", .foreign },
        .{ ".roles = .{}", .unknown_field },
    }) |case| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ head, "pub const lint_rules = .{ .version = 2, ", case[0], " };\n" });
        defer std.testing.allocator.free(source);
        var f: Fixture = undefined;
        try f.init(&.{
            .{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .bytes = source },
            .{ .name = "std", .bytes = fake_std_v2, .selected = false },
        }, &.{.{ .from = 0, .spelling = "std", .target = 1 }});
        defer f.deinit();
        const rules = try of(f.arena.allocator(), &f.project, &f.memo, f.project.sources[0].id);
        std.testing.expectEqual(@as(usize, 1), rules.problems.len) catch |err| {
            std.debug.print("case: {s}\n", .{case[0]});
            return err;
        };
        try std.testing.expectEqual(case[1], rules.problems[0].why);
    }
}

test "a layout's keys are the member every form of a type function that has it declares, and what version 3 does not read of an entry is one problem" {
    const head =
        \\const std = @import("std");
        \\pub const Plain = struct { n: u32 };
        \\pub const Named = Plain;
        \\fn Keyed(comptime T: type) type {
        \\    return struct { value: T, pub const Key = struct { slot: u32, turn: u64 }; };
        \\}
        \\fn Indexed(comptime T: type) type {
        \\    return struct { value: T, pub const Handle = enum(u32) { _ }; };
        \\}
        \\pub fn Slots(comptime T: type, comptime keyed: bool) type {
        \\    return if (keyed) Keyed(T) else Indexed(T);
        \\}
        \\pub fn Dense(comptime T: type) type {
        \\    return struct { value: T, const Primary = Slots(u32, true); pub const Key = Primary.Key; };
        \\}
        \\
    ;
    const rule = ".rules = .{.{ .id = .X005, .name = \"n\", .kind = .hygiene, .reads = .layouts, .default = true, .purpose = \"p\" }}, ";
    const answer = ".with = Slots, .why = \"w\" }}";
    for ([_]struct { []const u8, []const u8, ?Problem.Why, usize }{
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .freed_each, " ++ answer, null, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .issued_keys, " ++ answer, null, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, .keys = .{ .{ .generic = Slots, .member = .Key }, Named }, " ++ answer, null, 2 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, .keys = .{.{ .generic = Dense, .member = .Key }}, " ++ answer, null, 1 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, .keys = .{.{ .generic = Slots, .member = .None }}, " ++ answer, .unresolved, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, .keys = .{std.Io.Mutex}, " ++ answer, .foreign, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, " ++ answer, .malformed, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .keyed_by, .keys = .{}, " ++ answer, .malformed, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .freed_each, .keys = .{Named}, " ++ answer, .malformed, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .scattered, " ++ answer, .malformed, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X005, .layout = .freed_each, .why = \"w\" }}", .malformed, 0 },
        .{ "3", rule ++ ".layouts = .{.{ .rule = .X006, .layout = .freed_each, " ++ answer, .unknown_rule, 0 },
        .{ "3", ".rules = .{.{ .id = .X005, .name = \"n\", .kind = .ban, .reads = .layouts, .default = true, .purpose = \"p\" }}", .malformed, 0 },
        .{ "2", ".rules = .{.{ .id = .X005, .name = \"n\", .kind = .hygiene, .reads = .layouts, .default = true, .purpose = \"p\" }}", .malformed, 0 },
        .{ "2", ".layouts = .{}", .unknown_field, 0 },
        .{ "4", ".layouts = .{}", .unknown_version, 0 },
    }) |case| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ head, "pub const lint_rules = .{ .version = ", case[0], ", ", case[1], " };\n" });
        defer std.testing.allocator.free(source);
        var f: Fixture = undefined;
        try f.init(&.{
            .{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .bytes = source },
            .{ .name = "std", .bytes = fake_std_v2, .selected = false },
        }, &.{.{ .from = 0, .spelling = "std", .target = 1 }});
        defer f.deinit();
        const rules = try of(f.arena.allocator(), &f.project, &f.memo, f.project.sources[0].id);
        errdefer std.debug.print("case: {s} {s}\n", .{ case[0], case[1] });
        try std.testing.expectEqual(@as(usize, if (case[2] == null) 0 else 1), rules.problems.len);
        if (case[2]) |why| {
            try std.testing.expectEqual(why, rules.problems[0].why);
            continue;
        }
        try std.testing.expectEqual(@as(usize, 1), rules.layouts.len);
        switch (rules.layouts[0].form) {
            .keyed_by => |keys| {
                try std.testing.expectEqual(case[3], keys.len);
                // The key itself, through the dense form's alias and the choice of forms.
                if (keys.len == 1) try std.testing.expectEqualStrings("Key", f.declName(keys[0])) else try std.testing.expectEqualStrings("Plain", f.declName(keys[1]));
            },
            .freed_each, .issued_keys => try std.testing.expectEqual(@as(usize, 0), case[3]),
        }
    }
}

test "a type function's governed name is one at least one of its forms has, governed on each that has it; a name on none is unresolved, one of another kind on any form malformed" {
    const head =
        \\fn Keyed(comptime T: type) type {
        \\    return struct { pkg_value: T, pkg_key: u32, pkg_mixed: u8 };
        \\}
        \\fn Indexed(comptime T: type) type {
        \\    return struct {
        \\        pkg_value: T,
        \\        pub fn pkg_mixed() void {}
        \\    };
        \\}
        \\pub fn Pool(comptime T: type, comptime keyed: bool) type {
        \\    return if (keyed) Keyed(T) else Indexed(T);
        \\}
        \\
    ;
    for ([_]struct { []const u8, ?Problem.Why, usize }{
        // pkg_value on both forms, pkg_key's field on the keyed one alone.
        .{ ".internal = .{ .pkg_value, .pkg_key }", null, 3 },
        .{ ".internal = .{ .pkg_value, .pkg_none }", .unresolved, 2 },
        // A field where a function is asked, on the one form that has it.
        .{ ".exits = .{.pkg_key}", .malformed, 0 },
        // A field on the keyed form, a function on the indexed one: another kind on a form that has it.
        .{ ".internal = .{.pkg_mixed}", .malformed, 0 },
    }) |case| {
        const source = try std.mem.concat(std.testing.allocator, u8, &.{ head, "pub const lint_rules = .{ .version = 2, .governed = .{.{ .type = Pool, ", case[0], " }} };\n" });
        defer std.testing.allocator.free(source);
        var f: Fixture = undefined;
        try f.init(&.{.{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .bytes = source }}, &.{});
        defer f.deinit();
        const rules = try of(f.arena.allocator(), &f.project, &f.memo, f.project.sources[0].id);
        errdefer std.debug.print("case: {s}\n", .{case[0]});
        try std.testing.expectEqual(@as(usize, if (case[1] == null) 0 else 1), rules.problems.len);
        if (case[1]) |why| try std.testing.expectEqual(why, rules.problems[0].why);
        try std.testing.expectEqual(@as(usize, 1), rules.governance.len);
        try std.testing.expectEqual(@as(usize, 2), rules.governance[0].containers.len);
        try std.testing.expectEqual(case[2], rules.governance[0].internal.len + rules.governance[0].exits.len);
    }
}

test "a drop-in answer is read with whether it takes the call's arguments as its message" {
    const source =
        \\const std = @import("std");
        \\pub fn sure(ok: bool, comptime m: []const u8) void { _ = ok; _ = m; }
        \\pub fn same(ok: bool) void { _ = ok; }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "r", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{
        \\    .{ .rule = .X002, .decl = std.debug.assert, .with = .{ same, sure }, .drop_in = sure, .why = "w" },
        \\    .{ .rule = .X002, .decl = std.debug.assert, .with = same, .drop_in = same, .why = "w" },
        \\    .{ .rule = .X002, .decl = std.debug.assert, .with = sure, .why = "w" },
        \\} };
        \\
    ;
    var f: Fixture = undefined;
    try f.init(&.{
        .{ .name = "pkg/root.zig", .package = "pkg", .fingerprint = 7, .bytes = source },
        .{ .name = "std", .bytes = fake_std_v2, .selected = false },
    }, &.{.{ .from = 0, .spelling = "std", .target = 1 }});
    defer f.deinit();
    const rules = try of(f.arena.allocator(), &f.project, &f.memo, f.project.sources[0].id);
    try std.testing.expectEqual(@as(usize, 0), rules.problems.len);
    try std.testing.expectEqual(@as(usize, 3), rules.replacements.len);
    try std.testing.expect(rules.replacements[0].drop_in.?.message);
    try std.testing.expect(!rules.replacements[1].drop_in.?.message);
    try std.testing.expectEqual(null, rules.replacements[2].drop_in);
}

test "the run's rule table: every package's declared rules once, ordered by id, given ids from the first package id; one id declared by two packages is refused" {
    const rule = ".{ .id = .ID, .name = \"n\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"p\" }";
    var f: Fixture = undefined;
    try f.init(&.{
        .{ .name = "a/root.zig", .package = "a", .fingerprint = 1, .bytes = "const inner = @import(\"inner.zig\");\npub const lint_rules = .{ .version = 2, .include = .{inner.lint_rules}, .rules = .{" ++ rule ++ "} };\n" },
        // Read from its own root and through the include: one rule.
        .{ .name = "a/inner.zig", .package = "a", .fingerprint = 1, .bytes = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .A002, .name = \"m\", .kind = .hygiene, .reads = .exits, .default = false, .purpose = \"q\" }} };\n" },
        .{ .name = "b/root.zig", .package = "b", .fingerprint = 2, .bytes = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .B001, .name = \"o\", .kind = .ban, .reads = .governed, .default = true, .purpose = \"r\" }} };\n" },
    }, &.{.{ .from = 0, .spelling = "inner.zig", .target = 1 }});
    defer f.deinit();
    // `.ID` stands in the first root for a rule whose id sorts last.
    const found = table(f.arena.allocator(), &f.project, &f.memo) catch |err| return err;
    try std.testing.expectEqual(@as(usize, 3), found.len);
    try std.testing.expectEqualStrings("A002", found[0].name);
    try std.testing.expectEqualStrings("B001", found[1].name);
    try std.testing.expectEqualStrings("ID", found[2].name);
    try std.testing.expectEqual(first_package_id, @backingInt(found[0].id));
    try std.testing.expectEqual(first_package_id + 2, @backingInt(found[2].id));
    try std.testing.expectEqualStrings("b", found[1].declared.?.package);
    try std.testing.expectEqual(Inventory.Reads.governed, found[1].declared.?.reads);
    try std.testing.expect(!found[0].declared.?.default);

    var twice: Fixture = undefined;
    try twice.init(&.{
        .{ .name = "a/root.zig", .package = "a", .fingerprint = 1, .bytes = "pub const lint_rules = .{ .version = 2, .rules = .{" ++ rule ++ "} };\n" },
        .{ .name = "b/root.zig", .package = "b", .fingerprint = 2, .bytes = "pub const lint_rules = .{ .version = 2, .rules = .{" ++ rule ++ "} };\n" },
    }, &.{});
    defer twice.deinit();
    try std.testing.expectError(error.DuplicateRule, table(twice.arena.allocator(), &twice.project, &twice.memo));
    const both = (try clash(twice.arena.allocator(), &twice.project, &twice.memo)).?;
    try std.testing.expectEqualStrings("ID", both.id);
    try std.testing.expectEqual(@as([2]Project.FileId, .{ twice.project.sources[0].id, twice.project.sources[1].id }), both.files);
    try std.testing.expectEqual(null, try clash(f.arena.allocator(), &f.project, &f.memo));
}

test "the run's rule table: an id two revisions of one package declare is one rule, as the revision nearest the linted files declares it; two files of no stated package are no revisions" {
    const old = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = \"n\", .kind = .hygiene, .reads = .exits, .default = false, .purpose = \"old\" }} };\n";
    const new = "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = \"n\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"new\" }} };\n";
    const imports: []const Project.Import = &.{
        .{ .from = 0, .spelling = "dep", .target = 1 },
        .{ .from = 0, .spelling = "part.zig", .target = 4 },
        .{ .from = 1, .spelling = "pkg", .target = 2 },
        .{ .from = 4, .spelling = "pkg", .target = 3 },
    };
    const app: Project.Input = .{ .name = "app.zig", .bytes = "pub const dep = @import(\"dep\");\npub const part = @import(\"part.zig\");\n" };
    const dep: Project.Input = .{ .name = "dep/root.zig", .package = "dep", .fingerprint = 3, .selected = false, .bytes = "pub const pkg = @import(\"pkg\");\n" };
    const part: Project.Input = .{ .name = "part.zig", .selected = false, .bytes = "pub const pkg = @import(\"pkg\");\n" };
    var f: Fixture = undefined;
    try f.init(&.{
        app,
        dep,
        .{ .name = "old/root.zig", .package = "pkg", .fingerprint = 7, .selected = false, .bytes = old },
        .{ .name = "new/root.zig", .package = "pkg", .fingerprint = 7, .selected = false, .bytes = new },
        part,
    }, imports);
    defer f.deinit();
    const found = try table(f.arena.allocator(), &f.project, &f.memo);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings("new", found[0].purpose);
    const declared = found[0].declared.?;
    try std.testing.expectEqual(Inventory.Kind.ban, declared.kind);
    try std.testing.expect(declared.default);
    try std.testing.expectEqual(@as(u32, 3), declared.root);
    try std.testing.expectEqualDeep(@as([]const Inventory.Definition.Declared.Revision, &.{.{ .root = 2, .reads = .exits }}), declared.also);
    try std.testing.expectEqual(null, try clash(f.arena.allocator(), &f.project, &f.memo));

    var unnamed: Fixture = undefined;
    try unnamed.init(&.{ app, dep, .{ .name = "old/root.zig", .selected = false, .bytes = old }, .{ .name = "new/root.zig", .selected = false, .bytes = new }, part }, imports);
    defer unnamed.deinit();
    try std.testing.expectError(error.DuplicateRule, table(unnamed.arena.allocator(), &unnamed.project, &unnamed.memo));
}
