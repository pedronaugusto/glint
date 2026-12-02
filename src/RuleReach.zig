//! Where a package's declared rules apply (`lint_rules`): the files whose own module graph
//! reaches the module root that declares them. A file is compiled with the modules its module
//! imports, so a rule a package declares binds the files whose compilation has that package; a
//! file no compilation of which reaches the package (a program that imports another, a tool
//! beside a library, production code where only the tests import the package) is outside it.
//!
//! A file's module is the files that reach it through imports of a file's path, its own
//! included: those a module's root holds (`@import("x.zig")`) and so compiles with it. Its graph
//! is every file those reach, through a file's path or a module's name. For a file of the
//! program's code, a test file importing it is no part of its module (a test's imports are the
//! test's), and a file of the build runner's alone, none of the program's.
const std = @import("std");
const Project = @import("Project.zig");

const RuleReach = @This();

gpa: std.mem.Allocator,
project: *const Project,
/// The file whose graph `reached` holds, if any.
file: ?Project.FileId = null,
reached: std.DynamicBitSetUnmanaged = .{},
pending: std.ArrayList(Project.FileId) = .empty,

pub fn init(gpa: std.mem.Allocator, project: *const Project) RuleReach {
    return .{ .gpa = gpa, .project = project };
}

pub fn deinit(self: *RuleReach) void {
    self.reached.deinit(self.gpa);
    self.pending.deinit(self.gpa);
}

/// Whether `file`'s module graph reaches `root`, the module root declaring a rule.
pub fn reaches(self: *RuleReach, file: Project.FileId, root: Project.FileId) error{OutOfMemory}!bool {
    if (self.file != file) try self.walk(file);
    return self.reached.isSet(@backingInt(root));
}

fn walk(self: *RuleReach, file: Project.FileId) error{OutOfMemory}!void {
    const project = self.project;
    self.file = null;
    try self.reached.resize(self.gpa, project.count(), false);
    self.reached.unsetAll();
    self.pending.clearRetainingCapacity();
    const input = project.at(file).input;
    const program_code = input.classification != .@"test";
    // The file's module: each file that reaches it through a file's path, and so compiles it.
    var module: std.DynamicBitSetUnmanaged = try .initEmpty(self.gpa, project.count());
    defer module.deinit(self.gpa);
    module.set(@backingInt(file));
    try self.pending.append(self.gpa, file);
    while (self.pending.pop()) |at| {
        for (project.imports) |edge| {
            if (edge.target != at or !path(edge.spelling) or module.isSet(@backingInt(edge.from))) continue;
            if (!follows(project, input, program_code, edge, edge.from)) continue;
            module.set(@backingInt(edge.from));
            try self.pending.append(self.gpa, edge.from);
        }
    }
    // Its graph: every file the module's files reach.
    var each = module.iterator(.{});
    while (each.next()) |index| {
        self.reached.set(index);
        try self.pending.append(self.gpa, @fromBackingInt(@intCast(index))); // safe: a file's index, counted in u32
    }
    while (self.pending.pop()) |at| {
        for (project.imports) |edge| {
            if (edge.from != at or self.reached.isSet(@backingInt(edge.target))) continue;
            if (!follows(project, input, program_code, edge, edge.target)) continue;
            self.reached.set(@backingInt(edge.target));
            try self.pending.append(self.gpa, edge.target);
        }
    }
    self.file = file;
}

/// Whether the walk from a file of `input` takes `edge` to `other`: an edge of a compilation
/// that compiles the file, and, from the program's code, never into a test file.
fn follows(project: *const Project, input: Project.Input, program_code: bool, edge: Project.Edge, other: Project.FileId) bool {
    if (edge.in.apart(input.compilations)) return false;
    if (program_code and project.at(other).input.classification == .@"test") return false;
    return true;
}

/// Whether an import names a file by its path, not a module by its name.
fn path(spelling: []const u8) bool {
    return std.mem.endsWith(u8, spelling, ".zig");
}
