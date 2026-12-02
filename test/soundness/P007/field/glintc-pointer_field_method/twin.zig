// P007: a method called through a capture's pointer field: no member of std's raw bindings
// (preflight's glint policy).
const Pattern = struct {
    glob: []const u8,
    pub fn matches(p: *const Pattern, path: []const u8) bool {
        return p.glob.len <= path.len;
    }
};
const Limit = struct { pattern: *const Pattern, lines: u32 };
pub fn f(limits: []const Limit, path: []const u8) u32 {
    var limit: u32 = 0;
    for (limits) |entry| if (entry.pattern.matches(path)) {
        limit = @max(limit, entry.lines);
    };
    return limit;
}
