FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf AS build

RUN apk add --no-cache curl

WORKDIR /opt/test-runner
COPY bust_cache .

WORKDIR /opt/test-runner/testlib
RUN curl -R -O https://raw.githubusercontent.com/exercism/fortran/main/testlib/TesterMain.f90

FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

RUN apk add --no-cache coreutils jq gfortran libc-dev python3
# bin/trace_lines.py parses main.f90 with tree-sitter. Where pip has no wheel for the platform, it builds one with python3-dev.
RUN apk add --no-cache --virtual .tree-sitter-build python3-dev py3-pip \
    && pip install --no-cache-dir --break-system-packages --root-user-action=ignore tree-sitter==0.27.0 tree-sitter-fortran==0.6.0 \
    && apk del .tree-sitter-build

WORKDIR /opt/test-runner
COPY --from=build /opt/test-runner/ .

COPY . .

# Compile the testlib once, with the options set by the track's CMakeLists.txt,
# so each run only compiles the solution and its tests.
WORKDIR /opt/test-runner/testlib
RUN gfortran -g -std=f2008 -W -Wall -Wextra -pedantic -fbacktrace -c TesterMain.f90
WORKDIR /opt/test-runner

# Every program links worlds_stdout.o, and the traced copy of a program links the other two, so they are compiled once.
RUN gcc -O1 -Wall -Wextra -c program-support/worlds_stdout.c -o program-support/worlds_stdout.o \
    && gfortran -std=f2018 -Wall -c program-support/worlds_trace.f90 -J program-support -o program-support/worlds_trace.o \
    && gcc -O1 -Wall -Wextra -c program-support/worlds_trace.c -o program-support/worlds_trace_c.o

ENTRYPOINT ["/opt/test-runner/bin/run.sh"]
