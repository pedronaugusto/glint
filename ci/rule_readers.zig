//! RULE_READERS: a rule of glint's that reads a value, a write, a call or a type around the
//! shared queries (Typed.resolve, Typed.calls, Typed.pathOf, Governed), by a name it spells or
//! by the syntax it is written in, misses what the queries see: an alias, a per-build choice, a
//! value parenthesized or held in a local. glint's own lint runs it over its rule files; the
//! shared queries' files are where reading syntax belongs, and are not given to it.
//!
//! A spelling read is a call of std's `mem.eql`, `mem.startsWith`, `mem.endsWith` or `mem.find`
//! with a name a declaration may have (a string literal, a `const` holding one, an enum literal,
//! a capture of a list of them written in place). A shape read is a node's syntax tag, as std's
//! `Ast.nodeTag` gives it, compared with or switched on a tag that writes a value (`.deref`, a
//! literal, a call, an assignment, a type written in place); a name, a member access and
//! parentheses are the spelling binding reads, the AST's own job, and no read. Each callee is read by what
//! it resolves to, never by its spelling: one that may be std's function cannot be shown to be none: a finding.
const std = @import("std");
const glint = @import("glint");
const cli = glint.cli;
const tools = @import("tools");
const rule_readers: glint.Rule = @fromBackingInt(1000); // safe: this linter owns extension ID 1000, validated by glint.
pub const rules = ruled(&allowed) ++ tabled(&tables) ++ switched(&switches);
fn ruled(comptime list: []const Allowed) [1]glint.ProjectRule {
    return .{.{ .definition = .{ .id = rule_readers, .name = "RULE_READERS", .group = .family_policy, .purpose = "a rule reads values, writes, calls and types only through glint's shared queries" }, .check = struct {
        fn run(context: *glint.RuleContext) glint.RuleContext.Error!void {
            return check(context, list);
        }
    }.run }};
}

/// A function whose reads are syntactic by nature: its rule judges how code is written (a
/// style rule), not what it does, so it reads spelling or shape on purpose. `file` is the rule
/// file's path from glint's root, `function` the function by its name, inside the containers
/// that hold it (`Walk.frameAddress`). The guard reports none of its reads; an entry no read of its
/// file's is in is a finding itself, so the list holds only what is still read.
const Allowed = struct { file: []const u8, function: []const u8, reason: []const u8 };
/// The reads that stay syntactic, each with its reason. A session adds an entry for its rule
/// with the guard's owner.
const allowed = [_]Allowed{
    .{ .file = "src/Builtins.zig", .function = "unusedImports", .reason = "a member read is written `a.b` or `@field` (read apart by Typed.reflected); Typed.definition decides what each names" },
    .{ .file = "src/Builtins.zig", .function = "privateType", .reason = "Z012 judges a signature as written: a type written there is what callers must name; each name is decided by Typed.definition" },
    .{ .file = "src/Escapes.zig", .function = "Walk.frameAddress", .reason = "Zig makes a pointer into a frame only by `&` or slicing a local, as the statement writes it; the local's type is the compilation's (Walk.held)" },
    .{ .file = "src/Escapes.zig", .function = "Walk.holderOf", .reason = "the path of the place an address is taken of, as written; whether each holder on it is held by value is the compilation's (Walk.held)" },
    .{ .file = "src/Escapes.zig", .function = "Walk.outlives", .reason = "the place a statement stores into, as written: a container's variable or a path through a parameter, each named by the binder" },
    .{ .file = "src/BuildOption.zig", .function = "check", .reason = "a build script is the file Zig's build runner reads, named `build.zig`: a file's name, no declaration's" },
    .{ .file = "src/UndefinedConst.zig", .function = "readsValue", .reason = "what is written around a constant's name, as written: a `.len`, `&` or a slice of it reads no byte of it; the holder's type decides a `.len` (readsLength)" },
    .{ .file = "src/UndefinedConst.zig", .function = "typeHoldsBytes", .reason = "the type a constant's declaration writes, form by form (`[0]T`, `?T`, `E!T`): the compilation gives an array no length; each name in it is the binder's" },
    .{ .file = "src/Replaced.zig", .function = "tagTest", .reason = "a tag tested as written: an enum literal operand of `==` or `!=`, or a switch prong's item, compares the tag and reads no field" },
    .{ .file = "src/FieldNaming.zig", .function = "callable", .reason = "a field is named as a function where its written type is a function's prototype, a pointer to one or an optional of one: the naming rule judges the written declaration" },
    .{ .file = "src/FieldNaming.zig", .function = "holdsFunction", .reason = "a field's type read as its declaration writes it, through the constants that name it: a function type is a prototype wherever it is written" },
    .{ .file = "src/SameTypeIds.zig", .function = "identifies", .reason = "a name identifies by the word it is written with (`_id`, `parentID`): the rule judges names as written" },
    .{ .file = "src/UnwrapTrap.zig", .function = "check", .reason = "the unwrap ban reads the operation as spelled: `x.?`, `x orelse unreachable`, `if (x) |v| v else unreachable`" },
    .{ .file = "src/SameOperands.zig", .function = "check", .reason = "operands written token for token the same (`x == x`, `a = b; b = a`): the claim is the text as written" },
    .{ .file = "src/InexactFloat.zig", .function = "decimal", .reason = "a decimal literal's digits as written are what no float holds exactly" },
    .{ .file = "src/LargeStackArray.zig", .function = "arrayBytes", .reason = "the size the written `[N]T` states, N literal arithmetic and T a primitive of stated size; the compilation's array value carries no length" },
    .{ .file = "src/LeftoverDebugging.zig", .function = "appendLiteral", .reason = "P012 reads a `@panic` message as written: string literals joined by `++`" },
    .{ .file = "src/ExpectEqualOrder.zig", .function = "literal", .reason = "an argument written as a literal is the expected value: the claim is the call as written" },
    .{ .file = "src/ExpectComparison.zig", .function = "literal", .reason = "a side written as a value literal makes `expectEqual` compare as `==` does: the claim is the call as written" },
    .{ .file = "src/ExpectComparison.zig", .function = "nullable", .reason = "where the compilation gives a name no type, the `?T` its declaration writes: a primitive or a pointer, which no other declaration is" },
    .{ .file = "src/DeadErrdefer.zig", .function = "neverError", .reason = "a written return type no error union can be (`?T`, `[N]T`, a primitive): the claim is the signature as written" },
    .{ .file = "src/Written.zig", .function = "literalInteger", .reason = "an integer written as literal arithmetic, as the rules that read written sizes state it" },
    .{ .file = "src/Written.zig", .function = "steady", .reason = "each member and element an operand reads, as written: what holds it is told by its type (pointsAtVolatile)" },
    .{ .file = "src/Written.zig", .function = "writtenAt", .reason = "the type a declaration writes for a name, a member or an element: `volatile` is only written, no compiled type says it" },
    .{ .file = "src/LostUpdate.zig", .function = "read", .reason = "Z057 reads the left side as the statement writes it: a name, then field accesses, dereferences and indexes that run no code; no alias is followed" },
    .{ .file = "src/LostUpdate.zig", .function = "hands", .reason = "an argument hands the place as written: `&q` of the left side or a place it is written through, or the pointer the left side dereferences; no alias is followed" },
    .{ .file = "src/LostUpdate.zig", .function = "Place.throughPointer", .reason = "a dereference the left side writes on the way to the place handed; one its types alone show is not read" },
    .{ .file = "src/LostUpdate.zig", .function = "onlyReads", .reason = "a parameter's `const` is written on its pointer type, through one `?`: no compiled type says it" },
    .{ .file = "src/Forward.zig", .function = "readThrough", .reason = "how a forward's one-call body reads a parameter, as written: the fix writes that text in the call's place" },
    .{ .file = "src/Forward.zig", .function = "onSomeWays", .reason = "whether a forward's body evaluates a parameter on some of its ways only, as written: the fix writes an argument in its place" },
    .{ .file = "src/Forward.zig", .function = "ownType", .reason = "an argument's text the fix moves: a cast, a literal or a branch takes its type from the place it is written in" },
    .{ .file = "src/Forward.zig", .function = "Typing.same", .reason = "two signatures' types held against each other as written; what each name in them names is the binder's" },
    .{ .file = "src/Forward.zig", .function = "Typing.result", .reason = "a forward's result beside its replacement's, as the two signatures write them" },
    .{ .file = "src/Forward.zig", .function = "steady", .reason = "an argument's text the fix moves: a literal or a name no code writes is one value wherever it is read" },
    .{ .file = "src/Escapes.zig", .function = "Walk.stored", .reason = "P009 reports what one statement shows, as written: its store is an assignment or an `@atomicStore` through `&`; Typed.samePlace decides whether two write one place" },
    .{ .file = "src/Escapes.zig", .function = "Walk.entry", .reason = "the program's entry is the file's own `main` by its name, as Zig's start code finds it" },
};

