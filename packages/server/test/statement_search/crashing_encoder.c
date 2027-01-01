/* The encoder's C ABI (native/statement_encoder/src/ffi.rs, version 1) without
 * a model, whose native call can be held, can fail and can end the process.
 *
 * One thread takes one request at a time, queries first, from a bounded queue
 * with the same limits as the real library. Vectors have the real dimension,
 * so PostgreSQL accepts them. PROBE_DIR/events lists what the library was
 * asked, one line each, with every text in hex:
 *   open | closed | accepted <kind> <text>[,<text>] | start <kind> <text>[,...]
 * Kind 1 is a query, kind 2 a passage.
 *
 * Switches are files in PROBE_DIR:
 *   hold-open     loading does not finish
 *   abort-open    loading ends the process
 *   hold-encode   a request does not finish if one of its texts contains the
 *                 content of the file; an empty file holds every request
 * Words in a text decide what happens to its request:
 *   Abortnow      writes the text to stderr and ends the process
 *   Failalways    an ordinary failure, each time
 *   Failonce      an ordinary failure, the first time */
#define _GNU_SOURCE
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { DIMENSION = 768, QUERY = 1, PASSAGE = 2, SLOTS = 256 };
enum {
  OK = 0,
  NOT_READY = 1,
  ABI_MISMATCH = 2,
  QUEUE_FULL = 3,
  CANCELLED = 4,
  UNKNOWN_REQUEST = 5,
  INVALID_ARGUMENT = 6,
  INTERNAL_ERROR = 8,
  CLOSED = 9
};
enum { FREE = 0, QUEUED, RUNNING, DONE, FAILED, DROPPED };

typedef struct {
  uint32_t queue_capacity, interactive_reserve, max_text_bytes, max_batch;
} Config;
typedef struct {
  const uint8_t *data;
  size_t length;
} Text;
typedef struct {
  const float *values;
  size_t rows, dimension;
} Vectors;
typedef struct {
  uint64_t id;
  int state;
  uint32_t kind;
  size_t count;
  char **texts;
  Vectors *result;
} Request;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static Request requests[SLOTS];
static Config limits;
static uint64_t last_id, session;
static int closing;
static pthread_t worker;

static void in_probe_dir(char *path, size_t size, const char *name) {
  const char *directory = getenv("PROBE_DIR");
  snprintf(path, size, "%s/%s", directory ? directory : "/nonexistent", name);
}

static void record(const char *event, uint32_t kind, char **texts,
                   size_t count) {
  size_t size = 64;
  for (size_t i = 0; i < count; i++) size += 2 * strlen(texts[i]) + 1;
  char *line = malloc(size);
  size_t used = (size_t)sprintf(line, "%s", event);
  if (count) used += (size_t)sprintf(line + used, " %u ", kind);
  for (size_t i = 0; i < count; i++) {
    if (i) line[used++] = ',';
    for (const char *c = texts[i]; *c; c++)
      used += (size_t)sprintf(line + used, "%02x", (unsigned char)*c);
  }
  line[used++] = '\n';
  char path[4096];
  in_probe_dir(path, sizeof path, "events");
  int file = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
  if (file < 0 || write(file, line, used) != (ssize_t)used) _exit(99);
  close(file);
  free(line);
}

static int switched_on(const char *name) {
  char path[4096];
  in_probe_dir(path, sizeof path, name);
  return access(path, F_OK) == 0;
}

static int mentions(const Request *request, const char *word) {
  for (size_t i = 0; i < request->count; i++)
    if (strstr(request->texts[i], word)) return 1;
  return 0;
}

static int held(const Request *request) {
  char path[4096], word[256];
  in_probe_dir(path, sizeof path, "hold-encode");
  int file = open(path, O_RDONLY | O_CLOEXEC);
  if (file < 0) return 0;
  ssize_t length = read(file, word, sizeof word - 1);
  close(file);
  word[length > 0 ? length : 0] = 0;
  return mentions(request, word);
}

