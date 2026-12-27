//! An owned immutable project. Inputs and import mappings are supplied by callers.
const std = @import("std");
const File = @import("File.zig");
const Model = @import("Model.zig");
const Project = @This();
const aegis = @import("aegis");

/// Private: allocation owner for frozen project indexes.
arena: std.heap.ArenaAllocator,
/// Private: per-source front ends, bindings and caller classification, one entry per input
/// in the caller's order.
sources: []Source,
/// Private: explicit module resolution. There is no filesystem or path policy here.
imports: []const Edge,
/// Private: distinguishes handles from separate snapshots, even at the same index.
identity: u64,
/// Private: the store this project made for itself when its caller gave none.
own: ?*Store,
/// The store its files were read through: a project made of some of them reads them from it
/// again, parsed once.
store: *Store,

/// One source: its front end, its model (which refers only to this immutable file), and the
/// input it was made from.
pub const Source = struct {
    file: *const File,
    model: Model,
    input: Input,
    id: Id,
    /// The imports the file makes, and those that reach it, each in the caller's order
    /// (`importsOf`, `importersOf`): a question of one file reads its own edges, not the project's.
    imports: []const Edge,
    importers: []const Edge,

    /// A source within one project, made only by `init` counting the sources: an id names
    /// one of them. A caller turns its input's position into one with `fileAt`.
    pub const Id = enum(u32) { _ };
};
/// A source within one project.
pub const FileId = Source.Id;
/// Distinct source AST indices; conversions to std occur only at query boundaries.
pub const NodeId = aegis.id.Id(struct {}, u32);
/// Token identities cannot be confused with node or file identities.
pub const TokenId = aegis.id.Id(struct {}, u32);
/// A source handle that cannot silently identify a replacement snapshot.
pub const Handle = struct { file: FileId, snapshot: u64 };
/// The name Zig binds to its standard library in every module, which no build module can take:
/// the one spelling std's files are known by (`binding.stdFiles`).
pub const std_module = "std";

