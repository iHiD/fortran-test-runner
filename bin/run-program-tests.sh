#!/usr/bin/env sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    if [ -d "${work_dir}/program" ]; then rm -r "${work_dir}/program"; fi
    cp -r "$1" "${work_dir}/program"
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            echo "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The program sends its last events as it exits, so the caller gets a moment to read them.
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "${caller}" 2> /dev/null || break
        sleep 0.1
    done
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they built the program again.
rm "${work_dir}/program/main.f90"

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" "Finished"

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.structured_errors programs.stdout_per_line programs.executed_lines,program_started 0,@line_started 7,move 7,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.structured_errors programs.stdout_per_line programs.executed_lines,program_started 0,@line_started 7,move 7,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "lines: each line that runs is sent, with the variables it sets"
build_program program-tests/lines
check "lines: build exit code" "${build_exit_code}" 0
check "lines: build output" "$(cat "${work_dir}/build-output")" ""
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/lines/expected_calls.txt || exit_code=1
check "lines: exit code" "${program_exit_code}" 0
check "lines: output" "$(cat "${work_dir}/output")" "bob"

echo "long-loop: the lines stop being sent after 10,000"
build_program program-tests/long-loop
run_program 'ok'
check "long-loop: lines sent" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "long-loop: lines stopped" "$(grep '^@lines_stopped' "${work_dir}/received")" "$(printf '@lines_stopped\t9')"
check "long-loop: the program carries on" "$(tail -n 1 "${work_dir}/received")" "$(printf 'move\t11')"

echo "prints: each print is sent with its line, and still reaches stdout"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
run_program 'ok'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: exit code" "${program_exit_code}" 0
check "prints: output" "$(cat "${work_dir}/output")" "$(printf ' start           3\ni=1\ni=2\nhello!\na\tb done\\')"

echo "does-not-compile: the compiler's error and exit code come back from the build"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q "main.f90:4:" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 4"
    cat "${work_dir}/build-output"
    exit_code=1
}

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

echo "compile-errors: the build sends each error as data"
rm -r "${work_dir}/program"
cp -r program-tests/compile-errors "${work_dir}/program"
INTEROP_CALLS="${work_dir}/build-events" bin/build-program.sh "${work_dir}/program" > /dev/null 2>&1
check "compile-errors: build exit code" "$?" 1
diff "${work_dir}/build-events" program-tests/compile-errors/expected_events.txt || exit_code=1

for name in runtime-error error-stop; do
    echo "${name}: the run sends the error and the places in main.f90 that were running"
    build_program "program-tests/${name}"
    check "${name}: build exit code" "${build_exit_code}" 0
    run_program 'ok'
    diff "${work_dir}/received" "program-tests/${name}/expected_calls.txt" || exit_code=1
    grep -q "Error termination" "${work_dir}/output" || {
        echo "${name}: the error output doesn't have gfortran's own report"
        exit_code=1
    }
done

echo "warnings: the compiler's warnings describe the student's code, and the lines are still sent"
build_program program-tests/warnings
check "warnings: build exit code" "${build_exit_code}" 0
grep -q "^main.f90:4:" "${work_dir}/build-output" && grep -q "Unused variable 'unused'" "${work_dir}/build-output" || {
    echo "warnings: the build's output has no warning for line 4"
    cat "${work_dir}/build-output"
    exit_code=1
}
check "warnings: features" "$(cat "${work_dir}/program/program.features")" "programs.executed_lines"

echo "does-not-link: the linker's error and exit code come back from the build"
build_program program-tests/does-not-link
check "does-not-link: build exit code" "${build_exit_code}" 1
grep -q "undefined reference to .walk_forward_" "${work_dir}/build-output" || {
    echo "does-not-link: the build's output has no error for the missing subroutine"
    cat "${work_dir}/build-output"
    exit_code=1
}

echo "does-not-link: the build sends the linker's error as data"
rm -r "${work_dir}/program"
cp -r program-tests/does-not-link "${work_dir}/program"
INTEROP_CALLS="${work_dir}/build-events" bin/build-program.sh "${work_dir}/program" > /dev/null 2>&1
check "does-not-link, as data: build exit code" "$?" 1
grep "^@error_raised" "${work_dir}/build-events" | grep -q "^@error_raised	compile	.*undefined reference to .walk_forward_" || {
    echo "does-not-link: the build sent no error for the missing subroutine"
    cat "${work_dir}/build-events"
    exit_code=1
}

rm -r "${work_dir}"
exit ${exit_code}
