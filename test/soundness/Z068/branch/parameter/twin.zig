// Z068 twin: every tag has its prong
const Kind = enum { byte, half, word };
pub fn size(kind: Kind) u32 {
    return switch (kind) {
        .byte => 1,
        .half, .word => 2,
    };
}
