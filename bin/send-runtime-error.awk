# Synopsis:
# Turn the error that a program printed as it stopped into @error_raised and @error_frame_added lines.

# Usage:
# awk -f bin/send-runtime-error.awk <error-output-file>

# Output:
# Nothing, if the error output holds no error that gfortran's runtime printed.
# Otherwise one @error_raised line, then one @error_frame_added line for each place in main.f90 that was running,
# innermost first. The fields are separated by tabs.

# gfortran's runtime prints one of these, and then a backtrace when the program is built with -fbacktrace:
#   At line 9 of file main.f90
#   Fortran runtime error: Attempting to allocate already allocated variable 'b'
# or
#   ERROR STOP You hit a wall
# or
#   Program received signal SIGSEGV: Segmentation fault - invalid memory reference.
# Each frame of the backtrace is a line such as "#3  0xaaaa... in __maze_MOD_move" and a line such as "	at /w/maze.f90:20".

function escape(text) {
    gsub(/\\/, "&&", text)
    gsub(/\t/, "\\t", text)
    gsub(/\r/, "\\r", text)
    gsub(/\n/, "\\n", text)
    return text
}

function basename(path) {
    sub(/.*\//, "", path)
    return path
}

# gfortran names a module procedure __<module>_MOD_<name>, and the main program MAIN__.
function procedure_name(symbol) {
    if (symbol == "MAIN__") return "main"
    sub(/^__.*_MOD_/, "", symbol)
    sub(/\.[0-9]+$/, "", symbol)
    return symbol
}

/^At line [0-9]+ of file / {
    at_line = $3
    at_file = basename($6)
    next
}

/^Fortran runtime error: / && type == "" {
    type = "Fortran runtime error"
    message = substr($0, length("Fortran runtime error: ") + 1)
    next
}

/^ERROR STOP/ && type == "" {
    type = "ERROR STOP"
    message = substr($0, length("ERROR STOP") + 2)
    next
}

/^Program received signal SIG[A-Z0-9]+/ && type == "" {
    type = $4
    sub(/:$/, "", type)
    message = $0
    sub(/^Program received signal [A-Z0-9]+:? */, "", message)
    sub(/\.$/, "", message)
    next
}

/^#[0-9]+ +0x[0-9a-f]+ in / {
    symbol = $4
    next
}

/^[ \t]+at .*:[0-9]+$/ && symbol != "" {
    place = $2
    line = place
    sub(/.*:/, "", line)
    sub(/:[0-9]+$/, "", place)
    # The C function main, which starts the Fortran program, has the line of the program statement.
    if (basename(place) == "main.f90" && symbol != "main") {
        frames++
        frame_line[frames] = line
        frame_name[frames] = procedure_name(symbol)
    }
    symbol = ""
    next
}

END {
    if (type == "") exit
    if (at_file == "main.f90") error_line = at_line
    else if (frames > 0) error_line = frame_line[1]
    printf "@error_raised\truntime\t%s\t%s\t%s", error_line, escape(type), escape(message)
    if (error_line != "") printf "\tfile\tmain.f90"
    printf "\n"
    for (i = 1; i <= frames; i++)
        printf "@error_frame_added\t%s\tmain.f90\t%s\n", frame_line[i], escape(frame_name[i])
}
