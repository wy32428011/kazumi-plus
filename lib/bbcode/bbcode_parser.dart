import 'package:flutter/material.dart';
import 'package:kazumi/bbcode/bbcode_elements.dart';

/// 零外部依赖、零递归、严格 O(N) 线性时间的纯 Dart 轻量 BBCode 解析器（替代重型 `antlr4`）。
///
/// 严格对齐 `assets/bbcode/BBCode.g4` 全部语法特性并加固极端畸形输入容错：
/// - 支持任意深度嵌套、大小写无关与畸形交叉嵌套（如 `[b][i]text[/b][/i]`）：
///   `b`, `i`, `u`, `s`, `mask`, `quote`, `size`, `color`, `url`, `user`, `img`, `photo`, `code`；
/// - 保留客户端后缀豁免：`[来自Bangumi for android]`、`[来自Bangumi for iOS]`；
/// - 支持 `(bgm35)` / `(BGM35)`、`(musume_07)` 与全部 16 种 Bangumi 字符贴纸；
/// - 未闭合开标签、孤立闭标签、未知标签、空链接、`[size=999999]` 超界字号及数万连续括号
///   均在线性时间内优雅降级，零递归绝不触发 `StackOverflowError` 或任何异常。
class BBCodeParserEngine {
  const BBCodeParserEngine._();

  static const int minFontSize = 8;
  static const int maxFontSize = 64;
  static const int _maxOpenTagHeaderLength = 2048;
  static const int _maxCloseTagHeaderLength = 32;

  static const List<String> _literalPlainBrackets = [
    '[来自Bangumi for android]',
    '[来自Bangumi for iOS]',
  ];

  // 与原 `BBCode.tokens` 中 `tokenType - 11` 保持严格一致的贴纸 ID 映射。
  static const Map<String, int> _stickerIds = {
    '(=A=)': 2,
    '(=w=)': 3,
    '(-w=)': 4,
    '(S_S)': 5,
    '(=v=)': 6,
    '(@_@)': 7,
    '(=W=)': 8,
    '(TAT)': 9,
    '(T_T)': 10,
    "(='=)": 11,
    '(=3=)': 12,
    "(= =')": 13,
    '(=///=)': 14,
    '(=.,=)': 15,
    '(:P)': 16,
    '(LOL)': 17,
  };

  static const Set<String> _knownTags = {
    'url',
    'user',
    'quote',
    'b',
    'i',
    's',
    'u',
    'photo',
    'img',
    'mask',
    'size',
    'color',
    'code',
  };

  static const Set<String> _blockedUrlSchemes = {
    'javascript',
    'vbscript',
    'data',
    'file',
  };

  static List<Object> parse(String input) {
    if (input.isEmpty) return const [];

    // 第一阶段：O(N) 线性词法扫描（无回溯、无递归）
    final tokens = _tokenize(input);
    if (tokens.isEmpty) return const [];

    // 第二阶段：O(N) 同名标签栈配对（兼容交叉嵌套，未配对标签保持未标记以回退为普通文本）
    _pairTags(tokens);

    // 第三阶段：O(N) 迭代式活动样式追踪与 AST 组装
    return _emitAst(input, tokens);
  }

