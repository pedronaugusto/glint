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
const Rule = @import("Rule.zig");

const RuleReach = @This();

gpa: std.mem.Allocator,
project: *const Project,
/// The file whose graph `reached` holds, if any.
file: ?Project.FileId = null,
reached: std.bit_set.Dynamic = .{},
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

/// `definition` as it stands in `file`: declared by the revisions of its package that the file
/// reaches and that read `reads` for it, in their order; null where the file reaches none.
pub fn within(self: *RuleReach, a: std.mem.Allocator, file: Project.FileId, definition: Rule.Definition, declared: Rule.Definition.Declared, reads: Rule.Reads) error{OutOfMemory}!?Rule.Definition {
    const first = declared.reads == reads and try self.reaches(file, @fromBackingInt(declared.root));
    if (declared.also.len == 0) return if (first) definition else null;
    var reached: std.ArrayList(Rule.Definition.Declared.Revision) = .empty;
    if (first) try reached.append(a, .{ .root = declared.root, .reads = reads });
    for (declared.also) |revision| {
        if (revision.reads == reads and try self.reaches(file, @fromBackingInt(revision.root))) try reached.append(a, revision);
    }
    if (reached.items.len == 0) return null;
    var here = declared;
    here.root = reached.items[0].root;
    here.reads = reads;
    here.also = reached.items[1..];
    var out = definition;
    out.declared = here;
    return out;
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
    var module: std.bit_set.Dynamic = try .initEmpty(self.gpa, project.count());
    defer module.deinit(self.gpa);
    module.set(@backingInt(file));
    try self.pending.append(self.gpa, file);
    while (self.pending.pop()) |at| {
        for (project.importersOf(at)) |edge| {
            if (!path(edge.spelling) or module.isSet(@backingInt(edge.from))) continue;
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
        for (project.importsOf(at)) |edge| {
            if (self.reached.isSet(@backingInt(edge.target))) continue;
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