/// VALUE_SWITCHES: a switch on a value the run resolved (`Typed.Value`) that names no `.alternatives`
/// prong, anywhere in glint. A choice of values is read part by part (Typed.valueParts, its
/// answers joined by Typed.Join): a switch that names some tags and sends the rest to a default reads a choice of
/// them, or a tag it does not name, as that default, which skips or clears it. A switch is found
/// by what its operand resolves to (Typed.Value's own declaration), never by the tags it names; one
/// whose operand does not resolve cannot be shown to be none: a finding.
/// A container as Typed names it: `Value.container`'s payload.
const ValueContainer = @FieldType(glint.Value, "container");
const value_switches: glint.Rule = @fromBackingInt(1002); // safe: this linter owns extension ID 1002, validated by glint.
fn switched(comptime list: []const Allowed) [1]glint.ProjectRule {
    return .{.{ .definition = .{ .id = value_switches, .name = "VALUE_SWITCHES", .group = .family_policy, .purpose = "glint reads a resolved value's choice of alternatives part by part, never through a default prong" }, .check = struct {
        fn run(context: *glint.RuleContext) glint.RuleContext.Error!void {
            return checkSwitches(context, list);
        }
    }.run }};
}

/// The switches still allowed, each by the function it is in: `pending: <owner>`, a site its
/// owner converts to Typed's part readers (the list only shrinks), or `conservative: <why>; row:
/// <test>`, a claim that its default is the safe answer for that function, proved by the row named.
const switches = [_]Allowed{};

fn checkSwitches(context: *glint.RuleContext, list: []const Allowed) glint.RuleContext.Error!void {
    const tree = try context.project.syntax(try context.source());
    const name = context.project.at(context.file).input.name;
    const value_type = (try valueType(context)) orelse return;
    var found: std.ArrayList(Found) = .empty;
    for (tree.nodes.items(.tag), 0..) |_, index| {
        const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(index));
        if (context.inTest(tree.nodeMainToken(node))) continue;
        const full = tree.fullSwitch(node) orelse continue;
        switch (try isValue(context, try context.resolveIn(context.file, full.ast.condition), value_type)) {
            .no => continue,
            .unknown => |why| try found.append(context.allocator, .{ .node = node, .what = .{ .unshown = why } }),
            .yes => if (!namesAlternatives(tree, full)) try found.append(context.allocator, .{ .node = node, .what = .{ .read = "a switch on a resolved value names no `.alternatives` prong: a choice of values, or a tag it does not name, falls to its default; read it part by part (Typed.valueParts, joined by Typed.Join), or allow it with the row that proves its default is the safe answer" } }),
        }
    }
    const used = try context.allocator.alloc(bool, list.len);
    @memset(used, false);
    sites: for (found.items) |each| {
        const function = try enclosing(context, tree, each.node);
        for (list, used) |entry, *use| if (inFile(name, entry.file) and std.mem.eql(u8, entry.function, function)) {
            use.* = true;
            continue :sites;
        };
        switch (each.what) {
            .read => |message| try context.at(value_switches, tree.nodeMainToken(each.node), message),
            .unshown => |why| try context.at(value_switches, tree.nodeMainToken(each.node), try context.allocator.print("cannot be shown to read no value of a rule's own ({t})", .{why})),
        }
    }
    for (list, used) |entry, use| if (inFile(name, entry.file) and !use) {
        try context.at(value_switches, 0, try context.allocator.print("the allowed switches of {s} ({s}) are none of this file's: remove the entry", .{ entry.function, entry.reason }));
    };
}

/// Typed.Value's container, by its declaration in the run's src/Typed.zig; null where the run
/// holds no such file (a project that is not glint).
fn valueType(context: *glint.RuleContext) glint.RuleContext.Error!?ValueContainer {
    for (context.project.sources) |*source| {
        if (!inFile(source.input.name, "src/Typed.zig")) continue;
        const decl = context.member(context.rootOf(source.id), "Value") orelse return null;
        return switch (try context.declaration(decl)) {
            .container => |container| container,
            else => null,
        };
    }
    return null;
}

/// Whether a resolved operand is a Typed.Value: an instance of its container, in each part of a
/// choice; not known where a part does not resolve.
fn isValue(context: *glint.RuleContext, value: glint.Value, value_type: ValueContainer) glint.RuleContext.Error!union(enum) { yes, no, unknown: glint.binding.Unknown } {
    _ = context;
    const each: []const glint.Value = if (value == .alternatives) value.alternatives else &.{value};
    var unknown: ?glint.binding.Unknown = null;
    for (each) |part| switch (part) {
        .instance => |container| if (container.file == value_type.file and container.scope == value_type.scope) return .yes,
        .unknown => |why| unknown = why,
        .alternatives => unreachable, // unreachable: choose never nests alternatives
        else => {},
    };
    return if (unknown) |why| .{ .unknown = why } else .no;
}

/// Whether a switch names `.alternatives` in a prong.
fn namesAlternatives(tree: *const std.zig.Ast, full: std.zig.Ast.full.Switch) bool {
    for (full.ast.cases) |case_node| {
        const case = tree.fullSwitchCase(case_node).?; // unreachable: a switch's cases are cases
        for (case.ast.values) |item| if (tree.nodeTag(item) == .enum_literal and std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(item)), "alternatives")) return true;
    }
    return false;
}

/// NAME_TABLES: a table keyed by text, anywhere in glint (the shared queries' files included). A
/// declaration found by its spelling in one misses what resolution sees, as a rule's comparison
/// does (a table of generics by name answers a call through a parameter by any function so
/// spelled). A table of text that names no declaration (a path, a rule's id) is
/// allowed with its reason; one of declarations is keyed by the declaration (`binding.Decl`).
const name_tables: glint.Rule = @fromBackingInt(1001); // safe: this linter owns extension ID 1001, validated by glint.
fn tabled(comptime list: []const Allowed) [1]glint.ProjectRule {
    return .{.{ .definition = .{ .id = name_tables, .name = "NAME_TABLES", .group = .family_policy, .purpose = "glint finds a declaration by what it resolves to, never by a table of its spelling" }, .check = struct {
        fn run(context: *glint.RuleContext) glint.RuleContext.Error!void {
            return checkTables(context, list);
        }
    }.run }};
}

