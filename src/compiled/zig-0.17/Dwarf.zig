//! The DWARF Zig 0.17's self-hosted x86_64 backend writes into an ELF binary, read as untrusted
//! input: the debugging entries glint asks about (declarations, their instances, types, members,
//! locals, parameters, inlined calls) and the line programs' file tables that name their files.
//! Keyed by std.dwarf's constants, Zig's own extensions among them (`ZIG_parent`,
//! `ZIG_comptime_value`, `ZIG_decl_line_relative`): a Zig release changes what this reads only
//! where std.dwarf does, and a reader for it is a directory of its own beside this one. Every
//! count and offset is checked against the bytes it reads; a file that breaks one is refused
//! whole. Lexical blocks are read through: an entry's parent is its nearest entry kept. Each
//! scope a local may be declared in (a function's code, an inlined call's, a lexical block) is
//! kept apart with its addresses (`blocks`), and an entry names its innermost one: with a unit's
//! line program (`rows`), the source positions a local's own code holds.
const std = @import("std");
const aegis = @import("aegis");
const Tag = std.dwarf.TAG;
const Attribute = std.dwarf.AT;
const Form = std.dwarf.FORM;
const Dwarf = @This();

/// The sections' bytes, owned: names point into them.
sections: Sections,
/// The entries kept, in the order of their offsets in `.debug_info`.
entries: std.MultiArrayList(Entry),
/// Each entry's offset in `.debug_info`, ascending, in order with `entries`: a reference's target
/// is found by it (`at`).
offsets: []const u32,
/// Private: for each `stride` bytes of `.debug_info`, the first entry at or past their start, and
/// after the last, the count: `at` searches the few entries between two of them, not every one.
starts: []const u32,
/// Each compilation unit, in order.
units: []const Unit,
/// Each scope a local may be declared in, by index (`Entry.block`): a function's code, an inlined
/// call's or a lexical block's, with the addresses of its code.
blocks: std.MultiArrayList(Block),
/// How many entries named their line relative to another (`ZIG_decl_line_relative`) or their
/// call's (`ZIG_call_line_relative`): read as offsets from that entry's line (`relative`).
relative_lines: usize,
/// Zig's incremental linker wrote it: a line it states is the declaration's when it was last
/// written, and a declaration an update took out may keep its entry (`Lines.follow`).
incremental: bool,

/// `NotX86_64` is an ELF of another machine: its relocations are none this reader applies, so its
/// entries would be read with every offset between sections left at zero.
pub const Error = error{ InvalidDebugInfo, NotElf64, NotX86_64, CompressedSection, MissingSection, OutOfMemory };

/// What an entry is, as glint reads it.
pub const Kind = enum(u8) {
    unit,
    module,
    subprogram,
    parameter,
    variable,
    constant,
    comptime_value,
    member,
    structure,
    @"union",
    enumeration,
    enumerator,
    variant_part,
    variant,
    pointer,
    @"const",
    @"volatile",
    typedef,
    array,
    base,
    subroutine,
    inlined,
    /// A declaration whose value is another's: a type alias, a function or namespace alias,
    /// an import (`const std = @import("std")`).
    imported,

    fn of(tag: u64) ?Kind {
        return switch (tag) {
            Tag.compile_unit => .unit,
            Tag.module => .module,
            Tag.subprogram => .subprogram,
            Tag.formal_parameter => .parameter,
            Tag.variable => .variable,
            Tag.constant => .constant,
            Tag.ZIG_comptime_value => .comptime_value,
            Tag.member => .member,
            Tag.structure_type => .structure,
            Tag.union_type => .@"union",
            Tag.enumeration_type => .enumeration,
            Tag.enumerator => .enumerator,
            Tag.variant_part => .variant_part,
            Tag.variant => .variant,
            Tag.pointer_type => .pointer,
            Tag.const_type => .@"const",
            Tag.volatile_type => .@"volatile",
            Tag.typedef => .typedef,
            Tag.array_type => .array,
            // A type with no layout to state: `anyopaque`, `void`, `noreturn`, `type`, and the
            // `anytype` a generic function's own entry returns.
            Tag.base_type, Tag.unspecified_type => .base,
            Tag.subroutine_type => .subroutine,
            Tag.inlined_subroutine => .inlined,
            Tag.imported_declaration => .imported,
            else => null,
        };
    }
};

/// No entry: a reference, a parent or a line that is absent.
pub const none = std.math.maxInt(u32);

/// One entry kept. A reference is the target's offset in `.debug_info` (`at` finds its index);
/// a line or column is 1-based, 0 where absent; a file is an index into its unit's `files`.
pub const Entry = struct {
    kind: Kind,
    /// The nearest kept entry enclosing it, by index; `none` for a unit.
    parent: u32,
    unit: u32,
    name: []const u8,
    type: u32 = none,
    /// The container that declares it (`ZIG_parent`).
    zig_parent: u32 = none,
    abstract_origin: u32 = none,
    specification: u32 = none,
    file: u32 = none,
    line: u32 = 0,
    column: u32 = 0,
    call_line: u32 = 0,
    call_column: u32 = 0,
    /// The entry its line is relative to (`ZIG_relative_decl`), where it states one.
    relative_decl: u32 = none,
    /// It has machine code: a function instance compiled (`low_pc`).
    code: bool = false,
    /// A parameter whose value is fixed at compile time (`const_expr`).
    comptime_known: bool = false,
    /// The value it is fixed to (`const_value`): a comptime parameter's, an enumerator's, as an
    /// integer of at most 8 bytes, little-endian as the targets glint compiles for; null where
    /// it states none or a wider one.
    const_value: ?u64 = null,
    /// A declaration, defined elsewhere (`declaration`).
    declaration: bool = false,
    /// The innermost scope enclosing it (`blocks`), by index; `none` outside every function.
    block: u32 = none,
};

/// A scope a local may be declared in: its code's addresses, `low` to `high` (both 0 where it
/// states none, or states them other than as a pair), and the scope enclosing it.
pub const Block = struct {
    kind: Scope,
    low: u64,
    high: u64,
    /// The enclosing block, by index; `none` for a function's own.
    parent: u32,
    unit: u32,
    /// The entry whose code it is, by index; a lexical block is no entry kept, and holds the
    /// index the next one takes.
    entry: u32,

    pub const Scope = enum { function, inlined, lexical };

    fn kindOf(tag: u64) ?Scope {
        return switch (tag) {
            Tag.subprogram => .function,
            Tag.inlined_subroutine => .inlined,
            Tag.lexical_block => .lexical,
            else => null,
        };
    }
};

/// One row of a line program: the source position of the code at `address`. `file` indexes the
/// `files` of `unit`, which is not the program's own for code inlined from another module where an
/// incremental build wrote it; `line` and `column` are 1-based, 0 where the program states none.
pub const Row = struct { address: u64, unit: u32, file: u32, line: u32, column: u32 };

pub const Unit = struct {
    /// The unit's entry, by index.
    entry: u32,
    /// The files its entries name (`decl_file`, `call_file`), by index: a directory joined to a
    /// name, as its line program writes them.
    files: []const []const u8,
    /// Its line program's offset in `.debug_line`, where it names one.
    line_program: ?u64 = null,
};

/// The DWARF sections the reader keeps, owned, by name.
pub const Sections = struct {
    info: []const u8,
    abbrev: []const u8,
    str: []const u8,
    line: []const u8,
    line_str: []const u8,
    /// The tables an entry's name (`strx`) and address (`addrx`) index, as the incremental
    /// linker writes them; empty where the binary has none.
    str_offsets: []const u8,
    addr: []const u8,
};

/// The DWARF of the ELF binary `bytes`, the caller's input read whole (glint's input seam reads
/// the file; this parses it). `gpa` holds everything the result names, copied out of `bytes`
/// and freed by `deinit`: `bytes` may go once this returns.
pub fn parse(gpa: std.mem.Allocator, bytes: []const u8) Error!Dwarf {
    var sections = try readSections(gpa, bytes);
    errdefer freeSections(gpa, &sections);
    var dwarf: Dwarf = .{ .sections = sections, .entries = .empty, .offsets = &.{}, .starts = &.{}, .units = &.{}, .blocks = .empty, .relative_lines = 0, .incremental = false };
    errdefer dwarf.entries.deinit(gpa);
    errdefer dwarf.blocks.deinit(gpa);
    errdefer gpa.free(dwarf.offsets);
    errdefer gpa.free(dwarf.starts);
    try dwarf.decode(gpa);
    return dwarf;
}

pub fn deinit(dwarf: *Dwarf, gpa: std.mem.Allocator) void {
    for (dwarf.units) |unit| {
        for (unit.files) |file_path| gpa.free(file_path);
        gpa.free(unit.files);
    }
    gpa.free(dwarf.units);
    gpa.free(dwarf.offsets);
    gpa.free(dwarf.starts);
    dwarf.entries.deinit(gpa);
    dwarf.blocks.deinit(gpa);
    freeSections(gpa, &dwarf.sections);
}

/// The index of the entry at `offset` in `.debug_info`, or null where none kept is there.
pub fn at(dwarf: *const Dwarf, offset: u32) ?u32 {
    const span = offset / stride;
    if (offset == none or span + 1 >= dwarf.starts.len) return null;
    for (dwarf.starts[span]..dwarf.starts[span + 1]) |index| {
        if (dwarf.offsets[index] == offset) return @intCast(index); // safe: offsets has one per entry, and entries are counted in u32
    }
    return null;
}

/// The bytes of `.debug_info` one of `starts` covers: a handful of entries.
const stride = 64;

/// `starts` for `offsets`, ascending, in a `.debug_info` of `length` bytes.
fn startsOf(gpa: std.mem.Allocator, offsets: []const u32, length: usize) error{OutOfMemory}![]const u32 {
    const starts = try gpa.alloc(u32, length / stride + 2);
    var index: u32 = 0;
    for (starts, 0..) |*start, span| {
        while (index < offsets.len and offsets[index] < span * stride) index += 1;
        start.* = index;
    }
    return starts;
}

test "a type DWARF gives no layout is a base type, read by its name as one with a layout is" {
    try std.testing.expectEqual(Kind.base, Kind.of(Tag.unspecified_type).?);
    try std.testing.expectEqual(Kind.base, Kind.of(Tag.base_type).?);
}

test "an entry is found by its offset alone, wherever its bytes fall" {
    const offsets = [_]u32{ 0, 11, 63, 64, 65, 300, 383 };
    const starts = try startsOf(std.testing.allocator, &offsets, 384);
    defer std.testing.allocator.free(starts);
    var dwarf: Dwarf = undefined;
    dwarf.offsets = &offsets;
    dwarf.starts = starts;
    for (0..1024) |offset| {
        const want: ?u32 = if (std.mem.findScalar(u32, &offsets, @intCast(offset))) |index| @intCast(index) else null;
        try std.testing.expectEqual(want, dwarf.at(@intCast(offset)));
    }
    try std.testing.expectEqual(null, dwarf.at(none));
}

/// The path of the file an entry of `unit` names by `index`, or null where its table has none.
pub fn path(dwarf: *const Dwarf, unit: u32, index: u32) ?[]const u8 {
    if (unit >= dwarf.units.len) return null;
    const files = dwarf.units[unit].files;
    return if (index < files.len and files[index].len != 0) files[index] else null;
}

// --- ELF ---------------------------------------------------------------------------------------

const section_compressed = 0x800;

fn readSections(gpa: std.mem.Allocator, bytes: []const u8) Error!Sections {
    if (bytes.len < 64) return error.NotElf64;
    const header = bytes[0..64];
    if (!std.mem.eql(u8, header[0..4], "\x7fELF") or header[4] != 2 or header[5] != 1) return error.NotElf64;
    if (std.mem.readInt(u16, header[0x12..0x14], .little) != @backingInt(std.elf.EM.X86_64)) return error.NotX86_64;
    const shoff = std.mem.readInt(u64, header[0x28..0x30], .little);
    const shentsize = std.mem.readInt(u16, header[0x3a..0x3c], .little);
    const shnum = std.mem.readInt(u16, header[0x3c..0x3e], .little);
    const shstrndx = std.mem.readInt(u16, header[0x3e..0x40], .little);
    if (shentsize < 64 or shnum == 0 or shstrndx >= shnum) return error.InvalidDebugInfo;
    const table_len = std.math.mul(u64, shentsize, shnum) catch return error.InvalidDebugInfo;
    if (shoff > bytes.len or table_len > bytes.len - shoff) return error.InvalidDebugInfo;
    const table = bytes[@intCast(shoff)..][0..@intCast(table_len)]; // safe: within bytes, checked above
    const names = try sectionIn(bytes, table, shentsize, shstrndx);
    const wanted = [_][]const u8{ ".debug_info", ".debug_abbrev", ".debug_str", ".debug_line", ".debug_line_str", ".debug_str_offsets", ".debug_addr" };
    var found: [wanted.len]?[]u8 = @splat(null);
    var found_at: [wanted.len]u16 = undefined;
    errdefer for (found) |held| if (held) |b| gpa.free(b);
    for (0..shnum) |index| {
        const entry = table[index * shentsize ..][0..64];
        const name_offset = std.mem.readInt(u32, entry[0..4], .little);
        if (name_offset >= names.len) return error.InvalidDebugInfo;
        const name = std.mem.sliceTo(names[name_offset..], 0);
        for (wanted, &found, &found_at) |want, *slot, *slot_at| {
            if (!std.mem.eql(u8, name, want)) continue;
            if (slot.* != null) return error.InvalidDebugInfo;
            slot.* = try gpa.dupe(u8, try sectionIn(bytes, table, shentsize, @intCast(index))); // safe: below shnum, a u16
            slot_at.* = @intCast(index); // safe: below shnum, a u16
        }
    }
    // A relocatable object (`build-obj`) leaves the offsets its DWARF names between sections (a
    // unit's line program, a string) to its relocations: the bytes hold zero, as Zig's
    // self-hosted backend writes them. A linked binary has none to apply.
    for (0..shnum) |index| {
        const entry = table[index * shentsize ..][0..64];
        if (std.mem.readInt(u32, entry[4..8], .little) != section_rela) continue;
        const target = std.mem.readInt(u32, entry[44..48], .little);
        const symbols = std.mem.readInt(u32, entry[40..44], .little);
        for ([_]usize{ 0, 3, 5, 6 }) |slot| {
            const section = found[slot] orelse continue;
            if (target != found_at[slot]) continue;
            if (symbols >= shnum) return error.InvalidDebugInfo;
            const rela = try sectionIn(bytes, table, shentsize, @intCast(index)); // safe: below shnum, a u16
            const symtab = try sectionIn(bytes, table, shentsize, @intCast(symbols)); // safe: below shnum, checked above
            try relocate(section, rela, symtab);
        }
    }
    const info = found[0] orelse return error.MissingSection;
    const abbrev = found[1] orelse return error.MissingSection;
    const line = found[3] orelse return error.MissingSection;
    return .{ .info = info, .abbrev = abbrev, .str = found[2] orelse &.{}, .line = line, .line_str = found[4] orelse &.{}, .str_offsets = found[5] orelse &.{}, .addr = found[6] orelse &.{} };
}

