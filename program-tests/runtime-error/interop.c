#define _GNU_SOURCE

#include <fcntl.h>
#include <link.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <unwind.h>

static FILE *calls;
static FILE *replies;
static char *reply;
static size_t reply_size;

static FILE *line_questions;
static FILE *line_answers;
static uintptr_t load_address;

// Fortran gives a program no way to learn the line it was called from.
// The program is built with -g, so addr2line can turn the address of a call into its line.
// One addr2line runs beside the program and answers every call.
// It ends when the program does, because its input closes.
static void start_addr2line(void)
{
   static char program[4096];
   int questions[2], answers[2];

   ssize_t length = readlink("/proc/self/exe", program, sizeof program - 1);
   if (length < 0 || pipe(questions) != 0 || pipe(answers) != 0)
      return;
   program[length] = '\0';

   pid_t child = fork();
   if (child < 0)
      return;
   if (child == 0) {
      dup2(questions[0], 0);
      dup2(answers[1], 1);
      int null = open("/dev/null", O_WRONLY);
      if (null >= 0)
         dup2(null, 2);
      for (int fd = 3; fd < 64; fd++)
         close(fd);
      execlp("addr2line", "addr2line", "-e", program, (char *)NULL);
      _exit(127);
   }
   close(questions[0]);
   close(answers[1]);
   line_questions = fdopen(questions[1], "w");
   line_answers = fdopen(answers[0], "r");
}

static int find_load_address(struct dl_phdr_info *info, size_t size, void *data)
{
   (void)size;
   (void)data;
   load_address = info->dlpi_addr;
   return 1;
}

struct frames {
   int wanted;
   uintptr_t address;
};

static _Unwind_Reason_Code visit_frame(struct _Unwind_Context *context, void *data)
{
   struct frames *frames = data;

   if (frames->wanted-- > 0)
      return _URC_NO_REASON;
   frames->address = (uintptr_t)_Unwind_GetIP(context);
   return _URC_END_OF_STACK;
}

static int line_of(uintptr_t address)
{
   static char answer[4096];

   if (!address || !line_questions)
      return 0;
   // The address is where the call returns to, so one byte back is inside the call.
   fprintf(line_questions, "%#lx\n", (unsigned long)(address - 1 - load_address));
   fflush(line_questions);
   if (!fgets(answer, sizeof answer, line_answers))
      return 0;

   char *colon = strrchr(answer, ':');
   return colon ? atoi(colon + 1) : 0;
}

static const char *send_call(const char *name, int line, const char *arguments)
{
   fprintf(calls, "%s\t%d%s\n", name, line, arguments);
   fflush(calls);

   if (getline(&reply, &reply_size, replies) < 0)
      return NULL;
   reply[strcspn(reply, "\n")] = '\0';

   char *value = strchr(reply, '\t');
   if (value)
      *value++ = '\0';
   return value ? value : "";
}

// Fortran's exec_interop calls this.
// It sends one call and copies the reply's value into value, which is value_size bytes long.
// name and arguments end with a zero byte, and each argument has a tab in front of it.
// It returns the length of the value.
// It stops the program if the caller replies with an error, or says the scenario is complete.
int interop_send(const char *name, const char *arguments, char *value, int value_size)
{
   // Four frames up from here: this function, exec_interop, the library's
   // function, and then the student's code that called it.
   struct frames frames = { 3, 0 };
   _Unwind_Backtrace(visit_frame, &frames);

   const char *replied = send_call(name, line_of(frames.address), arguments);

   // exit closes the program's Fortran units, so what it printed is written out.
   if (replied && strcmp(reply, "done") == 0)
      exit(0);
   if (!replied || strcmp(reply, "ok") != 0)
      exit(1);

   size_t length = strlen(replied);
   if (length > (size_t)value_size)
      length = (size_t)value_size;
   memcpy(value, replied, length);
   return (int)length;
}

__attribute__((constructor)) static void start_interop(void)
{
   const char *calls_path = getenv("INTEROP_CALLS");
   const char *replies_path = getenv("INTEROP_REPLIES");

   if (!calls_path || !replies_path || !(calls = fopen(calls_path, "we")) ||
       !(replies = fopen(replies_path, "re"))) {
      fputs("INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n", stderr);
      _exit(1);
   }
   dl_iterate_phdr(find_load_address, NULL);
   start_addr2line();
   send_call("program_started", 0, "");
}
