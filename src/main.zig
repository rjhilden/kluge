const std = @import("std");

const Parser = @import("parsing").Parser;
const typechecking = @import("typechecking");
const Typechecker = typechecking.Typechecker;
const typed_ast = typechecking.ast;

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
    const typ = typed_ast.ResolvedType{ .int = .{ .signed = false, .bits = .@"64" } };
    const exp = typed_ast.Expr{
        .typ = &typ,
        .val = .{ .float_literal = 893.02 },
    };
    std.debug.print("expression: {f}\n", .{exp});

    if (true) return;

    const ast = @import("parsing").ast;
    const start = ast.Expr{ .int_literal = 2 };
    const end = ast.Expr{ .int_literal = 9 };
    const range = ast.Expr.RangeExpr{
        .start = &start,
        .end = .{ .inclusive = true, .val = &end },
    };
    std.debug.print("{f}\n", .{range});
    if (true) return;

    const temp = std.heap.ArenaAllocator.init(init.gpa);
    defer temp.deinit();

    var parser = Parser.init(init.arena.*, temp, parse_test_data);
    const program = try parser.parseProgram();
    std.debug.print("{f}\n", .{program[0]});
    std.debug.print("{f}\n", .{program[0].proc_decl.body[0].binding_decl.typ.?});
    // for (program) |stmt| {
    //     std.debug.print("{f}\n\n", .{stmt});
    // }
}
