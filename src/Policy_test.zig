//! `Policy` as its three readers meet it: a document and a manifest in, levels, files and refusals
//! out.
const std = @import("std");
const Policy = @import("Policy.zig");
const rules = @import("Rule.zig");
const Rule = rules.Rule;
const testing = std.testing;

/// What most packages ship: their build files and their sources.
const manifest = ".{ .name = .fixture, .version = \"0.0.0\", .paths = .{ \"build.zig\", \"build.zig.zon\", \"src\" } }\n";
const digest = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

fn readOne(document: ?[]const u8) !Policy {
    return Policy.read(testing.allocator, document, manifest, .{});
}

/// That `document` is refused, with `said` in one of its refusals.
fn refused(document: []const u8, said: []const u8) !void {
    var diagnostics: Policy.Diagnostics = .init(testing.allocator);
    defer diagnostics.deinit();
    try testing.expectError(error.InvalidConfiguration, Policy.read(testing.allocator, document, manifest, .{ .diagnostics = &diagnostics }));
    for (diagnostics.items()) |problem| if (problem.kind == .refusal and std.mem.find(u8, problem.message, said) != null) return;
    std.debug.print("{s}: no refusal says `{s}`:\n", .{ document, said });
    for (diagnostics.items()) |problem| std.debug.print("  {t} {t}: {s}\n", .{ problem.kind, problem.file, problem.message });
    return error.TestUnexpectedResult;
}

const ban: Rule = @fromBackingInt(@intCast(2000));
const hygiene: Rule = @fromBackingInt(@intCast(2001));
const opt_in: Rule = @fromBackingInt(@intCast(2002));
const internals: Rule = @fromBackingInt(@intCast(2003));
const own: Rule = @fromBackingInt(@intCast(1000));
const declared = [_]rules.Definition{
    .{ .id = ban, .name = "A007", .group = .family_policy, .purpose = "p", .declared = .{ .package = "aegis", .kind = .ban, .reads = .replaces, .default = true, .root = 0 } },
    .{ .id = hygiene, .name = "A004", .group = .family_policy, .purpose = "p", .declared = .{ .package = "aegis", .kind = .hygiene, .reads = .exits, .default = true, .root = 0 } },
    .{ .id = opt_in, .name = "A012", .group = .family_policy, .purpose = "p", .declared = .{ .package = "aegis", .kind = .ban, .reads = .replaces, .default = false, .root = 0 } },
    .{ .id = internals, .name = "A001", .group = .family_policy, .purpose = "p", .declared = .{ .package = "aegis", .kind = .ban, .reads = .governed, .default = true, .root = 0 } },
};
const compiled = [_]rules.Definition{.{ .id = own, .name = "OWN_RULE", .group = .family_policy, .purpose = "p" }};

test "a package with no glint.json has the standard profile: correctness gates, the bans and the style report, and of what a package declares only the ban on its types' internals gates" {
    var policy = try readOne(null);
    defer policy.deinit();
    try policy.resolve(&declared, &compiled, .{});
    const config = policy.config();
    for ([_]Rule{ .Z003, .Z011, .Z013, .Z026, .Z034, .P005, .P006, .P014, .Z044, .Z049, .Z052, .Z053, .Z058, .Z059, internals, own }) |rule| try testing.expectEqual(.gate, config.level(rule));
    for ([_]Rule{ .P003, .P007, .P008, .P009, .D001, .Z001, .Z005, .Z006, .Z009, .Z012, .Z014, .Z016, .Z031, .Z032, .Z069, ban, hygiene }) |rule| try testing.expectEqual(.report, config.level(rule));
    for ([_]Rule{ .Z024, .Z035, .Z067, .Z068, .P010, .P013, opt_in }) |rule| try testing.expectEqual(.off, config.level(rule));
    try testing.expect(config.strict_suppressions and config.metrics);
    try testing.expectEqual(@as(u32, 120), config.max_function_lines);
    var empty = try readOne("{}");
    defer empty.deinit();
    try empty.resolve(&declared, &compiled, .{});
    try testing.expectEqualDeep(config, empty.config());
}

