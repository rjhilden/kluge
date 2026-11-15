const Parser = @This();

const std = @import("std");
const ArenaAllocator = std.heap.ArenaAllocator;

const ast = @import("ast.zig");
const Expr = ast.Expr;
const Stmt = ast.Stmt;
const CaseStmtArm = ast.Stmt.CaseStmtArm;
const CaseExprArm = ast.Expr.CaseExprArm;
const Pattern = ast.Pattern;
const Typ = ast.Typ;
const NameTypeBinding = ast.NameTypeBinding;
const BinaryOp = ast.BinaryOp;
const UnaryOp = ast.UnaryOp;
const Lexer = @import("Lexer.zig");
const Token = Lexer.Token;

lexer: Lexer,
arena: ArenaAllocator,
temp_allocator: ArenaAllocator,
// TODO: use this for good error reporting
/// Will be non-null with info if any parsing method returns an error
err: ?*const ParseError,

/// User-facing errors. Allocated in the same arena
const ParseError = struct {
    msg: []const u8,
    line: usize,
    col: usize,
};

pub const Error = Lexer.Error || error{
    TokenValParseError,
    FailedToParseExpected,
    MissingExpectedToken,
    MismatchedNames,
    InvalidOperator,
    UntypedUndefinedDecl,
    CannotInferType,
    UndefinedConst,
    EmptyParentheses,
    IllegalArrayRange,
    UntypedStatic,
    IllegalStatement,
    StatementMustDiverge,
};

pub fn init(arena: ArenaAllocator, temp_allocator: ArenaAllocator, data: [:0]const u8) Parser {
    return .{
        .lexer = .init(data),
        .arena = arena,
        .temp_allocator = temp_allocator,
        .err = null,
    };
}

/// Clears ALL memory allocated by this Parser, including the entire AST
pub fn deinit(self: *Parser) void {
    self.arena.deinit();
    self.temp_allocator.deinit();
}

pub fn parseProgram(self: *Parser) Error![]const Stmt {
    const decls = try self.parseZeroOrMoreSepBy(.newline, Stmt);
    for (decls) |stmt| {
        if (!stmt.isStaticDecl()) return Error.IllegalStatement;
    }

    return decls;
}

fn alloc(self: *Parser, val: anytype) *@TypeOf(val) {
    const ptr = self.arena.allocator().create(@TypeOf(val)) catch @panic("OOM");
    ptr.* = val;
    return ptr;
}

inline fn nextToken(self: *Parser) Lexer.Error!Token {
    return self.lexer.nextToken();
}

fn nextTokenSkipNewline(self: *Parser) Lexer.Error!Token {
    try self.discardTokenIfKind(.newline);
    return self.nextToken();
}

fn nextTokenIs(self: *Parser, kind: Token.Kind) Lexer.Error!?Token {
    const t = try self.lexer.nextToken();
    return if (t.kind == kind) t else null;
}

fn expectToken(self: *Parser, comptime expected: Token.Kind) Error!expected.valType() {
    const t = try self.nextToken();
    if (t.kind != expected) {
        std.debug.print("expected: {any}, got: {f}\n", .{ expected, t });
        return Error.MissingExpectedToken;
    }
    if (comptime expected.hasVal()) return t;
}

fn expectTokenSkipNewline(self: *Parser, comptime expected: Token.Kind) Error!expected.valType() {
    try self.discardTokenIfKind(.newline);
    return self.expectToken(expected);
}

inline fn peekToken(self: *const Parser) Lexer.Error!Token {
    return self.lexer.peekToken();
}

fn peekTokenSkipNewline(self: *const Parser) Lexer.Error!Token {
    var copy = self.*;
    try copy.discardTokenIfKind(.newline);
    return try copy.peekToken();
}

inline fn peekTokenIs(self: *const Parser, kind: Token.Kind) !bool {
    return (try self.peekToken()).kind == kind;
}

fn peekTokenSkipNewlineIs(self: *const Parser, kind: Token.Kind) !bool {
    var copy = self.*;
    try copy.discardTokenIfKind(.newline);
    return (try copy.peekToken()).kind == kind;
}

/// panics on error, only safe to call if the token has been peeked
inline fn discardToken(self: *Parser) void {
    _ = self.nextToken() catch @panic("you did a bad");
}

fn discardTokenSkipNewline(self: *Parser) void {
    self.discardTokenIfKind(.newline) catch @panic("you did a bad");
    _ = self.nextToken() catch @panic("you did a bad");
}

inline fn discardTokenIfKind(self: *Parser, kind: Token.Kind) !void {
    if (try self.peekTokenIs(kind)) self.discardToken();
}

fn parsedValType(T: type) type {
    return switch (T) {
        Stmt, Expr, Typ, CaseExprArm, Pattern => *T,
        NameTypeBinding => []NameTypeBinding,
        else => @compileError("invalid type passed to Parser.parsedValType"),
    };
}

