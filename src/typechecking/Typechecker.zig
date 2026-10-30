const Typechecker = @This();

const std = @import("std");
const parsing = @import("parsing");
const typed_ast = @import("typed_ast.zig");
const ResolvedType = typed_ast.ResolvedType;
const TypedStmt = typed_ast.TypedStmt;
const TypedExpr = typed_ast.TypedExpr;

pub const SymbolMap = std.StringHashMap(ResolvedType);

gpa: std.mem.Allocator,
program: []const parsing.ast.Stmt,
symbols: std.ArrayList(SymbolMap),

pub const TypeError = error{
    MismatchedTypes,
    SymbolNotDefined,
};

pub fn init(gpa: std.mem.Allocator, program: []const parsing.ast.Stmt) Typechecker {
    return .{
        .gpa = gpa,
        .program = program,
        .symbols = .empty,
    };
}

pub fn typecheckProgram(self: *Typechecker) TypeError![]const TypedStmt {
    _ = self;
}
