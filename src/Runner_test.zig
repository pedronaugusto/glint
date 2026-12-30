//! Compatibility contracts use complete contrasting source inputs and stable IDs.
const std = @import("std");
const glint = @import("glint");
/// What a suppression's comment opens with, the rules it names following it.
const ignore = "// " ++ glint.suppression_keyword ++ ": ";

fn check(rule: glint.Rule, source: []const u8, expected: usize) !void {
    // Each module the fixture imports by name is an empty file of the run: an import no mapping
    // names stops it, and these fixtures read what a module's name gives, not what it holds.
    var inputs: std.ArrayList(glint.Project.Input) = .empty;
    defer inputs.deinit(std.testing.allocator);
    var imports: std.ArrayList(glint.Project.Import) = .empty;
    defer imports.deinit(std.testing.allocator);
    // The fixture is its own package's root: the public surface Z012 reads is what it reaches.
    try inputs.append(std.testing.allocator, .{ .name = "fixture", .stem = "Fixture", .bytes = source, .exported = true });
    var rest = source;
    while (std.mem.find(u8, rest, "@import(\"")) |at| {
        rest = rest[at + "@import(\"".len ..];
        const name = rest[0 .. std.mem.findScalar(u8, rest, '"') orelse break];
        if (std.mem.endsWith(u8, name, ".zig") or std.mem.endsWith(u8, name, ".zon") or std.mem.eql(u8, name, "builtin") or std.mem.eql(u8, name, "std")) continue;
        const known = for (imports.items) |each| {
            if (std.mem.eql(u8, each.spelling, name)) break true;
        } else false;
        if (known) continue;
        try imports.append(std.testing.allocator, .{ .from = 0, .spelling = name, .target = inputs.items.len });
        try inputs.append(std.testing.allocator, .{ .name = name, .bytes = "", .selected = false });
    }
    var project = try glint.Project.init(std.testing.allocator, inputs.items, imports.items, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(rule, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(expected, report.diagnostics.len);
    try std.testing.expect(report.complete);
}

test "compatibility Z011 finds deprecated calls at every expression position" {
    const source =
        \\const d = @import("dep");
        \\pub fn run(flag: bool) u8 {
        \\    const x = .{ .value = d.old() };
        \\    defer _ = d.old();
        \\    const y = if (flag) d.old() else d.modern(d.old());
        \\    const z = switch (y) { 0 => d.old(), else => x.value };
        \\    return d.modern(d.old()) + z;
        \\}
        \\comptime { _ = d.old(); }
    ;
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = source },
        .{ .name = "dep", .selected = false, .bytes = "/// Deprecated: use modern.\npub fn old() u8 { return 1; } pub fn modern(x: u8) u8 { return x; }" },
    }, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{}); // safe: fixture constants and bounded output lengths fit the asserted integer widths.
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z011, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 7), report.diagnostics.len); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expect(report.complete);
}

test "compatibility byte line length counts CRLF content and file-struct stem" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "opaque", .stem = "bad_name", .bytes = "value: u8,\r\n" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z024, true);
    config.set(.Z009, true);
    config.max_line_length = 10;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expectEqual(glint.Rule.Z009, report.diagnostics[0].rule);
    try std.testing.expect(report.complete);
}

test "compatibility Z016 splits only conjunction of the mapped standard assertion" {
    const root = "const std = @import(\"std\"); const assert = std.debug.assert; pub fn f(a: bool, b: bool) void { assert(a and b); assert(a or b); }";
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = root },
        .{ .name = "standard", .bytes = "pub const debug = struct { pub fn assert(ok: bool) void { _ = ok; } };", .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{}); // safe: fixture constants and bounded output lengths fit the asserted integer widths.
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z016, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expect(report.complete);
    try check(.Z016, "const std = struct { const debug = struct { fn assert(ok: bool) void { _ = ok; } }; }; pub fn f(a: bool, b: bool) void { std.debug.assert(a and b); }", 0);
}

test "compatibility deprecation follows aliases and symbolic returned containers" {
    try check(.Z011, "/// Deprecated: use fresh.\nfn old() void {} const alias = old; pub fn run() void { alias(); }", 1);
    try check(.Z011, "fn Factory(comptime T: type) type { return struct { value: T,\n /// Deprecated: use fresh.\n pub fn old() void {} }; } const S = Factory(u8); pub fn run() void { S.old(); }", 1);
    try check(.Z011, "/// Not deprecated.\nfn old() void {} pub fn run() void { old(); _ = \"Deprecated: string\"; }", 0);
}

test "compatibility Z024 reports bytes exceeding the configured boundary" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "line", .bytes = "// 12345678\r\n" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z024, true);
    config.max_line_length = 10;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expectEqual(@as(u32, 10), report.diagnostics[0].span.start); // safe: explicit compile-time type selection; the value is representable in that type.
}

test "compatibility strict stale suppressions are incomplete" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "root", .bytes = ignore ++ "Z013 -- stale regression site\npub const x = 1;" }}, &.{}, .{});
    defer project.deinit();
    const config: glint.Config = .{ .strict_suppressions = true };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 1), report.stale_suppressions); // safe: explicit compile-time type selection; the value is representable in that type.
    try std.testing.expectEqualStrings("Z013", report.stale[0].name);
    try std.testing.expectEqual(@as(u32, 1), report.stale[0].span.line); // safe: explicit compile-time type selection; the value is representable in that type.
    // A rule that does not run shows nothing about its suppressions.
    var unjudged = try glint.run(std.testing.allocator, &project, .{ .config = .{ .strict_suppressions = true, .enabled = .empty } });
    defer unjudged.deinit();
    try std.testing.expectEqual(@as(usize, 0), unjudged.stale_suppressions); // safe: explicit compile-time type selection; the value is representable in that type.
}

test "a file the rules did not read keeps its suppressions, under --fix too, and its seam is not stale" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program = "fn g() !void {}\npub fn f() void {\n    " ++ ignore ++ "Z026 -- the cache is advisory\n    g() catch {};\n}\n";
    var config = glint.Config.none();
    config.set(.Z026, true);
    config.set(.P007, true);
    config.seams = &.{.{ .module = "src", .rules = &.{"P007"}, .reason = "the runtime's seam" }};
    // An unused local, which Zig's lowering refuses, and a statement its parser does.
    for ([_][]const u8{ program ++ "fn h() void {\n    const unused = 1;\n}\n", program ++ "fn h() void {\n    const = 1;\n}\n" }) |text| {
        var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "src/a.zig", .bytes = text }}, &.{}, .{});
        defer project.deinit();
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expect(!report.complete);
        try std.testing.expectEqual(@as(usize, 0), report.stale_suppressions); // safe: a file no rule read judges nothing.
        try std.testing.expect(!report.seams[0].stale);
        try std.testing.expectEqual(@as(usize, 0), (try glint.Fix.apply(arena.allocator(), &project, &report)).len);
    }
    // Read whole, its suppression hides its site, and its seam holds none.
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "src/a.zig", .bytes = program }}, &.{}, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 1), report.suppressed); // safe: the one empty handler.
    try std.testing.expect(report.seams[0].stale);
}

test "a suppression that meets a second site of its rule on its line is malformed there, and hides neither site" {
    var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "root", .bytes = "const a = @import(\"a\"); const b = @import(\"b\"); " ++ ignore ++ "Z013 -- one site only\n" }, .{ .name = "a", .bytes = "", .selected = false }, .{ .name = "b", .bytes = "", .selected = false } }, &.{ .{ .from = 0, .spelling = "a", .target = 1 }, .{ .from = 0, .spelling = "b", .target = 2 } }, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{});
    defer report.deinit();
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 1), report.malformed.len); // safe: the one suppression.
    try std.testing.expectEqual(@as(usize, 2), report.diagnostics.len); // safe: both imports stand.
    try std.testing.expectEqual(@as(usize, 0), report.suppressed);
}

test "a suppression that names two rules, each with two sites on its line, hides none of the four" {
    var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "root", .bytes = "const a = @import(\"a\"); const b = @import(\"b\"); pub fn Bad_a() void {} pub fn Bad_b() void {} " ++ ignore ++ "Z013, Z001 -- one site each\n" }, .{ .name = "a", .bytes = "", .selected = false }, .{ .name = "b", .bytes = "", .selected = false } }, &.{ .{ .from = 0, .spelling = "a", .target = 1 }, .{ .from = 0, .spelling = "b", .target = 2 } }, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z013, true);
    config.set(.Z001, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 1), report.malformed.len); // safe: the one suppression.
    try std.testing.expectEqual(@as(usize, 4), report.diagnostics.len); // safe: two imports and two names.
    try std.testing.expectEqual(@as(usize, 0), report.suppressed);
}

test "compatibility deprecation resolves escaped member identity" {
    try check(.Z011, "const S = struct {\n /// Deprecated: use fresh.\n pub fn @\"old name\"() void {} }; pub fn run() void { S.@\"old name\"(); }", 1);
}

test "Z006 resolves callable aliases instead of their spelling" {
    try check(.Z006, "fn snake_fn() void {} const callableAlias = snake_fn; pub fn run() void { callableAlias(); }", 0);
    try check(.Z006, "const snake_alias = factory; fn factory() type { return u8; } const TypeAlias = snake_alias; pub const value: TypeAlias() = 1;", 0);
}

test "Z006 reads a type built from field types as a type, and is silent on a value of one" {
    try check(.Z006, "pub const Built = @Struct(.auto, null, &.{\"a\"}, &.{u8}, &@splat(.{})); pub const Pair = @Tuple(&.{ u8, u16 });", 0);
    // A type a builtin builds is the compilation's: what `badValue` annotates is not known, and
    // a naming rule says nothing.
    try check(.Z006, "const Built = @Struct(.auto, null, &.{\"a\"}, &.{u8}, &@splat(.{})); pub const badValue: Built = undefined;", 0);
}

test "Z006 declines computed naming facts" {
    try check(.Z006, "const dep = @import(\"unmapped\"); const computedAlias = @field(dep, \"Type\"); pub fn run() void { _ = computedAlias; }", 0);
}

test "canonical names pass, and each departure from them is reported" {
    try check(.Z001, "pub fn Bad_name() void {}", 1);
    try check(.Z001, "pub fn goodName() void {}", 0);
    try check(.Z005, "pub fn factory() type { return u8; }", 1);
    try check(.Z005, "pub fn Factory() type { return u8; }", 0);
    try check(.Z006, "const badName = 1;", 1);
    try check(.Z006, "const good_name = 1;", 0);
    try check(.Z014, "const errors = error{Bad};", 1);
    try check(.Z014, "const Errors = error{Bad};", 0);
    try check(.Z031, "pub fn _private() void {}", 1);
    try check(.Z031, "pub fn visible() void {}", 0);
    try check(.Z032, "pub fn readXML() void {}", 1);
    try check(.Z032, "pub fn readXml() void {}", 0);
}

test "names fixed by an external ABI are kept" {
    try check(.Z001, "extern \"c\" fn proc_listchildpids(u32) c_int;", 0);
    try check(.Z032, "extern \"kernel32\" fn GetXML(u32) u32;", 0);
    try check(.Z031, "export fn __entry_point() void {}", 0);
    try check(.Z031, "pub fn __private() void {}", 1);
}

test "an alias of a concrete type is held to acronym casing" {
    try check(.Z032, "pub const XMLParser = struct { value: u8 };", 1);
    try check(.Z032, "pub const XmlParser = struct { value: u8 };", 0);
}

test "an alias resolved to an external callable keeps its name" {
    try check(.Z006, "const c = struct { extern \"c\" fn CancelIoEx(u32) void; }; pub const CancelIoEx = c.CancelIoEx;", 0);
    try check(.Z006, "fn run() void {} const RunAlias = run; pub fn f() void { RunAlias(); }", 1);
}

test "an alias of a typed scalar is a value, not a type's acronym" {
    try check(.Z032, "const c = struct { pub const GWINSZ: u32 = 1; }; pub const GWINSZ: u32 = c.GWINSZ;", 0);
    try check(.Z006, "pub const badName: u32 = 1;", 1);
    try check(.Z006, "pub const good_name: u32 = 1;", 0);
}

