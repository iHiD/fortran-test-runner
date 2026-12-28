#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.f90 as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If the program doesn't compile, the script also sends an @error_raised event to the caller for each error.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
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

# gfortran also writes each file's errors as data, in a SARIF file beside it.
find . -maxdepth 1 -name '*.sarif' -exec rm {} +
compiler_output=$(mktemp)
gfortran ${fortran_flags} -fdiagnostics-add-output=sarif "$@" main.f90 -o program 2> "${compiler_output}"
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
exit "${exit_code}"