/// std's maps keyed by text, by their declarations under std's root: the type functions, each
/// given the value's type alone, and the plain structs, made by `init`.
const text_maps = [_]struct { []const u8, usize }{ .{ "StringHashMapUnmanaged", 1 }, .{ "StringHashMap", 1 }, .{ "StringArrayHashMapUnmanaged", 1 }, .{ "StringArrayHashMap", 1 }, .{ "BufSet.init", 1 }, .{ "BufMap.init", 1 } };

/// The text tables that name no declaration, each with its reason, by the place that makes the
/// table (`place`). An entry no table of its file's is at is a finding itself.
const tables = [_]Allowed{
    .{ .file = "src/Model.zig", .function = "Scope.names", .reason = "Zig's own scope lookup: the resolver itself finds a declaration by its name in its scope" },
    .{ .file = "src/cli.zig", .function = "Loader.paths", .reason = "file paths: a loaded file's canonical path is its identity" },
    .{ .file = "src/cli.zig", .function = "Loader.manifests", .reason = "directory paths: each package directory's manifest" },
    .{ .file = "src/Runner.zig", .function = "emitted", .reason = "a finding's identity: its rule, span and message text" },
    .{ .file = "src/Builtins.zig", .function = "unusedImports", .reason = "Z013 counts a private import's spellings by design: any spelling is a use, so a report is never wrong" },
    .{ .file = "src/Deprecated.zig", .function = "Names.set", .reason = "a filter before the binder: a name no deprecated declaration has is not resolved, and one that is in it is decided by what it resolves to" },
    .{ .file = "src/Builtins.zig", .function = "GenericNames.set", .reason = "Z006 leaves a name any generic function reads of a type it is given: a query of spellings, whose match only silences" },
    .{ .file = "src/Compiled.zig", .function = "paths", .reason = "file paths: a compiled file's path is its identity" },
    .{ .file = "src/Compiled.zig", .function = "module_roots", .reason = "module names as the compilation names its modules: the compiler's own" },
    .{ .file = "src/Compiled.zig", .function = "Names", .reason = "the compilation's own names of its entries (DWARF's); a declaration the binder resolved is looked up by its place" },
    .{ .file = "src/Governed.zig", .function = "Lookups.found", .reason = "a configured declaration path is the query, its answer a resolved declaration; program uses match by the declaration it resolves to" },
};

fn checkTables(context: *glint.RuleContext, list: []const Allowed) glint.RuleContext.Error!void {
    const tree = try context.project.syntax(try context.source());
    const name = context.project.at(context.file).input.name;
    const used = try context.allocator.alloc(bool, list.len);
    @memset(used, false);
    nodes: for (tree.nodes.items(.tag), 0..) |_, index| {
        const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(index));
        if (context.inTest(tree.nodeMainToken(node))) continue;
        var buffer: [1]std.zig.Ast.Node.Index = undefined;
        const call = tree.fullCall(&buffer, node) orelse continue;
        // A function a runtime value holds returns no type and makes no std struct of its own.
        if (try context.callAt(context.file, node)) |made| if (made.callee == .any and made.callee.any == .erased_callee) continue;
        const map = for (text_maps) |each| {
            if (call.ast.params.len != each[1]) continue;
            switch (try glint.stdCall(context, node, each[0])) {
                .no => {},
                .yes => break each[0],
                .unknown => |why| {
                    try context.at(name_tables, tree.nodeMainToken(node), try context.allocator.print("cannot be shown to be no table of names ({t})", .{why}));
                    continue :nodes;
                },
            }
        } else continue;
        const where = try place(context, tree, node);
        for (list, used) |entry, *use| if (inFile(name, entry.file) and std.mem.eql(u8, entry.function, where)) {
            use.* = true;
            continue :nodes;
        };
        try context.at(name_tables, tree.nodeMainToken(node), try context.allocator.print("std's {s} at {s} keys a table by text: a declaration found by its spelling misses an alias, a per-build choice or a call through a value; key it by the declaration (binding.Decl), or, naming no declaration, allow it with its reason", .{ map, if (where.len == 0) "the file's level" else where }));
    }
    for (list, used) |entry, use| if (inFile(name, entry.file) and !use) {
        try context.at(name_tables, 0, try context.allocator.print("the allowed text table at {s} ({s}) is none of this file's: remove the entry", .{ entry.function, entry.reason }));
    };
}

