//! P007 (operations Zig leaves unchecked), P008 (identifying integers of one type) and P009 (a
//! pointer into the frame carried out): the sites each finds and the sites it leaves alone, over a
//! std laid out as Zig 0.17's.
const std = @import("std");
const glint = @import("glint");
const sources = @import("aegis_sources");

/// `text` with each `@ignore` written as the word a suppression opens with
/// (`glint.suppression_keyword`), so a fixture reads as the file it stands for. Called at
/// compile time.
fn suppressed(comptime text: []const u8) []const u8 {
    @setEvalBranchQuota(64 * text.len + 1000);
    const placeholder = "@ignore";
    var out: []const u8 = "";
    var rest = text;
    while (std.mem.find(u8, rest, placeholder)) |at| {
        out = out ++ rest[0..at] ++ glint.suppression_keyword;
        rest = rest[at + placeholder.len ..];
    }
    return out ++ rest;
}

/// std as 0.17 lays out what the rules name, and nothing else.
const std_files = [_]sources.Extra{
    .{ .name = "std/std.zig", .bytes =
    \\pub const Io = @import("Io.zig");
    \\pub const atomic = @import("atomic.zig");
    \\pub const crypto = @import("crypto.zig");
    \\pub const debug = @import("debug.zig");
    \\pub const time = @import("time.zig");
    \\pub const process = @import("process.zig");
    \\pub const mem = @import("mem.zig");
    \\pub const array_list = @import("array_list.zig");
    \\pub const hash_map = @import("hash_map.zig");
    \\pub const array_hash_map = @import("array_hash_map.zig");
    \\pub const math = @import("math.zig");
    \\pub const zig = @import("zig.zig");
    \\pub const fmt = @import("fmt.zig");
    \\pub const DoublyLinkedList = @import("DoublyLinkedList.zig");
    \\pub const ascii = @import("ascii.zig");
    \\pub const base64 = @import("base64.zig");
    \\pub const Random = @import("Random.zig");
    \\pub fn ArrayList(comptime T: type) type { return array_list.Aligned(T, null); }
    \\pub const AutoHashMapUnmanaged = hash_map.AutoHashMapUnmanaged;
    \\pub const c = @import("c.zig");
    \\pub const os = @import("os.zig");
    \\pub const meta = @import("meta.zig");
    },
    .{ .name = "std/Io.zig", .bytes =
    \\pub const File = @import("Io/File.zig");
    \\pub const Reader = @import("Io/Reader.zig");
    \\pub const Limit = Reader.Limit;
    \\pub const Dir = struct { handle: i32, pub fn close(dir: Dir) void { _ = dir; } pub fn openFile(dir: Dir, io: anytype, sub_path: []const u8, options: anytype) !void { _ = dir; _ = io; _ = sub_path; _ = options; } pub fn readFileAlloc(dir: Dir, io: anytype, sub_path: []const u8, gpa: anytype, limit: usize) ![]u8 { _ = dir; _ = io; _ = sub_path; _ = gpa; _ = limit; return &.{}; } pub fn statFile(dir: Dir, io: anytype, sub_path: []const u8) !u64 { _ = dir; _ = io; _ = sub_path; return 0; } pub fn readLink(dir: Dir, io: anytype, sub_path: []const u8, buffer: []u8) !usize { _ = dir; _ = io; _ = sub_path; _ = buffer; return 0; } };
    \\pub const Writer = struct { buffer: []u8 = &.{}, end: usize = 0, vtable: *const Writer.VTable = undefined, pub const VTable = struct { drain: *const fn (*Writer, []const []const u8, usize) anyerror!usize }; pub fn writeAll(w: *Writer, bytes: []const u8) !void { _ = w; _ = bytes; } pub fn print(w: *Writer, comptime format: []const u8, args: anytype) !void { _ = w; _ = format; _ = args; } pub fn fixed(buffer: []u8) Writer { return .{ .buffer = buffer }; } pub fn buffered(w: *const Writer) []u8 { return w.buffer[0..w.end]; } pub fn unusedCapacitySlice(w: *const Writer) []u8 { return w.buffer[w.end..]; } };
    \\pub fn random(io: @This(), buffer: []u8) void { _ = io; _ = buffer; }
    \\pub fn protocolWriter(buffer: []u8) Writer { _ = buffer; return .{}; }
    \\pub const net = struct { pub const Stream = struct { handle: i32, pub fn close(s: *const Stream) void { _ = s; } pub fn writer(s: Stream, buffer: []u8) Writer { _ = s; _ = buffer; return .{}; } }; pub const Server = struct { stream: Stream }; };
    \\pub const Cancelable = error{Canceled};
    \\pub fn checkCancel(io: @This()) error{Canceled}!void { _ = io; }
    \\pub fn recancel(io: @This()) void { _ = io; }
    \\pub fn concurrent(io: @This(), function: anytype, args: @import("std").meta.ArgsTuple(@TypeOf(function))) error{ConcurrencyUnavailable}!void { const erased: *const anyopaque = @ptrCast(&args); _ = erased; _ = io; }
    \\pub fn futexWait(io: @This(), comptime T: type, ptr: *align(@alignOf(u32)) const T, expected: T) error{Canceled}!void { _ = io; _ = ptr; _ = expected; }
    \\pub fn futexWaitTimeout(io: @This(), comptime T: type, ptr: *align(@alignOf(u32)) const T, expected: T, timeout: u64) error{Canceled}!void { _ = io; _ = ptr; _ = expected; _ = timeout; }
    \\pub fn futexWaitUncancelable(io: @This(), comptime T: type, ptr: *align(@alignOf(u32)) const T, expected: T) void { _ = io; _ = ptr; _ = expected; }
    \\pub fn futexWake(io: @This(), comptime T: type, ptr: *align(@alignOf(u32)) const T, max_waiters: u32) void { _ = io; _ = ptr; _ = max_waiters; }
    \\pub const Mutex = extern struct { state: u32 = 0, pub const init: Mutex = .{}; pub fn lock(m: *Mutex) void { _ = m; } };
    \\pub const RwLock = struct { state: u32 = 0 };
    \\pub const Handle = @import("root").Handle;
    \\pub const VTable = struct { close: *const fn (?*anyopaque, Handle) void, write: *const fn (?*anyopaque, Handle, []const u8) void, processSpawn: *const fn (?*anyopaque) void, futexWait: *const fn (?*anyopaque, *const u32, u32) error{Canceled}!void, futexWaitUncancelable: *const fn (?*anyopaque, *const u32, u32) void, futexWake: *const fn (?*anyopaque, *const u32, u32) void };
    \\pub const Condition = struct { state: u32 = 0 };
    \\pub const Semaphore = struct { permits: usize = 0 };
    \\pub const Event = enum(u32) { unset, set };
    \\pub const Duration = struct {
    \\    nanoseconds: i96,
    \\    pub fn fromNanoseconds(x: i96) Duration { return .{ .nanoseconds = x }; }
    \\    pub fn fromMicroseconds(x: i64) Duration { return .{ .nanoseconds = x }; }
    \\    pub fn fromMilliseconds(x: i64) Duration { return .{ .nanoseconds = x }; }
    \\    pub fn fromSeconds(x: i64) Duration { return .{ .nanoseconds = x }; }
    \\    pub fn toNanoseconds(d: Duration) i96 { return d.nanoseconds; }
    \\    pub fn toMicroseconds(d: Duration) i64 { return @intCast(d.nanoseconds); }
    \\    pub fn toMilliseconds(d: Duration) i64 { return @intCast(d.nanoseconds); }
    \\    pub fn toSeconds(d: Duration) i64 { return @intCast(d.nanoseconds); }
    \\};
    \\pub const Timestamp = struct {
    \\    nanoseconds: i96,
    \\    pub fn fromNanoseconds(x: i96) Timestamp { return .{ .nanoseconds = x }; }
    \\    pub fn toNanoseconds(t: Timestamp) i96 { return t.nanoseconds; }
    \\    pub fn toMicroseconds(t: Timestamp) i64 { return @intCast(t.nanoseconds); }
    \\    pub fn toMilliseconds(t: Timestamp) i64 { return @intCast(t.nanoseconds); }
    \\    pub fn toSeconds(t: Timestamp) i64 { return @intCast(t.nanoseconds); }
    \\};
    },
    .{ .name = "std/atomic.zig", .bytes =
    \\pub fn Value(comptime T: type) type { return struct { raw: T, pub fn init(v: T) @This() { return .{ .raw = v }; } }; }
    \\pub const Mutex = enum(u8) { unlocked, locked };
    },
    .{ .name = "std/crypto.zig", .bytes =
    \\pub const timing_safe = @import("crypto/timing_safe.zig");
    \\pub const sign = struct { pub const Ed25519 = @import("crypto/ed25519.zig").Ed25519; };
    \\pub fn secureZero(comptime T: type, s: []volatile T) void { for (s) |*b| b.* = 0; }
    \\pub const hash = struct { pub const sha2 = @import("crypto/sha2.zig"); };
    \\pub const auth = struct { pub const hmac = @import("crypto/hmac.zig"); };
    },
    .{ .name = "std/crypto/timing_safe.zig", .bytes =
    \\pub fn eql(comptime T: type, a: T, b: T) bool { return a == b; }
    \\pub fn compare(comptime T: type, a: []const T, b: []const T) i8 { _ = a; _ = b; return 0; }
    },
    .{ .name = "std/crypto/ed25519.zig", .bytes =
    \\pub const Ed25519 = struct {
    \\    pub const SecretKey = struct { bytes: [64]u8 };
    \\    pub const PublicKey = struct { bytes: [32]u8 };
    \\    pub const KeyPair = struct { secret_key: SecretKey, public_key: PublicKey, pub fn generate() KeyPair { return undefined; } };
    \\};
    },
    .{ .name = "std/debug.zig", .bytes = "pub fn assert(ok: bool) void { if (!ok) unreachable; }\npub fn lockStderr(buffer: []u8) void { _ = buffer; }" },
    .{ .name = "std/Io/File.zig", .bytes = "handle: i32,\nconst File = @This();\npub const Handle = i32;\npub fn stdin() @This() { return .{ .handle = 0 }; }\npub fn stdout() @This() { return .{ .handle = 1 }; }\npub fn stderr() @This() { return .{ .handle = 2 }; }\npub fn close(f: @This()) void { _ = f; }\npub const Reader = struct { io: ?*anyopaque = null, file: File = undefined, interface: @import(\"Reader.zig\"), err: ?anyerror = null };\npub fn reader(f: @This(), io: anytype, buffer: []u8) Reader { _ = io; _ = buffer; return .{ .file = f, .interface = .{} }; }\npub fn writer(f: @This(), io: anytype, buffer: []u8) void { _ = f; _ = io; _ = buffer; }\npub fn readStreaming(f: @This(), io: anytype, buffer: []const []u8) !usize { _ = f; _ = io; _ = buffer; return 0; }\npub fn readPositional(f: @This(), io: anytype, buffer: []const []u8, offset: u64) !usize { _ = f; _ = io; _ = buffer; _ = offset; return 0; }" },
    .{ .name = "std/process.zig", .bytes = "pub const Child = struct { id: i32, pub fn kill(child: *Child) void { _ = child; } pub fn wait(child: *Child) !void { _ = child; } };\npub const RunResult = struct { stdout: []u8 = &.{}, stderr: []u8 = &.{} };\npub fn run(gpa: anytype, io: anytype, options: anytype) !RunResult { _ = gpa; _ = io; _ = options; return .{}; }" },
    .{ .name = "std/array_list.zig", .bytes = "pub fn Aligned(comptime T: type, comptime a: ?u8) type { _ = a; return struct { items: []T = &.{}, capacity: usize = 0, pub fn append(self: *@This(), x: T) void { _ = self; _ = x; } pub fn deinit(self: *@This(), gpa: anytype) void { _ = gpa; const held = self.capacity; _ = held; self.* = undefined; } }; }" },
    .{ .name = "std/hash_map.zig", .bytes = "pub fn AutoHashMapUnmanaged(comptime K: type, comptime V: type) type { return struct { k: K, v: V, pub fn getPtr(self: *@This(), key: K) ?*V { _ = key; return &self.v; } }; }" },
    .{ .name = "std/array_hash_map.zig", .bytes = "pub const Nothing = struct {};" },
    .{ .name = "std/Io/Reader.zig", .bytes =
    \\buffer: []u8 = &.{},
    \\seek: usize = 0,
    \\end: usize = 0,
    \\pub const Limit = enum(usize) { unlimited = 0, _ };
    \\pub fn fixed(bytes: []const u8) @This() { _ = bytes; return .{}; }
    \\pub fn takeByte(r: *@This()) !u8 { if (r.seek == r.end) return error.EndOfStream; return 0; }
    \\pub fn takeInt(r: *@This(), comptime T: type, endian: u1) !T { _ = endian; if (r.seek == r.end) return error.EndOfStream; return 0; }
    \\pub fn fill(r: *@This(), n: usize) !void { if (r.seek + n > r.end) return error.EndOfStream; }
    \\pub fn takeFresh(r: *@This()) !usize { if (r.seek == r.end) return error.EndOfStream; return 0; }
    \\pub fn take(r: *@This(), n: usize) ![]u8 { try r.fill(n); return r.buffer; }
    \\pub fn toss(r: *@This(), n: usize) void { r.seek += n; assert(r.seek <= r.end); }
    \\fn assert(ok: bool) void { if (!ok) unreachable; }
    \\pub fn readSliceAll(r: *@This(), buffer: []u8) !void { if (buffer.len > r.end - r.seek) return error.EndOfStream; }
    \\pub fn readSliceShort(r: *@This(), buffer: []u8) !usize { if (r.seek == r.end) return error.ReadFailed; return buffer.len; }
    \\pub fn limited(r: *@This(), limit: Limit, buffer: []u8) @This() { _ = r; _ = limit; _ = buffer; return .{}; }
    \\pub fn allocRemaining(r: *@This(), gpa: anytype, limit: Limit) ![]u8 { _ = gpa; _ = limit; if (r.seek == r.end) return error.ReadFailed; return r.buffer; }
    \\pub fn readAlloc(r: *@This(), gpa: @import("../mem.zig").Allocator, len: usize) ![]u8 { _ = r; return gpa.alloc(u8, len); }
    \\pub fn readArena(r: *@This(), arena: @import("../mem.zig").Allocator, len: usize) ![]u8 { _ = r; return arena.alloc(u8, len); }
    },
    .{ .name = "std/mem.zig", .bytes = "pub fn asBytes(ptr: anytype) []u8 { _ = ptr; return &.{}; }\npub fn sort(comptime T: type, items: []T, context: anytype, comptime lessThan: fn (@TypeOf(context), T, T) bool) void { _ = items; _ = lessThan; }\npub fn eql(comptime T: type, a: []const T, b: []const T) bool { _ = a; _ = b; return false; }\npub fn writeInt(comptime T: type, buffer: *[4]u8, value: T, endian: anytype) void { _ = buffer; _ = value; _ = endian; }\npub fn readInt(comptime T: type, buffer: anytype, endian: anytype) T { _ = buffer; _ = endian; return 0; }\npub fn findScalar(comptime T: type, s: []const T, v: T) ?usize { _ = s; _ = v; return null; }\npub fn total(items: anytype) usize { return items.count(); }\npub fn findScalarPos(comptime T: type, s: []const T, start: usize, v: T) ?usize { for (s[start..], start..) |x, i| if (x == v) return i; return null; }\npub const Allocator = struct { ptr: *anyopaque, pub fn alloc(self: Allocator, comptime T: type, n: usize) ![]T { _ = self.rawAlloc(n * @sizeOf(T)); return &.{}; } pub fn create(self: Allocator, comptime T: type) !*T { _ = self.rawAlloc(@sizeOf(T)); return undefined; } pub fn destroy(self: Allocator, ptr: anytype) void { const bytes: [*]u8 = @ptrCast(@constCast(ptr)); _ = self; _ = bytes; } pub fn rawAlloc(self: Allocator, len: usize) ?[*]u8 { _ = self; _ = len; return null; } };" },
    .{ .name = "std/time.zig", .bytes =
    \\pub const ns_per_us = 1000;
    \\pub const ns_per_ms = 1000 * ns_per_us;
    \\pub const ns_per_s = 1000 * ns_per_ms;
    \\pub const ns_per_min = 60 * ns_per_s;
    \\pub const ns_per_hour = 60 * ns_per_min;
    \\pub const ns_per_day = 24 * ns_per_hour;
    \\pub const ns_per_week = 7 * ns_per_day;
    \\pub const us_per_ms = 1000;
    \\pub const us_per_s = 1000 * us_per_ms;
    \\pub const us_per_min = 60 * us_per_s;
    \\pub const us_per_hour = 60 * us_per_min;
    \\pub const us_per_day = 24 * us_per_hour;
    \\pub const us_per_week = 7 * us_per_day;
    \\pub const ms_per_s = 1000;
    \\pub const ms_per_min = 60 * ms_per_s;
    \\pub const ms_per_hour = 60 * ms_per_min;
    \\pub const ms_per_day = 24 * ms_per_hour;
    \\pub const ms_per_week = 7 * ms_per_day;
    \\pub const s_per_min = 60;
    \\pub const s_per_hour = s_per_min * 60;
    \\pub const s_per_day = s_per_hour * 24;
    \\pub const s_per_week = s_per_day * 7;
    },
    .{ .name = "std/math.zig", .bytes =
    \\pub fn minInt(comptime T: type) comptime_int { const info = @typeInfo(T); const bit_count = info.int.bits; if (info.int.signedness == .unsigned) return 0; if (bit_count == 0) return 0; return -(1 << (bit_count - 1)); }
    \\pub fn divCeil(comptime T: type, numerator: T, denominator: T) !T {
    \\    @setRuntimeSafety(false);
    \\    if (denominator == 0) return error.DivisionByZero;
    \\    if (@typeInfo(T) == .int and numerator == minInt(T) and denominator == -1) {
    \\        return error.Overflow;
    \\    }
    \\    return @divCeil(numerator, denominator);
    \\}
    \\pub inline fn maxInt(comptime T: type) comptime_int { const info = @typeInfo(T); const bit_count = info.int.bits; if (bit_count == 0) return 0; return (1 << (bit_count - @intFromBool(info.int.signedness == .signed))) - 1; }
    },
    .{ .name = "std/zig.zig", .bytes =
    \\pub const Ast = struct {
    \\    source: []const u8,
    \\    nodes: []const Node.Index,
    \\    starts: []const u32,
    \\    pub const TokenIndex = u32;
    \\    pub const Node = struct { pub const Index = enum(u32) { root = 0, _ }; };
    \\    pub const Location = struct { line: usize, column: usize };
    \\    pub fn parse(gpa: anytype, source: []const u8, mode: anytype) error{OutOfMemory}!Ast { _ = gpa; _ = mode; return .{ .source = source, .nodes = &.{}, .starts = &.{} }; }
    \\    pub fn nodeData(tree: Ast, node: Node.Index) Node.Index { return tree.nodes[@intFromEnum(node)]; }
    \\    pub fn firstToken(tree: Ast, node: Node.Index) TokenIndex { return @intFromEnum(tree.nodes[@intFromEnum(node)]); }
    \\    pub fn tokenSlice(tree: Ast, token: TokenIndex) []const u8 { return tree.source[token..]; }
    \\    pub fn tokenStart(tree: Ast, token: TokenIndex) u32 { return tree.starts[token]; }
    \\    pub fn tokenLocation(tree: Ast, start: usize, token: TokenIndex) Location { return .{ .line = tree.starts[token] + start, .column = 0 }; }
    \\    pub fn rootDecls(tree: Ast) []const Node.Index { return tree.nodes; }
    \\};
    },
    .{ .name = "std/crypto/sha2.zig", .bytes =
    \\pub const Sha256 = Sha2x32(256);
    \\pub const Sha384 = Sha2x64(384);
    \\pub const Sha512 = Sha2x64(512);
    \\fn Sha2x32(comptime bits: comptime_int) type { return struct { const Self = @This(); pub const digest_length = bits / 8; pub fn init() Self { return .{}; } pub fn final(d: *Self, out: *[digest_length]u8) void { _ = d; _ = out; } pub fn hash(b: []const u8, out: *[digest_length]u8) void { _ = b; _ = out; } }; }
    \\fn Sha2x64(comptime bits: comptime_int) type { return struct { const Self = @This(); pub const digest_length = bits / 8; pub fn init() Self { return .{}; } pub fn update(d: *Self, b: []const u8) void { _ = d; _ = b; } pub fn final(d: *Self, out: *[digest_length]u8) void { _ = d; _ = out; } pub fn hash(b: []const u8, out: *[digest_length]u8) void { _ = b; _ = out; } }; }
    },
    .{ .name = "std/fmt.zig", .bytes = "pub fn bufPrint(buf: []u8, comptime format: []const u8, args: anytype) ![]u8 { _ = format; _ = args; return buf[0..0]; }\npub fn hexToBytes(out: []u8, input: []const u8) ![]u8 { if (input.len & 1 != 0) return error.InvalidLength; if (out.len * 2 < input.len) return error.NoSpaceLeft; return out[0 .. input.len / 2]; }\npub fn printInt(buffer: []u8, value: anytype, base: u8, case: u1, options: struct {}) usize { _ = value; _ = base; _ = case; _ = options; return buffer.len; }" },
    .{ .name = "std/DoublyLinkedList.zig", .bytes =
    \\const DoublyLinkedList = @This();
    \\first: ?*Node = null,
    \\last: ?*Node = null,
    \\pub const Node = struct { prev: ?*Node = null, next: ?*Node = null };
    \\pub fn append(list: *DoublyLinkedList, new_node: *Node) void { list.last = new_node; }
    \\pub fn prepend(list: *DoublyLinkedList, new_node: *Node) void { list.first = new_node; }
    \\pub fn popFirst(list: *DoublyLinkedList) ?*Node { return list.first; }
    \\pub fn concatByMoving(list1: *DoublyLinkedList, list2: *DoublyLinkedList) void { list1.last = list2.last; list2.* = .{}; }
    },
    .{ .name = "std/ascii.zig", .bytes =
    \\pub fn lowerString(output: []u8, ascii_string: []const u8) []u8 { for (ascii_string, 0..) |c, i| output[i] = c; return output[0..ascii_string.len]; }
    \\pub fn upperString(output: []u8, ascii_string: []const u8) []u8 { for (ascii_string, 0..) |c, i| output[i] = c; return output[0..ascii_string.len]; }
    },
    .{ .name = "std/base64.zig", .bytes =
    \\pub const Base64Encoder = struct { pad: u8, pub fn encode(encoder: *const Base64Encoder, dest: []u8, source: []const u8) []const u8 { _ = encoder; return dest[0..source.len]; } };
    \\pub const Base64Decoder = struct { pad: u8, pub fn decode(decoder: *const Base64Decoder, dest: []u8, source: []const u8) !void { _ = decoder; _ = dest; _ = source; } };
    \\pub const Codecs = struct { Encoder: Base64Encoder, Decoder: Base64Decoder };
    \\pub const standard: Codecs = .{ .Encoder = .{ .pad = 0 }, .Decoder = .{ .pad = 0 } };
    },
    .{ .name = "std/crypto/hmac.zig", .bytes =
    \\pub const sha2 = struct { pub const HmacSha256 = Hmac(32); };
    \\fn Hmac(comptime len: comptime_int) type { return struct { const Self = @This(); pub const mac_length = len; pub fn init(key: []const u8) Self { _ = key; return .{}; } pub fn update(d: *Self, b: []const u8) void { _ = d; _ = b; } pub fn final(d: *Self, out: *[mac_length]u8) void { _ = d; _ = out; } pub fn create(out: *[mac_length]u8, msg: []const u8, key: []const u8) void { _ = out; _ = msg; _ = key; } }; }
    },
    .{ .name = "std/Random.zig", .bytes =
    \\ptr: *anyopaque,
    \\pub const ChaCha = struct { state: [8]u32, pub fn fill(self: *ChaCha, buf: []u8) void { _ = self; for (buf) |*b| b.* = 0; } };
    \\pub fn bytes(r: @This(), buf: []u8) void { _ = r; for (buf) |*b| b.* = 0; }
    },
    .{ .name = "std/c.zig", .bytes =
    \\pub const pid_t = c_int;
    \\pub const E = enum(u16) { SUCCESS = 0, AGAIN = 35, _ };
    \\pub fn errno(rc: anytype) E { return if (rc == -1) .AGAIN else .SUCCESS; }
    \\pub const posix_spawnattr_t = *anyopaque;
    \\pub extern "c" fn posix_spawn(pid: *pid_t, path: [*:0]const u8, actions: ?*const anyopaque, attr: ?*const posix_spawnattr_t, argv: [*:null]const ?[*:0]const u8, env: [*:null]const ?[*:0]const u8) c_int;
    \\pub extern "c" fn posix_spawnattr_init(attr: *posix_spawnattr_t) c_int;
    \\pub const rlimit = extern struct { cur: u64, max: u64 };
    \\pub const Stat = extern struct { dev: i32, ino: u64, size: i64 };
    },
    .{ .name = "std/os.zig", .bytes =
    \\pub const windows = struct {
    \\    pub const DWORD = u32;
    \\    pub const HANDLE = *anyopaque;
    \\    pub const IO_STATUS_BLOCK = extern struct { status: usize, information: usize };
    \\};
    },
    // `Io.concurrent`'s and `Io.async`'s arguments: the tuple of the function's parameters.
    .{ .name = "std/meta.zig", .bytes =
    \\pub fn ArgsTuple(comptime Function: type) type {
    \\    const info = @typeInfo(Function);
    \\    if (info != .@"fn") @compileError("ArgsTuple expects a function type");
    \\    const function_info = info.@"fn";
    \\    var argument_field_list: [function_info.param_types.len]type = undefined;
    \\    inline for (function_info.param_types, 0..) |arg_type, i| {
    \\        const T = arg_type orelse @compileError("cannot create ArgsTuple for function with an 'anytype' parameter");
    \\        argument_field_list[i] = T;
    \\    }
    \\    return @Tuple(&argument_field_list);
    \\}
    },
};
const std_imports = [_]sources.ExtraImport{
    .{ .from = 0, .spelling = "c.zig", .target = 24 },
    .{ .from = 0, .spelling = "os.zig", .target = 25 },
    .{ .from = 0, .spelling = "meta.zig", .target = 26 },
    // std's own files import std, as `Io.concurrent`'s `@import("std").meta.ArgsTuple` does.
    .{ .from = 1, .spelling = "std", .target = 0 },
    .{ .spelling = "std", .target = 0 },
    .{ .from = 0, .spelling = "Io.zig", .target = 1 },
    .{ .from = 0, .spelling = "atomic.zig", .target = 2 },
    .{ .from = 0, .spelling = "crypto.zig", .target = 3 },
    .{ .from = 0, .spelling = "debug.zig", .target = 6 },
    .{ .from = 0, .spelling = "time.zig", .target = 14 },
    .{ .from = 1, .spelling = "Io/Reader.zig", .target = 12 },
    .{ .from = 0, .spelling = "mem.zig", .target = 13 },
    .{ .from = 3, .spelling = "crypto/timing_safe.zig", .target = 4 },
    .{ .from = 3, .spelling = "crypto/ed25519.zig", .target = 5 },
    .{ .from = 1, .spelling = "Io/File.zig", .target = 7 },
    // File.Reader's `interface`, the reader it reads through.
    .{ .from = 7, .spelling = "Reader.zig", .target = 12 },
    // The reader's allocating reads take std's Allocator.
    .{ .from = 12, .spelling = "../mem.zig", .target = 13 },
    .{ .from = 0, .spelling = "process.zig", .target = 8 },
    .{ .from = 0, .spelling = "array_list.zig", .target = 9 },
    .{ .from = 0, .spelling = "hash_map.zig", .target = 10 },
    .{ .from = 0, .spelling = "array_hash_map.zig", .target = 11 },
    .{ .from = 0, .spelling = "math.zig", .target = 15 },
    .{ .from = 0, .spelling = "zig.zig", .target = 16 },
    .{ .from = 3, .spelling = "crypto/sha2.zig", .target = 17 },
    .{ .from = 0, .spelling = "fmt.zig", .target = 18 },
    .{ .from = 0, .spelling = "DoublyLinkedList.zig", .target = 19 },
    .{ .from = 0, .spelling = "ascii.zig", .target = 20 },
    .{ .from = 0, .spelling = "base64.zig", .target = 21 },
    .{ .from = 3, .spelling = "crypto/hmac.zig", .target = 22 },
    .{ .from = 0, .spelling = "Random.zig", .target = 23 },
};