/// Explicit source data. `name` is a diagnostic label; `stem` is Zig file-struct naming input.
pub const Input = struct {
    name: []const u8,
    /// Where the file is, with no link or `..` on the way, for a caller whose names may hold
    /// either: what a configuration's seams and test inputs are matched against. Null: `name`.
    path: ?[]const u8 = null,
    bytes: []const u8,
    /// What the bytes are, as the caller states it: Zig source, or ZON data a Zig file imports
    /// (`@import("build.zig.zon")`). A ZON file is data, never code: it is parsed, not lowered,
    /// and no rule reads it but through the value an import of it resolves to.
    kind: File.Kind = .zig,
    stem: []const u8 = "",
    selected: bool = true,
    classification: enum { production, @"test", generated } = .production,
    /// Module names the build binds in no module that compiles this file. Zig compiles an
    /// `@import` of one only where the build would fail, so code that needs one is not part of
    /// this build. The caller states this from the build's own configuration; a name merely
    /// left unmapped stays unknown.
    absent: []const []const u8 = &.{},
    /// The package whose tree holds this file: the name its nearest `build.zig.zon` gives, as
    /// the caller states it. Empty when unknown. A policy names packages by it (an owner of a
    /// disallowed declaration).
    package: []const u8 = "",
    /// That package's identity: the fingerprint its `build.zig.zon` gives, as the caller states
    /// it. Null when unknown. Two revisions of a package that declares rules are one package by its
    /// name and this, under whatever name a program imports it.
    fingerprint: ?u64 = null,
    /// The compilations that compile this file, as the caller's build has them. Each names its
    /// modules apart: a build script's `@import("aegis")` is the aegis dependency's build
    /// script, the program's is aegis's module. An import is read in the compilations of the
    /// file that makes it, never by its spelling in another.
    compilations: Compilations = .program,
    /// The root of a module the package exports (`b.addModule`'s root, as the caller's build has
    /// it): the public surface is what these roots reach through `pub` declarations. With none
    /// stated, Z012 says nothing of file-level public declarations.
    exported: bool = false,
    /// A module whose bytes exist only after a build step runs (translate-c's output, a Run
    /// step's output file): bodiless, never linted. An import of it resolves to it and every
    /// member read through it is unknown (`binding.Unknown.external`), with no run error; a ban
    /// counts a name that spells one of its targets as outside its language.
    external: bool = false,
    /// A module the caller cannot map, as only the package's build does: bodiless too, and what is read
    /// through it is unknown (`binding.Unknown.unseen`), with no run error. The rules it may declare
    /// are not in the run, and the report names it (`Report.not_seen`), as the run is then not the whole
    /// lint: no suppression or seam is called stale in it.
    unseen: bool = false,

    /// Why an input has no bytes, and nothing is read of it.
    pub const Bodiless = enum { external, unseen };
    /// `Bodiless`, or null for an input that has its bytes.
    pub fn bodiless(input: *const Input) ?Bodiless {
        return if (input.external) .external else if (input.unseen) .unseen else null;
    }
    /// What the paths a configuration writes are matched against.
    pub fn place(input: *const Input) []const u8 {
        return input.path orelse input.name;
    }
};
/// The compilations that compile a file.
pub const Compilations = enum {
    /// The program's alone: its modules and their tests.
    program,
    /// The build runner's alone: a build script and the files it imports.
    build,
    /// Both: a file a build script imports that the program's modules compile too.
    both,

    /// Whether the program's compilation compiles the file.
    pub fn inProgram(self: Compilations) bool {
        return self != .build;
    }
    /// Whether every compilation that compiles a file of `self` compiles one of `other`: what
    /// a file's import reaches, each compilation compiling the file compiles too.
    pub fn within(self: Compilations, other: Compilations) bool {
        return self == other or other == .both;
    }
    /// Whether no compilation compiles a file of both.
    pub fn apart(self: Compilations, other: Compilations) bool {
        return self != other and self != .both and other != .both;
    }
};
/// A module edge selected and resolved by the caller, never by a path hash: `from` and `target`
/// are positions in the inputs given to `init`. Several edges of one name from one file in one
/// compilation are a choice: each module that compiles the file binds the name to its own
/// target, and an import of it reads as any of them.
pub const Import = struct {
    from: usize,
    spelling: []const u8,
    target: usize,
    /// The one compilation the edge holds in, where a file both compile binds the name apart in
    /// each (`aegis`: the library in the program's, the dependency's build script in the build
    /// runner's): an edge for each, and the name reaches both. Null: every compilation that
    /// compiles `from`.
    compilation: ?Compilations = null,
};
/// An import checked against the inputs, and the compilations it holds in.
pub const Edge = struct { from: FileId, spelling: []const u8, target: FileId, in: Compilations };
/// Per-source limits for front-end work.
pub const Options = struct {
    lowering: bool = true,
    limits: File.Limits = .{},
    files: usize = 4096,
    bytes: usize = 128 * 1024 * 1024,
    /// The caller's `Io`, asked for a cancel before each file is parsed and
    /// lowered: a canceled build is `Canceled`. Null: none is asked, and a
    /// canceller waits for every file.
    io: ?std.Io = null,
    /// Where the files are read: a store several projects share reads each file once, std's
    /// among them. Null: the project reads its own.
    store: ?*Store = null,
    /// Where `store` is null: a frozen store the project's own reads first, through a const
    /// pointer, so that nothing is written to it; what it lacks the project's own store reads.
    /// Several projects, one after another or at once, share it.
    base: ?*const Store = null,
    /// Where `init` writes the position in its inputs of one whose bytes the limits refuse
    /// (`SourceTooLarge`, `SourceTooComplex`), so the caller can name it. Null: not told.
    refused: ?*?usize = null,
};

