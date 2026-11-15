const std = @import("std");
const deriveFormat = @import("parsing.zig").deriveFormat;

pub const Stmt = union(enum) {
    fn_decl: struct {
        name: []const u8,
        args: ?[]const NameTypeBinding,
        ret_typ: *const Typ,
        body: union(enum) {
            block: []const Stmt,
            expr: *const Expr,
        },
    },
    proc_decl: struct {
        name: []const u8,
        args: ?[]const NameTypeBinding,
        body: []const Stmt,
    },
    module_decl: struct {
        name: []const u8,
        decls: []const Stmt,
    },
    binding_decl: struct {
        static: bool,
        mutable: bool,
        lhs: *const Pattern,
        // type AND/OR val must be non-null
        typ: ?*const Typ, // is null if type inferred
        val: ?*const Expr, // is null if undefined
    },
    import_stmt: struct {
        module_name: *const Expr, // can be a dot expr
        usings: ?[]const []const u8,
    },
    typedef: struct {
        name: []const u8,
        parameters: ?[]NameTypeBinding,
        typ: *const Typ,
    },
    reassignment: struct {
        op: BinaryOp, // is it assign, or add_assign, etc.
        lhs: *const Expr,
        rhs: *const Expr,
    },
    if_stmt: struct {
        const IfStmt = @This();

        cond: *const Expr,
        then: []const Stmt,
        @"else": ?union(enum) {
            @"if": *const IfStmt,
            block: []const Stmt,
        },
    },
    when_stmt: struct {
        stmt: *const Stmt,
        cond: *const Expr,
    },
    case_stmt: struct {
        val: *const Expr,
        arms: []const CaseStmtArm,
    },
    proc_call: struct {
        proc: *const Expr,
        args: []const Expr,
    },
    discard_fn_call: struct {
        function: *const Expr,
        args: []const Expr,
    },
    for_loop: struct {
        loop_pat: *const Pattern,
        val: LoopVal,
        body: []const Stmt,
    },
    while_loop: struct {
        cond: *const Expr,
        body: []const Stmt,
    },
    loop: []const Stmt,
    exit_stmt: struct {},
    continue_stmt: struct {},
    return_stmt: *const Expr,

    pub const LoopVal = union(enum) {
        in: *const Expr,
        of: *const Typ, // must be discrete
    };

    pub const CaseStmtArm = struct {
        pat: *const Pattern,
        cond: ?*const Expr,
        body: union(enum) {
            stmt: *const Stmt,
            block: []const Stmt,
        },

        pub const format = deriveFormat(@This());
    };

    // a subset of stmt which should be analyzed in the first pass, the only
    // legal statements to exist at top level in a file/scope
    pub fn isStaticDecl(self: *const Stmt) bool {
        return switch (self.*) {
            .fn_decl, .proc_decl, .module_decl, .import_stmt, .typedef => true,
            .binding_decl => |info| info.static,
            else => false,
        };
    }

    pub fn diverges(self: *const Stmt) bool {
        return switch (self.*) {
            .exit_stmt, .continue_stmt, .return_stmt => true,
            else => false,
        };
    }

    pub const format = deriveFormat(@This());
};

pub const NameTypeBinding = struct {
    name: []const u8,
    typ: *const Typ,

    pub const format = deriveFormat(@This());
    // pub fn format(self: *const NameTypeBinding, writer: *Writer) Writer.Error!void {
    //     try writer.print("(NameTypeBinding {s} {f})", .{ self.name, self.typ });
    // }
};