test "each profile starts the levels where it says, for glint's rules and a package's" {
    const Expected = struct { []const u8, rules.Config.Level, rules.Config.Level, rules.Config.Level, rules.Config.Level, rules.Config.Level, bool };
    // The document, then Z003, P007, a package's ban on what it replaces, its ban on its types'
    // internals and its hygiene rule, then strict suppressions.
    for ([_]Expected{
        .{ "{\"profile\":\"none\"}", .off, .off, .off, .off, .off, false },
        .{ "{\"profile\":\"core\"}", .gate, .off, .report, .gate, .report, false },
        .{ "{\"profile\":\"standard\"}", .gate, .report, .report, .gate, .report, true },
        .{ "{\"profile\":\"strict\"}", .gate, .gate, .gate, .gate, .report, true },
        .{ "{\"profile\":\"reviewed\"}", .report, .report, .report, .report, .report, false },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var policy = try readOne(case[0]);
        defer policy.deinit();
        try policy.resolve(&declared, &.{}, .{});
        const config = policy.config();
        try testing.expectEqual(case[1], config.level(.Z003));
        try testing.expectEqual(case[2], config.level(.P007));
        try testing.expectEqual(case[3], config.level(ban));
        try testing.expectEqual(case[4], config.level(internals));
        try testing.expectEqual(case[5], config.level(hygiene));
        try testing.expectEqual(.off, config.level(opt_in));
        try testing.expectEqual(case[6], config.strict_suppressions);
    }
}

test "a rule set by name holds over the profile, and one set below it is said once" {
    var diagnostics: Policy.Diagnostics = .init(testing.allocator);
    defer diagnostics.deinit();
    var policy = try Policy.read(testing.allocator,
        \\{"rules":[{"id":"P005","level":"off"},{"id":"Z006","level":"gate"},{"id":"A001","level":"report"},{"id":"A012","level":"gate"},{"id":"OWN_RULE","level":"off"}]}
    , manifest, .{ .diagnostics = &diagnostics });
    defer policy.deinit();
    try policy.resolve(&declared, &compiled, .{ .diagnostics = &diagnostics });
    const config = policy.config();
    try testing.expectEqual(.off, config.level(.P005));
    try testing.expectEqual(.gate, config.level(.Z006));
    try testing.expectEqual(.report, config.level(internals));
    try testing.expectEqual(.gate, config.level(opt_in));
    try testing.expectEqual(.off, config.level(own));
    try testing.expectEqual(@as(usize, 2), diagnostics.items().len);
    try testing.expectEqualStrings("P005 is set to off, below the gate the profile `standard` gives it", diagnostics.items()[0].message);
    try testing.expectEqualStrings("A001 is set to report, below the gate the profile `standard` gives it", diagnostics.items()[1].message);
    for (diagnostics.items()) |problem| try testing.expect(problem.kind == .note and problem.file == .document);
}

test "a declaring package's name in the rules sets its bans, those off by default left out, and a rule's own entry goes over it in either order" {
    const Case = struct { []const u8, rules.Config.Level, rules.Config.Level };
    // The document, then the ban on what the package replaces and the one on its types' internals.
    for ([_]Case{
        .{ "{\"rules\":[{\"id\":\"aegis\",\"level\":\"gate\"}]}", .gate, .gate },
        .{ "{\"profile\":\"core\",\"rules\":[{\"id\":\"aegis\",\"level\":\"gate\"}]}", .gate, .gate },
        .{ "{\"rules\":[{\"id\":\"aegis\",\"level\":\"gate\"},{\"id\":\"A007\",\"level\":\"off\"}]}", .off, .gate },
        .{ "{\"rules\":[{\"id\":\"A007\",\"level\":\"off\"},{\"id\":\"aegis\",\"level\":\"gate\"}]}", .off, .gate },
        .{ "{\"profile\":\"strict\",\"rules\":[{\"id\":\"aegis\",\"level\":\"off\"}]}", .off, .off },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var policy = try readOne(case[0]);
        defer policy.deinit();
        try policy.resolve(&declared, &compiled, .{});
        const config = policy.config();
        try testing.expectEqual(case[1], config.level(ban));
        try testing.expectEqual(case[2], config.level(internals));
        // Neither a ban that waits to be asked for by name nor hygiene is the package's name's to set.
        try testing.expectEqual(.off, config.level(opt_in));
        try testing.expectEqual(.report, config.level(hygiene));
    }
}

test "a package's name that puts its bans below the profile is said once, and only of bans the document does not name" {
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "{\"profile\":\"strict\",\"rules\":[{\"id\":\"aegis\",\"level\":\"report\"}]}", "aegis is set to report, below the gate the profile `strict` gives it" },
        .{ "{\"rules\":[{\"id\":\"aegis\",\"level\":\"gate\"}]}", null },
        .{ "{\"rules\":[{\"id\":\"aegis\",\"level\":\"report\"},{\"id\":\"A001\",\"level\":\"gate\"}]}", null },
    }) |case| {
        var diagnostics: Policy.Diagnostics = .init(testing.allocator);
        defer diagnostics.deinit();
        var policy = try readOne(case[0]);
        defer policy.deinit();
        try policy.resolve(&declared, &compiled, .{ .diagnostics = &diagnostics });
        try testing.expectEqual(@as(usize, @intFromBool(case[1] != null)), diagnostics.items().len);
        if (case[1]) |said| try testing.expectEqualStrings(said, diagnostics.items()[0].message);
    }
}

