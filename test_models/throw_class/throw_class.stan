// One program, two exception classes. Stan's own samplers reject a
// proposal on a std::domain_error and stop on any other exception.
// - std::domain_error: gamma_lpdf's argument check once s overflows to inf
//   (unconstrained s above about 709.8), or reject() when do_reject is 1.
// - std::out_of_range: a[i] with i outside 1:1, e.g. i = 0.
data {
  int i;
  int<lower=0, upper=1> do_reject;
}
parameters {
  real<lower=0> s;
}
model {
  array[1] real a = {1.0};
  if (do_reject) {
    reject("find this text: rejected on purpose");
  }
  s ~ gamma(2, 4);
  target += a[i];
}
