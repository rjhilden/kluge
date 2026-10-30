const Lexer = @This();

const std = @import("std");

data: [:0]const u8,
index: usize,

pub const Token = struct {
    start: usize = 0,
    val: ?[]const u8 = null,
    kind: Kind = undefined,

    pub fn getVal(self: *const Token) []const u8 {
        if (self.kind.hasVal()) return self.val.?;
        @panic("token does not have a val");
    }

    pub const Kind = enum {
        // these have a value
        identifier,
        operator,

        type,
        int_literal,
        float_literal,
        bool_literal,
        string_literal,

        // everything below does not have a value
        lparen,
        rparen,
        dot,
        comma,
        colon,
        rarrow,
        newline,

        kw_function,
        kw_procedure,
        kw_import,
        kw_module,
        kw_using,
        kw_static,
        kw_const,
        kw_mut,
        kw_of,
        kw_in,
        kw_out,
        kw_return,
        kw_discard,
        kw_begin,
        kw_end,
        kw_is,
        kw_if,
        kw_then,
        kw_else,
        kw_orelse,
        kw_when,
        kw_with,
        kw_for,
        kw_while,
        kw_loop,
        kw_exit,
        kw_continue,
        kw_type,
        kw_array,
        kw_enum,
        kw_record,
        kw_union,
        kw_case,

        eof,

        pub fn hasVal(self: Kind) bool {
            return switch (self) {
                .identifier, .operator, .type, .int_literal, .float_literal, .bool_literal, .string_literal => true,
                else => false,
            };
        }

        pub fn valType(comptime self: Kind) type {
            return if (self.hasVal()) Token else void;
        }
    };

    pub fn format(self: Token, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.kind.hasVal()) {
            try writer.print("{s}: '{s}'", .{ @tagName(self.kind), self.val.? });
        } else {
            try writer.print("{s}", .{@tagName(self.kind)});
        }
    }
};

pub const Error = error{
    IllegalCharacter,
    UnterminatedBlockComment,
    UnterminatedStringLiteral,
};

pub fn init(data: [:0]const u8) Lexer {
    return .{ .data = data, .index = 0 };
}