/// Files read once and shared by every project made with this store: what a file means on its
/// own, its bytes, tree, ZIR and per-file model, kept by its bytes and the kind, limits and
/// lowering it was read under. Nothing a program's other files decide is kept here: what the analyses
/// find of a program is each run's own. The caller owns it, and it outlives every project made
/// with it; one thread uses it at a time.
pub const Store = struct {
    gpa: std.mem.Allocator,
    entries: std.AutoHashMapUnmanaged(u64, std.ArrayList(*Entry)) = .empty,
    /// A frozen store read before this one, through a const pointer: what it holds is never
    /// read again, and this store keeps only what it lacks.
    base: ?*const Store = null,

    /// `allocator` is what the entry and its file were made in: the store's own `gpa`, or what
    /// the caller gave `hold`.
    const Entry = struct { file: File, model: Model, limits: File.Limits, lowering: bool, kind: File.Kind, allocator: std.mem.Allocator };

    pub fn init(gpa: std.mem.Allocator) Store {
        return .{ .gpa = gpa };
    }

    /// A store that reads `base` first and writes nothing to it.
    pub fn over(gpa: std.mem.Allocator, base: *const Store) Store {
        return .{ .gpa = gpa, .base = base };
    }

    /// The file this store or its base read before from `bytes` so, if one did: a lookup only.
    fn find(self: *const Store, bytes: []const u8, limits: File.Limits, lowering: bool, kind: File.Kind) ?*const Entry {
        if (self.base) |base| if (base.find(bytes, limits, lowering, kind)) |entry| return entry;
        const list = self.entries.get(std.hash.Wyhash.hash(0, bytes)) orelse return null;
        for (list.items) |entry| {
            if (entry.kind == kind and entry.lowering == lowering and std.meta.eql(entry.limits, limits) and std.mem.eql(u8, entry.file.source, bytes)) return entry;
        }
        return null;
    }

    pub fn deinit(self: *Store) void {
        var each = self.entries.valueIterator();
        while (each.next()) |list| {
            for (list.items) |entry| {
                const allocator = entry.allocator;
                entry.file.deinit();
                allocator.destroy(entry);
            }
            list.deinit(self.gpa);
        }
        self.entries.deinit(self.gpa);
        self.* = undefined;
    }

    /// The file `bytes` are, read as `kind` under `limits`: the one this store read before from
    /// the same bytes so, or one read now. The same bytes read as Zig and as ZON are two files.
    fn read(self: *Store, bytes: []const u8, limits: File.Limits, lowering: bool, kind: File.Kind) (File.InitError || Model.InitError)!*const Entry {
        if (self.find(bytes, limits, lowering, kind)) |entry| return entry;
        return self.add(self.gpa, bytes, limits, lowering, kind);
    }

    /// A new entry for `bytes`, made in `allocator`, found by every project made with this store
    /// from now on.
    fn add(self: *Store, allocator: std.mem.Allocator, bytes: []const u8, limits: File.Limits, lowering: bool, kind: File.Kind) (File.InitError || Model.InitError)!*const Entry {
        const found = try self.entries.getOrPut(self.gpa, std.hash.Wyhash.hash(0, bytes));
        if (!found.found_existing) found.value_ptr.* = .empty;
        errdefer if (found.value_ptr.items.len == 0) {
            found.value_ptr.deinit(self.gpa);
            self.entries.removeByPtr(found.key_ptr);
        };
        const entry = try allocator.create(Entry);
        errdefer allocator.destroy(entry);
        entry.file = try File.initWithLowering(allocator, bytes, limits, lowering, kind);
        errdefer entry.file.deinit();
        entry.model = try Model.init(&entry.file);
        entry.limits = limits;
        entry.lowering = lowering;
        entry.kind = kind;
        entry.allocator = allocator;
        try found.value_ptr.append(self.gpa, entry);
        return entry;
    }

    /// Reads `bytes` as `kind` under `options`' limits and lowering into `allocator`, the
    /// caller's (a language server's generation of a file, in that generation's region), and
    /// holds it: every project made with this store from now on reads those bytes as this
    /// entry, until the caller removes it. Each hold is an entry of its own, never one another
    /// hold or a project's read made, so removing it takes nothing anyone else holds. The file
    /// it returns is the entry's, and names it to `remove`.
    pub fn hold(self: *Store, allocator: std.mem.Allocator, bytes: []const u8, kind: File.Kind, options: Options) (File.InitError || Model.InitError)!*const File {
        return &(try self.add(allocator, bytes, options.limits, options.lowering, kind)).file;
    }

    /// Takes `held` out of the store and frees it into the allocator it was held in. A project
    /// made with the store before still reads it: remove it only once none is left, then free
    /// the allocator's memory as a whole if it is a region.
    pub fn remove(self: *Store, held: *const File) void {
        const key = std.hash.Wyhash.hash(0, held.source);
        const list = self.entries.getPtr(key).?;
        const index = for (list.items, 0..) |each, position| {
            if (&each.file == held) break position;
        } else unreachable;
        const entry = list.swapRemove(index);
        if (list.items.len == 0) {
            list.deinit(self.gpa);
            _ = self.entries.remove(key);
        }
        const allocator = entry.allocator;
        entry.file.deinit();
        allocator.destroy(entry);
    }
};
/// Construction errors always propagate; no unread/allocation failure is clean.
pub const InitError = File.InitError || Model.InitError || std.Io.Cancelable || error{ InvalidMapping, DuplicateMapping, ProjectBudgetExceeded, SnapshotLimit };
/// A handle from another snapshot is invalid.
pub const QueryError = error{InvalidHandle};

