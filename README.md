# Kluge

A compiled language heavily inspired by Ada and Zig.

Language is not fully designed yet. I want it to have modern niceties and some interesting features, but nothing extremely complicated. The goal is to complete the language and standard library enough to self-host the compiler, but not much more.

# Target

The only backend I intend to support for now is compiling to C on x86_64 linux, though it will use Zig cc to compile the generated C to a binary, so it should be able to work on more systems.

# Progress

- CLI: not started
- Syntax (Lexing/Parsing): Syntax is mostly done, though I still change it frequently
- Typechecking: Barely started
- Codegen: Not started
- Standard Library: Not started

# How to Build

The compiler is written in Zig 0.17.1 and uses the Zig build system.
Run `zig build` in the repository root to build the compiler and install it to ./zig-out/bin.