const section_rela = 4;
const rela_size = 24;
const symbol_size = 24;
const r_x86_64_64 = 1;
const r_x86_64_32 = 10;
const r_x86_64_32s = 11;

/// Applies `rela`'s relocations to `bytes`, each the symbol's value (in `symtab`) plus its
/// addend, written at its offset: x86_64's absolute 64-bit, 32-bit and signed 32-bit ones, the
/// kinds the DWARF's offsets and addresses take. Another kind relocates nothing this reads (a
/// location expression's code address) and is left. A relocation out of `bytes`, of a symbol
/// `symtab` lacks, or whose value does not fit its width refuses the file.
fn relocate(bytes: []u8, rela: []const u8, symtab: []const u8) Error!void {
    if (rela.len % rela_size != 0 or symtab.len % symbol_size != 0) return error.InvalidDebugInfo;
    var next: usize = 0;
    while (next < rela.len) : (next += rela_size) {
        const offset = std.mem.readInt(u64, rela[next..][0..8], .little);
        const info = std.mem.readInt(u64, rela[next + 8 ..][0..8], .little);
        const addend = std.mem.readInt(i64, rela[next + 16 ..][0..8], .little);
        const kind: u32 = @truncate(info); // safe: an ELF64 relocation's type is its info's low 32 bits
        const width: usize = switch (kind) {
            r_x86_64_64 => 8,
            r_x86_64_32, r_x86_64_32s => 4,
            else => continue,
        };
        const symbol = info >> 32;
        if (symbol >= symtab.len / symbol_size) return error.InvalidDebugInfo;
        if (offset > bytes.len or width > bytes.len - offset) return error.InvalidDebugInfo;
        const value_at = @as(usize, @intCast(symbol)) * symbol_size + 8; // safe: below the table's length, checked above
        const symbol_value = std.mem.readInt(u64, symtab[value_at..][0..8], .little);
        const value = @as(i128, symbol_value) + addend;
        const place = bytes[@intCast(offset)..][0..width]; // safe: within bytes, checked above
        switch (kind) {
            r_x86_64_64 => std.mem.writeInt(u64, place[0..8], std.math.cast(u64, value) orelse return error.InvalidDebugInfo, .little),
            r_x86_64_32 => std.mem.writeInt(u32, place[0..4], std.math.cast(u32, value) orelse return error.InvalidDebugInfo, .little),
            else => std.mem.writeInt(i32, place[0..4], std.math.cast(i32, value) orelse return error.InvalidDebugInfo, .little),
        }
    }
}

test "a relocatable object's offsets are its relocations' symbol values plus addends" {
    var bytes: [12]u8 = @splat(0);
    // Symbol 1's value is 0x10: a section symbol's is 0, a function's its offset.
    var symtab: [2 * symbol_size]u8 = @splat(0);
    std.mem.writeInt(u64, symtab[symbol_size + 8 ..][0..8], 0x10, .little);
    var rela: [2 * rela_size]u8 = @splat(0);
    // A 32-bit offset at 0 to symbol 0 plus 0x31 (a line string), a 64-bit address at 4 to symbol 1 plus 2.
    std.mem.writeInt(u64, rela[8..16], r_x86_64_32, .little);
    std.mem.writeInt(i64, rela[16..24], 0x31, .little);
    std.mem.writeInt(u64, rela[rela_size..][0..8], 4, .little);
    std.mem.writeInt(u64, rela[rela_size + 8 ..][0..8], (1 << 32) | r_x86_64_64, .little);
    std.mem.writeInt(i64, rela[rela_size + 16 ..][0..8], 2, .little);
    try relocate(&bytes, &rela, &symtab);
    try std.testing.expectEqual(@as(u32, 0x31), std.mem.readInt(u32, bytes[0..4], .little));
    try std.testing.expectEqual(@as(u64, 0x12), std.mem.readInt(u64, bytes[4..12], .little));
    // One past the bytes, or of a symbol the table lacks, refuses the file.
    std.mem.writeInt(u64, rela[0..8], 9, .little);
    try std.testing.expectError(error.InvalidDebugInfo, relocate(&bytes, &rela, &symtab));
    std.mem.writeInt(u64, rela[0..8], 0, .little);
    std.mem.writeInt(u64, rela[8..16], (2 << 32) | r_x86_64_32, .little);
    try std.testing.expectError(error.InvalidDebugInfo, relocate(&bytes, &rela, &symtab));
}

/// The bytes of section `index` of `table`, within `bytes`.
fn sectionIn(bytes: []const u8, table: []const u8, shentsize: u16, index: u16) Error![]const u8 {
    const entry = table[@as(usize, index) * shentsize ..][0..64];
    const flags = std.mem.readInt(u64, entry[8..16], .little);
    if (flags & section_compressed != 0) return error.CompressedSection;
    const offset = std.mem.readInt(u64, entry[24..32], .little);
    const size = std.mem.readInt(u64, entry[32..40], .little);
    if (offset > bytes.len or size > bytes.len - offset) return error.InvalidDebugInfo;
    return bytes[@intCast(offset)..][0..@intCast(size)]; // safe: within bytes, checked above
}

fn freeSections(gpa: std.mem.Allocator, sections: *Sections) void {
    gpa.free(sections.info);
    gpa.free(sections.abbrev);
    gpa.free(sections.str);
    gpa.free(sections.line);
    gpa.free(sections.line_str);
    gpa.free(sections.str_offsets);
    gpa.free(sections.addr);
}

// --- bytes -------------------------------------------------------------------------------------

/// A cursor over one section's bytes; every read checks what is left.
const Cursor = struct {
    bytes: []const u8,
    at: usize,

    fn byte(c: *Cursor) error{InvalidDebugInfo}!u8 {
        if (c.at >= c.bytes.len) return error.InvalidDebugInfo;
        defer c.at += 1;
        return c.bytes[c.at];
    }

    fn fixed(c: *Cursor, comptime T: type) error{InvalidDebugInfo}!T {
        const n = @divExact(@bitSizeOf(T), 8);
        if (c.bytes.len - c.at < n) return error.InvalidDebugInfo;
        defer c.at += n;
        return std.mem.readInt(T, c.bytes[c.at..][0..n], .little);
    }

    fn sized(c: *Cursor, n: u8) error{InvalidDebugInfo}!u64 {
        return switch (n) {
            1 => try c.byte(),
            2 => try c.fixed(u16),
            3 => try c.fixed(u24),
            4 => try c.fixed(u32),
            8 => try c.fixed(u64),
            else => error.InvalidDebugInfo,
        };
    }

    fn skip(c: *Cursor, n: u64) error{InvalidDebugInfo}!void {
        if (n > c.bytes.len - c.at) return error.InvalidDebugInfo;
        c.at += @intCast(n); // safe: at most what is left, checked above
    }

    fn uleb(c: *Cursor) error{InvalidDebugInfo}!u64 {
        var result: u64 = 0;
        var shift: u7 = 0;
        while (true) {
            const b = try c.byte();
            if (shift < 64) result |= @as(u64, b & 0x7f) << @intCast(shift); // safe: below 64
            if (b & 0x80 == 0) return result;
            shift += 7;
            if (shift > 70) return error.InvalidDebugInfo;
        }
    }

    fn sleb(c: *Cursor) error{InvalidDebugInfo}!i64 {
        var result: i64 = 0;
        var shift: u7 = 0;
        while (true) {
            const b = try c.byte();
            if (shift < 64) result |= @as(i64, b & 0x7f) << @intCast(shift); // safe: below 64
            shift += 7;
            if (b & 0x80 == 0) {
                if (shift < 64 and b & 0x40 != 0) result |= @as(i64, -1) << @intCast(shift); // safe: below 64
                return result;
            }
            if (shift > 70) return error.InvalidDebugInfo;
        }
    }

    fn cString(c: *Cursor) error{InvalidDebugInfo}![]const u8 {
        const end = std.mem.findScalarPos(u8, c.bytes, c.at, 0) orelse return error.InvalidDebugInfo;
        defer c.at = end + 1;
        return c.bytes[c.at..end];
    }
};

fn stringAt(bytes: []const u8, offset: u64) error{InvalidDebugInfo}![]const u8 {
    if (offset >= bytes.len) return error.InvalidDebugInfo;
    const start: usize = @intCast(offset); // safe: below the section's length, checked above
    const end = std.mem.findScalarPos(u8, bytes, start, 0) orelse return error.InvalidDebugInfo;
    return bytes[start..end];
}

// --- abbreviations -----------------------------------------------------------------------------

const Spec = struct { attribute: u64, form: u64, implicit: i64 };
const Abbrev = struct { tag: u64, children: bool, specs: []const Spec };
const Table = std.AutoHashMapUnmanaged(u64, Abbrev);

/// Caps on what one file may declare: past them it is refused, never read on.
const max_specs = 256;
const max_files = 1 << 20;

fn readTable(arena: std.mem.Allocator, abbrev: []const u8, offset: u64) Error!Table {
    if (offset >= abbrev.len) return error.InvalidDebugInfo;
    var c: Cursor = .{ .bytes = abbrev, .at = @intCast(offset) }; // safe: below the section's length
    var table: Table = .empty;
    while (true) {
        const code = try c.uleb();
        if (code == 0) return table;
        const tag = try c.uleb();
        const children = try c.byte();
        var specs: std.ArrayList(Spec) = .empty;
        while (true) {
            const attribute = try c.uleb();
            const form = try c.uleb();
            const implicit: i64 = if (form == Form.implicit_const) try c.sleb() else 0;
            if (attribute == 0 and form == 0) break;
            if (specs.items.len == max_specs) return error.InvalidDebugInfo;
            try specs.append(arena, .{ .attribute = attribute, .form = form, .implicit = implicit });
        }
        try table.put(arena, code, .{ .tag = tag, .children = children != 0, .specs = specs.items });
    }
}

// --- entries -----------------------------------------------------------------------------------

const Value = union(enum) { none, unsigned: u64, signed: i64, reference: u64, string: []const u8, flag: bool, block: []const u8 };

const Format = struct {
    offset_size: u8,
    address_size: u8,
    unit_start: u64,
    version: u16,
    /// Where the unit's own part of `.debug_str_offsets` and of `.debug_addr` starts, as its
    /// entry says (`unitBases`); null where it names none.
    str_offsets_base: ?u64 = null,
    addr_base: ?u64 = null,
};

fn readValue(d: *const Dwarf, c: *Cursor, form_in: u64, implicit: i64, format: Format) Error!Value {
    var form = form_in;
    var hops: u8 = 0;
    while (form == Form.indirect) : (hops += 1) {
        if (hops == 8) return error.InvalidDebugInfo;
        form = try c.uleb();
    }
    return switch (form) {
        Form.addr => .{ .unsigned = try c.sized(format.address_size) },
        Form.data1, Form.ref1, Form.flag, Form.strx1, Form.addrx1 => d.readPlain(form, try c.byte(), format),
        Form.data2, Form.ref2, Form.strx2, Form.addrx2 => d.readPlain(form, try c.fixed(u16), format),
        Form.strx3, Form.addrx3 => d.readPlain(form, try c.fixed(u24), format),
        Form.data4, Form.ref4, Form.ref_sup4, Form.strx4, Form.addrx4 => d.readPlain(form, try c.fixed(u32), format),
        Form.data8, Form.ref8, Form.ref_sig8, Form.ref_sup8 => d.readPlain(form, try c.fixed(u64), format),
        Form.data16 => blk: {
            try c.skip(16);
            break :blk .none;
        },
        Form.udata, Form.ref_udata, Form.strx, Form.addrx, Form.loclistx, Form.rnglistx => d.readPlain(form, try c.uleb(), format),
        Form.sdata => .{ .signed = try c.sleb() },
        Form.implicit_const => .{ .signed = implicit },
        Form.flag_present => .{ .flag = true },
        Form.string => .{ .string = try c.cString() },
        Form.strp => .{ .string = try stringAt(d.sections.str, try c.sized(format.offset_size)) },
        Form.line_strp => .{ .string = try stringAt(d.sections.line_str, try c.sized(format.offset_size)) },
        Form.ref_addr => .{ .reference = try c.sized(if (format.version <= 2) format.address_size else format.offset_size) },
        Form.sec_offset, Form.strp_sup, Form.GNU_strp_alt, Form.GNU_ref_alt => .{ .unsigned = try c.sized(format.offset_size) },
        Form.block1 => skipBlock(c, try c.byte()),
        Form.block2 => skipBlock(c, try c.fixed(u16)),
        Form.block4 => skipBlock(c, try c.fixed(u32)),
        Form.block, Form.exprloc => skipBlock(c, try c.uleb()),
        else => error.InvalidDebugInfo,
    };
}

