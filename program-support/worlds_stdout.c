// Sends each print of the program to the caller as @stdout_written, with the line that printed it.
//
// gfortran turns each `print` or `write` into a call to _gfortran_st_write, the calls that write each item,
// and a call to _gfortran_st_write_done. Before the first call, it fills in a parameter block that starts
// with the unit, the source file and the line. This file defines both functions, so the program calls them
// in place of libgfortran's, and they call libgfortran's own through dlsym(RTLD_NEXT, ...).
//
// gfortran buffers stdout when it isn't a terminal, so fd 1 points at a temporary file.
// After each statement that wrote to unit 6, the unit is flushed, and what the file holds is sent
// to the caller with the statement's line, copied to the real stdout, and cleared.
// The engine removes the copies that an event already covers.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// The start of libgfortran's st_parameter_common.
typedef struct {
   int32_t flags;
   int32_t unit;
   const char *filename;
   int32_t line;
} worlds_io_common;

extern void _gfortran_flush_i4(int32_t *unit);

static int calls_fd = -1;
static int capture_fd = -1;
static int real_stdout = -1;
static int depth;
static int statement_line;

static void write_all(int fd, const char *text, size_t length)
{
   while (length > 0) {
      ssize_t written = write(fd, text, length);
      if (written <= 0)
         return;
      text += written;
      length -= (size_t)written;
   }
}

// Builds the event in one buffer, so a single write puts it on the pipe.
static void send_event(int line, const char *text, size_t length)
{
   char *event = malloc(64 + 2 * length);
   if (!event)
      return;
   size_t n = 0;
   memcpy(event, "@stdout_written\t", 16);
   n = 16;
   if (line > 0) {
      char digits[16];
      int count = 0;
      for (int value = line; value > 0; value /= 10)
         digits[count++] = (char)('0' + value % 10);
      while (count > 0)
         event[n++] = digits[--count];
   }
   event[n++] = '\t';
   for (size_t i = 0; i < length; i++) {
      switch (text[i]) {
      case '\\': event[n++] = '\\'; event[n++] = '\\'; break;
      case '\t': event[n++] = '\\'; event[n++] = 't'; break;
      case '\n': event[n++] = '\\'; event[n++] = 'n'; break;
      case '\r': event[n++] = '\\'; event[n++] = 'r'; break;
      default: event[n++] = text[i];
      }
   }
   event[n++] = '\n';
   write_all(calls_fd, event, n);
   free(event);
}

// Sends and passes on what the program has printed since the last time.
static void pass_on_captured(int line)
{
   struct stat status;
   if (fstat(capture_fd, &status) != 0 || status.st_size == 0)
      return;
   size_t length = (size_t)status.st_size;
   char *text = malloc(length);
   if (text && pread(capture_fd, text, length, 0) == (ssize_t)length) {
      send_event(line, text, length);
      write_all(real_stdout, text, length);
   }
   free(text);
   if (ftruncate(capture_fd, 0) != 0)
      return;
   lseek(capture_fd, 0, SEEK_SET);
}

__attribute__((constructor)) static void start_capture(void)
{
   const char *calls_path = getenv("INTEROP_CALLS");
   if (!calls_path || (calls_fd = open(calls_path, O_WRONLY | O_CLOEXEC)) < 0)
      return;

   const char *tmp = getenv("TMPDIR");
   char path[4096];
   size_t length = strlen(tmp && *tmp ? tmp : "/tmp");
   if (length > sizeof path - 32)
      return;
   memcpy(path, tmp && *tmp ? tmp : "/tmp", length);
   memcpy(path + length, "/worlds-stdout-XXXXXX", 22);
   capture_fd = mkstemp(path);
   if (capture_fd < 0)
      return;
   unlink(path);
   real_stdout = dup(1);
   dup2(capture_fd, 1);
}

// Anything written to stdout outside a print statement, such as by C code, is passed on at the end.
// Each print statement has already flushed unit 6, and libgfortran may have closed its units by now,
// so the unit isn't flushed here.
__attribute__((destructor)) static void end_capture(void)
{
   if (capture_fd >= 0)
      pass_on_captured(0);
}

static int is_main_file(const char *filename)
{
   if (!filename)
      return 0;
   const char *slash = strrchr(filename, '/');
   return strcmp(slash ? slash + 1 : filename, "main.f90") == 0;
}

void _gfortran_st_write(worlds_io_common *parameters)
{
   static void (*real)(worlds_io_common *);
   if (!real)
      real = (void (*)(worlds_io_common *))dlsym(RTLD_NEXT, "_gfortran_st_write");
   if (depth == 0)
      statement_line = is_main_file(parameters->filename) ? parameters->line : 0;
   depth++;
   real(parameters);
}

void _gfortran_st_write_done(worlds_io_common *parameters)
{
   static void (*real)(worlds_io_common *);
   if (!real)
      real = (void (*)(worlds_io_common *))dlsym(RTLD_NEXT, "_gfortran_st_write_done");
   real(parameters);
   depth--;
   if (depth == 0 && capture_fd >= 0 && parameters->unit == 6) {
      int32_t unit = 6;
      _gfortran_flush_i4(&unit);
      pass_on_captured(statement_line);
   }
}