/// Where `node` is made: its function (`enclosing`), or else the containers and the field or
/// constant that hold it (`Scope.names`, `module_roots`).
fn place(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error![]const u8 {
    const function = try enclosing(context, tree, node);
    if (function.len != 0) return function;
    const model = &context.project.at(context.file).model;
    var names: std.ArrayList([]const u8) = .empty;
    var at = model.parentOf(node);
    while (at) |each| : (at = model.parentOf(each)) {
        if (model.containerField(tree, each)) |field| {
            if (names.items.len == 0) try names.insert(context.allocator, 0, tree.tokenSlice(field.ast.main_token));
        } else if (tree.fullVarDecl(each)) |variable| {
            try names.insert(context.allocator, 0, tree.tokenSlice(variable.ast.mut_token + 1));
        }
    }
    return std.mem.join(context.allocator, ".", names.items);
}

/// std's functions that compare text: one given a declaration's name matches a declaration by it.
const comparisons = [_][]const u8{ "mem.eql", "mem.startsWith", "mem.endsWith", "mem.find" };

/// std's readings of syntax that the project model corrects, each with the reading to use: a rule
/// that calls one misreads what it reads, whatever the rule judges, so no entry allows it.
const corrected = [_]struct { []const u8, []const u8 }{
    .{ "zig.Ast.fullContainerField", "std's fullContainerField reads an enum's or union's tag with no type (`a,`, `a = 0`) as a tuple field typed by its own name: read a container field through Model.containerField" },
};

/// What a syntax tag writes, and the query that reads it by meaning.
const Read = enum {
    value,
    write,
    call,
    type,
    fn query(self: Read) []const u8 {
        return switch (self) {
            .value => "Typed.resolve or Typed.pathOf",
            .write => "Typed.pathOf",
            .call => "Typed.calls or Governed",
            .type => "Typed.resolve",
        };
    }
};
fn reads(tag: std.zig.Ast.Node.Tag) ?Read {
    return switch (tag) {
        .unwrap_optional, .deref, .array_access, .address_of, .slice_open, .slice, .slice_sentinel, .bool_and, .bool_or, .bool_not, .number_literal, .char_literal, .string_literal, .multiline_string_literal, .enum_literal, .error_value, .struct_init_one, .struct_init_one_comma, .struct_init_dot_two, .struct_init_dot_two_comma, .struct_init_dot, .struct_init_dot_comma, .struct_init, .struct_init_comma, .array_init_one, .array_init_one_comma, .array_init_dot_two, .array_init_dot_two_comma, .array_init_dot, .array_init_dot_comma, .array_init, .array_init_comma => .value,
        .assign, .assign_destructure, .assign_mul, .assign_div, .assign_mod, .assign_add, .assign_sub, .assign_shl, .assign_shl_sat, .assign_shr, .assign_bit_and, .assign_bit_xor, .assign_bit_or, .assign_mul_wrap, .assign_add_wrap, .assign_sub_wrap, .assign_mul_sat, .assign_add_sat, .assign_sub_sat => .write,
        .call_one, .call_one_comma, .call, .call_comma, .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => .call,
        .optional_type, .error_union, .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range, .array_type, .array_type_sentinel => .type,
        else => null,
    };
}

/// A read found: its finding's message, or a site that cannot be shown to be none and why.
const Found = struct { node: std.zig.Ast.Node.Index, what: union(enum) { read: []const u8, unshown: glint.binding.Unknown } };

fn check(context: *glint.RuleContext, list: []const Allowed) glint.RuleContext.Error!void {
    const tree = try context.project.syntax(try context.source());
    const name = context.project.at(context.file).input.name;
    var found: std.ArrayList(Found) = .empty;
    var misread: std.ArrayList(Found) = .empty;
    for (tree.nodes.items(.tag), 0..) |_, index| {
        const node: std.zig.Ast.Node.Index = @fromBackingInt(@intCast(index));
        if (context.inTest(tree.nodeMainToken(node))) continue;
        try spelling(context, tree, node, &found);
        try shape(context, tree, node, &found);
        try correction(context, tree, node, &misread);
    }
    for (misread.items) |each| switch (each.what) {
        .read => |message| try context.at(rule_readers, tree.nodeMainToken(each.node), message),
        .unshown => |why| try context.at(rule_readers, tree.nodeMainToken(each.node), try context.allocator.print("cannot be shown to read no name of a rule's own ({t})", .{why})),
    };
    const used = try context.allocator.alloc(bool, list.len);
    @memset(used, false);
    reads: for (found.items) |each| {
        const function = try enclosing(context, tree, each.node);
        for (list, used) |entry, *use| if (inFile(name, entry.file) and std.mem.eql(u8, entry.function, function)) {
            use.* = true;
            continue :reads;
        };
        switch (each.what) {
            .read => |message| try context.at(rule_readers, tree.nodeMainToken(each.node), message),
            .unshown => |why| try context.at(rule_readers, tree.nodeMainToken(each.node), try context.allocator.print("cannot be shown to read no name of a rule's own ({t})", .{why})),
        }
    }
    for (list, used) |entry, use| if (inFile(name, entry.file) and !use) {
        try context.at(rule_readers, 0, try context.allocator.print("the allowed reads of {s} ({s}) are none of this file's: remove the entry", .{ entry.function, entry.reason }));
    };
}

/// Whether the input `name` is the rule file at `path` from glint's root: its last parts, by
/// glint's own path comparison (`glint.samePath`: `/` or a Windows `\` between them, on every
/// host alike). On Windows a run names its inputs with `\`.
fn inFile(name: []const u8, path: []const u8) bool {
    if (name.len < path.len) return false;
    const start = name.len - path.len;
    if (!glint.samePath(name[start..], path)) return false;
    return start == 0 or glint.samePath(name[start - 1 .. start], "/");
}

test "a rule file is found by its path's last parts, / or \\ between them, on every host" {
    try std.testing.expect(inFile("src/Typed.zig", "src/Typed.zig"));
    try std.testing.expect(inFile("/tmp/x/src/Typed.zig", "src/Typed.zig"));
    try std.testing.expect(inFile("D:\\a\\tmp\\src\\Typed.zig", "src/Typed.zig"));
    try std.testing.expect(inFile("D:\\a\\tmp\\src/Rule.zig", "src/Rule.zig"));
    try std.testing.expect(inFile("C:\\Users\\x\\root.zig", "root.zig"));
    try std.testing.expect(!inFile("C:\\Users\\x\\myroot.zig", "root.zig"));
    try std.testing.expect(!inFile("/tmp/x/other/Typed.zig", "src/Typed.zig"));
    try std.testing.expect(!inFile("Typed.zig", "src/Typed.zig"));
}

/// The function `node` is in, by its name inside the containers that hold it (`Walk.frameAddress`);
/// empty outside any function.
fn enclosing(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error![]const u8 {
    const model = &context.project.at(context.file).model;
    var names: std.ArrayList([]const u8) = .empty;
    var function = false;
    var at = model.parentOf(node);
    while (at) |each| : (at = model.parentOf(each)) {
        var buffer: [1]std.zig.Ast.Node.Index = undefined;
        if (tree.nodeTag(each) == .fn_decl) {
            const proto = tree.fullFnProto(&buffer, each).?; // unreachable: a function declaration has a prototype
            try names.insert(context.allocator, 0, tree.tokenSlice(proto.name_token orelse continue));
            function = true;
        } else if (tree.fullVarDecl(each)) |variable| {
            const init = variable.ast.init_node.unwrap() orelse continue;
            var members: [2]std.zig.Ast.Node.Index = undefined;
            if (tree.fullContainerDecl(&members, init) != null) try names.insert(context.allocator, 0, tree.tokenSlice(variable.ast.mut_token + 1));
        }
    }
    return if (function) std.mem.join(context.allocator, ".", names.items) else "";
}

/// A call of std's text comparison given a name a declaration may have.
fn spelling(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index, out: *std.ArrayList(Found)) glint.RuleContext.Error!void {
    var buffer: [1]std.zig.Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, node) orelse return;
    const name = for (call.ast.params) |argument| {
        if (try declarationName(context, argument)) |found| break found;
    } else return;
    for (comparisons) |path| switch (try glint.stdCall(context, node, path)) {
        .no => {},
        .yes => return out.append(context.allocator, .{ .node = node, .what = .{ .read = try context.allocator.print("std's {s} matches a declaration by its name \"{s}\": find it by what it resolves to (Typed.resolve, Typed.calls, Governed)", .{ path, name }) } }),
        .unknown => |why| return out.append(context.allocator, .{ .node = node, .what = .{ .unshown = why } }),
    };
}

/// A call of std's reading that the project model corrects (`corrected`).
fn correction(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index, out: *std.ArrayList(Found)) glint.RuleContext.Error!void {
    var buffer: [1]std.zig.Ast.Node.Index = undefined;
    _ = tree.fullCall(&buffer, node) orelse return;
    for (corrected) |each| switch (try glint.stdCall(context, node, each[0])) {
        .no => {},
        .yes => return out.append(context.allocator, .{ .node = node, .what = .{ .read = each[1] } }),
        .unknown => |why| return out.append(context.allocator, .{ .node = node, .what = .{ .unshown = why } }),
    };
}

/// A name `node` spells that a declaration may have: a valid identifier, not `_` or a primitive
/// (`type`, `u8`, `true`, `null`), or a path of them (`debug.print`).
fn declarationName(context: *glint.RuleContext, node: std.zig.Ast.Node.Index) glint.RuleContext.Error!?[]const u8 {
    return switch (try context.fieldName(context.file, node)) {
        .name => |name| if (namesDeclaration(name)) name else null,
        .names => |names| for (names) |name| {
            if (namesDeclaration(name)) break name;
        } else null,
        .each_of, .computed => null,
    };
}
fn namesDeclaration(name: []const u8) bool {
    var parts = std.mem.splitScalar(u8, name, '.');
    while (parts.next()) |part| {
        if (!std.zig.isValidId(part) or std.zig.isUnderscore(part) or std.zig.primitives.isPrimitive(part)) return false;
    }
    return true;
}

/// A node's syntax tag, as std's `Ast.nodeTag` gives it, compared with or switched on a tag
/// that writes a value.
fn shape(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index, out: *std.ArrayList(Found)) glint.RuleContext.Error!void {
    var found: std.ArrayList([]const u8) = .empty;
    var read: std.EnumSet(Read) = .empty;
    const operand = operand: switch (tree.nodeTag(node)) {
        .equal_equal, .bang_equal => {
            const lhs, const rhs = tree.nodeData(node).node_and_node;
            for ([_][2]std.zig.Ast.Node.Index{ .{ lhs, rhs }, .{ rhs, lhs } }) |pair| {
                if (try tagRead(context, tree, pair[1])) |each| {
                    try found.append(context.allocator, tree.tokenSlice(tree.nodeMainToken(pair[1])));
                    read.insert(each);
                    break :operand pair[0];
                }
            }
            return;
        },
        .@"switch", .switch_comma => {
            const full = tree.fullSwitch(node).?;
            for (full.ast.cases) |case| for (tree.fullSwitchCase(case).?.ast.values) |value| if (try tagRead(context, tree, value)) |each| {
                try found.append(context.allocator, tree.tokenSlice(tree.nodeMainToken(value)));
                read.insert(each);
            };
            if (found.items.len == 0) return;
            break :operand full.ast.condition;
        },
        else => return,
    };
    switch ((try nodeTagOf(context, tree, operand)) orelse return) {
        .no => {},
        .yes => {
            var queries: std.ArrayList([]const u8) = .empty;
            var each = read.iterator();
            while (each.next()) |kind| try queries.append(context.allocator, try context.allocator.print("a {s} through {s}", .{ @tagName(kind), kind.query() }));
            try out.append(context.allocator, .{ .node = node, .what = .{ .read = try context.allocator.print("a node's syntax tag reads by its shape (.{s}) what the shared queries read: {s}", .{ try std.mem.join(context.allocator, ", .", found.items), try std.mem.join(context.allocator, "; ", queries.items) }) } });
        },
        .unknown => |why| try out.append(context.allocator, .{ .node = node, .what = .{ .unshown = why } }),
    }
}

/// The tag an enum literal names, where it is one that writes a value.
fn tagRead(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error!?Read {
    if (tree.nodeTag(node) != .enum_literal) return null;
    const name = switch (try context.fieldName(context.file, node)) {
        .name => |name| name,
        else => return null,
    };
    return reads(std.meta.stringToEnum(std.zig.Ast.Node.Tag, name) orelse return null);
}

/// Whether `node` is a node's syntax tag: what std's `Ast.nodeTag` returns, or an element of
/// the tag column std's `MultiArrayList.Slice.items` gives (`tree.nodes.items(.tag)`), a
/// `for`'s capture over it or it indexed; each call written in place or held in a `const`
/// local. Null where `node` has neither form.
fn nodeTagOf(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error!?glint.Is {
    if (try heldCall(context, tree, node)) |call| return try glint.stdCall(context, call, "zig.Ast.nodeTag");
    const column = (try columnOf(context, tree, node)) orelse return null;
    var buffer: [1]std.zig.Ast.Node.Index = undefined;
    const call = tree.fullCall(&buffer, column).?; // unreachable: heldCall gives calls
    if (call.ast.params.len != 1) return null;
    switch (try context.fieldName(context.file, call.ast.params[0])) {
        .name => |name| if (!std.mem.eql(u8, name, "tag")) return null,
        .names, .each_of, .computed => return null,
    }
    return try glint.stdCall(context, column, "MultiArrayList.Slice.items");
}

/// The call whose column `node` is an element of: `column[i]`, or the capture at its position
/// of a `for` over it.
fn columnOf(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error!?std.zig.Ast.Node.Index {
    if (tree.nodeTag(node) == .array_access) return heldCall(context, tree, tree.nodeData(node).node_and_node[0]);
    const decl = switch (try context.definition(context.file, node)) {
        .decl => |decl| decl,
        .none, .unknown => return null,
    };
    if (decl.file != context.file) return null;
    const record = context.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    if (record.kind != .capture) return null;
    const loop = tree.fullFor(record.node) orelse return null;
    var position: usize = 0;
    var token = loop.payload_token;
    while (token < record.token) : (token += 1) {
        if (tree.tokenTag(token) == .comma) position += 1;
    }
    if (position >= loop.ast.inputs.len) return null;
    return heldCall(context, tree, loop.ast.inputs[position]);
}

/// The call `node` is, or a `const` local it names holds.
fn heldCall(context: *glint.RuleContext, tree: *const std.zig.Ast, node: std.zig.Ast.Node.Index) glint.RuleContext.Error!?std.zig.Ast.Node.Index {
    var buffer: [1]std.zig.Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, node) != null) return node;
    const decl = switch (try context.definition(context.file, node)) {
        .decl => |decl| decl,
        .none, .unknown => return null,
    };
    if (decl.file != context.file) return null;
    const record = context.project.at(decl.file).model.declarations[@backingInt(decl.index)];
    if (record.kind != .variable) return null;
    const variable = tree.fullVarDecl(record.node) orelse return null;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return null;
    const init = variable.ast.init_node.unwrap() orelse return null;
    return if (tree.fullCall(&buffer, init) != null) init else null;
}

pub fn main(init: std.process.Init) !void {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch std.process.exit(2);
    var buffer: [4096]u8 = @splat(0);
    var output = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    var problems_buffer: [1024]u8 = @splat(0);
    var problems = std.Io.File.stderr().writerStreaming(init.io, &problems_buffer);
    const status = cli.execute(init.gpa, init.io, args, &output.interface, &problems.interface, .{ .project_rules = &rules }) catch |err| switch (err) {
        // A write that failed has its cause on its file's writer: a cancel in either ends main as one.
        error.WriteFailed => {
            if (output.err) |cause| if (cause == error.Canceled) return error.Canceled;
            if (problems.err) |cause| if (cause == error.Canceled) return error.Canceled;
            std.process.exit(2);
        },
        // Any other failure says what it was, where a bare exit hid it.
        else => |cause| {
            problems.interface.print("glint-rule-readers: {t}\n", .{cause}) catch std.process.exit(2);
            problems.interface.flush() catch std.process.exit(2);
            std.process.exit(2);
        },
    };
    if (status != 0) std.process.exit(status);
}

/// A run of RULE_READERS on `root`, which imports a fixture std with text comparisons and a
/// syntax tree: its findings, and its run errors.
fn readers(root: []const u8) !struct { usize, usize } {
    return readersAllowing(root, &.{});
}
/// As `readers`, with the reads `list` allows.
fn readersAllowing(root: []const u8, comptime list: []const Allowed) !struct { usize, usize } {
    return judge(root, rule_readers, &ruled(list));
}
/// A run of NAME_TABLES on `root`, with the tables `list` allows: its findings, and its run errors.
fn tablesAllowing(root: []const u8, comptime list: []const Allowed) !struct { usize, usize } {
    return judge(root, name_tables, &tabled(list));
}
/// A run of `rule`, one of `with`, on `root` beside the fixture std.
fn judge(root: []const u8, rule: glint.Rule, with: []const glint.ProjectRule) !struct { usize, usize } {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = root },
        .{ .name = "standard", .bytes =
        \\pub const mem = struct {
        \\    pub fn eql(comptime T: type, a: []const T, b: []const T) bool { return a.len == b.len; }
        \\    pub fn startsWith(comptime T: type, a: []const T, b: []const T) bool { return a.len >= b.len; }
        \\    pub fn endsWith(comptime T: type, a: []const T, b: []const T) bool { return a.len >= b.len; }
        \\    pub fn find(comptime T: type, a: []const T, b: []const T) ?usize { return if (a.len >= b.len) 0 else null; }
        \\};
        \\pub fn StringHashMapUnmanaged(comptime V: type) type { return struct { value: ?V = null }; }
        \\pub fn AutoHashMapUnmanaged(comptime K: type, comptime V: type) type { return struct { key: ?K = null, value: ?V = null }; }
        \\pub fn MultiArrayList(comptime T: type) type {
        \\    return struct {
        \\        pub const Slice = struct {
        \\            tags: []const T,
        \\            pub fn items(self: Slice, comptime field: @TypeOf(.tag)) []const T { _ = field; return self.tags; }
        \\        };
        \\    };
        \\}
        \\pub const zig = struct {
        \\    pub const Ast = struct {
        \\        tags: []const Node.Tag,
        \\        nodes: MultiArrayList(Node.Tag).Slice,
        \\        pub const Node = struct { pub const Tag = enum { identifier, call_one, assign, @"catch", @"if" }; };
        \\        pub fn nodeTag(tree: Ast, node: usize) Node.Tag { return tree.tags[node]; }
        \\        pub fn fullContainerField(tree: Ast, node: usize) ?usize { return if (node < tree.tags.len) node else null; }
        \\        pub fn fullVarDecl(tree: Ast, node: usize) ?usize { return if (node < tree.tags.len) node else null; }
        \\    };
        \\};
        , .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{}); // safe: fixture constants fit the asserted integer widths.
    defer project.deinit();
    const config: glint.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = rule, .level = .report }} };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config, .project_rules = with });
    defer report.deinit();
    return .{ report.diagnostics.len, report.errors.len };
}

