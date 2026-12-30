// Keeps the state of the traced copy of main.f90 and sends its events to the caller.
//
// The traced copy is built with -finstrument-functions, so gfortran calls __cyg_profile_func_enter and
// __cyg_profile_func_exit around every procedure. Each call starts a frame, which holds the line that the
// procedure is running and the last value sent for each of its variables. So a recursive call has its own.

#define _GNU_SOURCE
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LINE_LIMIT 10000

// worlds_trace.f90 defines it, and skips formatting values once it is 0.
extern int worlds_tracing;

struct variable {
   char *name;
   char *text;
};

struct frame {
   int line;
   int count;
   int capacity;
   struct variable *variables;
};

static int calls = -1;
static int lines;
static struct frame *frames;
static int depth;
static int frames_capacity;

__attribute__((constructor)) static void open_calls(void)
{
   const char *path = getenv("INTEROP_CALLS");
   calls = path ? open(path, O_WRONLY | O_CLOEXEC) : -1;
   if (calls < 0)
      worlds_tracing = 0;
}

static void send(const char *event, size_t length)
{
   while (length > 0) {
      ssize_t written = write(calls, event, length);
      if (written <= 0)
         return;
      event += written;
      length -= (size_t)written;
   }
}

static char *append(char *at, const char *text)
{
   size_t length = strlen(text);
   memcpy(at, text, length);
   return at + length;
}

static char *append_number(char *at, int number)
{
   char digits[16];
   int count = 0;
   if (number < 0) {
      *at++ = '-';
      number = -number;
   }
   do {
      digits[count++] = (char)('0' + number % 10);
      number /= 10;
   } while (number > 0);
   while (count > 0)
      *at++ = digits[--count];
   return at;
}

static char *append_escaped(char *at, const char *text)
{
   for (; *text; text++) {
      switch (*text) {
      case '\\': at = append(at, "\\\\"); break;
      case '\t': at = append(at, "\\t"); break;
      case '\n': at = append(at, "\\n"); break;
      case '\r': at = append(at, "\\r"); break;
      default: *at++ = *text;
      }
   }
   return at;
}

static struct frame *current_frame(void)
{
   if (depth >= frames_capacity) {
      int capacity = depth + 64;
      struct frame *grown = realloc(frames, (size_t)capacity * sizeof *frames);
      if (!grown)
         return NULL;
      memset(grown + frames_capacity, 0, (size_t)(capacity - frames_capacity) * sizeof *frames);
      frames = grown;
      frames_capacity = capacity;
   }
   return &frames[depth];
}

static void clear_frame(struct frame *frame)
{
   for (int i = 0; i < frame->count; i++) {
      free(frame->variables[i].name);
      free(frame->variables[i].text);
   }
   frame->count = 0;
   frame->line = 0;
}

void __cyg_profile_func_enter(void *function, void *caller)
{
   (void)function;
   (void)caller;
   depth++;
   struct frame *frame = current_frame();
   if (frame)
      clear_frame(frame);
}

void __cyg_profile_func_exit(void *function, void *caller)
{
   (void)function;
   (void)caller;
   if (depth > 0)
      depth--;
}

void worlds_line(int line)
{
   if (!worlds_tracing)
      return;
   struct frame *frame = current_frame();
   if (frame)
      frame->line = line;

   char event[64];
   char *end = event;
   if (++lines > LINE_LIMIT) {
      worlds_tracing = 0;
      end = append(end, "@lines_stopped\t");
   } else {
      end = append(end, "@line_started\t");
   }
   end = append_number(end, line);
   *end++ = '\n';
   send(event, (size_t)(end - event));
}

void worlds_begin(int line)
{
   struct frame *frame = current_frame();
   if (frame && worlds_tracing)
      frame->line = line;
}

// Sends the value if it differs from the last one this frame sent for the name, or if it is the first.
void worlds_value(const char *name, const char *text)
{
   struct frame *frame = current_frame();
   if (!frame || !worlds_tracing)
      return;

   struct variable *variable = NULL;
   for (int i = 0; i < frame->count; i++) {
      if (strcmp(frame->variables[i].name, name) == 0) {
         variable = &frame->variables[i];
         break;
      }
   }
   if (variable && strcmp(variable->text, text) == 0)
      return;

   if (!variable) {
      if (frame->count == frame->capacity) {
         int capacity = frame->capacity + 16;
         struct variable *grown = realloc(frame->variables, (size_t)capacity * sizeof *grown);
         if (!grown)
            return;
         frame->variables = grown;
         frame->capacity = capacity;
      }
      variable = &frame->variables[frame->count++];
      variable->name = strdup(name);
      variable->text = NULL;
   }
   free(variable->text);
   variable->text = strdup(text);

   char *event = malloc(64 + 2 * (strlen(name) + strlen(text)));
   if (!event)
      return;
   char *end = append(event, "@variable_changed\t");
   end = append_number(end, frame->line);
   *end++ = '\t';
   end = append_escaped(end, name);
   *end++ = '\t';
   end = append_escaped(end, text);
   *end++ = '\n';
   send(event, (size_t)(end - event));
   free(event);
}
