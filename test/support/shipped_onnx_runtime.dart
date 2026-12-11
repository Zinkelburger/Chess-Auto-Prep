import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The runtime the `onnxruntime` package ships for Linux, or null where
/// there is none. A test has no app bundle to find it in, so it is loaded
/// from the package by its full path (`DynamicLibrary.open`), and the
/// package's own lookup by name then finds it in the process.
String? shippedOnnxRuntime() {
  if (!Platform.isLinux) return null;
  final config = File(p.join('.dart_tool', 'package_config.json')).absolute;
  if (!config.existsSync()) return null;
  final packages =
      (jsonDecode(config.readAsStringSync())
              as Map<String, Object?>)['packages']
          as List<Object?>;
  for (final package in packages.cast<Map<String, Object?>>()) {
    if (package['name'] != 'onnxruntime') continue;
    final root = config.uri.resolve('${package['rootUri']}/').toFilePath();
    final library = File(p.join(root, 'linux', 'libonnxruntime.so.1.15.1'));
    return library.existsSync() ? library.path : null;
  }
  return null;
}

/// The smallest model ONNX Runtime loads, `y = Identity(x)` over one float,
/// written out field by field from `onnx.proto`. It is no opponent model:
/// its one input is not among those any of them is asked with, so every run
/// of it fails inside the runtime.
final wrongOnnxModel = base64Decode(
  'CAc6NwoQCgF4EgF5IghJZGVudGl0eRIBZ1oPCgF4EgoKCAgBEgQK'
  'AggBYg8KAXkSCgoICAESBAoCCAFCAhAN',
);
