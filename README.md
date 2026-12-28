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

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `tests.task_ids`, `programs.stdout` and `programs.structured_errors`, separated by tabs.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

## Errors as data

If the program doesn't compile, `bin/build-program.sh` sends one `@error_raised` for each error on the calls pipe.
gfortran writes the errors as SARIF beside each file, and `bin/send-compile-errors.jq` reads them.
Each event has the line, the message with gfortran's `at (1)` taken out, and `file`, `start_column`, `end_line`, `end_column` and `raw`, which is the error's text in the compiler's output.
An error is of the kind `syntax` if its message starts with words such as `Syntax error` or `Unclassifiable statement`, and `compile` otherwise.
If linking fails, one error of the kind `compile` holds the whole output.

If gfortran's runtime stops the program with an error, `bin/run-program.sh` sends it after the program ends, with `bin/send-runtime-error.awk`.
The type is `Fortran runtime error`, `ERROR STOP`, or the signal, such as `SIGSEGV`.
The line is the one in `At line 9 of file main.f90`, or else the innermost place in `main.f90` in the backtrace.
Then one `@error_frame_added` is sent for each place in `main.f90` in the backtrace, innermost first, with the procedure's name.
The main program is named `main`.
The error output still reaches the caller, after the program ends.

[test-runner-interface]: https://exercism.org/docs/building/tooling/test-runners/interface
[test-runner-docker]: https://exercism.org/docs/building/tooling/test-runners/docker
[cmake]: https://cmake.org/
[catch-lib]: https://github.com/catchorg/Catch2
[junit]: https://junit.org/junit5/
[junitparser-lib]: https://github.com/gastlygem/junitparser