test "Z013 counts any spelling of a private import's name as a use" {
    try check(.Z013, "const Self = @This(); const object = @import(\"dep\"); pub const exports = struct { pub const exposed = Self.object; };", 0);
    // Another container's member of that name spells it too: a miss, never a wrong report.
    try check(.Z013, "const object = @import(\"dep\"); const Other = struct { pub const object = 1; }; pub const exposed = Other.object;", 0);
    // Two imports of one name in two containers: each declaration spells the other's name.
    const two = "const A = struct { const dep = @import(\"dep\"); }; const B = struct { const dep = @import(\"other\"); }; ";
    try check(.Z013, two ++ "pub fn f() void {}", 0);
    try check(.Z013, "const A = struct { const dep = @import(\"dep\"); }; pub fn f() void {}", 1);
    // Only a written `@import` is a candidate; a `var`, a `pub` one or an alias is not.
    try check(.Z013, "const dep = (@import(\"dep\"));", 1);
    try check(.Z013, "const dep = @import(\"dep\"); const alias = dep;", 0);
    try check(.Z013, "const alias = @as(type, @import(\"dep\"));", 0);
    try check(.Z013, "pub const dep = @import(\"dep\");", 0);
    // The bare `type` is the language's, no use of an import named `@"type"`.
    try check(.Z013, "const @\"type\" = @import(\"dep\"); pub fn f(comptime T: type) type { return T; }", 1);
    try check(.Z013, "const @\"type\" = @import(\"dep\"); pub const exposed = @\"type\";", 0);
}

test "Z034 finds operators Zig 0.18 refuses to order without parentheses, and leaves the orders it keeps" {
    // Bitwise operators mixed, arithmetic with bitwise, a product with a remainder, `and` with
    // `or`, `orelse` with arithmetic, a chained shift and a chained remainder.
    try check(.Z034,
        \\pub fn f(a: u32, b: u32, c: u32, p: bool, q: bool, r: bool, x: ?u32) void {
        \\    _ = a | b & c;
        \\    _ = a + b << 2;
        \\    _ = a * b % c;
        \\    _ = p and q or r;
        \\    _ = x orelse b + 1;
        \\    _ = a << 1 << 2;
        \\    _ = a % b % c;
        \\}
    , 7);
    try check(.Z034,
        \\pub fn f(a: u32, b: u32, c: u32, p: bool, q: bool, x: ?u32) void {
        \\    _ = a + b * c;
        \\    _ = a * b + c;
        \\    _ = a & b == c;
        \\    _ = a + b < c and p;
        \\    _ = (a | b) & c;
        \\    _ = a & b & c;
        \\    _ = x orelse 0;
        \\    _ = p or q or p;
        \\    _ = a - b - c;
        \\}
    , 0);
}

test "Z026 reads the handler's syntax: each empty form is a site, a call, a store or a value is not" {
    const head = "fn fallible() error{Failure}!void {}\nfn give() error{Failure}!u8 { return 1; }\nvar n: u8 = 0;\nfn record(e: anyerror) void { _ = e; }\n";
    // A block of empty statements, labeled or not, a discard of a quiet value among them.
    try check(.Z026, head ++ "pub fn f() void { fallible() catch |e| { {} _ = @intFromError(e); }; }", 1);
    try check(.Z026, head ++ "pub fn f() void { fallible() catch blk: { break :blk; }; }", 1);
    try check(.Z026, head ++ "pub fn f() void { fallible() catch { errdefer {} }; fallible() catch { defer {} }; }", 2);
    try check(.Z026, head ++ "pub fn f() void { fallible() catch |e| { _ = @errorName(e).len; }; }", 1);
    // A value of nothing, a choice of empty branches or prongs, a jump with no operand.
    try check(.Z026, head ++ "pub fn f() void { fallible() catch @as(void, {}); fallible() catch @as(void, ({})); }", 2);
    try check(.Z026, head ++ "pub fn f(c: bool) void { fallible() catch if (c) {}; fallible() catch |e| switch (e) { else => {} }; }", 2);
    try check(.Z026, head ++ "pub fn f() void { fallible() catch return; while (true) { fallible() catch continue; fallible() catch break; } }", 3);
    try check(.Z026, head ++ "pub fn f() void { if (give()) |_| {} else |_| {} while (give()) |_| {} else |_| {} }", 2);
    // `unreachable` as the whole handler of a `catch`; an `orelse`'s is P010's.
    try check(.Z026, head ++ "pub fn f(o: ?u8) u8 { fallible() catch unreachable; return o orelse unreachable; }", 1);
    // A handler that only traps however written: in blocks, or in every prong of a switch.
    try check(.Z026, head ++ "pub fn f() void { fallible() catch { { unreachable; } }; fallible() catch |e| switch (e) { error.Failure => unreachable }; }", 2);
    // Not empty: a call (whatever the callee does), a store, a value, a `return` of one.
    try check(.Z026, head ++ "pub fn f() void { fallible() catch |e| record(e); fallible() catch { _ = record(error.X); }; }", 0);
    try check(.Z026, head ++ "pub fn f(c: bool) u8 { fallible() catch { n += 1; }; fallible() catch if (c) record(error.X); return give() catch 0; }", 0);
    try check(.Z026, head ++ "pub fn f() !void { fallible() catch |e| return e; fallible() catch @panic(\"x\"); }", 0);
    // An `orelse` is read for `unreachable` alone.
    try check(.Z026, head ++ "pub fn f(o: ?u8) u8 { return o orelse return 0; }", 0);
}

test "Z026 a test block is exempt by where it is written; a function or file only tests reach is not" {
    const head = "fn fallible() error{Failure}!void {}\n";
    try check(.Z026, head ++ "test \"t\" { fallible() catch {}; fallible() catch unreachable; if (fallible()) |_| return error.X else |_| {} }", 0);
    try check(.Z026, head ++ "fn helper() void { fallible() catch {}; }\ntest \"t\" { helper(); }", 1);
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = "test { _ = @import(\"helper.zig\"); }" },
        .{ .name = "helper.zig", .bytes = head ++ "pub fn refused() !void { if (fallible()) |_| return error.X else |_| {} }\n" },
    }, &.{.{ .from = 0, .spelling = "helper.zig", .target = 1 }}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z026, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len);
    try std.testing.expect(report.complete);
}

test "G2 Z026 family reason policy includes cleanup" {
    try check(.Z026, "fn fallible() error{Failure}!void {} pub fn f() void { fallible() catch {}; defer fallible() catch {}; errdefer fallible() catch {}; }", 3);
    try check(.Z026, "fn fallible() error{Failure}!void {}\npub fn f() void { fallible() catch unreachable; } " ++ ignore ++ "Z026 -- the input is checked above\n", 0);
    try check(.Z026, "fn fallible() error{Failure}!void {}\npub fn f() void { fallible() catch {}; } " ++ ignore ++ "Z026 -- best-effort cleanup; no recovery available\n", 0);
    try check(.Z026, "const text = \"catch {} " ++ ignore ++ "Z026 -- fake\"; pub fn f() void { _ = text; }", 0);
    // A discarded error is a result nobody read: a correctness finding.
    try std.testing.expectEqual(.correctness, glint.Rule.Z026.group());
}

/// A run of `rule` on `root`, which imports a fixture std whose `debug` has `assert` and `print`.
fn withStd(rule: glint.Rule, root: []const u8) !glint.Report {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = root },
        .{ .name = "standard", .bytes = "pub const debug = struct { pub fn assert(ok: bool) void { _ = ok; } pub fn print(comptime f: []const u8, a: anytype) void { _ = f; _ = a; } };", .selected = false },
    }, &.{.{ .from = 0, .target = 1, .spelling = "std" }}, .{}); // safe: fixture constants fit the asserted integer widths.
    defer project.deinit();
    var config = glint.Config.none();
    config.set(rule, true);
    return glint.run(std.testing.allocator, &project, .{ .config = config });
}

test "Z016 reads std's assert by meaning: a direct call of it; a function value a local holds, or a callee not known, is silent" {
    const direct = "const std = @import(\"std\"); pub fn f(a: bool, b: bool) void { std.debug.assert(a and b); }";
    var assert_direct = try withStd(.Z016, direct);
    defer assert_direct.deinit();
    try std.testing.expectEqual(@as(usize, 1), assert_direct.diagnostics.len); // safe: expected count fits usize.
    // A mutable local holding std's assert in one path: glint follows no value, the callee is
    // erased, and hygiene says nothing.
    const chosen = "const std = @import(\"std\"); fn mine(ok: bool) void { _ = ok; } pub fn f(a: bool, b: bool, other: bool) void { var check: *const fn (bool) void = std.debug.assert; if (other) check = mine; check(a and b); }";
    var assert_choice = try withStd(.Z016, chosen);
    defer assert_choice.deinit();
    try std.testing.expectEqual(@as(usize, 0), assert_choice.diagnostics.len); // safe: expected count fits usize.
    const neither = "const std = @import(\"std\"); fn mine(ok: bool) void { _ = ok; } fn yours(ok: bool) void { _ = ok; } pub fn f(a: bool, b: bool, other: bool) void { var check: *const fn (bool) void = yours; if (other) check = mine; check(a and b); }";
    var no_assert = try withStd(.Z016, neither);
    defer no_assert.deinit();
    try std.testing.expectEqual(@as(usize, 0), no_assert.diagnostics.len); // safe: expected count fits usize.
    try std.testing.expect(no_assert.complete);
    // A callee that may be any function, named as std's assert is: silent.
    var unknown = try withStd(.Z016, "pub fn f(a: bool, b: bool, g: anytype) void { g.assert(a and b); }");
    defer unknown.deinit();
    try std.testing.expectEqual(@as(usize, 0), unknown.diagnostics.len); // safe: expected count fits usize.
}

test "an import of Zig's own builtin is no file glint lacks; a missing one is" {
    const chosen = "const builtin = @import(\"builtin\"); pub const Hidden = if (builtin.is_test) struct { x: u8 } else struct { y: u8 }; pub fn make() Hidden { return undefined; }";
    for ([_]struct { []const u8, usize }{ .{ chosen, 0 }, .{ "const lib = @import(\"lib\"); pub fn f() void { _ = lib; }", 1 } }) |each| {
        var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "fixture", .bytes = each[0] }}, &.{}, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.set(.Z012, true);
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: expected count fits usize.
        // An import that does not resolve stops the run.
        try std.testing.expectEqual(each[1], report.errors.len);
    }
}

test "Z012 judges the public surface as written: constants' written types, reached fields" {
    // A public constant's written type, or a type written in place as its value.
    try check(.Z012, "const Hidden = struct { x: u8 }; pub const default: Hidden = .{ .x = 1 };", 1);
    try check(.Z012, "const Hidden = struct { x: u8 }; pub const Many = []const Hidden;", 1);
    try check(.Z012, "pub const Hidden = struct { x: u8 }; pub const Many = []const Hidden;", 0);
    // An inferred type, and a public alias of a private function, are not read.
    try check(.Z012, "const Hidden = struct { x: u8 }; pub const default = Hidden{ .x = 1 };", 0);
    try check(.Z012, "const Hidden = struct { x: u8 }; fn makeHidden() Hidden { return .{ .x = 1 }; } pub const make = makeHidden;", 0);
    // A field of a container the surface reaches; one nothing public reaches is not surface.
    try check(.Z012, "const Hidden = struct { x: u8 }; pub const Api = struct { inner: Hidden };", 1);
    try check(.Z012, "const Hidden = struct { x: u8 }; const Api = struct { inner: Hidden }; pub fn use() void { _ = Api; }", 0);
    // A container written in parentheses is still a container written in place.
    try check(.Z012, "const Hidden = (struct { x: u8 }); pub fn make() Hidden { return .{ .x = 1 }; }", 1);
    try check(.Z012, "pub const Hidden = (struct { x: u8 }); pub fn make() Hidden { return .{ .x = 1 }; }", 0);
    // A public declaration inside a private container a public alias names is named through it.
    try check(.Z012, "const Impl = struct { pub const Item = struct {}; pub fn get() Item { return .{}; } }; pub const Api = Impl;", 0);
    // A type function's call is not read, written in a signature or held by a public constant.
    try check(.Z012, "pub fn Wrap(comptime g: fn () u8) type { return struct { pub fn get() u8 { return g(); } }; } fn helper() u8 { return 1; } pub fn make() Wrap(helper) { return .{}; }", 0);
    try check(.Z012, "const Hidden = struct { x: u8 }; fn StepOf(comptime T: type) type { return struct { t: T }; } pub const Step = StepOf(Hidden);", 0);
    // What a generic's parameter gives is the caller's: the parameter, a part of it, `@TypeOf` of it.
    try check(.Z012, "pub fn first(comptime T: type, items: []const T) ?T { return if (items.len == 0) null else items[0]; }", 0);
    try check(.Z012, "pub fn Gen(comptime h: anytype) type { return struct { pub const n = h.n; }; }", 0);
    try check(.Z012, "pub fn get(x: anytype) @TypeOf(x) { return x; }", 0);
}

