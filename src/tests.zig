const std = @import("std");

const Parser = @import("parsing/Parser.zig");

const gpa = std.testing.allocator;
const io = std.testing.io;

fn initTestingParser(data: [:0]const u8) Parser {
    const arena = std.heap.ArenaAllocator.init(gpa);
    const temp_alloc = std.heap.ArenaAllocator.init(gpa);
    return Parser.init(
        arena,
        temp_alloc,
        data,
    );
}

fn expectProgramToParse(data: [:0]const u8) !void {
    var p = initTestingParser(data);
    defer p.deinit();

    errdefer {
        std.debug.print("error occurred at lexer index: {d}\n", .{p.lexer.index});
        std.debug.print("some surrounding data:\n{s}\n", .{p.lexer.data[@max(0, p.lexer.index - 100)..@min(p.lexer.index + 100, p.lexer.index - 1)]});
    }

    const program = try p.parseProgram();
    _ = program;
}

fn expectFormatIgnoreWhitespace(expected: []const u8, val: anytype) !void {
    const str = std.fmt.allocPrint(gpa, "{f}", .{val}) catch @panic("OOM");
    defer gpa.free(str);

    errdefer {
        std.debug.print("\n", .{});
        std.debug.print("expected: {s},\n", .{expected});
        std.debug.print("but got:  {s}\n", .{str});
    }

    var i: usize = 0;
    var j: usize = 0;

    while (i < expected.len and j < str.len) {
        if (std.ascii.isWhitespace(expected[i])) {
            i += 1;
            continue;
        }
        if (std.ascii.isWhitespace(str[j])) {
            j += 1;
            continue;
        }

        try std.testing.expectEqual(expected[i], str[j]);
        i += 1;
        j += 1;
    }
    try std.testing.expectEqual(i, expected.len);
    try std.testing.expectEqual(j, str.len);
}

fn expectParseError(err: anyerror, data: [:0]const u8) !void {
    var p = initTestingParser(data);
    defer p.deinit();
    try std.testing.expectError(err, p.parseProgram());
}

test "basic function" {
    const data =
        \\function add of (x, y: int) return int is begin
        \\--/ documentation comment
        \\
        \\    return sub (x, y)
        \\end function add
    ;

    try expectProgramToParse(data);
}

test "single expression function" {
    const data =
        \\function add of (x, y: int64) return (int64, int64) is (x)
    ;

    try expectProgramToParse(data);
}

test "other func/proc stuff" {
    const data =
        \\function func_with_no_args return int is (9)
        \\
        \\procedure has_no_args_or_end_name is begin
        \\   const x := 6
        \\end procedure
        \\
        \\function with_when return float32 is begin
        \\   return 2.1 when false
        \\   return 12.1 when true
        \\   return 3.9
        \\end function
    ;

    try expectProgramToParse(data);
}

test "types parse" {
    const data =
        \\procedure complicated_types_and_funcs is begin
        \\   mut nothing: int -- must be mut, if const there would be an error
        \\   mut val := call_func (1, 2, 3)
        \\   mut arr: array (1..<2) of bool := (true, false)
        \\   arr (0) := 3
        \\   const x: (int, float) := (1, 2.3)
        \\end procedure
    ;

    try expectProgramToParse(data);
}

test "math expression" {
    var p = initTestingParser("const x := 1 / 2 + 7 * 3");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Expr BinaryOp +" ++
        "(Expr BinaryOp / (Expr IntLiteral 1) (Expr IntLiteral 2))" ++
        "(Expr BinaryOp * (Expr IntLiteral 7) (Expr IntLiteral 3))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?.binding_decl.val.?);
}

test "math expression with unops" {
    var p = initTestingParser("const x := -x / 2 + ~y * 3");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Expr BinaryOp +" ++
        "(Expr BinaryOp / (Expr UnaryOp - (Expr Variable x)) (Expr IntLiteral 2))" ++
        "(Expr BinaryOp * (Expr UnaryOp ~ (Expr Variable y)) (Expr IntLiteral 3))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?.binding_decl.val.?);
}

