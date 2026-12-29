//! What a compilation of the program established, read from the DWARF Zig wrote for it
//! (`zig-0.17/Dwarf.zig`), indexed by what glint asks: a declaration by its file and line, the
//! instances compiled of it, each instance's locals and parameters with their types, a
//! container's declarations and members, and an inlined call by its line and column. Glint
//! infers no type: a type is the compiler's or unknown, and a declaration no compiled root
//! holds is not reached. Files are named relative to the package's root, as glint names its
//! inputs; a file outside it keeps its absolute path.
const builtin = @import("builtin");
const std = @import("std");
const aegis = @import("aegis");
pub const Dwarf = @import("compiled/zig-0.17/Dwarf.zig");
const roots = @import("compiled/roots.zig");
const Compiled = @This();

/// The step a build compiles its roots by, and the directory under its prefix it installs them in
/// (`addCompiledRoots` in glint's build.zig).
pub const step_name = roots.step_name;
pub const directory = roots.directory;

pub const none = Dwarf.none;

gpa: std.mem.Allocator,
dwarf: Dwarf,
/// The system it was compiled for, where the caller says which: a run judges each system's roots
/// apart (`Runner.Options.compiled`). The object itself is an ELF whatever the system.
system: ?std.Target.Os.Tag = null,
/// The package's directory, absolute, resolved: the paths under it are named relative to it.
root: []const u8,
/// Each file's path, relative to the package's root where it is under it, by id.
paths: std.array_hash_map.String(void),
/// Each entry's file, by id into `paths`; `none` where it names none.
files: []const u32,
/// Each declaration of a function, by its file and line: its origins (the abstract entry each
/// instance names), and whether any instance has code.
functions: std.AutoHashMapUnmanaged(Place, Function),
/// Each function origin's locals and parameters, by name: each instance's entry of it.
locals: std.AutoHashMapUnmanaged(u32, Names),
/// Each scope's own code's source positions (`Dwarf.blocks`), its child scopes' not among
/// them: block `b`'s are `own[own_start[b]..own_start[b + 1]]`.
own_start: []const u32,
own: []const Position,
/// Each scope's child scopes: block `b`'s are `children[child_start[b]..child_start[b + 1]]`.
child_start: []const u32,
children: []const u32,
/// Each container's declarations by name (`ZIG_parent`): its functions, its constants and
/// variables, its nested containers. An instance's method, which names only its origin, is
/// named by the origin's name.
decls: std.AutoHashMapUnmanaged(u32, Names),
/// The declarations of a container that import a type, by the type: what names a container the
/// source writes in a choice (`const Saved = if (windows) struct { ... } else struct { ... };`),
/// whose own entry has a file and no line (`Saved__struct_1`).
importers: std.AutoHashMapUnmanaged(u32, std.ArrayList(u32)) = .empty,
/// Each structure's and union's members by name, with their types.
members: std.AutoHashMapUnmanaged(u32, Names),
/// Each file's own structure, by file id.
file_structs: std.AutoHashMapUnmanaged(u32, u32),
/// Each module's root structure, by the module's name.
module_roots: std.array_hash_map.String(u32),
/// Each container declared on a line (`const X = struct {`), by its file and line.
containers: std.AutoHashMapUnmanaged(Place, u32),
/// Each inlined call's callee origin, by its file, line and column.
inlined: std.AutoHashMapUnmanaged(Site, u32),
/// Each declaration of a constant or variable Zig states apart from its instances (`declaration`:
/// one a type function's container declares), by its file and line.
declared: std.AutoHashMapUnmanaged(Place, std.ArrayList(u32)),
/// Each instance's own constant or variable a declaration of `declared` is the origin of: what
/// each instance of the container holds for it, by the declaration.
realized: std.AutoHashMapUnmanaged(u32, std.ArrayList(u32)),
/// A project's sources against the compilation's files, both ways (`bound`): made on the
/// project's first question and read by every one after, so a question costs no path.
sources: *SourceTable,
/// The project whose sources' lines the entries state (`Lines.follow`); null before one. What
/// an incremental build states of any other is not asked (`current`).
followed: ?u64 = null,
/// Private: every table `build` makes is there. Not so between `reindex`'s letting them go and
/// the end of a `build` that had the memory.
whole: bool = false,
/// The lines an incremental build was written with, by entry, its calls' beside them: what each
/// project's are found from. Empty before `Lines.follow` first reads them.
written: struct { lines: []const u32 = &.{}, calls: []const u32 = &.{} } = .{},
/// Each place of which an incremental build says nothing sure: its one declaration has two
/// entries, one of a declaration an update took out and nothing says which, or an entry whose
/// place the sources do not settle has its name. What is held there, and whether, is unknown.
unsure: std.AutoHashMapUnmanaged(Place, void) = .empty,

pub const Place = struct { file: u32, line: u32 };
/// A source position some code is at, as the line programs give it: 1-based.
pub const Position = struct { file: u32, line: u32, column: u32 };
pub const Site = struct { file: u32, line: u32, column: u32 };
pub const Function = struct { origins: std.ArrayList(u32) = .empty, code: bool = false };
/// Names to entries: a declaration, a member's type, a local's types.
pub const Names = std.array_hash_map.String(std.ArrayList(u32));
/// The files of one project, by its identity, against the compilation's.
pub const SourceTable = struct {
    /// The project it was made for; null before the first.
    project: ?u64 = null,
    /// Per project source, by index: the compilation's file it is, or `none`.
    files: []u32 = &.{},
    /// Per compiled file: the first project source it is, or `none`.
    sources: []u32 = &.{},
    /// The names `fileId` resolved, counted over the compilation's life: the tables take one per
    /// source per project, and a question none.
    resolutions: usize = 0,
};