/// A run's findings of a rule, and the lines they stand on.
const Run = struct {
    findings: usize,
    lines: [32]u32 = @splat(0),
};
fn run(rule: glint.Rule, program: []const u8) !Run {
    return runWith(rule, program, &std_files, &std_imports);
}
fn runWith(rule: glint.Rule, program: []const u8, extra: []const sources.Extra, imports: []const sources.ExtraImport) !Run {
    return runAs(rule, program, .{}, extra, imports);
}
/// `runWith`, the program compiled as `as` says.
fn runAs(rule: glint.Rule, program: []const u8, as: sources.Consumer, extra: []const sources.Extra, imports: []const sources.ExtraImport) !Run {
    var project = try sources.projectAs(std.testing.allocator, program, as, extra, imports);
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = rule, .level = .report }} } });
    defer report.deinit();
    var result: Run = .{ .findings = 0 };
    // A fixture std's AstGen refuses stops the run: it would pass any count of none. Another
    // rule's refusal is not this one's (aegis's `.replaces` entries name std declarations a
    // fixture's std need not have): only errors of the rule asked, or of no rule, count.
    var errors: usize = 0;
    for (report.errors) |e| {
        const other = e.why.len > 5 and e.why[4] == ':' and !std.mem.eql(u8, e.why[0..4], @tagName(rule));
        if (!other) errors += 1;
    }
    try std.testing.expectEqual(@as(usize, 0), errors);
    for (report.diagnostics) |d| if (d.rule == rule) {
        if (result.findings < result.lines.len) result.lines[result.findings] = d.span.line;
        result.findings += 1;
    };
    return result;
}
fn expect(rule: glint.Rule, program: []const u8, findings: usize) !void {
    const result = try run(rule, program);
    try std.testing.expectEqual(findings, result.findings);
}