test "G2 Z012 family API report respects public aliases receivers and suppression" {
    try check(.Z012, "const Hidden = struct {}; pub fn create() Hidden { return .{}; }", 1);
    try check(.Z012, "const Hidden = struct {}; pub fn create() ?*Hidden { return null; }", 1);
    try check(.Z012, "const Hidden = struct {}; pub const Visible = Hidden; pub fn create() Hidden { return .{}; }", 0);
    try check(.Z012, "pub const Visible = struct { pub fn read(self: @This()) void { _ = self; } };", 0);
    // A private container's methods are named by nobody outside the file (reactor's backend sinks).
    try check(.Z012, "const Hidden = struct {}; const Sink = struct { pub fn complete(s: *Sink, h: *Hidden) void { _ = s; _ = h; } };", 0);
    try check(.Z012, "const Hidden = struct {}; pub const Api = struct { const Sink = struct { pub fn take() Hidden { return .{}; } }; };", 0);
    try check(.Z012, "const Hidden = struct {}; pub const Api = struct { pub fn take() Hidden { return .{}; } };", 1);
    try check(.Z012, "const Hidden = struct {};\n" ++ ignore ++ "Z012 -- inference-only factory intentionally hides representation\npub fn create() Hidden { return .{}; }", 0);
}

test "Z012 reads the type a signature writes by name, through its written wrappers" {
    // An array's element written in place; a private alias of an array is no container.
    try check(.Z012, "const Hidden = struct {}; pub fn all() [4]Hidden { return undefined; }", 1);
    try check(.Z012, "pub const Hidden = struct {}; pub fn all() [4]Hidden { return undefined; }", 0);
    try check(.Z012, "const Hidden = struct {}; const Four = [4]Hidden; pub fn all() Four { return undefined; }", 0);
    // A function type's parameters and result.
    try check(.Z012, "const Hidden = struct {}; pub fn on(callback: *const fn (Hidden) void) void { _ = callback; }", 1);
    try check(.Z012, "pub fn on(callback: *const fn (u8) void) void { _ = callback; }", 0);
    // A container written in the signature: its fields' types.
    try check(.Z012, "const Hidden = struct {}; pub fn pair() struct { h: Hidden } { return undefined; }", 1);
    try check(.Z012, "pub fn pair() struct { h: u8 } { return undefined; }", 0);
    // A public declaration inside a private container is named by nobody outside.
    try check(.Z012, "const Sink = struct { pub const Item = struct {}; }; pub fn get() Sink.Item { return .{}; }", 1);
    try check(.Z012, "pub const Sink = struct { pub const Item = struct {}; }; pub fn get() Sink.Item { return .{}; }", 0);
    // A builtin's type and a type function's call are not read.
    try check(.Z012, "const Hidden = struct {}; const h: Hidden = .{}; pub fn get() @TypeOf(h) { return h; }", 0);
    try check(.Z012, "const Hidden = struct {}; pub fn Box(comptime T: type) type { return struct { t: T }; } pub fn get() Box(Hidden) { return undefined; }", 0);
    // A generic's own container is named through the call that names its function.
    try check(.Z012, "pub fn List(comptime T: type) type { return struct { const Self = @This(); items: []T, pub fn init() Self { return .{ .items = &.{} }; } }; }", 0);
}

test "G2 amended policies are explicit family choices and count suppressed sites" {
    try std.testing.expect(!(@as(glint.Config, .{})).has(.Z012)); // safe: select the default configuration type for this policy assertion.
    try std.testing.expect(!(@as(glint.Config, .{})).has(.Z026)); // safe: select the default configuration type for this policy assertion.
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "policy", .bytes = "const Hidden = struct {};\n" ++ ignore ++ "Z012 -- inference-only factory\npub fn create() Hidden { return .{}; }", .exported = true }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z012, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.suppressed); // safe: expected count fits usize.
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: expected count fits usize.
}

test "P008 takes a private container named by a quoted identifier for private" {
    const fields = "struct { node_id: u32, edge_id: u32 };";
    try check(.P008, "const @\"a-link\" = " ++ fields, 0);
    try check(.P008, "pub const @\"a-link\" = " ++ fields, 1);
    try check(.P008, "const @\"a-link\" = " ++ fields ++ " pub const Link = @\"a-link\";", 1);
    // The bare `void` of a public signature is no use of a container named `@"void"`.
    try check(.P008, "const @\"void\" = " ++ fields ++ " pub fn f() void {}", 0);
}

test "D001 counts every spelling of a private name in its file as a use" {
    try check(.D001, "fn unused() void {} pub fn live() void {}", 1);
    try check(.D001, "const S = struct { fn read(self: S) u8 { _ = self; return 1; } }; pub fn live(s: S) u8 { return s.read(); }", 0);
    try check(.D001, "const S = struct { const needed = 1; }; pub fn live() void { _ = @field(S, \"needed\"); }", 0);
    try check(.D001, "fn retained() void {}\n" ++ ignore ++ "D001 -- deliberate fixture declaration tests unused-name reporting\nfn unused() void {}\npub fn live() void { retained(); }", 0);
    // A declaration literal names the declaration through its result type.
    try check(.D001, "const S = struct { x: u8, const empty: S = .{ .x = 0 }; }; pub fn live() u8 { const s: S = .empty; return s.x; }", 0);
    // A use only tests make is a use.
    try check(.D001, "fn helper() u8 { return 1; } test { _ = helper(); }", 0);
    try check(.D001, "const unknown = @import(\"external\"); fn used() void {} pub fn live() void { unknown.f(used); }", 0);
}

test "D001 reports what only the declaration itself or a field of that name names" {
    // A std hook cannot call a private method: it is not marked pub to another file.
    try check(.D001, "pub const S = struct { fn format(self: S) void { _ = self; } };", 1);
    try check(.D001, "fn Box(comptime T: type) type { return struct { value: T }; }", 1);
    try check(.D001, "fn walk(n: u8) u8 { return if (n == 0) 0 else walk(n - 1); } pub fn live() void {}", 1);
    // A struct literal's field name is a field, never the declaration.
    try check(.D001, "const width = 3; pub const S = struct { width: u8 = 0 }; pub fn live() S { return .{ .width = 1 }; }", 1);
    // An unknown import leaves the rest of the file decided.
    try check(.D001, "const unknown = @import(\"external\"); fn unused() void {} pub fn live() void { unknown.f(); }", 1);
    // A dead container is the finding, not each declaration inside it.
    try check(.D001, "pub const Outer = struct { const Inner = struct { fn format() void {} const x = 1; }; };", 1);
    // A lexical reference resolves to its own declaration, so a same-named one elsewhere stays dead.
    try check(.D001, "fn helper() u8 { return 1; } const S = struct { fn helper() u8 { return 2; } }; pub fn live() u8 { return helper(); }", 1);
    // The bare `void` is the language's; quoted, or after a `.`, it is the declaration's name.
    try check(.D001, "const @\"void\" = 1; pub fn live() void {}", 1);
    try check(.D001, "const @\"void\" = 1; pub fn live() u8 { return @\"void\"; }", 0);
    try check(.D001, "pub const S = struct { x: u8, const @\"null\": S = .{ .x = 0 }; }; pub fn live() u8 { const s: S = .null; return s.x; }", 0);
    try check(.D001, "const S = struct { const @\"void\" = 1; }; pub fn live() u8 { return S.void; }", 0);
}

test "D001 withholds a file with a computed @field name, and writes no coverage" {
    try check(.D001, "const S = struct { const needed = 1; }; pub fn live(name: []const u8) void { _ = @field(S, name); }", 0);
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "fixture", .bytes = "fn unused() void {} pub fn live(x: anytype, comptime name: []const u8) void { _ = @field(x, name); }" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.D001, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: the computed name withholds the file.
}

test "G2 function length follows configured code policy" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "length", .bytes = "pub fn f() void {\n\n\n}\n" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.P003, true);
    config.max_function_lines = 3;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: single overlong function.
    config.function_exceptions = &.{.{ .function = "f", .lines = 4, .reason = "audited dispatch" }};
    var allowed = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer allowed.deinit();
    try std.testing.expectEqual(@as(usize, 0), allowed.diagnostics.len); // safe: exception matches exact body budget.
}

test "G2 function-length type constructors subtract returned container bodies" {
    const source = "pub fn Box(comptime T: type) type {\n    return struct {\n        value: T,\n        a: u8,\n        b: u8,\n        c: u8,\n        fn get(self: @This()) T {\n            return self.value;\n        }\n    };\n}\n";
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "types", .bytes = source }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.P003, true);
    config.max_function_lines = 4;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: constructor and method each fit the limit.
}

test "a P006 entry's source written with / names its input whether the run named it with / or \\ (Windows)" {
    for ([_][]const u8{ "src/policy.zig", "src\\policy.zig" }) |name| {
        var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = name, .bytes = "const A = struct { fn raw() void {} }; pub fn run() void { A.raw(); }" }}, &.{}, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.set(.P006, true);
        config.disallowed = &.{.{ .source = "src/policy.zig", .declaration = "A.raw", .reason = "this project requires the guarded API", .replacement = "checked" }};
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expect(report.complete);
        try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: one call of the governed declaration.
    }
}

test "G2 disallowed policy follows qualified declaration identity and aliases" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "policy.zig", .bytes = "const A = struct { fn raw() void {} }; const B = struct { fn raw() void {} }; const alias = A.raw; pub fn run() void { alias(); B.raw(); }" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.P006, true);
    config.disallowed = &.{.{ .source = "policy.zig", .declaration = "A.raw", .reason = "this project requires the guarded API", .replacement = "checked" }};
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    // The alias is made where it spells A.raw; its call and B.raw reach no governed declaration.
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: exact fixture identity uses.
    try std.testing.expect(report.complete);
    config.disallowed = &.{.{ .source = "missing.zig", .declaration = "A.raw", .reason = "requires guarded API", .replacement = "checked" }};
    config.selections = &.{.{ .rule = .P006, .level = .gate }};
    var missing = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer missing.deinit();
    try std.testing.expect(!missing.complete);
    try std.testing.expectEqual(@as(usize, 0), missing.diagnostics.len); // safe: no invented missing declaration.
}

test "a disallowed declaration is the program's module's, never a build script's of the same name and path" {
    const P = glint.Project;
    // Twins: the build runner's scripts, whose `lib` is the dependency's build script, and the
    // same files stated as the program's, where both `lib`s are the module and both calls reach it.
    for ([_]struct { P.Compilations, usize }{ .{ .build, 1 }, .{ .program, 2 } }) |case| {
        const inputs = [_]P.Input{
            .{ .name = "program.zig", .bytes = "const lib = @import(\"lib\");\npub fn main() void { lib.sync(); }\n" },
            .{ .name = "lib/root.zig", .bytes = "pub fn sync() void {}\n", .selected = false },
            .{ .name = "build.zig", .bytes = "const lib = @import(\"lib\");\npub fn build() void { lib.sync(); }\n", .compilations = case[0] },
            .{ .name = "lib/build.zig", .bytes = "pub fn sync() void {}\n", .selected = false, .compilations = case[0] },
        };
        const imports = [_]P.Import{ .{ .from = 0, .spelling = "lib", .target = 1 }, .{ .from = 2, .spelling = "lib", .target = 3 } };
        var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.selections = &.{.{ .rule = .P006, .level = .gate }};
        config.disallowed = &.{.{ .source = "lib", .declaration = "sync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" }};
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expect(report.complete);
        try std.testing.expectEqual(case[1], report.diagnostics.len);
    }
}

