# 纯 Dart 零依赖 BBCode 解析

## 关键文件

- [lib/bbcode/bbcode_elements.dart](bbcode_elements.dart): BBCode AST 元素定义
- [lib/bbcode/bbcode_parser.dart](bbcode_parser.dart): 纯 Dart 单遍轻量解析引擎（无 `antlr4` 依赖，对齐 `assets/bbcode/BBCode.g4` 全部语法与 Bangumi 贴纸映射）
- [lib/bbcode/bbcode_widget.dart](bbcode_widget.dart): BBCode 渲染组件（含 AST 缓存与 `TapGestureRecognizer` 生命周期托管）
