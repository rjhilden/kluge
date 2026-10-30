const std = @import("std");
const Writer = std.Io.Writer;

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
        // type AND/OR val must be non-null
        lhs: *const Pattern,
        typ: ?*const Typ, // is null if type inferred
        val: ?*const Expr, // is null if undefined
        mutable: bool,
        static: bool,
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
        lhs: *const Expr,
        rhs: *const Expr,
        operation: BinaryOp, // is it assign, or add_assign, etc.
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

        pub fn format(self: *const CaseStmtArm, writer: *Writer) Writer.Error!void {
            try writer.print("(CaseStmtArm {f}", .{self.pat});
            if (self.cond) |cond| {
                try writer.print(" (Cond {f})", .{cond});
            }
            try writer.print(" (Body", .{});
            switch (self.body) {
                .stmt => |stmt| try writer.print(" {f}", .{stmt}),
                .block => |block| {
                    try writer.print("\n", .{});
                    for (block) |stmt| {
                        try writer.print("    {f}\n", .{stmt});
                    }
                },
            }
            try writer.print("))", .{});
        }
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

    pub fn format(self: *const Stmt, writer: *Writer) Writer.Error!void {
        switch (self.*) {
            .fn_decl => |info| {
                try writer.print("(Stmt FnDecl {s}", .{info.name});
                if (info.args) |args| {
                    try writer.print(" (Args\n", .{});
                    if (args.len >= 1) try writer.print("  {f}\n", .{args[0]});
                    for (args[1..]) |arg| {
                        try writer.print("  {f}\n", .{arg});
                    }
                    try writer.print(")", .{});
                }
                try writer.print(" {f} (Body ", .{info.ret_typ});
                switch (info.body) {
                    .block => |block| {
                        try writer.print("(Block\n", .{});
                        for (block) |stmt| {
                            try writer.print("    {f}\n", .{stmt});
                        }
                        try writer.print(")", .{});
                    },
                    .expr => |expr| try writer.print("{f}", .{expr}),
                }
                try writer.print(")", .{});
            },
            .proc_decl => |info| {
                try writer.print("(Stmt ProcDecl {s}", .{info.name});
                if (info.args) |args| {
                    try writer.print(" (Args\n", .{});
                    if (args.len >= 1) try writer.print("  {f}\n", .{args[0]});
                    for (args[1..]) |arg| {
                        try writer.print("  {f}\n", .{arg});
                    }
                    try writer.print(")", .{});
                }
                try writer.print(" (Body (Block\n", .{});
                for (info.body) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print(")))", .{});
            },
            .module_decl => |info| {
                try writer.print("(Stmt ModuleDecl {s} (Body\n", .{info.name});
                for (info.decls) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print("))", .{});
            },
            .binding_decl => |info| {
                const static = if (info.static) " static" else "";
                const mutability = if (info.mutable) " mut" else " const";
                try writer.print("(Stmt BindingDecl{s}{s} {f} ", .{ static, mutability, info.lhs });
                if (info.typ) |typ| try writer.print("{f} ", .{typ});
                if (info.val) |val| try writer.print("{f}", .{val});
                try writer.print(")", .{});
            },
            .import_stmt => |info| {
                try writer.print("(Stmt ImportStmt {f}", .{info.module_name});
                if (info.usings) |usings| {
                    try writer.print("(Using", .{});
                    for (usings) |using| {
                        try writer.print(" {s}", .{using});
                    }
                    try writer.print(")", .{});
                }
                try writer.print(")", .{});
            },
            .typedef => |info| {
                try writer.print("(Stmt Typedef {s}", .{info.name});
                if (info.parameters) |params| {
                    try writer.print(" (Parameters", .{});
                    for (params) |param| {
                        try writer.print(" {f}", .{param});
                    }
                    try writer.print(")", .{});
                }
                try writer.print(" {f})", .{info.typ});
            },
            .reassignment => |info| try writer.print("(Stmt Reassignment {f} {f} {f})", .{ info.operation, info.lhs, info.rhs }),
            .if_stmt => |info| {
                try writer.print("(Stmt IfStmt {f} (Then\n", .{info.cond});
                for (info.then) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print(")", .{});
                if (info.@"else") |else_info| {
                    try writer.print(" (Else ", .{});
                    switch (else_info) {
                        .@"if" => |if_info| {
                            const else_stmt = Stmt{ .if_stmt = if_info.* };
                            try writer.print("{f}", .{else_stmt});
                        },
                        .block => |block| {
                            try writer.print("(Block\n", .{});
                            for (block) |stmt| {
                                try writer.print("    {f}\n", .{stmt});
                            }
                            try writer.print(")", .{});
                        },
                    }
                    try writer.print(")", .{});
                }
                try writer.print(")", .{});
            },
            .when_stmt => |info| try writer.print("(Stmt WhenStmt {f} {f})", .{ info.cond, info.stmt }),
            .case_stmt => |info| {
                try writer.print("(Stmt CaseStmt {f} (Arms\n", .{info.val});
                for (info.arms) |arm| try writer.print("        {f}\n", .{arm});
                try writer.print("    ))", .{});
            },
            .proc_call => |info| {
                try writer.print("(Stmt ProcCall {f}", .{info.proc});
                for (info.args) |expr| {
                    try writer.print(" {f}", .{expr});
                }
                try writer.print(")", .{});
            },
            .discard_fn_call => |info| {
                try writer.print("(Stmt DiscardFnCall {f}", .{info.function});
                for (info.args) |expr| {
                    try writer.print(" {f}", .{expr});
                }
                try writer.print(")", .{});
            },
            .for_loop => |info| {
                try writer.print("(Stmt ForLoop {f}", .{info.loop_pat});
                switch (info.val) {
                    .in => |expr| try writer.print(" in {f}", .{expr}),
                    .of => |typ| try writer.print(" of {f}", .{typ}),
                }
                try writer.print(" (Body\n", .{});
                for (info.body) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print("))", .{});
            },
            .while_loop => |info| {
                try writer.print("(Stmt WhileLoop {f} (Body\n", .{info.cond});
                for (info.body) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print("))", .{});
            },
            .loop => |body| {
                try writer.print("(Stmt Loop (Body\n", .{});
                for (body) |stmt| {
                    try writer.print("    {f}\n", .{stmt});
                }
                try writer.print("))", .{});
            },
            .exit_stmt => try writer.print("(Stmt ExitStmt)", .{}),
            .continue_stmt => try writer.print("(Stmt ContinueStmt)", .{}),
            .return_stmt => |stmt| try writer.print("(Stmt Return {f})", .{stmt}),
        }
    }
};

