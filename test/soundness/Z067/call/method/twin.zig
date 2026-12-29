// Z067 twin: the method refuses what does not fit, so its callers have an error to meet
const Room = struct {
    left: u8,
    fn after(room: Room, taken: u8) !u8 {
        if (taken > room.left) return error.Full;
        return room.left - taken;
    }
};
pub fn left(room: Room) !u8 {
    return try room.after(1);
}
