//! A `build.zig.zon` as `Package` and `Policy` read it.
const std = @import("std");

/// What a manifest says of its package, each field as `Package` has it.
pub const Manifest = struct { name: []const u8 = "", fingerprint: ?u64 = null, paths: []const []const u8 = &.{} };

/// Reads `manifest`, the one way for `Package` and `Policy`: every field is read whoever asks, so an
/// invalid one is refused for both. `said` is what is wrong and where, as `1:14: error:
/// ...`. `.paths` that is missing or no list of strings is refused where it is `required`, as Zig
/// requires it, and else none.
pub fn read(a: std.mem.Allocator, manifest: []const u8, paths: enum { required, optional }, said: *[]const u8) Tree.Error!Manifest {
    const tree: Tree = try .init(a, manifest, said);
    const all = try tree.fields(tree.root()) orelse return tree.refuse(tree.root(), "expected a struct");
    var found: Manifest = .{};
    if (try tree.field(all, "name")) |value| found.name = try tree.enumLiteral(value) orelse try tree.string(value) orelse "";
    if (try tree.field(all, "fingerprint")) |value| found.fingerprint = tree.unsigned(value);
    const listed = try tree.field(all, "paths") orelse return if (paths == .required) tree.refuse(tree.root(), "missing required field paths") else found;
    found.paths = try tree.strings(listed) orelse if (paths == .required) return tree.refuse(listed, "expected a list of strings") else &.{};
    return found;
}