/// Copies all source inputs and lowers each valid file through std AstGen/ZIR.
pub fn init(gpa: std.mem.Allocator, inputs: []const Input, imports: []const Import, options: Options) InitError!Project {
    if (inputs.len > options.files or inputs.len > std.math.maxInt(u32)) return error.ProjectBudgetExceeded;
    var remaining_bytes = aegis.int.Checked(usize).init(options.bytes);
    for (inputs) |input| {
        remaining_bytes = remaining_bytes.sub(input.bytes.len) catch return error.ProjectBudgetExceeded;
    }
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const own: ?*Store = if (options.store == null) try a.create(Store) else null;
    if (own) |store| store.* = if (options.base) |base| .over(gpa, base) else .init(gpa);
    errdefer if (own) |store| store.deinit();
    const store = options.store orelse own.?;
    const sources = try a.alloc(Source, inputs.len);
    for (sources, inputs, 0..) |*each, input, index| {
        if (options.io) |io| try io.checkCancel();
        each.id = @fromBackingInt(@intCast(index));
        const entry = store.read(input.bytes, options.limits, options.lowering, input.kind) catch |err| {
            if (options.refused) |refused| switch (err) {
                error.SourceTooLarge, error.SourceTooComplex => refused.* = index,
                else => {},
            };
            return err;
        };
        each.file = &entry.file;
        each.model = entry.model;
        each.input = input;
        each.input.bytes = each.file.source;
        each.input.name = try a.dupe(u8, input.name);
        if (input.path) |path| each.input.path = try a.dupe(u8, path);
        each.input.stem = try a.dupe(u8, input.stem);
        each.input.package = try a.dupe(u8, input.package);
        const names = try a.alloc([]const u8, input.absent.len);
        for (names, input.absent) |*out, name| out.* = try a.dupe(u8, name);
        each.input.absent = names;
    }
    const mappings = try a.alloc(Edge, imports.len);
    for (mappings, imports) |*mapping, import| {
        if (import.from >= sources.len or import.target >= sources.len) return error.InvalidMapping;
        // An import is made in each compilation it holds in, all that compile its file unless it
        // names one of them; each compiles its target.
        const in = import.compilation orelse inputs[import.from].compilations;
        if (!in.within(inputs[import.from].compilations) or !in.within(inputs[import.target].compilations)) return error.InvalidMapping;
        mapping.* = .{ .from = sources[import.from].id, .spelling = try a.dupe(u8, import.spelling), .target = sources[import.target].id, .in = in };
    }
    try group(a, sources, mappings, .from);
    try group(a, sources, mappings, .target);
    // A name bound to several files in one compilation (each module that compiles the file
    // binds it to its own) reaches each, a choice; the same edge twice is no binding.
    for (sources) |*each| {
        for (each.imports, 0..) |edge, i| for (each.imports[0..i]) |earlier| {
            if (edge.target == earlier.target and std.mem.eql(u8, edge.spelling, earlier.spelling) and !edge.in.apart(earlier.in)) return error.DuplicateMapping;
        };
    }
    const identity = try nextIdentity();
    return .{ .arena = arena, .sources = sources, .imports = mappings, .identity = identity, .own = own, .store = store };
}

/// Gives each source the edges that have it at their `end`.
fn group(a: std.mem.Allocator, sources: []Source, edges: []const Edge, comptime end: enum { from, target }) error{OutOfMemory}!void {
    const By = struct {
        fn less(_: void, one: Edge, other: Edge) bool {
            return @backingInt(@field(one, @tagName(end))) < @backingInt(@field(other, @tagName(end)));
        }
        fn order(file: FileId, edge: Edge) std.math.Order {
            return std.math.order(@backingInt(file), @backingInt(@field(edge, @tagName(end))));
        }
    };
    // A stable sort: each file's stay in the caller's order.
    const sorted = try a.dupe(Edge, edges);
    std.mem.sort(Edge, sorted, {}, By.less);
    for (sources) |*each| {
        const first, const last = std.sort.equalRange(Edge, sorted, each.id, By.order);
        switch (end) {
            .from => each.imports = sorted[first..last],
            .target => each.importers = sorted[first..last],
        }
    }
}