/// The most a compiled root may hold, read whole: a package's test binary with its DWARF, in
/// Debug, is tens to hundreds of MiB.
pub const limit: u64 = 4 << 30;

/// The compiled root at `path`, a binary Zig's self-hosted x86_64 backend built (-fno-llvm
/// -fno-lld): read whole, at most `limit`, its bytes input until the DWARF reader has parsed
/// them (the reader keeps the sections it reads, and the bytes go), then indexed with its files
/// named under `root`, the package's directory. The one way a caller loads one: glint's
/// `--compiled` and a host that runs glint as a library (preflight's lint). An error but
/// `OutOfMemory` and `Canceled` says the file is not one: not read whole, past `limit`, or no
/// x86_64 ELF holding Zig's DWARF.
pub fn load(gpa: std.mem.Allocator, io: std.Io, path: []const u8, root: []const u8) !Compiled {
    const dwarf = read: {
        const bytes = try aegis.own.readFile(io, std.Io.Dir.cwd(), path, gpa, .fromRaw(limit));
        defer gpa.free(bytes);
        break :read try aegis.input.Untrusted([]const u8).init(bytes).parse(gpa, Dwarf.parse);
    };
    return init(gpa, dwarf, root);
}

/// Indexes `dwarf`, which it then owns. `root` is the package's directory, absolute: a file
/// under it is named relative to it.
pub fn init(gpa: std.mem.Allocator, dwarf: Dwarf, root: []const u8) error{OutOfMemory}!Compiled {
    const resolved_root = canonical(gpa, root) catch |err| {
        var owned = dwarf;
        owned.deinit(gpa);
        return err;
    };
    const sources = gpa.create(SourceTable) catch |err| {
        gpa.free(resolved_root);
        var owned = dwarf;
        owned.deinit(gpa);
        return err;
    };
    sources.* = .{};
    var c: Compiled = .{
        .gpa = gpa,
        .dwarf = dwarf,
        .root = resolved_root,
        .paths = .empty,
        .files = &.{},
        .functions = .empty,
        .locals = .empty,
        .own_start = &.{},
        .own = &.{},
        .child_start = &.{},
        .children = &.{},
        .decls = .empty,
        .members = .empty,
        .file_structs = .empty,
        .module_roots = .empty,
        .containers = .empty,
        .inlined = .empty,
        .declared = .empty,
        .realized = .empty,
        .sources = sources,
    };
    errdefer c.deinit();
    try c.build();
    return c;
}

pub fn deinit(c: *Compiled) void {
    const gpa = c.gpa;
    c.unindex();
    c.unsure.deinit(gpa);
    gpa.free(c.written.lines);
    gpa.free(c.written.calls);
    c.dwarf.deinit(gpa);
    gpa.free(c.root);
    gpa.free(c.sources.files);
    gpa.free(c.sources.sources);
    gpa.destroy(c.sources);
}

/// Indexes the entries again, by the lines they now state (`Lines.follow`).
pub fn reindex(c: *Compiled) error{OutOfMemory}!void {
    c.whole = false;
    c.unindex();
    inline for (.{ &c.paths, &c.functions, &c.locals, &c.decls, &c.importers, &c.members, &c.file_structs, &c.module_roots, &c.containers, &c.inlined, &c.declared, &c.realized }) |table| table.* = .empty;
    c.files = &.{};
    c.own_start = &.{};
    c.own = &.{};
    c.child_start = &.{};
    c.children = &.{};
    // Its files are ids into the paths just let go.
    c.sources.project = null;
    try c.build();
}

/// Whether the entries state the lines of the project `identity`: always, but where an
/// incremental build wrote them and they follow another project's sources, or none's.
pub fn current(c: *const Compiled, identity: u64) bool {
    return !c.dwarf.incremental or c.followed == identity;
}

/// Lets the index go: every table `build` makes of the entries.
fn unindex(c: *Compiled) void {
    const gpa = c.gpa;
    for (c.paths.keys()) |p| gpa.free(p);
    c.paths.deinit(gpa);
    gpa.free(c.files);
    var functions = c.functions.valueIterator();
    while (functions.next()) |f| f.origins.deinit(gpa);
    c.functions.deinit(gpa);
    inline for (.{ &c.locals, &c.decls, &c.members }) |table| {
        var it = table.valueIterator();
        while (it.next()) |names| freeNames(gpa, names);
        table.deinit(gpa);
    }
    inline for (.{ c.own_start, c.child_start, c.children }) |held| gpa.free(held);
    gpa.free(c.own);
    c.file_structs.deinit(gpa);
    c.module_roots.deinit(gpa);
    c.containers.deinit(gpa);
    c.inlined.deinit(gpa);
    inline for (.{ &c.declared, &c.realized, &c.importers }) |table| {
        var it = table.valueIterator();
        while (it.next()) |list| list.deinit(gpa);
        table.deinit(gpa);
    }
}

fn freeNames(gpa: std.mem.Allocator, names: *Names) void {
    for (names.values()) |*list| list.deinit(gpa);
    names.deinit(gpa);
}