fn expectParse(self: *Parser, T: type) Error!parsedValType(T) {
    return switch (T) {
        Stmt => try self.parseStmt() orelse Error.FailedToParseExpected,
        Expr => try self.parseExpr() orelse Error.FailedToParseExpected,
        Typ => try self.parseTyp() orelse Error.FailedToParseExpected,
        NameTypeBinding => try self.parseNameTypeBinding(),
        CaseExprArm => try parseCaseArm(CaseExprArm) orelse Error.FailedToParseExpected,
        Pattern => try self.parsePattern() orelse Error.FailedToParseExpected,
        else => @compileError("invalid type passed to Parser.expectParse"),
    };
}

/// parse zero or more of the given type, separated by the delimiter, trailing delimiter allowed
fn parseZeroOrMoreSepBy(self: *Parser, comptime delim: Token.Kind, T: type) Error![]T {
    const parseFn = switch (T) {
        Stmt => parseStmt,
        Expr => parseExpr,
        Typ => parseTyp,
        NameTypeBinding => parseNameTypeBinding,
        CaseStmtArm => parseCaseArm(CaseStmtArm),
        Pattern => parsePattern,
        else => @compileError("invalid type passed to Parser.parseZeroOrMoreSepBy"),
    };

    const arena = self.arena.allocator();
    var vals = std.ArrayList(T).empty;
    errdefer vals.clearAndFree(arena);

    while (true) {
        const next = try parseFn(self) orelse return vals.toOwnedSlice(arena) catch @panic("OOM");
        if (T == NameTypeBinding) {
            for (next) |v| {
                vals.append(arena, v) catch @panic("OOM");
            }
        } else {
            vals.append(arena, next.*) catch @panic("OOM");
        }

        if (try self.peekTokenIs(delim)) {
            self.discardToken();
        } else {
            return vals.toOwnedSlice(arena) catch @panic("OOM");
        }
    }
}

fn parseZeroOrMoreIdentifiers(self: *Parser) Error![]const []const u8 {
    const arena = self.arena.allocator();
    var list = std.ArrayList([]const u8).empty;

    while (true) {
        if (try self.peekTokenIs(.identifier)) {
            const t = self.nextToken() catch unreachable;
            list.append(arena, t.getVal()) catch @panic("OOM");
        } else {
            return list.toOwnedSlice(arena) catch @panic("OOM");
        }

        if (try self.peekTokenIs(.comma)) {
            self.discardToken();
        } else {
            return list.toOwnedSlice(arena) catch @panic("OOM");
        }
    }
}

/// parse zero or more of the given type, always terminated by the given terminator
fn parseZeroOrMoreTermBy(self: *Parser, comptime term: Token.Kind, T: type) Error![]T {
    const parseFn = switch (T) {
        Stmt => parseStmt,
        CaseStmtArm => parseCaseArm(CaseStmtArm),
        CaseExprArm => parseCaseArm(CaseExprArm),
        NameTypeBinding => parseNameTypeBinding,
        else => @compileError("invalid type passed to Parser.parseZeroOrMoreTermBy"),
    };

    const arena = self.arena.allocator();
    var vals = std.ArrayList(T).empty;
    errdefer vals.clearAndFree(arena);

    while (true) {
        const backup = self.*;
        const next = try parseFn(self) orelse {
            self.* = backup;
            return vals.toOwnedSlice(arena) catch @panic("OOM");
        };

        try self.expectToken(term);
        if (T == NameTypeBinding) {
            for (next) |val| vals.append(arena, val) catch @panic("OOM");
        } else {
            vals.append(arena, next.*) catch @panic("OOM");
        }
    }
}