test "math expression with parentheses" {
    var p = initTestingParser("const x := 1 / (2 + 7) * 3");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Expr BinaryOp *" ++
        "(Expr BinaryOp / (Expr IntLiteral 1) (Expr BinaryOp + (Expr IntLiteral 2) (Expr IntLiteral 7)))" ++
        "(Expr IntLiteral 3)" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?.binding_decl.val.?);
}

test "boolean expression" {
    var p = initTestingParser("const val := x or y and z ~= 3");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Expr BinaryOp or" ++
        "(Expr Variable x)" ++
        "(Expr BinaryOp and (Expr Variable y) (Expr BinaryOp ~= (Expr Variable z) (Expr IntLiteral 3)))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?.binding_decl.val.?);
}

test "math expressions vs. compound literals" {
    const data =
        \\const x := (1 + -2)
        \\const point: Point := (3, 4)
    ;

    var p = initTestingParser(data);
    defer p.deinit();
    const stmt1 = try p.parseStmt();
    const stmt2 = try p.parseStmt();

    const expected1 = "(Expr BinaryOp + (Expr IntLiteral 1) (Expr IntLiteral -2))";
    try expectFormatIgnoreWhitespace(expected1, stmt1.?.binding_decl.val.?);

    const expected2 = "(Expr CompoundLiteral (Expr IntLiteral 3) (Expr IntLiteral 4))";
    try expectFormatIgnoreWhitespace(expected2, stmt2.?.binding_decl.val.?);
}

test "some parse errors" {
    // try expectParseError(error.UndefinedConst, "const x: int");
    // try expectParseError(error.CannotInferType, "const x := (1, 2, 3)");
}

test "name associations" {
    var p1 = initTestingParser("const point: Point := (x => 1, y => 2)");
    defer p1.deinit();

    const stmt1 = try p1.parseStmt();
    const expected1 = "(Expr CompoundLiteral" ++
        "(Expr NameAssociation x (Expr IntLiteral 1))" ++
        "(Expr NameAssociation y (Expr IntLiteral 2))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected1, stmt1.?.binding_decl.val.?);

    var p2 = initTestingParser("const y := some_function (arg1 => 12.1, arg2 => \"hello\")");
    defer p2.deinit();

    const stmt2 = try p2.parseStmt();
    const expected2 = "(Expr CallOrIndex (Expr Variable some_function)" ++
        "(Expr NameAssociation arg1 (Expr FloatLiteral 12.1))" ++
        "(Expr NameAssociation arg2 (Expr StringLiteral \"hello\"))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected2, stmt2.?.binding_decl.val.?);
}

test "proc call stmt" {
    var p1 = initTestingParser("print_some_val (16)");
    defer p1.deinit();

    const stmt1 = try p1.parseStmt();
    const expected1 = "(Stmt ProcCall (Expr Variable print_some_val)" ++
        "(Expr IntLiteral 16)" ++
        ")";

    try expectFormatIgnoreWhitespace(expected1, stmt1.?);

    var p2 = initTestingParser("activate_thrusters ()");
    defer p2.deinit();

    const stmt2 = try p2.parseStmt();
    const expected2 = "(Stmt ProcCall (Expr Variable activate_thrusters))";

    try expectFormatIgnoreWhitespace(expected2, stmt2.?);
}

test "nested proc call stmt" {
    var p = initTestingParser("get_proc_ptr (0) (\"hello\")");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Stmt ProcCall" ++
        "(Expr CallOrIndex (Expr Variable get_proc_ptr) (Expr IntLiteral 0))" ++
        "(Expr StringLiteral \"hello\")" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?);
}

