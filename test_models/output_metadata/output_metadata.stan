data {
  int<lower=0> N;
  int<lower=0> L;
  array[3] int<lower=1> labels;
}
transformed data {
  int J = max(labels);
  int R = poisson_rng(4);
}
parameters {
  real alpha;
  matrix[N, 0] direct;
  matrix[0, N] zero_outer;
  matrix[2, 3] ordinary;
  cholesky_factor_corr[3] square;
  array[2] cov_matrix[2] squares;
  array[0, N] matrix[2, 3] empty_array;
  tuple(matrix[J, 0], tuple(vector[2], real)) nested;
  array[L] tuple(matrix[N, 0], real) tuples;
  complex z;
  complex_vector[2] zv;
  complex_matrix[2, 0] zm;
}
transformed parameters {
  matrix[J, 0] derived;
  reject("metadata must not execute transformed parameters");
}
model {
  reject("metadata must not execute the model");
}
generated quantities {
  matrix[R, 0] seeded;
  int count;
  reject("metadata must not execute generated quantities");
}
