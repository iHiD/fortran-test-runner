#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.f90 as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1

# The same compiler options as bin/run.sh uses for a solution.
fortran_flags="-g -std=f2008 -W -Wall -Wextra -pedantic -fbacktrace"

# A program's library may have a part written in C.
set --
for file in *.c; do
    [ -e "${file}" ] || continue
    gcc -g -c "${file}" -o "${file%.c}.o" || exit $?
    set -- "$@" "${file%.c}.o"
done

# A file can only use a module that was compiled before it.
# So the other files are compiled in the order of their names, and main.f90 last.
for file in *.f90; do
    [ -e "${file}" ] && [ "${file}" != "main.f90" ] && set -- "$@" "${file}"
done

# program-support/worlds_stdout.o sends each print to the caller with its line.
exec gfortran ${fortran_flags} "$@" main.f90 "${runner_dir}/program-support/worlds_stdout.o" -o program