pub fn parseStmt(self: *Parser) Error!?*Stmt {
    const t = try self.peekTokenSkipNewline();

    const val: Stmt = val: switch (t.kind) {
        .kw_function => {
            self.discardTokenSkipNewline();

            const name_tok = try self.expectTokenSkipNewline(.identifier);

            var args: ?[]NameTypeBinding = null;
            if (try self.peekTokenSkipNewlineIs(.kw_of)) {
                self.discardTokenSkipNewline();

                try self.expectTokenSkipNewline(.lparen);
                const parsed_args = try self.parseZeroOrMoreSepBy(.comma, NameTypeBinding);
                if (parsed_args.len > 0) args = parsed_args;
                try self.expectTokenSkipNewline(.rparen);
            }

            try self.expectTokenSkipNewline(.kw_return);
            const ret_typ = try self.expectParse(Typ);
            try self.expectTokenSkipNewline(.kw_is);

            const next = try self.peekTokenSkipNewline();
            switch (next.kind) {
                .lparen => {
                    self.discardTokenSkipNewline();

                    const body = try self.expectParse(Expr);
                    try self.expectTokenSkipNewline(.rparen);

                    break :val .{ .fn_decl = .{
                        .name = name_tok.getVal(),
                        .args = args,
                        .ret_typ = ret_typ,
                        .body = .{ .expr = body },
                    } };
                },
                .kw_begin => {
                    self.discardTokenSkipNewline();

                    const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
                    try self.expectTokenSkipNewline(.kw_end);
                    try self.expectTokenSkipNewline(.kw_function);

                    const last = try self.peekToken();
                    if (last.kind == .identifier) {
                        self.discardToken();
                        if (!std.mem.eql(u8, name_tok.getVal(), last.getVal())) {
                            return Error.MismatchedNames;
                        }
                    }

                    break :val .{ .fn_decl = .{
                        .name = name_tok.getVal(),
                        .args = args,
                        .ret_typ = ret_typ,
                        .body = .{ .block = body },
                    } };
                },
                else => return Error.MissingExpectedToken,
            }
        },
        .kw_procedure => {
            self.discardTokenSkipNewline();

            const name_tok = try self.expectTokenSkipNewline(.identifier);

            var args: ?[]NameTypeBinding = null;
            if (try self.peekTokenSkipNewlineIs(.kw_of)) {
                self.discardTokenSkipNewline();

                try self.expectTokenSkipNewline(.lparen);
                const parsed_args = try self.parseZeroOrMoreSepBy(.comma, NameTypeBinding);
                if (parsed_args.len > 0) args = parsed_args;
                try self.expectTokenSkipNewline(.rparen);
            }

            try self.expectTokenSkipNewline(.kw_is);
            try self.expectTokenSkipNewline(.kw_begin);
            const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            try self.expectTokenSkipNewline(.kw_end);
            try self.expectTokenSkipNewline(.kw_procedure);

            const last = try self.peekToken();
            if (last.kind == .identifier) {
                self.discardToken();
                if (!std.mem.eql(u8, name_tok.getVal(), last.getVal())) {
                    return Error.MismatchedNames;
                }
            }

            break :val .{ .proc_decl = .{
                .name = name_tok.getVal(),
                .args = args,
                .body = body,
            } };
        },
        .kw_module => {
            self.discardTokenSkipNewline();

            const name_tok = try self.expectTokenSkipNewline(.identifier);
            try self.expectTokenSkipNewline(.kw_is);

            const decls = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            for (decls) |stmt| {
                if (!stmt.isStaticDecl()) return Error.IllegalStatement;
            }

            try self.expectToken(.kw_end);
            try self.expectToken(.kw_module);

            const end_tok = try self.expectTokenSkipNewline(.identifier);
            if (!std.mem.eql(u8, name_tok.getVal(), end_tok.getVal())) return Error.MismatchedNames;

            break :val .{ .module_decl = .{
                .name = name_tok.getVal(),
                .decls = decls,
            } };
        },
        .kw_static, .kw_const, .kw_mut => {
            self.discardTokenSkipNewline();

            var mutability_tok = t;
            var static = false;
            if (t.kind == .kw_static) {
                static = true;
                mutability_tok = try self.nextTokenSkipNewline();
            }

            const mutable = mutability_tok.kind == .kw_mut;
            const lhs = try self.expectParse(Pattern);

            var typ: ?*Typ = null;
            if (try self.peekTokenSkipNewlineIs(.colon)) {
                self.discardTokenSkipNewline();
                typ = try self.expectParse(Typ);
            }

            if (try self.peekTokenSkipNewlineIs(.operator)) {
                const assign = try self.expectTokenSkipNewline(.operator);
                if (!BinaryOp.fromStringIs(assign.getVal(), .assign)) return Error.InvalidOperator;

                const expr = try self.expectParse(Expr);
                break :val .{ .binding_decl = .{
                    .static = static,
                    .mutable = mutable,
                    .lhs = lhs,
                    .typ = typ,
                    .val = expr,
                } };
            }

            if (typ == null) return Error.UntypedUndefinedDecl;
            if (!mutable) return Error.UndefinedConst;

            break :val .{ .binding_decl = .{
                .static = static,
                .mutable = true,
                .lhs = lhs,
                .typ = typ,
                .val = null,
            } };
        },
        .kw_import => {
            self.discardTokenSkipNewline();

            const module_name = try self.expectParse(Expr);

            var usings: ?[]const []const u8 = null;
            if (try self.peekTokenSkipNewlineIs(.kw_using)) {
                self.discardTokenSkipNewline();
                try self.expectTokenSkipNewline(.lparen);

                usings = try self.parseZeroOrMoreIdentifiers();
                if (usings) |u| {
                    if (u.len == 0) usings = null;
                }

                try self.expectTokenSkipNewline(.rparen);
            }

            break :val .{ .import_stmt = .{
                .module_name = module_name,
                .usings = usings,
            } };
        },
        .identifier => {
            // don't discard this one, send it into parseExpr
            const lhs = try self.parseExpr() orelse return null;

            if (try self.peekTokenSkipNewlineIs(.operator)) {
                const op_tok = self.nextTokenSkipNewline() catch unreachable;
                const op = BinaryOp.fromString(op_tok.getVal()) orelse return Error.InvalidOperator;
                if (!op.isAssignment()) return Error.InvalidOperator;
                const rhs = try self.expectParse(Expr);

                break :val .{ .reassignment = .{
                    .lhs = lhs,
                    .rhs = rhs,
                    .op = op,
                } };
            }

            if (lhs.* == .call_or_index) {
                const info = lhs.call_or_index;
                break :val .{ .proc_call = .{
                    .proc = info.val,
                    .args = info.args,
                } };
            }

            @panic("idk what to do here or if there is anythign but returning an error");
        },
        .kw_discard => {
            self.discardTokenSkipNewline();

            const function = try self.expectParse(Expr);
            if (function.* != .call_or_index) return Error.FailedToParseExpected;

            const info = function.call_or_index;
            break :val .{ .discard_fn_call = .{
                .function = info.val,
                .args = info.args,
            } };
        },
        .kw_type => {
            self.discardTokenSkipNewline();
            const name_tok = try self.expectTokenSkipNewline(.identifier);

            var parameters: ?[]NameTypeBinding = null;
            if (try self.peekTokenSkipNewlineIs(.kw_of)) {
                self.discardTokenSkipNewline();

                try self.expectTokenSkipNewline(.lparen);
                parameters = try self.parseZeroOrMoreSepBy(.comma, NameTypeBinding);
                try self.expectTokenSkipNewline(.rparen);
            }
            try self.expectTokenSkipNewline(.kw_is);
            const typ = try self.expectParse(Typ);

            break :val .{ .typedef = .{
                .name = name_tok.getVal(),
                .parameters = parameters,
                .typ = typ,
            } };
        },
        .kw_if => {
            self.discardTokenSkipNewline();

            const cond = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_then);
            try self.expectToken(.newline);

            const then = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            const next = try self.peekToken();

            switch (next.kind) {
                .kw_end => {
                    self.discardToken();
                    try self.expectToken(.kw_if);

                    break :val .{ .if_stmt = .{
                        .cond = cond,
                        .then = then,
                        .@"else" = null,
                    } };
                },
                .kw_else => {
                    self.discardToken();

                    if (try self.peekTokenIs(.kw_if)) {
                        const @"else" = try self.expectParse(Stmt);
                        if (@"else".* != .if_stmt) return Error.FailedToParseExpected;

                        break :val .{ .if_stmt = .{
                            .cond = cond,
                            .then = then,
                            .@"else" = .{ .@"if" = &@"else".if_stmt },
                        } };
                    }

                    try self.expectToken(.newline);
                    const @"else" = try self.parseZeroOrMoreTermBy(.newline, Stmt);
                    try self.expectToken(.kw_end);
                    try self.expectToken(.kw_if);

                    break :val .{ .if_stmt = .{
                        .cond = cond,
                        .then = then,
                        .@"else" = .{ .block = @"else" },
                    } };
                },
                else => return Error.MissingExpectedToken,
            }
        },
        .kw_case => {
            self.discardTokenSkipNewline();

            const case_val = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_is);

            const arms = try self.parseZeroOrMoreTermBy(.newline, CaseStmtArm);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_case);

            break :val .{ .case_stmt = .{
                .val = case_val,
                .arms = arms,
            } };
        },
        .kw_return => {
            self.discardTokenSkipNewline();
            const expr = try self.expectParse(Expr);

            break :val .{ .return_stmt = expr };
        },
        .kw_for => {
            self.discardTokenSkipNewline();
            const loop_pat = try self.expectParse(Pattern);

            const next = try self.nextTokenSkipNewline();
            const loop_val: Stmt.LoopVal = switch (next.kind) {
                .kw_in => .{ .in = try self.expectParse(Expr) },
                .kw_of => .{ .of = try self.expectParse(Typ) },
                else => return Error.MissingExpectedToken,
            };

            try self.expectTokenSkipNewline(.kw_loop);
            try self.expectToken(.newline);

            const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_loop);

            break :val .{ .for_loop = .{
                .loop_pat = loop_pat,
                .val = loop_val,
                .body = body,
            } };
        },
        .kw_while => {
            self.discardTokenSkipNewline();

            const cond = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_loop);
            try self.expectToken(.newline);

            const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_loop);

            break :val .{ .while_loop = .{
                .cond = cond,
                .body = body,
            } };
        },
        .kw_loop => {
            self.discardTokenSkipNewline();
            try self.expectToken(.newline);

            const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_loop);

            break :val .{ .loop = body };
        },
        .kw_exit => {
            self.discardTokenSkipNewline();
            break :val .{ .exit_stmt = .{} };
        },
        .kw_continue => {
            self.discardTokenSkipNewline();
            break :val .{ .continue_stmt = .{} };
        },
        else => return null,
    };

    if (try self.peekTokenSkipNewlineIs(.kw_when)) {
        self.discardTokenSkipNewline();

        const cond = try self.expectParse(Expr);
        return self.alloc(Stmt{ .when_stmt = .{
            .stmt = self.alloc(val),
            .cond = cond,
        } });
    }

    return self.alloc(val);
}