/// Releases all owned source/front-end/model storage; a store the caller gave stays.
pub fn deinit(self: *Project) void {
    if (self.own) |store| store.deinit();
    self.arena.deinit();
    self.* = undefined;
}

/// The source made from the input at `position` in the inputs given to `init`.
pub fn fileAt(self: *const Project, position: usize) QueryError!FileId {
    if (position >= self.sources.len) return error.InvalidHandle;
    return self.sources[position].id;
}

/// A source by its id.
pub fn at(self: *const Project, file: FileId) *const Source {
    return &self.sources[@backingInt(file)];
}

/// Creates a handle for an existing source.
pub fn handle(self: *const Project, file: FileId) Handle {
    return .{ .file = file, .snapshot = self.identity };
}

/// Returns a source's lexical references with resolved declaration identity or unknown reason.
pub fn references(self: *const Project, source_handle: Handle) QueryError![]const Model.Reference {
    return (try self.checked(source_handle)).model.references;
}

/// Source-mapped call/member/reflection operations from actual std ZIR bodies.
pub fn operations(self: *const Project, h: Handle) QueryError![]const Model.Operation {
    return (try self.checked(h)).model.operations;
}

/// Returns source declarations, including lazy declarations and public/export provenance.
pub fn declarations(self: *const Project, source_handle: Handle) QueryError![]const Model.Declaration {
    return (try self.checked(source_handle)).model.declarations;
}

/// Returns lexical scopes; fields and enum literals are not binding references.
pub fn scopes(self: *const Project, source_handle: Handle) QueryError![]const Model.Scope {
    return (try self.checked(source_handle)).model.scopes;
}

/// Returns immutable source bytes for source-span consumers.
pub fn source(self: *const Project, source_handle: Handle) QueryError![]const u8 {
    return (try self.checked(source_handle)).input.bytes;
}

/// The imports `file` makes, in the caller's order.
pub fn importsOf(self: *const Project, file: FileId) []const Edge {
    return self.at(file).imports;
}

/// The imports that reach `file`, in the caller's order.
pub fn importersOf(self: *const Project, file: FileId) []const Edge {
    return self.at(file).importers;
}

/// The first file an import of `spelling` in `from` reaches in the program's compilation, or in
/// the only one that compiles `from`; null when no mapping was supplied. `importedAll` gives
/// each.
pub fn imported(self: *const Project, from: FileId, spelling: []const u8) ?FileId {
    var first: ?FileId = null;
    for (self.importsOf(from)) |mapping| if (std.mem.eql(u8, mapping.spelling, spelling)) {
        if (mapping.in.inProgram()) return mapping.target;
        if (first == null) first = mapping.target;
    };
    return first;
}

/// The files an import of `spelling` in `from` reaches, as the caller mapped it: one, one in
/// each compilation where a file both compile binds the name apart, or each a module that
/// compiles it binds the name to; none when no mapping was supplied.
pub fn importedAll(self: *const Project, a: std.mem.Allocator, from: FileId, spelling: []const u8) std.mem.Allocator.Error![]const FileId {
    var found: std.ArrayList(FileId) = .empty;
    for (self.importsOf(from)) |mapping| if (std.mem.eql(u8, mapping.spelling, spelling)) {
        if (std.mem.findScalar(FileId, found.items, mapping.target) == null) try found.append(a, mapping.target);
    };
    return found.toOwnedSlice(a);
}

/// Whether the build binds no module named `spelling` for `from` (its input's `absent`).
pub fn absent(self: *const Project, from: FileId, spelling: []const u8) bool {
    for (self.at(from).input.absent) |name| if (std.mem.eql(u8, name, spelling)) return true;
    return false;
}

