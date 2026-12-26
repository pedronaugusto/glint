//! P007: the operations Zig leaves unchecked, a ban outside the seams a project declares. Inline
//! assembly; `@setRuntimeSafety` off in a build that keeps the checks; the pointer conversions no
//! build checks (`@ptrCast`, `@alignCast`, `@constCast`, `@volatileCast`, `@addrSpaceCast`,
//! `@ptrFromInt`); an `extern` declaration and `@extern`; `noalias`; `@setFloatMode(.optimized)`;
//! C variadic arguments (`@cVaStart`, `@cVaArg`, `@cVaCopy`, `@cVaEnd`); arithmetic on, indexing
//! or slicing of a many-item or C pointer, which carries no length (a slice's `.ptr` is one);
//! std's `mem.bytesAsValue` and
//! `mem.bytesAsSlice`, a reinterpretation by another name; and any member of std's raw OS and C
//! bindings (`std.c`, `std.os.linux`, `std.os.windows`, and `std.posix.system`, one of them by
//! target), which the program reaches past std's checked layer; and an import of a module a build
//! step makes (translate-c's C bindings, a Run step's output), which glint reads none of.
//! Production code only; an
//! operation the program runs only as it compiles has none of these dangers, but for assembly,
//! `@extern` and `@ptrFromInt`, whose symbol or address the program uses where it runs. Zig's two
//! interface idioms are not read, as neither has an alternative: `@fieldParentPtr`, bare or as the
//! operand of an `@alignCast` (`@alignCast(@fieldParentPtr("f", p))`), read as one: both spellings
//! make the same parent-pointer claim, neither proves the field pointer was taken from that parent,
//! and the `@alignCast` adds a runtime check where Zig already proved the alignment as it compiled,
//! so a rule that read one spelling would push code toward the worse one; it is std's own
//! interface idiom (std.Io's readers and writers recovering their state), which glint cannot tell
//! from a misuse; and a
//! `@ptrCast`, with or without the `@alignCast` inside it, from a `*anyopaque` to a pointer to one
//! item (either optional or not), how std.mem.Allocator's `ptr`, std.Io's `userdata` and every hand-written vtable recover
//! their owner. A `@ptrCast` from `*anyopaque` to a slice or a many-item pointer stays a finding.
const std = @import("std");
const binding = @import("binding.zig");
const Context = @import("RuleContext.zig");
const Governed = @import("Governed.zig");
const Typed = @import("Typed.zig");
const syntax = @import("syntax.zig");
const Model = @import("Model.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig").Rule;
const slashed = @import("Rule.zig").slashed;