/// Parses one set of `name, name2, ... : type1`
fn parseNameTypeBinding(self: *Parser) Error!?[]NameTypeBinding {
    defer _ = self.temp_allocator.reset(.free_all);
    const temp = self.temp_allocator.allocator();
    const arena = self.arena.allocator();

    var names = std.ArrayList([]const u8).empty;

    const first = try self.nextTokenIs(.identifier) orelse return null;
    names.append(temp, first.getVal()) catch @panic("OOM");

    while (self.peekToken()) |t| {
        if (t.kind != .comma) break;
        _ = self.nextToken() catch unreachable;

        const next = try self.nextTokenIs(.identifier) orelse break;
        names.append(temp, next.getVal()) catch @panic("OOM");
    } else |err| return err;

    try self.expectToken(.colon);
    const typ = try self.expectParse(Typ);

    var args = arena.alloc(NameTypeBinding, names.items.len) catch @panic("OOM");
    for (names.items, 0..) |name, i| {
        args[i] = .{ .name = name, .typ = typ };
    }

    return args;
}

pub fn parseExpr(self: *Parser) Error!?*Expr {
    return self.parseExprPratt(0);
}

fn parseExprPratt(self: *Parser, min_precedence: i32) Error!?*Expr {
    const base = try self.parseExprBase() orelse return null;
    var val = try self.parseExprTrailing(base);

    while (true) {
        const next = try self.peekTokenSkipNewline();
        if (next.kind == .kw_is) {
            // HACK: a peek(n) would be better
            var copy = self.*;
            copy.discardTokenSkipNewline();
            if (try copy.peekTokenIs(.newline)) break;

            self.discardTokenSkipNewline();
            const pat = try self.expectParse(Pattern);

            val = self.alloc(Expr{ .is_expr = .{
                .expr = val,
                .pattern = pat,
            } });
            break;
        }
        if (next.kind != .operator) break;

        const op = BinaryOp.fromString(next.getVal()) orelse break;
        const precedence = op.precedence() orelse break; // TODO: not sure if correct

        if (precedence < min_precedence) break;
        self.discardTokenSkipNewline();

        const rhs = try self.parseExprPratt(precedence + 1) orelse return Error.FailedToParseExpected;

        if (op.isRange()) {
            val = self.alloc(Expr{ .range = .{
                .start = val,
                .end = .{
                    .val = rhs,
                    .inclusive = op == .range_inclusive,
                },
            } });
        } else {
            val = self.alloc(Expr{ .binary_op = .{
                .lhs = val,
                .rhs = rhs,
                .op = op,
            } });
        }
    }

    return val;
}

