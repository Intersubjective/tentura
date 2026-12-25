/* The encoder's C ABI in front of a library this one is linked against:
 * native/statement_encoder's test runtime, or the shipped library.
 *
 * It appends to PROBE_DIR/events what the server does with the session, and
 * holds a call for as long as a file of the given name exists in PROBE_DIR.
 * Every function that is not here comes from the library behind it. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { NOT_READY = 1, ABI_MISMATCH = 2 };

/* Absent from the shipped library. */
extern int32_t fixture_open(uint32_t, const void *, uint64_t *)
    __attribute__((weak));
extern void fixture_release(void) __attribute__((weak));

static void in_probe_dir(char *path, size_t size, const char *name) {
  const char *directory = getenv("PROBE_DIR");
  snprintf(path, size, "%s/%s", directory ? directory : "/nonexistent", name);
}

static void record(const char *event) {
  char path[4096];
  in_probe_dir(path, sizeof path, "events");
  int file = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
  if (file < 0) abort();
  if (write(file, event, strlen(event)) < 0) abort();
  close(file);
}

static int switched_on(const char *name) {
  char path[4096];
  in_probe_dir(path, sizeof path, name);
  return access(path, F_OK) == 0;
}

static void *behind(const char *name) {
  void *function = dlsym(RTLD_NEXT, name);
  if (!function) abort();
  return function;
}

static uint32_t real_version(void) {
  return ((uint32_t(*)(void))behind("statement_encoder_abi_version"))();
}

uint32_t statement_encoder_abi_version(void) {
  const char *other = getenv("STUB_ABI_VERSION");
  return other ? (uint32_t)atoi(other) : real_version();
}

int32_t statement_encoder_open(uint32_t version, const uint8_t *directory,
                               size_t length, const void *config,
                               uint64_t *handle) {
  if (version != statement_encoder_abi_version()) return ABI_MISMATCH;
  record("open\n");
  while (switched_on("hold-open")) usleep(5000);
  if (fixture_open) return fixture_open(real_version(), config, handle);
  return ((int32_t(*)(uint32_t, const uint8_t *, size_t, const void *,
                      uint64_t *))behind("statement_encoder_open"))(
      real_version(), directory, length, config, handle);
}

/* Looks to the caller like a runtime that has not finished. */
int32_t statement_encoder_collect(uint64_t handle, uint64_t request,
                                  void **result) {
  if (switched_on("hold-encode")) return NOT_READY;
  return ((int32_t(*)(uint64_t, uint64_t, void **))behind(
      "statement_encoder_collect"))(handle, request, result);
}

/* Shutdown waits for the running request, so let a held one finish. */
int32_t statement_encoder_shutdown(uint64_t handle) {
  if (fixture_release) fixture_release();
  int32_t status = ((int32_t(*)(uint64_t))behind(
      "statement_encoder_shutdown"))(handle);
  record(status == 0 ? "closed\n" : "close failed\n");
  return status;
}