const Ast = std.zig.Ast;

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const token = tree.nodeMainToken(node);
        switch (tag) {
            // Global assembly (`comptime { asm (...) }`) too: it defines what the program calls.
            .asm_simple, .@"asm" => {
                if (!c.inTest(token)) try c.at(rule, token, "inline assembly: no check of what it reads or writes; keep it behind the package's one seam with its reason");
                continue;
            },
            else => {},
        }
        const name = syntax.builtinName(tree, node) orelse continue;
        if (c.inTest(token)) continue;
        // A symbol bound or an address made as the program compiles is still called or
        // dereferenced where it runs (`const reg: *volatile u32 = @ptrFromInt(0x4000_0000);`).
        if (std.mem.eql(u8, name, "@extern")) {
            try c.at(rule, token, "@extern: a symbol whose definition Zig does not check; only the raw call, at the package's seam");
            continue;
        }
        if (std.mem.eql(u8, name, "@ptrFromInt")) {
            // Inside a cast written around it, the outer one is the site where that one is read.
            if (!nestedCast(c, tree, node) or !try atRuntime(c, node)) try c.at(rule, token, "@ptrFromInt: a pointer conversion no build checks");
            continue;
        }
        // Any member of a raw binding, named by `@field` (`@field(std.c, "getpid")`).
        if (std.mem.eql(u8, name, "@field")) {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, node, &buffer);
            if (args.len == 2) switch (try namespaceBinding(c, try c.resolveIn(c.file, args[0]))) {
                .binding => |raw| try c.at(rule, token, try c.allocator.print("std.{s}: a raw binding past std's checked layer; only at the package's seam", .{raw})),
                .none => {},
                .unknown => |why| try c.unknownAt(rule, token, why),
            };
            continue;
        }
        if (!try atRuntime(c, node)) continue;
        if (std.mem.eql(u8, name, "@setRuntimeSafety")) {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, node, &buffer);
            if (args.len != 1) continue;
            // A condition on the build mode: off in the modes whose checks it turns off. A mode
            // that builds without them (fast, small) loses nothing to it.
            const on = (try Model.modes(c.allocator, tree, &c.project.at(c.file).model, args[0], 0)) orelse {
                try c.at(rule, token, "@setRuntimeSafety on a value the build mode does not decide: the checks cannot be shown to stay on; only a measured hot loop validated at its boundary");
                continue;
            };
            // Off in every mode (`false`, a constant that holds it).
            if (on.count() == 0) {
                try c.at(rule, token, "@setRuntimeSafety(false): bounds, overflow and union checks off; only a measured hot loop validated at its boundary");
                continue;
            }
            var off: Model.Modes = .initMany(&.{ .debug, .safe });
            off.setIntersection(on.complement());
            var it = off.iterator();
            const first = it.next() orelse continue;
            const names = if (it.next() != null) "debug and safe" else @tagName(first);
            try c.at(rule, token, try c.allocator.print("@setRuntimeSafety off in {s} builds: bounds, overflow and union checks off where the build keeps them; only a measured hot loop validated at its boundary", .{names}));
            continue;
        }
        // An address read out of a pointer (`@intFromPtr`) is never undefined behavior.
        // A cast written straight inside another (`@ptrCast(@alignCast(p))`) is one conversion:
        // the outermost is its site, so one suppression names it.
        if (pointerCast(name) and !nestedCast(c, tree, node) and !recovery(tree, node, name)) switch (try ownerRecovery(c, tree, node, name)) {
            .yes => {},
            .no => try c.at(rule, token, try c.allocator.print("{s}: a pointer conversion no build checks", .{name})),
            // A type the exemption reads is not known: no pass and no finding, counted.
            .unknown => |why| try c.unknownAt(rule, token, why),
        };
        if (std.mem.startsWith(u8, name, "@cVa")) try c.at(rule, token, try c.allocator.print("{s}: C variadic arguments read as whatever type the program names, which no build checks", .{name}));
        if (std.mem.eql(u8, name, "@setFloatMode")) {
            var buffer: [2]Ast.Node.Index = undefined;
            const args = syntax.builtinArgs(tree, node, &buffer);
            if (args.len != 1) continue;
            // The mode is a compile-time value, read as the program fixes it: written (`.optimized`),
            // through a constant holding it, or by its full name (`std.builtin.FloatMode.optimized`).
            switch (try c.comptimeValue(c.file, args[0])) {
                // The mode std's `FloatMode` names, the place the builtin fixes.
                .value => |mode| switch (try Governed.stdTag(c, args[0], mode, "builtin.FloatMode.optimized", true) orelse {
                    try c.unknownAt(rule, token, .unresolved);
                    continue;
                }) {
                    true => try c.at(rule, token, "@setFloatMode(.optimized): float results no build checks; only a measured hot loop validated at its boundary"),
                    false => {},
                },
                // Not fixed where it is written: a `comptime` parameter's is the instantiation's to
                // decide; anything else (a build's choice) glint does not read, and says so.
                .open => {
                    var root = args[0];
                    while (tree.nodeTag(root) == .field_access) root = tree.nodeData(root).node_and_token[0];
                    const value = try c.resolveIn(c.file, args[0]);
                    try c.unknownAt(rule, token, if (c.comptimeParameter(c.file, root)) .generic else if (value == .unknown) value.unknown else .unsupported);
                },
                .not_reached => try c.unknownAt(rule, token, .not_reached),
            }
        }
    }
    const model = &c.project.at(c.file).model;
    for (model.declarations) |decl| {
        if (decl.kind != .variable and decl.kind != .function) continue;
        const token: ?Ast.TokenIndex = if (decl.kind == .function) blk: {
            var buffer: [1]Ast.Node.Index = undefined;
            break :blk (tree.fullFnProto(&buffer, decl.node) orelse continue).extern_export_inline_token;
        } else (tree.fullVarDecl(decl.node) orelse continue).extern_export_token;
        const keyword = token orelse continue;
        if (tree.tokenTag(keyword) != .keyword_extern or c.inTest(decl.token)) continue;
        try c.at(rule, keyword, try c.allocator.print("extern '{s}': a declaration whose definition Zig does not check; only the raw call, at the package's seam", .{decl.name}));
    }
    for (0..tree.tokens.len) |raw| {
        const token: Ast.TokenIndex = @intCast(raw);
        if (tree.tokenTag(token) != .keyword_noalias or c.inTest(token)) continue;
        try c.at(rule, token, "noalias: a promise of no aliasing no build checks");
    }
    try lengthless(c, rule);
    try reinterpreted(c, rule);
    try rawBindings(c, rule);
    try externalImports(c, rule);
}