fn readPlain(d: *const Dwarf, form: u64, raw: u64, format: Format) Error!Value {
    return switch (form) {
        Form.ref1, Form.ref2, Form.ref4, Form.ref8, Form.ref_udata => .{ .reference = format.unit_start +% raw },
        Form.flag => .{ .flag = raw != 0 },
        // An index into the unit's part of a table; a unit that names no part states nothing by it.
        Form.strx, Form.strx1, Form.strx2, Form.strx3, Form.strx4 => if (format.str_offsets_base) |base|
            .{ .string = try stringAt(d.sections.str, try indexed(d.sections.str_offsets, base, raw, format.offset_size)) }
        else
            .none,
        Form.addrx, Form.addrx1, Form.addrx2, Form.addrx3, Form.addrx4 => if (format.addr_base) |base|
            .{ .unsigned = try indexed(d.sections.addr, base, raw, format.address_size) }
        else
            .none,
        // What another file holds is not read.
        Form.ref_sig8, Form.ref_sup4, Form.ref_sup8 => .none,
        else => .{ .unsigned = raw },
    };
}

/// The value of `size` bytes at `index` of the part of `table` that starts at `base`.
fn indexed(table: []const u8, base: u64, index: u64, size: u8) error{InvalidDebugInfo}!u64 {
    const start = std.math.add(u64, base, std.math.mul(u64, index, size) catch return error.InvalidDebugInfo) catch return error.InvalidDebugInfo;
    if (start > table.len) return error.InvalidDebugInfo;
    var c: Cursor = .{ .bytes = table, .at = @intCast(start) }; // safe: at most the table's length, checked above
    return c.sized(size);
}

/// Where the unit's parts of the indexed tables start, from its entry at `c`: read before the
/// entry's other attributes, whose names may be in them, wherever it lists them.
fn unitBases(d: *const Dwarf, c: Cursor, specs: []const Spec, format: *Format) Error!void {
    var ahead = c;
    var str_offsets_base: ?u64 = null;
    var addr_base: ?u64 = null;
    for (specs) |spec| {
        const value = try d.readValue(&ahead, spec.form, spec.implicit, format.*);
        if (value != .unsigned) continue;
        switch (spec.attribute) {
            Attribute.str_offsets_base => str_offsets_base = value.unsigned,
            Attribute.addr_base => addr_base = value.unsigned,
            else => {},
        }
    }
    format.str_offsets_base = str_offsets_base;
    format.addr_base = addr_base;
}

/// A block's bytes, as the section holds them.
fn skipBlock(c: *Cursor, n: u64) error{InvalidDebugInfo}!Value {
    const start = c.at;
    try c.skip(n);
    return .{ .block = c.bytes[start..c.at] };
}

fn offset32(value: u64) error{InvalidDebugInfo}!u32 {
    return aegis.int.narrow(u32, value) orelse return error.InvalidDebugInfo;
}

fn small(value: Value) error{InvalidDebugInfo}!u32 {
    return switch (value) {
        .unsigned => |v| aegis.int.narrow(u32, v) orelse error.InvalidDebugInfo,
        .signed => |v| if (v < 0) error.InvalidDebugInfo else aegis.int.narrow(u32, @as(u64, @intCast(v))) orelse error.InvalidDebugInfo, // safe: not negative, checked
        else => 0,
    };
}

/// What one entry's attributes say beyond the entry itself: a line relative to another's, and,
/// for a unit, its line program and directory.
const Read = struct {
    line_relative: ?i64 = null,
    call_relative: ?i64 = null,
    stmt_list: ?u64 = null,
    unit_dir: ?[]const u8 = null,
    low_pc: ?u64 = null,
    high_pc: ?u64 = null,
    /// Its `high_pc` is an offset from `low_pc` (a constant's form), not an address.
    high_offset: bool = false,

    /// Reads a scope's address attribute: `low_pc`, and `high_pc` as an address or as an offset
    /// from it.
    fn pc(read: *Read, attribute_name: u64, form: u64, value: Value) void {
        if (value != .unsigned) return;
        const address = switch (form) {
            Form.addr, Form.addrx, Form.addrx1, Form.addrx2, Form.addrx3, Form.addrx4 => true,
            Form.data1, Form.data2, Form.data4, Form.data8, Form.udata => false,
            else => return,
        };
        switch (attribute_name) {
            Attribute.low_pc => if (address) {
                read.low_pc = value.unsigned;
            },
            Attribute.high_pc => {
                read.high_pc = value.unsigned;
                read.high_offset = !address;
            },
            else => {},
        }
    }

    /// The scope's addresses, `low` to `high`; both 0 where it states no pair, or a pair that
    /// ends before it starts.
    fn range(read: *const Read) [2]u64 {
        const low = read.low_pc orelse return .{ 0, 0 };
        const stated = read.high_pc orelse return .{ 0, 0 };
        const high = if (read.high_offset) std.math.add(u64, low, stated) catch return .{ 0, 0 } else stated;
        if (high < low) return .{ 0, 0 };
        return .{ low, high };
    }

    /// Reads one attribute of an entry of `kind` into `entry`, or into `read`.
    fn attribute(read: *Read, entry: *Entry, kind: Kind, attribute_name: u64, value: Value) Error!void {
        switch (attribute_name) {
            Attribute.name => if (value == .string) {
                entry.name = value.string;
            },
            Attribute.type => if (value == .reference) {
                entry.type = try offset32(value.reference);
            },
            // What an imported declaration names (`const Log = @Tuple(...)`'s tuple, a module's
            // root), held where a typed entry holds its type.
            Attribute.import => if (kind == .imported and value == .reference) {
                entry.type = try offset32(value.reference);
            },
            Attribute.ZIG_parent => if (value == .reference) {
                entry.zig_parent = try offset32(value.reference);
            },
            Attribute.abstract_origin => if (value == .reference) {
                entry.abstract_origin = try offset32(value.reference);
            },
            Attribute.specification => if (value == .reference) {
                entry.specification = try offset32(value.reference);
            },
            Attribute.ZIG_relative_decl => if (value == .reference) {
                entry.relative_decl = try offset32(value.reference);
            },
            Attribute.decl_file => entry.file = if (value == .unsigned) try small(value) else none,
            Attribute.decl_line => entry.line = try small(value),
            Attribute.decl_column => entry.column = try small(value),
            Attribute.call_line => entry.call_line = try small(value),
            Attribute.call_column => entry.call_column = try small(value),
            Attribute.ZIG_decl_line_relative => read.line_relative = signedOf(value),
            Attribute.ZIG_call_line_relative => read.call_relative = signedOf(value),
            Attribute.low_pc => entry.code = value != .none,
            Attribute.const_expr => entry.comptime_known = value == .flag and value.flag,
            Attribute.const_value => entry.const_value = switch (value) {
                .unsigned => |v| v,
                .signed => |v| @bitCast(v),
                .block => |bytes| if (bytes.len <= 8) blk: {
                    var raw: [8]u8 = @splat(0);
                    @memcpy(raw[0..bytes.len], bytes);
                    break :blk std.mem.readInt(u64, &raw, .little);
                } else null,
                else => null,
            },
            Attribute.declaration => entry.declaration = value == .flag and value.flag,
            Attribute.stmt_list => if (kind == .unit and value == .unsigned) {
                read.stmt_list = value.unsigned;
            },
            Attribute.comp_dir => if (kind == .unit and value == .string) {
                read.unit_dir = value.string;
            },
            else => {},
        }
    }
};

/// A unit's header, read from its start: its format, where it ends and its abbreviations' table.
/// Null for the space the incremental linker keeps between units for them to grow into: a
/// length and the version 0, which no DWARF has. `c` is then past it.
fn unitHeader(c: *Cursor) Error!?struct { format: Format, end: usize, abbrev_offset: u64 } {
    const info_len = c.bytes.len;
    const unit_start = c.at;
    var length: u64 = try c.fixed(u32);
    var offset_size: u8 = 4;
    if (length == 0xffff_ffff) {
        length = try c.fixed(u64);
        offset_size = 8;
    }
    if (length > info_len - c.at) return error.InvalidDebugInfo;
    const end = c.at + @as(usize, @intCast(length)); // safe: at most what is left, checked above
    const version = try c.fixed(u16);
    if (version == 0) {
        if (c.at > end) return error.InvalidDebugInfo;
        c.at = end;
        return null;
    }
    var address_size: u8 = undefined;
    var abbrev_offset: u64 = undefined;
    if (version >= 5) {
        const unit_type = try c.byte();
        address_size = try c.byte();
        abbrev_offset = try c.sized(offset_size);
        switch (unit_type) {
            std.dwarf.UT.compile, std.dwarf.UT.partial => {},
            std.dwarf.UT.skeleton, std.dwarf.UT.split_compile => try c.skip(8),
            std.dwarf.UT.type, std.dwarf.UT.split_type => try c.skip(8 + @as(u64, offset_size)),
            else => return error.InvalidDebugInfo,
        }
    } else if (version >= 2) {
        abbrev_offset = try c.sized(offset_size);
        address_size = try c.byte();
    } else return error.InvalidDebugInfo;
    return .{ .format = .{ .offset_size = offset_size, .address_size = address_size, .unit_start = unit_start, .version = version }, .end = end, .abbrev_offset = abbrev_offset };
}

fn decode(d: *Dwarf, gpa: std.mem.Allocator) Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tables: std.AutoHashMapUnmanaged(u64, Table) = .empty;
    var offsets: std.ArrayList(u32) = .empty;
    errdefer offsets.deinit(gpa);
    var units: std.ArrayList(Unit) = .empty;
    errdefer {
        for (units.items) |unit| {
            for (unit.files) |p| gpa.free(p);
            gpa.free(unit.files);
        }
        units.deinit(gpa);
    }
    // Lines relative to another entry, resolved once every entry is read.
    var relative: std.ArrayList(struct { entry: u32, base: u32, delta: i64, call: bool }) = .empty;
    const info = d.sections.info;
    var c: Cursor = .{ .bytes = info, .at = 0 };
    if (info.len >= none) return error.InvalidDebugInfo;
    while (c.at < info.len) {
        const header = (try unitHeader(&c)) orelse {
            d.incremental = true;
            continue;
        };
        var format = header.format;
        const offset_size = format.offset_size;
        const unit_end = header.end;
        const abbrev_offset = header.abbrev_offset;
        const table = blk: {
            const got = try tables.getOrPut(arena, abbrev_offset);
            if (!got.found_existing) got.value_ptr.* = try readTable(arena, d.sections.abbrev, abbrev_offset);
            break :blk got.value_ptr.*;
        };
        const unit_index = aegis.int.narrow(u32, units.items.len) orelse return error.InvalidDebugInfo;
        // The kept entry enclosing each depth: `none` above the unit; and the innermost block.
        var stack: std.ArrayList(u32) = .empty;
        var block_stack: std.ArrayList(u32) = .empty;
        var unit_entry: u32 = none;
        var stmt_list: ?u64 = null;
        var unit_dir: []const u8 = "";
        var unit_c: Cursor = .{ .bytes = info[0..unit_end], .at = c.at };
        while (unit_c.at < unit_end) {
            const die_offset = try offset32(unit_c.at);
            const code = try unit_c.uleb();
            if (code == 0) {
                if (stack.items.len > 0) _ = stack.pop();
                if (block_stack.items.len > 0) _ = block_stack.pop();
                continue;
            }
            const abbrev = table.get(code) orelse return error.InvalidDebugInfo;
            const kind = Kind.of(abbrev.tag);
            var entry: Entry = .{ .kind = kind orelse .unit, .parent = if (stack.items.len > 0) stack.items[stack.items.len - 1] else none, .unit = unit_index, .name = "" };
            var read: Read = .{};
            const scope = Block.kindOf(abbrev.tag);
            if (entry.kind == .unit and unit_entry == none) try d.unitBases(unit_c, abbrev.specs, &format);
            for (abbrev.specs) |spec| {
                const value = try d.readValue(&unit_c, spec.form, spec.implicit, format);
                if (kind) |known| try read.attribute(&entry, known, spec.attribute, value);
                if (scope != null) read.pc(spec.attribute, spec.form, value);
            }
            const enclosing_block: u32 = if (block_stack.items.len > 0) block_stack.items[block_stack.items.len - 1] else none;
            entry.block = enclosing_block;
            var opened = enclosing_block;
            if (scope) |block_kind| {
                opened = aegis.int.narrow(u32, d.blocks.len) orelse return error.InvalidDebugInfo;
                const range = read.range();
                try d.blocks.append(gpa, .{ .kind = block_kind, .low = range[0], .high = range[1], .parent = enclosing_block, .unit = unit_index, .entry = aegis.int.narrow(u32, d.entries.len) orelse return error.InvalidDebugInfo });
            }
            if (entry.kind == .unit) {
                if (read.stmt_list) |list| stmt_list = list;
                if (read.unit_dir) |dir| unit_dir = dir;
            }
            const line_relative = read.line_relative;
            const call_relative = read.call_relative;
            var kept: u32 = none;
            if (kind) |_| {
                kept = aegis.int.narrow(u32, d.entries.len) orelse return error.InvalidDebugInfo;
                try d.entries.append(gpa, entry);
                try offsets.append(gpa, die_offset);
                if (entry.kind == .unit) unit_entry = kept;
                if (line_relative) |delta| try relative.append(arena, .{ .entry = kept, .base = if (entry.relative_decl != none) entry.relative_decl else entry.zig_parent, .delta = delta, .call = false });
                if (call_relative) |delta| try relative.append(arena, .{ .entry = kept, .base = none, .delta = delta, .call = true });
            }
            if (abbrev.children) {
                // A kept entry encloses its children; one not kept (a lexical block) is read through.
                try stack.append(arena, if (kind != null) kept else entry.parent);
                try block_stack.append(arena, opened);
            }
        }
        c.at = unit_end;
        if (unit_entry == none) return error.InvalidDebugInfo;
        const files = if (stmt_list) |list| try readFiles(gpa, d.sections, list, offset_size, unit_dir) else try gpa.alloc([]const u8, 0);
        units.append(gpa, .{ .entry = unit_entry, .files = files, .line_program = stmt_list }) catch |err| {
            for (files) |p| gpa.free(p);
            gpa.free(files);
            return err;
        };
    }
    d.offsets = try offsets.toOwnedSlice(gpa);
    d.starts = try startsOf(gpa, d.offsets, info.len);
    d.units = try units.toOwnedSlice(gpa);
    const lines = d.entries.items(.line);
    const call_lines = d.entries.items(.call_line);
    // A call's line is relative to the function it is inlined into, whose line may itself be
    // relative: the declarations' first.
    for ([_]bool{ false, true }) |calls| for (relative.items) |r| {
        if (r.call != calls) continue;
        // A declaration's is relative to the one it names or its container.
        const base_line: i64 = if (r.call)
            lines[d.callerOf(r.entry) orelse continue]
        else if (d.at(r.base)) |b| lines[b] else 0;
        // One past every line an integer holds is stated as none, as any other past u32's max is.
        const line = base_line +| r.delta;
        if (line <= 0 or line > std.math.maxInt(u32)) continue;
        if (r.call) call_lines[r.entry] = @intCast(line) else lines[r.entry] = @intCast(line); // safe: between 1 and u32's max, checked above
        d.relative_lines += 1;
    };
}

