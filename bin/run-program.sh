#!/usr/bin/env sh

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
# $1: path to the folder that holds the program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.
# If gfortran's runtime stopped the program with an error, the script also sends it to the caller
# as @error_raised, with an @error_frame_added for each place in main.f90 that was running.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    {
        printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\tprograms.stdout_per_line'
        # The build lists the features it added, one on each line, in program.features.
        if [ -f "$1/program.features" ]; then
            while IFS= read -r feature; do printf '\t%s' "${feature}"; done < "$1/program.features"
        fi
        printf '\n'
    } >&9
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1

if [ ! -x program ]; then
    echo "$1 has no built program. Run bin/build-program.sh first." >&2
    exit 1
fi

if [ -z "${INTEROP_CALLS:-}" ]; then
    exec ./program
fi

# The error output is kept, so its error can be read once the program has stopped.
error_output=$(mktemp)
./program 2> "${error_output}"
exit_code=$?
cat "${error_output}" >&2
if [ "${exit_code}" -ne 0 ]; then
    awk -f "${runner_dir}/bin/send-runtime-error.awk" "${error_output}" >&9
fi
rm "${error_output}"
exit "${exit_code}"
