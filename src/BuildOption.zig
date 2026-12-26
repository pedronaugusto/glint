//! Hygiene, build scripts only (a file named `build.zig`): a module created with a hard-coded
//! `.optimize` (an enum literal: `.ReleaseFast`) where the script also reads the user's choice
//! with `standardOptimizeOption`, or a hard-coded `.target` (`b.resolveTargetQuery(…)`) where it
//! reads `standardTargetOptions`: that module ignores what `-Doptimize` or `-Dtarget` says. Read:
//! the options a call of std's `Build.createModule` or `Build.addModule` is given (Zig 0.17's
//! executables, libraries and tests take a module, not these options), each call resolved by its
//! callee (`Governed.stdCall`). A host-only tool is still a module that ignores the option: the
//! report says which.
const std = @import("std");
const Ast = std.zig.Ast;
const Context = @import("RuleContext.zig");
const Rule = @import("Rule.zig").Rule;
const syntax = @import("syntax.zig");
const Governed = @import("Governed.zig");
const Written = @import("Written.zig");

pub fn check(c: *Context, rule: Rule) Context.Error!void {
    if (!std.mem.endsWith(u8, c.project.at(c.file).input.name, "build.zig")) return;
    const tree = &c.project.at(c.file).file.tree;
    const calls = try c.callsIn(c.file);
    var reads_optimize = false;
    var reads_target = false;
    for (calls) |call| {
        if (try Governed.callsStd(c, rule, call.node, "Build.standardOptimizeOption")) reads_optimize = true;
        if (try Governed.callsStd(c, rule, call.node, "Build.standardTargetOptions")) reads_target = true;
    }
    if (!reads_optimize and !reads_target) return;
    for (calls) |call| {
        const position: usize = if (try Governed.callsStd(c, rule, call.node, "Build.createModule")) 0 else if (try Governed.callsStd(c, rule, call.node, "Build.addModule")) 1 else continue;
        const written = call.written orelse continue;
        if (written.len <= position) continue;
        var buffer: [2]Ast.Node.Index = undefined;
        const options = tree.fullStructInit(&buffer, Written.ungrouped(tree, written[position])) orelse continue;
        const literal = Written.ungrouped(tree, written[position]);
        for (options.ast.fields) |field| {
            // Each field by the declaration of std's module options it names.
            const decls = switch (try c.literalDeclarations(c.file, literal, tree.tokenSlice(tree.firstToken(field) - 2))) {
                .decls => |decls| decls,
                .unknown => |why| {
                    try c.undecidedAt(rule, tree.firstToken(field), why);
                    continue;
                },
            };
            // A mode fixed at compile time (`.ReleaseFast`, or a `const` holding one) is hard-coded.
            if (reads_optimize and try isAny(c, decls, "Build.Module.CreateOptions.optimize")) switch (try c.comptimeValue(c.file, field)) {
                .value => try c.at(rule, tree.firstToken(field), "a module built with a hard-coded optimize mode where the script reads -Doptimize (standardOptimizeOption): this module ignores it"),
                .open => {},
                .not_reached => try c.undecidedAt(rule, tree.firstToken(field), .not_reached),
            };
            if (reads_target and try isAny(c, decls, "Build.Module.CreateOptions.target") and syntax.written(tree, Written.ungrouped(tree, field)) and try Governed.stdCall(c, Written.ungrouped(tree, field), "Build.resolveTargetQuery") == .yes) {
                try c.at(rule, tree.firstToken(field), "a module built for a hard-coded target where the script reads -Dtarget (standardTargetOptions): this module ignores it");
            }
        }
    }
}

/// Whether any of `decls` is std's declaration at `path`.
fn isAny(c: *Context, decls: []const @import("binding.zig").Decl, path: []const u8) Context.Error!bool {
    for (decls) |decl| if (try Governed.isStd(c, decl, path) == .yes) return true;
    return false;
}

const one_rule = @import("one_rule_test.zig");

test "build option: silent in a plain run, where a module call's receiver is typed by no compilation; the option passed, or no standard option, not" {
    const head = "const std = @import(\"std\");\npub fn build(b: *std.Build) void {\n    const optimize = b.standardOptimizeOption(.{});\n    const target = b.standardTargetOptions(.{});\n";
    // A plain run (no compiled roots): `b`'s type is the compilation's, so which `createModule`
    // a call reaches is not known, and hygiene says nothing.
    try one_rule.expectFindingsNamed(check, "build.zig", head ++ "    _ = b.createModule(.{ .target = target, .optimize = .ReleaseFast });\n    _ = b.createModule(.{ .target = b.resolveTargetQuery(.{}), .optimize = optimize });\n}\n", 0);
    try one_rule.expectFindingsNamed(check, "build.zig", head ++ "    _ = b.createModule(.{ .target = target, .optimize = optimize });\n}\n", 0);
    try one_rule.expectFindingsNamed(check, "build.zig", "const std = @import(\"std\");\npub fn build(b: *std.Build) void {\n    _ = b.createModule(.{ .optimize = .ReleaseFast });\n}\n", 0);
    try one_rule.expectFindingsNamed(check, "tool.zig", head ++ "    _ = b.createModule(.{ .target = target, .optimize = .ReleaseFast });\n}\n", 0);
}