/// A fixture compiled as glint's own checks are (x86_64-linux, Zig's own backend, every public
/// declaration of its first file analyzed), in a directory of its own: what `judgeCompiled`
/// runs a check on with that DWARF, the types the check reads being the compiler's.
const Compiled = struct {
    tmp: std.testing.TmpDir,
    lib: []const u8,
    root: [:0]const u8,
    object: []const u8,
    files: []const []const u8,

    fn deinit(self: *Compiled) void {
        for (self.files) |file| std.testing.allocator.free(file);
        std.testing.allocator.free(self.files);
        std.testing.allocator.free(self.object);
        std.testing.allocator.free(self.root);
        std.testing.allocator.free(self.lib);
        self.tmp.cleanup();
    }
};
const Fixture = struct { name: []const u8, bytes: []const u8 };

const reach_root =
    \\const std = @import("std");
    \\fn reach(comptime T: type, comptime depth: u8) void {
    \\    inline for (comptime std.meta.declarations(T)) |name| {
    \\        if (@TypeOf(@field(T, name)) != type) {
    \\            _ = &@field(T, name);
    \\        } else if (depth > 0) switch (@typeInfo(@field(T, name))) {
    \\            .@"struct", .@"union", .@"enum", .@"opaque" => reach(@field(T, name), depth - 1),
    \\            else => {},
    \\        };
    \\    }
    \\}
    \\comptime {
    \\    @setEvalBranchQuota(1_000_000);
    \\    reach(@import("case"), 3);
    \\}
    \\