test "a document glint cannot hold is refused whole, and says where or what" {
    for ([_][2][]const u8{
        // The place is where the reader stands: just past the key.
        .{ "{\"rule\":[]}", "1:8: a key glint does not have" },
        .{ "{\"profile\":", "not the JSON glint reads" },
        .{ "{\"profile\":\"core\",\"profile\":\"none\"}", "a key given twice" },
        .{ "{\"profile\":\"famliy\"}", "profile `famliy` is not one glint has" },
        .{ "{\"rules\":[{\"id\":\"Z999\",\"level\":\"gate\"}]}", "`Z999` is not a rule glint has" },
        .{ "{\"rules\":[{\"id\":\"Z006\",\"level\":\"loud\"}]}", "a level is off, report or gate" },
        .{ "{\"rules\":[{\"id\":\"Z006\"}]}", "an entry that lacks a key it needs" },
        .{ "{\"rules\":[{\"id\":\"A7\",\"level\":\"gate\"},{\"id\":\"A7\",\"level\":\"off\"}]}", "A7 is listed twice" },
        .{ "{\"paths\":[\"\"]}", "`paths` names files and directories" },
        .{ "{\"max_function_lines\":0}", "`max_function_lines`" },
        .{ "{\"function_exceptions\":[{\"function\":\"f\",\"lines\":9,\"reason\":\"why\"}]}", "an entry that lacks a key it needs" },
        .{ "{\"function_exceptions\":[{\"path\":\"src/a.zig\",\"function\":\"f\",\"lines\":9,\"reason\":\" \"}]}", "`f` in `src/a.zig` needs" },
        .{ "{\"function_exceptions\":[{\"path\":\"src/a.zig\",\"function\":\"f\",\"lines\":9,\"reason\":\"r\"},{\"path\":\"./src/a.zig\",\"function\":\"f\",\"lines\":8,\"reason\":\"r\"}]}", "`f` in `src/a.zig` is listed twice" },
        .{ "{\"vendored\":[{\"path\":\"src/a.zig\",\"upstream\":\"u\",\"verification\":\" \",\"sha256\":\"" ++ digest ++ "\"}]}", "vendored: `src/a.zig` needs" },
        .{ "{\"vendored\":[{\"path\":\"src/a.zig\",\"upstream\":\"u\",\"verification\":\"v\",\"sha256\":\"aaaa\"}]}", "64 hex digits" },
        .{ "{\"vendored\":[{\"path\":\"src/a.zig\",\"upstream\":\"u\",\"verification\":\"v\",\"sha256\":\"zz" ++ digest[2..] ++ "\"}]}", "64 hex digits" },
        .{ "{\"test_support\":[\"src/[a\"]}", "test_support: the pattern `src/[a` is refused at byte" },
        .{ "{\"seams\":[{\"file\":\"src/[a\",\"rules\":[\"P007\"],\"reason\":\"r\"}]}", "the pattern `src/[a` is refused at byte" },
        .{ "{\"seams\":[{\"file\":\"build.zig\",\"rules\":[\"P007\"],\"reason\":\"r\"},{\"rules\":[\"P007\"],\"reason\":\"r\"}]}", "seams[1]:" },
        .{ "{\"test_inputs\":[{}]}", "test_inputs[0]:" },
        .{ "{\"disallowed\":[{\"declaration\":\"debug.print\",\"reason\":\"r\",\"replacement\":\"x\"}]}", "disallowed[0]:" },
    }) |case| try refused(case[0], case[1]);
}