/// Number of source inputs, including unselected dependencies.
pub fn count(self: *const Project) usize {
    return self.sources.len;
}
/// Caller-provided source classification and diagnostic identity.
pub fn metadata(self: *const Project, h: Handle) QueryError!Input {
    return (try self.checked(h)).input;
}
/// Frozen std AST. Invalid inputs retain syntax but cannot supply semantic facts.
pub fn syntax(self: *const Project, h: Handle) QueryError!*const std.zig.Ast {
    return &(try self.checked(h)).file.tree;
}
/// Frozen std ZIR, absent when parsing failed.
pub fn lowered(self: *const Project, h: Handle) QueryError!?*const std.zig.Zir {
    const file = (try self.checked(h)).file;
    return if (file.zir) |*zir| zir else null;
}
/// Honest front-end status, independent of selected rules.
pub fn status(self: *const Project, h: Handle) QueryError!File.Status {
    return (try self.checked(h)).file.status;
}
/// Real tokenizer comments; strings and multiline strings cannot forge a reason.
pub fn comments(self: *const Project, h: Handle) QueryError![]const File.Comment {
    return (try self.checked(h)).file.comments;
}
/// Validates distinct node identity before converting to std's AST index.
pub fn node(self: *const Project, h: Handle, id: NodeId) QueryError!std.zig.Ast.Node.Index {
    // An id the table holds comes before the one past its last node; a table longer than the
    // ids reach holds every id.
    if (aegis.int.narrow(u32, (try self.syntax(h)).nodes.len)) |past| {
        if (id.compare(.fromRaw(past)) != .lt) return error.InvalidHandle;
    }
    return @fromBackingInt(id.raw());
}
/// Validates distinct token identity before crossing the std boundary.
pub fn token(self: *const Project, h: Handle, id: TokenId) QueryError!std.zig.Ast.TokenIndex {
    // An id the table holds comes before the one past its last token; a table longer than the
    // ids reach holds every id.
    if (aegis.int.narrow(u32, (try self.syntax(h)).tokens.len)) |past| {
        if (id.compare(.fromRaw(past)) != .lt) return error.InvalidHandle;
    }
    return id.raw();
}

// Process-local identities are monotonic; allocator reuse cannot revive stale handles. As wide as
// an address, which every target counts atomically: one that runs out is refused, never used again.
const Identity = enum(usize) { _ };
const no_identity: Identity = @fromBackingInt(0);
var last_identity: aegis.Atomic(Identity) = .init(no_identity);
fn nextIdentity() error{SnapshotLimit}!u64 {
    var previous = last_identity.load(.monotonic);
    while (true) {
        const raw = @backingInt(previous);
        if (raw == std.math.maxInt(usize)) return error.SnapshotLimit;
        if (last_identity.cmpxchgWeak(previous, @fromBackingInt(raw + 1), .monotonic, .monotonic)) |observed| previous = observed else return raw + 1;
    }
}

fn checked(self: *const Project, source_handle: Handle) QueryError!*const Source {
    if (source_handle.snapshot != self.identity) return error.InvalidHandle;
    return self.at(source_handle.file);
}

test "project handles cannot refer to another snapshot" {
    var first = try init(std.testing.allocator, &.{.{ .name = "one", .bytes = "const x = 1;" }}, &.{}, .{});
    defer first.deinit();
    var second = try init(std.testing.allocator, &.{.{ .name = "two", .bytes = "const x = 2;" }}, &.{}, .{});
    defer second.deinit();
    const h = first.handle(try first.fileAt(0));
    try std.testing.expectError(error.InvalidHandle, second.source(h));
    try std.testing.expectEqualStrings("const x = 1;", try first.source(h));
}

test "project maps opaque module identities without filesystem access" {
    var project = try init(std.testing.allocator, &.{
        .{ .name = "root", .bytes = "const dep = @import(\"dep\");" },
        .{ .name = "other", .bytes = "pub const value = 1;", .selected = false },
    }, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{});
    defer project.deinit();
    try std.testing.expectEqual(@as(?FileId, try project.fileAt(1)), project.imported(try project.fileAt(0), "dep"));
    try std.testing.expectEqual(null, project.imported(try project.fileAt(0), "missing"));
}