test "a file both compilations compile reads a name each binds apart as both: a finding stands where either side's member flags" {
    const P = glint.Project;
    // The program's `lib` and the build's each declare `sync`; only the program's is disallowed.
    // Twins: both declare it (the program's flags, the build's clears: the finding stands); only
    // the program's does (the build's side lacks it and never runs the call); a member both
    // declare and neither flags (clear).
    for ([_]struct { []const u8, []const u8, usize }{
        .{ "pub fn sync() void {}\npub fn flush() void {}\n", "lib.sync();", 1 },
        .{ "pub fn flush() void {}\n", "lib.sync();", 1 },
        .{ "pub fn sync() void {}\npub fn flush() void {}\n", "lib.flush();", 0 },
    }) |case| {
        const shared = try std.mem.concat(std.testing.allocator, u8, &.{ "const lib = @import(\"lib\");\npub fn run() void { ", case[1], " }\n" });
        defer std.testing.allocator.free(shared);
        const inputs = [_]P.Input{
            .{ .name = "program.zig", .bytes = "const shared = @import(\"shared.zig\");\npub fn main() void { shared.run(); }\n" },
            .{ .name = "shared.zig", .bytes = shared, .compilations = .both },
            .{ .name = "lib/root.zig", .bytes = "pub fn sync() void {}\npub fn flush() void {}\n", .selected = false },
            .{ .name = "build.zig", .bytes = "const shared = @import(\"src/shared.zig\");\npub fn build() void { shared.run(); }\n", .compilations = .build },
            .{ .name = "lib/build.zig", .bytes = case[0], .selected = false, .compilations = .build },
        };
        const imports = [_]P.Import{
            .{ .from = 0, .spelling = "shared.zig", .target = 1 },
            .{ .from = 3, .spelling = "src/shared.zig", .target = 1 },
            .{ .from = 1, .spelling = "lib", .target = 2, .compilation = .program },
            .{ .from = 1, .spelling = "lib", .target = 4, .compilation = .build },
        };
        var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.selections = &.{.{ .rule = .P006, .level = .gate }};
        config.disallowed = &.{.{ .source = "lib", .declaration = "sync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" }};
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expect(report.complete);
        try std.testing.expectEqual(case[2], report.diagnostics.len);
    }
}

/// A program, a `lib` module standing for std, and its per-target namespace.
fn ownershipRun(program: []const u8, disallowed: []const glint.Config.Disallowed) !glint.Report {
    return ownershipRunIn(program, "", disallowed);
}

/// As `ownershipRun`, the program a file of `package`.
fn ownershipRunIn(program: []const u8, package: []const u8, disallowed: []const glint.Config.Disallowed) !glint.Report {
    const P = glint.Project;
    const inputs = [_]P.Input{
        .{ .name = "program.zig", .bytes = program, .package = package },
        .{ .name = "lib.zig", .bytes =
        \\pub const posix = @import("posix.zig");
        \\pub const c = @import("c.zig");
        \\pub const File = struct { handle: i32, pub fn sync(f: File) void { _ = f; } pub fn close(f: File) void { _ = f; } pub fn truncate(f: File, on: bool) void { _ = .{ f, on }; } };
        , .selected = false },
        .{ .name = "posix.zig", .bytes = "pub fn fdatasync(fd: i32) void { _ = fd; }\npub fn read(fd: i32) void { _ = fd; }", .selected = false },
        .{ .name = "c.zig", .bytes =
        \\pub extern "c" fn fsync(fd: c_int) c_int;
        \\pub const F = switch (@import("builtin").os.tag) { .macos => struct { pub const FULLFSYNC = 51; pub const GETFL = 3; }, else => struct { pub const GETFL = 3; } };
        , .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "lib", .target = 1 },
        .{ .from = 1, .spelling = "posix.zig", .target = 2 },
        .{ .from = 1, .spelling = "c.zig", .target = 3 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.selections = &.{.{ .rule = .P006, .level = .gate }};
    config.disallowed = disallowed;
    return glint.run(std.testing.allocator, &project, .{ .config = config });
}

const durability = [_]glint.Config.Disallowed{
    .{ .source = "lib", .declaration = "posix.fdatasync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" },
    .{ .source = "lib", .declaration = "c.fsync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" },
    .{ .source = "lib", .declaration = "c.F.FULLFSYNC", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" },
    .{ .source = "lib", .declaration = "File.sync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile", .scope = .production },
    .{ .declaration = "FlushFileBuffers", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" },
};

test "P006 governs a module's declarations by what each reference reaches" {
    var report = try ownershipRun(
        \\const lib = @import("lib");
        \\const posix = lib.posix;
        \\const sync = posix.fdatasync;
        \\pub fn a(fd: i32) void { posix.fdatasync(fd); posix.read(fd); sync(fd); }
        \\pub fn b(f: lib.File) void { f.sync(); f.close(); }
        \\pub fn c(fd: i32) void { _ = lib.c.fsync(fd); _ = lib.c.F.FULLFSYNC; _ = lib.c.F.GETFL; }
        \\pub fn d() void { @field(lib.posix, "fdatasync")(0); }
    , &durability);
    defer report.deinit();
    try std.testing.expect(report.complete);
    // fdatasync called, where the alias is made and through `@field`; c.fsync, F.FULLFSYNC. A
    // plain run types no `f`: `f.sync()` is counted not reached, never missed.
    try std.testing.expectEqual(@as(usize, 5), report.diagnostics.len); // safe: fixture sites counted by hand.
    var not_reached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P006")) {
        not_reached = rule.sites;
    };
    try std.testing.expectEqual(@as(usize, 1), not_reached);
}

test "P006 binds an external symbol, the program's own declaration of it too" {
    var report = try ownershipRun(
        \\extern "c" fn fsync(fd: c_int) c_int;
        \\extern "kernel32" fn FlushFileBuffers(handle: *anyopaque) c_int;
        \\fn flush() void {}
        \\pub fn a(h: *anyopaque) void { _ = fsync(0); _ = FlushFileBuffers(h); flush(); }
    , &durability);
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 2), report.diagnostics.len); // safe: fixture sites counted by hand.
}

test "P006 counts a governed name read on a value no compilation types not reached, and leaves other names alone" {
    var report = try ownershipRun(
        \\pub const Kind = enum { sync, close };
        \\pub const Op = union(enum) { sync, read: u32 };
        \\pub fn a(f: anytype) void { f.sync(); f.flush(); _ = f.fdatasync; }
    , &durability);
    defer report.deinit();
    // What `f` is the compilation types, and a plain run has none: `f.sync` and `f.fdatasync`
    // spell governed names and are counted not reached, neither reported nor passed; `flush` is
    // no governed name.
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
    var not_reached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P006")) {
        not_reached = rule.sites;
    };
    try std.testing.expectEqual(@as(usize, 2), not_reached);
}

test "P006 production scope leaves test code out" {
    var report = try ownershipRun(
        \\const lib = @import("lib");
        \\test { const f: lib.File = .{ .handle = 0 }; f.sync(); lib.posix.fdatasync(0); }
    , &durability);
    defer report.deinit();
    // File.sync is governed in production only; fdatasync everywhere.
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: fixture sites counted by hand.
}

test "P006 leaves an entry's owning packages alone, and only them" {
    const owned = [_]glint.Config.Disallowed{
        .{ .source = "lib", .declaration = "posix.fdatasync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile", .owners = &.{ "airlock", "reactor" } },
        .{ .declaration = "fsync", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile", .owners = &.{"airlock"} },
    };
    const program =
        \\const lib = @import("lib");
        \\extern "c" fn fsync(fd: c_int) c_int;
        \\pub fn a() void { lib.posix.fdatasync(0); _ = fsync(0); }
    ;
    inline for (.{ .{ "airlock", 0 }, .{ "reactor", 1 }, .{ "shakedown", 2 }, .{ "", 2 } }) |case| {
        var report = try ownershipRunIn(program, case[0], &owned);
        defer report.deinit();
        try std.testing.expect(report.complete);
        try std.testing.expectEqual(@as(usize, case[1]), report.diagnostics.len); // safe: fixture sites counted by hand.
    }
}

test "P006 configuration needs a symbol without dots, or a source and a path" {
    var config = glint.Config.none();
    config.disallowed = &.{.{ .declaration = "c.fsync", .reason = "durability", .replacement = "airlock" }};
    try std.testing.expectError(error.InvalidSelection, config.validate());
    config.disallowed = &.{.{ .source = " ", .declaration = "fsync", .reason = "durability", .replacement = "airlock" }};
    try std.testing.expectError(error.InvalidSelection, config.validate());
    config.disallowed = &.{.{ .declaration = "fsync", .reason = "durability", .replacement = "airlock", .owners = &.{" "} }};
    try std.testing.expectError(error.InvalidSelection, config.validate());
    config.disallowed = &.{.{ .declaration = "fsync", .reason = "durability", .replacement = "airlock", .owners = &.{"airlock"} }};
    try config.validate();
}

test "G2 policy configuration rejects blank reasons empty qualifiers and stale exceptions" {
    var config = glint.Config.none();
    config.disallowed = &.{.{ .source = "module", .declaration = "A.raw", .reason = " ", .replacement = "checked" }};
    try std.testing.expectError(error.InvalidSelection, config.validate());
    config.disallowed = &.{.{ .source = "module", .declaration = "A..raw", .reason = "requires guard", .replacement = "checked" }};
    try std.testing.expectError(error.InvalidSelection, config.validate());
    config.disallowed = &.{};
    config.set(.P003, true);
    config.selections = &.{.{ .rule = .P003, .level = .gate }};
    config.function_exceptions = &.{.{ .function = "missing", .lines = 120, .reason = "old reviewed boundary" }};
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "policy", .bytes = "pub fn live() void {}" }}, &.{}, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(!report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: incomplete policy has no invented finding.
}

test "Z006 leaves a value whose name a generic function reads of its type, where a type outside the checked files has it too" {
    const program =
        \\const lib = @import("lib");
        \\pub fn first(comptime Point: type) u8 { return Point.identityElement; }
        \\pub fn again(point: anytype) u8 { return (point).cofactorBits; }
        \\pub fn other(name: u8) u8 { return name; }
        \\pub const Mine = struct { pub const identityElement: u8 = 1; pub const cofactorBits: u8 = 3; pub const groupOrder: u8 = 2; };
        \\pub const theirs = lib;
    ;
    const outside = "pub const Curve = struct { pub const identityElement: u8 = 1; pub const cofactorBits: u8 = 3; pub const groupOrder: u8 = 2; };";
    var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "root", .bytes = program }, .{ .name = "lib", .bytes = outside, .selected = false } }, &.{.{ .from = 0, .spelling = "lib", .target = 1 }}, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = .Z006, .level = .gate }} } });
    defer report.deinit();
    // `groupOrder` alone: no generic function reads it.
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len);
}

test "Z013 reads @field's literal name as a use and @hasDecl's as none" {
    try check(.Z013, "const Self = @This(); const dep = @import(\"dep\"); pub fn run() void { _ = @field(Self, \"dep\"); }", 0);
    // `@hasDecl` sees no private declaration, even of its own file: the import is unused.
    try check(.Z013, "const Self = @This(); const dep = @import(\"dep\"); pub fn run() void { _ = @hasDecl(Self, \"dep\"); }", 1);
    // From any holder.
    try check(.Z013, "const dep = @import(\"dep\"); pub fn run(comptime T: type) void { _ = @field(T, \"dep\"); }", 0);
}

test "Z013 withholds a file's reports where a @field name is computed, and stays complete" {
    const bytes = "const Self = @This(); const dep = @import(\"dep\"); pub fn run(comptime name: []const u8) void { _ = @field(Self, name); }";
    var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "root", .bytes = bytes }, .{ .name = "dep", .bytes = "", .selected = false } }, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = .Z013, .level = .gate }} } });
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: a computed name may be the import's.
}

test "metrics count assertion calls by the declaration their callee resolves to" {
    const P = glint.Project;
    const program =
        \\const std = @import("std");
        \\const aegis = @import("aegis");
        \\const assert = std.debug.assert;
        \\const contract = aegis.assert;
        \\fn assertLocal(ok: bool) void { _ = ok; }
        \\pub fn a(x: u8) u8 { assert(x < 9); contract.invariant(x > 0, "positive"); return x; }
        \\pub fn b(x: u8) u8 { std.debug.assert(x != 3); return if (x == 1) contract.never("one") else x; }
        \\pub fn c(x: u8) void { assertLocal(x == 0); }
        \\pub fn d(m: anytype) void { m.invariant(true, "unknown"); }
        \\test { assert(true); }
    ;
    const inputs = [_]P.Input{
        .{ .name = "program.zig", .bytes = program },
        .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
        .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }", .selected = false },
        .{ .name = "aegis.zig", .bytes = "const std = @import(\"std\");\npub const assert = @import(\"assert.zig\");\npub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .A013, .name = \"contracts\", .kind = .ban, .reads = .replaces, .default = false, .purpose = \"p\" }}, .replaces = .{.{ .rule = .A013, .decl = std.debug.assert, .with = .{ assert.invariant, assert.never }, .why = \"w\" }} };", .selected = false, .package = "aegis", .fingerprint = 7 },
        .{ .name = "assert.zig", .bytes = "pub fn invariant(ok: bool, comptime m: []const u8) void { if (!ok) @panic(m); }\npub inline fn never(comptime m: []const u8) noreturn { @panic(m); }", .selected = false, .package = "aegis", .fingerprint = 7 },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "std", .target = 1 },
        .{ .from = 1, .spelling = "debug.zig", .target = 2 },
        .{ .from = 0, .spelling = "aegis", .target = 3 },
        .{ .from = 3, .spelling = "assert.zig", .target = 4 },
        .{ .from = 3, .spelling = "std", .target = 1 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.metrics = true;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    const metrics = report.metrics.?;
    try std.testing.expectEqual(@as(usize, 1), metrics.files.len); // safe: one selected file.
    const t = metrics.total;
    try std.testing.expectEqual(@as(u32, 5), t.functions); // safe: expected count fits u32.
    try std.testing.expectEqual(@as(u32, 2), t.asserted); // safe: expected count fits u32.
    try std.testing.expectEqual(@as(u32, 3), t.assertions[@backingInt(glint.Report.Metrics.Kind.std_assert)]); // safe: a kind indexes its own count table.
    try std.testing.expectEqual(@as(u32, 2), t.assertions[@backingInt(glint.Report.Metrics.Kind.replacement)]); // safe: a kind indexes its own count table.
    var text: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer text.deinit();
    try report.write(&text.writer, &project, .text);
    try std.testing.expect(std.mem.find(u8, text.written(), "metrics: 1 files, 5 functions, 2 with an assertion, 5 assertions (std.debug.assert 3, its replacements 2)\n") != null);
}