/// A manifest's syntax tree, on an arena. The manifest is read from Zig's syntax tree, as Zig
/// reads it: a field read here is refused where it is given twice, names and strings are read by
/// `std.zig.string_literal`, text that is not UTF-8 or nests past 128 is refused before the
/// parse, and a field not read here is parsed and no more.
pub const Tree = struct {
    a: std.mem.Allocator,
    ast: Ast,
    /// Why the manifest is refused, once it is.
    said: *[]const u8,

    const Ast = std.zig.Ast;
    pub const Node = Ast.Node.Index;
    pub const Field = struct { name: []const u8, value: Node };
    pub const Error = error{ InvalidManifest, OutOfMemory };

    /// The deepest a manifest nests.
    const max_nesting = 128;

    /// Where the text is refused, `said` is why: its place, as `1:14: error: ...`, where it has one.
    pub fn init(a: std.mem.Allocator, text: []const u8, said: *[]const u8) Error!Tree {
        if (!std.unicode.utf8ValidateSlice(text)) {
            said.* = " not UTF-8";
            return error.InvalidManifest;
        }
        const source = try a.dupeSentinel(u8, text, 0);
        if (tooDeep(source)) |offset| return refuseAt(a, said, source, offset, "nested past 128");
        const ast = try Ast.parse(a, source, .{ .mode = .zon });
        if (ast.errors.len != 0) {
            const first = ast.errors[0]; // safe: there is one
            var message: std.Io.Writer.Allocating = .init(a);
            ast.renderError(first, &message.writer) catch return error.OutOfMemory;
            return refuseAt(a, said, source, ast.tokenStart(first.token) + ast.errorOffset(first), message.written());
        }
        return .{ .a = a, .ast = ast, .said = said };
    }

    /// The first token of `source` past `max_nesting`, or null. std's parser recurses once for each
    /// open brace and once for each token ZON does not have (a parenthesis, an operator, a keyword,
    /// a number's second minus). They are counted together, and only a brace is given back.
    fn tooDeep(source: [:0]const u8) ?usize {
        var tokens: std.zig.Tokenizer = .init(source);
        var depth: usize = 0;
        var negated = false;
        while (true) {
            const token = tokens.next();
            const nests = switch (token.tag) {
                .eof => return null,
                .period, .comma, .equal, .identifier, .number_literal, .char_literal, .string_literal, .multiline_string_literal_line => false,
                .minus => negated,
                .r_brace => closed: {
                    depth -|= 1;
                    break :closed false;
                },
                else => true,
            };
            negated = token.tag == .minus;
            if (!nests) continue;
            if (depth == max_nesting) return token.loc.start;
            depth += 1;
        }
    }

    pub fn root(tree: *const Tree) Node {
        return tree.ast.nodeData(.root).node;
    }

    /// The fields of the struct at `node`, in their order; null where it is no struct.
    pub fn fields(tree: *const Tree, node: Node) Error!?[]const Field {
        var buffer: [2]Node = undefined;
        const literal = tree.ast.fullStructInit(&buffer, node) orelse return null;
        const found = try tree.a.alloc(Field, literal.ast.fields.len);
        // `.name = value`: the name is two tokens before the value.
        for (literal.ast.fields, found) |value, *each| each.* = .{ .name = try tree.identifier(tree.ast.firstToken(value) - 2), .value = value };
        return found;
    }

    /// The value of the field `wanted`, or null.
    pub fn field(tree: *const Tree, all: []const Field, wanted: []const u8) Error!?Node {
        var found: ?Node = null;
        for (all) |each| if (std.mem.eql(u8, each.name, wanted)) {
            if (found != null) return tree.refuse(each.value, "a field given twice");
            found = each.value;
        };
        return found;
    }

    /// The items of the list at `node`, in their order; null where it is no list.
    pub fn items(tree: *const Tree, node: Node) Error!?[]const Node {
        var buffer: [2]Node = undefined;
        if (tree.ast.fullArrayInit(&buffer, node)) |literal| return try tree.a.dupe(Node, literal.ast.elements);
        // `.{}` is a list as well as a struct.
        const literal = tree.ast.fullStructInit(&buffer, node) orelse return null;
        return if (literal.ast.fields.len == 0) &.{} else null;
    }

    /// The text of the string at `node`; null where it is no string.
    pub fn string(tree: *const Tree, node: Node) Error!?[]const u8 {
        switch (tree.ast.nodeTag(node)) {
            .string_literal, .multiline_string_literal => {},
            else => return null,
        }
        var text: std.Io.Writer.Allocating = .init(tree.a);
        // It reads a literal's text with `std.zig.string_literal`, and lowers nothing.
        const result = std.zig.ZonGen.parseStrLit(&tree.ast, node, &text.writer) catch return error.OutOfMemory;
        if (result != .success) return tree.refuse(node, "an invalid string");
        return text.written();
    }

    /// The name in the enum literal at `node` (`.name`); null where it is none.
    pub fn enumLiteral(tree: *const Tree, node: Node) Error!?[]const u8 {
        if (tree.ast.nodeTag(node) != .enum_literal) return null;
        return try tree.identifier(tree.ast.nodeMainToken(node));
    }

    /// The whole number at `node`; null where it is none or does not fit.
    pub fn unsigned(tree: *const Tree, node: Node) ?u64 {
        if (tree.ast.nodeTag(node) != .number_literal) return null;
        return switch (std.zig.parseNumberLiteral(tree.ast.tokenSlice(tree.ast.nodeMainToken(node)))) {
            .int => |whole| whole,
            .big_int, .float, .failure => null,
        };
    }

    /// The name the identifier at `token` spells, `@"..."` as its text.
    fn identifier(tree: *const Tree, token: Ast.TokenIndex) Error![]const u8 {
        const written = tree.ast.tokenSlice(token);
        if (!std.mem.startsWith(u8, written, "@")) return written;
        const text = std.zig.string_literal.parseAlloc(tree.a, written[1..]) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidLiteral => return refuseAt(tree.a, tree.said, tree.ast.source, tree.ast.tokenStart(token), "an invalid name"),
        };
        if (text.len == 0 or std.mem.findScalar(u8, text, 0) != null) return refuseAt(tree.a, tree.said, tree.ast.source, tree.ast.tokenStart(token), "an invalid name");
        return text;
    }

    /// The list of strings at `node`, or null.
    pub fn strings(tree: *const Tree, node: Node) Error!?[]const []const u8 {
        const all = try tree.items(node) orelse return null;
        const texts = try tree.a.alloc([]const u8, all.len);
        for (all, texts) |item, *text| text.* = try tree.string(item) orelse return null;
        return texts;
    }

    /// Refuses what is written at `node`: `what` is why.
    fn refuse(tree: *const Tree, node: Node, what: []const u8) Error {
        return refuseAt(tree.a, tree.said, tree.ast.source, tree.ast.tokenStart(tree.ast.firstToken(node)), what);
    }

    fn refuseAt(a: std.mem.Allocator, said: *[]const u8, source: []const u8, offset: usize, what: []const u8) Error {
        const at = std.zig.findLineColumn(source, offset);
        said.* = try a.print("{d}:{d}: error: {s}", .{ at.line + 1, at.column + 1, what });
        return error.InvalidManifest;
    }
};

test "what is wrong with a manifest is said where it is" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][2][]const u8{
        .{ ".{ .paths = 1 }", "1:13: error: expected a list of strings" },
        .{ ".{ .name = .a }", "1:1: error: missing required field paths" },
        .{ ".{\n .paths = .{\"\"},\n .paths = .{\"\"} }", "3:11: error: a field given twice" },
        .{ ".{ .name = ", "1:12: error: expected expression, found 'EOF'" },
        // Refused for the name, which Zig refuses too, though only the paths are asked for.
        .{ ".{ .name = \"\\ld\", .paths = .{\"\"} }", "1:12: error: an invalid string" },
    }) |case| {
        var said: []const u8 = "";
        try std.testing.expectError(error.InvalidManifest, read(arena.allocator(), case[0], .required, &said));
        try std.testing.expectEqualStrings(case[1], said);
    }
}
