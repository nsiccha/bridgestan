#ifndef BRIDGESTAN_OUTPUT_METADATA_HPP
#define BRIDGESTAN_OUTPUT_METADATA_HPP

#include <rapidjson/document.h>
#include <rapidjson/stringbuffer.h>
#include <rapidjson/writer.h>
#include <set>
#include <stdexcept>
#include <string>
#include <string_view>

namespace bridgestan {
namespace output_metadata {

inline void require(bool valid, const std::string& context) {
  if (!valid)
    throw std::invalid_argument("Unsupported output metadata: " + context);
}

// RapidJSON looks up the first matching member but serializes every member.
// Check the entire tree, including extensions, before interpreting any field.
inline void require_unique_keys(const rapidjson::Value& value) {
  if (value.IsObject()) {
    std::set<std::string_view> keys;
    for (const auto& member : value.GetObject()) {
      const auto& key = member.name;
      require(keys.emplace(key.GetString(), key.GetStringLength()).second,
              "duplicate object key");
      require_unique_keys(member.value);
    }
  } else if (value.IsArray()) {
    for (const auto& element : value.GetArray())
      require_unique_keys(element);
  }
}

inline std::string string_member(const rapidjson::Value& value,
                                 const char* key) {
  require(value.IsObject() && value.HasMember(key) && value[key].IsString(),
          std::string("expected string member '") + key + "'");
  return std::string(value[key].GetString(), value[key].GetStringLength());
}

inline void dimension(const rapidjson::Value& value, const char* key) {
  require(value.HasMember(key) && value[key].IsUint64(),
          std::string("'") + key + "' must be a nonnegative integer");
}

// Validate the compiler's sized-type tree without evaluating expressions or
// expanding coordinates. In particular, recurse even when an array is empty.
inline void validate_type(rapidjson::Value& value) {
  const auto name = string_member(value, "name");
  if (name == "int" || name == "real" || name == "complex") {
    return;
  } else if (name == "vector" || name == "complex_vector") {
    dimension(value, "length");
  } else if (name == "matrix" || name == "complex_matrix") {
    dimension(value, "rows");
    dimension(value, "cols");
  } else if (name == "array") {
    dimension(value, "length");
    require(value.HasMember("element_type"), "array lacks element_type");
    validate_type(value["element_type"]);
  } else if (name == "tuple") {
    require(
        value.HasMember("element_types") && value["element_types"].IsArray(),
        "tuple lacks element_types");
    auto& fields = value["element_types"];
    require(value.HasMember("num_elements"), "tuple lacks num_elements");
    auto& count = value["num_elements"];
    // stanc emits this count as a string, unlike runtime dimensions. The
    // versioned BridgeStan schema exposes all sizes/counts as JSON integers.
    require((count.IsString()
             && std::string(count.GetString(), count.GetStringLength())
                    == std::to_string(fields.Size()))
                || (count.IsUint64() && count.GetUint64() == fields.Size()),
            "tuple num_elements disagrees with element_types");
    count.SetUint64(fields.Size());
    for (auto& field : fields.GetArray())
      validate_type(field);
  } else {
    throw std::invalid_argument("Unsupported output metadata type: " + name);
  }
}

inline std::string encode(const std::string& sized_types) {
  rapidjson::Document outputs;
  outputs.Parse(sized_types.c_str(), sized_types.size());
  require(!outputs.HasParseError() && outputs.IsArray(),
          "expected a JSON array from get_constrained_sizedtypes()");
  require_unique_keys(outputs);
  std::set<std::string> names;
  for (auto& output : outputs.GetArray()) {
    const auto name = string_member(output, "name");
    require(!name.empty() && names.insert(name).second,
            "empty or duplicate output name");
    const auto block = string_member(output, "block");
    require(block == "parameters" || block == "transformed_parameters"
                || block == "generated_quantities",
            "unknown declaration block: " + block);
    require(output.HasMember("type"), "output lacks type");
    validate_type(output["type"]);
  }
  rapidjson::StringBuffer buffer;
  rapidjson::Writer<rapidjson::StringBuffer> writer(buffer);
  writer.StartObject();
  writer.Key("format");
  writer.String("bridgestan-output-metadata/1");
  writer.Key("outputs");
  outputs.Accept(writer);
  writer.EndObject();
  return std::string(buffer.GetString(), buffer.GetSize());
}

}  // namespace output_metadata
}  // namespace bridgestan
#endif