/// The entry that states the line the function the inlined call `call` is in is declared at,
/// from which the call's line counts; null for a call in none, or in one that states none.
pub fn callerOf(d: *const Dwarf, call: u32) ?u32 {
    return d.declaring(enclosingFunction(d, d.entries.items(.parent)[call]) orelse return null);
}

/// The entry that states the line the function or inlined call `index` is declared at: itself,
/// or the function it is an instance of, which an instance of a generic function leaves it to.
/// Null where none does.
fn declaring(d: *const Dwarf, index: u32) ?u32 {
    const entries = d.entries.slice();
    var of = index;
    for (0..max_links) |_| {
        if (entries.items(.line)[of] != 0) return of;
        const specification = entries.items(.specification)[of];
        of = d.at(if (specification != none) specification else entries.items(.abstract_origin)[of]) orelse return null;
    }
    return null;
}

fn signedOf(value: Value) ?i64 {
    return switch (value) {
        .signed => |v| v,
        .unsigned => |v| if (v <= std.math.maxInt(i64)) @intCast(v) else null, // safe: at most i64's max, checked
        else => null,
    };
}

fn enclosingFunction(d: *const Dwarf, start: u32) ?u32 {
    const kinds = d.entries.items(.kind);
    const parents = d.entries.items(.parent);
    var index = start;
    var hops: usize = 0;
    while (index != none and hops < 4096) : (hops += 1) {
        if (kinds[index] == .subprogram or kinds[index] == .inlined) return index;
        index = parents[index];
    }
    return null;
}

// --- line programs' file tables ----------------------------------------------------------------

const LineContent = std.dwarf.LNCT;

/// The file table of the line program at `offset`: index 0 is the unit's own file from
/// DWARF 5, nothing before it.
fn readFiles(gpa: std.mem.Allocator, s: Sections, offset: u64, unit_offset_size: u8, comp_dir: []const u8) Error![]const []const u8 {
    _ = unit_offset_size;
    if (offset >= s.line.len) return error.InvalidDebugInfo;
    var c: Cursor = .{ .bytes = s.line, .at = @intCast(offset) }; // safe: below the section's length
    var length: u64 = try c.fixed(u32);
    var offset_size: u8 = 4;
    if (length == 0xffff_ffff) {
        length = try c.fixed(u64);
        offset_size = 8;
    }
    if (length > s.line.len - c.at) return error.InvalidDebugInfo;
    c.bytes = s.line[0 .. c.at + @as(usize, @intCast(length))]; // safe: at most what is left
    const version = try c.fixed(u16);
    var paths: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (paths.items) |p| gpa.free(p);
        paths.deinit(gpa);
    }
    if (version >= 5) {
        try c.skip(2); // address size, segment selector size
        _ = try c.sized(offset_size); // header length
        try c.skip(4); // minimum instruction length, maximum operations, default is_stmt, line base
        try c.skip(1); // line range
        const opcode_base = try c.byte();
        if (opcode_base == 0) return error.InvalidDebugInfo;
        try c.skip(opcode_base - 1);
        var directories: std.ArrayList([]const u8) = .empty;
        defer directories.deinit(gpa);
        try readEntries(gpa, s, &c, offset_size, &directories, null);
        try readEntries(gpa, s, &c, offset_size, &paths, directories.items);
    } else if (version >= 2) {
        _ = try c.sized(offset_size); // header length
        try c.skip(if (version >= 4) 5 else 4);
        const opcode_base = try c.byte();
        if (opcode_base == 0) return error.InvalidDebugInfo;
        try c.skip(opcode_base - 1);
        var directories: std.ArrayList([]const u8) = .empty;
        defer directories.deinit(gpa);
        try directories.append(gpa, comp_dir);
        while (true) {
            const dir = try c.cString();
            if (dir.len == 0) break;
            if (directories.items.len == max_files) return error.InvalidDebugInfo;
            try directories.append(gpa, dir);
        }
        // DWARF 4 counts its files from 1.
        try paths.append(gpa, try gpa.alloc(u8, 0));
        while (true) {
            const name = try c.cString();
            if (name.len == 0) break;
            const dir = try c.uleb();
            _ = try c.uleb();
            _ = try c.uleb();
            if (paths.items.len == max_files) return error.InvalidDebugInfo;
            const full = try joined(gpa, if (dir < directories.items.len) directories.items[@intCast(dir)] else "", name); // safe: below the list's length
            paths.append(gpa, full) catch |err| {
                gpa.free(full);
                return err;
            };
        }
    } else return error.InvalidDebugInfo;
    return paths.toOwnedSlice(gpa);
}

/// The rows of `unit`'s line program, by address (in a program's order where two share one):
/// each the source position of the code from its address on. A sequence's end states no
/// position and is no row. Empty where the unit names no program. A program that breaks its
/// header or an opcode's operands refuses the file, as any part of it would.
pub fn rows(d: *const Dwarf, gpa: std.mem.Allocator, unit: u32) Error![]Row {
    if (unit >= d.units.len) return gpa.alloc(Row, 0);
    const offset = d.units[unit].line_program orelse return gpa.alloc(Row, 0);
    const s = d.sections;
    if (offset >= s.line.len) return error.InvalidDebugInfo;
    var c: Cursor = .{ .bytes = s.line, .at = @intCast(offset) }; // safe: below the section's length
    var length: u64 = try c.fixed(u32);
    var offset_size: u8 = 4;
    if (length == 0xffff_ffff) {
        length = try c.fixed(u64);
        offset_size = 8;
    }
    if (length > s.line.len - c.at) return error.InvalidDebugInfo;
    c.bytes = s.line[0 .. c.at + @as(usize, @intCast(length))]; // safe: at most what is left
    const version = try c.fixed(u16);
    if (version < 2 or version > 5) return error.InvalidDebugInfo;
    if (version >= 5) try c.skip(2); // address size, segment selector size
    const header_length = try c.sized(offset_size);
    const program_start = std.math.add(usize, c.at, std.math.cast(usize, header_length) orelse return error.InvalidDebugInfo) catch return error.InvalidDebugInfo;
    if (program_start > c.bytes.len) return error.InvalidDebugInfo;
    const min_instruction = try c.byte();
    if (version >= 4) _ = try c.byte(); // maximum operations per instruction: 1 on x86_64
    _ = try c.byte(); // default is_stmt
    const line_base: i8 = @bitCast(try c.byte());
    const line_range = try c.byte();
    const opcode_base = try c.byte();
    if (line_range == 0 or opcode_base == 0) return error.InvalidDebugInfo;
    var lengths: [255]u8 = @splat(0);
    for (lengths[0 .. opcode_base - 1]) |*n| n.* = try c.byte();
    c.at = program_start;

    var out: std.ArrayList(Row) = .empty;
    errdefer out.deinit(gpa);
    const Registers = struct { unit: u32, address: u64 = 0, file: u64 = 1, line: i64 = 1, column: u64 = 0 };
    // The function an incremental build's sequence is of, once it names one.
    var of: ?Inlining = null;
    defer if (of) |*inlining| inlining.deinit(gpa);
    // DWARF 5 counts its files from 0, as `files` does; earlier versions from 1, which `files`
    // holds an empty name at 0 for.
    var r: Registers = .{ .unit = unit };
    const emit = struct {
        fn row(list: *std.ArrayList(Row), a: std.mem.Allocator, registers: Registers) Error!void {
            try list.append(a, .{
                .address = registers.address,
                .unit = registers.unit,
                .file = aegis.int.narrow(u32, registers.file) orelse none,
                .line = if (registers.line > 0) aegis.int.narrow(u32, @as(u64, @intCast(registers.line))) orelse 0 else 0, // safe: positive, checked
                .column = aegis.int.narrow(u32, registers.column) orelse 0,
            });
        }
    }.row;
    while (c.at < c.bytes.len) {
        const opcode = try c.byte();
        if (opcode >= opcode_base) {
            const adjusted = opcode - opcode_base;
            r.address +%= @as(u64, adjusted / line_range) * min_instruction;
            r.line = std.math.add(i64, r.line, @as(i64, line_base) + @as(i64, adjusted % line_range)) catch return error.InvalidDebugInfo;
            try emit(&out, gpa, if (of) |*inlining| try inlining.placed(gpa, r) orelse continue else r);
            continue;
        }
        switch (opcode) {
            0 => {
                const n = try c.uleb();
                if (n == 0 or n > c.bytes.len - c.at) return error.InvalidDebugInfo;
                const end = c.at + @as(usize, @intCast(n)); // safe: at most what is left, checked above
                const sub = try c.byte();
                switch (sub) {
                    std.dwarf.LNE.end_sequence => {
                        r = .{ .unit = unit };
                        if (of) |*inlining| inlining.deinit(gpa);
                        of = null;
                    },
                    std.dwarf.LNE.set_address => r.address = try c.sized(std.math.cast(u8, n - 1) orelse return error.InvalidDebugInfo),
                    // An incremental build states no file and no address, which move with the
                    // function's entry: it names that entry, and inside a sequence the functions
                    // whose code is inlined there (`Inlining`).
                    zig_set_decl => {
                        const entry = try c.sized(std.math.cast(u8, n - 1) orelse return error.InvalidDebugInfo);
                        if (of == null) {
                            of = .init(d, entry);
                            r.address = of.?.low;
                        } else try of.?.named.append(gpa, entry);
                    },
                    else => {},
                }
                c.at = end;
            },
            std.dwarf.LNS.copy => if (of) |*inlining| {
                if (try inlining.placed(gpa, r)) |row| try emit(&out, gpa, row);
            } else try emit(&out, gpa, r),
            std.dwarf.LNS.advance_pc => r.address +%= (try c.uleb()) *% min_instruction,
            std.dwarf.LNS.advance_line => r.line = std.math.add(i64, r.line, try c.sleb()) catch return error.InvalidDebugInfo,
            std.dwarf.LNS.set_file => r.file = try c.uleb(),
            std.dwarf.LNS.set_column => r.column = try c.uleb(),
            std.dwarf.LNS.const_add_pc => r.address +%= @as(u64, (255 - opcode_base) / line_range) * min_instruction,
            std.dwarf.LNS.fixed_advance_pc => r.address +%= try c.fixed(u16),
            else => for (0..lengths[opcode - 1]) |_| {
                _ = try c.uleb();
            },
        }
    }
    std.mem.sort(Row, out.items, {}, rowBefore);
    return out.toOwnedSlice(gpa);
}

/// The extended opcode of Zig's own linker that names a function by its entry's offset in
/// `.debug_info`, which an incremental build's line programs hold (std.dwarf names it nowhere).
const zig_set_decl = 0xec;

