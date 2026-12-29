// Z067: a method that gives no error, called through a value of its type
const Room = struct {
    left: u8,
    fn after(room: Room, taken: u8) !u8 {
        return room.left -| taken;
    }
};
pub fn left(room: Room) !u8 {
    return try room.after(1);
}
