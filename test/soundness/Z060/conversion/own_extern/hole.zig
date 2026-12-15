// Z060: the program's own extern of dup2, its number written through @as.
extern "c" fn dup2(old: c_int, new: c_int) c_int;
pub fn keep(fd: c_int) bool {
    return dup2(fd, @as(c_int, 9)) == 9;
}