test "nested index reassignment" {
    var p = initTestingParser("get_array_named (\"hello\") (1) += 9");
    defer p.deinit();

    const stmt = try p.parseStmt();
    const expected = "(Stmt Reassignment +=" ++
        "(Expr CallOrIndex" ++
        "(Expr CallOrIndex (Expr Variable get_array_named) (Expr StringLiteral \"hello\"))" ++
        "(Expr IntLiteral 1))" ++
        "(Expr IntLiteral 9)" ++
        ")";

    try expectFormatIgnoreWhitespace(expected, stmt.?);
}

test "case stmt parses" {
    const data =
        \\procedure test is begin
        \\   case (x, y) is
        \\      (num, 0) if num > 0 => return num
        \\      (num, other) => begin
        \\         if other < 0 then
        \\            return 19
        \\         end if
        \\         return 12 when num = 2
        \\         return -1
        \\      end
        \\
        \\      _ => log ("number is weird")
        \\   end case
        \\end procedure
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    // const program = try p.parseProgram();
    // for (program) |stmt| std.debug.print("{f}\n", .{stmt});
    try expectProgramToParse(data);
}

test "declaration with patterns" {
    const data =
        \\const (x, y) := (1, 2)
        \\mut (a, b, c): (int, float32, uint16)
        \\const some (y) := func_that_returns_maybe (9)
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const stmt1 = try p.parseStmt();
    const stmt2 = try p.parseStmt();
    const stmt3 = try p.parseStmt();

    const expected1 = "(Stmt BindingDecl const" ++
        "(Pattern Tuple (Pattern Variable x) (Pattern Variable y))" ++
        "(Expr CompoundLiteral (Expr IntLiteral 1) (Expr IntLiteral 2))" ++
        ")";

    const expected2 = "(Stmt BindingDecl mut" ++
        "(Pattern Tuple (Pattern Variable a) (Pattern Variable b) (Pattern Variable c))" ++
        "(Typ Tuple (Typ int) (Typ float32) (Typ uint16))" ++
        ")";

    const expected3 = "(Stmt BindingDecl const" ++
        "(Pattern Binding some (Pattern Variable y))" ++
        "(Expr CallOrIndex (Expr Variable func_that_returns_maybe) (Expr IntLiteral 9))" ++
        ")";

    try expectFormatIgnoreWhitespace(expected1, stmt1.?);
    try expectFormatIgnoreWhitespace(expected2, stmt2.?);
    try expectFormatIgnoreWhitespace(expected3, stmt3.?);
}

test "funkier exprs" {
    const data =
        \\procedure something is begin
        \\   const a := if proc_call_expr() is some (val) then val else 0
        \\
        \\   const b := case (1, 2) is
        \\      (_, 0) => 12
        \\      _ => 13
        \\   end case
        \\
        \\   const c := begin
        \\      mut x := 1
        \\      x += 1
        \\   end with x / 2
        \\end procedure
    ;

    try expectProgramToParse(data);
}

test "reference types" {
    const data =
        \\mut x: in float
        \\mut y: out uint32
        \\mut z: in out Point
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const stmt1 = try p.parseStmt();
    const stmt2 = try p.parseStmt();
    const stmt3 = try p.parseStmt();

    try expectFormatIgnoreWhitespace("(Typ ref in (Typ float))", stmt1.?.binding_decl.typ.?);
    try expectFormatIgnoreWhitespace("(Typ ref out (Typ uint32))", stmt2.?.binding_decl.typ.?);
    try expectFormatIgnoreWhitespace("(Typ ref in out (Typ nominal Point))", stmt3.?.binding_decl.typ.?);
}

test "reference exprs" {
    const data =
        \\const x := in 9
        \\const y := out p1
        \\const z := in out something (1)
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const stmt1 = try p.parseStmt();
    const stmt2 = try p.parseStmt();
    const stmt3 = try p.parseStmt();

    try expectFormatIgnoreWhitespace("(Expr Reference in (Expr IntLiteral 9))", stmt1.?.binding_decl.val.?);
    try expectFormatIgnoreWhitespace("(Expr Reference out (Expr Variable p1))", stmt2.?.binding_decl.val.?);
    try expectFormatIgnoreWhitespace("(Expr Reference in out (Expr CallOrIndex (Expr Variable something) (Expr IntLiteral 1)))", stmt3.?.binding_decl.val.?);
}