/// An import of a module whose bytes a build step makes (`Project.Input.external`: translate-c's
/// C bindings, a Run step's output): glint reads none of it, so what the program reaches through
/// it, a C function among it, is no site of its own. The import is the one site, which a seam
/// declaration answers. Production code only.
fn externalImports(c: *Context, rule: Rule) Context.Error!void {
    const held = c.project.at(c.file);
    const tree = &held.file.tree;
    for (held.model.import_nodes) |node| {
        const token = tree.nodeMainToken(node);
        if (!std.mem.eql(u8, tree.tokenSlice(token), "@import") or c.inTest(token)) continue;
        const value = try c.imported(c.file, node);
        if (value != .unknown or value.unknown != .external) continue;
        try c.at(rule, token, "an import of a module a build step makes (translate-c's C bindings, a Run step's output), which glint reads none of: only at the package's seam");
    }
}

fn pointerCast(name: []const u8) bool {
    for ([_][]const u8{ "@ptrCast", "@alignCast", "@constCast", "@volatileCast", "@addrSpaceCast", "@ptrFromInt" }) |cast| if (std.mem.eql(u8, name, cast)) return true;
    return false;
}

/// Whether the cast at `node` is a `@ptrCast` (of an `@alignCast` or not) of a value typed
/// `*anyopaque` (`?*anyopaque`, `*const anyopaque` alike) to a pointer to one item, in every
/// instance the compilation makes of its function.
fn ownerRecovery(c: *Context, tree: *const Ast, node: Ast.Node.Index, name: []const u8) Context.Error!binding.Is {
    if (!std.mem.eql(u8, name, "@ptrCast")) return .no;
    var operand = only(tree, node) orelse return .no;
    if (std.mem.eql(u8, syntax.builtinName(tree, operand) orelse "", "@alignCast")) operand = only(tree, operand) orelse return .no;
    // The idiom casts the pointer itself: another cast inside it (`@ptrCast(@constCast(ctx))`) is
    // one more conversion, whatever the types.
    if (syntax.builtinName(tree, operand)) |inner| if (pointerCast(inner)) return .no;
    const from = pointsAtOne(try c.resolveIn(c.file, operand), .operand);
    if (from != .yes) return from;
    return pointsAtOne(try c.castType(c.file, node), .result);
}

/// Whether each part of `value` (a type function's method has one per instance: `*Self` of each)
/// is a pointer to one item, optional or not, for a recovery's operand one of `anyopaque`: no
/// where a part is none, unknown where one is not known.
fn pointsAtOne(value: Typed.Value, end: enum { operand, result }) binding.Is {
    var unknown: ?binding.Unknown = null;
    for (Typed.valueParts(&value)) |part| switch (part) {
        .pointer => |pointer| {
            if (pointer.size != .one) return .no;
            if (end == .result) continue;
            if (pointer.child.* != .primitive or !std.mem.eql(u8, pointer.child.primitive, "anyopaque")) return .no;
        },
        // `?*T` claims of the memory what `*T` does.
        .optional => |held| switch (pointsAtOne(held.*, end)) {
            .yes => {},
            .no => return .no,
            .unknown => |why| unknown = why,
        },
        .unknown => |why| unknown = why,
        .primitive, .container, .instance, .function, .array, .error_union, .error_set => return .no,
        .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
    };
    return if (unknown) |why| .{ .unknown = why } else .yes;
}

