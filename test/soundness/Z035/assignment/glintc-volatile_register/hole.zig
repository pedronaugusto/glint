// Z035: a member of ordinary memory assigned itself, through a field that is a pointer.
const Uart = struct { status: u32 };
const Board = struct { uart: *Uart };
pub fn same(board: *Board) void {
    board.uart.status = board.uart.status;
}
