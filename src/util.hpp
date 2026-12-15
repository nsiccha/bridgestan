#ifndef BRIDGESTAN_UTIL_HPP
#define BRIDGESTAN_UTIL_HPP

#include <string>
#include <memory>
#include <vector>
#include <cstring>
#include <sstream>
#include <stdexcept>

namespace bridgestan {

struct free_deleter {
  template <typename T>
  void operator()(T* p) const {
    std::free(const_cast<std::remove_const_t<T>*>(p));
  }
};

using unique_cstr = std::unique_ptr<const char, free_deleter>;

inline unique_cstr make_unique_cstr(const std::string& str) {
  return unique_cstr(strdup(str.c_str()));
}

/**
 * Convert the specified sequence of names to comma-separated value
 * format.  This does a heap allocation, so the resulting string
 * must be freed to prevent a memory leak.  The CSV is output
 * without additional space around the commas.
 *
 * @param names sequence of names to convert
 * @return CSV formatted sequence of names
 */
inline unique_cstr to_csv(const std::vector<std::string>& names) {
  std::stringstream ss;
  for (size_t i = 0; i < names.size(); ++i) {
    if (i > 0)
      ss << ',';
    ss << names[i];
  }
  return make_unique_cstr(ss.str());
}

/**
 * Write the error message for an exception thrown by the function
 * `name` into `error_msg`, if it is not null.
 */
inline void set_error_msg(char** error_msg, const char* name,
                          const char* what) {
  if (error_msg) {
    std::stringstream error;
    error << name << "() failed with exception: " << what << std::endl;
    *error_msg = strdup(error.str().c_str());
  }
}

/**
 * Convert exception-style error handling into our C output parameter
 * style. F is always a lambda, so this code gets inlined and the function
 * call overhead is optimized away.
 *
 * A function returning an `int` code returns -2 when F threw a
 * `std::domain_error` and -1 for any other exception. Stan raises a
 * `std::domain_error` for a failed argument check and for `reject()`,
 * and its own samplers treat exactly this class as rejecting the
 * proposal, so callers need to tell it apart from the others (an index
 * out of range, a size mismatch, ...).
 */
template <typename F>
[[gnu::always_inline]] [[msvc::forceinline]]
inline auto handle_errors(const char* name, char** error_msg, F f) {
  [[maybe_unused]] bool domain_error = false;
  try {
    return f();
  } catch (const std::domain_error& e) {
    domain_error = true;
    set_error_msg(error_msg, name, e.what());
  } catch (const std::exception& e) {
    set_error_msg(error_msg, name, e.what());
  } catch (...) {
    if (error_msg) {
      std::stringstream error;
      error << name << "() failed with unknown exception" << std::endl;
      *error_msg = strdup(error.str().c_str());
    }
  }

  // Handle the return value in the failure case, generically
  using Result = std::invoke_result_t<F>;
  if constexpr (std::is_same_v<Result, int>) {
    return domain_error ? -2 : -1;
  } else if constexpr (std::is_pointer_v<Result>) {
    return static_cast<Result>(nullptr);
  } else {
    // if you end up here as a developer, you need to add a
    // new case for the return type of your function
    static_assert(std::is_same_v<Result, void>, "Unexpected return type");
  }
}

}  // namespace bridgestan
#endif