// TODO: unary operator, negative number should not lex as negative number
/// parse all non-left-recursive Exprs
fn parseExprBase(self: *Parser) Error!?*Expr {
    const t = try self.peekTokenSkipNewline();

    const val: Expr = val: switch (t.kind) {
        .int_literal => {
            self.discardTokenSkipNewline();
            const parsed = std.fmt.parseInt(i64, t.getVal(), 0);
            break :val .{ .int_literal = parsed catch return Error.TokenValParseError };
        },
        .float_literal => {
            self.discardTokenSkipNewline();
            const parsed = std.fmt.parseFloat(f64, t.getVal());
            break :val .{ .float_literal = parsed catch return Error.TokenValParseError };
        },
        .bool_literal => {
            self.discardTokenSkipNewline();
            break :val .{ .bool_literal = std.mem.eql(u8, "true", t.getVal()) };
        },
        .string_literal => {
            self.discardTokenSkipNewline();
            break :val .{ .string_literal = t.getVal() };
        },
        .type => {
            const typ = try self.parseTyp() orelse return Error.FailedToParseExpected;
            break :val .{ .type_literal = typ };
        },
        .identifier => {
            self.discardTokenSkipNewline();

            if (try self.peekTokenSkipNewlineIs(.rarrow)) {
                self.discardTokenSkipNewline();

                const rhs = try self.expectParse(Expr);
                break :val .{ .name_association = .{
                    .name = t.getVal(),
                    .val = rhs,
                } };
            }

            break :val .{ .variable = t.getVal() };
        },
        .kw_in, .kw_out => {
            self.discardTokenSkipNewline();

            var read = false;
            var write = false;

            if (t.kind == .kw_in) {
                read = true;
                const next = try self.peekTokenSkipNewline();
                if (next.kind == .kw_out) {
                    self.discardTokenSkipNewline();
                    write = true;
                }
            } else {
                write = true;
            }

            const val = try self.expectParse(Expr);
            break :val .{ .reference = .{
                .val = val,
                .read = read,
                .write = write,
            } };
        },
        .lparen => {
            self.discardTokenSkipNewline();

            const exprs = try self.parseZeroOrMoreSepBy(.comma, Expr);
            try self.expectTokenSkipNewline(.rparen);

            if (exprs.len == 1) break :val exprs[0];

            break :val .{ .compound_literal = exprs };
        },

        .kw_if => {
            self.discardTokenSkipNewline();

            const cond = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_then);
            const then_case = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_else);
            const else_case = try self.expectParse(Expr);

            break :val .{ .if_expr = .{
                .cond = cond,
                .then = then_case,
                .@"else" = else_case,
            } };
        },
        .kw_case => {
            self.discardTokenSkipNewline();

            const case_val = try self.expectParse(Expr);
            try self.expectTokenSkipNewline(.kw_is);

            const arms = try self.parseZeroOrMoreTermBy(.newline, CaseExprArm);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_case);

            break :val .{ .case_expr = .{
                .val = case_val,
                .arms = arms,
            } };
        },
        .dot => {
            self.discardTokenSkipNewline();

            const name_tok = try self.expectToken(.identifier);

            var args: ?[]const Expr = null;
            if (try self.peekTokenSkipNewlineIs(.lparen)) {
                self.discardTokenSkipNewline();
                args = try self.parseZeroOrMoreSepBy(.comma, Expr);
                try self.expectTokenSkipNewline(.rparen);
            }

            break :val .{ .inferred_variant = .{
                .name = name_tok.getVal(),
                .args = args,
            } };
        },
        .kw_begin => {
            self.discardTokenSkipNewline();
            try self.expectToken(.newline);

            const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_with);
            const val = try self.expectParse(Expr);

            break :val .{ .block_expr = .{
                .body = body,
                .val = val,
            } };
        },
        .operator => {
            self.discardTokenSkipNewline();

            const unary_op = UnaryOp.fromString(t.getVal()) orelse return Error.InvalidOperator;
            // HACK: 100 is completely arbitrary, unary ops just have to have the highest precedence
            const expr = try self.parseExprPratt(100) orelse return Error.FailedToParseExpected;

            break :val .{ .unary_op = .{
                .expr = expr,
                .op = unary_op,
            } };
        },
        else => return null,
    };

    return self.alloc(val);
}

