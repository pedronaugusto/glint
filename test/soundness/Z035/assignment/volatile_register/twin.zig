// Z035: a register written back to itself, which acknowledges its write-one-to-clear flags: the
// store is through a pointer to volatile memory, a parameter's and a field's.
const Uart = extern struct { status: u32 };
const Board = struct { uart: *volatile Uart };
pub fn acknowledge(uart: *volatile Uart, board: *Board) void {
    uart.status = uart.status;
    board.uart.status = board.uart.status;
}