/// The id of `path`, as glint names the file, or null where no entry names it.
/// The id of the file at `path`: relative to the package's root as the compilation's are named,
/// or absolute, resolved and named relative to the root where it is under it.
pub fn fileId(c: *const Compiled, path: []const u8) error{OutOfMemory}!?u32 {
    c.sources.resolutions += 1;
    if (c.paths.getIndex(path)) |index| return @intCast(index); // safe: paths are counted in u32, as `files` holds them
    const resolved = try canonical(c.gpa, path);
    defer c.gpa.free(resolved);
    if (!std.Io.Dir.path.isAbsolute(path)) return if (c.paths.getIndex(resolved)) |index| @intCast(index) else null; // safe: as above
    const index = c.paths.getIndex(relative(c.root, resolved)) orelse return null;
    return @intCast(index); // safe: as above
}

/// The tables of the project `identity`, whose sources (each with `.input.name`) are `sources` in
/// order: each name resolved by `fileId` on the project's first question, read after. A project
/// other than the last one asked remakes them.
pub fn bound(c: *const Compiled, identity: u64, sources: anytype) error{OutOfMemory}!*const SourceTable {
    const table = c.sources;
    if (table.project == identity) return table;
    const files = try c.gpa.alloc(u32, sources.len);
    errdefer c.gpa.free(files);
    const back = try c.gpa.alloc(u32, c.paths.count());
    errdefer c.gpa.free(back);
    @memset(back, none);
    for (sources, files, 0..) |*source, *file, i| {
        file.* = (try c.fileId(source.input.name)) orelse none;
        if (file.* != none and back[file.*] == none) back[file.*] = @intCast(i); // safe: sources are counted in u32, as their ids are
    }
    c.gpa.free(table.files);
    c.gpa.free(table.sources);
    table.* = .{ .project = identity, .files = files, .sources = back, .resolutions = table.resolutions };
    return table;
}

/// The entry `offset` refers to, by index; null for none or one not kept.
pub fn entry(c: *const Compiled, offset: u32) ?u32 {
    return c.dwarf.at(offset);
}

/// The entry an instance is of: its abstract origin or specification, followed to the end.
pub fn origin(c: *const Compiled, start: u32) u32 {
    var index = start;
    for (0..16) |_| {
        const next = c.dwarf.at(c.instanceOf(index)) orelse return index;
        if (next == index) return index;
        index = next;
    }
    return index;
}

/// The offset of the entry `index` says it is an instance of, `none` for one of its own: its
/// abstract origin, or where an incremental build wrote it, its specification.
fn instanceOf(c: *const Compiled, index: u32) u32 {
    const e = c.dwarf.entries.slice();
    return if (e.items(.abstract_origin)[index] != none) e.items(.abstract_origin)[index] else e.items(.specification)[index];
}

/// Whether a function declared at `file`:`line` was compiled to code by any root.
pub fn compiled(c: *const Compiled, place: Place) bool {
    const f = c.functions.getPtr(place) orelse return false;
    return f.code;
}

/// Whether anything declared at `file`:`line` is held: a function analysed or compiled, or a
/// container.
pub fn holds(c: *const Compiled, place: Place) bool {
    return c.functions.contains(place) or c.containers.contains(place);
}

/// The types the instances of the function declared at `place` give its local or parameter
/// `name`, as entries; empty where none holds it.
pub fn localTypes(c: *const Compiled, gpa: std.mem.Allocator, place: Place, name: []const u8) error{OutOfMemory}![]const u32 {
    const entries = try c.localEntries(gpa, place, name);
    defer gpa.free(entries);
    var found: std.ArrayList(u32) = .empty;
    for (entries) |local| {
        const t = c.localType(local) orelse continue;
        if (std.mem.findScalar(u32, found.items, t) == null) try found.append(gpa, t);
    }
    return found.toOwnedSlice(gpa);
}

/// The entries the instances of the function declared at `place` hold of a local or parameter
/// named `name`: every one of that name, whichever of the function's scopes declares it.
pub fn localEntries(c: *const Compiled, gpa: std.mem.Allocator, place: Place, name: []const u8) error{OutOfMemory}![]const u32 {
    const f = c.functions.getPtr(place) orelse return &.{};
    var found: std.ArrayList(u32) = .empty;
    for (f.origins.items) |o| {
        const names = c.locals.getPtr(o) orelse continue;
        const entries = names.getPtr(name) orelse continue;
        for (entries.items) |local| if (std.mem.findScalar(u32, found.items, local) == null) try found.append(gpa, local);
    }
    return found.toOwnedSlice(gpa);
}

/// The type a local's or parameter's entry has: its own, or its origin's.
pub fn localType(c: *const Compiled, local: u32) ?u32 {
    const e = c.dwarf.entries.slice();
    var ty = e.items(.type)[local];
    if (ty == none) if (c.dwarf.at(e.items(.abstract_origin)[local])) |o| {
        ty = e.items(.type)[o];
    };
    return c.dwarf.at(ty);
}

/// Appends the source positions in `file` of the code of the scope that declares the local
/// `local`: with `own`, the scope's own code alone, its child scopes' (a nested block, an
/// inlined call) left out; else every scope's within it too.
pub fn positionsOf(c: *const Compiled, gpa: std.mem.Allocator, local: u32, file: u32, own: bool, out: *std.ArrayList(Position)) error{OutOfMemory}!void {
    const block = c.dwarf.entries.items(.block)[local];
    if (block == none or block + 1 >= c.own_start.len) return;
    var pending: std.ArrayList(u32) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, block);
    while (pending.pop()) |b| {
        for (c.own[c.own_start[b]..c.own_start[b + 1]]) |p| if (p.file == file) try out.append(gpa, p);
        if (own) continue;
        try pending.appendSlice(gpa, c.children[c.child_start[b]..c.child_start[b + 1]]);
    }
}