/// The functions an incremental build's sequence holds code of: the one it is of, and those
/// inlined into it. Each row's line counts from the declaration of the function whose code the
/// row is. The program names a function where code inlined from it begins, and where an inlined
/// call within it ends; where one ends in the function the sequence is of, it names nothing (Zig
/// 0.17's linker takes itself to be there already). The entries say the rest: which calls are
/// inlined in which, in the order the program enters them, and the address each ends at.
const Inlining = struct {
    dwarf: *const Dwarf,
    /// The function's own declaration; null for one an update took out, whose rows are left
    /// behind with no address and are none, and once the program and the entries disagree.
    own: ?Declared,
    low: u64,
    /// The next block not yet entered: the function's blocks follow its own, outer before inner.
    next: usize,
    /// The functions the program named since the last row, in order. It states no address with
    /// one, so they are followed at the next row (`follow`).
    named: std.ArrayList(u64) = .empty,
    /// The inlined calls entered and not left, by block, outermost first.
    open: std.ArrayList(Open) = .empty,

    const Open = struct { block: u32, origin: u32, high: u64, decl: ?Declared };

    fn init(d: *const Dwarf, offset: u64) Inlining {
        const gone: Inlining = .{ .dwarf = d, .own = null, .low = 0, .next = d.blocks.len };
        const own = d.declared(offset) orelse return gone;
        const block = d.functionBlock(offset) orelse return gone;
        const low = d.blocks.items(.low)[block];
        if (low == 0) return gone;
        return .{ .dwarf = d, .own = own, .low = low, .next = block + 1 };
    }

    fn deinit(inlining: *Inlining, gpa: std.mem.Allocator) void {
        inlining.named.deinit(gpa);
        inlining.open.deinit(gpa);
    }

    /// `registers` with the file and line of the function whose code is at their address. Null
    /// where that is not known: a row at the very address the outermost inlined call ends at may
    /// be its last or the first after it, and nothing in the binary says which.
    fn placed(inlining: *Inlining, gpa: std.mem.Allocator, registers: anytype) Error!?@TypeOf(registers) {
        defer inlining.named.clearRetainingCapacity();
        for (inlining.named.items) |offset| {
            if (inlining.own != null and !try inlining.follow(gpa, offset)) inlining.own = null;
        }
        const own = inlining.own orelse return null;
        const open = &inlining.open;
        if (open.items.len == 1 and open.items[0].high < registers.address) open.clearRetainingCapacity();
        const decl = if (open.last()) |last| inlined: {
            if (last.high < registers.address) return null;
            if (open.items.len == 1 and last.high == registers.address) return null;
            break :inlined last.decl orelse return null;
        } else own;
        var row = registers;
        row.unit = decl.unit;
        row.file = decl.file;
        // The program's lines count from 1, its first.
        row.line = std.math.add(i64, registers.line, @as(i64, decl.line) - 1) catch return error.InvalidDebugInfo;
        return row;
    }

    /// Follows the program to the function at `offset`, which it names: into the next inlined
    /// call, or out of one into the call it is in. False where the entries hold neither.
    fn follow(inlining: *Inlining, gpa: std.mem.Allocator, offset: u64) error{OutOfMemory}!bool {
        const open = &inlining.open;
        if (try inlining.enter(gpa, offset)) return true;
        if (open.pop() == null) return false;
        if (open.last()) |outer| return outer.origin == offset;
        // Out of the outermost call, unnamed, and into the next.
        return inlining.enter(gpa, offset);
    }

    /// Enters the next inlined call if it is of the function at `offset`, and in the one open.
    fn enter(inlining: *Inlining, gpa: std.mem.Allocator, offset: u64) error{OutOfMemory}!bool {
        const d = inlining.dwarf;
        const blocks = d.blocks.slice();
        const kinds = blocks.items(.kind);
        var block = inlining.next;
        while (block < blocks.len and kinds[block] == .lexical) block += 1;
        if (block >= blocks.len or kinds[block] != .inlined) return false;
        const origin = d.entries.items(.abstract_origin)[blocks.items(.entry)[block]];
        if (origin != offset) return false;
        var in = blocks.items(.parent)[block];
        while (in != none and kinds[in] == .lexical) in = blocks.items(.parent)[in];
        if (in == none) return false;
        if (inlining.open.last()) |last| {
            if (in != last.block) return false;
        } else if (kinds[in] != .function) return false;
        try inlining.open.append(gpa, .{ .block = @intCast(block), .origin = origin, .high = blocks.items(.high)[block], .decl = d.declared(origin) }); // safe: blocks are counted in u32
        inlining.next = block + 1;
        return true;
    }
};

/// The block of the function whose entry is at `offset`, by index; null for one with none.
fn functionBlock(d: *const Dwarf, offset: u64) ?usize {
    const index = d.at(std.math.cast(u32, offset) orelse return null) orelse return null;
    const entries = d.blocks.items(.entry);
    var block = std.sort.lowerBound(u32, entries, index, orderEntry);
    while (block < entries.len and entries[block] == index) : (block += 1) if (d.blocks.items(.kind)[block] == .function) return block;
    return null;
}

/// Where a function is declared.
const Declared = struct { unit: u32, file: u32, line: u32 };

/// The function whose entry is at `offset`. Null where no kept entry is there, or it states no line or file.
fn declared(d: *const Dwarf, offset: u64) ?Declared {
    const entries = d.entries.slice();
    const index = d.at(std.math.cast(u32, offset) orelse return null) orelse return null;
    const of = d.declaring(index) orelse return null;
    // Only a file's own container states the file, the others by what declares them.
    var holding = of;
    for (0..max_links) |_| {
        if (entries.items(.file)[holding] != none) break;
        holding = d.at(entries.items(.zig_parent)[holding]) orelse return null;
    } else return null;
    return .{ .unit = entries.items(.unit)[holding], .file = entries.items(.file)[holding], .line = entries.items(.line)[of] };
}

/// As many declarations as one is followed through: containers nest far less deep.
const max_links = 256;

fn orderEntry(wanted: u32, held: u32) std.math.Order {
    return std.math.order(wanted, held);
}

fn rowBefore(_: void, a: Row, b: Row) bool {
    return a.address < b.address;
}

/// A DWARF 5 entry list: its formats, then its entries. With `directories`, each entry is a
/// file, its path joined to its directory; without, a directory's path, not copied.
fn readEntries(gpa: std.mem.Allocator, s: Sections, c: *Cursor, offset_size: u8, out: *std.ArrayList([]const u8), directories: ?[]const []const u8) Error!void {
    const format_count = try c.byte();
    var formats: [16]struct { content: u64, form: u64 } = undefined;
    if (format_count > formats.len) return error.InvalidDebugInfo;
    for (formats[0..format_count]) |*f| f.* = .{ .content = try c.uleb(), .form = try c.uleb() };
    const count = try c.uleb();
    if (count > max_files) return error.InvalidDebugInfo;
    for (0..@intCast(count)) |_| { // safe: at most max_files
        var name: []const u8 = "";
        var dir_index: u64 = 0;
        for (formats[0..format_count]) |f| {
            const v: Value = switch (f.form) {
                Form.string => .{ .string = try c.cString() },
                Form.line_strp => .{ .string = try stringAt(s.line_str, try c.sized(offset_size)) },
                Form.strp => .{ .string = try stringAt(s.str, try c.sized(offset_size)) },
                Form.udata => .{ .unsigned = try c.uleb() },
                Form.data1 => .{ .unsigned = try c.byte() },
                Form.data2 => .{ .unsigned = try c.fixed(u16) },
                Form.data4 => .{ .unsigned = try c.fixed(u32) },
                Form.data8 => .{ .unsigned = try c.fixed(u64) },
                Form.data16 => blk: {
                    try c.skip(16);
                    break :blk .none;
                },
                Form.block => skipBlock(c, try c.uleb()) catch return error.InvalidDebugInfo,
                else => return error.InvalidDebugInfo,
            };
            switch (f.content) {
                LineContent.path => if (v == .string) {
                    name = v.string;
                },
                LineContent.directory_index => if (v == .unsigned) {
                    dir_index = v.unsigned;
                },
                else => {},
            }
        }
        if (directories) |dirs| {
            // A directory other than the first, relative, is relative to the first: the unit's.
            const dir = if (dir_index < dirs.len) dirs[@intCast(dir_index)] else ""; // safe: below the list's length
            const base = if (dir_index != 0 and dirs.len > 0 and !std.Io.Dir.path.isAbsolute(dir)) dirs[0] else "";
            const p = try joinedIn(gpa, base, dir, name);
            out.append(gpa, p) catch |err| {
                gpa.free(p);
                return err;
            };
        } else try out.append(gpa, name);
    }
}

/// `name` in `dir` in `base`, normalized: whichever is absolute starts it.
fn joinedIn(gpa: std.mem.Allocator, base: []const u8, dir: []const u8, name: []const u8) error{OutOfMemory}![]u8 {
    if (std.Io.Dir.path.isAbsolute(name)) return std.Io.Dir.path.resolveAllocPosix(gpa, &.{name});
    if (base.len == 0) return joined(gpa, dir, name);
    return std.Io.Dir.path.resolveAllocPosix(gpa, &.{ base, dir, name });
}

/// `dir` joined to `name`, normalized; `name` alone where it is absolute.
fn joined(gpa: std.mem.Allocator, dir: []const u8, name: []const u8) error{OutOfMemory}![]u8 {
    if (std.Io.Dir.path.isAbsolute(name) or dir.len == 0) return std.Io.Dir.path.resolveAllocPosix(gpa, &.{name});
    return std.Io.Dir.path.resolveAllocPosix(gpa, &.{ dir, name });
}

// --- tests -------------------------------------------------------------------------------------

/// Bytes being built for a test: an ELF file of the sections given.
const Builder = struct {
    bytes: std.ArrayList(u8) = .empty,
    gpa: std.mem.Allocator,

    fn deinit(b: *Builder) void {
        b.bytes.deinit(b.gpa);
    }
    fn u(b: *Builder, value: u64) !void {
        var v = value;
        while (true) {
            const low: u8 = @truncate(v & 0x7f); // safe: the low seven bits
            v >>= 7;
            if (v == 0) return b.bytes.append(b.gpa, low);
            try b.bytes.append(b.gpa, low | 0x80);
        }
    }
    fn s(b: *Builder, value: i64) !void {
        var v = value;
        while (true) {
            const low: u8 = @truncate(@as(u64, @bitCast(v)) & 0x7f); // safe: the low seven bits
            v >>= 7;
            const done = (v == 0 and low & 0x40 == 0) or (v == -1 and low & 0x40 != 0);
            if (done) return b.bytes.append(b.gpa, low);
            try b.bytes.append(b.gpa, low | 0x80);
        }
    }
    fn int(b: *Builder, comptime T: type, value: T) !void {
        var buffer: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &buffer, value, .little);
        try b.bytes.appendSlice(b.gpa, &buffer);
    }
    fn str(b: *Builder, text: []const u8) !void {
        try b.bytes.appendSlice(b.gpa, text);
        try b.bytes.append(b.gpa, 0);
    }
    fn patch32(b: *Builder, at_offset: usize, value: u32) void {
        std.mem.writeInt(u32, b.bytes.items[at_offset..][0..4], value, .little);
    }
};

/// The sample's abbreviations, by code from 1, as the entries `sample` writes use them.
fn sampleAbbrev(gpa: std.mem.Allocator) !Builder {
    var abbrev: Builder = .{ .gpa = gpa };
    errdefer abbrev.deinit();
    const Attr = struct { u64, u64 };
    const abbrevs = [_]struct { u64, bool, []const Attr }{
        .{ Tag.compile_unit, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.stmt_list, Form.sec_offset }, .{ Attribute.comp_dir, Form.string } } },
        .{ Tag.base_type, false, &.{.{ Attribute.name, Form.string }} },
        .{ Tag.structure_type, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.decl_file, Form.udata } } },
        .{ Tag.structure_type, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.decl_line, Form.udata } } },
        .{ Tag.member, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 } } },
        .{ Tag.subprogram, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.decl_line, Form.udata }, .{ Attribute.low_pc, Form.addr } } },
        .{ Tag.formal_parameter, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 }, .{ Attribute.const_expr, Form.flag_present } } },
        .{ Tag.lexical_block, true, &.{} },
        .{ Tag.variable, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 } } },
        .{ Tag.constant, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.ZIG_relative_decl, Form.ref4 }, .{ Attribute.ZIG_decl_line_relative, Form.sdata } } },
        .{ Tag.subprogram, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.type, Form.ref4 } } },
        .{ Tag.union_type, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.decl_line, Form.udata } } },
        .{ Tag.variant_part, true, &.{.{ Attribute.discr, Form.ref4 }} },
        .{ Tag.variant, true, &.{.{ Attribute.discr_value, Form.udata }} },
        .{ Tag.imported_declaration, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 } } },
        .{ Tag.lexical_block, true, &.{ .{ Attribute.low_pc, Form.addr }, .{ Attribute.high_pc, Form.data4 } } },
        .{ Tag.structure_type, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.decl_file, Form.udata }, .{ Attribute.declaration, Form.flag_present } } },
        .{ Tag.union_type, true, &.{.{ Attribute.name, Form.string }} },
        .{ Tag.unspecified_type, false, &.{.{ Attribute.name, Form.string }} },
        .{ Tag.pointer_type, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 } } },
        .{ Tag.formal_parameter, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 } } },
        .{ Tag.union_type, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.decl_file, Form.udata } } },
        .{ Tag.enumeration_type, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.decl_file, Form.udata } } },
        .{ Tag.enumerator, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.const_value, Form.udata } } },
        .{ Tag.imported_declaration, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref4 }, .{ Attribute.import, Form.ref4 } } },
        .{ Tag.typedef, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.type, Form.ref4 } } },
    };
    for (abbrevs, 1..) |a, code| {
        try abbrev.u(code);
        try abbrev.u(a[0]);
        try abbrev.bytes.append(gpa, @intFromBool(a[1]));
        for (a[2]) |attr| {
            try abbrev.u(attr[0]);
            try abbrev.u(attr[1]);
        }
        try abbrev.u(0);
        try abbrev.u(0);
    }
    try abbrev.u(0);
    return abbrev;
}