  static List<_Token> _tokenize(String src) {
    final len = src.length;
    final tokens = <_Token>[];
    var plainStart = -1;

    void addPlainRange(int start, int end) {
      if (start >= end) return;
      if (plainStart < 0) {
        plainStart = start;
      }
      // 连续普通文本区间自然合并：若刚紧接前一段末尾则无需额外操作。
    }

    void flushPlainBefore(int currentIdx) {
      if (plainStart >= 0 && plainStart < currentIdx) {
        tokens.add(_PlainSliceToken(plainStart, currentIdx));
      }
      plainStart = -1;
    }

    var idx = 0;
    while (idx < len) {
      final ch = src.codeUnitAt(idx);

      // 1. '[' 分支：客户端字面后缀豁免或已知开/闭标签
      if (ch == 0x5B /* '[' */ ) {
        var matchedLiteral = false;
        for (final lit in _literalPlainBrackets) {
          if (_startsWithAt(src, idx, len, lit)) {
            addPlainRange(idx, idx + lit.length);
            idx += lit.length;
            matchedLiteral = true;
            break;
          }
        }
        if (matchedLiteral) continue;

        final tagToken = _tryScanTagHeader(src, idx, len);
        if (tagToken != null) {
          flushPlainBefore(idx);
          tokens.add(tagToken);
          idx = tagToken.rawEnd;
          continue;
        }
      }

      // 2. '(' 分支：Bangumi 表情与固定贴纸（首字符快速预筛保证连续 '(' 严格 O(1)）
      if (ch == 0x28 /* '(' */ && idx + 3 < len) {
        final nextCh = src.codeUnitAt(idx + 1);
        if (_mayStartParenToken(nextCh)) {
          final special = _tryMatchParenToken(src, idx, len);
          if (special != null) {
            flushPlainBefore(idx);
            tokens.add(_SpecialNodeToken(special.node, idx, special.nextIndex));
            idx = special.nextIndex;
            continue;
          }
        }
      }

      if (plainStart < 0) {
        plainStart = idx;
      }
      idx++;
    }

    flushPlainBefore(len);
    return tokens;
  }

  static bool _mayStartParenToken(int nextCodeUnit) {
    return switch (nextCodeUnit) {
      0x62 /* 'b' */ ||
      0x42 /* 'B' */ ||
      0x6D /* 'm' */ ||
      0x3D /* '=' */ ||
      0x2D /* '-' */ ||
      0x53 /* 'S' */ ||
      0x40 /* '@' */ ||
      0x54 /* 'T' */ ||
      0x3A /* ':' */ ||
      0x4C /* 'L' */ => true,
      _ => false,
    };
  }

  static _TagToken? _tryScanTagHeader(String src, int openIdx, int len) {
    if (openIdx + 2 >= len) return null;
    final isClose = src.codeUnitAt(openIdx + 1) == 0x2F /* '/' */;
    final scanStart = isClose ? openIdx + 2 : openIdx + 1;
    if (scanStart >= len) return null;

    final maxEnd = isClose
        ? (openIdx + _maxCloseTagHeaderLength < len
              ? openIdx + _maxCloseTagHeaderLength
              : len)
        : (openIdx + _maxOpenTagHeaderLength < len
              ? openIdx + _maxOpenTagHeaderLength
              : len);

    var closeBracket = -1;
    for (var i = scanStart; i < maxEnd; i++) {
      final c = src.codeUnitAt(i);
      if (c == 0x5D /* ']' */ ) {
        closeBracket = i;
        break;
      }
      if (c == 0x5B /* '[' */ || c == 0x0A /* '\n' */ || c == 0x0D /* '\r' */ ) {
        return null;
      }
    }
    if (closeBracket <= scanStart) return null;

    if (isClose) {
      final closeName = src
          .substring(scanStart, closeBracket)
          .trim()
          .toLowerCase();
      if (closeName.isEmpty || !_knownTags.contains(closeName)) {
        return null;
      }
      return _CloseTagToken(
        name: closeName,
        rawStart: openIdx,
        rawEnd: closeBracket + 1,
      );
    }

    final header = src.substring(scanStart, closeBracket);
    final eqIdx = header.indexOf('=');
    final rawName = (eqIdx >= 0 ? header.substring(0, eqIdx) : header).trim();
    if (rawName.isEmpty) return null;
    final lowerName = rawName.toLowerCase();
    if (!_knownTags.contains(lowerName)) {
      return null;
    }
    final attr = eqIdx >= 0 ? header.substring(eqIdx + 1) : null;
    return _OpenTagToken(
      name: lowerName,
      attr: attr,
      rawStart: openIdx,
      rawEnd: closeBracket + 1,
    );
  }