/// A builtin call's one argument, past parentheses.
fn only(tree: *const Ast, node: Ast.Node.Index) ?Ast.Node.Index {
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 1) return null;
    var operand = args[0];
    while (tree.nodeTag(operand) == .grouped_expression) operand = tree.nodeData(operand).node_and_token[0];
    return operand;
}

/// Whether the cast at `node` is `@alignCast` of a `@fieldParentPtr`, past parentheses.
fn recovery(tree: *const Ast, node: Ast.Node.Index, name: []const u8) bool {
    if (!std.mem.eql(u8, name, "@alignCast")) return false;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, node, &buffer);
    if (args.len != 1) return false;
    var operand = args[0];
    while (tree.nodeTag(operand) == .grouped_expression) operand = tree.nodeData(operand).node_and_token[0];
    return std.mem.eql(u8, syntax.builtinName(tree, operand) orelse return false, "@fieldParentPtr");
}

/// Whether the pointer cast at `node` is the operand of another, past parentheses.
fn nestedCast(c: *Context, tree: *const Ast, node: Ast.Node.Index) bool {
    const model = &c.project.at(c.file).model;
    var parent = model.parentOf(node) orelse return false;
    while (tree.nodeTag(parent) == .grouped_expression) parent = model.parentOf(parent) orelse return false;
    return pointerCast(syntax.builtinName(tree, parent) orelse return false);
}

/// Arithmetic on, or an index into, a many-item or C pointer: it carries no length to check.
fn lengthless(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, raw| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(raw));
        const operand: Ast.Node.Index, const what: []const u8 = if (syntax.arithmetic(tree, node)) |operation| switch (operation.operator) {
            // A pointer moves by `+` and `-` alone.
            .add, .sub, .add_wrap, .sub_wrap => .{ operation.left orelse continue, "arithmetic on" },
            else => continue,
        } else switch (syntax.formOf(tag)) {
            .array_access => .{ tree.nodeData(node).node_and_node[0], "an index into" },
            // A slice's length is the program's word: `p[0..n]` checks no `n` against the memory.
            .slice => .{ (tree.fullSlice(node) orelse continue).ast.sliced, "a slice of" },
            else => continue,
        };
        const token = tree.nodeMainToken(node);
        if (c.inTest(token) or !try atRuntime(c, node) or try c.guardedOut(c.file, node)) continue;
        if (prefetched(c, tree, node)) continue;
        const value = try c.resolveIn(c.file, operand);
        // Lengthless in any build's part is the finding; a part whose type is unknown may be a
        // many-item pointer: no pass.
        var lengthless_size: ?Typed.Size = null;
        var unknown: ?binding.Unknown = null;
        for (Typed.valueParts(&value)) |part| switch (part) {
            .pointer => |pointer| if (pointer.size == .many or pointer.size == .c) {
                lengthless_size = pointer.size;
                break;
            },
            .unknown => |why| unknown = why,
            .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
            else => {},
        };
        const size = lengthless_size orelse {
            if (unknown) |why| try c.unknownAt(rule, token, why);
            continue;
        };
        try c.at(rule, token, try c.allocator.print("{s} a {s} pointer, which carries no length to check", .{ what, if (size == .many) "many-item" else "C" }));
    }
}

/// Whether the address `node` gives (`p + 16`, or `p[i]`'s by `&p[i]`) is only `@prefetch`'s
/// pointer, past parentheses: a hint to the cache that reads and writes nothing, so no memory is
/// reached through it (warp's hash tables' `@prefetch(&table[h], ...)`).
fn prefetched(c: *Context, tree: *const Ast, node: Ast.Node.Index) bool {
    const model = &c.project.at(c.file).model;
    var at = node;
    var parent = model.parentOf(at) orelse return false;
    while (tree.nodeTag(parent) == .grouped_expression) : (parent = model.parentOf(at) orelse return false) at = parent;
    if (syntax.formOf(tree.nodeTag(node)) == .array_access) {
        if (syntax.formOf(tree.nodeTag(parent)) != .address_of) return false;
        at = parent;
        parent = model.parentOf(at) orelse return false;
        while (tree.nodeTag(parent) == .grouped_expression) : (parent = model.parentOf(at) orelse return false) at = parent;
    } else if (syntax.arithmetic(tree, node) == null) return false;
    if (!syntax.isBuiltin(tree, parent, "@prefetch")) return false;
    var buffer: [2]Ast.Node.Index = undefined;
    const args = syntax.builtinArgs(tree, parent, &buffer);
    return args.len != 0 and args[0] == at;
}