/// Whether code of any scope is at `position`: a statement's or a call's, each of which Zig states
/// where the code it makes for it starts (a call's at its `(`), an inlined one's among them.
pub fn codeAt(c: *const Compiled, position: Position) bool {
    if (c.inlined.contains(.{ .file = position.file, .line = position.line, .column = position.column })) return true;
    for (c.own) |p| if (std.meta.eql(p, position)) return true;
    return false;
}

/// `ty` with its typedefs and qualifiers read through, and with `deref` its single pointers:
/// what a member access reads the members of.
pub fn strip(c: *const Compiled, ty: u32, deref: bool) u32 {
    const e = c.dwarf.entries.slice();
    var index = ty;
    for (0..32) |_| {
        switch (e.items(.kind)[index]) {
            .typedef, .@"const", .@"volatile" => {},
            .pointer => if (!deref) return index,
            else => return index,
        }
        index = c.dwarf.at(e.items(.type)[index]) orelse return index;
    }
    return index;
}

/// The type of `container`'s member `name`, or null where it has none.
pub fn member(c: *const Compiled, container: u32, name: []const u8) ?u32 {
    const names = c.members.getPtr(container) orelse return null;
    const list = names.getPtr(name) orelse return null;
    return if (list.items.len > 0) list.items[0] else null;
}

/// The type `container`'s function `name` returns, by the entry Zig gives the function in that
/// container (an instance's method in its instance) or its origin's; null where it has no such
/// function or the compilation names no type for its result.
pub fn result(c: *const Compiled, container: u32, name: []const u8) ?u32 {
    const function = c.declaration(container, name) orelse return null;
    const e = c.dwarf.entries.slice();
    if (e.items(.kind)[function] != .subprogram) return null;
    if (c.dwarf.at(e.items(.type)[function])) |t| return t;
    return c.dwarf.at(e.items(.type)[c.origin(function)]);
}

/// The type of the parameter at `position`, in its declared order, of the function `name` the
/// container `container` declares: that instance's own, its abstract origin's where it gives none.
pub fn parameterType(c: *const Compiled, container: u32, name: []const u8, position: usize) ?u32 {
    const function = c.declaration(container, name) orelse return null;
    if (c.dwarf.entries.items(.kind)[function] != .subprogram) return null;
    const parameter = c.parameterAt(function, position) orelse c.parameterAt(c.origin(function), position) orelse return null;
    return c.localType(parameter);
}

/// The parameter at `position` of the function instance `function`, in its declared order.
pub fn parameterAt(c: *const Compiled, function: u32, position: usize) ?u32 {
    const e = c.dwarf.entries.slice();
    var seen: usize = 0;
    var j = function + 1;
    // An entry's children follow it, before the next entry its parent or above holds.
    while (j < e.len and e.items(.parent)[j] != none and e.items(.parent)[j] >= function) : (j += 1) {
        if (e.items(.parent)[j] != function or e.items(.kind)[j] != .parameter) continue;
        if (seen == position) return j;
        seen += 1;
    }
    return null;
}

/// The value the enumeration `ty` gives its enumerator `name`; null where it has none.
pub fn enumeratorValue(c: *const Compiled, ty: u32, name: []const u8) ?u64 {
    const e = c.dwarf.entries.slice();
    const enumeration = c.strip(ty, false);
    if (e.items(.kind)[enumeration] != .enumeration) return null;
    var j = enumeration + 1;
    while (j < e.len and e.items(.parent)[j] != none and e.items(.parent)[j] >= enumeration) : (j += 1) {
        if (e.items(.parent)[j] == enumeration and e.items(.kind)[j] == .enumerator and std.mem.eql(u8, e.items(.name)[j], name)) return e.items(.const_value)[j];
    }
    return null;
}

/// `container`'s declaration `name`, or null where it declares none the compilation emitted.
pub fn declaration(c: *const Compiled, container: u32, name: []const u8) ?u32 {
    const names = c.decls.getPtr(container) orelse return null;
    const list = names.getPtr(name) orelse return null;
    return if (list.items.len > 0) list.items[0] else null;
}

/// The file and line an entry is declared at: its own, or its origin's, its file read through
/// its containers. Null where neither is known.
pub fn placeOf(c: *const Compiled, index: u32) ?Place {
    const o = c.origin(index);
    const line = c.dwarf.entries.items(.line)[o];
    if (line == 0) return null;
    const file = c.fileOf(o);
    if (file == none) return null;
    return .{ .file = file, .line = line };
}

/// The file of an entry: its own, else its container's (`ZIG_parent`), followed out.
pub fn fileOf(c: *const Compiled, start: u32) u32 {
    const e = c.dwarf.entries.slice();
    var index = start;
    for (0..32) |_| {
        if (c.files[index] != none) return c.files[index];
        index = c.dwarf.at(e.items(.zig_parent)[index]) orelse return none;
    }
    return none;
}

/// Whether a container is a type function's instance (`Checked(u32)`, `Keyed(.x)`): Zig names
/// one with the arguments it was made with, and declares it at the line of the structure the
/// function returns, which every instance of it shares.
pub fn instance(c: *const Compiled, container: u32) bool {
    return std.mem.findScalar(u8, c.dwarf.entries.items(.name)[container], '(') != null;
}