test "P006 refutes an unresolved receiver by what Zig allows at the site, and counts a generic one outside" {
    // A configuration value named like a sync call, read from a generic database and used as
    // a receiver, and a method given an enum literal where the governed one takes a struct.
    var report = try ownershipRun(
        \\pub fn a(db: anytype) void { const fsync = db.settings().fsync; fsync.sync(.pack); }
        \\pub fn b(db: anytype) void { db.file().sync(); }
    , &durability);
    defer report.deinit();
    // `fsync.sync(.pack)` is refuted: the governed sync takes no enum literal. `db.file().sync()`
    // may be File.sync, as only the compilation types `db`: in a plain run, counted not reached,
    // neither reported nor passed.
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
    var not_reached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P006")) {
        not_reached = rule.sites;
    };
    try std.testing.expectEqual(@as(usize, 1), not_reached);
}

test "P006 counts a call on an unresolved receiver that gives the governed method a value of a primitive type" {
    const disallowed = [_]glint.Config.Disallowed{.{ .source = "lib", .declaration = "File.truncate", .reason = "durability belongs to airlock", .replacement = "airlock.syncFile" }};
    var report = try ownershipRun("pub fn a(db: anytype) void { db.file().truncate(true); }", &disallowed);
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
    var not_reached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P006")) {
        not_reached = rule.sites;
    };
    try std.testing.expectEqual(@as(usize, 1), not_reached);
}

test "Z006 accepts a name a generic reads on its type parameter that an outside type declares" {
    const outside = "pub const Edwards = struct { pub const basePoint: Edwards = .{}; };";
    const own = "const dep = @import(\"dep\");\npub const Point = struct { pub const basePoint: Point = .{}; pub const otherName: Point = .{}; };\nfn table(comptime P: type) P { return P.basePoint; }\npub fn f() void { _ = table(Point); _ = table(dep.Edwards); }";
    for ([_]bool{ true, false }) |generic| {
        const source = if (generic) own else "const dep = @import(\"dep\");\npub const Point = struct { pub const basePoint: Point = .{}; pub const otherName: Point = .{}; };\npub fn f() void { _ = dep; }";
        var project = try glint.Project.init(std.testing.allocator, &.{ .{ .name = "fixture", .stem = "Fixture", .bytes = source }, .{ .name = "dep", .stem = "Dep", .bytes = outside, .selected = false } }, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.set(.Z006, true);
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        // `otherName` no outside type declares; `basePoint` only where a generic reads it.
        try std.testing.expectEqual(@as(usize, if (generic) 1 else 2), report.diagnostics.len); // safe: fixture counts are representable.
    }
}

/// An `Io` on which every task has been asked to stop.
const Canceled = @import("shakedown").Layer(u8, .{
    .checkCancel = struct {
        fn checkCancel(_: ?*anyopaque) std.Io.Cancelable!void {
            return error.Canceled;
        }
    }.checkCancel,
});

test "a canceled analysis ends at the next file, building the project or running its rules; with no io it runs on" {
    const sources = [_]glint.Project.Input{ .{ .name = "a.zig", .bytes = "const a = 1;" }, .{ .name = "b.zig", .bytes = "const b = 2;" } };
    var canceled: Canceled = .init(std.testing.io, 0);
    try std.testing.expectError(error.Canceled, glint.Project.init(std.testing.allocator, &sources, &.{}, .{ .io = canceled.io() }));
    var project = try glint.Project.init(std.testing.allocator, &sources, &.{}, .{});
    defer project.deinit();
    const config: glint.Config = .{};
    try std.testing.expectError(error.Canceled, glint.run(std.testing.allocator, &project, .{ .config = config, .io = canceled.io() }));
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config, .io = std.testing.io });
    defer report.deinit();
}

/// A rule that fills 64 MiB of its own memory in each file it reads and drops it there.
const touching: glint.Rule = @fromBackingInt(1001); // safe: this test owns its validated extension identity.
fn touch(context: *glint.RuleContext) glint.RuleContext.Error!void {
    const own = try context.allocator.alloc(u8, 64 << 20);
    @memset(own, 0xaa);
}

/// This process's peak resident memory in bytes, null where its system does not say.
fn peakResident() ?usize {
    const builtin = @import("builtin");
    const usage = switch (builtin.target.os.tag) {
        .linux, .dragonfly, .freebsd, .netbsd, .openbsd, .illumos, .serenity, .driverkit, .ios, .maccatalyst, .macos, .tvos, .visionos, .watchos => std.posix.getrusage(std.posix.rusage.SELF),
        else => return null,
    };
    const peak: usize = @intCast(usage.maxrss);
    // Darwin's is in bytes, the others' in KiB.
    return if (std.Target.Os.Tag.isDarwin(builtin.target.os.tag)) peak else peak * 1024;
}

test "a rule's memory for one file is given back when the rule is done with the file" {
    // 64 files: 4 GiB a run kept to its end, as every rule's memory once was (11-03). Given
    // back after each file, the run holds one file's 64 MiB at a time.
    const before = peakResident() orelse return error.SkipZigTest;
    var inputs: [64]glint.Project.Input = undefined;
    var names: [64][8]u8 = undefined;
    for (&inputs, &names, 0..) |*input, *name, i| input.* = .{ .name = try std.mem.print(name, "f{d}", .{i}), .bytes = "pub const x = 1;\n" };
    var project = try glint.Project.init(std.testing.allocator, &inputs, &.{}, .{});
    defer project.deinit();
    const rule: glint.ProjectRule = .{ .definition = .{ .id = touching, .name = "TOUCHES_MEMORY", .group = .family_policy, .purpose = "fills memory of its own in each file", .version = 1 }, .check = touch };
    const config: glint.Config = .{ .enabled = .empty, .selections = &.{.{ .rule = touching, .level = .report }} };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config, .project_rules = &.{rule} });
    defer report.deinit();
    const grown = (peakResident() orelse return error.SkipZigTest) -| before;
    try std.testing.expect(grown < 1 << 30);
}

test "a seam holds a rule's sites in its files and counts them per rule; one whose rules ran and held none is stale, one whose rule did not run is not" {
    const P = glint.Project;
    var project = try P.init(std.testing.allocator, &.{
        .{ .name = "src/backend.zig", .bytes = "const lib = @import(\"lib\");\npub fn a(fd: i32) void { lib.posix.fdatasync(fd); lib.posix.fdatasync(fd); }" },
        .{ .name = "src/program.zig", .bytes = "const lib = @import(\"lib\");\npub fn b(fd: i32) void { lib.posix.fdatasync(fd); }" },
        .{ .name = "lib.zig", .bytes = "pub const posix = struct { pub fn fdatasync(fd: i32) void { _ = fd; } };", .selected = false },
    }, &.{ .{ .from = 0, .spelling = "lib", .target = 2 }, .{ .from = 1, .spelling = "lib", .target = 2 } }, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.selections = &.{.{ .rule = .P006, .level = .gate }};
    config.disallowed = durability[0..1];
    config.seams = &.{
        .{ .file = "src/backend.zig", .rules = &.{"P006"}, .reason = "the backend is durability's seam" },
        .{ .module = "src/gone", .rules = &.{"P006"}, .reason = "a directory the project no longer has" },
        .{ .file = "src/*.zig", .rules = &.{"Z011"}, .reason = "a rule this run does not select" },
    };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    // The program's call stands; the backend's two are the seam's.
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: fixture sites counted by hand.
    try std.testing.expectEqual(@as(usize, 3), report.seams.len); // safe: one count per configured seam.
    try std.testing.expectEqualStrings("src/backend.zig", report.seams[0].where);
    try std.testing.expectEqual(@as(usize, 2), report.seams[0].rules[0].sites); // safe: fixture sites counted by hand.
    try std.testing.expect(!report.seams[0].stale);
    try std.testing.expectEqual(@as(usize, 0), report.seams[1].rules[0].sites); // safe: the directory holds no input.
    try std.testing.expect(report.seams[1].stale);
    try std.testing.expect(!report.seams[2].stale);
}

test "a seam of a package's rule the run takes by the package's default is stale where the rule ran over its files and it held none" {
    const pkg =
        \\const std = @import("std");
        \\pub fn check(ok: bool) void { if (!ok) @panic("check"); }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "checks", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = .{check}, .why = "w" }} };
    ;
    for ([_]struct { []const u8, bool }{ .{ "pub fn f() void {}", true }, .{ "pub fn f(x: u8) void { std.debug.assert(x != 0); }", false } }) |case| {
        const program = try std.testing.allocator.print("const std = @import(\"std\");\nconst pkg = @import(\"pkg\");\n{s}\n", .{case[0]});
        defer std.testing.allocator.free(program);
        var project = try glint.Project.init(std.testing.allocator, &.{
            .{ .name = "src/a.zig", .bytes = program },
            .{ .name = "pkg.zig", .bytes = pkg, .selected = false, .package = "pkg", .fingerprint = 9 },
            .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
            .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }", .selected = false },
        }, &.{
            .{ .from = 0, .spelling = "pkg", .target = 1 },
            .{ .from = 0, .spelling = "std", .target = 2 },
            .{ .from = 1, .spelling = "std", .target = 2 },
            .{ .from = 2, .spelling = "debug.zig", .target = 3 },
        }, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.package_defaults = true;
        config.seams = &.{.{ .file = "src/a.zig", .rules = &.{"X002"}, .reason = "the program's own checks" }};
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(case[1], report.seams[0].stale);
    }
}

test "a report holds its own copy of what its configuration says of a seam and a test input" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "src/a.zig", .bytes = "pub const a = 1;" }}, &.{}, .{});
    defer project.deinit();
    const said = [_][]u8{ try a.dupe(u8, "src/a.zig"), try a.dupe(u8, "the backend's"), try a.dupe(u8, "P007"), try a.dupe(u8, "src/*_test.zig"), try a.dupe(u8, "src/testing") };
    var config = glint.Config.none();
    config.seams = &.{.{ .file = said[0], .rules = &.{said[2]}, .reason = said[1] }};
    config.test_inputs = &.{ .{ .path = said[3] }, .{ .module = said[4] } };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    for (said) |text| @memset(text, 'x');
    try std.testing.expectEqualStrings("src/a.zig", report.seams[0].where);
    try std.testing.expectEqualStrings("the backend's", report.seams[0].reason);
    try std.testing.expectEqualStrings("P007", report.seams[0].rules[0].name);
    try std.testing.expectEqualStrings("src/*_test.zig", report.test_inputs[0].pattern);
    try std.testing.expectEqualStrings("src/testing", report.test_inputs[1].pattern);
}

test "a test input entry counts the inputs it holds, the first entry holding one counting it; one holding none is stale" {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "src/a_test.zig", .bytes = "pub const a = 1;" },
        .{ .name = "src/testing/fake.zig", .bytes = "pub const b = 2;" },
        .{ .name = "src/testing/b_test.zig", .bytes = "pub const c = 3;" },
        .{ .name = "src/main.zig", .bytes = "pub const d = 4;" },
    }, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.test_inputs = &.{ .{ .path = "src/**/*_test.zig" }, .{ .module = "src/testing" }, .{ .path = "test/*.zig" } };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 3), report.test_inputs.len); // safe: one count per configured entry.
    try std.testing.expectEqual(@as(usize, 2), report.test_inputs[0].files); // safe: both _test files, the testing one first matched here.
    try std.testing.expectEqual(@as(usize, 1), report.test_inputs[1].files); // safe: fake.zig alone.
    try std.testing.expectEqual(@as(usize, 0), report.test_inputs[2].files); // safe: no input under test/.
}