/// An ELF file holding a DWARF 5 unit: a file struct `s` (file 0) declaring a struct `List`
/// (line 3) with a member `len` of type `usize`, a method `first` (line 5, ZIG_parent `List`,
/// with code) whose comptime parameter `n` is a `usize` and whose local `x`, inside a lexical
/// block, is a `usize`, and a declaration `width` whose line is `List`'s plus 7; an instance
/// `Box(u32)` (line 9) with a member `value` of type `usize` and a method `get` returning one;
/// a tagged union `Shape` (line 11) whose variant part holds its tag and the fields `circle`
/// and `square`; instances whose arguments hold an error union, `Cell(anyerror!u32)` (line 14)
/// with a member `value` and `Queue(*const fn () anyerror!void)` (line 15) with a member
/// `items`, both of type `usize`, and the error union of the first; a function `erased` (line 16)
/// whose parameter `ctx` is a `*anyopaque`, a type DWARF gives no layout, and whose locals
/// `owner` and `words` are a `*List` and a `[*]usize`; and `alias`, a declaration of `s` whose
/// value is another's. Before `s`, a declaration of a container a test block of `s.zig` declares, which names its file and no
/// line, as `s` does.
fn sample(gpa: std.mem.Allocator) ![]u8 {
    return sampleWith(gpa, .nowhere);
}

/// Where a sample states a line past every one an integer holds: in the entry of `width`, or in
/// a sequence after the others', by a line advance or by a special opcode.
const Far = enum { nowhere, width, advance, special };

/// `sample`, with a line too far to hold where `far` says.
fn sampleWith(gpa: std.mem.Allocator, far: Far) ![]u8 {
    var abbrev = try sampleAbbrev(gpa);
    defer abbrev.deinit();

    var info: Builder = .{ .gpa = gpa };
    defer info.deinit();
    try info.int(u32, 0); // length, patched
    try info.int(u16, 5);
    try info.bytes.append(gpa, std.dwarf.UT.compile);
    try info.bytes.append(gpa, 8);
    try info.int(u32, 0); // abbrev offset
    try info.u(1);
    try info.str("s.zig");
    try info.int(u32, 0); // stmt_list
    try info.str("/pkg");
    const usize_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(2);
    try info.str("usize");
    try info.u(17);
    try info.str("s.test.a block.Run");
    try info.u(0);
    const file_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(3);
    try info.str("s");
    try info.u(0);
    const list_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(4);
    try info.str("s.List");
    try info.int(u32, file_at);
    try info.u(3);
    try info.u(5);
    try info.str("len");
    try info.int(u32, usize_at);
    try info.u(0); // end of List
    // A type function's instance: Zig names it with its arguments, at the line of the
    // structure the function returns.
    const box_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(4);
    try info.str("s.Box(u32)");
    try info.int(u32, file_at);
    try info.u(9);
    try info.u(5);
    try info.str("value");
    try info.int(u32, usize_at);
    try info.u(0); // end of Box(u32)
    // Its method, in the instance: what it returns.
    try info.u(11);
    try info.str("get");
    try info.int(u32, box_at);
    try info.int(u32, usize_at);
    // A tagged union: its tag, the discriminant of its variant part, and a field in each variant.
    try info.u(12);
    try info.str("s.Shape");
    try info.int(u32, file_at);
    try info.u(11);
    const part_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(13);
    try info.int(u32, part_at + 5); // the tag, the part's first child: its code and reference before it
    try info.u(5);
    try info.str("tag");
    try info.int(u32, usize_at);
    for ([_][]const u8{ "circle", "square" }, 0..) |field, value| {
        try info.u(14);
        try info.u(value);
        try info.u(5);
        try info.str(field);
        try info.int(u32, usize_at);
        try info.u(0); // end of the variant
    }
    try info.u(0); // end of the variant part
    try info.u(0); // end of Shape
    try sampleInstances(&info, file_at, usize_at);
    try sampleErased(&info, file_at, usize_at, list_at);
    try info.u(6);
    try info.str("first");
    try info.int(u32, list_at);
    try info.u(5);
    try info.int(u64, 0x1000);
    try info.u(7);
    try info.str("n");
    try info.int(u32, usize_at);
    try info.u(8); // lexical block
    try info.u(9);
    try info.str("x");
    try info.int(u32, usize_at);
    try info.u(0); // end of block
    // A lexical block with its addresses, 0x1010 to 0x1020, and its local `y`.
    try info.u(16);
    try info.int(u64, 0x1010);
    try info.int(u32, 0x10);
    try info.u(9);
    try info.str("y");
    try info.int(u32, usize_at);
    try info.u(0); // end of block
    try info.u(0); // end of first
    try info.u(10);
    try info.str("width");
    try info.int(u32, file_at);
    try info.int(u32, list_at);
    try info.s(if (far == .width) std.math.maxInt(i64) else 7);
    // An alias: Zig names the declaration and its container, its value another's.
    try info.u(15);
    try info.str("alias");
    try info.int(u32, file_at);
    try info.u(0); // end of s
    try info.u(0); // end of unit
    info.patch32(0, @intCast(info.bytes.items.len - 4)); // safe: a test's few bytes

    var line = try sampleLine(gpa, far);
    defer line.deinit();
    return elfOf(gpa, .{ .info = info.bytes.items, .abbrev = abbrev.bytes.items, .line = line.bytes.items });
}

/// The sample's instances whose arguments hold an error union, and the error union of the first:
/// their file is the entry at `file_at`, their members' type the one at `usize_at`.
fn sampleInstances(info: *Builder, file_at: u32, usize_at: u32) !void {
    const cell_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    for ([_]struct { []const u8, u64, []const u8 }{ .{ "s.Cell(anyerror!u32)", 14, "value" }, .{ "s.Queue(*const fn () anyerror!void)", 15, "items" } }) |each| {
        try info.u(4);
        try info.str(each[0]);
        try info.int(u32, file_at);
        try info.u(each[1]);
        try info.u(5);
        try info.str(each[2]);
        try info.int(u32, usize_at);
        try info.u(0); // end of the instance
    }
    // An error union: a union named for what it holds, placed nowhere.
    try info.u(18);
    try info.str("anyerror!s.Cell(anyerror!u32)");
    try info.u(5);
    try info.str("value");
    try info.int(u32, cell_at);
    try info.u(0); // end of the error union
}

/// The sample's function over a type with no layout, in the file at `file_at`, and the pointers its
/// parameter and locals are: to that type, to the structure at `list_at`, to the type at `usize_at`.
fn sampleErased(info: *Builder, file_at: u32, usize_at: u32, list_at: u32) !void {
    const opaque_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(19);
    try info.str("anyopaque");
    const Pointer = struct { []const u8, u32 };
    var pointers: [3]u32 = undefined;
    for ([_]Pointer{ .{ "*anyopaque", opaque_at }, .{ "*s.List", list_at }, .{ "[*]usize", usize_at } }, &pointers) |pointer, *offset| {
        offset.* = @intCast(info.bytes.items.len); // safe: a test's few bytes
        try info.u(20);
        try info.str(pointer[0]);
        try info.int(u32, pointer[1]);
    }
    try info.u(6);
    try info.str("erased");
    try info.int(u32, file_at);
    try info.u(16);
    try info.int(u64, 0x1020);
    for ([_]struct { u64, []const u8 }{ .{ 21, "ctx" }, .{ 9, "owner" }, .{ 9, "words" } }, pointers) |local, type_at| {
        try info.u(local[0]);
        try info.str(local[1]);
        try info.int(u32, type_at);
    }
    try info.u(0); // end of erased
}

/// The sample's line program: directories `/pkg` and `src`, files `s.zig` (in `src`) and
/// `other.zig`; rows at 0x1000 (`s.zig` 5:5), 0x1010 and 0x1018 (6:9), and 0x1014 (`other.zig`
/// 2:1, an inlined call's), its sequence ending at 0x1020; then a sequence too far to hold where
/// `far` says so.
fn sampleLine(gpa: std.mem.Allocator, far: Far) !Builder {
    var line: Builder = .{ .gpa = gpa };
    errdefer line.deinit();
    try line.int(u32, 0); // length, patched
    try line.int(u16, 5);
    try line.bytes.append(gpa, 8);
    try line.bytes.append(gpa, 0);
    const header_length_at = line.bytes.items.len;
    try line.int(u32, 0); // header length, patched
    try line.bytes.appendSlice(gpa, &.{ 1, 1, 1, 0xfb, 14, 13 });
    try line.bytes.appendSlice(gpa, &.{ 0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1 });
    try line.bytes.append(gpa, 1); // directory formats
    try line.u(LineContent.path);
    try line.u(Form.string);
    try line.u(2);
    try line.str("/pkg");
    try line.str("src");
    try line.bytes.append(gpa, 2); // file formats
    try line.u(LineContent.path);
    try line.u(Form.string);
    try line.u(LineContent.directory_index);
    try line.u(Form.udata);
    try line.u(2);
    try line.str("s.zig");
    try line.u(1);
    try line.str("other.zig");
    try line.u(0);
    line.patch32(header_length_at, @intCast(line.bytes.items.len - header_length_at - 4)); // safe: a test's few bytes
    // The program.
    try line.bytes.appendSlice(gpa, &.{ 0, 9, std.dwarf.LNE.set_address });
    try line.int(u64, 0x1000);
    try line.bytes.appendSlice(gpa, &.{ std.dwarf.LNS.set_file, 0, std.dwarf.LNS.advance_line, 4, std.dwarf.LNS.set_column, 5, std.dwarf.LNS.copy });
    try line.bytes.appendSlice(gpa, &.{ std.dwarf.LNS.advance_pc, 0x10, std.dwarf.LNS.advance_line, 1, std.dwarf.LNS.set_column, 9, std.dwarf.LNS.copy });
    try line.bytes.appendSlice(gpa, &.{ std.dwarf.LNS.advance_pc, 4, std.dwarf.LNS.set_file, 1, std.dwarf.LNS.advance_line, 0x7c, std.dwarf.LNS.set_column, 1, std.dwarf.LNS.copy }); // line 6 - 4
    try line.bytes.appendSlice(gpa, &.{ std.dwarf.LNS.advance_pc, 4, std.dwarf.LNS.set_file, 0, std.dwarf.LNS.advance_line, 4, std.dwarf.LNS.set_column, 9, std.dwarf.LNS.copy });
    try line.bytes.appendSlice(gpa, &.{ std.dwarf.LNS.advance_pc, 8, 0, 1, std.dwarf.LNE.end_sequence });
    switch (far) {
        .nowhere, .width => {},
        // From line 1: one past the last an integer holds.
        .advance => {
            try line.bytes.append(gpa, std.dwarf.LNS.advance_line);
            try line.s(std.math.maxInt(i64));
        },
        // At the last line an integer holds, the special opcode that advances 8 lines.
        .special => {
            try line.bytes.append(gpa, std.dwarf.LNS.advance_line);
            try line.s(std.math.maxInt(i64) - 1);
            try line.bytes.append(gpa, 13 + 5 + 8);
        },
    }
    line.patch32(0, @intCast(line.bytes.items.len - 4)); // safe: a test's few bytes

    return line;
}

const Contents = struct { info: []const u8, abbrev: []const u8, line: []const u8, str: []const u8 = "", str_offsets: []const u8 = "", addr: []const u8 = "" };

/// An ELF file holding the sections of `given`, as `.debug_*`.
fn elfOf(gpa: std.mem.Allocator, given: Contents) ![]u8 {
    const names = "\x00.shstrtab\x00.debug_info\x00.debug_abbrev\x00.debug_line\x00.debug_str\x00.debug_str_offsets\x00.debug_addr\x00";
    const contents = [_]struct { u32, []const u8 }{ .{ 1, names }, .{ 11, given.info }, .{ 23, given.abbrev }, .{ 37, given.line }, .{ 49, given.str }, .{ 60, given.str_offsets }, .{ 79, given.addr } };
    var elf: Builder = .{ .gpa = gpa };
    defer elf.deinit();
    try elf.bytes.appendSlice(gpa, &.{ 0x7f, 'E', 'L', 'F', 2, 1, 1, 0 });
    try elf.bytes.appendNTimes(gpa, 0, 64 - 8);
    var placed: [contents.len]u64 = undefined;
    for (contents, &placed) |content, *offset| {
        offset.* = elf.bytes.items.len;
        try elf.bytes.appendSlice(gpa, content[1]);
    }
    const shoff = elf.bytes.items.len;
    try elf.bytes.appendNTimes(gpa, 0, 64); // the null section
    for (contents, placed) |content, offset| {
        try elf.int(u32, content[0]);
        try elf.bytes.appendNTimes(gpa, 0, 20);
        try elf.int(u64, offset);
        try elf.int(u64, content[1].len);
        try elf.bytes.appendNTimes(gpa, 0, 24);
    }
    std.mem.writeInt(u16, elf.bytes.items[0x12..0x14], @backingInt(std.elf.EM.X86_64), .little);
    std.mem.writeInt(u64, elf.bytes.items[0x28..0x30], shoff, .little);
    std.mem.writeInt(u16, elf.bytes.items[0x3a..0x3c], 64, .little);
    std.mem.writeInt(u16, elf.bytes.items[0x3c..0x3e], contents.len + 1, .little);
    std.mem.writeInt(u16, elf.bytes.items[0x3e..0x40], 1, .little);
    return elf.bytes.toOwnedSlice(gpa);
}