/// parse Exprs trailing off the input base Expr, like call/index or record field accessing
fn parseExprTrailing(self: *Parser, base: *Expr) Error!*Expr {
    var val: *Expr = base;
    parse_loop: while (true) {
        // first check the immediate next token
        const next = try self.peekToken();
        switch (next.kind) {
            .dot => {
                self.discardToken();

                const name_tok = try self.expectToken(.identifier);
                val = self.alloc(Expr{ .record_field = .{
                    .record = val,
                    .field_name = name_tok.getVal(),
                } });
            },
            .colon => {
                self.discardToken();

                const name_tok = try self.expectToken(.identifier);
                val = self.alloc(Expr{ .record_method_call_beginning = .{
                    .record = val,
                    .method_name = name_tok.getVal(),
                } });
            },
            .lparen => {
                self.discardToken();

                const args = try self.parseZeroOrMoreSepBy(.comma, Expr);
                try self.expectTokenSkipNewline(.rparen);

                val = self.alloc(Expr{ .call_or_index = .{
                    .val = val,
                    .args = args,
                } });
            },
            .operator => {
                if (!UnaryOp.fromStringIs(next.getVal(), .range_open)) return val;

                self.discardToken();
                val = self.alloc(Expr{ .range = .{
                    .start = val,
                    .end = null,
                } });
            },
            else => {
                // now check for the next token after newlines
                const next_skip_newline = try self.peekTokenSkipNewline();
                switch (next_skip_newline.kind) {
                    .kw_orelse => {
                        self.discardTokenSkipNewline();

                        if (try self.parseExpr()) |else_expr| {
                            val = self.alloc(Expr{ .orelse_expr = .{
                                .expr = val,
                                .@"else" = .{ .else_expr = else_expr },
                            } });
                        } else if (try self.parseStmt()) |else_stmt| {
                            if (!else_stmt.diverges()) return Error.StatementMustDiverge;
                            val = self.alloc(Expr{ .orelse_expr = .{
                                .expr = val,
                                .@"else" = .{ .else_stmt = else_stmt },
                            } });
                        } else return Error.FailedToParseExpected;
                    },
                    else => break :parse_loop,
                }
            },
        }
    }

    return val;
}