test "a test input is test code to every rule, whatever the caller classified" {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "bench/main.zig", .bytes = "fn g() !void {}\npub fn f() void {\n    g() catch unreachable;\n}\n" },
        .{ .name = "src/main.zig", .bytes = "fn g() !void {}\npub fn f() void {\n    g() catch unreachable;\n}\n" },
    }, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.selections = &.{.{ .rule = .Z026, .level = .gate }};
    config.test_inputs = &.{.{ .module = "bench" }};
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: src/main.zig's alone.
}

test "an import no mapping names stops the run, named at its file; Zig's own builtin is none" {
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "one.zig", .bytes = "const lib = @import(\"lib\"); const other = @import(\"other\"); pub fn f() void { _ = lib; _ = other; }" },
        .{ .name = "two.zig", .bytes = "const lib = @import(\"lib\"); pub fn g() void { _ = lib; }" },
        .{ .name = "three.zig", .bytes = "const builtin = @import(\"builtin\"); pub fn h() bool { return builtin.is_test; }" },
    }, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z012, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    // Each import no mapping names stops the run, at its file: one.zig's two and two.zig's one;
    // Zig's own builtin is no file glint lacks.
    try std.testing.expectEqual(@as(usize, 3), report.errors.len); // safe: fixture imports counted by hand.
    try std.testing.expect(!report.complete);
}

test "an import no mapping names is nothing where it is written under a branch, bound to a name there or in a container the branch gives" {
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "one.zig", .bytes =
        \\const builtin = @import("builtin");
        \\const console = if (builtin.os.tag == .windows) struct {
        \\    const w = @import("winmod");
        \\    fn open() void { w.open(); }
        \\} else struct {
        \\    fn open() void {}
        \\};
        \\pub fn f() void {
        \\    if (builtin.os.tag == .windows) {
        \\        const w = @import("winmod");
        \\        w.go();
        \\    }
        \\    console.open();
        \\}
    }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.Z012, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expectEqual(@as(usize, 0), report.errors.len);
    try std.testing.expect(report.complete);
}

/// A run of aegis's A013, its drop-in `assert.invariant`, on `program`, beside `other.zig`, a
/// file of the same package that imports aegis: the program's bytes after the run's fixes.
fn dropInFixed(a: std.mem.Allocator, program: []const u8, findings: usize) ![]const u8 {
    const P = glint.Project;
    const pack = "const std = @import(\"std\");\npub const assert = @import(\"assert.zig\");\npub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .A013, .name = \"contracts\", .kind = .ban, .reads = .replaces, .default = false, .purpose = \"p\" }}, .replaces = .{.{ .rule = .A013, .decl = std.debug.assert, .with = .{ assert.invariant, assert.never }, .drop_in = assert.invariant, .why = \"w\" }} };";
    const inputs = [_]P.Input{
        .{ .name = "program.zig", .bytes = program },
        .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
        .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }", .selected = false },
        .{ .name = "aegis.zig", .bytes = pack, .selected = false, .package = "aegis", .fingerprint = 7 },
        .{ .name = "assert.zig", .bytes = "pub fn invariant(ok: bool, comptime m: []const u8) void { if (!ok) @panic(m); }\npub inline fn never(comptime m: []const u8) noreturn { @panic(m); }", .selected = false, .package = "aegis", .fingerprint = 7 },
        .{ .name = "other.zig", .bytes = "const aegis = @import(\"aegis\");\ncomptime { _ = aegis; }", .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "std", .target = 1 },
        .{ .from = 0, .spelling = "aegis", .target = 3 },
        .{ .from = 1, .spelling = "debug.zig", .target = 2 },
        .{ .from = 3, .spelling = "assert.zig", .target = 4 },
        .{ .from = 3, .spelling = "std", .target = 1 },
        .{ .from = 5, .spelling = "aegis", .target = 3 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    const declared = try glint.packageRules(a, &project);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = declared[0].id, .level = .report }} } });
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(findings, report.diagnostics.len);
    const changed = try glint.Fix.apply(a, &project, &report);
    for (changed) |one| if (@backingInt(one.file) == 0) return one.bytes;
    return program;
}

test "A013's drop-in fix writes each call with the answer and its condition as written, an alias with every call through it, and the import the file lacks, dropping the one whose last use it rewrote" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program =
        \\//! doc
        \\const std = @import("std");
        \\const assert = std.debug.assert;
        \\pub fn a(x: u8) u8 {
        \\    assert(x < 9);
        \\    assert(
        \\        x != "\\"[0],
        \\    );
        \\    return x;
        \\}
        \\pub fn b(x: u8) u8 { std.debug.assert(x  !=
        \\    3); return x; }
        \\
    ;
    // std's every use is a call the fix rewrites: its import goes with them.
    const fixed =
        \\//! doc
        \\const aegis = @import("aegis");
        \\const assert = aegis.assert.invariant;
        \\pub fn a(x: u8) u8 {
        \\    assert(x < 9, "x < 9");
        \\    assert(
        \\        x != "\\"[0],
        \\        "x != \"\\\\\"[0]",
        \\    );
        \\    return x;
        \\}
        \\pub fn b(x: u8) u8 { aegis.assert.invariant(x  !=
        \\    3, "x != 3"); return x; }
        \\
    ;
    // The alias, the one site of its two calls, and the direct call.
    try std.testing.expectEqualStrings(fixed, try dropInFixed(arena.allocator(), program, 2));
}

test "A013's drop-in fix spells the answer through the file's own import of the package, under its name; an import still used elsewhere stays" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program = "const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: u8) void { std.debug.assert(x > 1); }\n";
    try std.testing.expectEqualStrings("const contract = @import(\"aegis\");\npub fn f(x: u8) void { contract.assert.invariant(x > 1, \"x > 1\"); }\n", try dropInFixed(arena.allocator(), program, 1));
    // std's other use keeps it; a public import is the file's surface, kept whatever the fix rewrote.
    const used = "const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: u8) void { std.debug.assert(x > 1); }\npub const D = std.debug;\n";
    try std.testing.expectEqualStrings("const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: u8) void { contract.assert.invariant(x > 1, \"x > 1\"); }\npub const D = std.debug;\n", try dropInFixed(arena.allocator(), used, 1));
    const public = "pub const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: u8) void { std.debug.assert(x > 1); }\n";
    try std.testing.expectEqualStrings("pub const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: u8) void { contract.assert.invariant(x > 1, \"x > 1\"); }\n", try dropInFixed(arena.allocator(), public, 1));
}

test "A013's drop-in fix adds its import after the file's `//!` comment, under a license line and in a file that makes none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program = "const assert = @import(\"std\").debug.assert;\npub fn f(x: u8) void { assert(x > 1); }\n";
    const fixed = "const aegis = @import(\"aegis\");\nconst assert = aegis.assert.invariant;\npub fn f(x: u8) void { assert(x > 1, \"x > 1\"); }\n";
    inline for ([_][]const u8{ "", "// License: MIT\n//! Checks.\n", "\n//! Checks,\n//! twice.\n", "// License: MIT\n" }) |head| {
        try std.testing.expectEqualStrings(head ++ fixed, try dropInFixed(arena.allocator(), head ++ program, 1));
    }
}

test "A013's drop-in fix adds the message after the line of a multiline string that ends the call's arguments" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program = "const std = @import(\"std\");\nconst contract = @import(\"aegis\");\npub fn f(x: [*:0]const u8) void { std.debug.assert(x ==\n    \\\\a\n); }\n";
    try std.testing.expectEqualStrings("const contract = @import(\"aegis\");\npub fn f(x: [*:0]const u8) void { contract.assert.invariant(x ==\n    \\\\a\n, \"x == \\\\\\\\a\"\n); }\n", try dropInFixed(arena.allocator(), program, 1));
}

test "A013's drop-in fix leaves an alias used other than by a call, and its sites, as they are; a name the file declares keeps the import out" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // `check` hands the alias on: writing it to the answer would change what `check` is.
    const handed = "const std = @import(\"std\");\nconst assert = std.debug.assert;\nconst check: fn (bool) void = assert;\npub fn f(x: u8) void { assert(x > 1); check(x > 2); }\n";
    try std.testing.expectEqualStrings(handed, try dropInFixed(arena.allocator(), handed, 1));
    // A local `aegis` would shadow an added import of that name, which Zig refuses.
    const shadowed = "const std = @import(\"std\");\npub fn f(aegis: u8) void { std.debug.assert(aegis > 1); }\n";
    try std.testing.expectEqualStrings(shadowed, try dropInFixed(arena.allocator(), shadowed, 1));
}

test "A013's drop-in fix writes a call through the alias's container as it writes one through its name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const imports = "const std = @import(\"std\");\nconst contract = @import(\"aegis\");\n";
    const after = "const contract = @import(\"aegis\");\n";
    const nested = "const check = struct { const assert = std.debug.assert; };\npub fn f(n: u8) void { check.assert(n < 9); }\n";
    try std.testing.expectEqualStrings(after ++ "const check = struct { const assert = contract.assert.invariant; };\npub fn f(n: u8) void { check.assert(n < 9, \"n < 9\"); }\n", try dropInFixed(a, imports ++ nested, 1));
    const own = "const Self = @This();\nconst assert = std.debug.assert;\npub fn f(n: u8) void { assert(n < 9); Self.assert(n > 1); }\n";
    try std.testing.expectEqualStrings(after ++ "const Self = @This();\nconst assert = contract.assert.invariant;\npub fn f(n: u8) void { assert(n < 9, \"n < 9\"); Self.assert(n > 1, \"n > 1\"); }\n", try dropInFixed(a, imports ++ own, 1));
    // Another container's member of the name is none of its uses.
    const other = "const assert = std.debug.assert;\nconst Quiet = struct { fn assert(ok: bool) void { _ = ok; } };\npub fn f(n: u8) void { assert(n < 9); Quiet.assert(n > 1); }\n";
    try std.testing.expectEqualStrings(after ++ "const assert = contract.assert.invariant;\nconst Quiet = struct { fn assert(ok: bool) void { _ = ok; } };\npub fn f(n: u8) void { assert(n < 9, \"n < 9\"); Quiet.assert(n > 1); }\n", try dropInFixed(a, imports ++ other, 1));
    // A use through the container that is no call, or reached by `@field`, leaves the alias.
    const handed = imports ++ "const check = struct { const assert = std.debug.assert; };\nconst held: fn (bool) void = check.assert;\npub fn f(n: u8) void { check.assert(n < 9); held(n > 1); }\n";
    try std.testing.expectEqualStrings(handed, try dropInFixed(a, handed, 1));
    const reflected = imports ++ "const check = struct { const assert = std.debug.assert; };\npub fn f(n: u8) void { @field(check, \"assert\")(n < 9); }\n";
    try std.testing.expectEqualStrings(reflected, try dropInFixed(a, reflected, 1));
}

test "a governed value given to a std reader A001 names is counted not reached in a plain run, never missed" {
    // A ban reads the construct by declaration: std's `mem.asBytes` is a reader A001 names, `same`
    // is none, whatever their bodies do with the value.
    const P = glint.Project;
    const program =
        \\const gov = @import("gov");
        \\const std = @import("std");
        \\pub fn f(c: *const gov.Counted) *const [8]u8 { return std.mem.asBytes(c); }
        \\pub fn g(c: gov.Counted) gov.Counted { return std.mem.same(c); }
    ;
    const inputs = [_]P.Input{
        .{ .name = "program.zig", .bytes = program },
        .{ .name = "gov.zig", .bytes =
        \\pub const Counted = struct { gov_n: u64, pub fn init(n: u64) Counted { return .{ .gov_n = n }; } };
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X001, .name = "governed state", .kind = .ban, .reads = .governed, .default = true, .purpose = "p" }}, .governed = .{.{ .type = Counted, .internal = .{.gov_n} }} };
        , .selected = false, .package = "gov", .fingerprint = 7 },
        .{ .name = "std.zig", .bytes = "pub const mem = @import(\"mem.zig\");", .selected = false },
        .{ .name = "mem.zig", .bytes =
        \\pub fn asBytes(v: anytype) *const [8]u8 { return if (true) (@ptrCast(v)) else unreachable; }
        \\pub fn same(v: anytype) @TypeOf(v) { return if (true) (v) else v; }
        , .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "gov", .target = 1 },
        .{ .from = 0, .spelling = "std", .target = 2 },
        .{ .from = 2, .spelling = "mem.zig", .target = 3 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.package_defaults = true;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    // A plain run: `c`'s type is the compilation's, and none is given. The ban reports nothing
    // and passes nothing: the reader's call is counted not reached, never missed.
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len); // safe: no finding without a type
    var not_reached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "X001")) {
        not_reached = rule.sites;
    };
    try std.testing.expectEqual(@as(usize, 1), not_reached);
}

