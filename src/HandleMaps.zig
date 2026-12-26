//! The layouts `.keyed_by` and `.issued_keys` (Layouts): a std hash map whose keys are handles,
//! which hashing finds slower than a slot does. Read from the map's type, a call std's
//! `AutoHashMap`, `AutoHashMapUnmanaged`, `HashMap`, `HashMapUnmanaged`, `array_hash_map.Auto` or
//! `array_hash_map.Custom` makes:
//! - `.keyed_by`: its key type resolves, through aliases, to one of the declarations the entry
//!   names, another container's keys. Each carries its slot, so a map beside that container holds
//!   the value at that slot and finds it by the whole key.
//! - `.issued_keys`: an insert (`put`, `getOrPut` and their kin) into a field or variable declared
//!   with that type, or with a `const` given it, whose key is a place the same function steps up by
//!   a compile-time integer (`next += 1`), as written, through `@enumFromInt`, `@intCast`,
//!   `@truncate` or `@as`, or as the value of a local `const` made from it: ids the map's owner
//!   issues, which a container that issues its own keys would keep dense.
//! The answer is the declaring package's to name (`why`), and to measure. What does not resolve is
//! silent: a key type, a receiver or a step glint does not know (a field reached through a
//! parameter is the compilation's to type), a counter stepped in another function, and a key a
//! type function gives under another name through a choice on its options, which a member read does
//! not follow yet.
const std = @import("std");
const Ast = std.zig.Ast;
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig").Rule;
const syntax = @import("syntax.zig");

/// std's hash map types, by their paths from std's root: each takes the key type first.
const maps = [_][]const u8{ "AutoHashMap", "AutoHashMapUnmanaged", "HashMap", "HashMapUnmanaged", "array_hash_map.Auto", "array_hash_map.Custom" };

/// One `.keyed_by` entry: the key types' declarations, and what is said of a map keyed by one.
pub const Keyed = struct { keys: []const binding.Decl, why: []const u8 };

/// A std map's inserts, as the map's own methods: each's name and where its key is among the
/// call's written arguments, from the last (`put(key, value)`, `getOrPut(key)`, with or without
/// an allocator before them).
const Insert = struct { []const u8, usize };
const inserts = [_]Insert{
    .{ "put", 2 },                    .{ "putNoClobber", 2 },           .{ "putAssumeCapacity", 2 }, .{ "putAssumeCapacityNoClobber", 2 },
    .{ "fetchPut", 2 },               .{ "fetchPutAssumeCapacity", 2 }, .{ "getOrPutValue", 2 },     .{ "getOrPut", 1 },
    .{ "getOrPutAssumeCapacity", 1 },
};

/// Reports under `rule` each map keyed by one of `keyed`'s types, and, given `issued_why`, each
/// insert of an issued id into any other.
pub fn check(c: *Context, rule: Rule, keyed: []const Keyed, issued_why: ?[]const u8) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (try c.callsIn(c.file)) |call| {
        if (!try isMap(c, rule, call.node)) continue;
        const args = call.written orelse continue;
        if (args.len == 0) continue;
        if (keyed.len != 0) if (try keyedBy(c, rule, args[0], keyed)) |why| {
            try c.at(rule, tree.nodeMainToken(call.node), why);
            continue;
        };
        if (issued_why) |why| try issuedKeys(c, rule, call.node, why);
    }
}

/// Whether the call at `node` makes one of std's hash map types.
fn isMap(c: *Context, rule: Rule, node: Ast.Node.Index) Context.Error!bool {
    for (maps) |path| if (try Governed.callsStd(c, rule, node, path)) return true;
    return false;
}