pub const Expr = union(enum) {
    int_literal: i64,
    float_literal: f64,
    bool_literal: bool,
    string_literal: []const u8,
    type_literal: *const Typ,
    variable: []const u8,
    reference: struct {
        val: *const Expr,
        read: bool,
        write: bool,

        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            const in = if (self.read) "in " else "";
            const out = if (self.write) "out " else "";
            try writer.print("{s}{s}{f}", .{ in, out, self.val });
        }
    },
    compound_literal: []const Expr,
    name_association: struct {
        name: []const u8,
        val: *const Expr,
    },
    range: RangeExpr,

    record_field: struct {
        record: *const Expr,
        field_name: []const u8,
    },
    record_method_call_beginning: struct {
        record: *const Expr,
        method_name: []const u8,
    },
    call_or_index: struct {
        val: *const Expr,
        args: []const Expr, // if index, this can be a range to slice the array
    },

    if_expr: struct {
        cond: *const Expr,
        then: *const Expr,
        @"else": *const Expr,
    },
    case_expr: struct {
        val: *const Expr,
        arms: []const CaseExprArm,
    },
    is_expr: struct {
        expr: *const Expr,
        pattern: *const Pattern,
    },
    orelse_expr: struct {
        expr: *const Expr,
        @"else": union(enum) {
            else_expr: *const Expr,
            else_stmt: *const Stmt, // must diverge
        },
    },
    inferred_variant: struct {
        name: []const u8,
        args: ?[]const Expr,
    },
    block_expr: struct {
        body: []const Stmt,
        val: *const Expr,
    },
    unary_op: struct {
        op: UnaryOp,
        expr: *const Expr,
    },
    binary_op: struct {
        op: BinaryOp,
        lhs: *const Expr,
        rhs: *const Expr,
    },

    pub const RangeExpr = struct {
        start: *const Expr,
        end: ?RangeEnd,

        pub const RangeEnd = struct {
            inclusive: bool,
            val: *const Expr,
            pub const format = deriveFormat(@This());
        };

        pub const format = deriveFormat(@This());
    };

    pub const CaseExprArm = struct {
        pat: *const Pattern,
        cond: ?*const Expr,
        body: *const Expr,

        pub const format = deriveFormat(@This());
    };

    pub const format = deriveFormat(@This());
};

pub const UnaryOp = enum {
    negate,
    not, // we don't know if it's a logical not or bitwise not until typechecking
    range_open,

    pub fn fromString(str: []const u8) ?UnaryOp {
        const map = std.StaticStringMap(UnaryOp).initComptime(.{
            .{ "-", .negate },
            .{ "~", .not },

            .{ "...", .range_open },
        });

        return map.get(str);
    }

    pub fn fromStringIs(str: []const u8, expected: UnaryOp) bool {
        if (UnaryOp.fromString(str)) |op| {
            return op == expected;
        }
        return false;
    }

    pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .negate => try writer.print("-", .{}),
            .not => try writer.print("~", .{}),
            .range_open => try writer.print("...", .{}),
        }
    }
};

pub const BinaryOp = enum {
    add,
    sub,
    mult,
    div,
    mod,
    shl,
    shr,
    bit_and,
    bit_or,
    bit_xor,

    assign,
    add_assign,
    sub_assign,
    mult_assign,
    div_assign,
    mod_assign,
    shl_assign,
    shr_assign,
    bit_and_assign,
    bit_or_assign,
    bit_xor_assign,

    logical_and,
    logical_or,

    less_than,
    greater_than,
    less_or_equal,
    greater_or_equal,
    equal,
    not_equal,

    range_exclusive,
    range_inclusive,

    pub fn isAssignment(self: BinaryOp) bool {
        return switch (self) {
            .assign,
            .add_assign,
            .sub_assign,
            .mult_assign,
            .div_assign,
            .mod_assign,
            .shl_assign,
            .shr_assign,
            .bit_and_assign,
            .bit_or_assign,
            .bit_xor_assign,
            => true,
            else => false,
        };
    }

    pub fn isRange(self: BinaryOp) bool {
        return switch (self) {
            .range_exclusive, .range_inclusive => true,
            else => false,
        };
    }

    pub fn precedence(self: BinaryOp) ?i32 {
        return switch (self) {
            .mult, .div, .mod => 10,
            .add, .sub => 9,
            .shl, .shr => 8,
            .less_than, .greater_than, .less_or_equal, .greater_or_equal => 7,
            .equal, .not_equal => 6,
            .bit_and => 5,
            .bit_xor => 4,
            .bit_or => 3,
            .logical_and => 2,
            .logical_or => 1,
            .range_exclusive, .range_inclusive => 0,
            else => null,
        };
    }

    pub fn fromString(str: []const u8) ?BinaryOp {
        const map = std.StaticStringMap(BinaryOp).initComptime(.{
            .{ "+", .add },
            .{ "-", .sub },
            .{ "*", .mult },
            .{ "/", .div },
            .{ "%", .mod },
            .{ "<<", .shl },
            .{ ">>", .shr },
            .{ "&", .bit_and },
            .{ "|", .bit_or },
            .{ "^", .bit_xor },

            .{ "and", .logical_and },
            .{ "or", .logical_or },

            .{ ":=", .assign },
            .{ "+=", .add_assign },
            .{ "-=", .sub_assign },
            .{ "*=", .mult_assign },
            .{ "/=", .div_assign },
            .{ "%=", .mod_assign },
            .{ "<<=", .shl_assign },
            .{ ">>=", .shr_assign },
            .{ "&=", .bit_and_assign },
            .{ "|=", .bit_or_assign },
            .{ "^=", .bit_xor_assign },

            .{ "<", .less_than },
            .{ ">", .greater_than },
            .{ "<=", .less_or_equal },
            .{ ">=", .greater_or_equal },
            .{ "=", .equal },
            .{ "~=", .not_equal },

            .{ "..<", .range_exclusive },
            .{ "..=", .range_inclusive },
        });

        return map.get(str);
    }

    pub fn fromStringIs(str: []const u8, expected: BinaryOp) bool {
        if (BinaryOp.fromString(str)) |op| {
            return op == expected;
        }
        return false;
    }

    pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .add => try writer.print("+", .{}),
            .sub => try writer.print("-", .{}),
            .mult => try writer.print("*", .{}),
            .div => try writer.print("/", .{}),
            .mod => try writer.print("%", .{}),
            .shl => try writer.print("<<", .{}),
            .shr => try writer.print(">>", .{}),
            .bit_and => try writer.print("&", .{}),
            .bit_or => try writer.print("|", .{}),
            .bit_xor => try writer.print("^", .{}),

            .assign => try writer.print(":=", .{}),
            .add_assign => try writer.print("+=", .{}),
            .sub_assign => try writer.print("-=", .{}),
            .mult_assign => try writer.print("*=", .{}),
            .div_assign => try writer.print("/=", .{}),
            .mod_assign => try writer.print("%=", .{}),
            .shl_assign => try writer.print("<<=", .{}),
            .shr_assign => try writer.print(">>=", .{}),
            .bit_and_assign => try writer.print("&=", .{}),
            .bit_or_assign => try writer.print("|=", .{}),
            .bit_xor_assign => try writer.print("^=", .{}),

            .logical_and => try writer.print("and", .{}),
            .logical_or => try writer.print("or", .{}),

            .less_than => try writer.print("<", .{}),
            .greater_than => try writer.print(">", .{}),
            .less_or_equal => try writer.print("<=", .{}),
            .greater_or_equal => try writer.print(">=", .{}),
            .equal => try writer.print("=", .{}),
            .not_equal => try writer.print("~=", .{}),

            .range_exclusive => try writer.print("..<", .{}),
            .range_inclusive => try writer.print("..=", .{}),
        }
    }
};