test "what glint cannot read under a ban a package declares is counted where the ban only reports, and stops a run it gates" {
    const P = glint.Project;
    var project = try P.init(std.testing.allocator, &.{
        .{ .name = "a.zig", .bytes = "const pkg = @import(\"pkg\");\npub const check = pkg.check;\n" },
        .{ .name = "pkg.zig", .bytes =
        \\const std = @import("std");
        \\pub fn check(ok: bool) void { if (!ok) @panic("check"); }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "checks", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{.{ .rule = .X002, .decl = std.debug.gone, .with = .{check}, .why = "w" }} };
        , .selected = false, .package = "pkg", .fingerprint = 9 },
        .{ .name = "std.zig", .bytes = "pub const debug = struct {};", .selected = false },
    }, &.{
        .{ .from = 0, .spelling = "pkg", .target = 1 },
        .{ .from = 1, .spelling = "std", .target = 2 },
    }, .{});
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const declared = try glint.packageRules(arena.allocator(), &project);
    for ([_]glint.Config.Level{ .report, .gate }) |level| {
        var config = glint.Config.none();
        config.selections = &.{.{ .rule = declared[0].id, .level = level }};
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(level == .report, report.complete);
        try std.testing.expectEqual(@as(usize, if (level == .report) 0 else 1), report.errors.len);
        try std.testing.expectEqual(@as(usize, if (level == .report) 1 else 0), report.unread.len);
        if (level == .report) try std.testing.expectEqualDeep(glint.Report.RuleSites{ .name = "X002", .sites = 1 }, report.unread[0]);
    }
}

test "two revisions of one package in a program: a file is held to the entries of those it reaches, each site found once, and either's answer answers it" {
    // `old` is what a dependency pins, `new` what the program imports. Both replace std's assert
    // and its Raw; `new` alone replaces std's extra.
    const P = glint.Project;
    const calls = "pub fn f(x: u8) void { std.debug.assert(x != 0); std.debug.extra(); }\n";
    const pack = struct {
        fn source(comptime purpose: []const u8, comptime more: []const u8) []const u8 {
            return "const std = @import(\"std\");\npub fn check(ok: bool) void { if (!ok) @panic(\"check\"); }\npub fn Own(comptime T: type) type { return struct { held: T }; }\n" ++
                "pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = \"checks\", .kind = .ban, .reads = .replaces, .default = true, .purpose = \"" ++ purpose ++ "\" }}, .replaces = .{\n" ++
                "    .{ .rule = .X002, .decl = std.debug.assert, .with = .{check}, .why = \"" ++ purpose ++ "\" },\n    .{ .rule = .X002, .decl = std.debug.Raw, .with = .{Own}, .why = \"" ++ purpose ++ "\" },\n" ++ more ++ "} };\n";
        }
    }.source;
    const inputs = [_]P.Input{
        .{ .name = "app.zig", .bytes = "const std = @import(\"std\");\nconst pkg = @import(\"pkg\");\n" ++ calls },
        .{ .name = "through.zig", .bytes = "const std = @import(\"std\");\nconst dep = @import(\"dep\");\n" ++ calls },
        .{ .name = "both.zig", .bytes = "const std = @import(\"std\");\nconst pkg = @import(\"pkg\");\nconst dep = @import(\"dep\");\n" ++ calls ++ "pub fn g(a: *dep.pkg.Own(std.debug.Raw), b: *pkg.Own(std.debug.Raw)) void { _ = a; _ = b; }\npub fn h(c: *std.debug.Raw) void { _ = c; }\n" },
        .{ .name = "neither.zig", .bytes = "const std = @import(\"std\");\n" ++ calls },
        .{ .name = "dep.zig", .bytes = "pub const pkg = @import(\"pkg\");\n", .selected = false, .package = "dep", .fingerprint = 3 },
        .{ .name = "old.zig", .bytes = pack("old", ""), .selected = false, .package = "pkg", .fingerprint = 9 },
        .{ .name = "new.zig", .bytes = pack("new", "    .{ .rule = .X002, .decl = std.debug.extra, .with = .{check}, .why = \"new\" },\n"), .selected = false, .package = "pkg", .fingerprint = 9 },
        .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
        .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }\npub fn extra() void {}\npub const Raw = struct { n: u8 };", .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "std", .target = 7 },
        .{ .from = 1, .spelling = "std", .target = 7 },
        .{ .from = 2, .spelling = "std", .target = 7 },
        .{ .from = 3, .spelling = "std", .target = 7 },
        .{ .from = 5, .spelling = "std", .target = 7 },
        .{ .from = 6, .spelling = "std", .target = 7 },
        .{ .from = 7, .spelling = "debug.zig", .target = 8 },
        .{ .from = 0, .spelling = "pkg", .target = 6 },
        .{ .from = 1, .spelling = "dep", .target = 4 },
        .{ .from = 2, .spelling = "pkg", .target = 6 },
        .{ .from = 2, .spelling = "dep", .target = 4 },
        .{ .from = 4, .spelling = "pkg", .target = 5 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.package_defaults = true;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(report.complete);
    const said = struct {
        fn count(all: []const glint.Report.Diagnostic, file: usize, why: []const u8) usize {
            var n: usize = 0;
            for (all) |diagnostic| n += @intFromBool(@backingInt(diagnostic.span.file) == file and std.mem.find(u8, diagnostic.message, why) != null);
            return n;
        }
    }.count;
    // app.zig: the newer's assert and extra. through.zig: the older's assert alone. both.zig: assert,
    // extra and the bare Raw, each once and as the nearer says.
    try std.testing.expectEqual([4][2]usize{ .{ 0, 2 }, .{ 1, 0 }, .{ 0, 3 }, .{ 0, 0 } }, [4][2]usize{
        .{ said(report.diagnostics, 0, ": old;"), said(report.diagnostics, 0, ": new;") },
        .{ said(report.diagnostics, 1, ": old;"), said(report.diagnostics, 1, ": new;") },
        .{ said(report.diagnostics, 2, ": old;"), said(report.diagnostics, 2, ": new;") },
        .{ said(report.diagnostics, 3, ": old;"), said(report.diagnostics, 3, ": new;") },
    });
}

test "a package's declared rule binds the files whose module graph reaches the package, and no other" {
    // `pkg` declares that std.debug.assert is replaced. The library's root imports it, so the
    // root and the helper its root compiles are bound; a tool that imports only std is not, nor
    // is production code only a test imports beside `pkg`. (The test's own call is test code,
    // which a ban does not judge.)
    const P = glint.Project;
    const call = "const std = @import(\"std\");\npub fn f(x: u8) void { std.debug.assert(x != 0); }\n";
    const inputs = [_]P.Input{
        .{ .name = "lib/root.zig", .bytes = "const pkg = @import(\"pkg\");\npub const helper = @import(\"helper.zig\");\n" ++ call },
        .{ .name = "lib/helper.zig", .bytes = call },
        .{ .name = "tool.zig", .bytes = call },
        .{ .name = "tested.zig", .bytes = call },
        .{ .name = "t.zig", .bytes = "const pkg = @import(\"pkg\");\nconst tested = @import(\"tested.zig\");\n" ++ call, .classification = .@"test" },
        .{ .name = "pkg.zig", .bytes =
        \\const std = @import("std");
        \\pub fn check(ok: bool) void { if (!ok) @panic("check"); }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "checks", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = .{check}, .why = "w" }} };
        , .selected = false, .package = "pkg", .fingerprint = 9 },
        .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
        .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }", .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "pkg", .target = 5 },
        .{ .from = 0, .spelling = "helper.zig", .target = 1 },
        .{ .from = 4, .spelling = "pkg", .target = 5 },
        .{ .from = 4, .spelling = "tested.zig", .target = 3 },
        .{ .from = 5, .spelling = "std", .target = 6 },
        .{ .from = 6, .spelling = "debug.zig", .target = 7 },
        .{ .from = 0, .spelling = "std", .target = 6 },
        .{ .from = 1, .spelling = "std", .target = 6 },
        .{ .from = 2, .spelling = "std", .target = 6 },
        .{ .from = 3, .spelling = "std", .target = 6 },
        .{ .from = 4, .spelling = "std", .target = 6 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.package_defaults = true;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    var bound: [5]usize = @splat(0);
    for (report.diagnostics) |diagnostic| bound[@backingInt(diagnostic.span.file)] += 1;
    try std.testing.expectEqual([5]usize{ 1, 1, 0, 0, 0 }, bound);
}

test "a package's lint_rules naming what it replaces is declaration data: no rule reports it there, and the same declaration called is reported" {
    // `pkg` calls std.debug.assert once and names it in its table. A project's P006 and `other`'s
    // X003 (which `pkg` imports, so it binds there) each ban it: each reports the call alone.
    const P = glint.Project;
    const inputs = [_]P.Input{
        .{ .name = "pkg.zig", .bytes =
        \\const std = @import("std");
        \\const other = @import("other");
        \\pub fn check(ok: bool) void { if (!ok) @panic("check"); }
        \\pub fn use(x: u8) void { std.debug.assert(x != 0); }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "checks", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{.{ .rule = .X002, .decl = std.debug.assert, .with = .{check}, .why = "w" }} };
        , .package = "pkg", .fingerprint = 9 },
        .{ .name = "other.zig", .bytes =
        \\const std = @import("std");
        \\pub fn ensure(ok: bool) void { if (!ok) @panic("ensure"); }
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X003, .name = "ensures", .kind = .ban, .reads = .replaces, .default = true, .purpose = "p" }}, .replaces = .{.{ .rule = .X003, .decl = std.debug.assert, .with = .{ensure}, .why = "w" }} };
        , .selected = false, .package = "other", .fingerprint = 8 },
        .{ .name = "std.zig", .bytes = "pub const debug = @import(\"debug.zig\");", .selected = false },
        .{ .name = "debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }", .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "std", .target = 2 },
        .{ .from = 0, .spelling = "other", .target = 1 },
        .{ .from = 1, .spelling = "std", .target = 2 },
        .{ .from = 2, .spelling = "debug.zig", .target = 3 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.package_defaults = true;
    config.selections = &.{.{ .rule = .P006, .level = .gate }};
    config.disallowed = &.{.{ .source = "std", .declaration = "debug.assert", .reason = "checks belong to pkg", .replacement = "pkg.check" }};
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(report.complete);
    const table = std.mem.find(u8, inputs[0].bytes, "pub const lint_rules").?;
    var names: [2][]const u8 = undefined;
    try std.testing.expectEqual(@as(usize, 2), report.diagnostics.len);
    for (report.diagnostics, &names) |diagnostic, *name| {
        try std.testing.expectEqual(@as(u32, 0), @backingInt(diagnostic.span.file));
        try std.testing.expect(diagnostic.span.start < table);
        name.* = diagnostic.name;
    }
    std.mem.sort([]const u8, &names, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    try std.testing.expectEqualStrings("P006", names[0]);
    try std.testing.expectEqualStrings("X003", names[1]);
}

test "Z012 with no exported root stated says nothing of file-level public declarations" {
    // Hygiene reports only what it is sure of: without a root the build exports, nothing proves a
    // file's `pub` reaches a consumer. The same file, stated as a root, is reported.
    const source = "const Hidden = struct {}; pub fn create() Hidden { return .{}; }";
    for ([_]bool{ false, true }) |exported| {
        var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "lib", .bytes = source, .exported = exported }}, &.{}, .{});
        defer project.deinit();
        var config = glint.Config.none();
        config.set(.Z012, true);
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(@as(usize, @intFromBool(exported)), report.diagnostics.len); // safe: one site, reported only from a root
    }
}