test "a name a file both compilations compile binds apart reaches each compilation's target" {
    const inputs = [_]Input{
        .{ .name = "shared", .bytes = "const dep = @import(\"dep\");", .compilations = .both },
        .{ .name = "dep/root", .bytes = "pub const value = 1;" },
        .{ .name = "dep/build", .bytes = "pub fn build() void {}", .compilations = .build },
        .{ .name = "dep/both", .bytes = "pub const value = 1;", .compilations = .both },
    };
    var project = try init(std.testing.allocator, &inputs, &.{
        .{ .from = 0, .spelling = "dep", .target = 1, .compilation = .program },
        .{ .from = 0, .spelling = "dep", .target = 2, .compilation = .build },
    }, .{});
    defer project.deinit();
    const all = try project.importedAll(std.testing.allocator, try project.fileAt(0), "dep");
    defer std.testing.allocator.free(all);
    try std.testing.expectEqualSlices(FileId, &.{ try project.fileAt(1), try project.fileAt(2) }, all);
    try std.testing.expectEqual(@as(?FileId, try project.fileAt(1)), project.imported(try project.fileAt(0), "dep"));
    // The same edge twice, and an edge in a compilation that does not compile its file or its
    // target, are refused.
    try std.testing.expectError(error.DuplicateMapping, init(std.testing.allocator, &inputs, &.{
        .{ .from = 0, .spelling = "dep", .target = 1, .compilation = .program },
        .{ .from = 0, .spelling = "dep", .target = 1, .compilation = .program },
    }, .{}));
    // Two modules of one compilation that both compile the file, each binding the name to its
    // own file: the name reaches both there.
    var chosen = try init(std.testing.allocator, &inputs, &.{
        .{ .from = 0, .spelling = "dep", .target = 3 },
        .{ .from = 0, .spelling = "dep", .target = 2, .compilation = .build },
    }, .{});
    defer chosen.deinit();
    const both = try chosen.importedAll(std.testing.allocator, try chosen.fileAt(0), "dep");
    defer std.testing.allocator.free(both);
    try std.testing.expectEqualSlices(FileId, &.{ try chosen.fileAt(3), try chosen.fileAt(2) }, both);
    try std.testing.expectError(error.InvalidMapping, init(std.testing.allocator, &inputs, &.{.{ .from = 1, .spelling = "dep", .target = 2, .compilation = .build }}, .{}));
    try std.testing.expectError(error.InvalidMapping, init(std.testing.allocator, &inputs, &.{.{ .from = 0, .spelling = "dep", .target = 1, .compilation = .build }}, .{}));
}

test "each file's imports and importers are the project's edges at that end, in the caller's order" {
    const inputs = [_]Input{
        .{ .name = "a", .bytes = "" },
        .{ .name = "alone", .bytes = "" },
        .{ .name = "b", .bytes = "" },
        .{ .name = "c", .bytes = "" },
    };
    // The files' edges interleaved, the last file's among them.
    var project = try init(std.testing.allocator, &inputs, &.{
        .{ .from = 3, .spelling = "b", .target = 2 },
        .{ .from = 0, .spelling = "c", .target = 3 },
        .{ .from = 3, .spelling = "a", .target = 0 },
        .{ .from = 0, .spelling = "b", .target = 2 },
        .{ .from = 2, .spelling = "b", .target = 2 },
    }, .{});
    defer project.deinit();
    for (project.sources) |*each| {
        var made: usize = 0;
        var reached: usize = 0;
        for (project.imports) |edge| {
            if (edge.from == each.id) {
                try std.testing.expectEqual(edge, project.importsOf(each.id)[made]);
                made += 1;
            }
            if (edge.target == each.id) {
                try std.testing.expectEqual(edge, project.importersOf(each.id)[reached]);
                reached += 1;
            }
        }
        try std.testing.expectEqual(made, project.importsOf(each.id).len);
        try std.testing.expectEqual(reached, project.importersOf(each.id).len);
    }
    try std.testing.expectEqual(0, project.importsOf(try project.fileAt(1)).len);
    // The same edge twice is refused where others of its file's stand between.
    try std.testing.expectError(error.DuplicateMapping, init(std.testing.allocator, &inputs, &.{
        .{ .from = 0, .spelling = "b", .target = 2 },
        .{ .from = 3, .spelling = "b", .target = 2 },
        .{ .from = 0, .spelling = "c", .target = 3 },
        .{ .from = 0, .spelling = "b", .target = 2 },
    }, .{}));
}

test "an import reaches only a file each compilation of its own compiles" {
    // A build script's import of its dependency's script, and a program file both compile.
    for ([_]struct { Compilations, Compilations, bool }{
        .{ .build, .build, true },
        .{ .program, .both, true },
        .{ .both, .both, true },
        .{ .program, .build, false },
        .{ .build, .program, false },
        .{ .both, .program, false },
    }) |case| {
        const inputs = [_]Input{
            .{ .name = "from", .bytes = "const dep = @import(\"dep\");", .compilations = case[0] },
            .{ .name = "dep", .bytes = "pub const value = 1;", .compilations = case[1] },
        };
        var project = init(std.testing.allocator, &inputs, &.{.{ .from = 0, .spelling = "dep", .target = 1 }}, .{}) catch |err| {
            try std.testing.expectEqual(error.InvalidMapping, err);
            try std.testing.expect(!case[2]);
            continue;
        };
        defer project.deinit();
        try std.testing.expect(case[2]);
    }
}

