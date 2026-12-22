// Z052 twin: a tag spelled like the constant reads none of it.
const Kind = enum { shape, text };
const Shape = struct { width: u8 };
pub fn narrowShape(kind: Kind) bool {
    const shape: Shape = undefined;
    const Width = @TypeOf(shape.width);
    return kind == .shape and @sizeOf(Width) == 1;
}