;

/// Where the toolchain the build runs keeps its lib and its global cache, as `zig env` says.
const Toolchain = struct { lib_dir: []const u8, global_cache_dir: []const u8 };

fn toolchain(arena: std.mem.Allocator, io: std.Io) !Toolchain {
    const result = try std.process.run(arena, io, .{ .argv = &.{ tools.zig, "env" }, .stdout_limit = .limited(1 << 20), .stderr_limit = .limited(1 << 20) });
    const text = try arena.dupeSentinel(u8, result.stdout, 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined; // the parse sets it
    return std.zon.parse.fromSlice(Toolchain, .{ .gpa = arena, .arena = arena, .source = text, .diagnostics = &diagnostics, .ignore_unknown_fields = true });
}

/// The test skips, naming what is missing, when `path` is not on this machine (`missing`): the
/// compiler and Zig's lib sources are where the build found them, which a machine leg for another
/// CPU or system (riscv64 under QEMU, FreeBSD under KVM) need not hold.
fn present(io: std.Io, what: []const u8, path: []const u8) !void {
    if (!try missing(io, path)) return;
    std.log.warn("skipped: {s}, {s}, is not on this machine", .{ what, path });
    return error.SkipZigTest;
}

/// Whether `path` is not on this machine. Any other failure to reach it is an error: a machine
/// that holds the toolchain runs the test.
fn missing(io: std.Io, path: []const u8) !bool {
    std.Io.Dir.accessAbsolute(io, path, .{ .read = true }) catch |err| switch (err) {
        error.FileNotFound => return true,
        else => return err,
    };
    return false;
}

/// `files` written to a directory of their own and compiled, the first the root the compiler
/// analyzes; the files a run selects are the ones `selected` counts from the first.
fn compile(files: []const Fixture, selected: usize) !Compiled {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    errdefer tmp.cleanup();
    for (files) |file| {
        if (std.Io.Dir.path.dirname(file.name)) |dir| try tmp.dir.createDirPath(io, dir);
        try tmp.dir.writeFile(io, .{ .sub_path = file.name, .data = file.bytes });
    }
    try tmp.dir.writeFile(io, .{ .sub_path = "reach.zig", .data = reach_root });
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    errdefer a.free(root);
    const object = try std.Io.Dir.path.join(a, &.{ root, "case.o" });
    errdefer a.free(object);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const scratch = arena.allocator();
    try present(io, "the compiler the build runs", tools.zig);
    const zig = try toolchain(scratch, io);
    try present(io, "Zig's lib sources", try std.Io.Dir.path.join(scratch, &.{ zig.lib_dir, "std", "std.zig" }));
    const result = try std.process.run(scratch, io, .{
        .argv = &.{
            tools.zig,                                                     "build-obj",
            "-target",                                                     "x86_64-linux",
            "-fno-llvm",                                                   "-fno-lld",
            "--zig-lib-dir",                                               zig.lib_dir,
            "--cache-dir",                                                 zig.global_cache_dir,
            try scratch.print("-femit-bin={s}", .{object}),                "--name",
            "case",                                                        "--dep",
            "case",                                                        try scratch.print("-Mroot={s}/reach.zig", .{root}),
            try scratch.print("-Mcase={s}/{s}", .{ root, files[0].name }),
        },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    });
    const failed = switch (result.term) {
        .exited => |code| code != 0,
        else => true,
    };
    if (failed) {
        std.log.err("the fixture does not compile:\n{s}", .{result.stderr});
        return error.FixtureDoesNotCompile;
    }
    var paths: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (paths.items) |path| a.free(path);
        paths.deinit(a);
    }
    for (files[0..selected]) |file| try paths.append(a, try std.Io.Dir.path.join(a, &.{ root, file.name }));
    const lib = try a.dupe(u8, zig.lib_dir);
    errdefer a.free(lib);
    return .{ .tmp = tmp, .lib = lib, .root = root, .object = object, .files = try paths.toOwnedSlice(a) };
}

