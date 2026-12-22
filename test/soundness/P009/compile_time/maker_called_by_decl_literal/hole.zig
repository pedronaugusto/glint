// P009: a maker a constant calls at compile time and a decl literal calls as the program runs
const Table = struct {
    cells: *const [4]u8,
    fn multiples(comptime by: u8) Table {
        var cells: [4]u8 = undefined;
        for (&cells, 0..) |*cell, i| cell.* = @intCast(i * by);
        const final = cells;
        return .{ .cells = &final };
    }
};
pub const doubled = Table.multiples(2);
pub fn last() u8 {
    const tripled: Table = .multiples(3);
    return tripled.cells[3];
}