test "a manifest Zig would refuse is refused; with none every file is held to what ships, and that is said once" {
    var diagnostics: Policy.Diagnostics = .init(testing.allocator);
    defer diagnostics.deinit();
    for ([_][]const u8{ ".{ .name = ", ".{ .name = .a }", ".{ .paths = 1 }", ".{ .name = \"\\ld\", .paths = .{\"\"} }", "\xff" }) |bad| {
        const before = diagnostics.items().len;
        try testing.expectError(error.InvalidConfiguration, Policy.read(testing.allocator, null, bad, .{ .diagnostics = &diagnostics }));
        try testing.expectEqual(before + 1, diagnostics.items().len);
        try testing.expect(diagnostics.items()[before].kind == .refusal and diagnostics.items()[before].file == .manifest);
    }
    const before = diagnostics.items().len;
    // What the document says holds without a manifest too.
    var policy = try Policy.read(testing.allocator, "{\"profile\":\"strict\"}", null, .{ .diagnostics = &diagnostics });
    defer policy.deinit();
    try testing.expectEqual(before + 1, diagnostics.items().len);
    try testing.expect(diagnostics.items()[before].kind == .note and diagnostics.items()[before].file == .manifest);
    try testing.expect(policy.ships("bench/main.zig") and policy.ships("a.zig"));
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(.gate, (try policy.forFile(arena.allocator(), "bench/main.zig")).level(.P007));
}

test "a file is held to what its path says: lengths in the sources, bans in what ships, no style in a vendored copy" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var policy = try readOne("{\"rules\":[{\"id\":\"P003\",\"level\":\"gate\"}],\"max_function_lines\":90," ++
        "\"vendored\":[{\"path\":\"src/tls.zig\",\"upstream\":\"std's tls client\",\"verification\":\"check-tls\",\"sha256\":\"" ++ digest ++ "\"}]," ++
        "\"function_exceptions\":[{\"path\":\"src/big.zig\",\"function\":\"compress\",\"lines\":150,\"reason\":\"one asm block\"}]}");
    defer policy.deinit();
    try policy.resolve(&declared, &compiled, .{});
    const main = try policy.forFile(a, "src/main.zig");
    try testing.expectEqual(@as(u32, 90), main.max_function_lines);
    try testing.expectEqual(.gate, main.level(.P003));
    try testing.expectEqual(.report, main.level(.D001));
    try testing.expectEqual(@as(usize, 0), main.function_exceptions.len);
    const big = try policy.forFile(a, "src/big.zig");
    try testing.expectEqual(@as(usize, 1), big.function_exceptions.len);
    try testing.expectEqualStrings("compress", big.function_exceptions[0].function);
    // The build script ships, and its length is its own affair.
    const build = try policy.forFile(a, "build.zig");
    try testing.expectEqual(.off, build.level(.P003));
    for ([_]Rule{ .P007, .P008, .P009 }) |rule| try testing.expectEqual(.report, build.level(rule));
    // A tool the package develops with ships nowhere: no ban holds it, and the project's own rule does.
    const bench = try policy.forFile(a, "bench/main.zig");
    for ([_]Rule{ .P003, .P007, .P008, .P009, ban, internals, hygiene }) |rule| try testing.expectEqual(.off, bench.level(rule));
    try testing.expectEqual(.gate, bench.level(own));
    for ([_]Rule{ .Z026, .P014, .Z059 }) |rule| try testing.expectEqual(.gate, bench.level(rule));
    // A vendored file's text is its upstream's; its correctness and its bans are not left out.
    const copy = try policy.forFile(a, "src/tls.zig");
    for ([_]Rule{ .P003, .D001, .Z013, .Z016, .Z001 }) |rule| try testing.expectEqual(.off, copy.level(rule));
    for ([_]Rule{ .Z026, .Z034, .Z003, internals, own }) |rule| try testing.expectEqual(.gate, copy.level(rule));
    for ([_]Rule{ .P007, ban, hygiene }) |rule| try testing.expectEqual(.report, copy.level(rule));
    try testing.expectEqualStrings("check-tls", policy.vendored()[0].verification);
}