/// A run of the check `only`, one of `with`, on `fixture` with its DWARF: its findings, and its
/// run errors.
fn judgeCompiled(fixture: *const Compiled, only: []const u8, with: []const glint.ProjectRule) !struct { usize, usize } {
    const a = std.testing.allocator;
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(a);
    try args.appendSlice(a, &.{ "glint", "--only", only, "--format", "json", "--zig-lib-path", fixture.lib, "--compiled", fixture.object });
    try args.appendSlice(a, fixture.files);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    var problems: std.Io.Writer.Allocating = .init(a);
    defer problems.deinit();
    _ = try cli.execute(a, std.testing.io, args.items, &output.writer, &problems.writer, .{ .project_rules = with });
    const parsed = std.json.parseFromSlice(std.json.Value, a, output.written(), .{}) catch {
        std.log.err("no report:\n{s}\n{s}", .{ output.written(), problems.written() });
        return error.NoReport;
    };
    defer parsed.deinit();
    const report = parsed.value.object;
    return .{ report.get("diagnostics").?.array.items.len, report.get("errors").?.array.items.len }; // unreachable: glint's JSON report has both
}

test "a toolchain path is missing where it is not on this machine, and a test needing it runs where it is" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "std.zig", .data = "" });
    const held = try tmp.dir.realPathFileAlloc(io, "std.zig", a);
    defer a.free(held);
    // The decision alone: a skip's warning on a run that skips nothing reads as a skip.
    try std.testing.expect(!try missing(io, held));
    const gone = try std.Io.Dir.path.join(a, &.{ std.Io.Dir.path.dirname(held).?, "gone", "std.zig" });
    defer a.free(gone);
    try std.testing.expect(try missing(io, gone));
}

test "a rule's text comparison with a declaration's name is a spelling read, found by what std's function is" {
    // A name compared through std's function: written in place, through an alias of the
    // function, a `const` holding the name, and a list of names a loop ranges over.
    var found = try compile(&.{.{ .name = "root.zig", .bytes =
        \\const std = @import("std");
        \\const same = std.mem.eql;
        \\const wanted = "deinit";
        \\pub fn direct(name: []const u8) bool { return std.mem.eql(u8, name, "deinit"); }
        \\pub fn suffix(name: []const u8) bool { return std.mem.endsWith(u8, name, "debug.print"); }
        \\pub fn aliased(name: []const u8) bool { return same(u8, name, "deinit"); }
        \\pub fn held(name: []const u8) bool { return std.mem.startsWith(u8, name, wanted); }
        \\pub fn listed(name: []const u8) bool { for ([_][]const u8{ "lock", "unlock" }) |each| if (std.mem.find(u8, name, each) != null) return true; return false; }
        \\
    }}, 1);
    defer found.deinit();
    try std.testing.expectEqual(.{ 5, 0 }, try judgeCompiled(&found, "RULE_READERS", &ruled(&.{})));
    // Text no declaration is named, a value the language names, a function of the program's
    // own, and a test's comparison: none.
    var none = try compile(&.{.{ .name = "root.zig", .bytes =
        \\const std = @import("std");
        \\fn eql(comptime T: type, a: []const T, b: []const T) bool { return a.len == b.len; }
        \\pub fn plain(name: []const u8) bool { return std.mem.eql(u8, name, "a name") or std.mem.eql(u8, name, "null") or std.mem.eql(u8, name, "_") or std.mem.eql(u8, name, "type"); }
        \\pub fn own(name: []const u8) bool { return eql(u8, name, "deinit"); }
        \\test { _ = std.mem.eql(u8, "x", "deinit"); }
        \\
    }}, 1);
    defer none.deinit();
    try std.testing.expectEqual(.{ 0, 0 }, try judgeCompiled(&none, "RULE_READERS", &ruled(&.{})));
    // A callee that may be std's function, in a generic function no instance types, in a file
    // the compiler reaches: it cannot be shown to read no name, a finding.
    var unshown = try compile(&.{.{ .name = "root.zig", .bytes =
        \\pub fn spelled(g: anytype, name: []const u8) bool { return g.eql(u8, name, "deinit"); }
        \\pub fn reached() void {}
        \\
    }}, 1);
    defer unshown.deinit();
    try std.testing.expectEqual(.{ 1, 0 }, try judgeCompiled(&unshown, "RULE_READERS", &ruled(&.{})));
}

test "a rule's test of a node's syntax tag against one that writes a value is a shape read" {
    // Compared, switched on, held in a local, and read from the tree's tag column: by a loop's
    // capture over it, indexed, and the column held.
    var found = try compile(&.{.{ .name = "root.zig", .bytes =
        \\const std = @import("std");
        \\const Ast = std.zig.Ast;
        \\pub fn equal(tree: *const Ast, n: Ast.Node.Index) bool { return tree.nodeTag(n) == .number_literal; }
        \\pub fn differ(tree: *const Ast, n: Ast.Node.Index) bool { return .assign != tree.nodeTag(n); }
        \\pub fn held(tree: *const Ast, n: Ast.Node.Index) bool { const tag = tree.nodeTag(n); return tag == .call_one; }
        \\pub fn switched(tree: *const Ast, n: Ast.Node.Index) u8 { return switch (tree.nodeTag(n)) { .@"if" => 0, .number_literal => 1, else => 2 }; }
        \\pub fn column(tree: *const Ast) bool { for (tree.nodes.items(.tag)) |tag| if (tag == .number_literal) return true; return false; }
        \\pub fn indexed(tree: *const Ast, n: Ast.Node.Index) bool { return tree.nodes.items(.tag)[@backingInt(n)] == .assign; }
        \\pub fn heldColumn(tree: *const Ast) u8 { const tags = tree.nodes.items(.tag); var n: u8 = 0; for (tags) |tag| switch (tag) { .call_one => n += 1, else => {} }; return n; }
        \\
    }}, 1);
    defer found.deinit();
    try std.testing.expectEqual(.{ 7, 0 }, try judgeCompiled(&found, "RULE_READERS", &ruled(&.{})));
    // The constructs a rule is about, a name or a member access read to bind it by its spelling
    // (lexical, the AST's own job), a loop's capture over another column beside the tag column,
    // and a tag no syntax tree gave: none.
    var none = try compile(&.{.{ .name = "root.zig", .bytes =
        \\const std = @import("std");
        \\const Ast = std.zig.Ast;
        \\const Mine = enum { identifier, other };
        \\pub fn about(tree: *const Ast, n: Ast.Node.Index) bool { return tree.nodeTag(n) == .@"catch"; }
        \\pub fn lexical(tree: *const Ast, n: Ast.Node.Index) u8 { return switch (tree.nodeTag(n)) { .identifier => 0, .field_access, .grouped_expression => 1, else => 2 }; }
        \\pub fn aboutSwitched(tree: *const Ast, n: Ast.Node.Index) u8 { return switch (tree.nodeTag(n)) { .@"if", .@"catch" => 0, else => 2 }; }
        \\pub fn beside(tree: *const Ast, mine: []const Ast.Node.Tag) bool { for (tree.nodes.items(.tag), mine) |_, tag| if (tag == .number_literal) return true; return false; }
        \\pub fn own(m: Mine) bool { return m == .identifier; }
        \\
    }}, 1);
    defer none.deinit();
    try std.testing.expectEqual(.{ 0, 0 }, try judgeCompiled(&none, "RULE_READERS", &ruled(&.{})));
}