/// Whether `name` is the one Zig gives the structure the file at `path` is: the file's path in
/// its module, without its extension, its separators dots (`debug.Dwarf` for `debug/Dwarf.zig`);
/// an incremental build gives the last step alone (`Dwarf`).
fn namesFile(name: []const u8, path: []const u8) bool {
    const bare = path[0 .. path.len - std.Io.Dir.path.extension(path).len];
    if (name.len == 0 or name.len > bare.len) return false;
    const end = bare[bare.len - name.len ..];
    for (name, end) |n, p| if (n != p and !(n == '.' and std.Io.Dir.path.isSep(p))) return false;
    return end.len == bare.len or std.Io.Dir.path.isSep(bare[bare.len - name.len - 1]);
}

test "a file's structure is named by its path, whole or its last step; a container in the file never is" {
    const Case = struct { []const u8, []const u8, bool };
    for ([_]Case{
        .{ "debug.Dwarf", "/zig/lib/std/debug/Dwarf.zig", true },
        .{ "Dwarf", "/zig/lib/std/debug/Dwarf.zig", true },
        .{ "root", "root.zig", true },
        .{ "a.b", "src/a.b.zig", true },
        .{ "b", "src/a.b.zig", false },
        .{ "warf", "debug/Dwarf.zig", false },
        .{ "std.debug.Dwarf", "debug/Dwarf.zig", false },
        .{ "Scan.test.a block.Run", "src/Scan.zig", false },
        .{ "mem.Iterator(u8)", "/zig/lib/std/mem.zig", false },
        .{ "File.Permissions__enum_0", "Io/File.zig", false },
        .{ "", "src/Scan.zig", false },
    }) |case| try std.testing.expectEqual(case[2], namesFile(case[0], case[1]));
}

fn build(c: *Compiled) error{OutOfMemory}!void {
    const gpa = c.gpa;
    const e = c.dwarf.entries.slice();
    const count = e.len;
    // Files.
    const files = try gpa.alloc(u32, count);
    c.files = files;
    var per_unit: std.AutoHashMapUnmanaged(u64, u32) = .empty;
    defer per_unit.deinit(gpa);
    for (files, e.items(.unit), e.items(.file)) |*f, unit, file| {
        f.* = if (file == none) none else try c.pathIn(&per_unit, unit, file, true);
    }
    const kinds = e.items(.kind);
    const names = e.items(.name);
    const parents = e.items(.parent);
    for (0..count) |i_usize| {
        const i: u32 = @intCast(i_usize); // safe: entries are counted in u32
        switch (kinds[i]) {
            .structure, .@"union", .enumeration => {
                // A file's structure names its file and no line, and is named by the file's path.
                // So name their file and no line a type function's instance (`Keyed(.x)`), a
                // container written in place (`Io.File.Permissions__enum_0`) and one a function or
                // test declares (airlock's `Scan.test.<name>.Run`), each by another name. A file is
                // a structure, never an enum or a union; an incremental build writes one as a
                // declaration until something asks for its fields. A module's root is the one the
                // module's entry encloses under the module's name.
                if (kinds[i] == .structure and e.items(.line)[i] == 0 and e.items(.zig_parent)[i] == none and files[i] != none and namesFile(names[i], c.paths.keys()[files[i]])) {
                    const known = try c.file_structs.getOrPut(gpa, files[i]);
                    if (!known.found_existing or (e.items(.declaration)[known.value_ptr.*] and !e.items(.declaration)[i])) known.value_ptr.* = i;
                    const p = parents[i];
                    if (p != none and kinds[p] == .module and std.mem.eql(u8, names[p], names[i])) _ = try c.module_roots.getOrPutValue(gpa, names[i], i);
                }
                if (e.items(.line)[i] != 0) if (c.placeOf(i)) |place| {
                    _ = try c.containers.getOrPutValue(gpa, place, i);
                };
            },
            .member => if (names[i].len != 0) if (fieldOwner(kinds, parents, i)) |owner| {
                if (c.dwarf.at(e.items(.type)[i])) |t| try add(gpa, &c.members, owner, names[i], t);
            },
            .subprogram => {
                const o = c.origin(i);
                if (c.placeOf(o)) |place| {
                    const got = try c.functions.getOrPut(gpa, place);
                    if (!got.found_existing) got.value_ptr.* = .{};
                    if (std.mem.findScalar(u32, got.value_ptr.origins.items, o) == null) try got.value_ptr.origins.append(gpa, o);
                    if (e.items(.code)[i]) got.value_ptr.code = true;
                }
            },
            .inlined => {
                const o = c.origin(i);
                if (c.placeOf(o)) |place| {
                    const got = try c.functions.getOrPut(gpa, place);
                    if (!got.found_existing) got.value_ptr.* = .{};
                    got.value_ptr.code = true;
                }
                // The call is in the file of the function it is inlined into.
                if (e.items(.call_line)[i] != 0) if (enclosingFunction(c, parents[i])) |caller| {
                    const file = c.fileOf(c.origin(caller));
                    if (file != none) _ = try c.inlined.getOrPutValue(gpa, .{ .file = file, .line = e.items(.call_line)[i], .column = e.items(.call_column)[i] }, o);
                };
            },
            .parameter, .variable => if (e.items(.zig_parent)[i] == none) {
                // A local or parameter: its name and type may be its origin's.
                var name = names[i];
                var ty = e.items(.type)[i];
                if (c.dwarf.at(e.items(.abstract_origin)[i])) |o| {
                    if (name.len == 0) name = names[o];
                    if (ty == none) ty = e.items(.type)[o];
                }
                if (c.dwarf.at(ty) == null) continue;
                if (name.len == 0) continue;
                const owner = enclosingFunction(c, parents[i]) orelse continue;
                try add(gpa, &c.locals, c.origin(owner), name, i);
            },
            else => {},
        }
        if (kinds[i] == .variable or kinds[i] == .constant) {
            if (e.items(.declaration)[i] and e.items(.line)[i] != 0) if (c.placeOf(i)) |place| {
                const got = try c.declared.getOrPut(gpa, place);
                if (!got.found_existing) got.value_ptr.* = .empty;
                try got.value_ptr.append(gpa, i);
            };
            if (e.items(.zig_parent)[i] != none) if (c.dwarf.at(c.instanceOf(i))) |o| {
                const got = try c.realized.getOrPut(gpa, o);
                if (!got.found_existing) got.value_ptr.* = .empty;
                try got.value_ptr.append(gpa, i);
            };
        }
        // A declaration of a container: named, or a method named by its origin.
        const zp = c.dwarf.at(e.items(.zig_parent)[i]) orelse continue;
        var name = names[i];
        if (name.len == 0) name = names[c.origin(i)];
        if (name.len == 0) continue;
        try add(gpa, &c.decls, zp, name, i);
        if (kinds[i] == .imported) if (c.dwarf.at(e.items(.type)[i])) |t| {
            const got = try c.importers.getOrPut(gpa, t);
            if (!got.found_existing) got.value_ptr.* = .empty;
            try got.value_ptr.append(gpa, i);
        };
    }
    try c.indexScopes(&per_unit);
    c.whole = true;
}