test "project stale handles survive allocator address reuse without aliasing" {
    var storage: [262144]u8 = undefined;
    var allocator = std.heap.FixedBufferAllocator.init(&storage);
    var first = try init(allocator.allocator(), &.{.{ .name = "one", .bytes = "const x = 1;" }}, &.{}, .{});
    const stale = first.handle(try first.fileAt(0));
    first.deinit();
    allocator.reset();
    var replacement = try init(allocator.allocator(), &.{.{ .name = "two", .bytes = "const x = 2;" }}, &.{}, .{});
    defer replacement.deinit();
    try std.testing.expectError(error.InvalidHandle, replacement.source(stale));
}

test "a ZON input is read as ZON, and the same bytes as Zig are another file" {
    var store: Store = .init(std.testing.allocator);
    defer store.deinit();
    const bytes = ".{ .a = 1 }";
    var project = try init(std.testing.allocator, &.{ .{ .name = "a.zon", .bytes = bytes, .kind = .zon }, .{ .name = "a.zig", .bytes = bytes } }, &.{}, .{ .store = &store });
    defer project.deinit();
    try std.testing.expect(project.sources[0].file != project.sources[1].file);
    try std.testing.expectEqual(File.Status.parsed, project.sources[0].file.status);
    try std.testing.expectEqual(null, project.sources[0].file.zir);
    try std.testing.expectEqual(0, project.sources[0].model.declarations.len);
    try std.testing.expectEqual(File.Status.invalid_lowering, project.sources[1].file.status);
    // Read again as ZON: the store's entry.
    var again = try init(std.testing.allocator, &.{.{ .name = "b.zon", .bytes = bytes, .kind = .zon }}, &.{}, .{ .store = &store });
    defer again.deinit();
    try std.testing.expectEqual(project.sources[0].file, again.sources[0].file);
}

test "a file the caller holds is read in its allocator, found by each project, and gone once removed" {
    var store: Store = .init(std.testing.allocator);
    defer store.deinit();
    var region: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer region.deinit();
    const bytes = "pub const a = 1;";
    const held = try store.hold(region.allocator(), bytes, .zig, .{});
    var project = try init(std.testing.allocator, &.{.{ .name = "a.zig", .bytes = bytes }}, &.{}, .{ .store = &store });
    try std.testing.expectEqual(held, project.sources[0].file);
    project.deinit();
    // A second hold of the same bytes is an entry of its own: removing one leaves the other.
    const other = try store.hold(std.testing.allocator, bytes, .zig, .{});
    try std.testing.expect(other != held);
    store.remove(held);
    var after = try init(std.testing.allocator, &.{.{ .name = "a.zig", .bytes = bytes }}, &.{}, .{ .store = &store });
    try std.testing.expectEqual(other, after.sources[0].file);
    after.deinit();
    store.remove(other);
    try std.testing.expectEqual(0, store.entries.count());
}

test "a hold that fails to read leaves the store as it was" {
    var store: Store = .init(std.testing.allocator);
    defer store.deinit();
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, store.hold(failing.allocator(), "const a = 1;", .zig, .{}));
    try std.testing.expectEqual(0, store.entries.count());
}

test "a project over a base reads what the base holds from it and leaves the base as it was" {
    var base: Store = .init(std.testing.allocator);
    defer base.deinit();
    const held = "const a = 1;";
    var first = try init(std.testing.allocator, &.{.{ .name = "a.zig", .bytes = held }}, &.{}, .{ .store = &base });
    first.deinit();
    try std.testing.expectEqual(1, base.entries.count());
    var project = try init(std.testing.allocator, &.{ .{ .name = "a.zig", .bytes = held }, .{ .name = "b.zig", .bytes = "const b = 2;" } }, &.{}, .{ .base = &base });
    defer project.deinit();
    // The held file is the base's own; the other is the project's, and the base holds no more.
    try std.testing.expectEqual(&base.entries.get(std.hash.Wyhash.hash(0, held)).?.items[0].file, project.sources[0].file);
    try std.testing.expect(project.sources[1].file != project.sources[0].file);
    try std.testing.expectEqual(1, base.entries.count());
}