/// std's reinterpretations by name: `mem.bytesAsValue` and `mem.bytesAsSlice`. A reference spelling
/// one that does not resolve is no pass, as under any ban (`Context.unknownAt`).
fn reinterpreted(c: *Context, rule: Rule) Context.Error!void {
    // A std that declares neither has none to reference: silent, as a lookup that finds none is.
    var found: std.ArrayList(Governed.Governed) = .empty;
    for ([_][]const u8{ "mem.bytesAsValue", "mem.bytesAsSlice" }, 0..) |path, i| {
        const decls = switch (try Governed.declarations(c, "std", path)) {
            .decls => |decls| decls,
            .none => continue,
            // A std the run cannot read: the file's first token stands for every site of it.
            .unknown => |why| {
                try c.unknownAt(rule, 0, why);
                continue;
            },
        };
        try found.append(c.allocator, .{ .target = .{ .source = "std", .declaration = path, .production = true }, .index = i, .name = path["mem.".len..], .decls = decls, .symbol = null });
    }
    var sites: std.ArrayList(Governed.Site) = .empty;
    var unread: std.ArrayList(Governed.Unread) = .empty;
    try Governed.sitesLeaving(c, found.items, &sites, &unread);
    for (sites.items) |site| try c.atDefinition(rule, site.token, "a reinterpretation of bytes as another type no build checks", site.decl);
    const tree = &c.project.at(c.file).file.tree;
    for (unread.items) |missed| try c.unknownAt(rule, tree.firstToken(missed.node), missed.why);
}

/// A member of std's raw OS and C bindings, named where the program reaches it: a member access
/// whose holder is one of those namespaces (an alias of one is reported where it is used), or
/// may be in the build that compiles it (`std.posix.system`, std.c or std.os.linux by target).
fn rawBindings(c: *Context, rule: Rule) Context.Error!void {
    const tree = &c.project.at(c.file).file.tree;
    for (tree.nodes.items(.tag), 0..) |tag, raw| {
        if (tag != .field_access) continue;
        const node: Ast.Node.Index = @fromBackingInt(@intCast(raw));
        const member = tree.nodeData(node).node_and_token[1];
        // A branch no build compiles (`if (@hasDecl(H, "name"))` where `H` declares none) reads
        // nothing: what it names need not exist.
        if (c.inTest(member) or try c.guardedOut(c.file, node)) continue;
        switch (try namespaceBinding(c, try c.resolveIn(c.file, tree.nodeData(node).node_and_token[0]))) {
            .binding => |name| try c.at(rule, member, try c.allocator.print("std.{s}: a raw binding past std's checked layer; only at the package's seam", .{name})),
            .none => {},
            .unknown => |why| try c.unknownAt(rule, member, why),
        }
    }
}

/// The raw binding a holder is, or any build's choice of it is: a binding's namespace, the file
/// itself (or a file of its directory), never a type it declares, so a constant std's portable
/// layer takes from it (`std.posix.E.AGAIN`) is none. Unknown where the holder is.
const Binding = union(enum) { binding: []const u8, none, unknown: binding.Unknown };
fn namespaceBinding(c: *Context, value: Typed.Value) Context.Error!Binding {
    for (Typed.valueParts(&value)) |part| switch (part) {
        .container => |container| {
            if (container.scope != c.rootOf(container.file).scope) continue;
            if (try bindingOf(c, container.file)) |raw| return .{ .binding = raw };
        },
        .unknown => |why| return .{ .unknown = why },
        .alternatives => unreachable, // unreachable: valueParts gives no choice as a part
        else => {},
    };
    return .none;
}

