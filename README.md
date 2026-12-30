[![Gitpod Ready-to-Code](https://img.shields.io/badge/Gitpod-ready--to--code-blue?logo=gitpod)](https://gitpod.io/#https://github.com/pclausen/fortran-test-runner)

# Exercism Fortran Test Runner

Docker image used for automatic testing of the Fortran track's exercises.

This test runner, much like the ones for other tracks, **must** respect the [specified interface][test-runner-interface].

Since the test runners are deployed as Docker images the [related specification][test-runner-docker] **must** be respected for the Dockerfile.

# Running tests

To run tests:

1. Open project's root in terminal
2. Run `./test.sh`

This will compile and run tests for all exercises in the `tests` folder, it will fail if the output file `result.json` is different from the expected one for the exercise.

If you want to run specific tests:

1. Open project's root in terminal
2. Run `./test.sh <EXERCISE_SLUG_1> <EXERCISE_SLUG_2>`

In both cases you can show more informations, like Docker output, by using the flag `-v` or `--verbose`.

# How it works

On the Fortran track students use CMake to build the exercises.
The test runner calls gfortran directly, with the same options as the track's `CMakeLists.txt`, and links each solution with the testlib compiled at image build.

The tests of a concept exercise call `set_task` from the testlib, which gives each result a `task_id` and makes `results.json` version 3.
For those results, `bin/test-code.awk` finds each test's `assert_equal` statement in the test file by its description, and the runner puts it in the test's `test_code`, since students cannot see the tests of a concept exercise.

# Run a program

A caller that runs one program several times builds it once, so building and running are two scripts.

`./bin/build-program.sh <program-dir>` builds the program in that folder with `gfortran`, with the same options as `bin/run.sh` uses, and leaves it in the folder as `program`.
The program starts in `main.f90`.
A file can only use a module that was compiled before it, so the script compiles the folder's other `.f90` files in the order of their names, and `main.f90` last.
It compiles any `.c` file with `gcc` and links it in.
Its output, error output and exit code are the compiler's, so a program that doesn't compile gives an exit code other than 0.

`./bin/run-program.sh <program-dir>` runs that program once.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script.
The program inherits them, and its library uses them to send each call to the caller and read the reply.
The program's output, error output and exit code are its own.

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids` and `programs.stdout`, separated by tabs.
`bin/run-program.sh` also names each feature that the build added, which it lists in the folder's `program.features`.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

## Each line that runs

`bin/build-program.sh` compiles the student's code as it is first, so the compiler's errors and warnings describe it.
While that compiles, `bin/trace_lines.py` rewrites a copy of `main.f90` with tree-sitter.
The build then makes the program from the copy, with the objects of the other files, and adds `programs.executed_lines` to `program.features`.
If the copy doesn't build, the build links the program from the student's code, and no lines are sent.

- The copy puts each call on the line of the statement it belongs to, joined with `;`, so every line keeps its number.
- The program sends `@line_started` before each line of `main.f90` that starts a statement.
  A counted `do` line is sent each time the loop goes round, and a `do while` or `else if` line each time it checks its condition.
- It sends `@variable_changed` after a line assigns or reads a variable, or passes it to a subroutine, if its value changed or hasn't been sent in that call of the procedure.
  A procedure's arguments are sent on the line that names the procedure, and a `do` loop's variable on the `do` line.
- Values are text: a number, `.true.` or `.false.`, a string as `"bob"`, and a one-dimensional array as `[1, 2, 3]`.
  Derived types, complex numbers and arrays of assumed size are left out.
- Nothing is traced inside a `pure` or `elemental` procedure, a `do concurrent`, a `forall` or a `where`, and a statement with a label sends no line.
- After `cycle`, a counted `do` line isn't sent for that pass, and the loop's variable is sent with the line of the `cycle`.
- After 10,000 lines the program sends `@lines_stopped` and carries on untraced.

`program-support/worlds_trace.f90` holds the procedures that the copy calls.
Its `worlds_set` takes a value of any type and rank, so the rewriter only needs each variable's name, and reads the declarations for whether it is allocatable, a pointer or optional.
The copy is built with `-finstrument-functions`, so `program-support/worlds_trace.c` keeps one frame for each procedure call, with its line and the last value it sent for each variable.

[test-runner-interface]: https://exercism.org/docs/building/tooling/test-runners/interface
[test-runner-docker]: https://exercism.org/docs/building/tooling/test-runners/docker
[cmake]: https://cmake.org/
[catch-lib]: https://github.com/catchorg/Catch2
[junit]: https://junit.org/junit5/
[junitparser-lib]: https://github.com/gastlygem/junitparser