/* The first failure is remembered next to the events, across processes. */
static int fails_once(const Request *request) {
  if (!mentions(request, "Failonce") || switched_on("failed-once")) return 0;
  char path[4096];
  in_probe_dir(path, sizeof path, "failed-once");
  close(open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0600));
  return 1;
}

/* What this library returns: a unit vector, distinct for each kind and text. */
void fixture_vector(uint32_t kind, const uint8_t *text, size_t length,
                    float *values) {
  uint64_t state = 0xcbf29ce484222325u ^ kind;
  for (size_t i = 0; i < length; i++)
    state = (state ^ text[i]) * 0x100000001b3u;
  if (!state) state = 1;
  double sum = 0;
  for (int i = 0; i < DIMENSION; i++) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    values[i] = (float)((double)(state >> 11) / 9007199254740992.0 - 0.5);
    sum += (double)values[i] * values[i];
  }
  float norm = (float)sqrt(sum);
  for (int i = 0; i < DIMENSION; i++) values[i] /= norm;
  /* The server drops weak neighbours, so the one query that has to find the
   * unrelated text by meaning ("telescope" for "Repaired a bicycle", or a Post that
   * starts with the late-root filler, or the text
   * the Request under test is searched for) gets a direction close to it.
   * Every other pair stays nearly orthogonal. */
  if (memmem(text, length, "telescope", 9) ||
      memmem(text, length, "Repaired a bicycle", 18) ||
      memmem(text, length, "Morning news ", 13) ||
      memmem(text, length, "PostgreSQL setup", 16)) {
    for (int i = 0; i < DIMENSION; i++) values[i] *= 0.3f;
    values[0] += 1.0f;
    norm = 0;
    for (int i = 0; i < DIMENSION; i++) norm += values[i] * values[i];
    norm = (float)sqrt(norm);
    for (int i = 0; i < DIMENSION; i++) values[i] /= norm;
  }
}

static Vectors *encode(const Request *request) {
  float *values = malloc(sizeof(float) * DIMENSION * request->count);
  for (size_t i = 0; i < request->count; i++)
    fixture_vector(request->kind, (const uint8_t *)request->texts[i],
                   strlen(request->texts[i]), values + i * DIMENSION);
  Vectors *vectors = malloc(sizeof *vectors);
  *vectors = (Vectors){values, request->count, DIMENSION};
  return vectors;
}

static void clear(Request *request) {
  for (size_t i = 0; i < request->count; i++) free(request->texts[i]);
  free(request->texts);
  *request = (Request){0};
}

static size_t waiting(uint32_t kind) {
  size_t count = 0;
  for (int i = 0; i < SLOTS; i++)
    count += requests[i].state == QUEUED && (!kind || requests[i].kind == kind);
  return count;
}

static Request *next(void) {
  for (uint32_t kind = QUERY; kind <= PASSAGE; kind++) {
    Request *first = NULL;
    for (int i = 0; i < SLOTS; i++)
      if (requests[i].state == QUEUED && requests[i].kind == kind &&
          (!first || requests[i].id < first->id))
        first = &requests[i];
    if (first) return first;
  }
  return NULL;
}

static void *run(void *unused) {
  (void)unused;
  pthread_mutex_lock(&lock);
  for (;;) {
    Request *request;
    while (!closing && !(request = next())) pthread_cond_wait(&changed, &lock);
    if (closing) break;
    request->state = RUNNING;
    pthread_mutex_unlock(&lock);
    record("start", request->kind, request->texts, request->count);
    /* Shutdown lets the held request finish. */
    while (!__atomic_load_n(&closing, __ATOMIC_SEQ_CST) && held(request))
      usleep(2000);
    if (mentions(request, "Abortnow")) {
      for (size_t i = 0; i < request->count; i++)
        fprintf(stderr, "cannot encode %s\n", request->texts[i]);
      fflush(stderr);
      abort();
    }
    int failed = mentions(request, "Failalways") || fails_once(request);
    Vectors *result = failed ? NULL : encode(request);
    pthread_mutex_lock(&lock);
    if (request->state == RUNNING) {
      request->state = failed ? FAILED : DONE;
      request->result = result;
    }
  }
  pthread_mutex_unlock(&lock);
  return NULL;
}