fn readBytes(gpa: std.mem.Allocator, bytes: []const u8) Error!Dwarf {
    return parse(gpa, bytes);
}

fn find(d: *const Dwarf, name: []const u8) ?u32 {
    for (d.entries.items(.name), 0..) |n, index| if (std.mem.eql(u8, n, name)) return @intCast(index); // safe: entries are counted in u32
    return null;
}

test "an ELF's DWARF: declarations, their container, members, parameters, a block's local read through, a relative line and the file table" {
    const gpa = std.testing.allocator;
    const bytes = try sample(gpa);
    defer gpa.free(bytes);
    var d = try readBytes(std.testing.allocator, bytes);
    defer d.deinit(gpa);
    const e = d.entries.slice();
    const list = find(&d, "s.List").?;
    const first = find(&d, "first").?;
    try std.testing.expectEqual(Kind.structure, e.items(.kind)[list]);
    try std.testing.expectEqual(@as(u32, 3), e.items(.line)[list]);
    try std.testing.expectEqual(list, d.at(e.items(.zig_parent)[first]).?);
    try std.testing.expect(e.items(.code)[first]);
    const len = find(&d, "len").?;
    try std.testing.expectEqual(list, e.items(.parent)[len]);
    try std.testing.expectEqualStrings("usize", e.items(.name)[d.at(e.items(.type)[len]).?]);
    const n = find(&d, "n").?;
    try std.testing.expect(e.items(.comptime_known)[n]);
    try std.testing.expectEqual(first, e.items(.parent)[n]);
    // The block is not kept: its local's parent is the function.
    try std.testing.expectEqual(first, e.items(.parent)[find(&d, "x").?]);
    const width = find(&d, "width").?;
    try std.testing.expectEqual(@as(u32, 10), e.items(.line)[width]);
    try std.testing.expectEqual(@as(usize, 1), d.relative_lines);
    const file = find(&d, "s").?;
    try std.testing.expectEqualStrings("/pkg/src/s.zig", d.path(e.items(.unit)[file], e.items(.file)[file]).?);
    try std.testing.expectEqualStrings("/pkg/other.zig", d.path(0, 1).?);
    try std.testing.expectEqual(@as(?[]const u8, null), d.path(0, 2));
}

test "a line past every one an integer holds is none in an entry, and refuses a line program" {
    const gpa = std.testing.allocator;
    const entry = try sampleWith(gpa, .width);
    defer gpa.free(entry);
    var d = try readBytes(gpa, entry);
    defer d.deinit(gpa);
    try std.testing.expectEqual(0, d.entries.items(.line)[find(&d, "width").?]);
    try std.testing.expectEqual(0, d.relative_lines);
    try std.testing.expectEqual(3, d.entries.items(.line)[find(&d, "s.List").?]);
    for ([_]Far{ .advance, .special }) |far| {
        const bytes = try sampleWith(gpa, far);
        defer gpa.free(bytes);
        var program = try readBytes(gpa, bytes);
        defer program.deinit(gpa);
        try std.testing.expectError(error.InvalidDebugInfo, program.rows(gpa, 0));
    }
    // One an incremental build counts from a function's declaration.
    const bytes = try incrementalCode(gpa, .far);
    defer gpa.free(bytes);
    var incremental = try readBytes(gpa, bytes);
    defer incremental.deinit(gpa);
    try std.testing.expectError(error.InvalidDebugInfo, incremental.rows(gpa, 1));
}

test "a line program's rows, by address, and each local's innermost scope with its addresses" {
    const gpa = std.testing.allocator;
    const bytes = try sample(gpa);
    defer gpa.free(bytes);
    var d = try readBytes(std.testing.allocator, bytes);
    defer d.deinit(gpa);
    const got = try d.rows(gpa, 0);
    defer gpa.free(got);
    const want = [_]Row{
        .{ .address = 0x1000, .unit = 0, .file = 0, .line = 5, .column = 5 },
        .{ .address = 0x1010, .unit = 0, .file = 0, .line = 6, .column = 9 },
        .{ .address = 0x1014, .unit = 0, .file = 1, .line = 2, .column = 1 },
        .{ .address = 0x1018, .unit = 0, .file = 0, .line = 6, .column = 9 },
    };
    try std.testing.expectEqualSlices(Row, &want, got);
    const e = d.entries.slice();
    const b = d.blocks.slice();
    // `y`'s scope is the block with addresses, inside the function's; `x`'s states none.
    const y = e.items(.block)[find(&d, "y").?];
    try std.testing.expectEqual(Block.Scope.lexical, b.items(.kind)[y]);
    try std.testing.expectEqual(@as(u64, 0x1010), b.items(.low)[y]);
    try std.testing.expectEqual(@as(u64, 0x1020), b.items(.high)[y]);
    const function = b.items(.parent)[y];
    try std.testing.expectEqual(Block.Scope.function, b.items(.kind)[function]);
    try std.testing.expectEqual(function, e.items(.block)[find(&d, "n").?]);
    const x = e.items(.block)[find(&d, "x").?];
    try std.testing.expectEqual(function, b.items(.parent)[x]);
    try std.testing.expectEqual(b.items(.low)[x], b.items(.high)[x]);
    // A declaration outside every function is in no scope.
    try std.testing.expectEqual(none, e.items(.block)[find(&d, "width").?]);
}

/// What `incrementalBytes` writes other than as the linker does.
const Broken = union(enum) { nothing, gap: u32, name: u8, address: u8 };

/// An ELF file laid out as Zig's incremental linker lays one: a unit between two spaces kept for
/// growth (a length and the version 0), its names read through `.debug_str_offsets` and its
/// function's address through `.debug_addr`, each from where the unit says its own part starts,
/// which its entry says after its first name.
fn incrementalBytes(gpa: std.mem.Allocator, broken: Broken) ![]u8 {
    var abbrev: Builder = .{ .gpa = gpa };
    defer abbrev.deinit();
    const unit = [_]u64{ 1, Tag.compile_unit, 1, Attribute.producer, Form.strx1, Attribute.name, Form.strx, Attribute.addr_base, Form.sec_offset, Attribute.str_offsets_base, Form.sec_offset, 0, 0 };
    const function = [_]u64{ 2, Tag.subprogram, 0, Attribute.name, Form.strx1, Attribute.low_pc, Form.addrx, Attribute.high_pc, Form.data4, 0, 0, 0 };
    for (unit ++ function) |value| try abbrev.u(value);

    var info: Builder = .{ .gpa = gpa };
    defer info.deinit();
    try info.int(u32, 10);
    try info.bytes.appendNTimes(gpa, 0, 10);
    const unit_at = info.bytes.items.len;
    try info.int(u32, 0); // length, patched
    try info.int(u16, 5);
    try info.bytes.appendSlice(gpa, &.{ std.dwarf.UT.compile, 8 });
    try info.int(u32, 0); // abbrev offset
    try info.bytes.appendSlice(gpa, &.{ 1, 0, 1 });
    try info.int(u32, 16); // addr_base
    try info.int(u32, 12); // str_offsets_base
    try info.bytes.appendSlice(gpa, &.{ 2, if (broken == .name) broken.name else 2, if (broken == .address) broken.address else 1 });
    try info.int(u32, 0x20);
    try info.u(0); // end of unit
    info.patch32(unit_at, @intCast(info.bytes.items.len - unit_at - 4)); // safe: a test's few bytes
    try info.int(u32, if (broken == .gap) broken.gap else 10);
    try info.bytes.appendNTimes(gpa, 0, 10);

    const str = "\x00zig\x00root\x00pick\x00";
    var str_offsets: Builder = .{ .gpa = gpa };
    defer str_offsets.deinit();
    for ([_]u32{ 0, 16, 5, 1, 5, 10 }) |value| try str_offsets.int(u32, value); // a header, then the names
    var addr: Builder = .{ .gpa = gpa };
    defer addr.deinit();
    for ([_]u64{ 0, 5, 0x1000, 0x2040 }) |value| try addr.int(u64, value); // a header, then the addresses
    return elfOf(gpa, .{ .info = info.bytes.items, .abbrev = abbrev.bytes.items, .line = "", .str = str, .str_offsets = str_offsets.bytes.items, .addr = addr.bytes.items });
}

test "an incremental build's DWARF: the space between units passed over, names and addresses by index" {
    const gpa = std.testing.allocator;
    const bytes = try incrementalBytes(gpa, .nothing);
    defer gpa.free(bytes);
    var d = try readBytes(gpa, bytes);
    defer d.deinit(gpa);
    const e = d.entries.slice();
    try std.testing.expectEqual(1, d.units.len);
    try std.testing.expectEqual(2, e.len);
    try std.testing.expectEqualStrings("root", e.items(.name)[d.units[0].entry]);
    const pick = find(&d, "pick").?;
    try std.testing.expect(e.items(.code)[pick]);
    // The function's own scope is the only one.
    const b = d.blocks.slice();
    try std.testing.expectEqual(1, b.len);
    try std.testing.expectEqual(0x2040, b.items(.low)[0]);
    try std.testing.expectEqual(0x2060, b.items(.high)[0]);
}

/// An ELF file of two modules an incremental build wrote: `helper`, declared in `dep.zig` at
/// line 40, inlined into `mid`, at line 20 of `m.zig`, and both into the one instance of the
/// generic function `outer`, at line 10 (0x1000 to 0x1100). Neither file's structure is more
/// than a declaration, and `m.zig` is under `src`, whose path its name leaves out. The instance
/// `Box(u32)` holds its own `limit`, declared at line 30. The line programs name functions, not
/// files, as `given` says.
fn incrementalCode(gpa: std.mem.Allocator, given: Rows) ![]u8 {
    var abbrev: Builder = .{ .gpa = gpa };
    defer abbrev.deinit();
    const Attr = struct { u64, u64 };
    const code: [2]Attr = .{ .{ Attribute.low_pc, Form.addr }, .{ Attribute.high_pc, Form.data4 } };
    const abbrevs = [_]struct { u64, bool, []const Attr }{
        .{ Tag.compile_unit, true, &.{ .{ Attribute.name, Form.string }, .{ Attribute.stmt_list, Form.sec_offset }, .{ Attribute.comp_dir, Form.string } } },
        .{ Tag.structure_type, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.decl_file, Form.udata }, .{ Attribute.declaration, Form.flag_present } } },
        .{ Tag.subprogram, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref_addr }, .{ Attribute.decl_line, Form.udata } } },
        .{ Tag.subprogram, true, &.{ .{ Attribute.ZIG_parent, Form.ref_addr }, .{ Attribute.specification, Form.ref_addr }, code[0], code[1] } },
        .{ Tag.inlined_subroutine, true, &.{ .{ Attribute.abstract_origin, Form.ref_addr }, .{ Attribute.ZIG_call_line_relative, Form.udata }, .{ Attribute.call_column, Form.udata }, code[0], code[1] } },
        .{ Tag.lexical_block, true, &code },
        .{ Tag.constant, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref_addr }, .{ Attribute.decl_line, Form.udata }, .{ Attribute.declaration, Form.flag_present } } },
        .{ Tag.structure_type, false, &.{ .{ Attribute.name, Form.string }, .{ Attribute.ZIG_parent, Form.ref_addr } } },
        .{ Tag.constant, false, &.{ .{ Attribute.ZIG_parent, Form.ref_addr }, .{ Attribute.specification, Form.ref_addr } } },
    };
    for (abbrevs, 1..) |a, number| {
        try abbrev.u(number);
        try abbrev.u(a[0]);
        try abbrev.bytes.append(gpa, @intFromBool(a[1]));
        for (a[2]) |attr| {
            try abbrev.u(attr[0]);
            try abbrev.u(attr[1]);
        }
        try abbrev.bytes.appendSlice(gpa, &.{ 0, 0 });
    }
    try abbrev.u(0);

    var line: Builder = .{ .gpa = gpa };
    defer line.deinit();
    var info: Builder = .{ .gpa = gpa };
    defer info.deinit();
    const position = struct {
        fn of(b: *const Builder) u32 {
            return @intCast(b.bytes.items.len); // safe: a test's few bytes
        }
    }.of;
    const scope = struct {
        fn at(b: *Builder, low: u64, length: u32) !void {
            try b.int(u64, low);
            try b.int(u32, length);
        }
    }.at;

    // The module `dep`: its line program is its file table alone.
    const dep_line = try lineStart(&line, "/dep", "dep.zig");
    line.patch32(dep_line, position(&line) - dep_line - 4);
    try info.int(u32, 6); // the space before the first unit
    try info.bytes.appendNTimes(gpa, 0, 6);
    const dep_unit = try unitStart(&info, "dep.zig", dep_line, "/dep");
    const dep = position(&info);
    try info.u(2);
    try info.str("dep");
    try info.u(0);
    const helper = position(&info);
    try info.u(3);
    try info.str("helper");
    try info.int(u32, dep);
    try info.u(40);
    try info.u(0); // end of the unit
    info.patch32(dep_unit, position(&info) - dep_unit - 4);

    const m_line = try lineStart(&line, "/pkg/src", "m.zig");
    const m_unit = try unitStart(&info, "m.zig", m_line, "/pkg/src");
    const m = position(&info);
    try info.u(2);
    try info.str("m");
    try info.u(0);
    const outer = position(&info);
    try info.u(3);
    try info.str("outer");
    try info.int(u32, m);
    try info.u(10);
    const mid = position(&info);
    try info.u(3);
    try info.str("mid");
    try info.int(u32, m);
    try info.u(20);
    const limit = position(&info);
    try info.u(7);
    try info.str("limit");
    try info.int(u32, m);
    try info.u(30);
    const box = position(&info);
    try info.u(8);
    try info.str("Box(u32)");
    try info.int(u32, m);
    try info.u(9);
    try info.int(u32, box);
    try info.int(u32, limit);
    const instance = position(&info);
    try info.u(4);
    try info.int(u32, m);
    try info.int(u32, outer);
    try scope(&info, 0x1000, 0x100);
    try info.u(5); // mid, called on the instance's line 2, after its first
    try info.int(u32, mid);
    try info.u(2);
    try info.u(7);
    try scope(&info, 0x1010, 0x30);
    try info.u(6);
    try scope(&info, 0x1018, 0x28);
    try info.u(5); // helper, in mid
    try info.int(u32, helper);
    try info.u(3);
    try info.u(9);
    try scope(&info, 0x1020, 0x10);
    try info.bytes.appendSlice(gpa, &.{ 0, 0, 0 }); // end of helper, the block and mid
    try info.u(5); // helper, in the instance
    try info.int(u32, helper);
    try info.u(4);
    try info.u(11);
    try scope(&info, 0x1050, 0x10);
    try info.bytes.appendSlice(gpa, &.{ 0, 0, 0 }); // end of helper, the instance and the unit
    info.patch32(m_unit, position(&info) - m_unit - 4);

    try incrementalRows(&line, .{ .instance = instance, .outer = outer, .mid = mid, .helper = helper }, given);
    line.patch32(m_line, position(&line) - m_line - 4);
    return elfOf(gpa, .{ .info = info.bytes.items, .abbrev = abbrev.bytes.items, .line = line.bytes.items });
}