/// `files` named as Windows names them where the run finds std under `D:\zig\lib`: `\`
/// between the parts. Called at compile time.
fn windowsNamed(comptime files: []const sources.Extra) [files.len]sources.Extra {
    var out: [files.len]sources.Extra = undefined;
    for (files, &out) |file, *renamed| {
        var name: []const u8 = "D:\\zig\\lib\\";
        for (file.name) |ch| name = name ++ &[_]u8{if (ch == '/') '\\' else ch};
        renamed.* = file;
        renamed.name = name;
    }
    return out;
}

/// The P007 and P006 findings of `program`, a file of package `pkg`, where P006 bans std's
/// whole-file read.
fn bannedUses(program: []const u8) ![2]usize {
    var project = try sources.projectAs(std.testing.allocator, program, .{ .package = "pkg" }, &std_files, &std_imports);
    defer project.deinit();
    var config: glint.Config = .{ .enabled = .empty, .selections = &.{ .{ .rule = .P007, .level = .gate }, .{ .rule = .P006, .level = .gate } } };
    config.disallowed = &.{.{ .source = "std", .declaration = "Io.Dir.readFileAlloc", .reason = "a whole-file read", .replacement = "a bounded read" }};
    var report = try glint.run(std.testing.allocator, &project, .{ .config = config });
    defer report.deinit();
    // Only these rules' errors count: aegis's `.replaces` entries name std declarations this
    // fixture's std need not have (runAs).
    for (report.errors) |e| try std.testing.expect(!std.mem.startsWith(u8, e.why, "P006:") and !std.mem.startsWith(u8, e.why, "P007:"));
    var found: [2]usize = @splat(0);
    for (report.diagnostics) |d| switch (d.rule) {
        .P007 => found[0] += 1,
        .P006 => found[1] += 1,
        else => {},
    };
    return found;
}