uint32_t statement_encoder_abi_version(void) { return 1; }

int32_t statement_encoder_open(uint32_t version, const uint8_t *directory,
                               size_t length, const Config *config,
                               uint64_t *handle) {
  (void)directory;
  (void)length;
  if (version != 1) return ABI_MISMATCH;
  record("open", 0, NULL, 0);
  while (switched_on("hold-open")) usleep(2000);
  if (switched_on("abort-open")) abort();
  limits = *config;
  closing = 0;
  if (pthread_create(&worker, NULL, run, NULL)) return INTERNAL_ERROR;
  *handle = session = ++last_id;
  return OK;
}

int32_t statement_encoder_enqueue(uint64_t handle, uint32_t kind,
                                  const Text *texts, size_t count,
                                  uint64_t *id) {
  if (kind != QUERY && kind != PASSAGE) return INVALID_ARGUMENT;
  if (!count || count > limits.max_batch) return INVALID_ARGUMENT;
  for (size_t i = 0; i < count; i++)
    if (texts[i].length > limits.max_text_bytes) return INVALID_ARGUMENT;
  pthread_mutex_lock(&lock);
  int32_t status = OK;
  Request *slot = NULL;
  for (int i = 0; i < SLOTS && !slot; i++)
    if (requests[i].state == FREE) slot = &requests[i];
  if (handle != session || closing) {
    status = CLOSED;
  } else if (!slot || waiting(0) >= limits.queue_capacity ||
             (kind == PASSAGE &&
              waiting(PASSAGE) >=
                  limits.queue_capacity - limits.interactive_reserve)) {
    status = QUEUE_FULL;
  } else {
    char **copies = malloc(sizeof(char *) * count);
    for (size_t i = 0; i < count; i++)
      copies[i] = strndup((const char *)texts[i].data, texts[i].length);
    *slot = (Request){++last_id, QUEUED, kind, count, copies, NULL};
    *id = slot->id;
    record("accepted", kind, copies, count);
    pthread_cond_signal(&changed);
  }
  pthread_mutex_unlock(&lock);
  return status;
}

static Request *find(uint64_t id) {
  for (int i = 0; i < SLOTS; i++)
    if (requests[i].state != FREE && requests[i].id == id) return &requests[i];
  return NULL;
}

int32_t statement_encoder_collect(uint64_t handle, uint64_t id,
                                  Vectors **result) {
  pthread_mutex_lock(&lock);
  Request *request = find(id);
  int32_t status;
  if (handle != session || closing) {
    status = CLOSED;
  } else if (!request) {
    status = UNKNOWN_REQUEST;
  } else if (request->state == DONE) {
    *result = request->result;
    clear(request);
    status = OK;
  } else if (request->state == FAILED) {
    clear(request);
    status = INTERNAL_ERROR;
  } else {
    /* A dropped request keeps its slot: its thread may still read the text. */
    status = request->state == DROPPED ? CANCELLED : NOT_READY;
  }
  pthread_mutex_unlock(&lock);
  return status;
}

int32_t statement_encoder_cancel(uint64_t handle, uint64_t id) {
  pthread_mutex_lock(&lock);
  Request *request = find(id);
  int32_t status = handle != session || closing ? CLOSED
                   : request                    ? OK
                                                : UNKNOWN_REQUEST;
  if (status == OK) request->state = DROPPED;
  pthread_mutex_unlock(&lock);
  return status;
}

void statement_encoder_release(Vectors *vectors) {
  if (!vectors) return;
  free((void *)vectors->values);
  free(vectors);
}

int32_t statement_encoder_shutdown(uint64_t handle) {
  if (handle != session) return CLOSED;
  pthread_mutex_lock(&lock);
  __atomic_store_n(&closing, 1, __ATOMIC_SEQ_CST);
  session = 0;
  pthread_cond_signal(&changed);
  pthread_mutex_unlock(&lock);
  pthread_join(worker, NULL);
  record("closed", 0, NULL, 0);
  return OK;
}