/// The id of the file `unit`'s entries name by `file`, or `none` where its table has none,
/// each read once through `per_unit`. With `adding`, a file no entry has named yet is added; else
/// it is `none` (a line program's file no entry names, which no local is declared in).
fn pathIn(c: *Compiled, per_unit: *std.AutoHashMapUnmanaged(u64, u32), unit: u32, file: u32, adding: bool) error{OutOfMemory}!u32 {
    const key = (@as(u64, unit) << 32) | file;
    const got = try per_unit.getOrPut(c.gpa, key);
    if (!got.found_existing) {
        got.value_ptr.* = none;
        if (c.dwarf.path(unit, file)) |p| {
            // A module's path may climb (`.zig-cache/bay/../../src`): named as resolved.
            const resolved = try canonical(c.gpa, p);
            defer c.gpa.free(resolved);
            const named = relative(c.root, resolved);
            got.value_ptr.* = if (adding) try c.intern(named) else if (c.paths.getIndex(named)) |index| @intCast(index) else none; // safe: paths are counted in u32
        }
    }
    return got.value_ptr.*;
}

/// Each scope's child scopes, and each scope's own code's source positions: every row of its
/// unit's line program whose address its range holds and no child's does. A unit whose line
/// program does not read gives its scopes no positions.
fn indexScopes(c: *Compiled, per_unit: *std.AutoHashMapUnmanaged(u64, u32)) error{OutOfMemory}!void {
    const gpa = c.gpa;
    const blocks = c.dwarf.blocks.slice();
    const count = blocks.len;
    const parents = blocks.items(.parent);
    const lows = blocks.items(.low);
    const highs = blocks.items(.high);
    const units = blocks.items(.unit);
    // Children, by parent.
    const child_start = try gpa.alloc(u32, count + 1);
    c.child_start = child_start;
    @memset(child_start, 0);
    for (parents) |p| if (p != none) {
        child_start[p + 1] += 1;
    };
    for (1..count + 1) |b| child_start[b] += child_start[b - 1];
    const children = try gpa.alloc(u32, child_start[count]);
    c.children = children;
    const fill = try gpa.dupe(u32, child_start[0..count]);
    defer gpa.free(fill);
    for (parents, 0..) |p, b| if (p != none) {
        children[fill[p]] = @intCast(b); // safe: blocks are counted in u32
        fill[p] += 1;
    };
    // The scopes with code, by unit, then start, the enclosing first.
    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(gpa);
    for (lows, highs, 0..) |low, high, b| if (low < high) try order.append(gpa, @intCast(b)); // safe: blocks are counted in u32
    const Context = struct {
        lows: []const u64,
        highs: []const u64,
        units: []const u32,
        fn before(ctx: @This(), a: u32, b: u32) bool {
            if (ctx.units[a] != ctx.units[b]) return ctx.units[a] < ctx.units[b];
            if (ctx.lows[a] != ctx.lows[b]) return ctx.lows[a] < ctx.lows[b];
            if (ctx.highs[a] != ctx.highs[b]) return ctx.highs[a] > ctx.highs[b];
            return a < b;
        }
    };
    std.mem.sort(u32, order.items, Context{ .lows = lows, .highs = highs, .units = units }, Context.before);
    // Each row's innermost scope: the scopes open at its address, nested, as a stack.
    var owned: std.ArrayList(struct { block: u32, position: Position }) = .empty;
    defer owned.deinit(gpa);
    var stack: std.ArrayList(u32) = .empty;
    defer stack.deinit(gpa);
    var next: usize = 0;
    for (0..c.dwarf.units.len) |unit_usize| {
        const unit: u32 = @intCast(unit_usize); // safe: units are counted in u32
        stack.clearRetainingCapacity();
        const rows = c.dwarf.rows(gpa, unit) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try gpa.alloc(Dwarf.Row, 0),
        };
        defer gpa.free(rows);
        for (rows) |row| {
            while (next < order.items.len and units[order.items[next]] == unit and lows[order.items[next]] <= row.address) : (next += 1) {
                const b = order.items[next];
                while (stack.items.len > 0 and highs[stack.items[stack.items.len - 1]] <= lows[b]) _ = stack.pop();
                try stack.append(gpa, b);
            }
            while (stack.items.len > 0 and highs[stack.items[stack.items.len - 1]] <= row.address) _ = stack.pop();
            if (stack.items.len == 0 or row.line == 0 or row.file == Dwarf.none) continue;
            const file = try c.pathIn(per_unit, row.unit, row.file, false);
            if (file == none) continue;
            try owned.append(gpa, .{ .block = stack.items[stack.items.len - 1], .position = .{ .file = file, .line = row.line, .column = row.column } });
        }
        while (next < order.items.len and units[order.items[next]] <= unit) next += 1;
    }
    const own_start = try gpa.alloc(u32, count + 1);
    c.own_start = own_start;
    @memset(own_start, 0);
    for (owned.items) |o| own_start[o.block + 1] += 1;
    for (1..count + 1) |b| own_start[b] += own_start[b - 1];
    const own = try gpa.alloc(Position, owned.items.len);
    c.own = own;
    const at = try gpa.dupe(u32, own_start[0..count]);
    defer gpa.free(at);
    for (owned.items) |o| {
        own[at[o.block]] = o.position;
        at[o.block] += 1;
    }
}