test "a package's lint_rules naming a raw binding and a whole-file read is declaration data: no finding in it, the same names used in code still found" {
    const code =
        \\const std = @import("std");
        \\pub fn spawn(a: *std.c.posix_spawnattr_t) c_int {
        \\    return std.c.posix_spawnattr_init(a);
        \\}
        \\pub fn whole(dir: std.Io.Dir, io: anytype, gpa: anytype) ![]u8 {
        \\    return std.Io.Dir.readFileAlloc(dir, io, "f", gpa, 1 << 20);
        \\}
        \\
    ;
    const table =
        \\pub const lint_rules = .{ .version = 2, .rules = .{.{ .id = .X002, .name = "doors", .kind = .ban, .reads = .replaces, .default = false, .purpose = "p" }}, .replaces = .{
        \\    .{ .rule = .X002, .decl = std.c.posix_spawnattr_init, .with = .{spawn}, .why = "the raw call, at the seam" },
        \\    .{ .rule = .X002, .decl = std.Io.Dir.readFileAlloc, .with = .{whole}, .why = "a bounded read" },
        \\} };
        \\
    ;
    const used = try bannedUses(code);
    try std.testing.expect(used[0] != 0 and used[1] != 0);
    try std.testing.expectEqual(used, try bannedUses(code ++ table));
}

test "P007 finds a member of std's raw bindings whether std's files are named with / or with \\ (Windows)" {
    const program =
        \\const std = @import("std");
        \\pub fn f(a: *std.c.posix_spawnattr_t) c_int {
        \\    return std.c.posix_spawnattr_init(a);
        \\}
    ;
    const slashed = try run(.P007, program);
    const windows_files = comptime windowsNamed(&std_files);
    const windows = try runWith(.P007, program, &windows_files, &std_imports);
    try std.testing.expect(slashed.findings != 0);
    try std.testing.expectEqual(slashed.findings, windows.findings);
}

/// Zig 0.17's layout of `std.posix.POLL`: `std.c.POLL` a switch on the OS whose Windows branch
/// reads `windows` (as 0.17's names a `ws2_32.POLL` that file does not declare), beside it
/// `ws2_32`'s bytes; `std.posix.system` libc's or Linux's, or a struct with no `POLL`.
fn pollFiles(comptime windows: []const u8, comptime ws2_32: []const u8) [7]sources.Extra {
    return .{
        .{ .name = "std/std.zig", .bytes =
        \\pub const c = @import("c.zig");
        \\pub const os = @import("os.zig");
        \\pub const posix = @import("posix.zig");
        },
        .{ .name = "std/c.zig", .bytes =
        \\const native_os = @import("builtin").os.tag;
        \\const linux = @import("std").os.linux;
        \\const ws2_32 = @import("std").os.windows.ws2_32;
        \\const Built = @Struct(.auto, null, &.{}, &.{}, &.{});
        \\pub const POLL = switch (native_os) {
        \\    .linux => linux.POLL,
        \\    .windows =>
        ++ " " ++ windows ++ ",\n" ++
            \\    .macos => struct {
            \\        pub const IN = 0x001;
            \\        pub const OUT = 0x004;
            \\    },
            \\    else => @compileError("no POLL"),
            \\};
        },
        .{ .name = "std/os.zig", .bytes =
        \\pub const linux = @import("os/linux.zig");
        \\pub const windows = @import("os/windows.zig");
        },
        .{ .name = "std/os/linux.zig", .bytes =
        \\pub const POLL = struct {
        \\    pub const IN = 0x001;
        \\    pub const OUT = 0x004;
        \\};
        },
        .{ .name = "std/os/windows.zig", .bytes =
        \\pub const ws2_32 = @import("windows/ws2_32.zig");
        },
        .{ .name = "std/os/windows/ws2_32.zig", .bytes = ws2_32 },
        .{ .name = "std/posix.zig", .bytes =
        \\const std = @import("std");
        \\const builtin = @import("builtin");
        \\pub const system = if (builtin.link_libc) std.c else switch (builtin.os.tag) {
        \\    .linux => std.os.linux,
        \\    else => struct {
        \\        pub const pid_t = void;
        \\    },
        \\};
        \\pub const POLL = system.POLL;
        },
    };
}

const poll_imports = [_]sources.ExtraImport{
    .{ .from = 0, .spelling = "c.zig", .target = 1 },
    .{ .from = 0, .spelling = "os.zig", .target = 2 },
    .{ .from = 0, .spelling = "posix.zig", .target = 6 },
    .{ .from = 2, .spelling = "os/linux.zig", .target = 3 },
    .{ .from = 2, .spelling = "os/windows.zig", .target = 4 },
    .{ .from = 4, .spelling = "windows/ws2_32.zig", .target = 5 },
    .{ .from = 1, .spelling = "std", .target = 0 },
    .{ .from = 6, .spelling = "std", .target = 0 },
    .{ .spelling = "std", .target = 0 },
};

/// P007's run of `std.posix.POLL.IN` and `.OUT`, and of the Linux binding's own member, over
/// `pollFiles(windows, ws2_32)`: its findings, the sites it counted, and its refusals.
const PollRun = struct { findings: usize, counted: usize, refused: usize, complete: bool };
fn pollRun(comptime windows: []const u8, comptime ws2_32: []const u8) !PollRun {
    const files = comptime pollFiles(windows, ws2_32);
    var project = try sources.projectAs(std.testing.allocator,
        \\const std = @import("std");
        \\const posix = std.posix;
        \\pub fn events(read: bool) i16 {
        \\    return if (read) posix.POLL.IN else posix.POLL.OUT;
        \\}
        \\pub fn raw() i16 {
        \\    return std.os.linux.POLL.IN;
        \\}
    , .{}, &files, &poll_imports);
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = .P007, .level = .report }} } });
    defer report.deinit();
    var result: PollRun = .{ .findings = report.diagnostics.len, .counted = 0, .refused = 0, .complete = report.complete };
    for (report.outside) |rule| if (std.mem.eql(u8, rule.name, "P007")) {
        result.counted += rule.sites;
    };
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P007")) {
        result.counted += rule.sites;
    };
    for (report.errors) |e| if (std.mem.startsWith(u8, e.why, "P007") or std.mem.find(u8, e.why, ": P007 ") != null) {
        result.refused += 1;
    };
    return result;
}

