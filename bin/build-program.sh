#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.f90 as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# The features the build added are listed in the folder's program.features, one on each line.
# If the program doesn't compile, the script also sends an @error_raised event to the caller for each error.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
support_dir="${runner_dir}/program-support"

cd "$1" || exit 1

: > program.features

# The same compiler options as bin/run.sh uses for a solution.
fortran_flags="-g -std=f2008 -W -Wall -Wextra -pedantic -fbacktrace"

# The traced copy of main.f90, which sends each line as it starts and the variables each line sets,
# is written while the student's code compiles. Every line stays where it was.
mkdir -p .worlds
python3 "${runner_dir}/bin/trace_lines.py" main.f90 > .worlds/main.f90 &
tracer=$!

# A program's library may have a part written in C.
# Its objects are named <file>.c.o, because gfortran names each Fortran file's object <file>.o.
objects=""
for file in *.c; do
    [ -e "${file}" ] || continue
    gcc -g -c "${file}" -o "${file%.c}.c.o" || { wait "${tracer}"; exit 1; }
    objects="${objects} ${file%.c}.c.o"
done

# A file can only use a module that was compiled before it.
# So the other files are compiled in the order of their names, and main.f90 last.
sources=""
for file in *.f90; do
    [ -e "${file}" ] && [ "${file}" != "main.f90" ] || continue
    sources="${sources} ${file}"
    objects="${objects} ${file%.f90}.o"
done

# program-support/worlds_stdout.o sends each print to the caller with its line.
objects="${objects} ${support_dir}/worlds_stdout.o"

# Runs gfortran on the student's code with the given arguments.
# gfortran also writes each file's errors as data, in a SARIF file beside it.
# If gfortran fails, this sends each error to the caller, and the build stops with gfortran's exit code.
compile_student_code() {
    find . -maxdepth 1 -name '*.sarif' -exec rm {} +
    compiler_output=$(mktemp)
    gfortran -fdiagnostics-add-output=sarif "$@" 2> "${compiler_output}"
    exit_code=$?
    cat "${compiler_output}" >&2

    if [ "${exit_code}" -ne 0 ] && [ -n "${INTEROP_CALLS:-}" ]; then
        sarif_files=$(find . -maxdepth 1 -name '*.sarif')
        # shellcheck disable=SC2086
        jq -r -n --rawfile output "${compiler_output}" -f "${runner_dir}/bin/send-compile-errors.jq" \
            ${sarif_files} < /dev/null >> "${INTEROP_CALLS}"
    fi
    find . -maxdepth 1 -name '*.sarif' -exec rm {} +
    rm "${compiler_output}"
    if [ "${exit_code}" -ne 0 ]; then
        wait "${tracer}"
        exit "${exit_code}"
    fi
}

# The student's own code is compiled first, so the compiler's errors and warnings describe it.
# shellcheck disable=SC2086
compile_student_code ${fortran_flags} -c ${sources} main.f90

# The program is built from the traced copy, which reuses the objects of the other files.
# If the copy doesn't build, the program is linked from the student's code, and no lines are sent.
# shellcheck disable=SC2086
if wait "${tracer}" && gfortran -g -fbacktrace -w -ffree-line-length-none -finstrument-functions -I "${support_dir}" \
    ${objects} .worlds/main.f90 "${support_dir}/worlds_trace.o" "${support_dir}/worlds_trace_c.o" \
    -o program > /dev/null 2>&1; then
    printf 'programs.executed_lines\n' >> program.features
    exit 0
fi
# shellcheck disable=SC2086
compile_student_code ${fortran_flags} ${objects} main.o -o program