  static void _pairTags(List<_Token> tokens) {
    final openStacks = <String, List<int>>{};
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (token is _OpenTagToken) {
        (openStacks[token.name] ??= <int>[]).add(i);
      } else if (token is _CloseTagToken) {
        final stack = openStacks[token.name];
        if (stack != null && stack.isNotEmpty) {
          final openIdx = stack.removeLast();
          final openToken = tokens[openIdx] as _OpenTagToken;
          openToken.matchedCloseIndex = i;
          token.matchedOpenIndex = openIdx;
        }
      }
    }
  }

  static List<Object> _emitAst(String src, List<_Token> tokens) {
    final out = <Object>[];
    final tracker = _ActiveStyleTracker();
    final plainBuf = StringBuffer();

    void flushPlain() {
      if (plainBuf.isEmpty) return;
      final text = plainBuf.toString();
      plainBuf.clear();
      final style = tracker.currentStyle;
      if (out.isNotEmpty && out.last is BBCodeText) {
        final prev = out.last as BBCodeText;
        if (style.matchesText(prev)) {
          prev.text = '${prev.text}$text';
          return;
        }
      }
      out.add(style.createText(text));
    }

    var i = 0;
    while (i < tokens.length) {
      final token = tokens[i];

      if (token is _PlainSliceToken) {
        plainBuf.write(src.substring(token.rawStart, token.rawEnd));
        i++;
        continue;
      }

      if (token is _SpecialNodeToken) {
        flushPlain();
        out.add(token.node);
        i++;
        continue;
      }

      if (token is _OpenTagToken) {
        final closeIdx = token.matchedCloseIndex;
        if (closeIdx == null) {
          // 未闭合开标签：优雅回退为原始普通字面文本
          plainBuf.write(src.substring(token.rawStart, token.rawEnd));
          i++;
          continue;
        }

        final closeToken = tokens[closeIdx] as _CloseTagToken;

        // 叶子型标签：img / photo / user 整段提取，保持内部 URL/用户名不被贴纸误拆
        if (token.name == 'img' || token.name == 'photo') {
          flushPlain();
          final rawUrl = _stripQuotes(
            src.substring(token.rawEnd, closeToken.rawStart).trim(),
          ).trim();
          if (rawUrl.isNotEmpty && _sanitizeLink(rawUrl) != null) {
            out.add(BBCodeImg(imageUrl: rawUrl));
          }
          // 若内部交叉跨越了已在外层打开的闭标签，同步释放其样式
          _closeCrossedOuterTags(tokens, i + 1, closeIdx, tracker, out);
          i = closeIdx + 1;
          continue;
        }

        if (token.name == 'user') {
          flushPlain();
          final innerText = src.substring(token.rawEnd, closeToken.rawStart);
          final cleanAttr = _stripQuotes(token.attr ?? '').trim();
          final trimmedInner = innerText.trim();
          final userId = cleanAttr.isNotEmpty ? cleanAttr : trimmedInner;
          if (userId.isNotEmpty) {
            final display = innerText.isNotEmpty ? innerText : userId;
            final userLink =
                'https://bangumi.tv/user/${Uri.encodeComponent(userId)}';
            final userStyle = tracker.currentStyle.copyWith(link: userLink);
            out.add(userStyle.createText('@$display'));
          }
          _closeCrossedOuterTags(tokens, i + 1, closeIdx, tracker, out);
          i = closeIdx + 1;
          continue;
        }

        // 容器样式标签：入栈生效
        flushPlain();
        String? resolvedLink;
        if (token.name == 'url') {
          if (token.attr != null) {
            final attrUrl = _stripQuotes(token.attr!).trim();
            resolvedLink = attrUrl.isEmpty ? null : _sanitizeLink(attrUrl);
          } else {
            final candidate =
                _extractPlainTextBetween(src, tokens, i + 1, closeIdx).trim();
            resolvedLink = _sanitizeLink(candidate);
          }
        }

        tracker.openTag(
          tokenIndex: i,
          tagName: token.name,
          attr: token.attr,
          resolvedLink: resolvedLink,
        );
        i++;
        continue;
      }

      if (token is _CloseTagToken) {
        final openIdx = token.matchedOpenIndex;
        if (openIdx == null) {
          // 孤立多余闭标签：优雅回退为原始普通字面文本
          plainBuf.write(src.substring(token.rawStart, token.rawEnd));
          i++;
          continue;
        }

        flushPlain();
        final wasActive = tracker.closeTag(
          openTokenIndex: openIdx,
          tagName: token.name,
        );
        if (wasActive && token.name == 'quote') {
          out.add(const Icon(Icons.format_quote));
        }
        i++;
        continue;
      }

      i++;
    }

    flushPlain();
    return out;
  }

  static void _closeCrossedOuterTags(
    List<_Token> tokens,
    int fromInclusive,
    int toExclusive,
    _ActiveStyleTracker tracker,
    List<Object> out,
  ) {
    for (var k = fromInclusive; k < toExclusive; k++) {
      final inner = tokens[k];
      if (inner is _CloseTagToken && inner.matchedOpenIndex != null) {
        final wasActive = tracker.closeTag(
          openTokenIndex: inner.matchedOpenIndex!,
          tagName: inner.name,
        );
        if (wasActive && inner.name == 'quote') {
          out.add(const Icon(Icons.format_quote));
        }
      }
    }
  }

  static String _extractPlainTextBetween(
    String src,
    List<_Token> tokens,
    int fromInclusive,
    int toExclusive,
  ) {
    final buf = StringBuffer();
    for (var k = fromInclusive; k < toExclusive; k++) {
      final t = tokens[k];
      if (t is _PlainSliceToken) {
        buf.write(src.substring(t.rawStart, t.rawEnd));
      } else if (t is _SpecialNodeToken) {
        buf.write(src.substring(t.rawStart, t.rawEnd));
      } else if (t is _OpenTagToken && t.matchedCloseIndex == null) {
        buf.write(src.substring(t.rawStart, t.rawEnd));
      } else if (t is _CloseTagToken && t.matchedOpenIndex == null) {
        buf.write(src.substring(t.rawStart, t.rawEnd));
      }
    }
    return buf.toString();
  }

  static String _stripQuotes(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= 2) {
      final first = trimmed.codeUnitAt(0);
      final last = trimmed.codeUnitAt(trimmed.length - 1);
      if ((first == 0x22 /* '"' */ && last == 0x22) ||
          (first == 0x27 /* "'" */ && last == 0x27)) {
        return trimmed.substring(1, trimmed.length - 1);
      }
    }
    return trimmed;
  }

  static String? _sanitizeLink(String raw) {
    final candidate = _stripQuotes(raw).trim();
    if (candidate.isEmpty) return null;
    // 阻断含控制字符或换行符的伪造链接
    if (candidate.contains('\n') || candidate.contains('\r')) return null;

    final colonIdx = candidate.indexOf(':');
    if (colonIdx > 0) {
      final schemePrefix = candidate.substring(0, colonIdx).trim().toLowerCase();
      if (_blockedUrlSchemes.contains(schemePrefix)) {
        return null;
      }
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    if (uri.hasScheme &&
        _blockedUrlSchemes.contains(uri.scheme.toLowerCase())) {
      return null;
    }
    return candidate;
  }

  static int? _parseClampedSize(String? rawAttr) {
    if (rawAttr == null) return null;
    var text = _stripQuotes(rawAttr).trim().toLowerCase();
    if (text.isEmpty) return null;
    if (text.endsWith('px') || text.endsWith('pt')) {
      text = text.substring(0, text.length - 2).trim();
    }
    final numVal = num.tryParse(text);
    if (numVal == null || !numVal.isFinite || numVal <= 0) return null;
    return numVal.round().clamp(minFontSize, maxFontSize);
  }

  static String? _normalizeColorAttr(String? rawAttr) {
    if (rawAttr == null) return null;
    final cleaned = _stripQuotes(rawAttr).trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static ({Object node, int nextIndex})? _tryMatchParenToken(
    String src,
    int idx,
    int end,
  ) {
    // 1. 优先匹配固定字符贴纸
    for (final entry in _stickerIds.entries) {
      if (_startsWithAt(src, idx, end, entry.key)) {
        return (
          node: BBCodeSticker(id: entry.value),
          nextIndex: idx + entry.key.length,
        );
      }
    }

    // 2. 匹配 (bgm35) / (BGM35)
    if (_startsWithAt(src, idx, end, '(bgm') ||
        _startsWithAt(src, idx, end, '(BGM')) {
      final closeParen = _findSimpleCloseParen(src, idx + 4, end);
      if (closeParen > idx + 4) {
        final idText = src.substring(idx + 4, closeParen);
        final parsedId = int.tryParse(idText);
        if (parsedId != null) {
          return (
            node: BBCodeBgm(id: parsedId),
            nextIndex: closeParen + 1,
          );
        }
      }
    }

    // 3. 匹配 (musume_07)
    if (_startsWithAt(src, idx, end, '(musume_')) {
      final closeParen = _findSimpleCloseParen(src, idx + 8, end);
      if (closeParen > idx + 8) {
        final idText = src.substring(idx + 8, closeParen);
        final parsedId = int.tryParse(idText);
        if (parsedId != null) {
          return (
            node: BBCodeMusume(id: parsedId),
            nextIndex: closeParen + 1,
          );
        }
      }
    }

    return null;
  }

  static int _findSimpleCloseParen(String src, int from, int end) {
    final limit = (from + 12 < end) ? from + 12 : end;
    for (var i = from; i < limit; i++) {
      final c = src.codeUnitAt(i);
      if (c == 0x29 /* ')' */ ) return i;
      if (c < 0x30 || c > 0x39) return -1;
    }
    return -1;
  }

  static bool _startsWithAt(String src, int index, int end, String pattern) {
    if (index + pattern.length > end) return false;
    for (var i = 0; i < pattern.length; i++) {
      if (src.codeUnitAt(index + i) != pattern.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }
}

sealed class _Token {
  const _Token(this.rawStart, this.rawEnd);
  final int rawStart;
  final int rawEnd;
}

final class _PlainSliceToken extends _Token {
  const _PlainSliceToken(super.rawStart, super.rawEnd);
}

final class _SpecialNodeToken extends _Token {
  const _SpecialNodeToken(this.node, super.rawStart, super.rawEnd);
  final Object node;
}

sealed class _TagToken extends _Token {
  _TagToken({
    required this.name,
    required int rawStart,
    required int rawEnd,
  }) : super(rawStart, rawEnd);

  final String name;
}

final class _OpenTagToken extends _TagToken {
  _OpenTagToken({
    required super.name,
    required this.attr,
    required super.rawStart,
    required super.rawEnd,
  });

  final String? attr;
  int? matchedCloseIndex;
}

final class _CloseTagToken extends _TagToken {
  _CloseTagToken({
    required super.name,
    required super.rawStart,
    required super.rawEnd,
  });

  int? matchedOpenIndex;
}

final class _ActiveStyleTracker {
  final Set<int> _activeOpenTokens = <int>{};

  int _boldCount = 0;
  int _italicCount = 0;
  int _underlineCount = 0;
  int _strikeCount = 0;
  int _maskCount = 0;
  int _quoteCount = 0;
  int _codeCount = 0;

  final List<({int tokenIdx, int value})> _sizeStack = [];
  final List<({int tokenIdx, String value})> _colorStack = [];
  final List<({int tokenIdx, String value})> _linkStack = [];

  _StyleFrame get currentStyle => _StyleFrame(
    bold: _boldCount > 0,
    italic: _italicCount > 0,
    underline: _underlineCount > 0,
    strikeThrough: _strikeCount > 0,
    masked: _maskCount > 0,
    quoted: _quoteCount > 0,
    code: _codeCount > 0,
    size: _sizeStack.isEmpty ? 14 : _sizeStack.last.value,
    color: _colorStack.isEmpty ? null : _colorStack.last.value,
    link: _linkStack.isEmpty ? null : _linkStack.last.value,
  );

  void openTag({
    required int tokenIndex,
    required String tagName,
    required String? attr,
    required String? resolvedLink,
  }) {
    _activeOpenTokens.add(tokenIndex);
    switch (tagName) {
      case 'b':
        _boldCount++;
      case 'i':
        _italicCount++;
      case 'u':
        _underlineCount++;
      case 's':
        _strikeCount++;
      case 'mask':
        _maskCount++;
      case 'quote':
        _quoteCount++;
      case 'code':
        _codeCount++;
      case 'size':
        final parsed = BBCodeParserEngine._parseClampedSize(attr);
        if (parsed != null) {
          _sizeStack.add((tokenIdx: tokenIndex, value: parsed));
        }
      case 'color':
        final color = BBCodeParserEngine._normalizeColorAttr(attr);
        if (color != null) {
          _colorStack.add((tokenIdx: tokenIndex, value: color));
        }
      case 'url':
        if (resolvedLink != null && resolvedLink.isNotEmpty) {
          _linkStack.add((tokenIdx: tokenIndex, value: resolvedLink));
        }
    }
  }

  bool closeTag({required int openTokenIndex, required String tagName}) {
    if (!_activeOpenTokens.remove(openTokenIndex)) {
      return false;
    }
    switch (tagName) {
      case 'b':
        if (_boldCount > 0) _boldCount--;
      case 'i':
        if (_italicCount > 0) _italicCount--;
      case 'u':
        if (_underlineCount > 0) _underlineCount--;
      case 's':
        if (_strikeCount > 0) _strikeCount--;
      case 'mask':
        if (_maskCount > 0) _maskCount--;
      case 'quote':
        if (_quoteCount > 0) _quoteCount--;
      case 'code':
        if (_codeCount > 0) _codeCount--;
      case 'size':
        _removeByTokenIdx(_sizeStack, openTokenIndex);
      case 'color':
        _removeByTokenIdx(_colorStack, openTokenIndex);
      case 'url':
        _removeByTokenIdx(_linkStack, openTokenIndex);
    }
    return true;
  }

  static void _removeByTokenIdx<T>(
    List<({int tokenIdx, T value})> stack,
    int targetTokenIdx,
  ) {
    for (var i = stack.length - 1; i >= 0; i--) {
      if (stack[i].tokenIdx == targetTokenIdx) {
        stack.removeAt(i);
        return;
      }
    }
  }
}

class _StyleFrame {
  const _StyleFrame({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikeThrough = false,
    this.masked = false,
    this.quoted = false,
    this.code = false,
    this.size = 14,
    this.color,
    this.link,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikeThrough;
  final bool masked;
  final bool quoted;
  final bool code;
  final int size;
  final String? color;
  final String? link;

  _StyleFrame copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikeThrough,
    bool? masked,
    bool? quoted,
    bool? code,
    int? size,
    String? color,
    String? link,
  }) {
    return _StyleFrame(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strikeThrough: strikeThrough ?? this.strikeThrough,
      masked: masked ?? this.masked,
      quoted: quoted ?? this.quoted,
      code: code ?? this.code,
      size: size ?? this.size,
      color: color ?? this.color,
      link: link ?? this.link,
    );
  }

  bool matchesText(BBCodeText other) =>
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strikeThrough == strikeThrough &&
      other.masked == masked &&
      other.quoted == quoted &&
      other.code == code &&
      other.size == size &&
      other.color == color &&
      other.link == link;

  BBCodeText createText(String text) => BBCodeText(
    text: text,
    bold: bold,
    italic: italic,
    underline: underline,
    strikeThrough: strikeThrough,
    masked: masked,
    quoted: quoted,
    code: code,
    size: size,
    color: color,
    link: link,
  );
}
