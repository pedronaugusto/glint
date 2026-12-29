// Z068: a fourth kind of the file's own enum would be counted as two bytes
const Kind = enum { byte, half, word };
pub fn size(kind: Kind) u32 {
    return switch (kind) {
        .byte => 1,
        else => 2,
    };
}
