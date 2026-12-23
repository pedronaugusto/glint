//! The rules a package declares to read `.layouts` (PackageRules, vocabulary version 3): a layout
//! of data the package has an answer for, found by one of glint's readers and reported in the
//! package's own words (`.why`). glint knows the layouts, elements freed one by one
//! (OwnedElements) and maps keyed by handles (HandleMaps), and no package that answers them.
//! They bind each file whose module graph has the package, but the package's own.
const std = @import("std");
const Context = @import("RuleContext.zig");
const HandleMaps = @import("HandleMaps.zig");
const OwnedElements = @import("OwnedElements.zig");
const PackageRules = @import("PackageRules.zig");
const Project = @import("Project.zig");
const Rule = @import("Rule.zig");

/// One entry as the run reads it, with the package that declares it.
const Entry = struct {
    layout: PackageRules.Layout,
    package: PackageRules.Identity,
    /// The roots whose `lint_rules` hold it.
    from: std.ArrayList(Project.FileId),
    /// Which of the rule's revisions declares it (`PackageRules.rank`).
    revision: usize = 0,

    fn less(_: void, a: Entry, b: Entry) bool {
        return a.revision < b.revision;
    }
};

/// Every `.layouts` entry of the run's packages, each once, for the run.
const Entries = struct { built: bool = false, all: std.ArrayList(Entry) = .empty };

pub fn check(c: *Context, definition: Rule.Definition) Context.Error!void {
    const here = PackageRules.Identity.of(c.project, c.file);
    // A site is reported once: by the first entry of its layout, the nearest revision's first.
    var freed: ?[]const u8 = null;
    var issued: ?[]const u8 = null;
    var keyed: std.ArrayList(HandleMaps.Keyed) = .empty;
    for (try entries(c, definition)) |entry| {
        if (entry.package.eql(here)) continue;
        switch (entry.layout.form) {
            .freed_each => freed = freed orelse entry.layout.why,
            .issued_keys => issued = issued orelse entry.layout.why,
            .keyed_by => |keys| try keyed.append(c.allocator, .{ .keys = keys, .why = entry.layout.why }),
        }
    }
    if (freed) |why| try OwnedElements.check(c, definition.id, why);
    if (keyed.items.len != 0 or issued != null) try HandleMaps.check(c, definition.id, keyed.items, issued);
}

/// The entries naming `definition`'s rule, by its id, of the revisions `definition` names, the
/// first revision's first.
fn entries(c: *Context, definition: Rule.Definition) Context.Error![]const Entry {
    var named: std.ArrayList(Entry) = .empty;
    for (try gathered(c)) |entry| {
        if (!std.mem.eql(u8, entry.layout.rule, definition.name)) continue;
        var here = entry;
        here.revision = (try c.packageRank(entry.from.items, definition)) orelse continue;
        try named.append(c.allocator, here);
    }
    std.mem.sort(Entry, named.items, {}, Entry.less);
    return named.items;
}

fn gathered(c: *Context) Context.Error![]const Entry {
    const found = try c.memo(Entries);
    if (found.built) return found.all.items;
    const rule_memory = c.keep();
    defer c.allocator = rule_memory;
    found.built = true;
    for (c.project.sources) |*source| {
        if (source.input.kind == .zon) continue;
        if (c.member(c.rootOf(source.id), "lint_rules") == null) continue;
        const rules = try c.packageRules(source.id);
        for (rules.layouts) |layout| {
            const known = for (found.all.items) |*known| {
                if (known.layout.file == layout.file and known.layout.node == layout.node) break known;
            } else known: {
                try found.all.append(c.runAllocator(), .{ .layout = layout, .package = rules.package, .from = .empty });
                break :known &found.all.items[found.all.items.len - 1];
            };
            try known.from.append(c.runAllocator(), source.id);
        }
    }
    return found.all.items;
}