pub fn nextToken(self: *Lexer) Error!Token {
    const States = enum {
        start,
        word,
        integer,
        floating_start,
        floating_cont,
        string,
        dot,
        colon,
        single_minus,
        equals,
        operator,
        line_comment,
        block_comment,
        block_comment_single_slash,
        carriage_return,
    };

    var token = Token{};
    state: switch (States.start) {
        .start => {
            token.start = self.index;
            switch (self.data[self.index]) {
                0 => {
                    token.kind = .eof;
                    return token;
                },
                ' ', '\t' => {
                    self.index += 1;
                    continue :state .start;
                },
                'a'...'z', 'A'...'Z', '_' => {
                    self.index += 1;
                    continue :state .word;
                },
                '0'...'9' => {
                    self.index += 1;
                    continue :state .integer;
                },
                '\"' => {
                    self.index += 1;
                    token.start += 1;
                    continue :state .string;
                },
                '\r' => {
                    self.index += 1;
                    continue :state .carriage_return;
                },
                '\n' => {
                    self.index += 1;

                    const next = try self.peekToken();
                    if (next.kind == .newline) {
                        self.index = next.start;
                        continue :state .start;
                    }

                    token.kind = .newline;
                    return token;
                },
                '(' => {
                    self.index += 1;
                    token.kind = .lparen;
                    return token;
                },
                ')' => {
                    self.index += 1;
                    token.kind = .rparen;
                    return token;
                },
                '.' => {
                    self.index += 1;
                    continue :state .dot;
                },
                ',' => {
                    self.index += 1;
                    token.kind = .comma;
                    return token;
                },
                ':' => {
                    self.index += 1;
                    continue :state .colon;
                },
                '-' => {
                    self.index += 1;
                    continue :state .single_minus;
                },
                '=' => {
                    self.index += 1;
                    continue :state .equals;
                },
                '+', '*', '/', '%', '<', '>', '~', '&', '|', '^' => {
                    self.index += 1;
                    continue :state .operator;
                },
                else => |c| {
                    std.debug.print("unimplemented char at index {d}: '{c}'\n", .{ self.index, c });
                    return Error.IllegalCharacter;
                },
            }
        },

        .word => switch (self.data[self.index]) {
            'a'...'z', 'A'...'Z', '0'...'9', '_', '\'' => {
                self.index += 1;
                continue :state .word;
            },
            else => {
                token.val = self.data[token.start..self.index];
                token.kind = keyword_map.get(token.val.?) orelse .identifier;
                return token;
            },
        },

        .integer => switch (self.data[self.index]) {
            '0'...'9' => {
                self.index += 1;
                continue :state .integer;
            },
            '.' => {
                self.index += 1;
                continue :state .floating_start;
            },
            else => {
                token.val = self.data[token.start..self.index];
                token.kind = .int_literal;
                return token;
            },
        },

        // need to check if there is a dot immediately following the dot that
        // put us in this state, because if so it's an operator not a decimal
        .floating_start => switch (self.data[self.index]) {
            '.' => {
                // however, if there is ANOTHER dot after, then the first dot
                // was in fact a decimal and NOW we're lexing an operator.
                //
                // e.g. '0...<.1' lexes the same as '0.  ..<  .1'
                if (self.data[self.index + 1] == '.') {
                    token.val = self.data[token.start..self.index];
                    token.kind = .float_literal;
                    return token;
                }

                self.index -= 1;
                token.val = self.data[token.start..self.index];
                token.kind = .int_literal;
                return token;
            },
            else => continue :state .floating_cont,
        },

        .floating_cont => switch (self.data[self.index]) {
            '0'...'9' => {
                self.index += 1;
                continue :state .floating_cont;
            },
            else => {
                token.val = self.data[token.start..self.index];
                token.kind = .float_literal;
                return token;
            },
        },

        .string => switch (self.data[self.index]) {
            '\n' => return Error.UnterminatedStringLiteral,
            '\"' => {
                token.val = self.data[token.start..self.index];
                token.kind = .string_literal;
                self.index += 1;
                return token;
            },
            else => {
                self.index += 1;
                continue :state .string;
            },
        },

        .dot => switch (self.data[self.index]) {
            '0'...'9' => {
                self.index += 1;
                continue :state .floating_start;
            },
            '.' => {
                self.index += 1;
                continue :state .operator;
            },
            else => {
                token.val = self.data[token.start..self.index];
                token.kind = .dot;
                return token;
            },
        },

        .colon => switch (self.data[self.index]) {
            '=' => {
                self.index += 1;
                token.val = self.data[token.start..self.index];
                token.kind = .operator;
                return token;
            },
            else => {
                token.kind = .colon;
                return token;
            },
        },

        .single_minus => switch (self.data[self.index]) {
            '0'...'9' => {
                self.index += 1;
                continue :state .integer;
            },
            '.' => {
                self.index += 1;
                continue :state .floating_start;
            },
            '-' => {
                self.index += 1;
                continue :state .line_comment;
            },
            '/' => {
                self.index += 1;
                continue :state .block_comment;
            },
            else => {
                // don't consume the minus, do it in operator
                continue :state .operator;
            },
        },

        .equals => switch (self.data[self.index]) {
            '>' => {
                self.index += 1;
                token.val = self.data[token.start..self.index];
                token.kind = .rarrow;
                return token;
            },
            else => continue :state .operator,
        },

        .operator => switch (self.data[self.index]) {
            '=', '<', '>' => {
                if (operator_set.get(self.data[token.start .. self.index + 1])) |_| {
                    self.index += 1;
                    continue :state .operator;
                }

                token.val = self.data[token.start..self.index];
                token.kind = .operator;
                return token;
            },
            else => {
                token.val = self.data[token.start..self.index];
                token.kind = .operator;
                return token;
            },
        },

        .line_comment => switch (self.data[self.index]) {
            0 => {
                token.kind = .eof;
                return token;
            },
            '\n' => {
                // don't consume the newline token
                continue :state .start;
            },
            else => {
                self.index += 1;
                continue :state .line_comment;
            },
        },

        // doesn't support nesting yet
        .block_comment => switch (self.data[self.index]) {
            0 => return Error.UnterminatedBlockComment,
            '/' => {
                self.index += 1;
                continue :state .block_comment_single_slash;
            },
            else => {
                self.index += 1;
                continue :state .block_comment;
            },
        },

        .block_comment_single_slash => switch (self.data[self.index]) {
            0 => return Error.UnterminatedBlockComment,
            '-' => {
                self.index += 1;
                continue :state .start;
            },
            else => {
                self.index += 1;
                continue :state .block_comment;
            },
        },

        .carriage_return => switch (self.data[self.index]) {
            '\n' => continue :state .start,
            else => return Error.IllegalCharacter,
        },
    }

    comptime unreachable;
}