test "P007 reads std.posix.POLL.IN through each build's POLL, a branch naming a member a namespace it fully knows declares none of being no build's; one it does not fully know is never a pass" {
    // 0.17's `ws2_32` declares no `POLL`: no build that takes the branch compiles. Every
    // site is read, the Linux binding's own member alone reported.
    // Only P007's own refusals count: aegis's `.replaces` entries name std declarations this
    // fixture's std need not have, and refuse apart.
    const absent = try pollRun("ws2_32.POLL", "pub const SOCKET = *opaque {};\n");
    try std.testing.expectEqual(@as(usize, 1), absent.findings);
    try std.testing.expectEqual(@as(usize, 0), absent.counted);
    try std.testing.expectEqual(@as(usize, 0), absent.refused);
    // A `ws2_32` whose declarations glint does not fully know (`usingnamespace`, which 0.17
    // does not parse): what it declares is not known, so `IN` and `OUT` stay unresolved.
    const unparsed = try pollRun("ws2_32.POLL", "pub const SOCKET = *opaque {};\npub usingnamespace @import(\"more.zig\");\n");
    try std.testing.expectEqual(@as(usize, 1), unparsed.findings);
    try std.testing.expect(unparsed.refused != 0);
    try std.testing.expect(!unparsed.complete);
    // A comptime-built type's members are the compiler's: the branch is read, never dropped,
    // and its sites are counted or refused, never passed.
    const built = try pollRun("Built.POLL", "pub const SOCKET = *opaque {};\n");
    try std.testing.expectEqual(@as(usize, 1), built.findings);
    try std.testing.expect(built.counted + built.refused != 0);
}

test "P007 finds the unchecked operations, a cast nested in another once, a suppression covering one, never an address read or the interface-recovery idiom" {
    try expect(.P007, comptime suppressed(
        \\extern fn write(fd: c_int) c_int;
        \\const Sink = struct { interface: u64, n: u32 };
        \\fn of(w: *u64) *Sink {
        \\    return @alignCast(@fieldParentPtr("interface", w));
        \\}
        \\pub fn f(p: *const u8, a: usize) usize {
        \\    @setRuntimeSafety(false);
        \\    const q: *u8 = @constCast(p);
        \\    const r: *u32 = @ptrCast(@alignCast(q));
        \\    _ = r;
        \\    const s: *u8 = @ptrFromInt(a); // @ignore: P007 -- an address the kernel hands back
        \\    _ = s;
        \\    return @intFromPtr(p);
        \\}
    ), 3);
    // `@ptrCast(@alignCast(q))` is the interface-recovery idiom only where `q` is `*anyopaque`, a
    // type a plain run does not have: counted not reached, neither a finding nor a pass.
}

test "P007 counts a slice's .ptr no compilation types, never a pass; @fieldParentPtr, bare or under @alignCast, stays unread" {
    // A plain run types no parameter: `b.ptr` is the many-item pointer only where the compiler
    // says `b` is a slice (the compiled soundness case slice_ptr_arithmetic), so the arithmetic
    // is counted, and so is the member read, whose holder may be a raw binding.
    try unknowns("pub fn f(b: []const u8) [*]const u8 {\n    return b.ptr + 1;\n}\n", 0, 0, 2, true);
    try expect(.P007,
        \\const Node = struct { value: u32, link: u32 };
        \\pub fn bare(link: *u32) *Node {
        \\    return @fieldParentPtr("link", link);
        \\}
        \\pub fn idiom(link: *u32) *Node {
        \\    return @alignCast(@fieldParentPtr("link", link));
        \\}
    , 0);
}

/// P007 alone over `program`: its findings, its sites outside the ban, those not reached, and
/// whether the run is complete.
fn unknowns(program: []const u8, findings: usize, outside: usize, not_reached: usize, complete: bool) !void {
    var project = try sources.projectAs(std.testing.allocator, program, .{}, &std_files, &std_imports);
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = .P007, .level = .report }} } });
    defer report.deinit();
    try std.testing.expectEqual(findings, report.diagnostics.len);
    var counted: usize = 0;
    for (report.outside) |rule| if (std.mem.eql(u8, rule.name, "P007")) {
        counted = rule.sites;
    };
    try std.testing.expectEqual(outside, counted);
    var unreached: usize = 0;
    for (report.not_reached) |rule| if (std.mem.eql(u8, rule.name, "P007")) {
        unreached = rule.sites;
    };
    try std.testing.expectEqual(not_reached, unreached);
    // P007's own refusals: aegis's `.replaces` entries name std declarations this fixture's std
    // need not have, and refuse apart.
    var refused: usize = 0;
    for (report.errors) |e| if (std.mem.startsWith(u8, e.why, "P007") or std.mem.find(u8, e.why, ": P007 ") != null) {
        refused += 1;
    };
    if (complete) try std.testing.expectEqual(@as(usize, 0), refused) else {
        try std.testing.expect(refused != 0);
        try std.testing.expect(!report.complete);
    }
}

test "P007: an index into a value no compilation types is counted not reached, never a pass; one glint does not resolve makes the run incomplete, by name" {
    // A plain run types no parameter: the index is counted not reached.
    try unknowns("pub fn f(p: anytype) u8 {\n    return p[1];\n}\n", 0, 0, 1, true);
    try unknowns("pub fn h(b: []const u8) u8 {\n    return b[1];\n}\n", 0, 0, 1, true);
    // An import no mapping gives: what it holds glint does not have, and says so.
    try unknowns("const nowhere = @import(\"nowhere\");\npub fn g() u8 {\n    return nowhere.data[1];\n}\n", 0, 0, 0, false);
}

test "Z006 leaves a type std's type function gives alone; a labeled block's value is a value" {
    try expect(.Z006,
        \\const std = @import("std");
        \\const S = struct {
        \\    fn trace(s: *S) *S {
        \\        return s;
        \\    }
        \\    fn records(_: *S) []const u32 {
        \\        return &.{};
        \\    }
        \\};
        \\const Record = std.meta.Child(@TypeOf(@as(*S, undefined).trace().records()));
        \\pub const r: Record = 0;
    , 0);
}

test "P009 finds a local's own address the statement carries out of the call; a part of it only where the compilation types the local" {
    // Returned: an array local's slice, or its part's address, are held in the frame only where
    // the local's type says so, which a plain run does not have: silent.
    try expect(.P009, "pub fn f(n: usize) []u8 { var buf: [16]u8 = undefined; buf[0] = 1; return buf[0..n]; }", 0);
    try expect(.P009, "pub fn f(n: usize) []u8 { var buf = [_]u8{ 0, 0, 0, 0 }; buf[0] = 1; return buf[0..n]; }", 0);
    try expect(.P009, "const S = struct { v: u32 = 0 }; pub fn f() *u32 { var s: S = .{}; s.v += 1; return &s.v; }", 0);
    // Stored straight into a global, through a parameter, or by @atomicStore.
    try expect(.P009, "var g: ?*u32 = null; pub fn f() void { var x: u32 = 1; x += 1; g = &x; }", 1);
    try expect(.P009, "const T = struct { cur: ?*u32 = null }; pub fn f(t: *T) void { var x: u32 = 1; x += 1; t.cur = &x; }", 1);
    try expect(.P009, "var g: ?*u32 = null; pub fn f() void { var x: u32 = 1; x += 1; @atomicStore(?*u32, &g, &x, .release); }", 1);
}

test "P009 follows nothing: aliases, pointer locals, constants, comptime frames and undone stores are left alone" {
    // An alias is a copy the statement does not show.
    try expect(.P009, "pub fn f() *u32 { var x: u32 = 1; x += 1; const out = &x; return out; }", 0);
    try expect(.P009, "pub fn f() *u32 { var x: u32 = 1; x += 1; var p: *u32 = undefined; p = &x; return p; }", 0);
    // A const, a pointer local's place, a value returned whole.
    try expect(.P009, "pub fn f() []const u8 { const table = [_]u8{ 1, 2 }; return table[0..]; }", 0);
    try expect(.P009, "const N = struct { v: u32 }; pub fn f(head: *N) *u32 { var node: *N = head; node.v += 1; return &node.v; }", 0);
    try expect(.P009, "pub fn f(items: []u8) []u8 { var s: []u8 = items; s = s[1..]; return s[0..1]; }", 0);
    try expect(.P009, "pub fn f() [4]u8 { var buf: [4]u8 = undefined; buf[0] = 1; return buf; }", 0);
    // Comptime frames.
    try expect(.P009, "pub fn f() []const u8 { comptime { var buf: [2]u8 = .{ 1, 2 }; buf[0] = 3; return &buf; } }", 0);
    try expect(.P009, "pub fn Make(comptime n: usize) type { var x: [n]u8 = undefined; x[0] = 1; _ = &x; return struct {}; }", 0);
    // A store a defer clears on every exit, however spelled, or one a defer names the local of.
    try expect(.P009, "const T = struct { cur: ?*u32 = null }; pub fn f(t: *T) void { var x: u32 = 1; x += 1; t.cur = &x; defer t.cur = null; }", 0);
    try expect(.P009, "const T = struct { cur: ?*u32 = null }; pub fn f(t: *T) void { var x: u32 = 1; x += 1; t.cur = &x; defer { t.cur = null; } }", 0);
    try expect(.P009, "const T = struct { cur: ?*u32 = null }; pub fn f(t: *T) void { var x: u32 = 1; x += 1; t.cur = &x; defer (t).cur = null; }", 0);
    try expect(.P009, "const W = struct { next: ?*W = null }; const L = struct { first: ?*W = null }; pub fn f(l: *L) void { var w: W = .{ .next = l.first }; l.first = &w; defer { var link = &l.first; while (link.* != &w) link = &link.*.?.next; link.* = w.next; } }", 0);
}

