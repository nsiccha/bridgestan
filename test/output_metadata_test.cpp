#include "output_metadata.hpp"
#include <cassert>
#include <iostream>
#include <string>
#include <vector>

int main() {
  using bridgestan::output_metadata::encode;
  const std::string prefix = R"([{"name":"x","block":"parameters","type":)";
  const std::string suffix = "}]";
  const std::vector<std::string> valid = {
      R"({"name":"real"})",
      R"({"name":"int"})",
      R"({"name":"complex"})",
      R"({"name":"vector","length":0})",
      R"({"name":"vector","length":3,"extension":{"length":2}})",
      R"({"name":"complex_vector","length":2})",
      R"({"name":"matrix","rows":3,"cols":0})",
      R"({"name":"complex_matrix","rows":0,"cols":4})",
      R"({"name":"array","length":0,"element_type":{"name":"matrix","rows":3,"cols":2}})",
      R"({"name":"tuple","num_elements":"2","element_types":[{"name":"real"},{"name":"tuple","num_elements":"1","element_types":[{"name":"matrix","rows":2,"cols":0}]}]})"};
  for (const auto& type : valid) {
    rapidjson::Document result;
    result.Parse(encode(prefix + type + suffix).c_str());
    assert(!result.HasParseError());
    assert(std::string(result["format"].GetString())
           == "bridgestan-output-metadata/1");
    assert(result["outputs"].Size() == 1);
    auto& tree = result["outputs"][0]["type"];
    if (tree.HasMember("num_elements")) {
      assert(tree["num_elements"].GetUint64() == 2);
      assert(tree["element_types"][1]["num_elements"].GetUint64() == 1);
    }
  }
  const std::vector<std::string> invalid_types = {
      "null",
      R"({"name":"unknown"})",
      R"({"name":"vector"})",
      R"({"name":"vector","length":-1})",
      R"({"name":"vector","length":2.0})",
      R"({"name":"vector","length":true})",
      R"({"name":"vector","length":3,"length":-1})",
      R"({"name":"vector","length":-1,"length":3})",
      R"({"name":"real","name":"unknown"})",
      R"({"name":"real","\u006eame":"real"})",
      R"({"name":"array","length":0,"element_type":{"name":"real","name":"int"}})",
      R"({"name":"tuple","num_elements":"1","element_types":[{"name":"real","name":"int"}]})",
      R"({"name":"int","extension":{"v":1,"v":2}})",
      R"({"name":"matrix","rows":3,"cols":"0"})",
      R"({"name":"array","length":0,"element_type":{"name":"unknown"}})",
      R"({"name":"tuple","num_elements":"2","element_types":[{"name":"real"}]})"};
  auto rejects = [](const std::string& value) {
    try {
      encode(value);
    } catch (const std::invalid_argument&) {
      return;
    }
    throw std::runtime_error("invalid metadata accepted: " + value);
  };
  for (const auto& type : invalid_types)
    rejects(prefix + type + suffix);
  rejects("not json");
  rejects("{}");
  rejects(R"([{"name":"x","block":"data","type":{"name":"real"}}])");
  rejects(R"([{"name":"x","block":"parameters"}])");
  rejects(
      R"([{"name":"x","name":"y","block":"parameters","type":{"name":"real"}}])");
  rejects(
      R"([{"name":"x","block":"parameters","type":{"name":"real"},"type":null}])");
  rejects(
      R"([{"name":"x","block":"parameters","type":{"name":"real"}},{"name":"x","block":"parameters","type":{"name":"real"}}])");
  assert(encode("[]")
         == R"({"format":"bridgestan-output-metadata/1","outputs":[]})");
  std::cout << "Output metadata schema checks passed\n";
}