/// What the first of `keyed` that names the type at `node`, through its aliases, says of it; null
/// where none does.
fn keyedBy(c: *Context, rule: Rule, node: Ast.Node.Index, keyed: []const Keyed) Context.Error!?[]const u8 {
    const named = switch (try c.definition(c.file, node)) {
        .decl => |decl| decl,
        .none => return null,
        .unknown => |why| {
            try c.undecidedAt(rule, c.project.at(c.file).file.tree.nodeMainToken(node), why);
            return null;
        },
    };
    const origin = switch (try c.origin(named)) {
        .decl => |decl| decl,
        .none => named,
        .unknown => return null,
    };
    for (keyed) |each| for (each.keys) |key| if (std.meta.eql(key, origin)) return each.why;
    return null;
}

/// Every insert into a holder of the map type `made` whose key is issued, reported as `why`.
fn issuedKeys(c: *Context, rule: Rule, made: Ast.Node.Index, why: []const u8) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    const holders = try holdersOf(c, made);
    if (holders.len == 0) return;
    var buffer: [1]Ast.Node.Index = undefined;
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const call = tree.fullCall(&buffer, node) orelse continue;
        if (tree.nodeTag(call.ast.fn_expr) != .field_access) continue;
        const receiver, const method = tree.nodeData(call.ast.fn_expr).node_and_token;
        // The receiver is declared with std's map type, so its method of an insert's name is
        // that insert.
        const from_last = for (inserts) |insert| {
            if (std.mem.eql(u8, tree.tokenSlice(method), insert[0])) break insert[1];
        } else continue;
        if (call.ast.params.len < from_last) continue;
        const held = switch (try c.definition(c.file, receiver)) {
            .decl => |decl| decl,
            .none => continue,
            .unknown => |unread| {
                try c.undecidedAt(rule, tree.nodeMainToken(node), unread);
                continue;
            },
        };
        for (holders) |holder| if (std.meta.eql(holder, held)) {
            if (try issued(c, node, call.ast.params[call.ast.params.len - from_last])) try c.at(rule, tree.nodeMainToken(node), why);
            break;
        };
    }
}

/// The fields and variables of the file declared with the map type `made`: `name: T`,
/// `var name: T`, `var name = T.init(...)` or `T.empty`, `T` the call itself or a `const` given it.
fn holdersOf(c: *Context, made: Ast.Node.Index) Context.Error![]const binding.Decl {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var holders: std.ArrayList(binding.Decl) = .empty;
    for (model.declarations, 0..) |record, i| {
        const decl: binding.Decl = .{ .file = c.file, .index = @fromBackingInt(@intCast(i)) };
        switch (record.kind) {
            .field => {
                const field = model.containerField(tree, record.node) orelse continue;
                const written = field.ast.type_expr.unwrap() orelse continue;
                if (try isType(c, written, made)) try holders.append(c.allocator, decl);
            },
            .variable => {
                const variable = tree.fullVarDecl(record.node) orelse continue;
                if (variable.ast.type_node.unwrap()) |written| {
                    if (try isType(c, written, made)) try holders.append(c.allocator, decl);
                } else if (variable.ast.init_node.unwrap()) |value| {
                    if (try madeFrom(c, value, made)) try holders.append(c.allocator, decl);
                }
            },
            .function, .parameter, .capture => {},
        }
    }
    return holders.items;
}

/// Whether `node` spells the map type: the call `made`, or a name for a `const` given it.
fn isType(c: *Context, node: Ast.Node.Index, made: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const at = syntax.ungrouped(tree, node);
    if (at == made) return true;
    const named = switch (try c.definition(c.file, at)) {
        .decl => |decl| decl,
        .none, .unknown => return false,
    };
    if (named.file != c.file) return false;
    const record = model.declarations[@backingInt(named.index)];
    if (record.kind != .variable) return false;
    const variable = tree.fullVarDecl(record.node) orelse return false;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const) return false;
    const value = variable.ast.init_node.unwrap() orelse return false;
    return syntax.ungrouped(tree, value) == made;
}