/// Where `incrementalCode` has the entry of each function its line program names.
const Named = struct { instance: u32, outer: u32, mid: u32, helper: u32 };

/// The rows `incrementalCode` holds: `whole` as the linker writes them; `lost`, a function the
/// instance inlines nowhere named in place of `mid`; `far`, from the last line an integer holds.
const Rows = enum { whole, lost, far };

/// The sequences of `incrementalCode`: the rows of the instance, then of a function with no code.
fn incrementalRows(line: *Builder, of: Named, given: Rows) !void {
    const gpa = line.gpa;
    const copy = std.dwarf.LNS.copy;
    const advance_pc = std.dwarf.LNS.advance_pc;
    const advance_line = std.dwarf.LNS.advance_line;
    const named = struct {
        fn name(b: *Builder, entry: u32) !void {
            try b.bytes.appendSlice(b.gpa, &.{ 0, 5, zig_set_decl });
            try b.int(u32, entry);
        }
    }.name;
    try named(line, of.instance);
    if (given == .far) {
        try line.bytes.append(gpa, advance_line);
        try line.s(std.math.maxInt(i64) - 2);
    }
    try line.bytes.appendSlice(gpa, &.{ advance_line, 1, copy }); // 0x1000
    try named(line, if (given == .lost) of.outer else of.mid);
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x10, copy }); // 0x1010
    try named(line, of.helper);
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x10, advance_line, 1, copy }); // 0x1020
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x10, copy }); // 0x1030: the last of helper's, where its code ends
    try named(line, of.mid); // back in mid
    try line.bytes.appendSlice(gpa, &.{copy}); // 0x1030
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x10, copy }); // 0x1040: mid's last, or the instance's
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x08, copy }); // 0x1048: the instance's
    try named(line, of.helper);
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x08, copy }); // 0x1050
    try line.bytes.appendSlice(gpa, &.{ advance_pc, 0x20, copy }); // 0x1070: the instance's
    try line.bytes.appendSlice(gpa, &.{ 0, 1, std.dwarf.LNE.end_sequence });
    // A function with no code: one an update took out.
    try named(line, of.mid);
    try line.bytes.appendSlice(gpa, &.{ copy, advance_pc, 4, copy, 0, 1, std.dwarf.LNE.end_sequence });
}

/// Starts a DWARF 5 unit of `info` by `incrementalCode`'s first abbreviation; its length, at the
/// offset returned, is patched once it ends.
fn unitStart(info: *Builder, name: []const u8, line_program: u32, directory: []const u8) !u32 {
    const start: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.int(u32, 0);
    try info.int(u16, 5);
    try info.bytes.appendSlice(info.gpa, &.{ std.dwarf.UT.compile, 8 });
    try info.int(u32, 0); // abbrev offset
    try info.u(1);
    try info.str(name);
    try info.int(u32, line_program);
    try info.str(directory);
    return start;
}

/// Starts a DWARF 5 line program of one file; its length, at the offset returned, is patched
/// once it ends.
fn lineStart(line: *Builder, directory: []const u8, name: []const u8) !u32 {
    const gpa = line.gpa;
    const start: u32 = @intCast(line.bytes.items.len); // safe: a test's few bytes
    try line.int(u32, 0);
    try line.int(u16, 5);
    try line.bytes.appendSlice(gpa, &.{ 8, 0 });
    const header_length_at = line.bytes.items.len;
    try line.int(u32, 0); // header length, patched
    try line.bytes.appendSlice(gpa, &.{ 1, 1, 1, 0xfb, 14, 13, 0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1 });
    try line.bytes.appendSlice(gpa, &.{ 1, LineContent.path, Form.string, 1 });
    try line.str(directory);
    try line.bytes.appendSlice(gpa, &.{ 2, LineContent.path, Form.string, LineContent.directory_index, Form.udata, 1 });
    try line.str(name);
    try line.u(0);
    line.patch32(header_length_at, @intCast(line.bytes.items.len - header_length_at - 4)); // safe: a test's few bytes
    return start;
}

test "an incremental build's rows: each counted from the function whose code it is, inlined from another module or back out of it; one that may be either's is none" {
    const gpa = std.testing.allocator;
    const bytes = try incrementalCode(gpa, .whole);
    defer gpa.free(bytes);
    var d = try readBytes(gpa, bytes);
    defer d.deinit(gpa);
    const rows_found = try d.rows(gpa, 1);
    defer gpa.free(rows_found);
    try std.testing.expectEqualSlices(Row, &.{
        .{ .address = 0x1000, .unit = 1, .file = 0, .line = 11, .column = 0 },
        .{ .address = 0x1010, .unit = 1, .file = 0, .line = 21, .column = 0 },
        .{ .address = 0x1020, .unit = 0, .file = 0, .line = 42, .column = 0 },
        .{ .address = 0x1030, .unit = 0, .file = 0, .line = 42, .column = 0 },
        .{ .address = 0x1030, .unit = 1, .file = 0, .line = 22, .column = 0 },
        .{ .address = 0x1048, .unit = 1, .file = 0, .line = 12, .column = 0 },
        .{ .address = 0x1050, .unit = 0, .file = 0, .line = 42, .column = 0 },
        .{ .address = 0x1070, .unit = 1, .file = 0, .line = 12, .column = 0 },
    }, rows_found);
    try std.testing.expectEqualStrings("/dep/dep.zig", d.path(rows_found[2].unit, rows_found[2].file).?);
}

test "a line program that names a function its entries do not inline there gives no row from it on" {
    const gpa = std.testing.allocator;
    const bytes = try incrementalCode(gpa, .lost);
    defer gpa.free(bytes);
    var d = try readBytes(gpa, bytes);
    defer d.deinit(gpa);
    const rows_found = try d.rows(gpa, 1);
    defer gpa.free(rows_found);
    try std.testing.expectEqualSlices(Row, &.{.{ .address = 0x1000, .unit = 1, .file = 0, .line = 11, .column = 0 }}, rows_found);
}

test "a space past the file's end, or an index past its table, is refused whole" {
    const gpa = std.testing.allocator;
    for ([_]Broken{ .{ .gap = 11 }, .{ .gap = 1 }, .{ .name = 3 }, .{ .address = 2 } }) |broken| {
        const bytes = try incrementalBytes(gpa, broken);
        defer gpa.free(bytes);
        try std.testing.expectError(error.InvalidDebugInfo, readBytes(gpa, bytes));
    }
}

test "a file cut anywhere, or not ELF, is refused whole" {
    const gpa = std.testing.allocator;
    const bytes = try sample(gpa);
    defer gpa.free(bytes);
    try std.testing.expectError(error.NotElf64, readBytes(std.testing.allocator, bytes[0..32]));
    var cut: usize = 64;
    while (cut < bytes.len) : (cut += 7) {
        if (readBytes(std.testing.allocator, bytes[0..cut])) |got| {
            var d = got;
            d.deinit(gpa);
            return error.TestUnexpectedResult;
        } else |_| {}
    }
}

test "an ELF of another machine is refused by its machine, whole as it is" {
    const gpa = std.testing.allocator;
    const bytes = try sample(gpa);
    defer gpa.free(bytes);
    for ([_]std.elf.EM{ .AARCH64, .RISCV, .NONE }) |machine| {
        std.mem.writeInt(u16, bytes[0x12..0x14], @backingInt(machine), .little);
        try std.testing.expectError(error.NotX86_64, readBytes(gpa, bytes));
    }
}

/// The test sample, for the index's tests (`Compiled.zig`).
pub const sampleForTests = sample;

/// A container of `s.zig` Zig names after the declaration it is written for and gives no line
/// (`s.Saved__struct_1`), as a test's object holds it: its fields and a function it declares.
pub const Unnamed = struct {
    name: []const u8,
    kind: enum { structure, @"union", enumeration } = .structure,
    fields: []const struct { []const u8, enum { u32, u64, i32 } } = &.{},
    function: ?struct { name: []const u8, line: u32 } = null,
    /// The declarations of `s` that import it.
    importers: []const []const u8,
    /// Other names the compilation gives it.
    typedefs: []const []const u8 = &.{},
};

/// An ELF file holding a unit of the file struct `s` (`/pkg/src/s.zig`) and `containers`.
pub fn unnamedForTests(gpa: std.mem.Allocator, containers: []const Unnamed) ![]u8 {
    var abbrev = try sampleAbbrev(gpa);
    defer abbrev.deinit();
    var info: Builder = .{ .gpa = gpa };
    defer info.deinit();
    try info.int(u32, 0); // length, patched
    try info.int(u16, 5);
    try info.bytes.append(gpa, std.dwarf.UT.compile);
    try info.bytes.append(gpa, 8);
    try info.int(u32, 0); // abbrev offset
    try info.u(1);
    try info.str("s.zig");
    try info.int(u32, 0); // stmt_list
    try info.str("/pkg");
    var primitives: [3]u32 = undefined;
    for ([_][]const u8{ "u32", "u64", "i32" }, &primitives) |name, *offset| {
        offset.* = @intCast(info.bytes.items.len); // safe: a test's few bytes
        try info.u(2);
        try info.str(name);
    }
    const file_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
    try info.u(3);
    try info.str("s");
    try info.u(0);
    try info.u(0); // end of s
    for (containers) |container| {
        const container_at: u32 = @intCast(info.bytes.items.len); // safe: a test's few bytes
        try info.u(switch (container.kind) {
            .structure => 3,
            .@"union" => 22,
            .enumeration => 23,
        });
        try info.str(container.name);
        try info.u(0);
        for (container.fields, 0..) |field, i| {
            try info.u(if (container.kind == .enumeration) 24 else 5);
            try info.str(field[0]);
            if (container.kind == .enumeration) try info.u(i) else try info.int(u32, primitives[@backingInt(field[1])]);
        }
        try info.u(0); // end of the container
        if (container.function) |function| {
            try info.u(6);
            try info.str(function.name);
            try info.int(u32, container_at);
            try info.u(function.line);
            try info.int(u64, 0x1000);
            try info.u(0); // end of the function
        }
        for (container.importers) |name| {
            try info.u(25);
            try info.str(name);
            try info.int(u32, file_at);
            try info.int(u32, container_at);
        }
        for (container.typedefs) |name| {
            try info.u(26);
            try info.str(name);
            try info.int(u32, container_at);
        }
    }
    try info.u(0); // end of unit
    info.patch32(0, @intCast(info.bytes.items.len - 4)); // safe: a test's few bytes
    var line = try sampleLine(gpa, .nowhere);
    defer line.deinit();
    return elfOf(gpa, .{ .info = info.bytes.items, .abbrev = abbrev.bytes.items, .line = line.bytes.items });
}
/// `incrementalCode`, its line programs whole, for a test of the indexes over it.
pub fn incrementalForTests(gpa: std.mem.Allocator) ![]u8 {
    return incrementalCode(gpa, .whole);
}
/// A test's bytes read through a file, for the index's tests.
pub const readBytesForTests = readBytes;
