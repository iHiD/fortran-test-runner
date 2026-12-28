# Synopsis:
# Turn the SARIF files that gfortran wrote into one @error_raised line for each error.

# Usage:
# jq -r -n --rawfile output <compiler-output-file> -f bin/send-compile-errors.jq <sarif-file>...

# Output:
# One @error_raised line for each error, with its fields separated by tabs.
# The raw text of each error is its block in the compiler's own output.
# If the SARIF files hold no error, such as when linking fails, one error holds the whole output.

def escape: tostring | gsub("\\\\"; "\\\\") | gsub("\t"; "\\t") | gsub("\n"; "\\n") | gsub("\r"; "\\r");

# gfortran's message points at its caret drawing with "at (1)", which means nothing without it.
def message: gsub(" at \\(\\d+\\)"; "");

def syntax_message:
  test("^(Syntax error|Unclassifiable statement|Invalid character|Unterminated character constant|Unexpected|Expecting END|Expected)");

# The compiler's text output, as blocks that each start with "file:line:column:", keyed by that start.
# A block ends at its "Error:" or "Fatal Error:" line, so the warnings and notes after it are left out.
def blocks:
  [splits("\n(?=[^\\s:]+:\\d+:\\d+:\n)")]
  | map(select(test("^[^\\s:]+:\\d+:\\d+:\n")))
  | map((split("\n")[0] | rtrimstr(":")) as $key
        | { key: $key, value: sub("(?<kept>\n(Fatal )?Error: [^\n]*)(.|\n)*$"; "\(.kept)") })
  | from_entries;

($output | rtrimstr("\n") | blocks) as $raw
| [ inputs
    | .runs[]?.results[]?
    | select(.level == "error" or .level == null)
    | (.locations[0].physicalLocation // {}) as $location
    | ($location.artifactLocation.uri // "" | sub(".*/"; "")) as $file
    | ($location.region // {}) as $region
    | (.message.text | message) as $text
    | [ "@error_raised",
        (if $text | syntax_message then "syntax" else "compile" end),
        ($region.startLine // ""),
        "",
        $text ]
      + (if $file != "" then ["file", $file] else [] end)
      + (if $region.startColumn then ["start_column", $region.startColumn] else [] end)
      + (if $region.endColumn then ["end_line", ($region.endLine // $region.startLine), "end_column", ($region.endColumn - 1)] else [] end)
      + (($raw["\($file):\($region.startLine):\($region.startColumn)"] // "") as $block
         | if $block != "" then ["raw", $block] else [] end)
  ]
| if length == 0 then [["@error_raised", "compile", "", "", ($output | rtrimstr("\n")), "raw", ($output | rtrimstr("\n"))]] else . end
| .[]
| map(escape)
| join("\t")