/// Whether `value` makes a map of the type: `T.empty`, `T.init(...)`, `T.initContext(...)`.
fn madeFrom(c: *Context, value: Ast.Node.Index, made: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    var at = syntax.ungrouped(tree, value);
    var buffer: [1]Ast.Node.Index = undefined;
    if (tree.fullCall(&buffer, at)) |call| at = call.ast.fn_expr;
    if (tree.nodeTag(at) != .field_access) return false;
    return isType(c, tree.nodeData(at).node_and_token[0], made);
}

/// Whether `key`, given at the insert `at`, is a counter the function holding `at` steps up, or
/// a local `const` made from one: an id the map's owner issues.
fn issued(c: *Context, at: Ast.Node.Index, key: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const body = functionBody(c, at) orelse return false;
    const counter = try madeOf(c, unwrapped(tree, key), body);
    for (0..tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        if (!within(tree, tree.firstToken(node), body)) continue;
        const step = syntax.assignment(tree, node) orelse continue;
        const operator = step.operator orelse continue;
        if (operator != .add and operator != .add_wrap) continue;
        const by = switch (try c.comptimeValue(c.file, step.value)) {
            .value => |value| value,
            // Not reached: `issuedKeys` counted the insert, which is in the same function.
            .open, .not_reached => continue,
        };
        if (by != .integer or by.integer <= 0) continue;
        if (try c.samePlace(c.file, step.target, counter) == .yes) return true;
    }
    return false;
}

/// What a local `const` of the function's `body` named by `node` is made from
/// (`const id = self.next;`), else `node`.
fn madeOf(c: *Context, node: Ast.Node.Index, body: Ast.Node.Index) Context.Error!Ast.Node.Index {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    const named = switch (try c.definition(c.file, node)) {
        .decl => |decl| decl,
        .none, .unknown => return node,
    };
    if (named.file != c.file) return node;
    const record = model.declarations[@backingInt(named.index)];
    if (record.kind != .variable) return node;
    const variable = tree.fullVarDecl(record.node) orelse return node;
    if (tree.tokenTag(variable.ast.mut_token) != .keyword_const or !within(tree, variable.ast.mut_token, body)) return node;
    return unwrapped(tree, variable.ast.init_node.unwrap() orelse return node);
}

/// The body of the function whose body holds `node`.
fn functionBody(c: *Context, node: Ast.Node.Index) ?Ast.Node.Index {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var at = model.parentOf(node);
    while (at) |parent| : (at = model.parentOf(parent)) {
        if (tree.nodeTag(parent) == .fn_decl) return tree.nodeData(parent).node_and_node[1];
    }
    return null;
}

/// `node` past what keeps its value as an id: parentheses, `@enumFromInt`, `@intCast`,
/// `@truncate`, `@as`'s value.
fn unwrapped(tree: *const Ast, node: Ast.Node.Index) Ast.Node.Index {
    var at = syntax.ungrouped(tree, node);
    var buffer: [2]Ast.Node.Index = undefined;
    while (true) {
        const name = syntax.builtinName(tree, at) orelse return at;
        const args = syntax.builtinArgs(tree, at, &buffer);
        const kept = for ([_][]const u8{ "@enumFromInt", "@intCast", "@truncate", "@as" }) |each| {
            if (std.mem.eql(u8, name, each)) break true;
        } else false;
        if (!kept or args.len == 0) return at;
        at = syntax.ungrouped(tree, args[args.len - 1]);
    }
}

fn within(tree: *const Ast, token: Ast.TokenIndex, body: Ast.Node.Index) bool {
    return token >= tree.firstToken(body) and token <= tree.lastToken(body);
}

const one_rule = @import("one_rule_test.zig");

/// A std holding the hash map types, as std's root aliases them.
const fixture_std =
    \\pub const hash_map = struct {
    \\    pub fn AutoHashMapUnmanaged(comptime K: type, comptime V: type) type { return struct { k: K, v: V, pub const empty: @This() = undefined; pub fn put(m: *@This(), gpa: anytype, k: K, v: V) !void { _ = m; _ = gpa; _ = k; _ = v; } }; }
    \\    pub fn AutoHashMap(comptime K: type, comptime V: type) type { return struct { k: K, v: V, pub fn init(gpa: anytype) @This() { _ = gpa; return undefined; } pub fn put(m: *@This(), k: K, v: V) !void { _ = m; _ = k; _ = v; } }; }
    \\};
    \\pub const AutoHashMapUnmanaged = hash_map.AutoHashMapUnmanaged;
    \\pub const AutoHashMap = hash_map.AutoHashMap;