/// The structure or union whose field the member `index` is: its parent, or for a tagged
/// union's field, the union its variant (`variant_part`, `variant`) is in. Null for the
/// discriminant a variant part names (the tag, which no field of the program's is) and for a
/// member of anything else.
fn fieldOwner(kinds: []const Dwarf.Kind, parents: []const u32, index: u32) ?u32 {
    var at = parents[index];
    if (at == none) return null;
    if (kinds[at] == .variant_part) return null;
    if (kinds[at] == .variant) {
        const part = parents[at];
        if (part == none or kinds[part] != .variant_part) return null;
        at = parents[part];
        if (at == none) return null;
    }
    return switch (kinds[at]) {
        .structure, .@"union" => at,
        else => null,
    };
}

/// The nearest function or inlined call enclosing `start`, by index, `start` among them.
fn enclosingFunction(c: *const Compiled, start: u32) ?u32 {
    const e = c.dwarf.entries.slice();
    var index_at = start;
    for (0..4096) |_| {
        if (index_at == none) return null;
        switch (e.items(.kind)[index_at]) {
            .subprogram => return index_at,
            .inlined => return c.dwarf.at(e.items(.abstract_origin)[index_at]) orelse index_at,
            else => index_at = e.items(.parent)[index_at],
        }
    }
    return null;
}

fn add(gpa: std.mem.Allocator, table: *std.AutoHashMapUnmanaged(u32, Names), key: u32, name: []const u8, value: u32) error{OutOfMemory}!void {
    const got = try table.getOrPut(gpa, key);
    if (!got.found_existing) got.value_ptr.* = .empty;
    const list = try got.value_ptr.getOrPut(gpa, name);
    if (!list.found_existing) list.value_ptr.* = .empty;
    if (std.mem.findScalar(u32, list.value_ptr.items, value) == null) try list.value_ptr.append(gpa, value);
}

fn intern(c: *Compiled, path: []const u8) error{OutOfMemory}!u32 {
    if (c.paths.getIndex(path)) |i| return @intCast(i); // safe: paths are counted in u32
    const owned = try c.gpa.dupe(u8, path);
    errdefer c.gpa.free(owned);
    try c.paths.put(c.gpa, owned, {});
    return aegis.int.narrow(u32, c.paths.count() - 1) orelse error.OutOfMemory;
}

/// `path` resolved as the host resolves it, named with `/` on every host: on Windows the
/// compilation's files, the root and glint's inputs come as `D:\a\src\x.zig`, and a file is one
/// name whichever spelling reached it.
fn canonical(gpa: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]u8 {
    const resolved = try std.Io.Dir.path.resolveAlloc(gpa, &.{path});
    if (builtin.target.os.tag == .windows) std.mem.replaceScalar(u8, resolved, '\\', '/');
    return resolved;
}

/// `path` relative to `root` where it is under it; itself otherwise.
fn relative(root: []const u8, path: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, root, "/");
    if (trimmed.len == 0 or path.len <= trimmed.len + 1) return path;
    if (!std.mem.startsWith(u8, path, trimmed) or path[trimmed.len] != '/') return path;
    return path[trimmed.len + 1 ..];
}

test "a compiled root loads from its binary's path, as glint's --compiled and a library host load it; a file that is none is refused" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    const bytes = try Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "root", .data = bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "text", .data = "no binary\n" });
    const at = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(at);
    const root = try std.Io.Dir.path.join(gpa, &.{ at, "root" });
    defer gpa.free(root);
    var c = try load(gpa, io, root, "/pkg");
    defer c.deinit();
    const file = (try c.fileId("src/s.zig")).?;
    try std.testing.expect(c.compiled(.{ .file = file, .line = 5 }));
    const text = try std.Io.Dir.path.join(gpa, &.{ at, "text" });
    defer gpa.free(text);
    try std.testing.expect(std.meta.isError(load(gpa, io, text, "/pkg")));
    const gone = try std.Io.Dir.path.join(gpa, &.{ at, "gone" });
    defer gpa.free(gone);
    try std.testing.expectError(error.FileNotFound, load(gpa, io, gone, "/pkg"));
}