pub const Typ = union(enum) {
    int: struct {
        signed: bool,
        bits: ?IntBits,

        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            const sign = if (self.signed) "" else "u";
            const bits = if (self.bits) |bits| @tagName(bits) else "";
            try writer.print("{s}int{s}", .{ sign, bits });
        }
    },
    float: struct {
        bits: ?FloatBits,

        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            const bits = if (self.bits) |bits| @tagName(bits) else "";
            try writer.print("float{s}", .{bits});
        }
    },
    bool: struct {},
    string: struct {},
    nominal: []const u8,
    typ: struct {}, // this is the literal type of types
    reference: struct {
        referee: *const Typ,
        read: bool,
        write: bool,

        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            const in = if (self.read) "in " else "";
            const out = if (self.write) "out " else "";
            try writer.print("{s}{s}{f}", .{ in, out, self.referee });
        }
    },
    module_type: struct {
        modules: []const []const u8,
        identifier: []const u8,
    },

    tuple: []const Typ,
    discrete: struct {
        backing_int: ?*const Typ,
        variants: []const Expr,
    },
    array: struct {
        range: ?*const Expr.RangeExpr, // length can be inferred from value
        elem_typ: *const Typ,
    },
    record: struct {
        fields: []const NameTypeBinding,
        decls: []const Stmt,
    },
    @"union": struct {
        // variant uses empty tuple for no value
        variants: []const NameTypeBinding,
        decls: []const Stmt,
    },
    parametrized: struct {
        name: []const u8,
        vals: []const Expr,
    },

    pub const IntBits = enum {
        @"8",
        @"16",
        @"32",
        @"64",
        @"128",
    };

    pub const FloatBits = enum {
        @"32",
        @"64",
    };

    pub const format = deriveFormat(@This());
};

pub const Pattern = union(enum) {
    wildcard: struct {},
    tuple: []const Pattern,
    literal: union(enum) {
        int: i64,
        float: f64,
        boolean: bool,
        string: []const u8,
    },
    variable: []const u8,
    binding: struct {
        identifier: []const u8,
        args: []const Pattern,
    },

    pub const format = deriveFormat(@This());
};