;

/// A package of handle containers: a pool's key where it keeps a generation, else its bare index,
/// and a dense map keyed by such a pool's key. Its `lint_rules` name both.
const fixture_pools =
    \\pub const Options = struct { generation: ?type = null };
    \\pub fn Slots(comptime T: type, comptime Tag: type, comptime options: Options) type { return if (options.generation) |G| Keyed(T, Tag, G) else Indexed(T, Tag); }
    \\fn Indexed(comptime T: type, comptime Tag: type) type { return struct { t: T, pub const Handle = enum(u32) { _, const Brand = Tag; }; }; }
    \\fn Keyed(comptime T: type, comptime Tag: type, comptime G: type) type { return struct { t: T, pub const Key = struct { pub const Brand = Tag; index: usize, generation: G }; pub const Handle = Key; }; }
    \\pub fn Dense(comptime T: type, comptime Tag: type) type { return struct { t: T, const Primary = Slots(usize, Tag, .{ .generation = u64 }); pub const Key = Primary.Key; }; }
    \\pub const lint_rules = .{
    \\    .version = 3,
    \\    .rules = .{.{ .id = .X005, .name = "handle maps", .kind = .hygiene, .reads = .layouts, .default = true, .purpose = "p" }},
    \\    .layouts = .{
    \\        .{ .rule = .X005, .layout = .keyed_by, .keys = .{ .{ .generic = Slots, .member = .Key }, .{ .generic = Dense, .member = .Key } }, .with = Dense, .why = "beside" },
    \\        .{ .rule = .X005, .layout = .issued_keys, .with = Dense, .why = "dense" },
    \\    },
    \\};
;

/// Both layouts, as the project's third file, `fixture_pools`, declares them.
fn checkDeclared(c: *Context, rule: Rule) Context.Error!void {
    var keyed: std.ArrayList(Keyed) = .empty;
    var issued_why: ?[]const u8 = null;
    for ((try c.packageRules(c.project.sources[2].id)).layouts) |layout| switch (layout.form) {
        .keyed_by => |keys| try keyed.append(c.allocator, .{ .keys = keys, .why = layout.why }),
        .issued_keys => issued_why = layout.why,
        .freed_each => {},
    };
    return check(c, rule, keyed.items, issued_why);
}

/// The layouts' sites in `source`, a file that imports the package, each reported as `why`.
fn expectFindings(source: []const u8, why: []const u8, expected: usize) !void {
    const gpa = std.testing.allocator;
    var project = try Project.init(gpa, &.{
        .{ .name = "fixture", .stem = "Fixture", .bytes = source },
        .{ .name = "standard", .bytes = fixture_std, .selected = false },
        .{ .name = "pools", .package = "pools", .fingerprint = 7, .bytes = fixture_pools, .selected = false },
    }, &.{ .{ .from = 0, .target = 1, .spelling = "std" }, .{ .from = 0, .target = 2, .spelling = "pools" } }, .{});
    defer project.deinit();
    var found = try one_rule.run(gpa, &project, project.sources[0].id, checkDeclared);
    defer found.deinit(gpa);
    try std.testing.expectEqual(expected, found.messages.items.len);
    for (found.messages.items) |message| try std.testing.expectEqualStrings(why, message);
    try std.testing.expectEqual(@as(usize, 0), found.refused);
}

const prelude = "const std = @import(\"std\"); const pools = @import(\"pools\"); const Tag = struct {};\n";

