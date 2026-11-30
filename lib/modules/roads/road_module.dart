class Road {
  String name;
  List<String> data;
  List<String> identifier;

  /// 在 [identifier] 中仅用于展示、由解析器补出的名称下标，不代表源端集号。
  final Set<int> generatedNameIndices;

  Road({
    required this.name,
    required this.data,
    required this.identifier,
    this.generatedNameIndices = const {},
  });
}