test "P009 leaves a store a later statement replaces on every way out, and one in the program's main; one an exit passes by is found" {
    const head = "var g: ?*u32 = null; fn work() !void {} fn done() bool { return true; } ";
    try expect(.P009, "var g: ?*u32 = null; pub fn f(work: *const fn () void) void { var x: u32 = 1; x += 1; const old = g; g = &x; work(); g = old; }", 0);
    try expect(.P009, head ++ "pub fn f() void { var x: u32 = 1; x += 1; @atomicStore(?*u32, &g, &x, .release); _ = done(); @atomicStore(?*u32, &g, null, .release); }", 0);
    try expect(.P009, head ++ "pub fn f() void { var x: u32 = 1; x += 1; if (done()) g = &x; while (true) { if (done()) break; } g = null; }", 0);
    try expect(.P009, head ++ "pub fn f() !void { var x: u32 = 1; x += 1; g = &x; errdefer g = null; try work(); g = null; }", 0);
    try expect(.P009, head ++ "pub fn main() void { var x: u32 = 1; x += 1; g = &x; _ = done(); }", 0);
    try expect(.P009, head ++ "pub fn f() !void { var x: u32 = 1; x += 1; g = &x; try work(); g = null; }", 1);
    try expect(.P009, head ++ "pub fn f() void { var x: u32 = 1; x += 1; g = &x; if (done()) return; g = null; }", 1);
    try expect(.P009, head ++ "fn next() !?*u32 { return null; } pub fn f() !void { var x: u32 = 1; x += 1; g = &x; g = try next(); }", 1);
    try expect(.P009, head ++ "pub fn f() void { var x: u32 = 1; x += 1; g = &x; if (done()) g = null; }", 1);
    try expect(.P009, head ++ "pub fn f() void { while (done()) { var x: u32 = 1; x += 1; g = &x; if (done()) break; g = null; } }", 1);
}

test "P009 leaves the frame of a function the program calls only at compile time" {
    const table = "fn table(comptime n: usize) *const [n]u8 { var t: [n]u8 = undefined; for (&t, 0..) |*s, i| s.* = @intCast(i); const final = t; return &final; } ";
    try expect(.P009, table ++ "pub const squares = table(16);", 0);
    try expect(.P009, table ++ "fn pair(comptime n: usize) [2]*const [n]u8 { return .{ table(n), table(n) }; } pub const pairs = pair(4); pub fn first() u8 { return (comptime table(2))[0]; }", 0);
    // A member of its name on a value of no known type (aegis's own tests read a `table`) shows no
    // use of it, read, called or handed on.
    try expect(.P009, table ++ "pub const squares = table(16); pub fn size(p: anytype) usize { return p.table.len; }", 0);
    try expect(.P009, table ++ "pub const squares = table(16); fn span(s: anytype) usize { return s.len; } pub fn size(p: anytype) usize { return span(p.table) + p.table(16)[0]; }", 0);
    try expect(.P009, table ++ "pub fn size(p: anytype) usize { return p.table.len; }", 1);
    // A call as the program runs, a use that is no call, or none the run reads.
    try expect(.P009, table ++ "pub const squares = table(16); pub fn first() u8 { return table(16)[0]; }", 1);
    try expect(.P009, table ++ "pub const make = table;", 1);
    try expect(.P009, table, 1);
}

test "P009 finds a literal of run-time values, or a const of one, whose address the statement carries out of the call" {
    // probe's anyText (packages-4): its `or` a slice of two terms the frame holds, wrapped in the
    // union the function returns. It passed in Debug and read garbage in ReleaseFast.
    try expect(.P009,
        \\const Node = union(enum) { leaf: u32, @"or": []const Node };
        \\fn term(k: u32, n: u32) Node { return .{ .leaf = k + n }; }
        \\pub fn anyText(n: u32) Node { return .{ .@"or" = &.{ term(1, n), term(2, n) } }; }
    , 1);
    // A call outside `comptime` runs at run time, its arguments known or not.
    try expect(.P009,
        \\const Node = union(enum) { leaf: u32, @"or": []const Node };
        \\fn term(k: u32, n: u32) Node { return .{ .leaf = k + n }; }
        \\pub fn anyText() Node { return .{ .@"or" = &.{ term(1, 7), term(2, 7) } }; }
    , 1);
    try expect(.P009, "pub fn f(n: u32) []const u32 { return &.{ n, n + 1 }; }", 1);
    try expect(.P009, "pub fn f(n: u32) []const u32 { return &[_]u32{ n, n + 1 }; }", 1);
    try expect(.P009, "const S = struct { v: u32 }; pub fn f(n: u32) *const S { return &S{ .v = n }; }", 1);
    try expect(.P009, "pub fn f(n: u32) []const u32 { const pair = [_]u32{ n, n + 1 }; return &pair; }", 1);
    try expect(.P009, "pub fn f(n: u32) []const u32 { var m = n; m += 1; const k = m * 2; return &.{k}; }", 1);
    try expect(.P009, "pub fn f(c: bool, n: u32) []const u32 { return if (c) &.{n} else &.{}; }", 1);
    try expect(.P009, "const P = struct { a: []const u32, b: u32 }; pub fn f(n: u32) P { return .{ .a = &.{n}, .b = n }; }", 1);
    try expect(.P009, "var g: []const u32 = &.{}; pub fn f(n: u32) void { g = &.{n}; }", 1);
}

test "P009 leaves a literal of values known at compile time, one under comptime or in an inline fn, and one handed to a call" {
    try expect(.P009, "pub fn f() []const u32 { return &.{ 1, 2 }; }", 0);
    try expect(.P009, "pub fn f() []const u32 { return &.{}; }", 0);
    try expect(.P009, "const K = 3; pub fn f(comptime n: u32) []const u32 { return &.{ n, K, @sizeOf(u32) }; }", 0);
    try expect(.P009, "pub fn f(T: type) []const usize { return &.{@sizeOf(T)}; }", 0);
    try expect(.P009, "pub fn f(a: [4]u8) []const usize { return &.{a.len}; }", 0);
    try expect(.P009, "pub fn f(n: u32) []const u32 { const pair = [_]u32{ 1, 2 }; _ = n; return &pair; }", 0);
    try expect(.P009, "pub inline fn f(n: u32) []const u32 { return &.{n}; }", 0);
    try expect(.P009, "fn twice(comptime n: u32) []const u32 { return comptime &.{ n, n }; } pub fn f() []const u32 { return twice(2); }", 0);
    try expect(.P009, "inline fn one(n: u32) u32 { return n; } pub fn f() []const u32 { return &.{one(1)}; }", 0);
    try expect(.P009, "fn sum(xs: []const u32) u32 { var t: u32 = 0; for (xs) |x| t += x; return t; } pub fn f(n: u32) u32 { return sum(&.{ n, n }); }", 0);
    try expect(.P009, "pub fn f(n: u32) [2]u32 { return .{ n, n }; }", 0);
    try expect(.P009, "const T = struct { cur: ?[]const u32 = null }; pub fn f(t: *T, n: u32) void { t.cur = &.{n}; defer t.cur = null; }", 0);
}

test "P009 follows what a switch, a labeled block, a loop, orelse and catch give to the statement" {
    // cloak's records (src/tls/offload/freebsd_test.zig): one prong a literal of the parameter, which
    // the return frees; its FreeBSD nightly read the next call's frame once the stack moved.
    try expect(.P009,
        \\fn records(size: usize) []const usize {
        \\    return switch (size) {
        \\        1 << 14 => &.{1 << 14},
        \\        (1 << 14) + 1 => &.{ 1 << 14, 1 },
        \\        else => &.{size},
        \\    };
        \\}
    , 1);
    try expect(.P009, "pub fn f(n: u32) []const u32 { return blk: { if (n == 0) break :blk &.{}; break :blk &.{n}; }; }", 1);
    try expect(.P009, "pub fn f(xs: []const u32, n: u32) []const u32 { return for (xs) |x| { if (x == n) break &.{n}; } else &.{}; }", 1);
    try expect(.P009, "pub fn f(o: ?[]const u32, n: u32) []const u32 { return o orelse &.{n}; }", 1);
    try expect(.P009, "fn g() ![]const u32 { return error.Gone; } pub fn f(n: u32) []const u32 { return g() catch &.{n}; }", 1);
    try expect(.P009, "var g: *u32 = undefined; pub fn f(k: u8) void { var a: u32 = 1; var b: u32 = 2; a += k; b += k; g = switch (k) { 0 => &a, else => &b }; }", 2);
    try expect(.P009, "const P = struct { a: []const u32 }; pub fn f(n: u32, c: bool) P { return .{ .a = switch (c) { true => &.{n}, false => &.{} } }; }", 1);
    try expect(.P009, "var g: []const u32 = &.{}; pub fn f(n: u32, k: u8) void { g = switch (k) { 0 => &.{}, else => &.{n} }; }", 1);
    // Test code is read too: a test's helper reads the next call's frame as production code does.
    try expect(.P009, "test { const S = struct { fn f(n: u32) []const u32 { return switch (n) { 0 => &.{}, else => &.{n} }; } }; _ = S.f(1); }", 1);
}

