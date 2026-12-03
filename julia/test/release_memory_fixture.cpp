#include <atomic>
#include <cstdlib>
#include <cstring>

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif

namespace {
int result = 0;
bool threaded = true;
std::atomic<int> calls{0};
std::atomic<int> allocated{0};
std::atomic<int> freed{0};
int model;
}

extern "C" {
EXPORT void fixture_reset(int code, bool threads) {
  result = code;
  threaded = threads;
  calls = allocated = freed = 0;
}
EXPORT int fixture_calls() { return calls; }
EXPORT int fixture_allocated() { return allocated; }
EXPORT int fixture_freed() { return freed; }
EXPORT void* bs_model_construct(const char*, unsigned int, char**) {
  return &model;
}
EXPORT void bs_model_destruct(void*) {}
EXPORT int bs_param_unc_num(void*) { return 0; }
EXPORT const char* bs_model_info(void*) {
  return threaded ? "STAN_THREADS=true" : "STAN_THREADS=false";
}
EXPORT int bs_release_memory(char** error) {
  ++calls;
  if (result < 0) {
    const char message[] = "fixture release failure";
    *error = static_cast<char*>(std::malloc(sizeof(message)));
    std::memcpy(*error, message, sizeof(message));
    ++allocated;
  }
  return result;
}
EXPORT void bs_free_error_msg(char* error) {
  std::free(error);
  ++freed;
}
}