test "an external module is read as nothing glint has: its import, its members, no run error" {
    // translate-c's output or a Run step's file exists only after a build step: a bodiless input,
    // never linted. Its import resolves to it, a member read through it is unknown, and the run
    // completes; the same import with no input for it stops the run.
    const program =
        \\const sdl = @import("sdl");
        \\pub fn start() c_int { return sdl.SDL_Init(sdl.SDL_INIT_VIDEO); }
    ;
    for ([_]bool{ true, false }) |external| {
        const inputs = [_]glint.Project.Input{
            .{ .name = "program.zig", .bytes = program },
            .{ .name = "<external sdl>", .bytes = "", .selected = false, .external = true },
        };
        const imports = [_]glint.Project.Import{.{ .from = 0, .spelling = "sdl", .target = 1 }};
        var project = try glint.Project.init(std.testing.allocator, if (external) &inputs else inputs[0..1], if (external) &imports else &.{}, .{});
        defer project.deinit();
        var config = glint.Config.reviewed();
        config.set(.P007, true);
        var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
        defer report.deinit();
        try std.testing.expectEqual(external, report.complete);
        // Nothing of the module is read: the one finding is P007's, the import itself, a seam's to
        // answer.
        if (external) {
            try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len);
            try std.testing.expectEqualStrings("P007", report.diagnostics[0].name);
            try std.testing.expectEqual(@as(u32, 1), report.diagnostics[0].span.line);
        }
    }
}

test "a literal's call in a const's per-value choice is typed by the const's place, not by its own value, and the run ends" {
    // airlock's Lock.create: `.fromRaw(0)`'s callee is read from its place's type, the `const`
    // it initializes; the const's value is that very choice, so reading it was a cycle that
    // restarted at depth 0 each round and overflowed the stack. Each rule that reads calls.
    const source =
        \\const Span = struct {
        \\    raw: u32,
        \\    pub fn fromRaw(n: u32) Span {
        \\        return .{ .raw = n };
        \\    }
        \\};
        \\const Contention = union(enum) { fail, wait: u32 };
        \\pub fn create(c: Contention) Span {
        \\    const deadline: Span = switch (c) {
        \\        .fail => .fromRaw(0),
        \\        .wait => |d| .fromRaw(d),
        \\    };
        \\    const later: Span = if (deadline.raw == 0) .fromRaw(1) else deadline;
        \\    return later;
        \\}
        \\pub const fixed: Span = switch (@sizeOf(usize)) {
        \\    8 => .fromRaw(8),
        \\    else => .fromRaw(4),
        \\};
        \\
    ;
    for ([_]glint.Rule{ .P007, .Z058, .Z039, .Z011, .Z006, .P014 }) |rule| try check(rule, source, 0);
}

test "P007 reads nothing in a branch an @hasDecl guard keeps from every build, and the run is complete" {
    // preflight's structure.zig: `ci/layers.zig` may declare `reexports`; where it does not, the
    // branch that reads it is compiled in no build, and its member is no site, read or unread.
    try check(.P007,
        \\const declared = @import("layers");
        \\pub const reexports = if (@hasDecl(declared, "reexports")) blk: {
        \\    var list: [declared.reexports.len]u8 = undefined;
        \\    for (declared.reexports, 0..) |r, i| list[i] = r.from;
        \\    break :blk list;
        \\} else [0]u8{};
        \\
    , 0);
}

test "P007 counts arithmetic on a value through a member of a build's choice of namespaces, and the run is complete" {
    // shuttle's x86_64.zig: `const rc = linux.syscall3(...); rc + usable`, `syscall3` a member of
    // the per-architecture choice std's linux.zig makes; its type is the compilation's.
    try check(.P007,
        \\const builtin = @import("builtin");
        \\const A = struct {
        \\    pub fn call() usize {
        \\        return 1;
        \\    }
        \\};
        \\const B = struct {
        \\    pub fn call() usize {
        \\        return 2;
        \\    }
        \\};
        \\const impl = if (builtin.cpu.arch == .x86_64) impl: {
        \\    break :impl A;
        \\} else impl: {
        \\    break :impl B;
        \\};
        \\pub const call = impl.call;
        \\pub fn f(n: usize) usize {
        \\    const rc = call();
        \\    return rc + n;
        \\}
        \\
    , 0);
}

test "a suppression over a site its ban counts, undecided in this run, is not stale" {
    // shuttle's Context.zig: a `@ptrCast` 0.8.1 reported, which a run with no compiled root
    // counts (the operand's type is the compilation's): the suppression's reason stands for the
    // run that decides the site, and no finding is suppressed.
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "root", .bytes = "pub fn f(x: *anyopaque) *u32 {\n    " ++ ignore ++ "P007 -- the caller hands its own counter\n    return @ptrCast(@alignCast(x));\n}\n" }}, &.{}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    config.set(.P007, true);
    config.strict_suppressions = true;
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    try std.testing.expect(report.complete);
    try std.testing.expectEqual(@as(usize, 0), report.stale_suppressions);
    try std.testing.expectEqual(@as(usize, 0), report.diagnostics.len);
    try std.testing.expectEqual(@as(usize, 1), report.not_reached.len);
}

test "Z003 fixes a dropped one-element array repetition with @splat at its length, and reports a longer pattern for a hand rewrite" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const program = "const a = [_]u8{0} ** 4;\nconst c = [_]u8{ 1, 2 } ** 3;\n";
    var project = try glint.Project.init(std.testing.allocator, &.{.{ .name = "root", .bytes = program }}, &.{}, .{});
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{});
    defer report.deinit();
    var fixed: usize = 0;
    var by_hand: usize = 0;
    for (report.diagnostics) |d| {
        try std.testing.expectEqual(glint.Rule.Z003, d.rule);
        if (d.fix.len != 0) fixed += 1;
        if (std.mem.eql(u8, d.message, glint.Dropped.Form.array_repeat.byHand())) by_hand += 1;
    }
    try std.testing.expectEqual(1, fixed);
    try std.testing.expectEqual(1, by_hand);
    const changed = try glint.Fix.apply(a, &project, &report);
    try std.testing.expectEqual(1, changed.len);
    try std.testing.expectEqualStrings("const a = @as([4]u8, @splat(0));\nconst c = [_]u8{ 1, 2 } ** 3;\n", changed[0].bytes);
}

/// `program` after one pass of the fixes of a run of `rules`, over a small std that holds what
/// Z040 and Z011 read of it.
fn fixedOnce(a: std.mem.Allocator, rules: []const glint.Rule, program: []const u8) ![]const u8 {
    const standard =
        \\pub const testing = struct {
        \\    pub fn expect(ok: bool) !void { if (!ok) return error.TestUnexpectedResult; }
        \\    pub fn expectEqual(expected: anytype, actual: anytype) !void { _ = expected; _ = actual; }
        \\};
        \\pub const fs = struct {
        \\    /// Deprecated: use `Io.Dir.max_path_bytes`.
        \\    pub const max_path_bytes = Io.Dir.max_path_bytes;
        \\};
        \\pub const Io = struct { pub const Dir = struct { pub const max_path_bytes = 4096; }; };
    ;
    var project = try glint.Project.init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = program },
        .{ .name = "std.zig", .bytes = standard, .selected = false },
    }, &.{.{ .from = 0, .spelling = "std", .target = 1 }}, .{});
    defer project.deinit();
    var config = glint.Config.none();
    for (rules) |rule| config.set(rule, true);
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    const changed = try glint.Fix.apply(a, &project, &report);
    return if (changed.len == 0) program else changed[0].bytes;
}

test "two rules' fixes that overlap are made one a pass, each whole: Z040's call with its arguments, then the other's" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const opens = "const std = @import(\"std\");\ntest { const n: u32 = 8; const size: u32 = 2; ";
    const once = try fixedOnce(a, &.{ .Z034, .Z040 }, opens ++ "try std.testing.expect(n * size % 8 == 0); }\n");
    try std.testing.expectEqualStrings(opens ++ "try std.testing.expectEqual(0, n * size % 8); }\n", once);
    try std.testing.expectEqualStrings(opens ++ "try std.testing.expectEqual(0, (n * size) % 8); }\n", try fixedOnce(a, &.{ .Z034, .Z040 }, once));
    const alias = try fixedOnce(a, &.{ .Z011, .Z040 }, "const std = @import(\"std\");\ntest { try std.testing.expect(std.fs.max_path_bytes == 4096); }\n");
    try std.testing.expectEqualStrings("const std = @import(\"std\");\ntest { try std.testing.expectEqual(4096, std.fs.max_path_bytes); }\n", alias);
    try std.testing.expectEqualStrings("const std = @import(\"std\");\ntest { try std.testing.expectEqual(4096, std.Io.Dir.max_path_bytes); }\n", try fixedOnce(a, &.{ .Z011, .Z040 }, alias));
}

test "Z040's fix writes over the parentheses around a comparison" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const opens = "const std = @import(\"std\");\ntest { const a: u32 = 1; ";
    try std.testing.expectEqualStrings(opens ++ "try std.testing.expectEqual(2, a); }\n", try fixedOnce(arena.allocator(), &.{.Z040}, opens ++ "try std.testing.expect((a == 2)); }\n"));
}

test "the layout rules read a pool of another name, from another package: each site said in its words, in every file that reaches it but its own, and a rule off by default only where it is asked for" {
    const P = glint.Project;
    const freeing = "pub fn drop(gpa: anytype, list: anytype) void { for (list.items) |item| gpa.destroy(item); }\n";
    const inputs = [_]P.Input{
        .{ .name = "program.zig", .bytes = "const near = @import(\"near\");\ncomptime { _ = near; }\n" ++ freeing },
        .{ .name = "apart.zig", .bytes = freeing },
        // The program reaches the pools through `near` alone, and is held to them all the same.
        .{ .name = "near.zig", .bytes = "const pools = @import(\"pools\");\ncomptime { _ = pools; }", .selected = false, .package = "near", .fingerprint = 8 },
        .{ .name = "pools.zig", .bytes = freeing ++
            \\pub fn Shelf(comptime T: type) type { return struct { values: []T, pub const Ticket = struct { at: u32 }; }; }
            \\pub const lint_rules = .{
            \\    .version = 3,
            \\    .rules = .{
            \\        .{ .id = .S001, .name = "freed one by one", .kind = .hygiene, .reads = .layouts, .default = true, .purpose = "p" },
            \\        .{ .id = .S002, .name = "maps by ticket", .kind = .hygiene, .reads = .layouts, .default = false, .purpose = "p" },
            \\    },
            \\    .layouts = .{
            \\        .{ .rule = .S001, .layout = .freed_each, .with = Shelf, .why = "a Shelf holds them" },
            \\        .{ .rule = .S002, .layout = .keyed_by, .keys = .{.{ .generic = Shelf, .member = .Ticket }}, .with = Shelf, .why = "a Ticket has its place" },
            \\    },
            \\};
        , .package = "pools", .fingerprint = 7 },
        .{ .name = "keyed.zig", .bytes = "const std = @import(\"std\");\nconst pools = @import(\"pools\");\npub const Notes = std.AutoHashMapUnmanaged(pools.Shelf(u8).Ticket, u32);\n" },
        .{ .name = "std.zig", .bytes = "pub fn AutoHashMapUnmanaged(comptime K: type, comptime V: type) type { return struct { k: K, v: V }; }", .selected = false },
    };
    const imports = [_]P.Import{
        .{ .from = 0, .spelling = "near", .target = 2 },
        .{ .from = 2, .spelling = "pools", .target = 3 },
        .{ .from = 4, .spelling = "pools", .target = 3 },
        .{ .from = 4, .spelling = "std", .target = 5 },
    };
    var project = try P.init(std.testing.allocator, &inputs, &imports, .{});
    defer project.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const declared = try glint.packageRules(arena.allocator(), &project);
    try std.testing.expectEqual(@as(usize, 2), declared.len);
    // Unasked, the rule that is on by default alone.
    var unasked = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty } });
    defer unasked.deinit();
    try std.testing.expect(unasked.complete);
    try std.testing.expectEqual(@as(usize, 1), unasked.diagnostics.len);
    try std.testing.expectEqual(declared[0].id, unasked.diagnostics[0].rule);
    try std.testing.expectEqualStrings("a Shelf holds them", unasked.diagnostics[0].message);
    try std.testing.expectEqual(@as(u32, 0), @backingInt(unasked.diagnostics[0].span.file));
    var asked = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = declared[1].id, .level = .report }} } });
    defer asked.deinit();
    const keyed = for (asked.diagnostics) |diagnostic| {
        if (diagnostic.rule == declared[1].id) break diagnostic;
    } else return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("a Ticket has its place", keyed.message);
    try std.testing.expectEqual(@as(u32, 4), @backingInt(keyed.span.file));
}
