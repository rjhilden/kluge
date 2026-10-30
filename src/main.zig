const std = @import("std");

const Parser = @import("parsing/Parser.zig");

const parse_test_data =
    \\procedure complicated_types_and_funcs is begin
    \\   mut nothing: int -- must be mut, if const there would be an error
    \\   mut val := call_func (1, 2, 3)
    \\   mut arr: array (1..<2) of bool := (true, false)
    \\   arr (0) := 3
    \\   const x: (int, float) := (1, 2.3)
    \\end procedure
;

pub fn main(init: std.process.Init) !void {
    const temp = std.heap.ArenaAllocator.init(init.gpa);
    defer temp.deinit();

    var parser = Parser.init(init.arena.*, temp, parse_test_data);
    const program = try parser.parseProgram();
    for (program) |stmt| {
        std.debug.print("{f}\n\n", .{stmt});
    }
}