test "an incremental build's files, calls and instances are indexed as a plain one's" {
    const gpa = std.testing.allocator;
    const bytes = try Dwarf.incrementalForTests(gpa);
    defer gpa.free(bytes);
    var c = try init(gpa, try Dwarf.readBytesForTests(gpa, bytes), "/pkg");
    defer c.deinit();
    const names = c.dwarf.entries.items(.name);
    const m = (try c.fileId("src/m.zig")).?;
    const dep = (try c.fileId("/dep/dep.zig")).?;
    // A file's structure is a declaration there until something asks for its fields.
    try std.testing.expectEqualStrings("m", names[c.file_structs.get(m).?]);
    try std.testing.expectEqualStrings("dep", names[c.file_structs.get(dep).?]);
    try std.testing.expect(c.declaration(c.file_structs.get(m).?, "mid") != null);
    // A call's line counts from its function's, which an instance leaves to what it is of.
    try std.testing.expectEqualStrings("mid", names[c.inlined.get(.{ .file = m, .line = 12, .column = 7 }).?]);
    try std.testing.expectEqualStrings("helper", names[c.inlined.get(.{ .file = m, .line = 23, .column = 9 }).?]);
    try std.testing.expectEqualStrings("helper", names[c.inlined.get(.{ .file = m, .line = 14, .column = 11 }).?]);
    // What an instance holds for a declaration, by its specification.
    const held = c.declared.get(.{ .file = m, .line = 30 }).?.items;
    try std.testing.expectEqual(1, held.len);
    try std.testing.expectEqual(1, c.realized.get(held[0]).?.items.len);
}

test "a sample's declarations, instances, locals, members and container declarations, by file and line" {
    const gpa = std.testing.allocator;
    const bytes = try Dwarf.sampleForTests(gpa);
    defer gpa.free(bytes);
    const d = try Dwarf.readBytesForTests(gpa, bytes);
    var c = try init(gpa, d, "/pkg");
    defer c.deinit();
    const file = (try c.fileId("src/s.zig")).?;
    // An input named absolute, or climbing, is the same file under the root.
    try std.testing.expectEqual(file, (try c.fileId("/pkg/src/s.zig")).?);
    try std.testing.expectEqual(file, (try c.fileId("/pkg/x/../src/s.zig")).?);
    try std.testing.expect(c.compiled(.{ .file = file, .line = 5 }));
    try std.testing.expect(!c.compiled(.{ .file = file, .line = 6 }));
    const n = try c.localTypes(gpa, .{ .file = file, .line = 5 }, "n");
    defer gpa.free(n);
    try std.testing.expectEqual(@as(usize, 1), n.len);
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[n[0]]);
    // The block's local is the function's.
    const x = try c.localTypes(gpa, .{ .file = file, .line = 5 }, "x");
    defer gpa.free(x);
    try std.testing.expectEqual(@as(usize, 1), x.len);
    // A local's scope's own code, in its file: the block's rows in `s.zig`, an inlined call's in
    // another file not among them; a scope that states no addresses has none.
    const y = (try c.localEntries(gpa, .{ .file = file, .line = 5 }, "y"));
    defer gpa.free(y);
    try std.testing.expectEqual(@as(usize, 1), y.len);
    var positions: std.ArrayList(Position) = .empty;
    defer positions.deinit(gpa);
    try c.positionsOf(gpa, y[0], file, true, &positions);
    try std.testing.expectEqualSlices(Position, &.{ .{ .file = file, .line = 6, .column = 9 }, .{ .file = file, .line = 6, .column = 9 } }, positions.items);
    const x_entries = try c.localEntries(gpa, .{ .file = file, .line = 5 }, "x");
    defer gpa.free(x_entries);
    positions.clearRetainingCapacity();
    try c.positionsOf(gpa, x_entries[0], file, false, &positions);
    try std.testing.expectEqual(@as(usize, 0), positions.items.len);
    const list = c.containers.get(.{ .file = file, .line = 3 }).?;
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[c.member(list, "len").?]);
    try std.testing.expectEqual(@as(?u32, null), c.member(list, "cap"));
    try std.testing.expectEqualStrings("first", c.dwarf.entries.items(.name)[c.declaration(list, "first").?]);
    try std.testing.expect(!c.instance(list));
    const box = c.containers.get(.{ .file = file, .line = 9 }).?;
    try std.testing.expect(c.instance(box));
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[c.member(box, "value").?]);
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[c.result(box, "get").?]);
    try std.testing.expectEqual(@as(?u32, null), c.result(box, "value"));
    try std.testing.expectEqual(@as(?u32, null), c.result(box, "put"));
    // A tagged union's fields are its own, through its variant part; its tag is no field.
    const shape = c.containers.get(.{ .file = file, .line = 11 }).?;
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[c.member(shape, "circle").?]);
    try std.testing.expectEqualStrings("usize", c.dwarf.entries.items(.name)[c.member(shape, "square").?]);
    try std.testing.expectEqual(@as(?u32, null), c.member(shape, "tag"));
    // An alias is a declaration of its container, as any other.
    try std.testing.expect(c.declaration(c.file_structs.get(file).?, "alias") != null);
    const s = c.file_structs.get(file).?;
    try std.testing.expectEqualStrings("width", c.dwarf.entries.items(.name)[c.declaration(s, "width").?]);
    try std.testing.expectEqual(@as(?u32, null), try c.fileId("other.zig"));
    try std.testing.expectEqual(@as(?u32, null), try c.fileId("/elsewhere/src/s.zig"));
}