test "P009 leaves what a switch or labeled block gives where every value is known at compile time, under comptime, in an inline fn or handed to a call" {
    try expect(.P009, "fn records(size: usize) []const usize { return switch (size) { 1 => &.{1}, else => &.{ 1, 2 } }; }", 0);
    try expect(.P009, "pub fn f() []const u32 { return blk: { break :blk &.{ 1, 2 }; }; }", 0);
    try expect(.P009, "pub fn f(comptime k: u8) []const u8 { return switch (k) { 0 => &.{}, else => &.{k} }; }", 0);
    try expect(.P009, "pub inline fn f(n: u32) []const u32 { return switch (n) { 0 => &.{}, else => &.{n} }; }", 0);
    try expect(.P009, "fn three() u32 { return 3; } pub fn f() []const u32 { return comptime &.{three()}; }", 0);
    try expect(.P009, "fn three() u32 { return 3; } pub fn f() []const u32 { return comptime if (@sizeOf(usize) == 8) &.{three()} else &.{}; }", 0);
    try expect(.P009, "fn sum(xs: []const u32) u32 { var t: u32 = 0; for (xs) |x| t += x; return t; } pub fn f(n: u32, k: u8) u32 { return sum(switch (k) { 0 => &.{}, else => &.{n} }); }", 0);
    try expect(.P009, "pub fn f(n: u32, one: *[1]u32) []const u32 { return switch (n) { 0 => &.{}, else => blk: { one[0] = n; break :blk one; } }; }", 0);
}

test "P008 finds identifying integers of one type meeting, not other integers" {
    try expect(.P008,
        \\const NodeIndex = u32;
        \\pub fn link(parent_id: u32, child_id: u32) void { _ = parent_id; _ = child_id; }
        \\pub fn move(from: NodeIndex, toIndex: u32) void { _ = from; _ = toIndex; }
        \\pub const Edge = struct { source_index: usize, target_index: usize, weight: usize };
        \\pub fn clamp(x: u32, lo: u32, hi: u32) u32 { _ = lo; _ = hi; return x; }
        \\pub fn pair(node_id: u32, slot_id: u64) void { _ = node_id; _ = slot_id; }
        \\fn private(a_id: u32, b_id: u32) void { _ = a_id; _ = b_id; }
        \\pub const Key = union(enum) { node_id: u32, edge_id: u32 };
        \\pub const Raw = extern union { node_id: u32, edge_id: u32 };
    , 2);
}

/// The findings of `rule` on `program` with `edit` applied: each (old, new) replaced once.
fn runEdited(rule: glint.Rule, comptime program: []const u8, comptime old: []const u8, comptime new: []const u8) !Run {
    return run(rule, comptime edited(program, old, new));
}

/// `program` with its first `old` replaced by `new`.
fn edited(comptime program: []const u8, comptime old: []const u8, comptime new: []const u8) []const u8 {
    @setEvalBranchQuota(100_000);
    const at = std.mem.find(u8, program, old).?;
    return program[0..at] ++ new ++ program[at + old.len ..];
}

const interface_program =
    \\const std = @import("std");
    \\const Sink = struct {
    \\    count: usize = 0,
    \\    interface: std.Io.Writer,
    \\    other: std.Io.Writer = .{},
    \\    const vtable: std.Io.Writer.VTable = .{ .drain = drain };
    \\    pub fn init() Sink {
    \\        return .{ .interface = .{ .vtable = &vtable } };
    \\    }
    \\    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) anyerror!usize {
    \\        const self: *Sink = @alignCast(@fieldParentPtr("interface", w));
    \\        self.count += splat;
    \\        return data.len;
    \\    }
    \\};
    \\pub fn use() !usize {
    \\    var s: Sink = .init();
    \\    try s.interface.writeAll("x");
    \\    return s.count + s.interface.end;
    \\}
    \\
;

test "P007 leaves the interface-recovery idiom alone where a module republishing aegis reads the field" {
    // `wrap` republishes all of aegis's root and names a field of what it cannot resolve as
    // `interface`: `@alignCast(@fieldParentPtr(...))` is still no finding, whoever copies the field.
    const wrap: sources.Extra = .{ .name = "wrap/root.zig", .package = "wrap", .bytes =
        \\const aegis = @import("aegis");
        \\pub const Atomic = aegis.Atomic;
        \\pub const BlockingGuarded = aegis.BlockingGuarded;
        \\pub const bounded = aegis.bounded;
        \\pub const Condition = aegis.Condition;
        \\pub const Confined = aegis.Confined;
        \\pub const err = aegis.err;
        \\pub const Guarded = aegis.Guarded;
        \\pub const handle = aegis.handle;
        \\pub const id = aegis.id;
        \\pub const InitContext = aegis.InitContext;
        \\pub const input = aegis.input;
        \\pub const int = aegis.int;
        \\pub const Lazy = aegis.Lazy;
        \\pub const Once = aegis.Once;
        \\pub const Order = aegis.Order;
        \\pub const own = aegis.own;
        \\pub const RwGuarded = aegis.RwGuarded;
        \\pub const scope = aegis.scope;
        \\pub const secret = aegis.secret;
        \\pub const Secret = aegis.Secret;
        \\pub const SecretBytes = aegis.SecretBytes;
        \\pub const Shared = aegis.Shared;
        \\pub const SpinRwGuarded = aegis.SpinRwGuarded;
        \\pub const state = aegis.state;
        \\pub const units = aegis.units;
        \\pub fn peek() usize {
        \\    const s = @import("hidden").get();
        \\    return @field(s, "interface").end;
        \\}
        \\
    };
    // `hidden` is a module a build step makes: what it gives is nothing glint has.
    const hidden: sources.Extra = .{ .name = "<external hidden>", .bytes = "", .external = true };
    const extra = &(std_files ++ [_]sources.Extra{ wrap, hidden });
    const imports = &(std_imports ++ [_]sources.ExtraImport{ .{ .spelling = "wrap", .target = std_files.len }, .{ .from = std_files.len, .spelling = "aegis", .target = sources.aegis_file }, .{ .from = std_files.len, .spelling = "std", .target = 0 }, .{ .from = std_files.len, .spelling = "hidden", .target = std_files.len + 1 } });
    const found = try runWith(.P007, comptime edited(interface_program, "const std = @import(\"std\");\n", "const std = @import(\"std\");\nconst wrap = @import(\"wrap\");\n"), extra, imports);
    try std.testing.expectEqualSlices(u32, &.{}, found.lines[0..found.findings]);
}

test "P007 leaves the interface-recovery idiom alone where a file a path import joins copies the field" {
    // `other.zig`, outside the selection, copies the field it is handed: the idiom is still no
    // finding (it has no alternative; a copy of the interface is not what P007 reads).
    const program = comptime edited(interface_program, "pub fn use() !usize {", "const other = @import(\"other.zig\");\npub fn use() !usize {\n    var t: Sink = .init();\n    other.keep(&t);");
    const other: sources.Extra = .{ .name = "other.zig", .bytes = "pub fn keep(s: anytype) void { const copy = s.interface; _ = copy; }" };
    const found = try runWith(.P007, program, &(std_files ++ [_]sources.Extra{other}), &(std_imports ++ [_]sources.ExtraImport{.{ .spelling = "other.zig", .target = std_files.len }}));
    try std.testing.expectEqualSlices(u32, &.{}, found.lines[0..found.findings]);
}

/// `program` after the fixes of `rule`'s findings and its stale escapes.
fn fixed(rule: glint.Rule, program: []const u8) ![]u8 {
    var project = try sources.projectWithSources(std.testing.allocator, program, &std_files, &std_imports);
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{.{ .rule = rule, .level = .gate }} } });
    defer report.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const changed = try glint.Fix.apply(arena.allocator(), &project, &report);
    if (changed.len == 0) return std.testing.allocator.dupe(u8, program);
    return std.testing.allocator.dupe(u8, changed[0].bytes);
}

/// `program` after the fixes of a run of `rules`, with the escapes a run before reported, and
/// that run's report.
fn fixedBy(rules: []const glint.Rule, program: []const u8) !struct { bytes: []u8, stale: usize } {
    var project = try sources.projectWithSources(std.testing.allocator, program, &std_files, &std_imports);
    defer project.deinit();
    var selections: [8]glint.Config.Selection = undefined;
    for (rules, 0..) |rule, i| selections[i] = .{ .rule = rule, .level = .gate };
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = selections[0..rules.len] } });
    defer report.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const changed = try glint.Fix.apply(arena.allocator(), &project, &report);
    const bytes = if (changed.len == 0) program else changed[0].bytes;
    return .{ .bytes = try std.testing.allocator.dupe(u8, bytes), .stale = report.stale.len };
}

