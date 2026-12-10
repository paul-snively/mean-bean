/* stubs.c — the four primitives OCaml's Unix module does not expose, needed by corpcheck so the
   corpora gate can cap a child's address space, sleep sub-second, and reap it with an exact
   peak-RSS number — all without a shell. Copied verbatim from the proven scratch measure harness
   (the setaffinity stub is omitted: the gate does not pin cores, exactly like the shell leg).

   The rlimit call is made in the forked child, after fork() and before execv(), so the cap binds
   the program being measured and never the harness itself. Setting rlim_max as well as rlim_cur is
   deliberate: a child must not be able to raise its own ceiling. */
#define _GNU_SOURCE
#include <caml/mlvalues.h>
#include <caml/memory.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>

/* kilobytes, matching `ulimit -v` and /usr/bin/time's %M, so lane numbers read the same everywhere */
CAMLprim value caml_setrlimit_as_kb(value kb)
{
  struct rlimit r;
  rlim_t bytes = (rlim_t)(Int64_val(kb)) * 1024u;
  r.rlim_cur = bytes; r.rlim_max = bytes;
  if (setrlimit(RLIMIT_AS, &r) != 0) caml_failwith("setrlimit_as_kb");
  return Val_unit;
}

CAMLprim value caml_nap(value vsec)
{
  double s = Double_val(vsec);
  struct timespec ts;
  ts.tv_sec = (time_t)s;
  ts.tv_nsec = (long)((s - (double)ts.tv_sec) * 1e9);
  while (nanosleep(&ts, &ts) == -1) { }        /* retry on EINTR: a signal is not a reason to stop polling */
  return Val_unit;
}

CAMLprim value caml_monotonic_ms(value unit)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return Val_int((int)(ts.tv_sec * 1000L + ts.tv_nsec / 1000000L));
}

/* wait4 without WNOHANG semantics of Unix.waitpid: it reaps the child AND reports its exact usage.
   Unix.waitpid discards rusage, and a zombie's /proc/<pid>/status has already forgotten VmHWM, so
   sampling /proc only ever gives a lower bound. This gives the true peak resident set.

   Returns [| kind; code; maxrss_kB; cpu_ms |]:
     kind 0 = still running (nothing reaped), 1 = WEXITED (code = exit status),
     kind 2 = WSIGNALED (code = signal), 3 = WSTOPPED (code = signal) */
CAMLprim value caml_wait4_nb(value vpid)
{
  CAMLparam1(vpid);
  CAMLlocal1(res);
  int status = 0;
  struct rusage ru;
  pid_t r = wait4(Int_val(vpid), &status, WNOHANG, &ru);
  res = caml_alloc_tuple(4);
  if (r == 0) {
    Store_field(res, 0, Val_int(0)); Store_field(res, 1, Val_int(0));
    Store_field(res, 2, Val_int(0)); Store_field(res, 3, Val_int(0));
  } else {
    int kind, code;
    if (r < 0) caml_failwith("wait4");
    if (WIFEXITED(status))       { kind = 1; code = WEXITSTATUS(status); }
    else if (WIFSIGNALED(status)){ kind = 2; code = WTERMSIG(status); }
    else                         { kind = 3; code = WSTOPSIG(status); }
    Store_field(res, 0, Val_int(kind));
    Store_field(res, 1, Val_int(code));
    /* struct rusage.ru_maxrss is already kilobytes on Linux */
    Store_field(res, 2, Val_int((int)ru.ru_maxrss));
    Store_field(res, 3, Val_int((int)(ru.ru_utime.tv_sec * 1000L + ru.ru_utime.tv_usec / 1000L)));
  }
  CAMLreturn(res);
}