pub fn parseTyp(self: *Parser) Error!?*Typ {
    const t = try self.peekTokenSkipNewline();

    const val: Typ = val: switch (t.kind) {
        .type => {
            self.discardTokenSkipNewline();
            if (std.mem.startsWith(u8, t.getVal(), "int")) {
                const bits_str = std.mem.cutPrefix(u8, t.getVal(), "int") orelse unreachable;
                const bits = if (bits_str.len == 0)
                    null
                else
                    std.meta.stringToEnum(Typ.IntBits, bits_str) orelse @panic("illegal type token");

                break :val .{ .int = .{
                    .signed = true,
                    .bits = bits,
                } };
            } else if (std.mem.startsWith(u8, t.getVal(), "uint")) {
                const bits_str = std.mem.cutPrefix(u8, t.getVal(), "uint") orelse unreachable;
                const bits = if (bits_str.len == 0)
                    null
                else
                    std.meta.stringToEnum(Typ.IntBits, bits_str) orelse @panic("illegal type token");

                break :val .{ .int = .{
                    .signed = false,
                    .bits = bits,
                } };
            } else if (std.mem.startsWith(u8, t.getVal(), "float")) {
                const bits_str = std.mem.cutPrefix(u8, t.getVal(), "float") orelse unreachable;
                const bits = if (bits_str.len == 0)
                    null
                else
                    std.meta.stringToEnum(Typ.FloatBits, bits_str) orelse @panic("illegal type token");

                break :val .{ .float = .{ .bits = bits } };
            } else {
                std.debug.assert(std.mem.startsWith(u8, t.getVal(), "bool"));
                break :val .{ .bool = .{} };
            }
        },
        .identifier => {
            self.discardTokenSkipNewline();

            if (try self.peekTokenIs(.dot)) {
                self.discardToken();
                const gpa = self.arena.allocator();
                var module_list = std.ArrayList([]const u8).empty;
                module_list.append(gpa, t.getVal()) catch @panic("OOM");

                while (true) {
                    const next = try self.expectToken(.identifier);
                    if (try self.peekTokenIs(.dot)) {
                        self.discardToken();
                        module_list.append(gpa, next.getVal()) catch @panic("OOM");
                    } else {
                        break :val .{ .module_type = .{
                            .modules = module_list.toOwnedSlice(gpa) catch @panic("OOM"),
                            .identifier = t.getVal(),
                        } };
                    }
                }
            }

            if (!try self.peekTokenIs(.lparen)) {
                break :val .{ .nominal = t.getVal() };
            }
            self.discardToken();

            const vals = try self.parseZeroOrMoreSepBy(.comma, Expr);
            try self.expectTokenSkipNewline(.rparen);

            break :val .{ .parametrized = .{
                .name = t.getVal(),
                .vals = vals,
            } };
        },
        .kw_type => {
            self.discardTokenSkipNewline();
            break :val .{ .typ = .{} };
        },
        .kw_in, .kw_out => {
            self.discardTokenSkipNewline();

            var read = false;
            var write = false;

            if (t.kind == .kw_in) {
                read = true;
                const next = try self.peekTokenSkipNewline();
                if (next.kind == .kw_out) {
                    self.discardTokenSkipNewline();
                    write = true;
                }
            } else {
                write = true;
            }

            const referee = try self.expectParse(Typ);
            break :val .{ .reference = .{
                .referee = referee,
                .read = read,
                .write = write,
            } };
        },
        .lparen => {
            self.discardTokenSkipNewline();

            const types = try self.parseZeroOrMoreSepBy(.comma, Typ);
            try self.expectTokenSkipNewline(.rparen);
            break :val .{ .tuple = types };
        },
        .kw_array => {
            self.discardTokenSkipNewline();

            var range: ?*Expr.RangeExpr = null;
            if (try self.peekTokenIs(.lparen)) {
                self.discardToken();
                const range_expr = try self.expectParse(Expr);
                if (range_expr.* != .range) return Error.FailedToParseExpected;
                try self.expectToken(.rparen);

                range = self.alloc(range_expr.range);
            }

            try self.expectTokenSkipNewline(.kw_of);
            const elem_typ = try self.expectParse(Typ);

            break :val .{ .array = .{
                .range = range,
                .elem_typ = elem_typ,
            } };
        },
        .kw_enum => {
            self.discardTokenSkipNewline();

            var backing_int: ?*const Typ = null;
            if (try self.peekTokenSkipNewlineIs(.lparen)) {
                self.discardTokenSkipNewline();

                backing_int = try self.expectParse(Typ);
                try self.expectTokenSkipNewline(.rparen);
            }

            try self.expectTokenSkipNewline(.kw_of);
            try self.expectTokenSkipNewline(.lparen);
            // const variants = try self.parseZeroOrMoreIdentifiers();
            const variants = try self.parseZeroOrMoreSepBy(.comma, Expr);
            try self.expectTokenSkipNewline(.rparen);

            break :val .{ .discrete = .{
                .backing_int = backing_int,
                .variants = variants,
            } };
        },
        .kw_record => {
            self.discardTokenSkipNewline();

            try self.expectToken(.newline);
            const fields = try self.parseZeroOrMoreTermBy(.newline, NameTypeBinding);

            var decls: []Stmt = &.{};
            if (try self.peekTokenIs(.kw_with)) {
                self.discardToken();
                decls = try self.parseZeroOrMoreTermBy(.newline, Stmt);
                for (decls) |stmt| {
                    if (!stmt.isStaticDecl()) return Error.IllegalStatement;
                }
            }
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_record);

            break :val .{ .record = .{
                .fields = fields,
                .decls = decls,
            } };
        },
        .kw_union => {
            self.discardTokenSkipNewline();

            try self.expectToken(.newline);
            const variants = try self.parseZeroOrMoreTermBy(.newline, NameTypeBinding);

            var decls: []Stmt = &.{};
            if (try self.peekTokenIs(.kw_with)) {
                self.discardToken();
                decls = try self.parseZeroOrMoreTermBy(.newline, Stmt);
                for (decls) |stmt| {
                    if (!stmt.isStaticDecl()) return Error.IllegalStatement;
                }
            }
            try self.expectToken(.kw_end);
            try self.expectToken(.kw_union);

            break :val .{ .@"union" = .{
                .variants = variants,
                .decls = decls,
            } };
        },
        else => return null,
    };

    return self.alloc(val);
}

