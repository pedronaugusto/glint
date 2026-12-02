// P007: a field of a capture's field, its element declaring an enum in place on the same line:
// a u32, no pointer (preflight's report.malformed).
const Span = struct { file: u32, line: u32 };
const Malformed = struct { why: []const u8, span: Span, of: enum { suppression, lint_rules } = .suppression };
pub const Report = struct { malformed: []const Malformed = &.{} };
pub fn f(report: Report) u32 {
    var n: u32 = 0;
    for (report.malformed) |entry| n +%= entry.span.file +% entry.span.line;
    return n;
}