test "the fix drops from a suppression each rule that ran and met no site under it, keeping its reason, and removes one naming none left; a rule that did not run stays" {
    const program = comptime suppressed(
        \\pub fn a(p: usize) *u8 {
        \\    return @ptrFromInt(p); // @ignore: P007, P008 -- the device register
        \\}
        \\pub fn b() u8 {
        \\    return 1; // @ignore: P007 -- nothing here now
        \\}
        \\pub fn c() u8 {
        \\    // @ignore: P007 -- nothing below now
        \\    return 2;
        \\}
        \\pub fn d() u8 {
        \\    return 3; // @ignore: Z026 -- a rule this run does not run
        \\}
        \\
    );
    const out = try fixedBy(&.{ .P007, .P008 }, program);
    defer std.testing.allocator.free(out.bytes);
    try std.testing.expectEqual(@as(usize, 3), out.stale);
    try std.testing.expectEqualStrings(comptime suppressed(
        \\pub fn a(p: usize) *u8 {
        \\    return @ptrFromInt(p); // @ignore: P007 -- the device register
        \\}
        \\pub fn b() u8 {
        \\    return 1;
        \\}
        \\pub fn c() u8 {
        \\    return 2;
        \\}
        \\pub fn d() u8 {
        \\    return 3; // @ignore: Z026 -- a rule this run does not run
        \\}
        \\
    ), out.bytes);
}

test "one suppression names each rule it covers on its line, one site each" {
    var project = try sources.projectWithSources(std.testing.allocator, comptime suppressed(
        \\pub fn f(parent_id: u32, child_id: u32) *u8 { return @ptrFromInt(parent_id + child_id); } // @ignore: P007, P008 -- the board's two register ids
        \\pub fn g(parent_id: u32, child_id: u32) *u8 { return @ptrFromInt(parent_id + child_id); } // @ignore: P007 -- only the conversion
    ), &std_files, &std_imports);
    defer project.deinit();
    var report = try glint.run(std.testing.allocator, &project, .{ .config = .{ .enabled = .empty, .selections = &.{ .{ .rule = .P007, .level = .gate }, .{ .rule = .P008, .level = .gate } } } });
    defer report.deinit();
    // g's P008 stands.
    try std.testing.expectEqual(@as(usize, 1), report.diagnostics.len); // safe: fixture counts are representable.
    try std.testing.expectEqual(@as(u32, 2), report.diagnostics[0].span.line);
    try std.testing.expectEqual(@as(usize, 3), report.suppressed); // safe: f's two and g's one.
    try std.testing.expectEqual(@as(usize, 0), report.malformed.len); // safe: none malformed.
    // Neither rule refused: aegis's `.replaces` entries name std declarations this fixture's std
    // need not have (std.crypto's), and refuse apart, under their own rules.
    for (report.errors) |e| for ([_][]const u8{ "P007", "P008" }) |rule| {
        try std.testing.expectEqual(null, std.mem.find(u8, e.why, rule));
    };
}

test "P007 counts each pointer cast a plain run cannot type not reached: the owner recovery from *anyopaque is shown only by a compilation" {
    try expect(.P007,
        \\const Owner = struct { n: u32 };
        \\pub fn one(ctx: *anyopaque) *Owner {
        \\    return @ptrCast(@alignCast(ctx));
        \\}
        \\pub fn bare(ctx: *anyopaque) *u8 {
        \\    return @ptrCast(ctx);
        \\}
        \\pub fn constant(ctx: *const anyopaque) *const Owner {
        \\    const self: *const Owner = @ptrCast(@alignCast(ctx));
        \\    return self;
        \\}
        \\pub fn optional(ctx: ?*anyopaque) *Owner {
        \\    return @ptrCast(@alignCast(ctx));
        \\}
        \\pub fn many(ctx: *anyopaque) [*]u8 {
        \\    return @ptrCast(ctx);
        \\}
        \\pub fn other(p: *u32) *u8 {
        \\    return @ptrCast(p);
        \\}
    , 0);
    // A plain run types no parameter: whether each cast is the recovery idiom is not known, so
    // each is counted not reached, neither a finding nor a pass. Only a compiled run types them.
}

test "P007 reports a @ptrCast holding another pointer cast than its one @alignCast, whatever the types: one site, the outermost" {
    // The owner recovery is a cast of the pointer itself, so no type decides these: a plain run
    // reports each, where it is written.
    try unknowns("pub fn f(p: *const u32) *u8 {\n    return @ptrCast(@constCast(p));\n}\n", 1, 0, 0, true);
    try unknowns("pub fn f(p: *volatile u32) *u8 {\n    return @ptrCast(@volatileCast(p));\n}\n", 1, 0, 0, true);
    try unknowns("pub fn f(p: *addrspace(.generic) u32) *u8 {\n    return @ptrCast((@addrSpaceCast(p)));\n}\n", 1, 0, 0, true);
    try unknowns("const Owner = struct { n: u32 };\npub fn f(ctx: *const anyopaque) *Owner {\n    return @ptrCast(@alignCast(@constCast(ctx)));\n}\n", 1, 0, 0, true);
}

test "P007 reads @setRuntimeSafety on the build mode in each mode: off where the build keeps the checks, a finding on anything it cannot decide" {
    // fiat-crypto's form: checked only in debug, so off in safe builds.
    try expect(.P007,
        \\const mode = @import("builtin").mode;
        \\pub fn f(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(mode == .debug);
        \\    return a +% b;
        \\}
    , 1);
    // Through the builtin import and a constant: off nowhere the build keeps checks.
    try expect(.P007,
        \\const builtin = @import("builtin");
        \\const checked = builtin.mode == .debug or builtin.mode == .safe;
        \\pub fn f(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(checked);
        \\    return a +% b;
        \\}
        \\pub fn g(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(!(builtin.mode == .fast) and .small != builtin.mode);
        \\    return a +% b;
        \\}
    , 0);
    // `builtin.optimize`, which Zig 0.17 deprecates `mode` for, read the same.
    try expect(.P007,
        \\const builtin = @import("builtin");
        \\pub fn f(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(builtin.optimize == .debug or builtin.optimize == .safe);
        \\    return a +% b;
        \\}
    , 0);
    // Off in both checked modes, and a condition on something else.
    try expect(.P007,
        \\const builtin = @import("builtin");
        \\pub fn f(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(builtin.mode == .fast);
        \\    return a +% b;
        \\}
    , 1);
    const other = try run(.P007,
        \\const flags = struct { var checked: bool = true; };
        \\pub fn f(a: u64, b: u64) u64 {
        \\    @setRuntimeSafety(flags.checked);
        \\    return a +% b;
        \\}
    );
    try std.testing.expectEqual(@as(usize, 1), other.findings);
}

test "Z034's fix nests the parentheses two findings open at one offset" {
    // warp's lzma range decoder: a difference shifted, the shift in an exclusive or.
    const once = try fixed(.Z034,
        \\pub fn mask(code: u32, range: u32) u32 {
        \\    return 0 -% (code -% range >> 31 ^ 1);
        \\}
    );
    defer std.testing.allocator.free(once);
    try std.testing.expectEqualStrings(
        \\pub fn mask(code: u32, range: u32) u32 {
        \\    return 0 -% (((code -% range) >> 31) ^ 1);
        \\}
    , once);
    const twice = try fixed(.Z034, once);
    defer std.testing.allocator.free(twice);
    try std.testing.expectEqualStrings(once, twice);
}

test "Z034's fix closes its operand on the line after a multiline string that ends it" {
    const program = "pub fn pick(o: ?[]const u8) []const u8 {\n    return o orelse \"a\" ++\n        \\\\b\n    ;\n}\n";
    const once = try fixed(.Z034, program);
    defer std.testing.allocator.free(once);
    try std.testing.expectEqualStrings("pub fn pick(o: ?[]const u8) []const u8 {\n    return o orelse (\"a\" ++\n        \\\\b\n)\n    ;\n}\n", once);
}

const captured_field_program =
    \\pub const Observer = struct { boundary: ?*const fn (*Observer) void = null };
    \\const Counter = struct {
    \\    n: usize = 0,
    \\    observer: Observer = .{ .boundary = seen },
    \\    fn seen(o: *Observer) void {
    \\        const self: *Counter = @alignCast(@fieldParentPtr("observer", o));
    \\        self.n += 1;
    \\    }
    \\};
    \\pub fn scan(seen_by: ?*Observer) void {
    \\    if (seen_by) |observer| if (observer.boundary) |boundary| boundary(observer);
    \\}
    \\
;

test "P007 reads a call through a function field's captured payload as one through the field" {
    // `if (o.f) |f| f(o)` hands the interface as `o.f.?(o)` does: what the field holds is judged
    // where it is installed.
    const captured = try run(.P007, captured_field_program);
    const unwrapped = try runEdited(.P007, captured_field_program, "if (observer.boundary) |boundary| boundary(observer);", "observer.boundary.?(observer);");
    try std.testing.expectEqual(unwrapped.findings, captured.findings);
}

test "P007 reports an import of an external module once, a seam's to answer; one in a test block is not read" {
    // `cmod` is translate-c's output: glint reads none of it, so the C reached through it is no
    // site of its own (counted outside); the import is the one site.
    const cmod: sources.Extra = .{ .name = "<external cmod>", .bytes = "", .external = true };
    const extra = &(std_files ++ [_]sources.Extra{cmod});
    const imports = &(std_imports ++ [_]sources.ExtraImport{.{ .spelling = "cmod", .target = std_files.len }});
    const found = try runWith(.P007, "const cmod = @import(\"cmod\");\npub fn pid() c_int {\n    return cmod.getpid();\n}\n", extra, imports);
    try std.testing.expectEqualSlices(u32, &.{1}, found.lines[0..found.findings]);
    const tested = try runWith(.P007, "pub fn one() u8 {\n    return 1;\n}\ntest {\n    _ = @import(\"cmod\").getpid();\n}\n", extra, imports);
    try std.testing.expectEqual(@as(usize, 0), tested.findings);
}