test "a vendored file is its upstream's copy while its bytes have the digest, in either case" {
    const hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    var entry: Policy.Vendored = .{ .path = "p", .upstream = "u", .verification = "v", .sha256 = hex.* };
    try testing.expect(entry.unchanged("abc") and !entry.unchanged("abd"));
    _ = std.ascii.upperString(&entry.sha256, hex);
    try testing.expect(entry.unchanged("abc"));
}

test "what is linted: what ships, the build script and the directories code is kept in, and no output, hidden directory or nested build" {
    var policy = try readOne("{\"paths\":[\"./tools/\",\"bench/sample/keep.zig\"]}");
    defer policy.deinit();
    // bench/sample is a build of its own; so is src/sub, which ships whole.
    const builds = struct {
        pub fn nested(_: @This(), directory: []const u8) !bool {
            return std.mem.eql(u8, directory, "bench/sample") or std.mem.eql(u8, directory, "src/sub");
        }
    }{};
    for ([_]struct { []const u8, ?Policy.Scope }{
        .{ "src/a.zig", .ships },      .{ "src/deep/b.zig", .ships },       .{ "build.zig", .ships },
        .{ "src/sub/c.zig", .ships },  .{ "bench/run.zig", .kept },         .{ "ci/layers.zig", .kept },
        .{ "tools/t.zig", .kept },     .{ "bench/sample/keep.zig", .kept }, .{ "bench/sample/other.zig", null },
        .{ "docs/x.zig", null },       .{ "src/note.md", null },            .{ "src/zig-out/y.zig", null },
        .{ ".zig-cache/z.zig", null }, .{ "bench/zig-pkg/q.zig", null },    .{ "srcx/a.zig", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqual(case[1], try policy.selects(case[0], builds));
    }
    // A caller refuses a path that is not there by the name the document gave it.
    const roots = policy.roots();
    try testing.expectEqualStrings("./tools/", roots[roots.len - 2].named.?);
    try testing.expectEqualStrings("tools", roots[roots.len - 2].path);
}

test "a file is a test by its name at any depth, support by test_support, and is given to a project as that" {
    var policy = try readOne("{\"test_support\":[\"src/testing/**\"]}");
    defer policy.deinit();
    for ([_]struct { []const u8, Policy.Kind }{
        .{ "src/deep/x_test.zig", .test_file },       .{ "x_test.zig", .test_file },       .{ "src/test_x.zig", .test_file },
        .{ "src/tests.zig", .test_file },             .{ "src/testing.zig", .production }, .{ "src/a.zig", .production },
        .{ "src/testing/lfs/harness.zig", .support },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqual(case[1], policy.kind(case[0]));
    }
    const given = policy.input("src/testing/b.zig", "x", true, .{ .name = "pkg", .fingerprint = 7 });
    try testing.expectEqualStrings("b", given.stem);
    try testing.expect(given.kind == .zig and given.selected and given.classification == .@"test");
    try testing.expectEqualStrings("pkg", given.package);
    try testing.expectEqual(@as(?u64, 7), given.fingerprint);
    const data = policy.input("build.zig.zon", "", false, .{});
    try testing.expect(data.kind == .zon and !data.selected and data.classification == .production);
}

test "a finding fails at gate, and at a release a shipped ban's fails at any level" {
    var policy = try readOne(null);
    defer policy.deinit();
    try policy.resolve(&declared, &compiled, .{});
    try testing.expect(policy.fails(.Z026, .gate, false) and policy.fails(own, .gate, false));
    try testing.expect(!policy.fails(.P007, .report, false) and policy.fails(.P007, .report, true));
    try testing.expect(policy.fails(hygiene, .report, true));
    try testing.expect(!policy.fails(.Z001, .report, true) and !policy.fails(own, .report, true));
    // A declared ban the profile leaves reported fails no release: only the project puts it at gate.
    try testing.expectEqualSlices(Rule, &.{ban}, policy.summed());
    try testing.expect(!policy.fails(ban, .report, true) and policy.fails(ban, .gate, false));
    var strict = try readOne("{\"profile\":\"strict\",\"rules\":[{\"id\":\"A007\",\"level\":\"report\"}]}");
    defer strict.deinit();
    try strict.resolve(&declared, &compiled, .{});
    try testing.expectEqual(@as(usize, 0), strict.summed().len);
    try testing.expect(strict.fails(ban, .report, true));
}

test "what a policy holds below a floor is named with both levels, strict suppressions among it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var standard = try readOne(null);
    defer standard.deinit();
    try standard.resolve(&declared, &.{}, .{});
    try testing.expectEqual(@as(usize, 0), (try standard.below(a, .standard)).len);
    try testing.expectEqual(@as(usize, 0), (try standard.below(a, .none)).len);
    const bans = try standard.below(a, .strict);
    try testing.expectEqualDeep(@as([]const Policy.Below, &.{
        .{ .name = "Z069", .level = .report, .floor = .gate },
        .{ .name = "P007", .level = .report, .floor = .gate },
        .{ .name = "P008", .level = .report, .floor = .gate },
        .{ .name = "P009", .level = .report, .floor = .gate },
        .{ .name = "A007", .level = .report, .floor = .gate },
    }), bans);
    var lowered = try readOne("{\"profile\":\"strict\",\"strict_suppressions\":false,\"rules\":[{\"id\":\"Z026\",\"level\":\"report\"},{\"id\":\"A007\",\"level\":\"off\"}]}");
    defer lowered.deinit();
    try lowered.resolve(&declared, &.{}, .{});
    try testing.expectEqualDeep(@as([]const Policy.Below, &.{
        .{ .name = "Z026", .level = .report, .floor = .gate },
        .{ .name = "A007", .level = .off, .floor = .gate },
        .{ .name = "strict_suppressions", .level = .off, .floor = .gate },
    }), try lowered.below(a, .strict));
}

test "a name no rule of the run has is refused once the packages are read, in rules and in a seam" {
    for ([_][2][]const u8{
        .{ "{\"rules\":[{\"id\":\"A999\",\"level\":\"gate\"}]}", "`A999` is neither a rule this run has nor a package in it that declares a ban" },
        .{ "{\"rules\":[{\"id\":\"sweep\",\"level\":\"gate\"}]}", "`sweep` is neither a rule this run has nor a package in it that declares a ban" },
        .{ "{\"seams\":[{\"file\":\"build.zig\",\"rules\":[\"aegis\"],\"reason\":\"r\"}]}", "seams[0]: `aegis` is not a rule this run has" },
        .{ "{\"seams\":[{\"file\":\"build.zig\",\"rules\":[\"P007\",\"A998\"],\"reason\":\"r\"}]}", "seams[0]: `A998` is not a rule this run has" },
    }) |case| {
        var diagnostics: Policy.Diagnostics = .init(testing.allocator);
        defer diagnostics.deinit();
        var policy = try readOne(case[0]);
        defer policy.deinit();
        try testing.expectError(error.InvalidConfiguration, policy.resolve(&declared, &compiled, .{ .diagnostics = &diagnostics }));
        try testing.expectEqual(@as(usize, 1), diagnostics.items().len);
        try testing.expectEqualStrings(case[1], diagnostics.items()[0].message);
    }
}

test "a rule compiled into the linter that a run would refuse is refused by name" {
    const bad = [_]rules.Definition{
        .{ .id = @fromBackingInt(@intCast(999)), .name = "LOW_ID", .group = .family_policy, .purpose = "p" },
        .{ .id = @fromBackingInt(@intCast(1001)), .name = "Z_FORM", .group = .family_policy, .purpose = "p" },
        .{ .id = @fromBackingInt(@intCast(1002)), .name = "bad-name", .group = .family_policy, .purpose = "p" },
        .{ .id = @fromBackingInt(@intCast(1003)), .name = "NO_PURPOSE", .group = .family_policy, .purpose = "" },
        .{ .id = @fromBackingInt(@intCast(1004)), .name = "NO_VERSION", .group = .family_policy, .purpose = "p", .version = 0 },
        .{ .id = @fromBackingInt(@intCast(1005)), .name = "LOW_ID", .group = .family_policy, .purpose = "p" },
        .{ .id = ban, .name = "SAME_ID", .group = .family_policy, .purpose = "p" },
        .{ .id = @fromBackingInt(@intCast(1006)), .name = "A007", .group = .family_policy, .purpose = "p" },
    };
    var diagnostics: Policy.Diagnostics = .init(testing.allocator);
    defer diagnostics.deinit();
    var policy = try readOne(null);
    defer policy.deinit();
    try testing.expectError(error.InvalidConfiguration, policy.resolve(&declared, &bad, .{ .diagnostics = &diagnostics }));
    try testing.expectEqual(bad.len, diagnostics.items().len);
    for (diagnostics.items()) |problem| try testing.expect(problem.kind == .refusal and problem.file == .project_rules);
}

test "a compiled rule that only reports is at report, and is refused at gate" {
    const quiet = [_]rules.Definition{.{ .id = own, .name = "OWN_RULE", .group = .family_policy, .purpose = "p", .report_only = true }};
    var policy = try readOne(null);
    defer policy.deinit();
    try policy.resolve(&declared, &quiet, .{});
    try testing.expectEqual(.report, policy.config().level(own));
    var gated = try readOne("{\"rules\":[{\"id\":\"OWN_RULE\",\"level\":\"gate\"}]}");
    defer gated.deinit();
    try testing.expectError(error.InvalidConfiguration, gated.resolve(&declared, &quiet, .{}));
}

fn readAndResolve(gpa: std.mem.Allocator) !void {
    var diagnostics: Policy.Diagnostics = .init(gpa);
    defer diagnostics.deinit();
    var policy = try Policy.read(gpa,
        \\{"rules":[{"id":"P005","level":"off"},{"id":"A004","level":"gate"}],"paths":["tools/"],
        \\ "seams":[{"file":"src/{a,b}/*.zig","rules":["P007"],"reason":"r"}]}
    , manifest, .{ .diagnostics = &diagnostics });
    defer policy.deinit();
    // The value moves; what it owns does not.
    var moved = policy;
    try moved.resolve(&declared, &compiled, .{ .diagnostics = &diagnostics });
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    _ = try moved.forFile(arena.allocator(), "src/a.zig");
    try testing.expectEqual(.support, moved.kind("src/testing/a.zig"));
}

test "a policy read, resolved and asked leaks nothing at any allocation that fails" {
    try testing.checkAllAllocationFailures(testing.allocator, readAndResolve, .{});
}