pub fn peekToken(self: *const Lexer) Error!Token {
    var copy = self.*;
    return copy.nextToken();
}

const keyword_map = std.StaticStringMap(Token.Kind).initComptime(.{
    .{ "function", .kw_function },
    .{ "procedure", .kw_procedure },
    .{ "import", .kw_import },
    .{ "module", .kw_module },
    .{ "using", .kw_using },
    .{ "static", .kw_static },
    .{ "const", .kw_const },
    .{ "mut", .kw_mut },
    .{ "of", .kw_of },
    .{ "in", .kw_in },
    .{ "out", .kw_out },
    .{ "return", .kw_return },
    .{ "discard", .kw_discard },
    .{ "begin", .kw_begin },
    .{ "end", .kw_end },
    .{ "is", .kw_is },
    .{ "if", .kw_if },
    .{ "then", .kw_then },
    .{ "else", .kw_else },
    .{ "orelse", .kw_orelse },
    .{ "when", .kw_when },
    .{ "with", .kw_with },
    .{ "for", .kw_for },
    .{ "while", .kw_while },
    .{ "loop", .kw_loop },
    .{ "exit", .kw_exit },
    .{ "continue", .kw_continue },
    .{ "type", .kw_type },
    .{ "array", .kw_array },
    .{ "enum", .kw_enum },
    .{ "record", .kw_record },
    .{ "union", .kw_union },
    .{ "case", .kw_case },

    .{ "and", .operator },
    .{ "or", .operator },

    .{ "int", .type },
    .{ "int8", .type },
    .{ "int16", .type },
    .{ "int32", .type },
    .{ "int64", .type },
    .{ "int128", .type },
    .{ "uint", .type },
    .{ "uint8", .type },
    .{ "uint16", .type },
    .{ "uint32", .type },
    .{ "uint64", .type },
    .{ "uint128", .type },

    .{ "float", .type },
    .{ "float32", .type },
    .{ "float64", .type },

    .{ "bool", .type },

    .{ "true", .bool_literal },
    .{ "false", .bool_literal },
});

const operator_set = std.StaticStringMap(void).initComptime(.{
    .{ "+", void },
    .{ "-", void },
    .{ "*", void },
    .{ "/", void },
    .{ "%", void },
    .{ "<<", void },
    .{ ">>", void },
    .{ "&", void },
    .{ "|", void },
    .{ "^", void },

    .{ "+=", void },
    .{ "-=", void },
    .{ "*=", void },
    .{ "/=", void },
    .{ "%=", void },
    .{ "<<=", void },
    .{ ">>=", void },
    .{ "&=", void },
    .{ "|=", void },
    .{ "^=", void },

    .{ "=", void },
    .{ "~=", void },
    .{ "~", void },

    .{ "<", void },
    .{ ">", void },
    .{ "<=", void },
    .{ ">=", void },

    .{ "...", void },
    .{ "..<", void },
    .{ "..=", void },
});