pub fn parsePattern(self: *Parser) Error!?*Pattern {
    const t = try self.peekTokenSkipNewline();

    const val: Pattern = val: switch (t.kind) {
        .identifier => {
            self.discardTokenSkipNewline();
            if (std.mem.eql(u8, t.getVal(), "_")) {
                break :val .{ .wildcard = .{} };
            }

            if (!try self.peekTokenIs(.lparen)) {
                break :val .{ .variable = t.getVal() };
            }
            self.discardToken();

            const args = try self.parseZeroOrMoreSepBy(.comma, Pattern);
            try self.expectTokenSkipNewline(.rparen);
            break :val .{ .binding = .{
                .identifier = t.getVal(),
                .args = args,
            } };
        },
        .lparen => {
            self.discardTokenSkipNewline();

            const pats = try self.parseZeroOrMoreSepBy(.comma, Pattern);
            try self.expectTokenSkipNewline(.rparen);

            break :val .{ .tuple = pats };
        },
        .int_literal => {
            self.discardTokenSkipNewline();

            const parsed = std.fmt.parseInt(i64, t.getVal(), 0);
            break :val .{ .literal = .{ .int = parsed catch return Error.TokenValParseError } };
        },
        .float_literal => {
            self.discardTokenSkipNewline();

            const parsed = std.fmt.parseFloat(f64, t.getVal());
            break :val .{ .literal = .{ .float = parsed catch return Error.TokenValParseError } };
        },
        .bool_literal => {
            self.discardTokenSkipNewline();

            const parsed = std.mem.eql(u8, "true", t.getVal());
            break :val .{ .literal = .{ .boolean = parsed } };
        },
        .string_literal => {
            self.discardTokenSkipNewline();

            break :val .{ .literal = .{ .string = t.getVal() } };
        },
        else => return null,
    };

    return self.alloc(val);
}

fn parseCaseArm(T: type) fn (*Parser) Error!?*T {
    return switch (T) {
        CaseStmtArm => struct {
            pub fn func(self: *Parser) Error!?*CaseStmtArm {
                const pat = try self.parsePattern() orelse return null;

                var cond: ?*Expr = null;
                var next = try self.nextTokenSkipNewline();
                if (next.kind == .kw_if) {
                    cond = try self.expectParse(Expr);
                    next = try self.nextTokenSkipNewline();
                }
                if (next.kind != .rarrow) return Error.MissingExpectedToken;

                if (try self.peekTokenIs(.kw_begin)) {
                    self.discardToken();
                    const body = try self.parseZeroOrMoreTermBy(.newline, Stmt);
                    try self.expectToken(.kw_end);

                    return self.alloc(CaseStmtArm{
                        .pat = pat,
                        .cond = cond,
                        .body = .{ .block = body },
                    });
                }

                const stmt = try self.expectParse(Stmt);
                return self.alloc(CaseStmtArm{
                    .pat = pat,
                    .cond = cond,
                    .body = .{ .stmt = stmt },
                });
            }
        }.func,
        CaseExprArm => struct {
            pub fn func(self: *Parser) Error!?*CaseExprArm {
                const pat = try self.parsePattern() orelse return null;

                var cond: ?*Expr = null;
                var next = try self.nextTokenSkipNewline();
                if (next.kind == .kw_if) {
                    cond = try self.expectParse(Expr);
                    next = try self.nextTokenSkipNewline();
                }

                if (next.kind != .rarrow) return Error.MissingExpectedToken;
                const body = try self.expectParse(Expr);

                return self.alloc(CaseExprArm{
                    .pat = pat,
                    .cond = cond,
                    .body = body,
                });
            }
        }.func,
        else => @compileError("invalid type passed to Parser.parseCaseArm"),
    };
}
