// Local development only. The supervisor publishes complete, uniquely named
// images. Keep mappings alive because returned strings may refer to literals.
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>

typedef uint64_t (*handler)(uint64_t);
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static handler active;
static unsigned long seen;
static struct stat last_marker;

// Optional LLVM 23 C interface. Resolve it once, under the refresh lock.
// Each generation gets a separate symbol table and shares only host exports.
#include <string.h>
#define ORC_API(X) \
    X(void, InitializeAArch64TargetInfo, (void)) \
    X(void, InitializeAArch64Target, (void)) \
    X(void, InitializeAArch64TargetMC, (void)) \
    X(void, InitializeAArch64AsmPrinter, (void)) \
    X(void *, OrcCreateLLJIT, (void **, void *)) \
    X(void *, OrcDisposeLLJIT, (void *)) \
    X(void *, OrcLLJITGetMainJITDylib, (void *)) \
    X(char, OrcLLJITGetGlobalPrefix, (void *)) \
    X(void *, OrcCreateDynamicLibrarySearchGeneratorForProcess, (void **, char, void *, void *)) \
    X(void, OrcJITDylibAddGenerator, (void *, void *)) \
    X(void *, CreateMemoryBufferWithMemoryRangeCopy, (const char *, size_t, const char *)) \
    X(void *, OrcLLJITAddObjectFile, (void *, void *, void *)) \
    X(void *, OrcLLJITLookup, (void *, uint64_t *, const char *)) \
    X(char *, GetErrorMessage, (void *)) \
    X(void, DisposeErrorMessage, (char *))
#define DECLARE(ret, name, args) static ret (*name) args;
ORC_API(DECLARE)
#undef DECLARE

static int orc_init(void) {
    static int ready;
    if (ready) return 1;
    const char *lib = getenv("BLOOD_LIBLLVM");
    if (!lib || *lib != '/') return 0;
    void *llvm = dlopen(lib, RTLD_NOW | RTLD_LOCAL);
    if (!llvm) { fprintf(stderr, "%s\n", dlerror()); return 0; }
#define RESOLVE(ret, name, args) if (!(name = dlsym(llvm, "LLVM" #name))) { \
    fprintf(stderr, "%s\n", dlerror()); dlclose(llvm); return 0; }
    ORC_API(RESOLVE)
#undef RESOLVE
    InitializeAArch64TargetInfo();
    InitializeAArch64Target();
    InitializeAArch64TargetMC();
    InitializeAArch64AsmPrinter();
    ready = 1;
    return 1;
}

static int failed(void *err) {
    if (!err) return 0;
    char *msg = GetErrorMessage(err);
    fprintf(stderr, "ORC: %s\n", msg);
    DisposeErrorMessage(msg);
    return 1;
}

static handler load_objects(const char *path) {
    if (!orc_init()) return NULL;
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    char magic[8];
    void *jit = NULL, *gen = NULL;
    uint64_t addr = 0;
    if (fread(magic, 1, 8, file) != 8 || memcmp(magic, "BLORC001", 8)) goto reject;
    if (failed(OrcCreateLLJIT(&jit, NULL))) goto reject;
    void *jd = OrcLLJITGetMainJITDylib(jit);
    if (failed(OrcCreateDynamicLibrarySearchGeneratorForProcess(
            &gen, OrcLLJITGetGlobalPrefix(jit), NULL, NULL))) goto reject;
    OrcJITDylibAddGenerator(jd, gen);
    for (;;) {
        uint64_t size;
        size_t n = fread(&size, 1, sizeof size, file);
        if (!n && feof(file)) break;
        if (n != sizeof size || !size || size > 128*1024*1024) goto reject;
        char *data = malloc(size);
        if (!data || fread(data, 1, size, file) != size) { free(data); goto reject; }
        void *buf = CreateMemoryBufferWithMemoryRangeCopy(data, size, path);
        free(data);
        if (failed(OrcLLJITAddObjectFile(jit, jd, buf))) goto reject;
    }
    if (failed(OrcLLJITLookup(jit, &addr, "bl_call")) || !addr) goto reject;
    fclose(file);
    return (handler)addr;
reject:
    if (jit) failed(OrcDisposeLLJIT(jit));
    fclose(file);
    fprintf(stderr, "Rejected ORC handler %s\n", path);
    return NULL;
}

static void refresh(const char *dir) {
    char path[PATH_MAX];
    int count = snprintf(path, sizeof path, "%s/current", dir);
    if (count < 0 || (size_t)count >= sizeof path) return;
    // The supervisor atomically renames a fresh marker. Skip opening and
    // parsing it on every request for an unchanged generation.
    struct stat st;
    if (stat(path, &st) != 0) return;
    if (seen && st.st_ino == last_marker.st_ino &&
        st.st_mtimespec.tv_sec == last_marker.st_mtimespec.tv_sec &&
        st.st_mtimespec.tv_nsec == last_marker.st_mtimespec.tv_nsec) return;
    FILE *marker = fopen(path, "r");
    if (!marker) return;
    unsigned long generation = 0;
    int parsed = fscanf(marker, "%lu", &generation);
    fclose(marker);
    if (parsed != 1 || generation <= seen) return;
    last_marker = st;
    seen = generation;
    count = snprintf(path, sizeof path, "%s/%lu.dylib", dir, generation);
    if (count < 0 || (size_t)count >= sizeof path) return;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    handler next;
    const char *orc = getenv("BLOOD_DEV_ORC");
    if (orc && !strcmp(orc, "1")) {
        next = load_objects(path);
        if (!next) return;
    } else {
        void *image = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        if (!image) { fprintf(stderr, "reload failed: %s\n", dlerror()); return; }
        next = (handler)dlsym(image, "bl_call");
        if (!next) {
            fprintf(stderr, "missing bl_call: %s\n", dlerror());
            dlclose(image);
            return;
        }
    }
    active = next;
    if (getenv("BLOODLINE_LIVE_TIMING")) {
        uint64_t elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start;
        fprintf(stderr, "Loaded handler %lu in %.3f ms\n", generation, elapsed / 1e6);
    }
}

uint64_t bl_load(uint64_t request) {
    const char *dir = getenv("BLOODLINE_LIVE_DIR");
    if (!dir || *dir != '/') return 0;
    pthread_mutex_lock(&lock);
    refresh(dir);
    handler call = active;
    pthread_mutex_unlock(&lock);
    return call ? call(request) : 0;
}