test "handle maps: a std map keyed by another container's keys reported" {
    try expectFindings(prelude ++ "const Things = pools.Dense(u32, Tag); const S = struct { names: std.AutoHashMapUnmanaged(Things.Key, []const u8) = .empty };", "beside", 1);
    try expectFindings(prelude ++ "const Pool = pools.Slots(u32, Tag, .{ .generation = u64 }); const Key = Pool.Key; const S = struct { a: std.AutoHashMapUnmanaged(Key, u8) = .empty, b: std.AutoHashMap(Pool.Key, u8) };", "beside", 2);
}

test "handle maps: a std map keyed by a value, or by a Key the package does not declare, not reported" {
    try expectFindings(prelude ++ "const Mine = struct { pub const Key = u32; }; const S = struct { m: std.AutoHashMapUnmanaged(Mine.Key, u8) = .empty, n: std.AutoHashMapUnmanaged([4]u8, u8) = .empty };", "dense", 0);
}

test "handle maps: a std map keyed by ids its owner issues reported" {
    // A local map, the counter stepped after the put.
    try expectFindings(prelude ++ "pub fn f(gpa: anytype) !void { var map: std.AutoHashMapUnmanaged(u64, u64) = .empty; var next: u64 = 0; try map.put(gpa, next, 1); next += 1; }", "dense", 1);
    // A managed map made by init, the key the counter itself.
    try expectFindings(prelude ++ "pub fn f(gpa: anytype) !void { var map = std.AutoHashMap(u32, u8).init(gpa); var n: u32 = 0; while (n < 4) { try map.put(n, 0); n += 1; } }", "dense", 1);
    // A map through a type const, the id a local const made from the counter through @enumFromInt.
    try expectFindings(prelude ++ "const Id = enum(u32) { _ }; const Ids = std.AutoHashMapUnmanaged(Id, u8); pub fn f(gpa: anytype) !void { var ids: Ids = .empty; var next: u32 = 0; const id: Id = @enumFromInt(next); next +%= 1; try ids.put(gpa, id, 0); }", "dense", 1);
}

test "handle maps: ids handed in, stepped elsewhere or down, and a put on another value not reported" {
    try expectFindings(prelude ++ "pub fn f(gpa: anytype, id: u32) !void { var map: std.AutoHashMapUnmanaged(u32, u8) = .empty; try map.put(gpa, id, 0); }", "dense", 0);
    try expectFindings(prelude ++ "var next: u32 = 0; fn step() void { next += 1; } pub fn f(gpa: anytype) !void { var map: std.AutoHashMapUnmanaged(u32, u8) = .empty; try map.put(gpa, next, 0); }", "dense", 0);
    try expectFindings(prelude ++ "pub fn f(gpa: anytype) !void { var map: std.AutoHashMapUnmanaged(u64, u64) = .empty; var next: u64 = 9; try map.put(gpa, next, 1); next -= 1; }", "dense", 0);
    try expectFindings(prelude ++ "const Fs = struct { pub fn put(_: *Fs, id: u32, v: u8) !void { _ = id; _ = v; } }; pub fn f(fs: *Fs) !void { var id: u32 = 0; try fs.put(id, 0); id += 1; }", "dense", 0);
}

test "handle maps: an indexed pool's handle, a bare index, not reported" {
    try expectFindings(prelude ++ "const Pool = pools.Slots(u32, Tag, .{}); const S = struct { m: std.AutoHashMapUnmanaged(Pool.Handle, u8) = .empty };", "dense", 0);
}

test "handle maps: a field reached through a parameter is the compilation's to type, so a plain run is silent" {
    // test/soundness/X005/field/issued_ids reports it with the compiled facts.
    try expectFindings(prelude ++ "const Id = enum(u32) { _ }; const S = struct { ids: std.AutoHashMapUnmanaged(Id, u8) = .empty, next: u32 = 0, pub fn add(self: *S, gpa: anytype) !Id { const id: Id = @enumFromInt(self.next); self.next += 1; try self.ids.put(gpa, id, 0); return id; } };", "dense", 0);
}
