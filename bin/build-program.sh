#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.f90 as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# The features the build added are listed in the folder's program.features, one on each line.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
support_dir="${runner_dir}/program-support"

cd "$1" || exit 1

: > program.features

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

# The student's own code is built first, so the compiler's errors and warnings describe it.
gfortran ${fortran_flags} "$@" main.f90 -o program || exit

# Then the program is built again from a copy of main.f90 that sends each line as it starts,
# and the variables each line sets. Every line stays where it was.
# If the copy doesn't build, the program built from the student's code is kept, and no lines are sent.
mkdir -p .worlds
python3 "${runner_dir}/bin/trace_lines.py" main.f90 > .worlds/main.f90 || exit 0
if gfortran -g -fbacktrace -w -ffree-line-length-none -finstrument-functions -I "${support_dir}" \
    "$@" .worlds/main.f90 "${support_dir}/worlds_trace.o" "${support_dir}/worlds_trace_c.o" \
    -o .worlds/program > /dev/null 2>&1; then
    mv .worlds/program program
    printf 'programs.executed_lines\n' >> program.features
fi