test "an allowed function's reads are not reported, and an entry no read is in is" {
    var fixture = try compile(&.{.{ .name = "root.zig", .bytes =
        \\const std = @import("std");
        \\const Ast = std.zig.Ast;
        \\pub const Walk = struct {
        \\    pub fn named(name: []const u8) bool { return std.mem.eql(u8, name, "deinit"); }
        \\};
        \\pub fn shaped(tree: *const Ast, n: Ast.Node.Index) bool { return tree.nodeTag(n) == .number_literal; }
        \\pub fn spelled(g: anytype, name: []const u8) bool { return g.eql(u8, name, "deinit"); }
        \\
    }}, 1);
    defer fixture.deinit();
    // Nothing allowed: two reads and one site that cannot be shown to be none.
    try std.testing.expectEqual(.{ 3, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{})));
    // A function inside a container is named through it; a site that cannot be shown to be
    // none is allowed with its function's reads.
    try std.testing.expectEqual(.{ 2, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{.{ .file = "root.zig", .function = "Walk.named", .reason = "a style rule's names" }})));
    try std.testing.expectEqual(.{ 2, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{.{ .file = "root.zig", .function = "spelled", .reason = "a style rule's names" }})));
    // An entry naming the container alone, or a function that is not there, is a finding.
    try std.testing.expectEqual(.{ 4, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{.{ .file = "root.zig", .function = "Walk", .reason = "a style rule's names" }})));
    try std.testing.expectEqual(.{ 4, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{.{ .file = "root.zig", .function = "gone", .reason = "a style rule's names" }})));
    // Another file's entry is that file's.
    try std.testing.expectEqual(.{ 3, 0 }, try judgeCompiled(&fixture, "RULE_READERS", &ruled(&.{.{ .file = "src/Other.zig", .function = "shaped", .reason = "a style rule's names" }})));
}

test "a switch on a resolved value with no alternatives prong is a finding, found by what its operand resolves to; one naming alternatives, one on another type, and an allowed one are not; one whose operand does not resolve is one too" {
    const typed: Fixture = .{ .name = "src/Typed.zig", .bytes = "pub const Value = union(enum) { unknown: u8, alternatives: []const Value, instance: u32, primitive: []const u8 };\n" };
    // A switch on glint's Value with no alternatives prong: a finding, unless its function is
    // allowed.
    var found = try compile(&.{
        .{ .name = "src/Rule.zig", .bytes =
        \\const Typed = @import("Typed.zig");
        \\pub fn f(v: Typed.Value) bool { return switch (v) { .instance => true, else => false }; }
        \\
        },
        typed,
    }, 1);
    defer found.deinit();
    try std.testing.expectEqual(.{ 1, 0 }, try judgeCompiled(&found, "VALUE_SWITCHES", &switched(&.{})));
    try std.testing.expectEqual(.{ 0, 0 }, try judgeCompiled(&found, "VALUE_SWITCHES", &switched(&.{.{ .file = "src/Rule.zig", .function = "f", .reason = "pending: warp-fast" }})));
    // One naming alternatives, and one on another type: none; an entry no switch of its file
    // is in: a finding itself.
    var none = try compile(&.{
        .{ .name = "src/Rule.zig", .bytes =
        \\const Typed = @import("Typed.zig");
        \\const Kind = enum { a, b };
        \\pub fn parts(v: Typed.Value) bool { return switch (v) { .instance => true, .alternatives => |each| each.len != 0, else => false }; }
        \\pub fn other(k: Kind) bool { return switch (k) { .a => true, else => false }; }
        \\
        },
        typed,
    }, 1);
    defer none.deinit();
    try std.testing.expectEqual(.{ 0, 0 }, try judgeCompiled(&none, "VALUE_SWITCHES", &switched(&.{})));
    try std.testing.expectEqual(.{ 1, 0 }, try judgeCompiled(&none, "VALUE_SWITCHES", &switched(&.{.{ .file = "src/Rule.zig", .function = "f", .reason = "pending: warp-fast" }})));
    // An operand whose type does not resolve, in a generic function no instance types, in a
    // file the compiler reaches: it may be a Value, a finding.
    var unshown = try compile(&.{
        .{ .name = "src/Rule.zig", .bytes =
        \\const Typed = @import("Typed.zig");
        \\pub fn f(held: anytype) bool { return switch (held.value) { .instance => true, else => false }; }
        \\pub fn reached() void {}
        \\
        },
        typed,
    }, 1);
    defer unshown.deinit();
    try std.testing.expectEqual(.{ 1, 0 }, try judgeCompiled(&unshown, "VALUE_SWITCHES", &switched(&.{})));
}

test "std's container field reading, which the model corrects, is a finding wherever a rule calls it, allowed or not" {
    const source =
        \\const std = @import("std");
        \\const Ast = std.zig.Ast;
        \\pub fn field(tree: Ast, n: usize) ?usize { return tree.fullContainerField(n); }
        \\pub fn variable(tree: Ast, n: usize) ?usize { return tree.fullVarDecl(n); }
        \\pub fn held(tree: Ast, n: usize) ?usize { const read = Ast.fullContainerField; return read(tree, n); }
    ;
    // The method call and the call through a held function are std's reading; another of std's
    // readings of syntax is none.
    try std.testing.expectEqual(.{ 2, 0 }, try readers(source));
    // No entry allows it: the reading stays a finding, and the entry, allowing nothing, is one too.
    try std.testing.expectEqual(.{ 3, 0 }, try readersAllowing(source, &.{.{ .file = "root", .function = "field", .reason = "a style rule's fields" }}));
}

test "a table keyed by text is found wherever glint makes it, by what std's map is, unless allowed by where it is made" {
    const source =
        \\const std = @import("std");
        \\const Map = std.StringHashMapUnmanaged;
        \\names: std.StringHashMapUnmanaged(u32) = .{},
        \\const Scope = struct { by_name: std.StringHashMapUnmanaged(u8) = .{} };
        \\pub fn index() void { var held: Map(bool) = .{}; _ = &held; }
        \\pub fn ids() void { var by_id: std.AutoHashMapUnmanaged(u32, u8) = .{}; _ = &by_id; }
        \\fn StringHashMapUnmanaged(comptime V: type) type { return struct { value: ?V = null }; }
        \\pub fn own() void { var mine: StringHashMapUnmanaged(u8) = .{}; _ = &mine; }
        \\pub fn through(m: anytype) void { var maybe: m.StringHashMapUnmanaged(u8) = .{}; _ = &maybe; }
        \\test { var t: std.StringHashMapUnmanaged(u8) = .{}; _ = &t; }
    ;
    // A field at the file's level, one in a container, one through an alias in a function; a map
    // keyed otherwise, the program's own function so spelled and a test's are none. A callee that
    // may be std's cannot be shown to be none: a finding.
    try std.testing.expectEqual(.{ 4, 0 }, try tablesAllowing(source, &.{}));
    // Allowed where it is made: a field by its containers' path, a function by its name.
    try std.testing.expectEqual(.{ 2, 0 }, try tablesAllowing(source, &.{
        .{ .file = "root", .function = "Scope.by_name", .reason = "text is the identity" },
        .{ .file = "root", .function = "index", .reason = "text is the identity" },
    }));
    // An entry no table is at is a finding.
    try std.testing.expectEqual(.{ 5, 0 }, try tablesAllowing(source, &.{.{ .file = "root", .function = "gone", .reason = "text is the identity" }}));
}