/// Which raw binding a std file is, if one: `c`, `os.linux` or `os.windows`, or a file of theirs.
fn bindingOf(c: *Context, file: Project.FileId) Context.Error!?[]const u8 {
    if (!try c.standard(file)) return null;
    // std's files are named as the run found them: on Windows with `\` between their parts.
    const name = try slashed(c.allocator, c.project.at(file).input.name);
    for ([_]struct { []const u8, []const u8 }{ .{ "std/c.zig", "c" }, .{ "std/os/linux.zig", "os.linux" }, .{ "std/os/windows.zig", "os.windows" } }) |each| {
        if (std.mem.endsWith(u8, name, each[0])) return each[1];
        // A file of the binding's own directory (`std/os/linux/io_uring.zig`).
        const directory = each[0][0 .. each[0].len - ".zig".len];
        if (std.mem.find(u8, name, try c.allocator.print("{s}/", .{directory})) != null) return each[1];
    }
    return null;
}

/// Whether the code at `node` runs when the program runs: inside a function's body that does
/// not return `type`, outside any `comptime` block, any `comptime` variable's value and any
/// container's declarations nested there. A container-level value or a field's default is evaluated as the program compiles.
fn atRuntime(c: *const Context, node: Ast.Node.Index) Context.Error!bool {
    const tree = &c.project.at(c.file).file.tree;
    const model = &c.project.at(c.file).model;
    var at = node;
    while (model.parentOf(at)) |parent| : (at = parent) {
        switch (tree.nodeTag(parent)) {
            .@"comptime" => return false,
            .test_decl => return true,
            .fn_decl => {
                var buffer: [1]Ast.Node.Index = undefined;
                const proto = tree.fullFnProto(&buffer, tree.nodeData(parent).node_and_node[0]) orelse return true;
                const result = proto.ast.return_type.unwrap() orelse return true;
                return !try c.typeIsType(c.file, result);
            },
            else => {
                if (tree.fullVarDecl(parent)) |declared| if (declared.comptime_token != null) return false;
                var buffer: [2]Ast.Node.Index = undefined;
                if (tree.fullContainerDecl(&buffer, parent) != null) return false;
            },
        }
    }
    return false;
}

test "the owner recovery is read in each instance of its function: a pointer to one item in all, and from anyopaque in all" {
    const word: Typed.Value = .{ .primitive = "u32" };
    const wide: Typed.Value = .{ .primitive = "u64" };
    const erased: Typed.Value = .{ .primitive = "anyopaque" };
    const one: Typed.Value = .{ .pointer = .{ .child = &word, .size = .one } };
    const other: Typed.Value = .{ .pointer = .{ .child = &wide, .size = .one } };
    const many: Typed.Value = .{ .pointer = .{ .child = &wide, .size = .many } };
    const context: Typed.Value = .{ .pointer = .{ .child = &erased, .size = .one } };
    const optional: Typed.Value = .{ .optional = &context };
    try std.testing.expect(pointsAtOne(.{ .alternatives = &.{ one, other } }, .result) == .yes);
    try std.testing.expect(pointsAtOne(.{ .alternatives = &.{ one, many } }, .result) == .no);
    try std.testing.expect(pointsAtOne(.{ .alternatives = &.{ context, optional } }, .operand) == .yes);
    try std.testing.expect(pointsAtOne(.{ .alternatives = &.{ context, one } }, .operand) == .no);
    // A function that returns its owner or null (`?*Owner`) recovers it alike; an optional slice or
    // many-item pointer is no owner.
    const maybe_one: Typed.Value = .{ .optional = &one };
    const maybe_many: Typed.Value = .{ .optional = &many };
    try std.testing.expect(pointsAtOne(maybe_one, .result) == .yes);
    try std.testing.expect(pointsAtOne(.{ .alternatives = &.{ one, maybe_one } }, .result) == .yes);
    try std.testing.expect(pointsAtOne(maybe_many, .result) == .no);
    try std.testing.expectEqual(binding.Unknown.untyped, pointsAtOne(.{ .unknown = .untyped }, .result).unknown);
}
