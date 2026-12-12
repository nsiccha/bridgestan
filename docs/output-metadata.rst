Request-bound output metadata
=============================

``StanModel.output_metadata()`` (Python), ``output_metadata(sm)`` (Julia) and
``bs_output_metadata()`` (C) describe constrained values using the **same
native model instance** that executes a request. Introduced in this fork's
BridgeStan 2.9.1 (the Julia function in 2.9.2), the capability requires both
the language package and a rebuilt model library using the supplied Stan
model-base boundary. Installing a new wrapper alone does not add symbols to an
existing library. The fork's package-local source pins select
the corresponding native sources; an explicit ``BRIDGESTAN`` override must
provide the same capability.

The boundary is two virtual methods on ``stan::model::model_base``,
``get_constrained_sizedtypes()`` and ``get_unconstrained_sizedtypes()``.
Upstream Stan does not declare them yet
(`stan-dev/stan#3175 <https://github.com/stan-dev/stan/issues/3175>`__), so
this fork's ``stan`` submodule follows the ``dogfood`` branch of
`nsiccha/stan <https://github.com/nsiccha/stan>`__, which adds them to Stan
2.40.0 and reports Stan 2.40.1 in ``model_info()``. A source tree with
upstream's Stan fails to compile ``src/bridgestan.cpp``. A model class that
does not implement the method, such as a hand-written one, still compiles;
querying it returns status -1 with a message naming the unsupported method.

Construction still validates data and executes transformed data normally.
Querying metadata executes no log density, derivative, transformed-parameter
or generated-quantity code. Sizes include constructor seed effects. Query
once for each bound instance; do not cache shapes by source identity alone.

For example, after binding a model declaring ``matrix[N, 0] grid``:

.. code-block:: python

   metadata = model.output_metadata()
   assert metadata["format"] == "bridgestan-output-metadata/1"
   grid = next(row for row in metadata["outputs"] if row["name"] == "grid")
   rows = [[] for _ in range(grid["type"]["rows"])]

The output type is ``{"name": "matrix", "rows": N, "cols": 0}``, even
though there are no expanded coordinate names. Binding ``N=2`` and ``N=3``
therefore retains two and three empty rows, respectively. The same rule holds
for dimensions computed in transformed data and for empty nested containers.

Version 1 schema
----------------

The envelope is ``{"format": "bridgestan-output-metadata/1", "outputs": [...]}``.
Every declared parameter, transformed parameter and generated quantity appears
in declaration order, including empty declarations. An output has an emitted
``name``, ``block`` (``parameters``, ``transformed_parameters`` or
``generated_quantities``), and recursive ``type``:

.. list-table:: Type nodes
   :header-rows: 1
   :widths: 40 60

   * - ``type.name``
     - Other members
   * - ``int``, ``real``, ``complex``
     - None
   * - ``vector``, ``complex_vector``
     - ``length``
   * - ``matrix``, ``complex_matrix``
     - ``rows``, ``cols``
   * - ``array``
     - ``length``, recursive ``element_type``
   * - ``tuple``
     - Integer ``num_elements``, ordered recursive ``element_types``

All sizes/counts are nonnegative JSON integers. Arrays nest once per axis and
retain their element type when length is zero. Tuples preserve positional
structure, with no rectangular flattening. Stan row vectors use the vector
node. Constrained vectors and matrices describe their full value shape, e.g.
``cholesky_factor_corr[3]`` is a 3-by-3 matrix. Complex dimensions count complex
values, not their expanded real/imaginary coordinates. The metadata describes
physical containers; it does not supply semantic ragged groups, logical field
labels, values or constraints. Existing coordinate order is unchanged.

The tree comes from stanc's ``get_constrained_sizedtypes()`` through Stan's
virtual model boundary. BridgeStan validates its structure and normalizes
stanc's textual tuple count to an integer. It never interprets Stan source or
infers dimensions from expanded names. Unsupported types, invalid sizes and
malformed native metadata produce errors, including inside empty containers.
Starting with 2.9.3, the native validator rejects repeated keys in any
object, including nested types and extensions. Rebuild the model library
to get this check. Unique extension fields are preserved.

Ownership and errors
--------------------

.. code-block:: c

   char *metadata = NULL;
   char *error = NULL;
   int status = bs_output_metadata(model, &metadata, &error);
   if (status == 0) {
     /* Consume the UTF-8 JSON, then release this independent allocation. */
     bs_free_output_metadata(metadata);
   } else {
     /* Report error; metadata is NULL. */
     bs_free_error_msg(error);
   }

The result survives model destruction. Each successful query owns a different
allocation; the free function accepts null. Output and error slots must be
distinct and must not own unfreed strings. Status is zero on success, -2 for a
domain error and -1 for other failures. Python copies and frees the native
string even when decoding fails, and returns a fresh dictionary.

Python raises ``OutputMetadataUnavailableError`` when a library lacks either
C symbol, ``OutputMetadataSchemaError`` for malformed JSON or an unsupported
envelope, and ``OutputMetadataError`` for native query failures. It does not
fall back to expanded names or dimensions from an earlier binding. A version
number alone is insufficient to identify a downstream fork's capabilities;
the loaded symbols and versioned envelope are checked at the point of use.

Julia's ``output_metadata(sm)`` keeps the model alive through the native call,
copies the result and frees the native string even if validation fails.
Since 2.9.3, BridgeStan.jl uses JSON.jl to check for one complete UTF-8 JSON
object with unique keys, ``format`` equal to ``bridgestan-output-metadata/1``
and an ``outputs`` array. The native producer checks the individual output
types. Julia returns the original ``String`` with whitespace and key order
intact, so the caller can decode it with any JSON package. It throws an
``ErrorException`` naming the missing C function when a library lacks either
symbol, BridgeStan's message as an ``ErrorException`` (or a
``StanDomainError`` for status -2) when the query fails, and an
``ErrorException`` for any other envelope.

Verification
------------

``make test_output_metadata`` tests native schema validation. Build
``test_models/output_metadata/output_metadata_model.so`` using the supported
source tree, then run ``python/test/test_output_metadata.py`` with pytest and
``PYTHONPATH=python``, and ``julia/test/output_metadata_tests.jl`` with
``BRIDGESTAN`` set to that source tree. This fixture has unconditional
rejections in its model, transformed-parameter and generated-quantity blocks:
its metadata acceptance queries never execute them. It covers changing request
and transformed-data sizes, empty axes, recursive tuples, constrained
matrices, complex values, constructor seeds, simultaneous bindings, C
ownership, Python decoding, and the Python and Julia missing-capability and
query errors. No fit or sampling is required.

``julia/test/output_metadata_lifecycle_tests.jl`` builds a small test library
to force garbage collection during a query and count destructor and release
calls for valid responses, malformed responses and native errors.
