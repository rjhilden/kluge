const std = @import("std");

const Lexer = @import("Lexer.zig");
const Parser = @import("Parser.zig");

const lex_test_data =
    \\function div_or_else of (x, y: float, default: float) return float begin
    \\    mut inferred := 8
    \\    const typed: float := 3
    \\    if Div(x, y) is some(val) then
    \\        return val
    \\    end if
    \\
    \\ -- here is a line comment
    \\
    \\ -/ and a block comment /-
    \\
    \\    const string := "hello"
    \\
    \\    return x / y when y ~= 0
    \\    return default
    \\end function div_or_else
;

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
    //     var lexer = Lexer.init("-x");
    //     while (lexer.nextToken()) |t| {
    //         std.debug.print("{f}\n", .{t});
    //         if (t.kind == .eof) break;
    //     } else |err| {
    //         std.debug.print("{any}", .{err});
    //     }
    //
    //     if (true) return;

    const temp = std.heap.ArenaAllocator.init(init.gpa);
    defer temp.deinit();

    var parser = Parser.init(init.arena.*, temp, parse_test_data);
    const program = try parser.parseProgram();
    for (program) |stmt| {
        std.debug.print("{f}\n\n", .{stmt});
    }
}
