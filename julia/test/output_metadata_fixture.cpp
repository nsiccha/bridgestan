#include <atomic>
#include <cstdlib>
#include <cstring>
#include <string>

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif

// One model at a time. Keep the sentinel in static storage so even an early
// destructor can be observed without ever dereferencing a deleted model.
namespace {
std::string response;
void (*collect)() = nullptr;
std::atomic<int> destroyed{0};
int early = 0, results_freed = 0, errors_freed = 0;
}  // namespace

extern "C" {
EXPORT void fixture_collect(void (*callback)()) { collect = callback; }
EXPORT int fixture_destroyed() { return destroyed; }
EXPORT int fixture_early() { return early; }
EXPORT int fixture_results_freed() { return results_freed; }
EXPORT int fixture_errors_freed() { return errors_freed; }

EXPORT void* bs_model_construct(const char* data, unsigned int, char**) {
  response = data;
  destroyed = early = results_freed = errors_freed = 0;
  return &response;
}
EXPORT int bs_param_unc_num(void*) { return 0; }
EXPORT void bs_model_destruct(void*) { ++destroyed; }

EXPORT int bs_output_metadata(void*, char** out, char** error) {
  if (collect)
    collect();
  early = destroyed;
  *out = *error = nullptr;
  if (response == "domain" || response == "failure") {
    *error = strdup(response.c_str());
    return response == "domain" ? -2 : -1;
  }
  *out = strdup(response.c_str());
  return 0;
}

EXPORT void bs_free_output_metadata(char* result) {
  ++results_freed;
  std::free(result);
}
EXPORT void bs_free_error_msg(char* error) {
  ++errors_freed;
  std::free(error);
}
}