pub const NameTypeBinding = struct {
    name: []const u8,
    typ: *const Typ,

    pub fn format(self: *const NameTypeBinding, writer: *Writer) Writer.Error!void {
        try writer.print("(NameTypeBinding {s} {f})", .{ self.name, self.typ });
    }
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
        args: []const Expr,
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
        expr: *const Expr,
        op: UnaryOp,
    },
    binary_op: struct {
        lhs: *const Expr,
        rhs: *const Expr,
        op: BinaryOp,
    },

    pub const RangeExpr = struct {
        start: *const Expr,
        end: ?*const Expr,
        end_inclusive: bool,

        pub fn format(self: *const RangeExpr, writer: *Writer) Writer.Error!void {
            const op = if (self.end_inclusive) "..=" else "..<";
            try writer.print("(Expr Range {s} (Start {f})", .{ op, self.start });
            if (self.end) |expr| try writer.print(" (End {f})", .{expr});
            try writer.print(")", .{});
        }
    };

    pub const CaseExprArm = struct {
        pat: *const Pattern,
        cond: ?*const Expr,
        body: *const Expr,

        pub fn format(self: *const CaseExprArm, writer: *Writer) Writer.Error!void {
            try writer.print("(CaseExprArm {f}", .{self.pat});
            if (self.cond) |cond| {
                try writer.print("(Cond {f})", .{cond});
            }
            try writer.print(" {f})", .{self.body});
        }
    };

    pub fn format(self: *const Expr, writer: *Writer) Writer.Error!void {
        switch (self.*) {
            .int_literal => |val| try writer.print("(Expr IntLiteral {d})", .{val}),
            .float_literal => |val| try writer.print("(Expr FloatLiteral {d})", .{val}),
            .bool_literal => |val| try writer.print("(Expr BoolLiteral {any})", .{val}),
            .string_literal => |val| try writer.print("(Expr StringLiteral \"{s}\")", .{val}),
            .type_literal => |val| try writer.print("(Expr TypeLiteral {f})", .{val}),
            .variable => |val| try writer.print("(Expr Variable {s})", .{val}),
            .reference => |info| {
                const in = if (info.read) "in " else "";
                const out = if (info.write) "out " else "";
                try writer.print("(Expr Reference {s}{s}{f})", .{ in, out, info.val });
            },
            .compound_literal => |vals| {
                try writer.print("(Expr CompoundLiteral", .{});
                for (vals) |val| {
                    try writer.print(" {f}", .{val});
                }
                try writer.print(")", .{});
            },
            .name_association => |info| try writer.print("(Expr NameAssociation {s} {f})", .{ info.name, info.val }),
            .range => |range| try writer.print("{f}", .{range}),

            .record_field => |info| try writer.print("(Expr RecordField {f} {s})", .{ info.record, info.field_name }),
            .record_method_call_beginning => |info| try writer.print("(Expr RecordMethod {f} {s})", .{ info.record, info.method_name }),
            .call_or_index => |info| {
                try writer.print("(Expr CallOrIndex {f}", .{info.val});
                for (info.args) |expr| {
                    try writer.print(" {f}", .{expr});
                }
                try writer.print(")", .{});
            },
            .if_expr => |info| try writer.print("(Expr If {f} {f} {f})", .{ info.cond, info.then, info.@"else" }),
            .case_expr => |info| {
                try writer.print("(Expr Case {f} (Arms\n", .{info.val});
                for (info.arms) |arm| {
                    try writer.print(" {f}", .{arm});
                }
                try writer.print("))", .{});
            },
            .unary_op => |info| try writer.print("(Expr UnaryOp {f} {f})", .{ info.op, info.expr }),
            .binary_op => |info| try writer.print("(Expr BinaryOp {f} {f} {f})", .{ info.op, info.lhs, info.rhs }),
            else => @panic("not implemented"),
        }
    }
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

    pub fn format(self: @This(), writer: *Writer) Writer.Error!void {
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

    pub fn format(self: @This(), writer: *Writer) Writer.Error!void {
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
    },
    float: struct {
        bits: ?FloatBits,
    },
    bool: struct {},
    string: struct {},
    nominal: []const u8,
    typ: struct {}, // this is the literal type of types
    reference: struct {
        referee: *const Typ,
        read: bool,
        write: bool,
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

    pub fn format(self: *const Typ, writer: *Writer) Writer.Error!void {
        switch (self.*) {
            .int => |info| {
                const sign = if (info.signed) "" else "u";
                const bits = if (info.bits) |b| @tagName(b) else "";
                try writer.print("(Typ {s}int{s})", .{ sign, bits });
            },
            .float => |info| {
                const bits = if (info.bits) |b| @tagName(b) else "";
                try writer.print("(Typ float{s})", .{bits});
            },
            .bool => try writer.print("(Typ bool)", .{}),
            .string => try writer.print("(Typ string)", .{}),
            .nominal => |name| try writer.print("(Typ nominal {s})", .{name}),
            .typ => try writer.print("(Typ typ)", .{}),
            .reference => |info| {
                const in = if (info.read) "in" else "";
                const out = if (info.write) "out" else "";
                try writer.print("(Typ ref {s} {s} {f})", .{ in, out, info.referee });
            },
            .module_type => |info| {
                try writer.print("(Typ ModuleTyp (", .{});
                if (info.modules.len > 1) try writer.print("{s}", .{info.modules[0]});
                for (info.modules[1..]) |mod| try writer.print(" {s}", .{mod});
                try writer.print(") {s})", .{info.identifier});
            },

            .tuple => |types| {
                try writer.print("(Typ Tuple", .{});
                for (types) |typ| {
                    try writer.print(" {f}", .{typ});
                }
                try writer.print(")", .{});
            },
            .discrete => |info| {
                _ = info;
            },
            .array => |info| {
                try writer.print("(Typ Array ", .{});
                if (info.range) |range| {
                    try writer.print("{f} ", .{range});
                }
                try writer.print("{f})", .{info.elem_typ});
            },
            .record => |info| {
                try writer.print("(Typ Record (Fields\n", .{});
                for (info.fields) |field| {
                    try writer.print("  {f}", .{field});
                }
                try writer.print(") (Decls\n", .{});
                for (info.decls) |decl| {
                    try writer.print("    {f}", .{decl});
                }
                try writer.print("))", .{});
            },
            .@"union" => |info| {
                try writer.print("(Typ Union (Fields\n", .{});
                for (info.variants) |variant| {
                    try writer.print("  {f}", .{variant});
                }
                try writer.print(") (Decls\n", .{});
                for (info.decls) |decl| {
                    try writer.print("    {f}", .{decl});
                }
                try writer.print("))", .{});
            },
            .parametrized => |info| {
                try writer.print("(Typ Parametrized {s}", .{info.name});
                for (info.vals) |val| {
                    try writer.print(" {f}", .{val});
                }
                try writer.print(")", .{});
            },
        }
    }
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

    pub fn format(self: *const Pattern, writer: *Writer) Writer.Error!void {
        switch (self.*) {
            .wildcard => try writer.print("(Pattern Wildcard)", .{}),
            .tuple => |pats| {
                try writer.print("(Pattern Tuple", .{});
                for (pats) |pat| {
                    try writer.print(" {f}", .{pat});
                }
                try writer.print(")", .{});
            },
            .literal => |info| {
                try writer.print("(Pattern Literal ", .{});
                switch (info) {
                    .int => |val| try writer.print("{d}", .{val}),
                    .float => |val| try writer.print("{d}", .{val}),
                    .boolean => |val| try writer.print("{any}", .{val}),
                    .string => |val| try writer.print("{s}", .{val}),
                }
                try writer.print(")", .{});
            },
            .variable => |info| try writer.print("(Pattern Variable {s})", .{info}),
            .binding => |info| {
                try writer.print("(Pattern Binding {s}", .{info.identifier});
                for (info.args) |arg| {
                    try writer.print(" {f}", .{arg});
                }
                try writer.print(")", .{});
            },
        }
    }
};