test "loops parse" {
    const data =
        \\procedure hello is begin
        \\   for some (x) in 0 ..< 10 loop
        \\      use_val (x)
        \\   end loop
        \\
        \\   mut n := 0
        \\   while n < 10 loop
        \\      n += 1
        \\   end loop
        \\
        \\   loop
        \\      exit when x > 10
        \\      continue when x < 10
        \\   end loop
        \\end procedure
    ;

    try expectProgramToParse(data);
}

test "record and union types parse" {
    const data =
        \\type Point is record
        \\   x, y: int
        \\   name: string
        \\end record
        \\
        \\type Maybe is union
        \\   none: ()
        \\   some: int
        \\end union
        \\
        \\type Vector of (val_type: type, len: int) is record
        \\   vals: array (0..<len) of val_type
        \\end record
    ;

    try expectProgramToParse(data);
}

test "record method call" {
    const data = "const new_point := p1:add (p2)";

    var p = initTestingParser(data);
    defer p.deinit();

    const stmt = try p.parseStmt();
    try expectFormatIgnoreWhitespace("(Expr CallOrIndex (Expr RecordMethod (Expr Variable p1) add) (Expr Variable p2))", stmt.?.binding_decl.val.?);
}

test "modules and imports" {
    const data =
        \\module IO is
        \\   procedure print_int of (val: int) is begin
        \\      print (val)
        \\   end procedure print_int
        \\
        \\   module Submodule is
        \\      function add of (x, y: float) return float is (x + y)
        \\      function sub of (x, y: float) return float is (x - y)
        \\      function div of (x, y: float) return float is (x / y)
        \\   end module Submodule
        \\end module IO
        \\
        \\import IO
        \\import IO using (print_int)
        \\import IO.Submodule
        \\import IO.Submodule using (add, sub)
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const program = try p.parseProgram();
    _ = program;
}

test "parametrized type instantiation" {
    const data =
        \\type Vector2 of (val: type) is record
        \\   p1, p2: val
        \\with
        \\   -- this specific function is blocked by parametrized type instantiation
        \\   function magnitude of (v: Vector2 (val)) return val is begin
        \\      return sqrt (p1 * p1 + p2 * p2)
        \\   end function magnitude
        \\end record
        \\
        \\procedure test is begin
        \\   const v1: Vector2 (int) := (1, 2)
        \\   const v2: Vector (float, 3) := (1., 2., 3.)
        \\end procedure
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const program = try p.parseProgram();

    try expectFormatIgnoreWhitespace("(Typ Parametrized Vector2 (Expr TypeLiteral (Typ int)))", program[1].proc_decl.body[0].binding_decl.typ.?);
    try expectFormatIgnoreWhitespace("(Typ Parametrized Vector (Expr TypeLiteral (Typ float)) (Expr IntLiteral 3))", program[1].proc_decl.body[1].binding_decl.typ.?);
}

test "enums" {
    const data =
        \\type Direction is enum of (left, right, up, down)
        \\type Cardinal is enum (uint8) of (north, south, east, west)
    ;

    var p = initTestingParser(data);
    defer p.deinit();

    const program = try p.parseProgram();
    _ = program;
}

test "parse the really big thing" {
    const file = try std.Io.Dir.cwd().openFile(io, "syntax.rct", .{});
    defer file.close(io);

    const len = (try file.stat(io)).size;
    var data = try gpa.allocSentinel(u8, len, 0);
    defer gpa.free(data);

    const read = try file.readPositionalAll(io, data, 0);
    std.debug.assert(len == read);
    data[len] = 0;

    try expectProgramToParse(data);
}
